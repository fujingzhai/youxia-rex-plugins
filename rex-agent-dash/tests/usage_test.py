"""用假的会话记录测 usage.py 和 quota.py：python3 tests/usage_test.py"""
import importlib.util
import json
import os
import random
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SID = "11111111-2222-3333-4444-555555555555"
sys.dont_write_bytecode = True


def load(name):
    spec = importlib.util.spec_from_file_location(name, os.path.join(ROOT, name + ".py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


U, Q = load("usage"), load("quota")
T0 = int(U.time.time()) - 86400      # 会话里的额度只保留一周，用昨天的记录


def ts(s):
    return U.datetime.fromtimestamp(T0 + s, U.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % round(s % 1 * 1000)


class Case(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.home = self.dir.name
        self.env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "XDG_STATE_HOME")}
        self.env["HOME"] = self.home

    def tearDown(self):
        self.dir.cleanup()

    def write(self, relative, content, mode="w"):
        path = os.path.join(self.home, relative)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        if not isinstance(content, str):
            content = "".join(json.dumps(r) + "\n" for r in content)
        with open(path, mode, encoding="utf-8") as f:
            f.write(content)
        return path

    def ask(self, agent, sid=SID, state=None, **more):
        r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "usage.py"), agent, sid], env=self.env, text=True,
                           input=json.dumps(dict(more, state=state)), capture_output=True, check=True)
        got = json.loads(r.stdout)
        self.state, self.watch = got["state"], got["watch"]
        return got["status"]


class Claude(Case):
    PATH = ".claude/projects/-x/%s.jsonl" % SID

    def reply(self, i, at, out, model="claude-opus-5-6", **usage):
        u = dict({"input_tokens": 10, "cache_creation_input_tokens": 1000, "cache_read_input_tokens": 9000, "output_tokens": out,
                  "cache_creation": {"ephemeral_5m_input_tokens": 0, "ephemeral_1h_input_tokens": 1000}}, **usage)
        return {"type": "assistant", "timestamp": ts(at), "cwd": "/a/project", "effort": "high", "message": {"id": "m%d" % i, "model": model, "usage": u}}

    def user(self, at, **more):
        return dict({"type": "user", "timestamp": ts(at), "cwd": "/a/project", "message": {"role": "user", "content": "x"}}, **more)

    def test_counts(self):
        rows = [self.user(0), self.reply(1, 1, 5), self.reply(1, 3, 200), self.user(3), self.reply(2, 5, 300),
                self.reply(1, 6, 200),      # 压缩时重写的旧回复，不重复算
                {"type": "assistant", "timestamp": ts(7), "message": {"id": "s", "model": "<synthetic>", "usage": {"input_tokens": 9}}}]
        self.write(self.PATH, rows)
        s = self.ask("claude")
        self.assertEqual((s["input"], s["output"], s["cache_read"]), (2020, 500, 18000))
        self.assertEqual(s["speed"], 100.0)      # 500 个，前后 3 秒和 2 秒
        # Opus 5.6 每百万：输入 4、1h 写 8、读 0.2、输出 20
        self.assertEqual(s["cost"], [["USD", round((20 * 4 + 2000 * 8 + 18000 * .2 + 500 * 20) / 1e6, 4)]])
        self.assertEqual((s["workspace"], s["model"], s["effort"], s["level"], s["used"], s["size"]), ("project", "Opus 5.6", "high", [3, 5], 10010, 200000))

    def test_background(self):
        other = "b" * 8 + SID[8:]
        after = self.PATH.replace(SID, other)
        split = {"type": "system", "subtype": "compact_boundary", "uuid": "x"}
        original = [self.user(0), self.reply(1, 2, 200), split, self.user(3), self.reply(2, 5, 300)]
        root = self.write(self.PATH, original)
        before = self.ask("claude")
        self.write(self.PATH, [dict(type="continued-in", sessionId=SID, continuedInSessionId=other)], "a")
        self.assertEqual(self.ask("claude", state=self.state), before)
        self.assertIn(os.path.join(self.home, after), self.watch)

        header = dict(type="derived-from", sessionId=other, sessions=[dict(via="fork", id=SID)])
        new = self.write(after, [header] + original[2:] + [self.user(6), self.reply(3, 7, 100)])
        progress = self.ask("claude", state=self.state)
        self.assertEqual((progress["input"], progress["output"], progress["folded"]), (3030, 600, 1))
        self.assertIn(root, self.watch)
        self.assertIn(new, self.watch)
        self.write(after, [self.reply(3, 8, 400)], "a")      # 同一回复的最后一段才是准确用量
        saved = ".local/state/rex-agent-dash/cost/%s.json"
        self.write(saved % SID, json.dumps({"usd": 1.25}))
        latest = self.write(saved % other, json.dumps({"usd": 1.5}))
        updated = self.ask("claude", state=self.state)
        self.assertIn(latest, self.watch)
        self.assertEqual((updated["input"], updated["output"], updated["cost"]), (3030, 900, [["USD", 1.5]]))
        self.assertEqual(updated, self.ask("claude"))
        self.assertEqual(updated, self.ask("claude", other))
        self.assertEqual(updated, self.ask("claude", other, state=self.state))
        self.write(self.PATH, [self.user(10, sessionId=SID), self.reply(4, 12, 500)], "a")
        self.assertEqual(self.ask("claude")["output"], 1000)

    def test_subagents_cost_only(self):
        self.write(self.PATH, [self.user(0), self.reply(1, 2, 200)])
        alone = self.ask("claude")
        self.write(".claude/projects/-x/%s/subagents/agent-1.jsonl" % SID, [self.user(0), self.reply(9, 2, 900)])
        both = self.ask("claude")
        self.assertEqual([alone[k] for k in ("input", "output", "speed", "used")], [both[k] for k in ("input", "output", "speed", "used")])
        self.assertGreater(both["cost"][0][1], alone["cost"][0][1])

    def test_spend(self):
        """每条提问花了多少：按请求分段，子 agent 的按时间归到当时那条提问，工具结果和斜杠命令的输出不算提问。"""
        def look(state=None):
            self.write(self.PATH, rows)
            s = self.ask("claude", state=state)
            self.assertAlmostEqual(sum(map(sum, s["spend"])), s["cost"][0][1], 3)
            return [len(x) for x in s["spend"]]
        tool = self.user(5, toolUseResult={}, message={"role": "user", "content": [{"type": "tool_result"}]})
        rows = [self.user(0), self.reply(1, 2, 200), tool, self.reply(2, 8, 200), self.user(20), self.user(21, isMeta=True),
                self.user(22, message={"role": "user", "content": "<local-command-stdout>x"}), self.reply(3, 25, 200)]
        self.assertEqual(look(), [2, 1])
        self.write(".claude/projects/-x/%s/subagents/agent-1.jsonl" % SID, [self.user(3), self.reply(8, 4, 200), self.reply(9, 6, 200)])
        self.assertEqual(look(), [4, 1])
        state = self.state
        rows += [self.user(30, message={"role": "user", "content": [{"type": "text", "text": "x"}]})] + [self.reply(100 + i, 31 + i, 200) for i in range(70)]
        self.assertEqual(look(state), [4, 1, 18])      # 段数有上限，满了就两段并一段
        rows += [r for i in range(100) for r in (self.user(200 + 2 * i), self.reply(500 + i, 201 + 2 * i, 200))]
        self.assertEqual(look()[:3], [1, 1, 1])      # 条数多了，早先的只留总数
        rows = [self.user(0), self.reply(1, 2, 200), {"type": "attachment", "timestamp": ts(10), "attachment": {"type": "queued_command", "prompt": "x"}}, self.reply(2, 12, 200),
                self.user(20, message={"role": "user", "content": "<task-notification>x"}), self.reply(3, 22, 200)]
        self.assertEqual(look(), [3, 2])      # 忙时排队发出的算提问，后台任务的通知不算
        self.assertLess(len(self.state), 20000)

    def test_prices(self):
        self.write(self.PATH, [self.user(0), self.reply(1, 2, 200)])
        known = self.ask("claude")
        self.write(self.PATH, [self.user(0), self.reply(1, 2, 200, model="claude-opus-9")])
        new = self.ask("claude")
        self.assertEqual((new["cost"], new["cost_guess"], known["cost_guess"]), (known["cost"], True, False))      # 新型号先按上一代的算，标出来
        late = self.ask("claude", state=self.state, prices={"claude-opus-9": {"input": 0, "cache_read": 0, "cache_write_1h": 1000, "output": 0}})
        self.assertEqual((late["cost"], late["cost_guess"]), ([["USD", 1.0]], False))      # 单价补上以后，算过的也重算
        self.write(".local/state/rex-agent-dash/cost/%s.json" % SID, json.dumps({"usd": 0.001}))
        self.assertEqual([self.ask("claude")[k] for k in ("cost", "cost_guess")], [[["USD", 0.001]], False])      # 有 Claude Code 自己的总额就用它的
        self.write(self.PATH, [self.user(0), self.reply(1, 2, 200, model="some-new-model")])
        self.assertIsNone(self.ask("claude")["cost"])      # 查不到单价就不给数
        own = {"some-*": {"currency": "CNY", "input": 1, "cache_read": 0, "cache_write": 0, "output": 1000}}
        s = self.ask("claude", prices=own)
        self.assertEqual(s["cost"][0][0], "CNY")
        self.write(".claude.json", json.dumps({"additionalModelCostsCache": {"some-new-model": {
            "inputTokens": 0, "outputTokens": 5000, "promptCacheReadTokens": 0, "promptCacheWriteTokens": 0, "promptCacheWrite1hTokens": 0}}}))
        self.assertEqual(self.ask("claude")["cost"], [["USD", 1.0]])      # 没有自定的，就用 Claude Code 自己缓存的官方价
        self.assertEqual(self.ask("claude", prices=own)["cost"][0][0], "CNY")

    def test_incremental(self):
        r = random.Random(5)
        rows, at = [], 0
        for i in range(60):
            rows.append(self.user(at))
            for part in range(r.randint(1, 3)):
                at += r.random() * 5
                rows.append(self.reply(i, at, r.randint(1, 900), model=r.choice(["claude-opus-5-6", "claude-sonnet-5-6"])))
        text = "".join(json.dumps(x) + "\n" for x in rows)
        self.write(self.PATH, text)
        whole = self.ask("claude")
        self.write(self.PATH, "")
        state, k = None, 0
        while k < len(text):      # 每次多写一截，常常断在半行
            step = r.randint(1, 6000)
            self.write(self.PATH, text[k:k + step], "a")
            k += step
            got = self.ask("claude", state=state)
            state = self.state
        self.assertEqual(got, whole)
        self.write(self.PATH, rows[:2])      # 记录被改短：从头再算
        self.assertEqual(self.ask("claude", state=state)["output"], self.ask("claude")["output"])

    def cache(self, s):
        return s["cache_until"] and s["cache_until"] - T0, s["cache_gone"], s["misses"], s["folded"]

    def test_cache(self):
        """缓存留到什么时候、整段重读过几次、压缩过几次。"""
        def turn(i, at, read, write, hour=True, **more):
            return self.reply(i, at, 200, input_tokens=0, cache_read_input_tokens=read, cache_creation_input_tokens=write,
                              cache_creation={"ephemeral_5m_input_tokens": 0 if hour else write, "ephemeral_1h_input_tokens": write if hour else 0}, **more)
        rows, state = [self.user(0), turn(1, 10, 0, 20000)], None      # 头一回没有缓存可读，不算重读
        steps = [
            ([], (3610, True, 0, 0)),
            ([turn(2, 20, 20000, 1000)], (3620, True, 0, 0)),
            ([turn(3, 30, 21000, 0)], (3630, True, 0, 0)),      # 只读不写，时长照旧
            ([turn(4, 9000, 0, 22000)], (12600, True, 1, 0)),      # 过期了，整段重读
            ([turn(5, 9010, 20000, 3000)], (12610, True, 1, 0)),      # 少读一点不算
            ([turn(6, 9020, 0, 23000, model="claude-sonnet-5-6")], (12620, True, 2, 0)),      # 换模型
            ([turn(7, 9030, 23000, 100, hour=False, model="claude-sonnet-5-6")], (9330, True, 2, 0)),
            ([dict(turn(8, 9040, 0, 50000), isSidechain=True)], (9330, True, 2, 0)),      # 子 agent 的不算
            ([{"type": "system", "subtype": "compact_boundary", "uuid": "c1", "timestamp": ts(9050)}], (None, True, 2, 1)),
            ([{"type": "system", "subtype": "compact_boundary", "uuid": "c1", "timestamp": ts(9050)}], (None, True, 2, 1)),
            ([turn(9, 9060, 0, 9000)], (12660, True, 2, 1)),      # 压缩后本来就要重写
            ([turn(10, 9070, 0, 5000)], (12670, True, 2, 1)),      # 退回了前面
        ]
        for more, want in steps:
            rows += more
            self.write(self.PATH, rows)
            got = self.ask("claude", state=state)
            state = self.state
            self.assertEqual(self.cache(got), want)
            self.assertEqual(self.cache(self.ask("claude")), want)

    def test_nothing_yet(self):
        s = self.ask("claude", "-")
        self.assertEqual((s["input"], s["cost"], s["used"], s["quotas"], s["model"]), (0, [], 0, [], None))

    def test_default(self):      # 还没提问：模型、档位和上下文都按设置来
        def opening(settings, local=None):
            self.write(".claude/settings.json", json.dumps(settings))
            self.write("project/.claude/settings.local.json", json.dumps(local or {}))
            s = self.ask("claude", "-", cwd=os.path.join(self.home, "project"))
            return s["model"], s["effort"], s["size"]
        for i, ids in enumerate((("claude-opus-5-5", "claude-sonnet-5-5"), ("claude-opus-5-6", "claude-sonnet-5-6", "claude-opus-5-5"))):
            path = self.write(".claude/cache/model-catalog/%d.json" % i, json.dumps({"catalog": {"config": {"models": [
                {"id": m, "runtime": {"max_input_tokens": 1000000, "default_effort": "medium", "effort_levels": ["low", "medium", "high", "xhigh"]}} for m in ids]}}}))
            os.utime(path, (T0 + i, T0 + i))
        mine = {"claude-opus-5-6": {"effortLevel": "xhigh"}}
        self.assertEqual(opening({"model": "opus", "effortLevel": "high", "modelSettings": mine}), ("Opus 5.6", "xhigh", 400000))
        self.assertEqual(opening({"model": "sonnet[1m]", "effortLevel": "high", "modelSettings": mine}), ("Sonnet 5.6", "high", 400000))
        self.assertEqual(opening({"model": "claude-opus-5-5"}), ("Opus 5.5", "medium", 400000))
        self.assertEqual(opening({"model": "opus"}, {"model": "sonnet"})[0], "Sonnet 5.6")      # 项目里的优先
        self.assertEqual(opening({}), (None, None, 0))      # 没指定就不猜
        self.write(self.PATH, [self.user(0), self.reply(1, 2, 200, model="claude-opus-5-5")])
        s = self.ask("claude", cwd=os.path.join(self.home, "project"))
        self.assertEqual((s["model"], s["effort"]), ("Opus 5.5", "high"))      # 有了回复以记录为准

    def test_window(self):
        """上下文按实际生效的自动压缩窗口算，不按模型的上限。"""
        def size(settings=None, used=9000, version="2.1.355", model="claude-opus-5-6", local=None, home=None):
            self.write(".claude/cache/model-catalog/a.json", json.dumps({"catalog": {"config": {"models": [
                {"id": m, "runtime": {"max_input_tokens": 1000000}} for m in ("claude-opus-5-6", "claude-opus-4-6")]}}}))
            self.write(".claude/settings.json", json.dumps(settings or {}))
            self.write("project/.claude/settings.local.json", json.dumps(local or {}))
            self.write(".claude.json", json.dumps(home or {}))
            row = dict(self.reply(1, 1, 5, model=model, cache_read_input_tokens=used), version=version, cwd=os.path.join(self.home, "project"))
            self.write(self.PATH, [row])
            return self.ask("claude")["size"]
        mine = {"modelSettings": {"claude-opus-5-6": {"autoCompactWindow": 1000000}}}
        self.assertEqual(size(), 400000)      # 什么都没设，就是默认的 auto
        self.assertEqual(size(mine), 1000000)
        self.assertEqual(size({"modelSettings": {"claude-opus-5-5": {"autoCompactWindow": 1000000}, "claude-opus-5-6": {"effortLevel": "high"}}}), 400000)      # 别的模型的不算
        self.assertEqual(size({"autoCompactWindow": 300000}), 300000)
        self.assertEqual(size(dict(mine, autoCompactWindow=300000)), 1000000)      # 单给这个模型写的优先
        self.assertEqual(size(mine, local={"autoCompactWindow": 250000}), 250000)      # 项目里的优先
        self.assertEqual(size(dict(mine, env={"CLAUDE_CODE_AUTO_COMPACT_WINDOW": "200k"})), 200000)
        self.assertEqual(size({"autoCompactWindow": 5000000}), 1000000)      # 不超过模型的上限
        self.assertEqual(size(used=500000), 1000000)      # 续接了更长的对话，压缩之前按上限
        self.assertEqual(size(version="2.1.300"), 1000000)      # 旧版没有这个默认
        self.assertEqual(size(model="claude-opus-4-6"), 1000000)
        self.assertEqual(size(home={"cachedGrowthBookFeatures": {"x": {"windows": {"claude-opus-5-6": 500000}}, "y": True}}), 500000)      # 官方调过


class Codex(Case):
    PATH = ".codex/sessions/2026/12/22/rollout-2026-12-22T00-00-00-%s.jsonl"

    def rows(self, used=30):
        def event(at, **p):
            return {"timestamp": ts(at), "type": "event_msg", "payload": p}
        limits = {"limit_id": "codex", "primary": {"used_percent": used, "window_minutes": 300, "resets_at": 4e9},
                  "secondary": {"used_percent": 60, "window_minutes": 10080, "resets_at": 4e9}}
        usage = {"input_tokens": 1000, "cached_input_tokens": 600, "output_tokens": 400}
        return [
            {"timestamp": ts(0), "type": "session_meta", "payload": {"cwd": "/a/project"}},
            {"timestamp": ts(0), "type": "turn_context", "payload": {"model": "gpt-6.3-astra", "effort": "xhigh", "cwd": "/b"}},
            event(0, type="task_started"),
            event(3, type="item_completed", item={"type": "AgentMessage"}, started_at_ms=(T0 + 2) * 1000),
            {"timestamp": ts(10), "type": "token_usage_record", "payload": {"response_id": "r1", "model": "gpt-6.3-astra", "usage": usage}},
            event(10, type="token_count", info={"last_token_usage": usage, "total_token_usage": {"total_tokens": 1400}, "model_context_window": 10000}, rate_limits=limits),
        ]

    def test_counts(self):
        self.write(self.PATH % SID, self.rows())
        s = self.ask("codex")
        self.assertEqual((s["input"], s["output"], s["cache_read"], s["speed"]), (400, 400, 600, 40.0))
        self.assertEqual(s["cost"], [["USD", round((400 * 8 + 600 * .4 + 400 * 40) / 1e6, 4)]])
        self.assertEqual((s["workspace"], s["model"], s["effort"], s["used"], s["size"]), ("project", "GPT-6.3-Astra", "xhigh", 1000, 10000))
        self.assertEqual([(q["left"], q["minutes"]) for q in s["quotas"]], [(70, 300), (40, 10080)])
        self.assertEqual([[round(v, 4) for v in x] for x in s["spend"]], [[s["cost"][0][1]]])
        self.assertEqual(self.ask("codex", SID[:29])["cost"], s["cost"])      # 从窗格标题里得来的编号只有前面一段

    def test_spend(self):
        """回答途中插进来的话也算一条提问，开头自动带上的说明不算。"""
        def said(at, text):
            return {"timestamp": ts(at), "type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": text}]}}
        def used(i, at):
            return {"timestamp": ts(at), "type": "token_usage_record", "payload": {"response_id": "s%d" % i, "model": "gpt-6.3-astra", "usage": {"input_tokens": 1000, "output_tokens": 9}}}
        head = self.rows()[:3]
        self.write(self.PATH % SID, head + [said(1, "# AGENTS.md instructions"), said(2, "x"), used(1, 3), used(2, 4), said(5, "y"), used(3, 6)])
        self.assertEqual([len(x) for x in self.ask("codex")["spend"]], [2, 1])

    def test_background_child(self):
        child = "c" * 8 + SID[8:]
        self.write(self.PATH % SID, self.rows())
        path = self.write(self.PATH % child, self.rows()[:3])
        with sqlite3.connect(os.path.join(self.home, ".codex/state_1.sqlite")) as db:
            db.execute("CREATE TABLE thread_spawn_edges (parent_thread_id, child_thread_id)")
            db.execute("CREATE TABLE threads (id, rollout_path)")
            db.execute("INSERT INTO thread_spawn_edges VALUES (?,?)", (SID, child))
            db.execute("INSERT INTO threads VALUES (?,?)", (child, path))
        first = self.ask("codex", SID[:29])
        self.assertIn(path, self.watch)
        self.write(self.PATH % child, self.rows()[3:], "a")
        later = self.ask("codex", SID[:29], state=self.state)
        self.assertEqual((later["input"], later["output"]), (first["input"], first["output"]))
        self.assertGreater(later["cost"][0][1], first["cost"][0][1])
        self.assertEqual(later, self.ask("codex"))

    def test_old_records(self):      # 旧版没有逐次用量，从累计里取，重复报的不重算
        rows = [r for r in self.rows() if r["type"] != "token_usage_record"]
        self.write(self.PATH % SID, rows + rows[-1:])
        self.assertEqual(self.ask("codex")["output"], 400)

    def test_cache(self):
        """官方只保证留 30 分钟，到点不说一定没了；换了模型就不写。"""
        def turn(i, at, read):
            return {"timestamp": ts(at), "type": "token_usage_record", "payload": {"response_id": "r%d" % i, "model": "gpt-6.3-astra", "usage": {
                "input_tokens": 9000, "cached_input_tokens": read, "output_tokens": 9}}}
        def look():
            self.write(self.PATH % SID, rows)
            s = self.ask("codex")
            return s["cache_until"] and s["cache_until"] - T0, s["cache_gone"], s["misses"], s["folded"]
        rows = self.rows()[:2] + [turn(1, 10, 0), turn(2, 20, 8000)]
        self.assertEqual(look(), (1820, False, 0, 0))
        rows.append(turn(3, 9000, 0))
        self.assertEqual(look(), (10800, False, 1, 0))
        rows.append({"timestamp": ts(9001), "type": "compacted", "payload": {"message": ""}})
        self.assertEqual(look(), (None, False, 1, 1))
        rows += [turn(4, 9010, 0), {"timestamp": ts(9020), "type": "turn_context", "payload": {"model": "gpt-6.2-sol"}}]
        self.assertEqual(look(), (None, False, 1, 1))

    def test_shared_quota(self):      # 额度取最近一次报上来的，不管是哪场对话
        self.write(self.PATH % SID, self.rows(30))
        later = self.rows(55)
        for r in later:
            r["timestamp"] = ts(99)
        self.write(self.PATH % "99999999-2222-3333-4444-555555555555", later)
        self.assertEqual(self.ask("codex")["quotas"][0]["left"], 45)
        # 另一场对话报来提前重置的额度，两个重置时刻都没变
        fresh = self.rows(0)[-1]
        fresh["timestamp"] = ts(120)
        fresh["payload"]["rate_limits"]["secondary"]["used_percent"] = 0
        self.write(self.PATH % "99999999-2222-3333-4444-555555555555", [fresh], "a")
        self.assertEqual([q["left"] for q in self.ask("codex", state=self.state)["quotas"]], [100, 100])

    def test_nothing_yet(self):
        self.write(".codex/config.toml", 'model = "gpt-6.3-astra"\nmodel_reasoning_effort = "high"\n[profiles.x]\nmodel = "other"\n')
        s = self.ask("codex", "-")
        self.assertEqual((s["model"], s["effort"], s["input"]), ("GPT-6.3-Astra", "high", 0))
        self.assertEqual((s["level"], s["size"]), ([3, 5], 0))      # 模型表里没有它：档数按五档，总量不知道

    FAKE = """#!%s
import json, sys
for line in sys.stdin:
    m = json.loads(line)
    if m["method"] == "initialize":
        print("not json", flush=True)
        print(json.dumps({"method": "remoteControl/status/changed", "params": {}}), flush=True)
        print(json.dumps({"id": m["id"], "result": {}}), flush=True)
    elif m["method"] == "account/rateLimits/read":
        w = lambda used, minutes: {"usedPercent": used, "windowDurationMins": minutes, "resetsAt": 4e9}
        print(json.dumps({"id": m["id"], "result": RESULT}), flush=True)
"""

    def query(self, result):
        path = self.write("bin/codex", (self.FAKE % sys.executable).replace("RESULT", result))
        os.chmod(path, 0o755)
        return U.codex_query(path, {}, 10)

    def test_query(self):      # 请 Codex 自己查：格式和会话记录里的一样
        got = self.query('{"rateLimits": {"primary": w(1, 300)}, "rateLimitsByLimitId": {"other": {}, "codex": {"planType": "plus", "primary": w(100, 300), "secondary": w(76, 10080)}}}')
        self.assertEqual([(w["left"], w["minutes"]) for w in U.codex_quota(got, T0)], [(0, 300), (24, 10080)])
        got = self.query('{"rateLimits": {"primary": w(30, 10080), "secondary": None}}')
        self.assertEqual([(w["left"], w["minutes"]) for w in U.codex_quota(got, T0)], [(70, 10080)])
        self.assertFalse(self.query("None"))      # 没有登录
        path = self.write("bin/stuck", "#!/bin/sh\nexec sleep 30\n")
        os.chmod(path, 0o755)
        t = U.time.time()
        self.assertIsNone(U.codex_query(path, {}, 0.5))      # 一直不答就不等了
        self.assertLess(U.time.time() - t, 5)

    def test_latest(self):      # 记录和查到的取较新的；旧了才查，没查成就隔久一点
        started, limits = [], lambda used: {"primary": {"used_percent": used, "window_minutes": 300, "resets_at": T0 + 9999}}
        file, popen, find = os.path.join(self.home, "quota-codex.json"), U.subprocess.Popen, U.quota_file
        U.quota_file, U.subprocess.Popen = lambda agent: file, lambda *a, **k: started.append(a)

        def go(newest, now, ask=True):
            del started[:]
            got = U.codex_latest(self.home, newest, now, ask)
            return got and got[1]["primary"]["used_percent"], len(started)
        try:
            self.assertEqual(go(None, T0, False), (None, 0))
            self.assertEqual(go(None, T0), (None, 1))
            self.assertEqual(go(None, T0 + 2), (None, 0))      # 正在查
            self.assertEqual(go(None, T0 + 400), (None, 0))
            self.assertEqual(go(None, T0 + 901), (None, 1))      # 上次没查成
            U.save(file, {"asked": T0 + 901, "at": T0 + 905, "limits": limits(76)})
            self.assertEqual(go([T0, limits(57)], T0 + 910), (76, 0))
            self.assertEqual(go([T0 + 908, limits(80)], T0 + 910), (80, 0))      # 刚回复过，以记录为准
            self.assertEqual(go([T0, limits(57)], T0 + 1206), (76, 1))
            U.save(file, {"asked": T0 + 1206, "at": T0 + 1210, "limits": limits(76)})
            login = self.write("auth.json", "")
            os.utime(login, (T0 + 1300, T0 + 1300))
            self.assertEqual(go(None, T0 + 1301), (76, 1))      # 换过账号
            self.assertEqual(go(None, T0 + 1302), (76, 0))
        finally:
            U.quota_file, U.subprocess.Popen = find, popen

    def test_reset_query(self):
        path = os.path.join(self.home, "quota-codex.json")
        week = dict(used_percent=58, window_minutes=10080, resets_at=T0)
        limits = dict(primary=dict(used_percent=2, window_minutes=300, resets_at=T0 + 900), secondary=week)
        recent = [T0 - 2, limits]
        with patch.object(U, "quota_file", return_value=path), patch.object(U.subprocess, "Popen") as start:
            U.codex_latest(self.home, recent, T0 - 1, True)
            U.codex_latest(self.home, recent, T0, False)
            start.assert_not_called()
            got = U.codex_latest(self.home, recent, T0, True)
            self.assertEqual([q["left"] for q in U.codex_quota(got[1], T0)], [98, None])
            U.codex_latest(self.home, recent, T0 + 1, True)
            U.codex_latest(self.home, recent, T0 + 400, True)      # 失败后仍退避
            start.assert_called_once()
            U.save(path, dict(asked=T0, at=T0 + 2, limits=limits))      # 查询仍给旧窗口
            U.codex_latest(self.home, recent, T0 + 3, True)
            start.assert_called_once()
            limits["secondary"] = dict(week, used_percent=0, resets_at=T0 + U.WEEK)
            got = U.codex_latest(self.home, [T0 + 4, limits], T0 + 5, True)
            self.assertEqual(U.codex_quota(got[1], T0 + 5)[1]["left"], 100)

    def test_levels(self):      # 有几档、还没提问时的上下文总量，都从 Codex 的模型表里取；配置里写了总量的以配置为准
        self.write(".codex/models_cache.json", json.dumps({"models": [
            {"slug": "gpt-6.3-astra", "display_name": "GPT-6.3-Astra", "context_window": 200000, "effective_context_window_percent": 95,
             "supported_reasoning_levels": [{"effort": e} for e in ("low", "medium", "high", "xhigh", "max", "ultra", "persistent")]},
            {"slug": "small", "context_window": 1000, "supported_reasoning_levels": [{"effort": "low"}, {"effort": "high"}]}]}))
        self.write(".codex/config.toml", 'model = "gpt-6.3-astra"\nmodel_reasoning_effort = "xhigh"\n')
        s = self.ask("codex", "-")
        self.assertEqual((s["level"], s["size"]), ([4, 7], 190000))
        self.write(".codex/config.toml", 'model = "gpt-6.3-astra"\nmodel_reasoning_effort = "odd"\nmodel_context_window = 500_000 # 自己定的\n')
        s = self.ask("codex", "-", state=self.state)      # 提问之前换了设置，跟着换
        self.assertEqual((s["effort"], s["level"], s["size"]), ("odd", None, 475000))
        self.write(".codex/config.toml", 'model = "small"\nmodel_reasoning_effort = "high"\n')
        s = self.ask("codex", "-", state=self.state)
        self.assertEqual((s["level"], s["size"]), ([2, 2], 1000))
        self.write(self.PATH % SID, self.rows())      # 提问之后以记录为准
        s = self.ask("codex")
        self.assertEqual((s["model"], s["effort"], s["level"], s["size"]), ("GPT-6.3-Astra", "xhigh", [4, 7], 10000))


class Antigravity(Case):
    @staticmethod
    def pack(*pairs):
        def num(n):
            out = b""
            while n > 127:
                out, n = out + bytes([n & 127 | 128]), n >> 7
            return out + bytes([n])
        b = b""
        for k, v in pairs:
            b += num(k << 3) + num(v) if isinstance(v, int) else num(k << 3 | 2) + num(len(v)) + v
        return b

    def test_variant(self):
        """普通版、变体共用显示名和编号。标记跟着最近一次返回的 ID，逐次按型号计价。"""
        p = self.pack
        c = sqlite3.connect(self.write(".gemini/antigravity-cli/conversations/%s.db" % SID, ""))
        self.addCleanup(c.close)
        c.execute("CREATE TABLE gen_metadata (idx INTEGER, data BLOB)")
        c.execute("CREATE TABLE steps (idx INTEGER, step_type INTEGER, metadata BLOB)")

        def reply(idx, model):
            row = p((1, p((3, 1535), (4, p((2, 2000), (3, 500), (5, 8000))), (19, model), (21, b"Gemini Neon (XHigh)"))))
            c.execute("INSERT INTO gen_metadata VALUES (?, ?)", (idx, row))
            c.commit()
            return self.ask("antigravity", state=getattr(self, "state", None))

        self.assertNotIn("variant", reply(0, b"gemini-4-neon"))
        s = reply(1, b"gemini-4-neon-control")
        self.assertEqual((s["model"], s["variant"], s["level"], s["cost"], s["cost_guess"]),
                         ("Gemini Neon", "control", [4, 4], [["USD", .0294]], False))
        self.assertEqual(json.loads(self.state)["model"], "gemini-4-neon-control")
        old = dict(json.loads(self.state), v=6, missing=True, cost={})
        self.assertEqual(s, self.ask("antigravity", state=json.dumps(old)))
        live = ".local/state/rex-agent-dash/usage/antigravity-%s.model.json" % SID
        self.write(live, json.dumps({"model": "Gemini Neon (High)", "pid": os.getpid()}))
        self.assertEqual(self.ask("antigravity", state=self.state)["variant"], "control")
        self.write(live, json.dumps({"model": "Gemini Helium (High)", "pid": os.getpid()}))
        self.assertNotIn("variant", self.ask("antigravity", state=self.state))
        self.write(live, json.dumps({"model": "Gemini Neon (XHigh)", "pid": os.getpid()}))
        self.assertEqual(reply(2, b"gemini-neon-ss")["variant"], "ss")
        s = reply(3, b"gemini-4-neon")
        self.assertNotIn("variant", s)
        self.assertEqual(s["cost"], [["USD", .0588]])
        self.assertAlmostEqual(sum(map(sum, s["spend"])), .0588)
        self.assertEqual(s, self.ask("antigravity"))

    def test_counts(self):
        path = self.write(".gemini/antigravity-cli/conversations/%s.db" % SID, "")
        p = self.pack
        row = p((1, p((3, 1535), (4, p((2, 2000), (3, 500), (5, 8000))), (11, p((1, 1))), (12, p((1, 4))), (19, b"gemini-4-helium"), (21, b"Gemini Helium (XHigh)"))))
        c = sqlite3.connect(path)
        c.execute("CREATE TABLE gen_metadata (idx INTEGER, data BLOB, size INTEGER)")
        c.execute("CREATE TABLE steps (idx INTEGER, step_type INTEGER, metadata BLOB)")
        c.executemany("INSERT INTO gen_metadata VALUES (?, ?, 0)", [(0, row), (1, b"\xff\xff"), (2, row)])
        c.commit()
        s = self.ask("antigravity")
        self.assertEqual((s["input"], s["output"], s["cache_read"], s["speed"]), (4000, 1000, 16000, 100.0))
        self.assertEqual((s["model"], s["effort"], s["level"]), ("Gemini Helium", "xhigh", [4, 4]))
        self.assertEqual(s["cost"], [["USD", round((4000 * 1.5 + 16000 * .075 + 1000 * 7.5) / 1e6, 4)]])
        # 压缩对话的请求只记在步骤里；没压缩完的先不算，算过的不重复算
        fold = p((9, p((1, 1535), (2, 10000), (3, 4000), (5, 100000), (11, b"fold"))))
        c.executemany("INSERT INTO steps VALUES (?, ?, ?)", [(7, 15, fold), (8, 23, p((3, 5))), (9, 23, b"\xff\xff"), (10, 23, fold)])
        c.commit()
        for _ in range(2):
            s = self.ask("antigravity", state=self.state)
            self.assertEqual((s["input"], s["output"], s["cache_read"], s["used"]), (14000, 5000, 116000, 10000))
            self.assertEqual((s["cache_until"], s["misses"], s["folded"]), (None, 0, 1))      # 没有写明的时长
            self.assertEqual(s["cost"], [["USD", round((14000 * 1.5 + 116000 * .075 + 5000 * 7.5) / 1e6, 4)]])
        c.execute("INSERT INTO gen_metadata VALUES (3, ?, 0)", (row,))
        c.commit()
        c.close()
        self.assertEqual(self.ask("antigravity", state=self.state)["output"], 5500)

    def test_spend(self):
        """请求写出的头一步在哪条提问后面，就算哪条的。"""
        path = self.write(".gemini/antigravity-cli/conversations/%s.db" % SID, "")
        p, c = self.pack, sqlite3.connect(path)
        c.execute("CREATE TABLE gen_metadata (idx INTEGER, data BLOB, size INTEGER)")
        c.execute("CREATE TABLE steps (idx INTEGER, step_type INTEGER, metadata BLOB)")
        c.executemany("INSERT INTO steps VALUES (?, ?, ?)", [(i, 14 if i in (0, 200) else 15, b"") for i in (0, 1, 2, 200, 201)])
        for i, step in enumerate((1, 2, 201)):
            packed = p((1, step))[1:]
            c.execute("INSERT INTO gen_metadata VALUES (?, ?, 0)", (i, p((1, p((3, 1535), (4, p((2, 2000), (3, 500), (5, 8000))), (19, b"gemini-4-helium"))), (2, packed))))
        c.commit()
        c.close()
        self.assertEqual([len(x) for x in self.ask("antigravity")["spend"]], [2, 1])


class Pi(Case):
    PATH = ".pi/agent/sessions/--x--/2026-12-22T00-00-00-000Z_%s.jsonl" % SID

    def reply(self, at, took, out, provider="qoder-cn", model="DeepSeek-Flash", stop="stop", cost=0, **more):
        u = {"input": 1000, "output": out, "cacheRead": 9000, "cacheWrite": 0, "totalTokens": 10000 + out, "cost": {"total": cost}}
        return {"type": "message", "id": "a%d" % at, "timestamp": ts(at + took), "message": dict({
            "role": "assistant", "provider": provider, "model": model, "usage": u, "stopReason": stop, "timestamp": (T0 + at) * 1000, "thinkingLevel": "high"}, **more)}

    def start(self, provider="qoder-cn", model="DeepSeek-Flash", level="max"):
        return [{"type": "session", "version": 3, "id": SID, "timestamp": ts(0), "cwd": "/a/project"},
                {"type": "model_change", "id": "m", "timestamp": ts(0), "provider": provider, "modelId": model},
                {"type": "thinking_level_change", "id": "t", "timestamp": ts(0), "thinkingLevel": level}]

    def raw(self, relative, rows):      # Pi 写的 JSON 不带空格
        return self.write(relative, "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows))

    def models(self):
        self.write(".pi/agent/models-store.json", json.dumps({"openai": {"models": [
            {"id": "gpt-6.3-astra", "name": "GPT-6.3 Astra", "contextWindow": 272000, "reasoning": True, "thinkingLevelMap": {"off": None, "minimal": None, "xhigh": "xhigh", "max": "max"}}]}}))
        self.write(".pi/agent/qoder-cn-models-cache.json", json.dumps({"models": [
            {"id": "DeepSeek-Flash", "name": "DeepSeek-Flash", "provider": "qoder-cn", "contextWindow": 1000000, "reasoning": True,
             "thinkingLevelMap": {"off": "disabled", "minimal": None, "low": "low", "medium": None, "high": "high", "xhigh": None, "max": "max"}}]}))
        self.write(".pi/agent/models.json", json.dumps({"providers": {
            "local": {"models": [{"id": "plain", "reasoning": False}, {"id": "deep", "contextWindow": 64000, "reasoning": True}]},
            "qoder-cn": {"modelOverrides": {"DeepSeek-Flash": {"name": "DeepSeek V4.1 Flash"}}}}}))

    def test_counts(self):
        self.models()
        self.raw(self.PATH, self.start() + [
            self.reply(1, 2, 200, stop="toolUse"), {"type": "message", "message": {"role": "toolResult", "content": "x"}},
            self.reply(5, 3, 300), self.reply(9, 9, 500, stop="aborted")])      # 中断的不算速度，也不改上下文
        s = self.ask("pi")
        self.assertEqual((s["input"], s["output"], s["cache_read"], s["speed"]), (3000, 1000, 27000, 100.0))
        self.assertEqual((s["workspace"], s["model"], s["provider"], s["effort"], s["level"]), ("project", "DeepSeek V4.1 Flash", "qoder-cn", "high", [2, 3]))
        self.assertEqual((s["used"], s["size"], s["quotas"], s["balance"]), (10300, 1000000, [], None))
        self.assertEqual(s["cost"][0][0], "CNY")
        self.assertAlmostEqual(sum(map(sum, s["spend"])) * U.YUAN, s["cost"][0][1], 3)      # 折成美元
        ask = {"type": "message", "message": {"role": "user", "content": "x"}}
        self.raw(self.PATH, self.start() + [dict(ask, timestamp=ts(0)), self.reply(1, 2, 200), self.reply(4, 2, 200), dict(ask, timestamp=ts(20)), self.reply(21, 2, 200)])
        self.assertEqual([len(x) for x in self.ask("pi")["spend"]], [2, 1])

    def test_cost(self):      # 表里没有的用 Pi 自己算的；自动选模型的按实际用的那个；都没有就不给总数
        self.raw(self.PATH, self.start() + [self.reply(1, 1, 200, "x", "unheard-of", cost=0.5)])
        self.assertEqual(self.ask("pi")["cost"], [["USD", 0.5]])
        self.raw(self.PATH, self.start() + [self.reply(1, 1, 200, "x", "auto", responseModel="vendor/gpt-6.2-sol")])
        self.assertEqual(self.ask("pi")["cost"], [["USD", round((1000 * 2 + 9000 * .1 + 200 * 10) / 1e6, 4)]])
        self.raw(self.PATH, self.start() + [self.reply(1, 1, 200, "x", "unheard-of")])
        self.assertIsNone(self.ask("pi")["cost"])
        for spent, want in ((0.5, ([["USD", 0.5]], False)), (0, ([["USD", round((1000 * 8 + 9000 * .4 + 200 * 40) / 1e6, 4)]], True))):      # 有 Pi 算好的就不借
            self.raw(self.PATH, self.start() + [self.reply(1, 1, 200, "x", "gpt-6.9-astra", cost=spent)])
            s = self.ask("pi")
            self.assertEqual((s["cost"], s["cost_guess"]), want)

    def test_incremental(self):      # 分几次读和一次读完一样；换模型、压缩之后立刻反映出来
        self.models()
        rows = self.start() + [self.reply(1, 2, 200), self.reply(5, 3, 300)]
        self.raw(self.PATH, rows[:4])
        self.ask("pi")
        self.raw(self.PATH, rows)
        s = self.ask("pi", state=self.state)
        self.assertEqual(s, self.ask("pi"))
        rows += [{"type": "compaction", "id": "c", "timestamp": ts(9), "usage": {"input": 7, "output": 5, "cacheRead": 0, "cacheWrite": 0}},
                 {"type": "model_change", "id": "m2", "timestamp": ts(10), "provider": "openai", "modelId": "gpt-6.3-astra"}]
        self.raw(self.PATH, rows)
        s = self.ask("pi", state=self.state)
        self.assertEqual((s["input"], s["output"], s["used"], s["size"], s["model"], s["speed"], s["level"]), (2007, 505, None, 272000, "GPT-6.3 Astra", None, [3, 5]))

    def test_cache(self):
        """时长查价格表，官方没写的不标；用户可以自己写，不必连单价一起写。"""
        def look(model, provider="x", own=None, **usage):
            r = self.reply(10, 1, 200, provider, model)
            r["message"]["usage"].update(usage)
            self.raw(self.PATH, self.start(provider, model) + [r])
            s = self.ask("pi", prices=own)
            return s["cache_until"] and s["cache_until"] - T0, s["cache_gone"]
        self.assertEqual(look("kimi-k3"), (310, True))
        self.assertEqual(look("gpt-6.3-astra"), (1810, False))
        self.assertEqual(look("DeepSeek-Flash"), (None, True))
        self.assertEqual(look("claude-opus-5-6", cacheWrite=500), (310, True))
        self.assertEqual(look("claude-opus-5-6", cacheWrite=500, cacheWrite1h=500), (3610, True))
        self.assertEqual(look("DeepSeek-Flash", "qoder-cn", {"deepseek*": {"cache_minutes": 60}}), (3610, True))
        self.assertEqual(self.ask("pi", prices={"deepseek*": {"cache_minutes": 60}})["cost"], self.ask("pi")["cost"])
        rows = self.start() + [self.reply(1, 1, 200), self.reply(3, 1, 200)]
        rows[-1]["message"]["usage"].update(input=10000, cacheRead=0)
        self.raw(self.PATH, rows + [{"type": "compaction", "id": "c", "timestamp": ts(9)}])
        s = self.ask("pi")
        self.assertEqual((s["misses"], s["folded"]), (1, 1))

    def test_default(self):      # 还没提问：按设置里的来，项目里的优先；没有这一档就换成就近的
        self.models()
        conf = {"defaultProvider": "qoder-cn", "defaultModel": "DeepSeek-Flash", "defaultThinkingLevel": "medium"}
        path = self.write(".pi/agent/settings.json", json.dumps(conf))
        s = self.ask("pi", "-")
        self.assertEqual((s["model"], s["provider"], s["effort"], s["level"], s["size"], s["used"]), ("DeepSeek V4.1 Flash", "qoder-cn", "high", [2, 3], 1000000, 0))
        self.assertEqual((self.watch, s["cost"]), ([path], [["CNY", 0]]))
        self.write(".pi/agent/settings.json", json.dumps(dict(conf, modelThinkingLevels={"openai/gpt-6.3-astra": "max"})))
        self.write("p/.pi/settings.json", json.dumps({"defaultProvider": "openai", "defaultModel": "gpt-6.3-astra"}))
        s = self.ask("pi", "-", cwd=os.path.join(self.home, "p"))
        self.assertEqual((s["model"], s["effort"], s["level"]), ("GPT-6.3 Astra", "max", [5, 5]))
        self.raw(self.PATH, self.start("local", "plain", "off"))
        s = self.ask("pi")
        self.assertEqual((s["model"], s["effort"], s["size"]), ("plain", None, 128000))      # 不能思考的不写档位
        self.raw(self.PATH, self.start("local", "deep", "off"))
        s = self.ask("pi")
        self.assertEqual((s["effort"], s["level"], s["size"]), ("off", [0, 4], 64000))

    def test_reported(self):
        """还没提问时以 Pi 报来的为准，各窗格各算各的；换了随时跟上，有了记录就不再看。"""
        self.models()
        conf = self.write(".pi/agent/settings.json", json.dumps({"defaultProvider": "qoder-cn", "defaultModel": "DeepSeek-Flash"}))
        name = ".local/state/rex-agent-dash/usage/pi-%s.model.json"
        told, other = os.path.join(self.home, name % SID), SID.replace("1111", "9999")
        self.assertEqual((self.ask("pi")["provider"], self.watch), ("qoder-cn", [told, conf]))      # 还没报来也先盯着
        astra = {"provider": "openai", "model": "gpt-6.3-astra", "name": "GPT-6.3 Astra", "contextWindow": 272000, "reasoning": True,
                 "thinkingLevelMap": {"minimal": None, "xhigh": "xhigh", "max": "max"}, "effort": "xhigh"}
        self.write(name % SID, json.dumps(astra))
        s = self.ask("pi", state=self.state)
        self.assertEqual((s["model"], s["provider"], s["effort"], s["level"], s["size"], s["cost"]), ("GPT-6.3 Astra", "openai", "xhigh", [4, 5], 272000, [["USD", 0]]))
        self.assertEqual(self.watch, [told])
        self.write(name % other, json.dumps({"provider": "local", "model": "plain", "reasoning": False, "contextWindow": 64000, "effort": "off"}))
        s = self.ask("pi", other)
        self.assertEqual((s["model"], s["effort"], s["size"]), ("plain", None, 64000))
        self.ask("pi")
        self.write(name % SID, json.dumps(dict(astra, effort="low")))
        self.assertEqual(self.ask("pi", state=self.state)["effort"], "low")
        self.write(name % SID, "{")      # 写坏了就照设置来
        self.assertEqual(self.ask("pi", state=self.state)["provider"], "qoder-cn")
        self.write(name % SID, json.dumps(astra))
        self.ask("pi")
        path = self.raw(self.PATH, self.start() + [self.reply(1, 1, 200)])
        s = self.ask("pi", state=self.state)
        self.assertEqual((s["provider"], s["output"], self.watch), ("qoder-cn", 200, [path]))
        self.assertEqual(s, self.ask("pi"))

    def test_nothing_yet(self):
        s = self.ask("pi", "-")
        self.assertEqual((s["model"], s["effort"], s["size"], s["cost"]), (None, None, 0, []))


class Command(Case):      # 用户自定的查额度的命令
    WHO = {"AGENT": "pi", "PROVIDER": "p", "MODEL": "m", "SESSION": "", "CWD": ""}

    def run_once(self, command):
        self.path = os.path.join(self.home, "q.json")
        subprocess.run([sys.executable, "-I", os.path.join(ROOT, "usage.py"), "quota-command"], env=self.env, text=True, check=True,
                       input=json.dumps({"command": command, "path": self.path, "who": self.WHO}))
        with open(self.path, encoding="utf-8") as f:
            return json.load(f)

    def test_run(self):
        got = self.run_once("printf '[{\"minutes\":300,\"used\":24,\"resets_at\":%d}]' 1800000000")
        self.assertEqual(got["limits"], [{"minutes": 300, "left": 76, "resets_at": 1800000000, "label": None, "balance": None}])
        got = self.run_once(["/bin/sh", "-c", 'printf \'{"balance":"%s","limits":[{"minutes":43200,"left":40,"resets_at":"2027-01-01T00:00:00Z","label":"Plus","balance":2523}]}\' "$REX_DASH_PROVIDER/$REX_DASH_MODEL"'])
        self.assertEqual((got["balance"], got["limits"]), ("p/m", [{"minutes": 43200, "left": 40, "resets_at": 1798761600.0, "label": "Plus", "balance": 2523}]))
        at = got["at"]
        for bad in ("exit 3", "echo nonsense", "echo '[{\"left\":5}]'", ["/nowhere/at/all"], "echo 5", "echo '[5]'", "echo '[{\"minutes\":300,\"used\":\"x\"}]'"):      # 没跑成：留着上次的，记下原因
            got = self.run_once(bad)
            self.assertEqual((got["balance"], got["at"], bool(got["error"])), ("p/m", at, True), bad)
        got = self.run_once("echo '[]'")
        self.assertEqual((got["limits"], got["balance"], "error" in got), ([], None, False))

    def test_measure(self):      # 第一次在后台查，查完的下一轮就读得到；每个提供商和模型各存一份
        self.write(".pi/agent/settings.json", json.dumps({"defaultProvider": "x", "defaultModel": "y"}))
        command = 'echo "[{\\"minutes\\":300,\\"left\\":7}]"; echo "$REX_DASH_PROVIDER" >> "$HOME/ran"'
        ask = lambda **more: self.ask("pi", "-", quota=True, command=command, **more)
        self.assertEqual(ask()["quotas"], [])
        path = self.watch[-1]
        for _ in range(100):
            if "limits" in (U.load(path) or {}):
                break
            U.time.sleep(.05)
        self.assertEqual(ask()["quotas"], [{"left": 7, "resets_at": None, "minutes": 300, "label": None, "balance": None}])
        with open(os.path.join(self.home, "ran")) as f:
            self.assertEqual(f.read(), "x\n")      # 没旧就不再查
        self.assertEqual(self.ask("pi", "-", quota=False, command=command)["quotas"], [])
        self.write(".pi/agent/settings.json", json.dumps({"defaultProvider": "z", "defaultModel": "y"}))
        self.assertEqual(ask()["quotas"], [])
        self.assertNotEqual(self.watch[-1], path)
        for _ in range(100):
            if "limits" in (U.load(self.watch[-1]) or {}):
                break
            U.time.sleep(.05)

    def test_expired_balance(self):
        path = os.path.join(self.home, "quota-pi.json")
        pool = dict(minutes=43200, left=16, balance=160, resets_at=T0, label="M")
        saved = dict(U.custom_read(dict(limits=[pool, dict(minutes=300, left=0, balance=25)], balance="$5.20")), at=T0-10)
        U.save(path, saved)
        with patch.object(U, "quota_file", return_value=path), patch.object(U.subprocess, "Popen") as start:
            def read(at):
                qs, wallet, _ = U.custom_quotas("unused", 600, self.WHO, at)
                self.assertEqual((wallet, qs[1]["left"], qs[1]["balance"]), ("$5.20", 0, 25))
                return qs[0]
            self.assertEqual(read(T0-1), pool)
            start.assert_not_called()
            pending = dict(pool, left=None, balance=None)
            self.assertEqual(read(T0), pending)
            self.assertFalse(U.claim_query(path, saved, T0))      # 另一个窗格也读了上期的缓存
            self.assertEqual(read(T0+1), pending)
            U.save(path, dict(saved, asked=T0, at=T0+2))
            self.assertEqual(read(T0+3), pending)
            start.assert_called_once()
            new = dict(pool, left=100, balance=1000, resets_at=T0+3600)
            U.save(path, dict(saved, limits=[new, saved["limits"][1]], at=T0+4))
            self.assertEqual(read(T0+5), new)

    def test_pi_reset(self):
        command = "cat limits.json"
        for left in (43, 100, 97):
            self.write("limits.json", json.dumps([{"minutes": 10080, "left": left, "resets_at": 4000000000}]))
            self.ask("pi", "-", quota=True, command=command)
            path = self.watch[-1]
            for _ in range(100):
                saved = U.load(path) or {}
                if saved.get("at"):
                    break
                U.time.sleep(.05)
            self.assertEqual(self.ask("pi", "-", quota=True, command=command)["quotas"][0]["left"], left)
            U.save(path, dict(saved, at=0, asked=0))      # 下一轮到期


class Rules(unittest.TestCase):
    def test_variant_rates(self):
        p = U.Prices(None)
        for base in ("gemini-4-neon", "gemini-neon"):
            for suffix in ("control", "a", "s", "ss", "h", "r"):
                self.assertIs(p.rules("google/" + base + "-" + suffix), p.rules(base))
        self.assertIs(p.rules("gemini-3.8-flash-control"), p.rules("gemini-3.8-flash"))
        for other in ("gemini-4-neon-pro", "gemini-4-neon-control-extra", "gpt-6.3-astra-r", "claude-opus-5-6-control"):
            self.assertIsNone(p.rules(other))
        p = U.Prices({"gemini-4-neon": {"input": 1, "output": 2}, "gemini-4-neon-control": {"input": 3, "output": 4}})
        self.assertEqual(p.rules("gemini-4-neon-r")[0]["input"], 1)
        self.assertEqual(p.rules("gemini-4-neon-control")[0]["input"], 3)

    def test_book(self):      # 价格表本身：字段齐、没有两个模型抢同一个名字
        with open(os.path.join(ROOT, "prices.json"), encoding="utf-8") as f:
            book = json.load(f)
        seen = set()
        for m in book["models"]:
            for i in m["ids"]:
                self.assertNotIn(i, seen)
                seen.add(i)
            for r in m["rules"]:
                self.assertIn(r["currency"], ("USD", "CNY"))
                self.assertTrue({"input", "cacheRead", "output"} <= r.keys(), m["name"])
            self.assertNotIn("when", m["rules"][-1], m["name"] + " 要有一条不分时段的兜底")

    def test_borrow(self):
        """没有单价的新型号借同系列上一代的；系列、大小、快慢不同的不借。"""
        p = U.Prices({"mine-2": {"input": 1, "output": 1}, "mine-3": {"input": 2, "output": 2}, "mine-5": {"input": 3, "output": 3}})
        p.models += [([k], [k]) for k in ("claude-opus-5-5", "claude-opus-5-5:fast", "zz-4-flash", "zz-3.9", "zz-4-35b")]
        for name, want in {"mine-4": "mine-3", "mine-2.5-preview": "mine-2", "x/mine-9-20270101[1m]": "mine-5", "mine-1": "mine-2", "mine-4-pro": None, "mine": None,
                           "zz-4.1-flash": "zz-4-flash", "zz-4": "zz-3.9", "zz-3.10": "zz-3.9", "zz-5-35b": "zz-4-35b", "zz-5-70b": None}.items():
            got = p.borrow(name)
            self.assertIs(got, want and next(rules for ids, rules in p.models if want in ids), name)
        for name, kin in (("claude-opus-5-9", "claude-opus-5-6"), ("claude-opus-9-20280101", "claude-opus-5-6"), ("gpt-6.9-astra", "gpt-6.3-astra"),
                          ("doubao-seed-2-9-turbo-271212", "doubao-seed-2-2-turbo"), ("kimi-k9-flash", "kimi-k3.2-flash"), ("qwen9-35b-a3b", "qwen4-35b-a3b")):
            self.assertIsNone(p.rules(name))
            self.assertEqual(p.borrow(name), p.rules(kin), name)
        self.assertIsNone(p.borrow("gpt-oss-20b"))
        self.assertEqual((p.life("gpt-6.9-astra"), p.life("kimi-k9")), ((1800, False), None))      # 官方说以后都一样的才照搬

    def test_when(self):
        p = U.Prices({"m": {"input": 1, "output": 1, "cacheRead": 1}})
        p.models = [(["m"], [{"currency": "CNY", "input": 2, "output": 0, "when": {
            "weekdays": [1, 2, 3, 4, 5], "excludeDates": ["@cn-holidays"], "intervals": [{"start": "09:00", "end": "12:00"}]}},
            {"currency": "CNY", "input": 1, "output": 0}])]
        at = lambda text: U.stamp(text + "+08:00")
        million = lambda when: p.cost("m", at(when), 10 ** 6, 0, 0, 0, 0)[1]
        self.assertEqual(million("2026-12-22T10:00:00"), 2)      # 周二上午
        self.assertEqual(million("2026-12-22T12:00:00"), 1)
        self.assertEqual(million("2026-12-20T10:00:00"), 1)      # 周日
        self.assertEqual(million("2026-10-01T10:00:00"), 1)      # 国庆

    def test_long(self):
        p = U.Prices(None)
        short, long = p.cost("gpt-6.3-astra", T0, 272000, 0, 0, 0, 0)[1], p.cost("gpt-6.3-astra", T0, 272001, 0, 0, 0, 0)[1]
        self.assertAlmostEqual(long / short, 2, places=3)
        self.assertIsNone(p.cost("nobody-knows", T0, 1, 0, 0, 0, 0))
        self.assertEqual(p.cost("anthropic/claude-opus-5-6-20261101[1m]", T0, 10 ** 6, 0, 0, 0, 0), ("USD", 4))


class Quota(Case):
    def feed(self, agent, d, *command):
        return subprocess.run([sys.executable, "-I", os.path.join(ROOT, "quota.py"), agent, *command], env=self.env,
                              input=json.dumps(d), text=True, capture_output=True)

    def claude(self, sid, used, resets):
        return {"session_id": sid, "rate_limits": {"five_hour": {"used_percentage": used, "resets_at": resets}}}

    def left(self):
        q = self.ask("claude", "-")["quotas"]
        return q[0]["left"] if q else None

    def test_claude(self):
        soon = U.time.time() + 3600
        r = self.feed("claude", self.claude("a", 20, soon), "/bin/sh", "-c", "cat; exit 3")
        self.assertEqual(json.loads(r.stdout)["session_id"], "a")      # 原来的状态栏照常
        self.assertEqual(r.returncode, 3)
        self.assertEqual(self.left(), 80)
        for sid, used, resets, want in (
            ("b", 50, soon, 50),              # 另一场报来更新的
            ("a", 20, soon, 50),              # 闲着的一直重复旧数，不理
            ("c", 10, soon, 50),              # 头一回见，同一窗口里剩得还多：旧数
            ("a", 60, soon, 40),              # 它有了新消息
            ("d", 5, soon + 18000, 95),       # 窗口重置了
            ("b", 50, soon, 95),
        ):
            self.feed("claude", self.claude(sid, used, resets))
            self.assertEqual(self.left(), want, (sid, used))

    def test_early_reset(self):
        """五小时窗口往后移，周额度回升，周重置时刻不变。旧会话随后重报不能回滚。"""
        soon = round(U.time.time()) + 3600

        def report(agent, sid, short, week, end):
            if agent == "claude":
                d = self.claude(sid, 100 - short, soon + end)
                d["rate_limits"]["seven_day"] = {"used_percentage": 100 - week, "resets_at": soon + 86400}
            else:
                def window(left, delta):
                    reset = U.datetime.fromtimestamp(soon + delta, U.timezone.utc).isoformat()
                    return {"remaining_fraction": left / 100, "reset_time": reset}
                d = {"conversation_id": sid, "quota": {"gemini-5h": window(short, end), "gemini-weekly": window(week, 86400)}}
            self.feed(agent, d)
            return [w["left"] for w in self.ask(agent, "-")["quotas"]]

        for agent in ("claude", "antigravity"):
            with self.subTest(agent=agent):
                self.assertEqual(report(agent, "a", 93, 43, 0), [93, 43])
                self.assertEqual(report(agent, "b", 100, 100, 4200), [100, 100])
                self.assertEqual(report(agent, "a", 93, 43, 0), [100, 100])
                self.assertEqual(report(agent, "c", 91, 42, 0), [100, 100])
                self.assertEqual(report(agent, "b", 96, 94, 4200), [96, 94])
                self.assertEqual(report(agent, "a", 90, 41, 0), [96, 94])
                self.assertEqual(report(agent, "d", 97, 99, 8400), [97, 99])

    def test_refill_same_window(self):
        soon = round(U.time.time()) + 3600
        for sid, used, want in (("a", 60, 40), ("b", 0, 100), ("a", 60, 100), ("a", 5, 95), ("b", 0, 95)):
            self.feed("claude", self.claude(sid, used, soon))
            self.assertEqual(self.left(), want)
        self.feed("claude", self.claude("c", 0, 0))      # 缺少时刻的首次上报不能清掉倒计时
        self.assertEqual(self.left(), 95)

    def test_total(self):      # Claude Code 自己累计的总额，含不写进会话记录的请求
        path = os.path.join(self.home, ".local/state/rex-agent-dash/cost", SID + ".json")

        def feed(usd, sid=SID):
            self.feed("claude", {"session_id": sid, "cost": {"total_cost_usd": usd}})
        reply = Claude.reply(self, 1, 2, 200)
        self.write(Claude.PATH, [reply])
        alone = self.ask("claude")["cost"]
        self.assertIn(path, self.watch)      # 总额一变就重算
        feed(0)
        self.assertFalse(os.path.exists(path))
        feed(1.5)
        self.assertEqual(self.ask("claude")["cost"], [["USD", 1.5]])
        feed(9, "../x")      # 不像会话 ID 的不存
        feed(7, "another")
        feed(0.2)      # 没接上原来的数
        self.assertEqual(self.ask("claude")["cost"], [["USD", 1.5]])
        self.assertEqual(sorted(os.listdir(os.path.dirname(path))), sorted([SID + ".json", "another.json"]))
        own = {"claude-opus-5-6": {"input": 0, "cache_read": 0, "cache_write": 0, "cache_write_1h": 0, "output": 1000}}
        self.assertEqual(self.ask("claude", prices=own)["cost"], [["USD", 0.2]])      # 自定了单价，照自定的算
        self.write(Claude.PATH, [dict(reply, message=dict(reply["message"], model="claude-new-9"))])
        self.assertEqual(self.ask("claude")["cost"], [["USD", 1.5]])      # 单价表里还没有的新模型
        self.write(Claude.PATH, [reply, Claude.reply(self, 2, 3, 200, model="glm-5.4")])
        self.assertEqual([c[0] for c in self.ask("claude")["cost"]], ["USD", "CNY"])      # 混用别家的模型，照单价表算
        self.write(Claude.PATH, [reply])
        os.utime(path, (1, 1))
        feed(2, "third")      # 半年没动过的清掉
        self.assertFalse(os.path.exists(path))
        self.assertEqual(self.ask("claude")["cost"], alone)
        self.write(".local/state/rex-agent-dash/cost/%s.json" % SID, "坏的")
        self.assertEqual(self.ask("claude")["cost"], alone)
        feed(3)
        self.assertEqual(self.ask("claude")["cost"], [["USD", 3]])

    def test_told(self):
        """第一次回复之前，用 Claude Code 自己报的模型：设置里没写、本机也没有模型目录，照样认得出。"""
        def opening(model="", effort=None, window=1000000, **more):
            if model:
                self.feed("claude", dict({"session_id": SID, "model": {"id": model}, "effort": {"level": effort}, "context_window": {"context_window_size": window}}, **more))
            s = self.ask("claude")
            return s["model"], s["effort"], s["size"]
        self.write(".claude/settings.json", "{}")
        self.assertEqual(opening(), (None, None, 0))
        self.assertEqual(opening("claude-opus-5-6[1m]", "xhigh"), ("Opus 5.6", "xhigh", 400000))
        self.assertEqual(opening("claude-opus-5-6[1m]", cost={"total_cost_usd": 0.5}), ("Opus 5.6", "xhigh", 400000))      # 没报档位，留着原来的
        self.assertEqual(self.ask("claude")["cost"], [["USD", 0.5]])
        self.assertEqual(opening("claude-haiku-5-5", window=200000), ("Haiku 5.5", None, 200000))      # 换了模型，档位不沿用
        self.assertEqual(self.ask("claude")["cost"], [["USD", 0.5]])
        self.write(".claude/settings.json", json.dumps({"model": "opus", "effortLevel": "high"}))
        self.assertEqual(opening("claude-sonnet-5-6"), ("Sonnet 5.6", "high", 400000))      # 启动时另指定了模型，以报的为准
        self.assertTrue(self.ask("claude")["cache_lasts"])      # 还没读过缓存也知道会有时限，好留出位置
        self.assertEqual(opening("glm-5.4", window=128000)[::2], ("glm-5.4", 128000))      # 别家的模型
        self.write(Claude.PATH, [Claude.reply(self, 1, 2, 200, model="claude-opus-5-5")])
        self.assertEqual(self.ask("claude")["model"], "Opus 5.5")      # 有了回复以记录为准

    def test_claude_effort(self):
        self.write(Claude.PATH, [Claude.reply(self, 1, 2, 200)])
        before = self.ask("claude")
        for model, want in (("claude-opus-5-6[1m]", "xhigh"), ("claude-sonnet-5-6", "high")):
            self.feed("claude", {"session_id": SID, "model": {"id": model}, "effort": {"level": "xhigh"}})
            s = self.ask("claude", state=self.state)
            self.assertEqual((s["model"], s["effort"], s["cost"]), ("Opus 5.6", want, before["cost"]))

    def test_bad_input(self):
        r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "quota.py"), "claude", "/bin/cat"], env=self.env,
                           input="不是 JSON", text=True, capture_output=True)
        self.assertEqual((r.stdout, r.returncode), ("不是 JSON", 0))
        self.assertIsNone(self.left())

    def test_hand_over(self):
        """后面接着的命令像是直接被 agent 叫起来的：输入一字不差，父进程不变。"""
        d = dict(self.claude("a", 20, U.time.time() + 3600), padding="字" * 60000)
        r = self.feed("claude", d, "/bin/sh", "-c", "echo $PPID; cat")
        parent, _, rest = r.stdout.partition("\n")
        self.assertEqual((int(parent), json.loads(rest)), (os.getpid(), d))
        self.assertEqual(self.left(), 80)

    def test_account(self):
        def feed(sid, email, left, hours):
            reset = U.datetime.fromtimestamp(U.time.time() + hours * 3600, U.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            self.feed("antigravity", {"session_id": sid, "email": email, "quota": {"gemini-5h": {"remaining_fraction": left, "reset_time": reset}}})
            return self.ask("antigravity", "-")["quotas"][0]["left"]
        self.assertEqual(feed("a", "one@example.com", .1, 4), 10)
        self.assertEqual(feed("b", "one@example.com", .9, 2), 10)      # 同一个账号，更早的窗口是旧数
        self.assertEqual(feed("c", "two@example.com", .9, 2), 90)      # 换了账号，从头记
        with open(os.path.join(self.home, ".local/state/rex-agent-dash/quota-antigravity.json")) as f:
            self.assertNotIn("example.com", f.read())

    def test_expired(self):
        end = round(U.time.time()) - 60
        for agent in ("claude", "antigravity"):
            for when, left in ((end, None), (end+3600, 100)):
                used = 80 if when == end else 0
                reset = U.datetime.fromtimestamp(when, U.timezone.utc).isoformat()
                self.feed(agent, self.claude("a", used, when) if agent == "claude" else
                          {"session_id": "a", "quota": {"gemini-5h": {"remaining_fraction": 1-used/100, "reset_time": reset}}})
                self.assertEqual(self.ask(agent, "-")["quotas"], [dict(minutes=300, left=left, resets_at=when)])

    def test_antigravity(self):
        reset = U.datetime.fromtimestamp(U.time.time() + 3600, U.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        self.feed("antigravity", {"session_id": "a", "quota": {"gemini-5h": {"remaining_fraction": .4, "reset_time": reset},
                                                               "3p-5h": {"remaining_fraction": .9, "reset_time": reset}}})
        for label, want in (("Gemini Helium (High)", 40), ("Claude Opus 5.5 (Thinking)", 90)):
            self.write(".gemini/antigravity-cli/settings.json", json.dumps({"model": label}))
            self.assertEqual(self.ask("antigravity", "-")["quotas"][0]["left"], want)

    def test_antigravity_effort(self):
        """这轮请求还在用 High，用户已换到 XHigh。只换档位不该变动用量，也不需要另发提问。"""
        p = Antigravity.pack
        row = p((1, p((4, p((2, 2000), (3, 500))), (19, b"gemini-4-neon"), (21, b"Gemini Neon (High)"))))
        c = sqlite3.connect(self.write(".gemini/antigravity-cli/conversations/%s.db" % SID, ""))
        self.addCleanup(c.close)
        c.execute("CREATE TABLE gen_metadata (idx INTEGER, data BLOB)")
        c.execute("CREATE TABLE steps (idx INTEGER, step_type INTEGER, metadata BLOB)")
        c.execute("INSERT INTO gen_metadata VALUES (0, ?)", (row,))
        c.commit()
        before = self.ask("antigravity")
        self.assertEqual(before["level"], [3, 4])
        # 不同对话有不同的选择。没有额度、百分比恰好是整数也要认。
        self.feed("antigravity", {"conversation_id": SID, "session_id": "other", "model": {"display_name": "Gemini Neon", "effort": "xhigh"},
                                  "context_window": {"total_input_tokens": 5120, "used_percentage": 1}})
        self.feed("antigravity", {"session_id": "other", "model": {"display_name": "Gemini Neon (Low)"}})
        self.assertEqual(self.ask("antigravity", state=self.state), dict(before, effort="xhigh", level=[4, 4]))
        path = ".local/state/rex-agent-dash/usage/antigravity-%s.model.json" % SID
        self.assertIn(os.path.join(self.home, path), self.watch)
        c.execute("INSERT INTO gen_metadata VALUES (1, ?)", (row,))
        c.commit()
        s = self.ask("antigravity", state=self.state)
        self.assertEqual((s["level"], s["output"], s["cost"]), ([4, 4], 1000, [["USD", 0.027]]))
        self.assertEqual(s, self.ask("antigravity"))
        self.write(path, json.dumps({"model": "Gemini Neon (Low)", "pid": 99999999}))
        self.assertEqual(self.ask("antigravity", state=self.state)["level"], [3, 4])      # 已退出的进程报的档位不算
        self.assertEqual(self.ask("antigravity", "other")["level"], [1, 4])
        self.feed("antigravity", {"session_id": SID, "model": {"display_name": "Gemini Neon (High)"}})
        self.assertEqual(self.ask("antigravity")["level"], [3, 4])

    def test_antigravity_window(self):
        """总量是自动压缩的线，不是状态栏里写的模型上限；由百分比反推。"""
        def size(label, sid="-"):
            self.write(".gemini/antigravity-cli/settings.json", json.dumps({"model": label}))
            return self.ask("antigravity", sid)["size"]

        def feed(sid, label, used, percent):
            self.feed("antigravity", {"session_id": sid, "model": {"display_name": label}, "context_window": {
                "total_input_tokens": used, "context_window_size": 1048576, "used_percentage": percent}})
        helium, opus = "Gemini Helium (XHigh)", "Claude Opus 5.5 (High)"
        self.assertEqual((size(helium), size(opus)), (512000, 840000))
        for used, percent in ((0, 0), (900000, 100), (187361, 37)):      # 还没开始、封顶、取过整的都推不出
            feed("a", helium, used, percent)
            self.assertEqual(size(helium), 512000)
        feed(SID, helium, 187361, 187361 / 4000)
        feed("b", helium, 187361, 187361 / 3000)
        self.assertEqual((size(helium, SID), size(helium), size(opus)), (400000, 300000, 840000))      # 自己报过的优先，再看同一模型最近的
        feed(SID, "Gemini Helium (Low)", 0, 0)
        self.assertEqual(size(helium, SID), 400000)      # 只换档，没报新的压缩线，沿用自己原来的
        feed(SID, opus, 1000, 1000 / 7000)
        self.assertEqual((size(helium), size(helium, SID), size(opus, SID)), (300000, 700000, 700000))      # 换了模型，以该会话的选择为准


if __name__ == "__main__":
    unittest.main()

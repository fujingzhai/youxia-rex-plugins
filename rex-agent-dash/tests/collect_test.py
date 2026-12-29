"""用假的会话记录测 collect.py：python3 tests/collect_test.py"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "collect.py")
SID = "11111111-2222-3333-4444-555555555555"
TS = "2026-01-02T03:04:05.000Z"


class Collect(unittest.TestCase):
    def run_one(self, agent, relative, rows, sid=SID, extra=None):
        with tempfile.TemporaryDirectory() as home:
            files = dict(extra or {})
            if relative:
                files[relative] = rows
            for name, entries in files.items():
                path = os.path.join(home, name)
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, "w", encoding="utf-8") as f:
                    f.write("坏行\n" + "".join(json.dumps(r) + "\n" for r in entries))
            env = {k: v for k, v in os.environ.items()
                   if k not in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "PI_CODING_AGENT_DIR")}
            env.update(HOME=home, TZ="Asia/Shanghai")
            r = subprocess.run([sys.executable, "-I", SCRIPT, agent, sid], env=env,
                               capture_output=True, text=True, check=True)
        got = json.loads(r.stdout)
        self.sources = {os.path.basename(k): v for k, v in got.get("sources", {}).items()}
        if "error" not in got:
            self.times = [p["time"] for p in got["prompts"]]
        return got if "error" in got else [p["line"] for p in got["prompts"]]

    def test_claude(self):
        def user(uid, parent, content, **more):
            return dict({"type": "user", "uuid": uid, "parentUuid": parent, "timestamp": TS,
                         "message": {"role": "user", "content": content}}, **more)
        rows = [
            user("a", None, "第一问\n第二行"),
            user("b", "a", "改掉的分支"),
            user("c", "a", [{"type": "tool_result", "content": "结果"}]),
            user("d", "c", "系统塞的", isMeta=True),
            user("e", "d", "<command-name>/rex</command-name><command-args>开个标签</command-args>"),
            user("f", "e", "<command-name>/clear</command-name><command-args></command-args>"),
            {"type": "attachment", "uuid": "g", "parentUuid": "f", "timestamp": TS,
             "attachment": {"type": "queued_command", "prompt": "排队的一问"}},
            user("h", "g", "压缩摘要", isCompactSummary=True),
            user("i", "h", [{"type": "image"}]),
            user("s", "i", "子代理的话", isSidechain=True),
        ]
        self.assertEqual(self.run_one("claude", ".claude/projects/-x/%s.jsonl" % SID, rows),
                         ["第一问", "/rex 开个标签", "排队的一问", "[图片]"])

    def test_claude_compacted(self):
        def row(kind, uid, parent, text, **more):
            return dict({"type": kind, "uuid": uid, "parentUuid": parent, "timestamp": TS,
                         "message": {"role": kind, "content": text}}, **more)
        def boundary(uid, logical):
            return {"type": "system", "subtype": "compact_boundary", "uuid": uid, "parentUuid": None,
                    "logicalParentUuid": logical, "timestamp": TS}
        rows = [
            row("user", "a", None, "第一问"), row("assistant", "b", "a", "答"), row("user", "c", "b", "第二问"),
            row("assistant", "d", "c", "答"),
            boundary("x", "没写进文件的"), row("user", "s", "x", "摘要", isCompactSummary=True),
            row("user", "e", "s", "第三问"), row("assistant", "f", "e", "答"), row("user", "g", "f", "第四问"),
            row("assistant", "h", "g", "答"),
            row("assistant", "f", "a", "重写的一份"),
            boundary("y", "f"), row("user", "t", "y", "摘要", isCompactSummary=True), row("user", "i", "t", "第五问"),
        ]
        self.assertEqual(self.run_one("claude", ".claude/projects/-x/%s.jsonl" % SID, rows),
                         ["第一问", "第二问", "第三问", "第四问", "第五问"])

    def test_claude_background(self):
        path = ".claude/projects/-x/%s.jsonl"
        b, c = "b" * 8 + SID[8:], "c" * 8 + SID[8:]

        def ask(uid, parent, text):
            return dict(type="user", uuid=uid, parentUuid=parent, message={"content": text}, timestamp=TS)

        def link(a, b):
            return dict(type="continued-in", sessionId=a, continuedInSessionId=b)

        def source(a, b, via="fork"):
            return dict(type="derived-from", sessionId=b, sessions=[dict(id=a, via=via)])

        first = [ask("1", None, "开头"), ask("2", "1", "继续")]
        base = first + [link(SID, b)]
        self.assertEqual(self.run_one("claude", path % SID, base), ["开头", "继续"])
        self.assertEqual(self.sources[b + ".jsonl"], -1)
        # 新文件只带走最后一问，第二次转后台又换编号。中途撤回的一问不保留。
        middle = [source(SID, b), first[-1], ask("3", "2", "撤回"), ask("4", "2", "继续"), link(b, c)]
        last = [source(b, c), ask("5", None, "新问题")]
        more = {path % b: middle, path % c: last}
        for sid in (SID, b, c):
            self.assertEqual(self.run_one("claude", path % SID, base, sid, more), ["开头", "继续", "继续", "新问题"])
            self.assertEqual(len(self.sources), 3)
        # 不能凭来源串进普通分叉，更不能让记录内容指向任意路径。
        self.assertEqual(self.run_one("claude", path % SID, first, b, more), ["继续", "继续", "新问题"])
        self.assertEqual(self.run_one("claude", path % SID, base + [ask("6", "2", "原处续问")], extra=more),
                         ["开头", "继续", "原处续问"])
        for target in (SID, "../bad", None):
            self.assertEqual(self.run_one("claude", path % SID, first + [link(SID, target)]), ["开头", "继续"])
            self.assertEqual(len(self.sources), 1)

    def test_codex(self):
        def user(*texts):
            return {"type": "response_item", "timestamp": TS, "payload": {
                "type": "message", "role": "user", "content": [{"type": "input_text", "text": t} for t in texts]}}
        rows = [
            user("# AGENTS.md instructions for /x"), user("<environment_context>…"), user("第一问"),
            user("撤回的一问"), {"type": "event_msg", "payload": {"type": "thread_rolled_back", "num_turns": 1}},
            user('<image name=[Image #1] path="/a.png">', "</image>", "[Image #1] 看图"),
        ]
        self.assertEqual(self.run_one("codex", ".codex/sessions/2026/01/02/rollout-x-%s.jsonl" % SID, rows),
                         ["第一问", "[Image #1] 看图"])
        self.assertEqual(self.run_one("codex", ".codex/sessions/2026/01/02/rollout-x-%s.jsonl" % SID, rows, SID[:29]),
                         ["第一问", "[Image #1] 看图"])      # 从窗格标题里得来的编号只有前面一段

    def test_antigravity(self):
        rows = [
            {"type": "USER_INPUT", "created_at": TS,
             "content": "<USER_REQUEST>\n第一问\n</USER_REQUEST><ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>"},
            {"type": "MODEL", "content": "回答"},
        ]
        self.assertEqual(self.run_one(
            "antigravity", ".gemini/antigravity-cli/brain/%s/.system_generated/logs/transcript_full.jsonl" % SID, rows),
            ["第一问"])
        base = ".gemini/antigravity-cli/brain/%s/.system_generated/logs/" % SID
        self.assertEqual(self.run_one("antigravity", base + "transcript.jsonl", rows), ["第一问"])
        self.assertEqual(self.sources["transcript_full.jsonl"], -1)
        full = rows + [dict(type="USER_INPUT", content="第二问", created_at=TS)]
        self.assertEqual(self.run_one("antigravity", base + "transcript.jsonl", rows,
                                      extra={base + "transcript_full.jsonl": full}), ["第一问", "第二问"])

    def test_pi(self):
        def entry(uid, parent, role, text):
            return {"type": "message", "id": uid, "parentId": parent, "timestamp": TS,
                    "message": {"role": role, "content": [{"type": "text", "text": text}]}}
        rows = [{"type": "session", "id": SID}, entry("a", None, "user", "第一问"), entry("b", "a", "user", "走过的岔路"),
                entry("c", "a", "assistant", "回答"), entry("d", "c", "user", "第二问")]
        self.assertEqual(self.run_one("pi", ".pi/agent/sessions/--x--/t_%s.jsonl" % SID, rows), ["第一问", "第二问"])

    def test_pi_background(self):
        rows = [
            dict(type="session", id=SID),
            dict(type="message", id="a", message=dict(role="user", content="第一问")),
            dict(type="message", id="b", parentId="a", message=dict(role="toolResult", toolName="bg_run", content="任务")),
            dict(type="custom_message", id="c", parentId="b", content="完成"),
            dict(type="message", id="d", parentId="c", message=dict(role="assistant", content="答")),
            dict(type="message", id="e", parentId="d", message=dict(role="user", content="第二问")),
        ]
        self.assertEqual(self.run_one("pi", ".pi/agent/sessions/--x--/t_%s.jsonl" % SID, rows), ["第一问", "第二问"])

    def test_broken_emoji(self):
        rows = [{"type": "user", "uuid": "a", "parentUuid": None, "message": {"content": "残缺 \ud83d 表情"}}]
        self.assertEqual(self.run_one("claude", ".claude/projects/-x/%s.jsonl" % SID, rows), ["残缺 ? 表情"])

    def test_time(self):
        def user(uid, stamp):
            return {"type": "user", "uuid": uid, "parentUuid": None, "timestamp": stamp, "message": {"content": uid}}
        rows = [user(k, t) for k, t in (("a", "2026-01-02T17:24:00.992Z"), ("b", "2026-01-02T17:24:00Z"),
                                        ("c", "2026-01-02T17:24:00+08:00"), ("d", None), ("e", "乱写的"))]
        for a, b in zip(rows, rows[1:]):
            b["parentUuid"] = a["uuid"]
        self.run_one("claude", ".claude/projects/-x/%s.jsonl" % SID, rows)
        self.assertEqual(self.times, ["2026-01-03 01:24", "2026-01-03 01:24", "2026-01-02 17:24", None, None])

    def test_missing(self):
        self.assertIn("找不到", self.run_one("pi", None, [])["error"])


if __name__ == "__main__":
    unittest.main()

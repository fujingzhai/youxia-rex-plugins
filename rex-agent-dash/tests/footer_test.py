"""测底栏：数字与大纲一致、只在组与组之间折行、大纲一开就空、接管与还原。python3 tests/footer_test.py"""
import fcntl
import json
import os
import random
import re
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest
from unittest.mock import patch

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.dont_write_bytecode = True
import footer as F
import takeover as T
import usage as U

LUA = shutil.which("luajit") or shutil.which("lua")
NOW = 1800000000
SID = "11111111-2222-3333-4444-555555555555"
MODELS = ["Opus 5.6", "GPT-6.3-Astra", "Gemini Helium", "Kimi-K3.2-Flash", "GLM-6.1", "seed-3-pro", "hy4-turbo", "某个模型", "x"]
SETTINGS = [{}, {"quota": "used", "context": "used", "effort": "text"},
            {"labels": {"context": "CTX", "five_hour": "H", "week": "W", "cost": "API", "input": "IN"}, "names": {"Opus 5.6": "欧帕斯", "qoder-cn": "Qoder"}},
            {"show": {"cache_read": False, "speed": False, "provider": False, "week": False}}, {"show": ["cache_read", "cost", "balance"]},
            {"show": ["cache_left", "cache_miss", "output"]}, {"show": {"input": False, "cache_hit": False, "compact": False}, "labels": {"cache_left": "余", "cache_read": "R"}}]


def lua(v):
    if isinstance(v, dict):
        return "{" + ",".join("[%s]=%s" % (json.dumps(k, ensure_ascii=False), lua(x)) for k, x in v.items() if x is not None) + "}"
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(map(lua, v)) + "}"
    return json.dumps(v, ensure_ascii=False)


def usage(r):
    level = r.randint(2, 7)
    return {"model": r.choice(MODELS + [None]), "provider": r.choice([None, "qoder-cn"]), "effort": r.choice(["low", "medium", "high", "xhigh", "max", "ultra", "off"]),
            "level": r.choice([None, [r.randint(0, level), level]]), "input": r.choice([0, r.randint(1, 10 ** r.randint(1, 9))]),
            "output": r.randint(0, 10 ** r.randint(1, 9)), "cache_read": r.choice([0, r.randint(1, 10 ** r.randint(1, 9))]),
            "cache_until": r.choice([None, NOW - 5, NOW, NOW + 30, NOW + r.randint(60, 3600)]), "cache_gone": r.random() < 0.7, "misses": r.choice([0, 1, 12]), "folded": r.choice([0, 3]), "cost_guess": r.random() < 0.3,
            "speed": r.choice([None, round(r.random() * 200, 1)]), "used": r.choice([None, r.randint(0, 500000)]), "size": r.choice([0, 400000, 1048576]),
            "cost": r.choice([None, [["USD", 0]], [["USD", round(r.random() * 10 ** r.randint(0, 4), 4)]], [["USD", 3.5], ["CNY", round(r.random() * 200, 4)]]]),
            "balance": r.choice([None, "$5.20", 2523, 12.5, 123456]),
            "quotas": [{"minutes": m, "left": r.randint(0, 100), "resets_at": NOW + r.choice([-5, 30, r.randint(60, 86400 * 12)]), "balance": r.choice([None, 2523])}
                       for m in r.sample([300, 720, 10080, 43200], r.randint(0, 2))]}


def text(rows):
    return ["".join(s[0] for s in row) for row in rows]


class Numbers(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        r, cls.cases = random.Random(7), []
        for options in SETTINGS:
            us = [usage(r) for _ in range(300)]
            asked = "\n".join([lua({"settings": options})] + [lua(dict(u, who="pi", now=NOW)) for u in us]) + "\n"
            got = subprocess.run([LUA, os.path.join(ROOT, "tests", "items.lua")], input=asked, capture_output=True, text=True, check=True).stdout.splitlines()
            head = json.loads(got[0])
            own = head["agents"]["pi"]
            own["names"] = own["names"] or {}
            cls.cases += [(u, own, head["rules"], json.loads(line)) for u, line in zip(us, got[1:])]

    def test_same_as_outline(self):
        """文字和颜色都与大纲一样。"""
        for u, own, rules, want in self.cases:
            colors = {name: v for name, v in own["colors"]["dark"].items()}
            for name in colors:
                if isinstance(colors[name], str):
                    colors[name] = "#" + ("%06x" % (abs(hash(name)) % 0xffffff))      # 颜色各不相同才分得清
            fake = dict(own, colors={"dark": colors})
            model, nums, gauges, money = F.groups(u, fake, rules, True, NOW)
            named = {v: k for k, v in colors.items() if isinstance(v, str)}
            words = [w for w in want if isinstance(w, str) and w]
            shown = "".join(s[0] for part in (model, nums, F.bars(gauges, 0), money) for s in part).replace(" ", "")
            for w in words:
                if re.match(r"(model|effort)_|\d/\d$", w) or w in colors:
                    continue
                self.assertIn(w.replace(" ", ""), shown, (u, want))
            mine = [named[s[1]] for part in (nums, F.bars(gauges, 0), money) for s in part if s[1] and s[1] in named and named[s[1]] != "dim"]
            theirs = [w for w in words if w in ("red", "orange", "yellow", "green", "teal")]
            self.assertEqual([c for c in mine if c in ("red", "orange", "yellow", "green", "teal")], theirs, (u, want))
            if model and any(w.startswith("model_") for w in words):
                self.assertEqual(model[0][1], F.blend(colors[next(w for w in words if w.startswith("model_"))], 0))
            if any(re.match(r"\d/\d$", w) for w in words) and "/" in shown + "/":
                at, of = map(int, next(w for w in words if re.match(r"\d/\d$", w)).split("/"))
                if of > 1:
                    self.assertEqual((sum(s[0] in "●◉" for s in model), sum(s[0] in "●◉○" for s in model)), (at, of))

    def test_pending(self):
        u, own, rules, _ = self.cases[0]
        pool = dict(minutes=43200, label="M", left=16, balance=160, resets_at=NOW)
        for mode in ("left", "used"):
            def line(q, at=NOW):
                sample = dict(u, balance="$5.20", quotas=[q])
                _, _, g, m = F.groups(sample, dict(own, quota=mode), rules, True, at)
                self.assertIn("$5.20", text([m])[0])
                return text([F.bars(g[-1:], 0)])[0]
            self.assertIn("(160)", line(pool, NOW-1))
            self.assertEqual(line(pool), "M --")
            self.assertEqual(line(dict(pool, left=None, balance=None)), "M --")
            self.assertIn("(160)", line(dict(pool, resets_at=None)))
            new = dict(pool, left=100, resets_at=NOW+3600, balance=1000)
            self.assertEqual(line(new), "M %d 1h0m(1000)" % (100 if mode == "left" else 0))

    def test_variant(self):
        u, own, rules, _ = self.cases[0]
        u = dict(u, model="Gemini Neon", variant="control", provider=None)
        own = dict(own, names={"Gemini Neon": "Neon"})
        self.assertTrue(text(F.groups(u, own, rules, True, NOW)[:1])[0].startswith("Neon [control]"))

    def test_layout(self):
        """由宽到窄；同一组的内容不拆开；两行差不多长，中间不留大段空白。"""
        for u, own, rules, _ in self.cases:
            parts = F.groups(u, own, rules, True, NOW)
            sizes = F.sizes(*parts)
            widths = [s["width"] for s in sizes]
            self.assertEqual(widths, sorted(set(widths), reverse=True))
            squash = lambda part: "".join(s[0] for s in part).replace(" ", "").replace("━", "").replace("─", "")
            whole = [squash(p) for p in (parts[0], parts[1], F.bars(parts[2], 0), parts[3])]
            for s in sizes:
                rows = text(s["rows"])
                self.assertEqual(max(map(F.width, rows)), s["width"])
                self.assertLessEqual(len(rows), 4)
                self.assertNotRegex("".join(rows), " {8}")
                if s is not sizes[-1] or len(sizes) == 1:
                    flat = [squash([[r]]) for r in rows]
                    self.assertEqual("".join(flat), "".join(whole))
                    for w in whole:
                        self.assertTrue(any(w in f for f in flat), (rows, w))
        u = dict(self.cases[0][0], model="Opus 5.6", provider=None, effort="xhigh", level=[4, 5], input=1900000, output=641000, cache_read=63000000, speed=89, used=164000,
                 size=400000, cost=[["USD", 44.32]], cost_guess=False, cache_until=None, misses=0, folded=0, balance=None, quotas=[{"minutes": 300, "left": 82, "resets_at": NOW + 15400}, {"minutes": 10080, "left": 62, "resets_at": NOW + 324500}])
        sizes = F.sizes(*F.groups(u, self.cases[0][1], self.cases[0][2], True, NOW))
        self.assertEqual(len(F.pick(sizes, 148)), 1)
        half = text(F.pick(sizes, 73))
        self.assertEqual(len(half), 2)
        self.assertLessEqual(abs(F.width(half[0]) - F.width(half[1])), 3)
        self.assertEqual(len(F.pick(sizes, 40)), 3)
        self.assertEqual(F.pick(sizes, 5), [])
        self.assertLessEqual(len(F.pick(sizes, 40, 2)), 2)

    def test_codex_three_panes(self):
        """39 列的窗格只够写三行、每行 35 格。额度、倒计时和费用不能被挤到第四行。"""
        _, own, rules, _ = self.cases[0]
        u = dict(model="GPT-6.3-Astra", effort="high", level=[4, 7], input=27000, cache_read=279000, cache_until=NOW + 1680,
                 output=3600, speed=28, used=38000, size=475000, cost=[["USD", 0.50]],
                 quotas=[dict(minutes=10080, left=65, resets_at=NOW + 224400)])
        for double in (False, True):
            if double:
                u["quotas"].insert(0, dict(minutes=300, left=32, resets_at=NOW + 9300))
            args = F.groups(u, own, rules, True, NOW)
            for columns in (150, 80, 39, None, 39, 80):
                for bar in (True, False):
                    with self.subTest(columns=columns, double=double, bar=bar):
                        rows = F.codex_rows(*args, bar=bar, columns=columns, limit=3)
                        self.assertLessEqual(max(map(F.span, rows)), (columns or 39) - 4)
                        self.assertEqual(len(rows), 1 if columns == 150 else 2 if columns == 80 else 3)
                        flat = "".join(text(rows)).replace(" ", "").replace("━", "")
                        expected = "".join(s[0] for p in (args[0], args[1], F.bars(args[2], 0), args[3]) for s in p)
                        self.assertEqual(flat, expected.replace(" ", "").replace("━", ""))
                        last = text(rows)[-1]
                        self.assertIn("65 2d14h", last)
                        self.assertIn("≈$0.50", last)
                        if double:
                            self.assertIn("32 2h35m", last)
                        if columns in (39, None):
                            self.assertEqual(last.count("━"), 6 if bar and not double else 0)
                        elif bar:
                            self.assertIn("━━━━", last)
            # 另有一行 Canary 提醒时，优先保留数字。
            rows = F.codex_rows(*args, columns=39, limit=2)
            self.assertEqual(len(rows), 2)
            self.assertIn("↑27k", text(rows)[0])
            self.assertIn("≈$0.50", text(rows)[1])

        # 三项都是三位数，费用放不进末行，上移到模型旁边。
        u.update(used=0, cost=[["USD", 10.50]])
        for q in u["quotas"]:
            q["left"] = 100
        rows = text(F.codex_rows(*F.groups(u, own, rules, True, NOW), columns=39, limit=3))
        self.assertIn("≈$10.50", rows[0])
        self.assertIn("100 475k 100 2h35m 100 2d14h", rows[-1])

    def test_codex_limits(self):
        for u, own, rules, _ in self.cases:
            rows = F.codex_rows(*F.groups(u, own, rules, True, NOW), columns=39, limit=3)
            self.assertLessEqual(len(rows), 3)
            self.assertTrue(all(F.span(r) <= 35 for r in rows), text(rows))


class Home(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)      # 先登记的后做，那时进程都停了
        self.home = home.name
        self.env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "XDG_STATE_HOME", "PI_CODING_AGENT_DIR", "REX_BLOCK", "CLAUDE_JOB_DIR", "AGENT_DASH_MIN_COLS", "AGENT_DASH_TONE", "COLORFGBG")}
        self.env["HOME"] = self.home
        head = subprocess.run([LUA, os.path.join(ROOT, "tests", "items.lua")], input=lua({"settings": {}}) + "\n", capture_output=True, text=True, check=True).stdout
        self.settings = json.loads(head)
        self.write(".local/state/rex-agent-dash/settings.json", head)
        self.write(".local/state/rex-agent-dash/tone", "dark")

    def spawn(self, *args, **more):
        """连同它起的子进程一起停掉。"""
        p = subprocess.Popen([sys.executable, "-I", os.path.join(ROOT, "footer.py"), *args], stdout=subprocess.PIPE, text=True, start_new_session=True, **more)

        def stop():
            os.killpg(p.pid, signal.SIGKILL)
            p.wait()
            for f in (p.stdin, p.stdout):
                if f:
                    f.close()
        self.addCleanup(stop)
        return p

    def terminal(self, *args, **more):
        """像 agent 那样占着一个终端，再起底栏程序。返回进程，和改终端列数的函数。"""
        master, slave = os.openpty()
        self.addCleanup(os.close, master)

        def resize(columns):
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 40, columns, 0, 0))
        resize(120)
        stand = "import fcntl,subprocess,sys,termios; fcntl.ioctl(%d, termios.TIOCSCTTY, 0); sys.exit(subprocess.call([sys.executable, '-I', *sys.argv[1:]]))" % slave
        p = subprocess.Popen([sys.executable, "-c", stand, os.path.join(ROOT, "footer.py"), *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             text=True, start_new_session=True, pass_fds=[slave], **more)
        os.close(slave)

        def stop():
            os.killpg(p.pid, signal.SIGKILL)
            p.wait()
            p.stdin.close()
            p.stdout.close()
        self.addCleanup(stop)
        return p, resize

    def write(self, relative, content):
        path = os.path.join(self.home, relative)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(content if isinstance(content, str) else json.dumps(content, ensure_ascii=False, indent=2) + "\n")
        return path

    def read(self, relative):
        with open(os.path.join(self.home, relative), encoding="utf-8") as f:
            return f.read()

    def beside(self, **panes):
        self.write(".local/state/rex-agent-dash/open.json", {"panes": panes})

    def claude(self, n):
        rows = [{"type": "assistant", "timestamp": "2026-12-23T00:00:%02d.000Z" % i, "message": {"id": "m%d" % i, "model": "claude-opus-5-6",
                 "usage": {"input_tokens": 1000, "output_tokens": 10}}} for i in range(n)]
        self.write(".claude/projects/-x/%s.jsonl" % SID, "".join(json.dumps(r) + "\n" for r in rows))


class Watch(Home):
    def test_reset_wakes_idle_feed(self):
        with patch.dict(os.environ, XDG_STATE_HOME=self.home), patch.object(F.time, "time", return_value=NOW) as clock:
            feed = F.Feed("pi", SID, block="")
            feed.born = True
            result = dict(state="{}", watch=[], status=dict(quotas=[dict(minutes=300, left=16, resets_at=NOW+10)]))
            with patch.object(feed, "config", return_value=self.settings), patch.object(U, "measure", return_value=result) as read:
                self.assertTrue(feed.refresh())
                for delta, count in ((9, 1), (10, 2), (15, 2)):
                    clock.return_value = NOW + delta
                    feed.refresh()
                    self.assertEqual(read.call_count, count)

    def test_renew(self):
        """检查沿用底栏的状态文件，旧对话、缺文件或符号链接都不刷新。"""
        file = os.path.join(self.home, "side '中文'.json")
        body = b'{"panes":{"b":"new"}}\n'
        old = time.time() - 600

        def run(expected):
            return subprocess.run([sys.executable, "-IS", os.path.join(ROOT, "renew.py"), file],
                                  input=expected, capture_output=True, timeout=5).returncode

        self.assertEqual(run(body), 3)
        self.assertFalse(os.path.exists(file))
        with open(file, "wb") as out:
            out.write(body)
        os.utime(file, (old, old))
        before = os.stat(file)
        self.assertEqual(run(body[:-1]), 3)
        self.assertEqual(os.stat(file).st_mtime_ns, before.st_mtime_ns)
        self.assertEqual(run(body), 0)
        end = time.monotonic() + 3
        while os.stat(file).st_mtime_ns == before.st_mtime_ns and time.monotonic() < end:
            time.sleep(0.01)
        self.assertGreater(os.stat(file).st_mtime_ns, before.st_mtime_ns)
        self.assertEqual(os.stat(file).st_ino, before.st_ino)
        with open(file, "rb") as f:
            self.assertEqual(f.read(), body)
        os.rename(file, file + ".saved")
        os.symlink(file + ".saved", file)
        self.assertEqual(run(body), 3)

    def start(self, block="b"):
        return self.spawn("watch", "claude", SID, env=dict(self.env, REX_BLOCK=block))

    @staticmethod
    def until(p, ok):
        end = time.time() + 15
        while time.time() < end:
            view = json.loads(p.stdout.readline())
            if ok(view):
                return view
        raise AssertionError("等不到")

    def test_follow(self):
        """新对话有了记录就跟上；大纲一开就空，一关就回来。"""
        p = self.start()
        self.until(p, lambda v: v["show"])
        self.claude(3)
        self.until(p, lambda v: v["show"] and v["sizes"] and "↑3.0k" in text(v["sizes"][0]["rows"])[0])
        begin = time.time()
        self.beside(b=SID)
        self.until(p, lambda v: not v["show"])
        self.assertLess(time.time() - begin, 0.6)
        self.beside(other=SID)
        view = self.until(p, lambda v: v["show"])
        self.assertIn("↑3.0k", text(view["sizes"][0]["rows"])[0])

    def test_background(self):
        """后台任务继承的窗格编号不作数：只看自己这场对话旁边有没有大纲，也不替那个窗格登记。"""
        p = self.spawn("watch", "claude", SID, env=dict(self.env, REX_BLOCK="b", CLAUDE_JOB_DIR="/x/jobs/abcdef01"))
        self.until(p, lambda v: v["show"])
        self.beside(other=SID)
        self.until(p, lambda v: not v["show"])
        self.beside(b="另一场")
        self.until(p, lambda v: v["show"])
        self.assertFalse(os.path.exists(os.path.join(self.home, ".local/state/rex-agent-dash/seats/b.json")))
        # 刚换了对话，大纲晚一点才认出来：第一份就该是让位的，不闪
        p = self.spawn("watch", "claude", SID, env=dict(self.env, CLAUDE_JOB_DIR="/x/jobs/abcdef01"))
        time.sleep(0.4)
        self.beside(b=SID)
        self.assertEqual(self.until(p, lambda v: True), {"show": False})

    def test_narrow(self):
        """窄过开终端的程序给的列数就让出来，宽了回来；没给或给得不对就不限。"""
        self.claude(3)
        p, resize = self.terminal("watch", "claude", SID, env=dict(self.env, AGENT_DASH_MIN_COLS="60"))
        self.until(p, lambda v: v["show"] and v["sizes"])
        for columns, shown in ((59, False), (60, True), (41, False), (120, True)):
            resize(columns)
            begin = time.time()
            self.until(p, lambda v: v["show"] == shown)
            self.assertLess(time.time() - begin, 1)
        for more in ({}, {"AGENT_DASH_MIN_COLS": "宽"}):
            p, resize = self.terminal("watch", "claude", SID, env=dict(self.env, **more))
            resize(20)
            self.until(p, lambda v: v["show"] and v["sizes"])

    def test_tone(self):
        """开终端的程序说现在是深是浅，就照它的；没说的照旧。"""
        tone = self.write("tone", "light")
        self.claude(3)

        def colors(view):
            return {color for s in view["sizes"] for row in s["rows"] for _, color, _ in row if color}
        plain = self.until(self.start(), lambda v: v["show"] and v["sizes"])
        p = self.spawn("watch", "claude", SID, env=dict(self.env, AGENT_DASH_TONE=tone))
        light = self.until(p, lambda v: v["show"] and v["sizes"])
        self.assertNotEqual(colors(light), colors(plain))
        self.write("tone", "dark")      # 中途换了，不用重开
        self.assertEqual(colors(self.until(p, lambda v: colors(v) != colors(light))), colors(plain))
        os.unlink(tone)      # 文件没了，看启动时给的
        for given, expected in (("0;15", light), ("15;0", plain), ("", plain)):
            p = self.spawn("watch", "claude", SID, env=dict(self.env, AGENT_DASH_TONE=tone, COLORFGBG=given))
            self.assertEqual(colors(self.until(p, lambda v: v["show"] and v["sizes"])), colors(expected))

    def test_off(self):
        """设置里关掉、或大纲那边早就不在了。"""
        self.settings["agents"]["claude"]["footer"] = False
        self.write(".local/state/rex-agent-dash/settings.json", self.settings)
        self.assertEqual(self.until(self.start(), lambda v: True), {"show": False})
        self.settings["agents"]["claude"]["footer"] = True
        self.write(".local/state/rex-agent-dash/settings.json", self.settings)
        self.beside(b=SID)
        old = time.time() - 600
        os.utime(os.path.join(self.home, ".local/state/rex-agent-dash/open.json"), (old, old))
        self.assertTrue(self.until(self.start(), lambda v: True)["show"])


class Entries(Home):
    def test_click_canary(self):
        """只确认当前窗口中按下和松开都命中的一条。旧包装器继续给出命令。"""
        C = F.canary
        block, pid = "block:abc", 321
        cache = ".codex/codex-canary/state/threads/thread-%s.json" % SID
        self.write(cache, {"sessionId": SID, "status": "OK", "pending": {"status": "DEGRADED", "at": "first"}})
        self.write(".codex/codex-canary/runtime/bin/codex-canary.mjs", "")
        self.write(".local/state/rex-agent-dash/seats/abc.json", {"agent": "codex", "sid": SID, "pid": pid})
        calls = []
        def invoke(args, **kwargs):
            if args[0] == "rex":
                self.assertEqual(args[4], block)
                return subprocess.CompletedProcess(args, 0, json.dumps({"content": "  " + row}))
            calls.append(args)
        with patch.dict(os.environ, self.env, clear=True), patch.object(C.shutil, "which", return_value="installed"), \
                patch.object(C.os, "get_terminal_size", return_value=os.terminal_size((100, 40))), patch.object(C.subprocess, "run", invoke):
            self.assertIn("$codex-canary ack", C.line(SID, block, pid)[0])
            button = C.Click(block, pid)
            self.assertIn("$codex-canary ack", C.line(SID, block, pid + 1)[0])
            row = C.line(SID, block, pid)[0]
            self.assertEqual(row, "⚠ Canary · Earlier alert [×]")
            self.assertFalse(button.mouse(True, 29, 39, "other"))
            self.assertFalse(button.mouse(True, 29, 5, SID))
            self.assertFalse(button.mouse(True, 5, 39, SID))
            self.assertFalse(button.mouse(True, 27, 39, SID))
            self.assertFalse(button.mouse(False, 29, 39, SID))
            self.assertTrue(button.mouse(True, 28, 39, SID))
            self.assertTrue(button.mouse(False, 31, 39, SID))
            self.assertTrue(button.mouse(True, 30, 39, SID))
            self.write(cache, {"sessionId": SID, "status": "OK", "pending": {"status": "DEGRADED", "at": "second"}})
            self.assertTrue(button.mouse(False, 29, 39, SID))
            self.assertFalse(calls)
            for status, label, x in (("OK", "Earlier alert", 29), ("SUSPECT", "Unusual routing", 31), ("DEGRADED", "Possible fallback", 33)):
                self.write(cache, {"sessionId": SID, "status": status, "pending": {"status": "SUSPECT" if status == "SUSPECT" else "DEGRADED", "at": "third"}})
                row = C.line(SID, block, pid)[0]
                self.assertEqual(row, "⚠ Canary · " + label + " [×]")
                for press in (True, False):
                    self.assertTrue(button.mouse(press, x, 39, SID[:29]))
            self.assertEqual(calls, [["node", str(C.runner()), "ack", "--session", SID]] * 3)

    def agy(self, *command, report=None, **more):
        data = {"conversation_id": SID, "terminal_width": 150, "quota": {"gemini-5h": {"remaining_fraction": 0.5}}}
        r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "footer.py"), "antigravity", *command], env=dict(self.env, **more), text=True, capture_output=True,
                           input=json.dumps(report or data), check=True, start_new_session=True)
        return re.sub(r"\x1b\[[\d;]*m", "", r.stdout)

    def test_antigravity_switch(self):
        """工作中刚画完又换了档，不能复用两秒内的旧底栏。"""
        def switch(level):
            return self.agy(report={"conversation_id": SID, "agent_state": "working", "terminal_width": 150,
                                    "model": {"display_name": "Gemini Neon", "effort": level}})
        self.assertIn("Gemini Neon ●━●━◉─○", switch("high"))
        self.assertIn("Gemini Neon ●━●━●━◉", switch("xhigh"))

    def test_antigravity(self):
        self.write(".gemini/antigravity-cli/settings.json", {"model": "Gemini Helium (xhigh)"})
        self.assertIn("Gemini Helium ●━●━●━◉", self.agy())
        self.assertEqual(json.loads(self.read(".local/state/rex-agent-dash/quota-antigravity.json"))["gemini"]["five_hour"]["left"], 50)
        self.assertEqual(self.agy("/bin/echo", "自己的").strip(), "自己的")
        self.assertIn("Gemini Helium", self.agy("/usr/bin/true"))      # 原来的命令没有输出，就写我们的
        ran = os.path.join(self.home, "ran")
        self.assertRegex(self.agy("--quiet", "/bin/sh", "-c", "echo 自己的; touch " + ran), "^Gemini Helium")      # 照常运行，只是不显示
        self.assertTrue(os.path.exists(ran))
        self.beside(b="")
        self.assertEqual(self.agy(REX_BLOCK="b").strip(), "")
        self.beside(**{"block:x": ""})
        for command in ((), ("--quiet", "/usr/bin/true")):      # 大纲开着也要告诉它是哪场对话；套着原来的命令时，进程号仍是 agent 的
            self.assertEqual(self.agy(*command, REX_BLOCK="block:x").strip(), "")
            self.assertEqual(json.loads(self.read(".local/state/rex-agent-dash/seats/x.json")), {"agent": "antigravity", "sid": SID, "pid": os.getpid()})
            os.unlink(os.path.join(self.home, ".local/state/rex-agent-dash/seats/x.json"))
        seat = {"agent": "claude", "sid": "另一场", "pid": os.getppid()}      # 登记着的是本进程的上级：窗格里的 agent 又起了一个，不顶替它
        self.write(".local/state/rex-agent-dash/seats/x.json", seat)
        self.agy(REX_BLOCK="block:x")
        self.assertEqual(json.loads(self.read(".local/state/rex-agent-dash/seats/x.json")), seat)
        self.write(".local/state/rex-agent-dash/seats/x.json", dict(seat, pid=99999999))      # 上一次运行留下的，照常换掉
        self.agy(REX_BLOCK="block:x")
        self.assertEqual(json.loads(self.read(".local/state/rex-agent-dash/seats/x.json"))["sid"], SID)
        self.beside(b="")
        self.assertEqual(self.agy("/bin/echo", "自己的", REX_BLOCK="b").strip(), "")
        self.assertEqual(self.agy("/bin/echo", "自己的", REX_BLOCK="c").strip(), "自己的")

    def test_antigravity_narrow(self):
        """窄过开终端的程序给的列数就让出来，原来的命令照常运行。"""
        def at(columns, *command):
            return self.agy(*command, report={"conversation_id": SID, "terminal_width": columns}, AGENT_DASH_MIN_COLS="60").strip()
        self.assertEqual(at(59), "")
        self.assertNotEqual(at(60), "")
        ran = os.path.join(self.home, "ran")
        self.assertEqual(at(41, "--quiet", "/usr/bin/touch", ran), "")
        self.assertTrue(os.path.exists(ran))
        self.assertEqual(at(41, "/bin/echo", "自己的"), "")
        self.assertEqual(at(80, "/bin/echo", "自己的"), "自己的")
        self.assertNotEqual(self.agy(report={"conversation_id": SID, "terminal_width": 41}).strip(), "")      # 没给列数就不限

    def test_same_process(self):
        """原来的命令要能靠父进程认出 agent。"""
        out = self.agy("/bin/sh", "-c", "echo $PPID")
        self.assertEqual(int(out), os.getpid())

    def test_codex(self):
        self.write(".codex/config.toml", 'model = "gpt-6.3-astra"\n')
        self.settings["agents"]["codex"]["show"].update(five_hour=False, week=False)      # 不去查额度，免得真起一个 codex
        self.write(".local/state/rex-agent-dash/settings.json", self.settings)
        p = self.spawn("codex", env=dict(self.env, REX_BLOCK="b"), stdin=subprocess.PIPE)

        def ask(method, **params):
            p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}) + "\n")
            p.stdin.flush()
            return json.loads(p.stdout.readline())
        self.assertIn("result", ask("initialize", protocolVersion="2025-06-18"))
        self.assertEqual(ask("server/discover")["error"]["code"], -32601)
        uri = ask("tools/list")["result"]["tools"][0]["_meta"]["openai/ui"]["entrypoints"][0]["resourceUri"]

        def body():
            got = ask("resources/read", uri=uri, _meta={"com.openai/codex-statusline-state": {"thread": {"id": SID}}})["result"]["contents"][0]["text"]
            self.assertLess(len(got), 64 * 1024)      # Codex 的上限，另有 256 个节点
            self.assertLess(got.count('"type"'), 256)
            return got
        end = time.time() + 15
        while "GPT-6" not in "".join(re.findall(r'"children": \["([^"]*)"\]', body())):
            self.assertLess(time.time(), end)
            time.sleep(0.1)
        cache = ".codex/codex-canary/state/threads/thread-%s.json" % SID
        self.write(cache, {"sessionId": "other", "pending": {"status": "DEGRADED"}})
        self.assertNotIn("Canary", body())
        self.write(cache, {"sessionId": SID, "status": "DEGRADED", "pending": {"status": "DEGRADED"}})
        active = body()
        self.assertIn("Possible fallback", active)
        self.assertIn("GPT-6", "".join(re.findall(r'"children": \["([^"]*)"\]', active)))
        self.beside(b=SID)
        self.assertIn("Canary", body())
        self.write(cache, {"sessionId": SID, "status": "OK", "pending": {"status": "DEGRADED"}})
        self.assertIn("Earlier alert", body())
        self.write(cache, {"sessionId": SID, "status": "DEGRADED", "pending": None})
        self.assertEqual(json.loads(body())["children"], [])
        self.write(cache, "broken")
        self.assertEqual(json.loads(body())["children"], [])

    def test_codex_narrow(self):
        """自己终端给的列数才算；窄了让出来，宽了回来，告警不受影响。"""
        self.settings["agents"]["codex"]["show"].update(five_hour=False, week=False)
        self.write(".local/state/rex-agent-dash/settings.json", self.settings)
        self.write(".codex/config.toml", 'model = "gpt-6.3-astra"\n')
        p, resize = self.terminal("codex", env=dict(self.env, AGENT_DASH_MIN_COLS="60"))

        def body():
            p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "resources/read", "params": {
                "uri": F.URI, "_meta": {"com.openai/codex-statusline-state": {"thread": {"id": SID}}}}}) + "\n")
            p.stdin.flush()
            return json.loads(json.loads(p.stdout.readline())["result"]["contents"][0]["text"])["children"]
        end = time.time() + 15
        while not body():
            self.assertLess(time.time(), end)
            time.sleep(0.1)
        for columns, shown in ((59, False), (60, True), (41, False), (120, True)):
            resize(columns)
            self.assertEqual(bool(body()), shown, columns)
        resize(41)
        self.write(".codex/codex-canary/state/threads/thread-%s.json" % SID, {"sessionId": SID, "status": "DEGRADED", "pending": {"status": "DEGRADED"}})
        self.assertIn("fallback", json.dumps(body()))

    def test_codex_shared(self):
        """共用后台的环境变量是别的窗格的。凭会话编号认，没拿到列数时由 Codex 合行。"""
        self.settings["agents"]["codex"]["show"].update(five_hour=False, week=False)
        self.write(".local/state/rex-agent-dash/settings.json", self.settings)
        self.write(".codex/sessions/2026/12/23/rollout-2026-12-23T00-00-00-%s.jsonl" % SID, json.dumps(
            {"timestamp": "2026-12-23T00:00:00.000Z", "type": "turn_context", "payload": {"model": "gpt-6.3-astra", "effort": "high"}}) + "\n")
        # 中间隔一个脱离终端的进程，当作后台服务
        stand = "import os,subprocess,sys; os.setsid(); sys.exit(subprocess.call([sys.executable, '-I', %r, 'codex']))" % os.path.join(ROOT, "footer.py")
        p = subprocess.Popen(["/bin/sh", "-c", '"$0" -c "$1"; :', sys.executable, stand], env=dict(self.env, REX_BLOCK="old", AGENT_DASH_MIN_COLS="500"), stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

        def stop():
            p.stdin.close()
            p.wait(10)
            p.stdout.close()
        self.addCleanup(stop)

        def body():
            p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "resources/read", "params": {
                "uri": F.URI, "_meta": {"com.openai/codex-statusline-state": {"thread": {"id": SID}}}}}) + "\n")
            p.stdin.flush()
            return json.loads(json.loads(p.stdout.readline())["result"]["contents"][0]["text"])

        def until(ok):
            end = time.time() + 15
            while not ok(body()):
                self.assertLess(time.time(), end)
                time.sleep(0.1)
        until(lambda b: len(b["children"]) == 3)
        got = body()
        self.assertEqual((got["type"], got["props"]["wrap"], got["props"]["rowGap"]), ("row", "wrap", 0))
        self.beside(old="别的对话")      # 环境变量说的那个窗格开着大纲，与这场无关
        self.assertEqual(len(body()["children"]), 3)
        self.beside(new="")      # 旁边的大纲还没认出是哪场
        self.assertEqual(len(body()["children"]), 3)
        self.assertFalse(os.path.exists(os.path.join(self.home, ".local/state/rex-agent-dash/seats")))      # 不知道在哪个窗格，就不乱说
        self.beside(new=SID[:29])
        self.assertEqual(body()["children"], [])
        self.beside()
        self.assertEqual(len(body()["children"]), 3)
        # 共用后台也能按标题里的会话编号找宽度。换宽度无须重启，不借用别的会话。
        def resize(widths):
            self.write(".local/state/rex-agent-dash/columns.json", widths)
            return body()
        self.assertEqual(resize({SID[:29]: 150})["type"], "col")
        self.assertEqual(len(body()["children"]), 1)
        self.assertGreater(len(resize({SID[:29]: 39, SID: 150})["children"]), 1)
        self.assertEqual(len(resize({SID[:29]: 150})["children"]), 1)
        self.assertEqual(resize({"": 150, "other": 150, SID[:29]: "wide"})["type"], "row")


class Takeover(Home):
    LINE = {"type": "command", "command": "~/bin/line.sh | cut -c1-80", "padding": 0}

    def run_(self, *words, old=False):
        with tempfile.TemporaryDirectory() as empty:      # 不碰本机装的 agent
            for name, version in (("claude", "2.1.300" if old else "2.1.355"), ("codex", "codex-cli 0.179.0")):
                with open(os.path.join(empty, name), "w") as f:
                    f.write("#!/bin/sh\necho %s\n" % version)
                os.chmod(os.path.join(empty, name), 0o755)
            return subprocess.run([sys.executable, "-I", os.path.join(ROOT, "takeover.py"), *words], env=dict(self.env, PATH=empty + ":/usr/bin:/bin"),
                                  capture_output=True, text=True)

    def auto(self, claude="ours", codex="ours", antigravity="ours", pi="ours", **more):
        r = self.run_("auto", "claude=" + claude, "codex=" + codex, "antigravity=" + antigravity, "pi=" + pi, **more)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)

    def files(self):
        got = {}
        for name in (".claude/settings.json", ".gemini/antigravity-cli/settings.json", ".codex/config.toml"):
            text = self.read(name)
            got[name] = json.loads(text) if name.endswith("json") else text
        link = os.path.join(self.home, ".pi/agent/extensions/rex-agent-dash")
        return dict(got, pi=os.path.lexists(link) and os.path.realpath(link))

    def installed(self):
        self.write(".claude/settings.json", {"model": "opus", "env": {"A": "1"}, "statusLine": self.LINE})
        self.write(".gemini/antigravity-cli/settings.json", {"statusLine": self.LINE, "x": 1})
        self.write(".codex/config.toml", 'model = "x"\n\n[tui]\nstatus_line_provider = { server = "mine", tool = "t" }\ntheme = "y"\n\n[features]\na = true\n')
        self.write(".pi/agent/settings.json", {})
        self.write(".pi/agent/extensions/other.ts", "ctx.ui.setFooter((tui) => x)")
        return self.files()

    def test_ours(self):
        """默认全部换掉，有自己底栏的也换；只做一次，关掉设置就回到原样。"""
        first = self.installed()
        self.assertEqual(self.auto(), {"taken": ["Claude Code", "Codex", "Antigravity", "Pi"], "restored": [], "failed": []})
        got = self.files()
        self.assertEqual(got[".claude/settings.json"], {"model": "opus", "env": {"A": "1", "CLAUDE_CODE_PLUGIN_DIRS": os.path.join(ROOT, "claude")}})
        self.assertTrue(got[".gemini/antigravity-cli/settings.json"]["statusLine"]["command"].endswith("footer.py antigravity --quiet /bin/sh -c '~/bin/line.sh | cut -c1-80'"))
        new = got[".codex/config.toml"]
        self.assertEqual((new.count("status_line_provider"), new.count("[mcp_servers.rex-agent-dash]"), new.count("[tui]")), (1, 1, 1))
        self.assertIn('[tui]\nstatus_line_provider = { server = "rex-agent-dash", tool = "statusline" }\nterminal_title = ["activity", "thread-name", "project-name", "thread-id"]\n', new)
        self.assertEqual(got["pi"], os.path.realpath(os.path.join(ROOT, "pi")))
        self.assertEqual(self.auto(), {"taken": [], "restored": [], "failed": []})
        self.assertEqual(self.files(), got)
        self.run_("claude=ours", "codex=ours")      # 手动再来一遍，也不丢最初的样子
        self.assertEqual(self.auto("skip", "skip", "skip", "skip")["restored"], ["Claude Code", "Codex", "Antigravity", "Pi"])
        self.assertEqual(self.files(), first)
        self.assertEqual(self.auto("skip", "skip", "skip", "skip")["restored"], [])

    def test_keep(self):
        """保留自己的：能收起的两家接在后面，另两家不动；没有自己底栏的照样接管。"""
        first = self.installed()
        self.assertEqual(self.auto(*["keep"] * 4)["taken"], ["Claude Code", "Antigravity"])
        got = self.files()
        self.assertEqual(got[".claude/settings.json"]["statusLine"], self.LINE)
        self.assertIn("CLAUDE_CODE_PLUGIN_DIRS", got[".claude/settings.json"]["env"])
        self.assertTrue(got[".gemini/antigravity-cli/settings.json"]["statusLine"]["command"].endswith("footer.py antigravity /bin/sh -c '~/bin/line.sh | cut -c1-80'"))
        self.assertEqual((got[".codex/config.toml"], got["pi"]), (first[".codex/config.toml"], False))
        self.assertEqual(self.auto("ours", "keep", "ours", "keep")["taken"], ["Claude Code", "Antigravity"])      # 换个选法
        self.assertNotIn("statusLine", self.files()[".claude/settings.json"])
        self.run_("--restore")
        self.assertEqual(self.files(), first)
        os.unlink(os.path.join(self.home, ".pi/agent/extensions/other.ts"))
        self.write(".codex/config.toml", 'model = "x"\n')
        self.assertEqual(self.auto("skip", "keep", "skip", "keep")["taken"], ["Codex", "Pi"])

    def test_leave_alone(self):
        """接管之后用户自己改了配置，不再抢，还原时也不盖掉。"""
        self.installed()
        self.auto()
        mine = {"type": "command", "command": "new.sh"}
        self.write(".claude/settings.json", {"statusLine": mine})
        self.write(".gemini/antigravity-cli/settings.json", {"statusLine": mine})
        self.assertEqual(self.auto()["taken"], [])
        self.auto("skip", "skip", "skip", "skip")
        got = self.files()
        self.assertEqual([got[".claude/settings.json"], got[".gemini/antigravity-cli/settings.json"]], [{"statusLine": mine}] * 2)

    def test_moved(self):
        """插件换了位置会重新接上，最初的样子还记得。"""
        first = self.installed()
        self.auto()
        path = ".local/state/rex-agent-dash/takeover.json"
        done = json.loads(self.read(path))
        for d in done.values():
            d["at"] = "/old"
        self.write(path, done)
        got = self.files()
        for name in (".claude/settings.json", ".codex/config.toml", ".gemini/antigravity-cli/settings.json"):      # 假装原来在别处
            self.write(name, json.loads(self.read(name).replace(ROOT, "/old/rex-agent-dash")) if name.endswith("json") else self.read(name).replace(ROOT, "/old/rex-agent-dash"))
        self.assertEqual(self.auto()["taken"], [])      # 悄悄接上，不再说一遍
        self.assertEqual(self.files(), got)
        self.assertEqual({d["at"] for d in json.loads(self.read(path)).values()}, {ROOT})
        self.run_("--restore")
        self.assertEqual(self.files(), first)

    def test_title(self):
        """Codex 的窗格标题末尾加会话编号：自定过的接在后面，本来就有或不要标题的不动；还原时改回去，用户后来改过的不碰。"""
        base = 'model = "x"\n\n[tui]\n%stheme = "y"\n'
        for old, new in (("", 'terminal_title = ["activity", "thread-name", "project-name", "thread-id"]\n'),
                         ('terminal_title = ["model"]  # 我的\n', 'terminal_title = ["model", "thread-id"]  # 我的\n'),
                         ('terminal_title = [\n  "model",\n  "thread",\n]\n', 'terminal_title = [\n  "model",\n  "thread", "thread-id"\n]\n'),
                         ('terminal_title = ["session-id", "model"]\n', None), ("terminal_title = []\n", None)):
            self.write(".codex/config.toml", base % old)
            self.assertEqual(self.auto("skip", "ours", "skip", "skip")["taken"], ["Codex"])
            self.assertIn(old if new is None else new, self.read(".codex/config.toml"))
            self.assertEqual(self.read(".codex/config.toml").count("terminal_title"), 1)
            self.auto("skip", "skip", "skip", "skip")
            self.assertEqual(self.read(".codex/config.toml"), base % old)
        self.write(".codex/config.toml", base % "")
        self.auto("skip", "ours", "skip", "skip")
        self.write(".codex/config.toml", self.read(".codex/config.toml").replace('"project-name", ', ""))
        self.auto("skip", "skip", "skip", "skip")
        self.assertEqual(self.read(".codex/config.toml"), base % 'terminal_title = ["activity", "thread-name", "thread-id"]\n')

    def test_title_added_later(self):
        """0.12.0 接管过的，更新后悄悄补上标题；还原仍回到最初的样子。"""
        first = self.installed()
        self.auto()
        path = ".local/state/rex-agent-dash/takeover.json"
        done = json.loads(self.read(path))
        for d in done.values():
            d.pop("rev")
            d["undo"].pop("title", None)
        self.write(path, done)
        new = self.read(".codex/config.toml")
        self.write(".codex/config.toml", re.sub("terminal_title.*\n", "", new))
        self.assertEqual(self.auto(), {"taken": [], "restored": [], "failed": []})
        self.assertEqual(self.read(".codex/config.toml"), new)
        self.run_("--restore")
        self.assertEqual(self.files(), first)

    def test_moved_after_change(self):
        """换位置之前用户已经自己改过底栏的，照样不抢。"""
        self.installed()
        self.auto()
        path, mine = ".local/state/rex-agent-dash/takeover.json", {"type": "command", "command": "new.sh"}
        done = json.loads(self.read(path))
        for d in done.values():
            d["at"] = "/old"
        self.write(path, done)
        self.write(".claude/settings.json", dict(json.loads(self.read(".claude/settings.json")), statusLine=mine))
        self.write(".gemini/antigravity-cli/settings.json", {"statusLine": mine})
        self.write(".codex/config.toml", 'model = "x"\n')
        os.unlink(os.path.join(self.home, ".pi/agent/extensions/rex-agent-dash"))
        self.assertEqual(self.auto(), {"taken": [], "restored": [], "failed": []})
        got = self.files()
        self.assertEqual([got[".claude/settings.json"]["statusLine"], got[".gemini/antigravity-cli/settings.json"]["statusLine"], got[".codex/config.toml"], got["pi"]],
                         [mine, mine, 'model = "x"\n', False])

    def test_failed_once(self):
        """没接管成的只说一次；配置没改就不再试，改好了自然接上。"""
        def copies():
            d = os.path.join(self.home, ".local/state/rex-agent-dash/backup")
            return sum(len(f) for _, _, f in os.walk(d))
        self.write(".claude/settings.json", "{坏的")
        self.assertEqual(len(self.auto()["failed"]), 1)
        n = copies()
        for text in ("{坏的", "{坏的", "{还是坏的"):
            self.write(".claude/settings.json", text)
            self.assertEqual(self.auto(), {"taken": [], "restored": [], "failed": []})
        self.assertLessEqual(copies(), n + 1)
        self.assertIn("没有完成", self.run_("claude=ours").stdout)      # 手动运行总会说
        self.write(".claude/settings.json", {})
        self.assertEqual(self.auto()["taken"], ["Claude Code"])
        self.assertEqual(json.loads(self.read(".local/state/rex-agent-dash/takeover.json"))["failed"], {})

    def test_settings(self):
        """不带参数时照 setup 里写的来；没装的不管。"""
        self.settings["agents"]["claude"]["footer"] = "keep"
        self.settings["agents"]["pi"] = False
        self.write(".local/state/rex-agent-dash/settings.json", dict(self.settings, python="/usr/bin/python3"))
        self.write(".claude/settings.json", {})
        self.write(".codex/config.toml", "")
        self.write(".pi/agent/settings.json", {})
        r = self.run_()
        self.assertEqual(r.stdout.count("已接管"), 2, r.stdout + r.stderr)
        self.assertIn('command = "/usr/bin/python3"', self.read(".codex/config.toml"))
        self.assertFalse(os.path.exists(os.path.join(self.home, ".gemini")))

    def test_wrapped(self):
        """接在 quota.py 后面的是用户自己的；单独的 quota.py 不算。"""
        for tail, want in (("", ""), (" ~/a.sh --x", "~/a.sh --x")):
            d = {"statusLine": {"command": "python3 -I ~/x/rex-session-outline/quota.py claude" + tail}}
            self.assertEqual(T.Claude.theirs(T.Claude, d), want)

    def test_refuse(self):
        """读不懂的配置、太旧的版本都不碰，一家不成不耽误别家。"""
        self.write(".claude/settings.json", "{坏的")
        self.write(".codex/config.toml", "")
        got = self.auto()
        self.assertEqual((got["taken"], len(got["failed"])), (["Codex"], 1))
        self.assertEqual(self.read(".claude/settings.json"), "{坏的")
        self.write(".claude/settings.json", {})
        self.assertEqual(self.auto(old=True)["taken"], [])
        self.assertEqual(json.loads(self.read(".claude/settings.json")), {})
        for words in (["claude=maybe"], ["nobody=ours"], ["--restore", "nobody"], ["auto", "x"]):
            self.assertNotEqual(self.run_(*words).returncode, 0)


if __name__ == "__main__":
    unittest.main()

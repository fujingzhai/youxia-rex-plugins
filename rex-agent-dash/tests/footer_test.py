"""测底栏：数字与大纲一致、只在组与组之间折行、大纲一开就空、接管与还原。python3 tests/footer_test.py"""
import json
import os
import random
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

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
            {"show": {"cache_read": False, "speed": False, "provider": False, "week": False}}, {"show": ["cache_read", "cost", "balance"]}]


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
                 size=400000, cost=[["USD", 44.32]], balance=None, quotas=[{"minutes": 300, "left": 82, "resets_at": NOW + 15400}, {"minutes": 10080, "left": 62, "resets_at": NOW + 324500}])
        sizes = F.sizes(*F.groups(u, self.cases[0][1], self.cases[0][2], True, NOW))
        self.assertEqual(len(F.pick(sizes, 148)), 1)
        half = text(F.pick(sizes, 73))
        self.assertEqual(len(half), 2)
        self.assertLessEqual(abs(F.width(half[0]) - F.width(half[1])), 3)
        self.assertEqual(len(F.pick(sizes, 40)), 3)
        self.assertEqual(F.pick(sizes, 5), [])
        self.assertLessEqual(len(F.pick(sizes, 40, 2)), 2)


class Home(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)      # 先登记的后做，那时进程都停了
        self.home = home.name
        self.env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "XDG_STATE_HOME", "PI_CODING_AGENT_DIR", "REX_BLOCK")}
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
    def agy(self, *command, **more):
        r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "footer.py"), "antigravity", *command], env=dict(self.env, **more), text=True, capture_output=True,
                           input=json.dumps({"conversation_id": SID, "terminal_width": 150, "quota": {"gemini-5h": {"remaining_fraction": 0.5}}}), check=True, start_new_session=True)
        return re.sub(r"\x1b\[[\d;]*m", "", r.stdout)

    def test_antigravity(self):
        self.write(".gemini/antigravity-cli/settings.json", {"model": "Gemini Helium (xhigh)"})
        self.assertIn("Gemini Helium ●━●━●━◉", self.agy())
        self.assertEqual(json.loads(self.read(".local/state/rex-agent-dash/quota-antigravity.json"))["gemini"]["five_hour"]["left"], 50)
        self.assertEqual(self.agy("/bin/echo", "自己的").strip(), "自己的")
        self.assertIn("Gemini Helium", self.agy("/usr/bin/true"))      # 原来的命令没有输出，就写我们的
        self.beside(b="")
        self.assertEqual(self.agy(REX_BLOCK="b").strip(), "")
        self.assertEqual(self.agy("/bin/echo", "自己的", REX_BLOCK="b").strip(), "")
        self.assertEqual(self.agy("/bin/echo", "自己的", REX_BLOCK="c").strip(), "自己的")

    def test_same_process(self):
        """原来的命令要能靠父进程认出 agent。"""
        out = self.agy("/bin/sh", "-c", "echo $PPID")
        self.assertEqual(int(out), os.getpid())

    def test_codex(self):
        self.write(".codex/config.toml", 'model = "gpt-6.3-astra"\n')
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
        self.beside(b=SID)
        self.assertEqual(json.loads(body())["children"], [])


class Takeover(Home):
    def run_(self, *words, said=""):
        with tempfile.TemporaryDirectory() as empty:      # 不碰本机装的 agent
            for name, version in (("claude", "2.1.355"), ("codex", "codex-cli 0.179.0")):
                with open(os.path.join(empty, name), "w") as f:
                    f.write("#!/bin/sh\necho %s\n" % version)
                os.chmod(os.path.join(empty, name), 0o755)
            return subprocess.run([sys.executable, "-I", os.path.join(ROOT, "takeover.py"), *words], env=dict(self.env, PATH=empty + ":/usr/bin:/bin"),
                                  input=said, capture_output=True, text=True)

    def test_round_trip(self):
        """接管再还原，配置回到原样；用户自己的底栏接在后面或整个换掉。"""
        line = {"type": "command", "command": "~/bin/line.sh | cut -c1-80", "padding": 0}
        claude, agy = {"model": "opus", "env": {"A": "1"}, "statusLine": line}, {"statusLine": line, "x": 1}
        toml = 'model = "x"\n\n[tui]\nstatus_line_provider = { server = "mine", tool = "t" }\ntheme = "y"\n\n[features]\na = true\n'
        self.write(".claude/settings.json", claude)
        self.write(".gemini/antigravity-cli/settings.json", agy)
        self.write(".codex/config.toml", toml)
        self.write(".pi/agent/settings.json", {})
        for _ in range(2):      # 重复接管不丢最初的样子
            r = self.run_("claude=ours", "codex=ours", "antigravity=hide", "pi=ours")
            self.assertEqual(r.returncode, 0, r.stderr)
        got = json.loads(self.read(".claude/settings.json"))
        self.assertNotIn("statusLine", got)
        self.assertEqual(got["env"], {"A": "1", "CLAUDE_CODE_PLUGIN_DIRS": os.path.join(ROOT, "claude")})
        self.assertTrue(json.loads(self.read(".gemini/antigravity-cli/settings.json"))["statusLine"]["command"].endswith("footer.py antigravity /bin/sh -c '~/bin/line.sh | cut -c1-80'"))
        new = self.read(".codex/config.toml")
        self.assertEqual((new.count("status_line_provider"), new.count("[mcp_servers.rex-agent-dash]"), new.count("[tui]")), (1, 1, 1))
        self.assertTrue(os.path.exists(os.path.join(self.home, ".pi/agent/extensions/rex-agent-dash/index.ts")))
        r = self.run_("--restore")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(json.loads(self.read(".claude/settings.json")), claude)
        self.assertEqual(json.loads(self.read(".gemini/antigravity-cli/settings.json")), agy)
        self.assertEqual(self.read(".codex/config.toml"), toml)
        self.assertFalse(os.path.lexists(os.path.join(self.home, ".pi/agent/extensions/rex-agent-dash")))

    def test_ask(self):
        """没有自己底栏的默认接管，已有的默认不动。"""
        self.write(".claude/settings.json", {})
        self.write(".gemini/antigravity-cli/settings.json", {"statusLine": {"type": "command", "command": "mine"}})
        self.write(".pi/agent/extensions/other.ts", "ctx.ui.setFooter((tui) => x)")
        r = self.run_(said="\n\n\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("other.ts", r.stdout)
        self.assertIn("CLAUDE_CODE_PLUGIN_DIRS", self.read(".claude/settings.json"))
        self.assertEqual(json.loads(self.read(".gemini/antigravity-cli/settings.json"))["statusLine"]["command"], "mine")
        self.assertFalse(os.path.lexists(os.path.join(self.home, ".pi/agent/extensions/rex-agent-dash")))

    def test_wrapped(self):
        """接在 quota.py 后面的是用户自己的；单独的 quota.py 不算。"""
        for tail, want in (("", ""), (" ~/a.sh --x", "~/a.sh --x")):
            d = {"statusLine": {"command": "python3 -I ~/x/rex-session-outline/quota.py claude" + tail}}
            self.assertEqual(T.Claude.theirs(T.Claude, d), want)

    def test_refuse(self):
        self.write(".claude/settings.json", "{坏的")
        r = self.run_("claude=ours")
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(self.read(".claude/settings.json"), "{坏的")
        self.assertNotEqual(self.run_("claude=maybe").returncode, 0)
        self.assertNotEqual(self.run_("codex=hide").returncode, 0)


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""把 agent 自带或自定义的底栏换成 rex-agent-dash 的，随时可以还原。

    takeover.py                       逐家询问
    takeover.py claude=ours pi=skip   直接指定，不再问：ours 换成 rex-agent-dash 的，hide 保留自己的、大纲开着时收起，skip 不动
    takeover.py --restore [claude …]  还原，不写名称就是全部

改动前的配置文件备份在 ~/.local/state/rex-agent-dash/backup/，还原时只改回动过的那几项。
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))      # 不解开软链，挪了仓库也不受影响
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
import quota
import usage

HOME = os.path.expanduser("~")
OURS, HIDE, SKIP = "ours", "hide", "skip"
CHOICES = {OURS: "换成 rex-agent-dash 的", HIDE: "保留自己的，大纲开着时收起", SKIP: "不动"}


def quote(word):
    return word if re.match(r"[\w@%+=:,./~-]+$", word) else "'" + word.replace("'", "'\"'\"'") + "'"


def command(script, *words):
    return " ".join(["python3", "-I", quote(os.path.join(HERE, script)), *words])


def version(program):
    places = [os.environ.get("PATH", ""), os.path.join(HOME, ".local", "bin"), "/opt/homebrew/bin", "/usr/local/bin",
              os.path.join(HOME, ".codex", "packages", "app-server-daemon", "current", "bin")]
    found = shutil.which(program, path=os.pathsep.join(places))
    try:
        text = subprocess.run([found, "--version"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20).stdout if found else ""
    except (OSError, subprocess.SubprocessError):
        text = ""
    return tuple(int(n) for n in re.findall(r"\d+", text)[:3])


class Agent:
    program = None
    least = ()      # 至少要这个版本
    choices = (OURS, HIDE, SKIP)

    def __init__(self):
        self.path = self.where()

    def there(self):
        return os.path.isdir(os.path.dirname(self.path))

    def backup(self):
        if os.path.isfile(self.path):
            folder = os.path.join(quota.folder(), "backup", time.strftime("%Y%m%d-%H%M%S"))
            os.makedirs(folder, exist_ok=True)
            shutil.copy2(self.path, os.path.join(folder, "%s-%s" % (self.key, os.path.basename(self.path))))

    def write(self, text):
        """先写草稿再替换。配置文件是软链时改它指向的那份。"""
        path = os.path.realpath(self.path)
        draft = "%s.dash-%d" % (path, os.getpid())
        with open(draft, "w", encoding="utf-8") as f:
            f.write(text)
        if os.path.exists(path):
            shutil.copymode(path, draft)
        os.replace(draft, path)

    def read(self):
        try:
            with open(self.path, encoding="utf-8") as f:
                return f.read()
        except FileNotFoundError:
            return ""


class Settings(Agent):
    """设置是 JSON 的两家，底栏是 statusLine 里的命令。"""

    def load(self):
        text = self.read()
        got = json.loads(text) if text.strip() else {}
        if not isinstance(got, dict):
            raise ValueError("%s 不是一个 JSON 对象" % self.path)
        return got

    def dump(self, d):
        self.write(json.dumps(d, ensure_ascii=False, indent=2) + "\n")

    def theirs(self, d):
        """用户自己的命令；接在 quota.py、footer.py 后面的也算。"""
        line = d.get("statusLine")
        text = (line.get("command") or "") if isinstance(line, dict) else ""
        m = re.search(r"rex-(?:agent-dash|session-outline)/(?:quota|footer)\.py'?\s+%s\b\s*(.*)$" % self.key, text, re.S)
        return m.group(1).strip() if m else text.strip()

    def now(self):
        return self.theirs(self.load())


class Claude(Settings):
    key, name, program, least = "claude", "Claude Code", "claude", (2, 1, 333)
    DIRS = "CLAUDE_CODE_PLUGIN_DIRS"

    def where(self):
        return os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(HOME, ".claude"), "settings.json")

    @staticmethod
    def others(d):
        dirs = ((d.get("env") or {}).get(Claude.DIRS) or "").split(":")
        return [x for x in dirs if x and not re.search(r"rex-agent-dash/claude/?$", x)]

    def apply(self, choice):
        d = self.load()
        old, mine = d.get("statusLine"), self.theirs(d)
        if choice == OURS or not mine:
            d.pop("statusLine", None)      # 只要设了命令，全屏时没内容也占一行，所以整个去掉
        elif mine != old["command"]:
            d["statusLine"] = dict(old, command=mine)      # 额度改由插件存，不用再套着 quota.py
        d.setdefault("env", {})[self.DIRS] = ":".join(self.others(d) + [os.path.join(HERE, "claude")])
        self.dump(d)
        return {"statusLine": old}

    def restore(self, undo):
        d = self.load()
        if undo.get("statusLine"):
            d["statusLine"] = undo["statusLine"]
        dirs = self.others(d)
        if dirs:
            d["env"][self.DIRS] = ":".join(dirs)
        else:
            (d.get("env") or {}).pop(self.DIRS, None)
            if d.get("env") == {}:
                del d["env"]
        self.dump(d)


class Antigravity(Settings):
    key, name = "antigravity", "Antigravity"

    def where(self):
        return os.path.join(HOME, ".gemini", "antigravity-cli", "settings.json")

    def apply(self, choice):
        d = self.load()
        old, mine = d.get("statusLine"), self.theirs(d) if choice == HIDE else ""
        if re.search(r"[|&;<>()`]", mine) and not mine.startswith("/bin/sh -c "):
            mine = "/bin/sh -c " + quote(mine)
        d["statusLine"] = dict(old if isinstance(old, dict) else {}, type="command", enabled=True,
                               command=command("footer.py", "antigravity", *([mine] if mine else [])))
        self.dump(d)
        return {"statusLine": old}

    def restore(self, undo):
        d = self.load()
        if undo.get("statusLine"):
            d["statusLine"] = undo["statusLine"]
        else:
            d.pop("statusLine", None)
        self.dump(d)


class Codex(Agent):
    key, name, program, least, choices = "codex", "Codex", "codex", (0, 179), (OURS, SKIP)
    LINE = 'status_line_provider = { server = "rex-agent-dash", tool = "statusline" }\n'
    TABLE = re.compile(r"\n?^\[mcp_servers\.rex-agent-dash\]\n(?:(?!\[).*\n?)*", re.M)
    PROVIDER = re.compile(r"^[ \t]*status_line_provider[ \t]*=.*\n?", re.M)

    def where(self):
        return os.path.join(os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex"), "config.toml")

    def now(self):
        m = self.PROVIDER.search(self.read())
        return "" if not m or m.group(0) == self.LINE else m.group(0).strip()

    def bare(self):
        """去掉 rex-agent-dash 写进去的部分。"""
        return self.TABLE.sub("", self.read()).replace(self.LINE, "")

    def tui(self, text, line):
        m = re.search(r"^\[tui\][ \t]*(?:#.*)?\n", text, re.M)
        return text[:m.end()] + line + text[m.end():] if m else text.rstrip("\n") + "\n" * (2 if text.strip() else 0) + "[tui]\n" + line

    def check(self, before):
        """让 Codex 自己读一遍，读不通就改回去。"""
        found = shutil.which("codex", path=os.pathsep.join([os.environ.get("PATH", ""), os.path.join(os.path.dirname(self.path), "packages", "app-server-daemon", "current", "bin")]))
        if found:
            r = subprocess.run([found, "mcp", "list"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
            if r.returncode:
                self.write(before)
                raise ValueError("Codex 读不了改好的 config.toml，已改回原样：" + (r.stderr.strip().splitlines() or [""])[-1])

    def apply(self, choice):
        before, text = self.read(), self.bare()
        m = self.PROVIDER.search(text)
        text = self.tui(self.PROVIDER.sub("", text), self.LINE)
        text = text.rstrip("\n") + '\n\n[mcp_servers.rex-agent-dash]\ncommand = "python3"\nargs = ["-I", %s, "codex"]\nenv_vars = ["REX_BLOCK", "XDG_STATE_HOME", "CODEX_HOME"]\n' % json.dumps(
            os.path.join(HERE, "footer.py"), ensure_ascii=False)
        self.write(text)
        self.check(before)
        return {"provider": m.group(0) if m else None}

    def restore(self, undo):
        before, text = self.read(), self.bare()
        if undo.get("provider") and not self.PROVIDER.search(text):
            text = self.tui(text, undo["provider"])
        self.write(text)
        self.check(before)


class Pi(Agent):
    key, name, program, choices = "pi", "Pi", "pi", (OURS, SKIP)

    def where(self):
        return os.path.join(os.environ.get("PI_CODING_AGENT_DIR") or os.path.join(HOME, ".pi", "agent"), "settings.json")

    def link(self):
        return os.path.join(os.path.dirname(self.path), "extensions", "rex-agent-dash")

    def now(self):
        """别的扩展里谁也在改底栏。"""
        base = os.path.dirname(self.path)
        places = [os.path.join(base, "extensions", n) for n in sorted(os.listdir(os.path.join(base, "extensions")))] if os.path.isdir(os.path.join(base, "extensions")) else []
        for p in (usage.load(self.path) or {}).get("packages") or []:
            source, off = (p.get("source") or "", p.get("extensions") == []) if isinstance(p, dict) else (p, False)
            if not off:
                name = re.sub(r"(?<=.)@[^@/]*$", "", source[4:]) if source.startswith("npm:") else None
                places.append(os.path.join(base, "npm", "node_modules", name) if name else os.path.normpath(os.path.join(base, os.path.expanduser(source))))
        found = []
        for place in places:
            if os.path.basename(place) == "rex-agent-dash":
                continue
            files = [place] if os.path.isfile(place) else [os.path.join(d, f) for d, dirs, names in os.walk(place)
                                                          if not dirs.__setitem__(slice(None), [x for x in dirs if x != "node_modules" and x[0] != "."]) for f in names]
            for f in files:
                if f.endswith((".ts", ".js", ".mjs")) and os.path.getsize(f) < 2 << 20:
                    with open(f, encoding="utf-8", errors="replace") as text:
                        if re.search(r"\.setFooter\(\s*(?!undefined)", text.read()):
                            found.append(os.path.basename(place))
                            break
        return "、".join(found)

    def apply(self, choice):
        link = self.link()
        os.makedirs(os.path.dirname(link), exist_ok=True)
        if os.path.islink(link):
            os.unlink(link)
        os.symlink(os.path.join(HERE, "pi"), link)
        return {}

    def restore(self, undo):
        if os.path.islink(self.link()):
            os.unlink(self.link())


AGENTS = {a.key: a for a in (Claude, Codex, Antigravity, Pi)}
AFTER = {"claude": "新开的会话生效", "codex": "新开的会话生效", "antigravity": "新开的会话生效", "pi": "新开的会话生效，已开着的执行 /reload"}


def record():
    return os.path.join(quota.folder(), "takeover.json")


def take(agent, choice, done):
    """undo 记的是最初的样子，重复接管时不覆盖。"""
    agent.backup()
    undo = agent.apply(choice)
    done[agent.key] = {"choice": choice, "undo": (done.get(agent.key) or {}).get("undo", undo)}
    usage.save(record(), done)
    print("  已完成。%s。" % AFTER[agent.key])


def ask(agent, theirs, was):
    if theirs:
        print("%s：已有自己的底栏\n    %s" % (agent.name, theirs if len(theirs) < 160 else theirs[:159] + "…"))
        if agent.key == "pi":
            print("    几个扩展都改底栏时，最后载入的说了算。要换成 rex-agent-dash 的，先停用它。")
    else:
        print("%s：%s" % (agent.name, "已经接管" if was else "没有自定义底栏"))
    choices = [c for c in agent.choices if theirs or c != HIDE]
    normal = was if was in choices else SKIP if theirs else OURS
    print("    " + "   ".join("%d %s" % (i + 1, CHOICES[c]) for i, c in enumerate(choices)))
    while True:
        said = input("    选哪个？直接回车是 %d：" % (choices.index(normal) + 1)).strip()
        if not said:
            return normal
        if said.isdigit() and 1 <= int(said) <= len(choices):
            return choices[int(said) - 1]


def main(words):
    done = usage.load(record()) or {}
    if "--help" in words or "-h" in words:
        return print(__doc__.strip())
    if "--restore" in words:
        names = [w for w in words if w != "--restore"] or list(done)
        for key in names:
            if key not in done:
                print("%s：没有接管过" % key)
                continue
            agent = AGENTS[key]()
            agent.backup()
            agent.restore(done.pop(key).get("undo") or {})
            usage.save(record(), done)
            print("%s：已还原" % agent.name)
        return None if names else print("还没有接管过")
    picked = dict(w.split("=", 1) for w in words if "=" in w)
    wrong = [w for w in words if "=" not in w] + [k for k, c in picked.items() if k not in AGENTS or c not in AGENTS[k].choices]
    if wrong:
        sys.exit("看不懂 %s。用法：\n%s" % ("、".join(wrong), __doc__.strip()))
    for key, kind in AGENTS.items():
        agent = kind()
        if picked and key not in picked or not agent.there():
            continue
        theirs, was = agent.now(), (done.get(key) or {}).get("choice")
        if agent.least and version(agent.program) < agent.least:
            print("%s：需要 %s 或更新的版本，先跳过" % (agent.name, ".".join(map(str, agent.least))))
            continue
        choice = picked.get(key) or ask(agent, theirs, was)
        if picked:
            print("%s：%s" % (agent.name, CHOICES[choice]))
        if choice != SKIP:
            take(agent, choice, done)
    print("还原：python3 %s --restore" % quote(os.path.join(HERE, "takeover.py")))


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (KeyboardInterrupt, EOFError):
        sys.exit("\n已停下，选过的已经生效。")
    except (OSError, ValueError) as e:
        sys.exit("没有完成：%s" % e)

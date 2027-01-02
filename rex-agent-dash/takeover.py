#!/usr/bin/env python3
"""把 agent 的底栏换成 rex-agent-dash 的，随时可以还原。插件载入时自动运行，照 setup 里的 footer 来。

    takeover.py                        照 setup 里的设置再接管一遍
    takeover.py claude=ours pi=skip    直接指定：ours 换成 rex-agent-dash 的，keep 保留自己的，skip 不接管
    takeover.py --restore [claude …]   还原，不写名称就是全部
    takeover.py auto claude=ours …     插件用的：做过的不再做，结果写成 JSON

改动前的配置文件备份在 ~/.local/state/rex-agent-dash/backup/，还原时只改回动过的那几项。
"""
import fcntl
import json
import os
import re
import shutil
import subprocess
import sys
import time
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))      # 不解开软链，挪了仓库也不受影响
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
import quota
import usage

HOME = os.path.expanduser("~")
OURS, KEEP, SKIP = "ours", "keep", "skip"


def quote(word):
    return word if re.match(r"[\w@%+=:,./~-]+$", word) else "'" + word.replace("'", "'\"'\"'") + "'"


def python():
    return (usage.load(os.path.join(quota.folder(), "settings.json")) or {}).get("python") or "python3"


def command(script, *words):
    return " ".join([quote(python()), "-I", quote(os.path.join(HERE, script)), *words])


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
    rev = 1      # 接管时要改的东西多了就加一，以前接管过的会悄悄补上
    hides = True      # 保留用户自己的底栏时，能不能在大纲开着时把它收起

    def __init__(self):
        self.path = self.where()

    def there(self):
        return os.path.isdir(os.path.dirname(self.path))

    def stamp(self):
        """配置文件的指纹，看它改没改过。"""
        try:
            with open(self.path, "rb") as f:
                return zlib.crc32(f.read())
        except OSError:
            return 0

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


    def dropped(self):
        """接管之后，用户自己又换掉了。"""
        return False


class Settings(Agent):
    """设置是 JSON 的两家，底栏是 statusLine 里的命令。"""

    def load(self):
        text = self.read()
        got = json.loads(text) if text.strip() else {}
        if not isinstance(got, dict):
            raise ValueError("%s 不是一个 JSON 对象" % self.path)
        return got

    def dump(self, d):
        m = re.search(r'^([ \t]+)"', self.read(), re.M)      # 照原来的缩进写回
        self.write(json.dumps(d, ensure_ascii=False, indent=m.group(1) if m else 2) + "\n")

    def theirs(self, d):
        """用户自己的命令；接在 quota.py、footer.py 后面的也算。"""
        line = d.get("statusLine")
        text = (line.get("command") or "") if isinstance(line, dict) else ""
        m = re.search(r"rex-(?:agent-dash|session-outline)/(?:quota|footer)\.py'?\s+%s\b(?:\s+--quiet)?\s*(.*)$" % self.key, text, re.S)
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

    def dropped(self):
        d = self.load()
        return len(self.others(d)) == len([x for x in ((d.get("env") or {}).get(self.DIRS) or "").split(":") if x])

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
        d, old = self.load(), undo.get("statusLine")
        if old and self.theirs(d) in ("", self.theirs({"statusLine": old})):      # 用户后来另设了一条，就留着那条
            d["statusLine"] = old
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

    def dropped(self):
        return "rex-agent-dash/footer.py" not in str((self.load().get("statusLine") or {}).get("command"))

    def apply(self, choice):
        """原来的命令一直照常运行，它可能还管着标签标题之类的事；换成我们的，只是不显示它的输出。"""
        d = self.load()
        old, mine = d.get("statusLine"), self.theirs(d)
        if re.search(r"[|&;<>()`]", mine) and not mine.startswith("/bin/sh -c "):
            mine = "/bin/sh -c " + quote(mine)
        d["statusLine"] = dict(old if isinstance(old, dict) else {}, type="command", enabled=True,
                               command=command("footer.py", "antigravity", *(["--quiet"] if choice == OURS else []) + [mine] if mine else []))
        self.dump(d)
        return {"statusLine": old}

    def restore(self, undo):
        d = self.load()
        if self.dropped():
            return
        if undo.get("statusLine"):
            d["statusLine"] = undo["statusLine"]
        else:
            d.pop("statusLine", None)
        self.dump(d)


class Codex(Agent):
    key, name, program, least, hides, rev = "codex", "Codex", "codex", (0, 179), False, 3
    LINE = 'status_line_provider = { server = "rex-agent-dash", tool = "statusline" }\n'
    TABLE = re.compile(r"\n?^\[mcp_servers\.rex-agent-dash\]\n(?:(?!\[).*\n?)*", re.M)
    TITLE = re.compile(r"^[ \t]*terminal_title[ \t]*=[ \t]*\[([^\]]*)\][ \t]*(?:#.*)?\n?", re.M)
    TITLES = 'terminal_title = ["activity", "thread-name", "project-name", "thread-id"]\n'      # 前三项是 Codex 的默认标题
    PROVIDER = re.compile(r"^[ \t]*status_line_provider[ \t]*=.*\n?", re.M)

    def where(self):
        return os.path.join(os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex"), "config.toml")

    def now(self):
        """用户自己挑的内容，或另接的来源。"""
        m = re.search(r"^[ \t]*status_line(?:_provider)?[ \t]*=.*", self.bare(), re.M)
        return m.group(0).strip() if m else ""

    def bare(self):
        """去掉 rex-agent-dash 写进去的部分。"""
        return self.TABLE.sub("", self.read()).replace(self.LINE, "")

    def tui(self, text, line):
        m = re.search(r"^\[tui\][ \t]*(?:#.*)?\n", text, re.M)
        return text[:m.end()] + line + text[m.end():] if m else text.rstrip("\n") + "\n" * (2 if text.strip() else 0) + "[tui]\n" + line

    def title(self, text):
        """窗格标题末尾加上会话编号，大纲靠它认出是哪场对话。返回改好的全文，和还原时要用的原样。"""
        m = self.TITLE.search(text)
        if not m:
            return self.tui(text, self.TITLES), {"title": [self.TITLES, ""]}
        items = re.sub(r"[\s,]+$", "", m.group(1))
        if not items or re.search(r"[\"'](?:thread-id|session-id)[\"']", items):      # 用户不要标题，或者本来就有
            return text, {}
        old = m.group(0)
        new = old.replace(m.group(1), items + ', "thread-id"' + m.group(1)[len(items):].replace(",", ""), 1)
        return text.replace(old, new, 1), {"title": [new, old]}

    def check(self, before):
        """让 Codex 自己读一遍，读不通就改回去。"""
        found = shutil.which("codex", path=os.pathsep.join([os.environ.get("PATH", ""), os.path.join(os.path.dirname(self.path), "packages", "app-server-daemon", "current", "bin")]))
        if found:
            r = subprocess.run([found, "mcp", "list"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
            if r.returncode:
                self.write(before)
                raise ValueError("Codex 读不了改好的 config.toml，已改回原样：" + (r.stderr.strip().splitlines() or [""])[-1])

    def dropped(self):
        return self.LINE not in self.read()

    def apply(self, choice):
        before, text = self.read(), self.bare()
        m = self.PROVIDER.search(text)
        text, undo = self.title(self.PROVIDER.sub("", text))
        text = self.tui(text, self.LINE)
        text = text.rstrip("\n") + '\n\n[mcp_servers.rex-agent-dash]\ncommand = %s\nargs = ["-I", %s, "codex"]\nenv_vars = ["REX_BLOCK", "XDG_STATE_HOME", "CODEX_HOME", "AGENT_DASH_MIN_COLS", "AGENT_DASH_TONE", "COLORFGBG"]\n' % tuple(
            json.dumps(w, ensure_ascii=False) for w in (python(), os.path.join(HERE, "footer.py")))
        self.write(text)
        self.check(before)
        return dict(undo, provider=m.group(0) if m else None)

    def restore(self, undo):
        before, text = self.read(), self.bare()
        if undo.get("provider") and not self.PROVIDER.search(text):
            text = self.tui(text, undo["provider"])
        if undo.get("title"):      # 用户后来自己改过的不动
            text = text.replace(*undo["title"], 1)
        self.write(text)
        self.check(before)


class Pi(Agent):
    key, name, program, hides = "pi", "Pi", "pi", False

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

    def dropped(self):
        return not os.path.islink(self.link())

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


def record():
    return os.path.join(quota.folder(), "takeover.json")


def settle(agent, want, done, again):
    """把一家调成想要的样子。返回做了什么：taken、restored，或 None 表示不用动。

    接管只做一次。之后用户自己又改了配置，就随他去；要再接管，手动运行一次本程序。
    插件挪了位置会悄悄接到新的地方，不算又接管一次。
    """
    had = done.get(agent.key)
    if had and had["choice"] != want:      # 换了选法，先回到最初的样子
        agent.backup()
        agent.restore(had.get("undo") or {})
        del done[agent.key]
        usage.save(record(), done)
    if want == SKIP:
        return "restored" if had else None
    same = bool(had) and had["choice"] == want and not again
    if same and (had.get("at") == HERE and had.get("rev", 1) == agent.rev or agent.dropped()):
        return None
    if want == KEEP and not agent.hides and agent.now() or agent.least and version(agent.program) < agent.least:
        return None
    agent.backup()
    keep = same and want == OURS and agent.key == "claude" and agent.now()      # 挪位置之前，用户自己又设了一条
    undo = agent.apply(KEEP if keep else want)      # 再接一次时，最初的样子仍以头一回记的为准
    done[agent.key] = {"choice": want, "undo": dict(undo, **(done.get(agent.key) or {}).get("undo") or {}), "at": HERE, "rev": agent.rev}
    usage.save(record(), done)
    return None if same else "taken"


def wanted():
    """setup 里 footer 写的是什么。"""
    agents = (usage.load(os.path.join(quota.folder(), "settings.json")) or {}).get("agents") or {}
    words = {True: OURS, KEEP: KEEP}
    return {key: words.get((agents.get(key) or {}).get("footer"), SKIP) for key in AGENTS} if agents else {}


def main(words):
    auto, back = words[:1] == ["auto"], words[:1] == ["--restore"]
    picked = {} if back else dict(w.split("=", 1) for w in words[auto:] if "=" in w)
    names = words[1:] if back else []
    if any("=" not in w for w in words[auto:] if not back) or not set(picked) | set(names) <= set(AGENTS) or not set(picked.values()) <= {OURS, KEEP, SKIP}:
        sys.exit(__doc__.strip())
    os.makedirs(quota.folder(), exist_ok=True)
    out = {"taken": [], "restored": [], "failed": []}
    with open(os.path.join(quota.folder(), "takeover.lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)      # 两次载入挨得近时，一个一个来
        done = usage.load(record()) or {}
        for key, want in ({key: SKIP for key in names or AGENTS} if back else picked or wanted()).items():
            agent = AGENTS[key]()
            lost, mark = done.get("failed") or {}, "%s %08x" % (want, agent.stamp())
            if auto and lost.get(key) == mark:      # 上次没成，配置也没改过，再试还是一样
                continue
            try:
                did = settle(agent, want, done, not auto) if agent.there() else None
            except (OSError, ValueError, subprocess.SubprocessError) as e:
                if not auto or key not in lost:      # 没成也只说一次，之后悄悄地试
                    out["failed"].append("%s：%s" % (agent.name, e))
                done["failed"] = dict(lost, **{key: mark})
                usage.save(record(), done)
                continue
            if key in lost:
                done["failed"] = {k: v for k, v in lost.items() if k != key}
                usage.save(record(), done)
            if did:
                out[did].append(agent.name)
    if auto:
        return json.dump(out, sys.stdout, ensure_ascii=False)
    for kind, text in (("taken", "已接管，新开的会话生效"), ("restored", "已还原"), ("failed", "没有完成")):
        for name in out[kind]:
            print("%s：%s" % (text, name))
    if not any(out.values()):
        print("没有要改的")
    return bool(out["failed"])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

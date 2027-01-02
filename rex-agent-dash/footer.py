#!/usr/bin/env python3
"""agent 自己的底栏：大纲不在旁边时写上同样的数据，大纲一开就空出来。

各家怎么接进来由 takeover.py 安排，这里是共用的部分：
    footer.py watch claude|pi 会话ID [工作目录]    一直开着，有变化就写一行 JSON：{"show": 显不显示, "sizes": [由宽到窄的排法]}
    footer.py antigravity [--quiet] [原来的状态栏命令]      当作 statusLine 的命令，画一次。原来的命令照常运行，有输出就用它的；加了 --quiet 就不用
    footer.py codex                              当作 MCP 服务，Codex 每秒来取一次
一种排法：{"width": 占几列, "rows": [[[文字, 颜色或 null, 是否加粗], …], …]}
大纲在不在旁边看 open.json，显示什么看 settings.json，都由大纲那边写好；数据由 usage.py 计算。
"""
import fcntl
import json
import math
import os
import re
import struct
import subprocess
import sys
import termios
import threading
import time
import unicodedata

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True
import canary
import quota
import usage

TICK = 0.2          # 秒。多久看一眼大纲开没开、记录变没变
IDLE = 60           # 记录没变时，隔这么久也重算一次：别的对话会用掉同一份额度
BORN = 1            # 新对话还没有记录时，隔这么久看一次有没有了
SETTLE = 1          # Claude 的后台任务换了对话，大纲要晚一点才认出来；这么多秒内先不写，免得底栏闪一下
STALE = 60          # open.json 这么久没人更新，就当大纲那边已经不在了
KEEP = 30           # 天。算好的用量、写给大纲的对话编号这么久没动过就清掉
TONE = 300          # 多久看一次主题换没换深浅
GAP = 3             # 两组之间隔几列
LONGEST = 12        # 余量的线条最长几格
NARROW = 72         # 不知道窗格多宽时按这个算
CODEX_ROWS = 3      # Codex 底部最多四行，留一行给快捷键提示
CODEX_INSET = 4     # 左右各空两列
CODEX_NARROW = 39   # 连 Rex 也查不到宽度时，按三等分的窄窗格排，再让 Codex 合行
AGENT = os.getppid()      # 起本程序的那个 agent


# ---- 写法。与 status.lua 一致，由 tests/footer_test.py 核对 ----

def count(n):
    for top, unit, form in ((1e3, 1, "%.0f"), (9950, 1e3, "%.1fk"), (999500, 1e3, "%.0fk"), (9.95e6, 1e6, "%.1fM"), (9.995e8, 1e6, "%.0fM")):
        if n < top:
            return form % (n / unit)
    return "%.1fB" % (n / 1e9)


def amount(v):
    if not isinstance(v, (int, float)):
        return str(v)
    return count(v) if v >= 1e4 else "%d" % v if v % 1 == 0 else "%.2f" % v


def remain(s):
    if s < 60:
        return ""
    d, h, m = int(s // 86400), int(s % 86400 // 3600), int(s % 3600 // 60)
    if d:
        return "%dd%dh" % (d, h) if d < 10 else "%dd" % d
    if h:
        return "%dh%dm" % (h, m) if h < 10 else "%dh" % h
    return "%dm" % m


def width(text):
    return sum(2 if unicodedata.east_asian_width(c) in "WF" else 0 if unicodedata.combining(c) else 1 for c in text)


def span(part):
    return sum(width(s[0]) for s in part)


def blend(colors, t):
    x = t * (len(colors) - 1)
    i = min(int(x), max(0, len(colors) - 2))
    a, b = colors[i], colors[min(i + 1, len(colors) - 1)]
    return "#" + "".join("%02x" % int(math.floor(p + (q - p) * (x - i) + 0.5)) for p, q in ((int(a[k:k + 2], 16), int(b[k:k + 2], 16)) for k in (1, 3, 5)))


def groups(u, own, rules, dark, now):
    """用量 → 四组：模型与档位、token 与速度、上下文与额度、金额。前两组和末一组是几段文字，余量是 (名称, 百分比, 颜色, 小字)。"""
    show, labels, names = own["show"], own["labels"], own.get("names") or {}
    colors = own["colors"]["dark" if dark else "light"]
    dim, track = colors["dim"], colors["track"]

    def tier(name, v):
        return colors[rules["ladder"][name][sum(v >= c for c in own["levels"][name])]]

    model, nums, gauges, money = [], [], [], []
    if show["model"] and u.get("model"):
        name = names.get(u["model"], u["model"])
        if u.get("variant"):
            name += " [%s]" % u["variant"]
        maker = next((words[0] for words in rules["maker"] if any(re.search(w.replace("%", "\\"), u["model"].lower()) for w in words)), "other")
        model += [(c, blend(colors["model_" + maker], i / max(1, len(name) - 1)), True) for i, c in enumerate(name)]
        provider = show["provider"] and u.get("provider")
        if provider and names.get(provider, provider):
            model.append((" (%s)" % names.get(provider, provider), dim))
    if show["effort"] and u.get("effort"):
        color, level = colors["effort_" + (rules["effort"].get(u["effort"]) or "high")], u.get("level")
        model += [(" ", None)] if model else []
        if own["effort"] == "bar" and level and level[1] > 1:
            for i in range(1, level[1] + 1):
                on = i <= level[0]
                model += [("━" if on else "─", color if on else track)] if i > 1 else []
                model.append(("●" if i < level[0] else "◉" if on else "○", color if on else dim))
        else:
            model.append((u["effort"], color))

    def item(name, text, color=None):
        nums.extend([(" ", None)] * bool(nums) + [(labels[name] + " " * (width(labels[name]) > 1), dim), (text, color)])
    seen, inside = u["input"] + u["cache_read"], []
    if show["input"]:
        item("input", count(u["input"]), None if u["input"] else dim)
    if show["cache_read"] and (u["cache_read"] or not show["input"]):
        inside.append((labels["cache_read"] + count(u["cache_read"]), dim))
    left = u["cache_until"] - now if show["cache_left"] and u.get("cache_until") else None
    if left is not None and (left > 0 or u.get("cache_gone")):      # 时长只是保底的，到点了也可能还在，就不写
        inside.append((("·" if inside else "") + labels["cache_left"], dim))
        inside.append(("cold", colors["red"]) if left <= 0 else ("%dm" % (left // 60) if left >= 60 else "<1m", dim))
    if inside:
        nums += [("(", dim)] + inside + [(")", dim)]
    if show["cache_hit"]:
        hit = 100 * u["cache_read"] / seen if seen else None
        item("cache_hit", "%d%%" % hit if seen else "--", tier("cache_hit", hit) if seen else dim)
    if show["cache_miss"] and u.get("misses"):
        nums += [(" ", None)] if nums and not show["cache_hit"] else []
        nums.append((labels["cache_miss"] + str(u["misses"]), dim))
    if show["output"]:
        item("output", count(u["output"]), None if u["output"] else dim)
    if show["speed"]:
        item("speed", "%.0f" % u["speed"] if u.get("speed") else "--", tier("speed", u["speed"]) if u.get("speed") else dim)

    if show["context"]:
        size, value, color = u.get("size") or 0, None, dim
        if size and u.get("used") is not None:
            used = max(0, min(100, math.floor(100 * u["used"] / size + 0.5)))
            value, color = used if own["context"] == "used" else 100 - used, tier("context", 100 - used)
        folded = labels["compact"] + str(u["folded"]) if show["compact"] and u.get("folded") else ""
        gauges.append((labels["context"], value, color, " ".join(filter(None, (re.sub(r"\.0(?=\w$)", "", count(size)) if size else "", folded)))))
    for q in u.get("quotas") or []:
        name = "five_hour" if q["minutes"] <= 1440 else "week"
        if not show[name]:
            continue
        left, label = q.get("left"), q.get("label") or labels[name]
        if not q.get("label") and label and q["minutes"] not in (300, 10080):
            label = "%.0fh" % (q["minutes"] / 60) if q["minutes"] < 1440 else "%.0fd" % (q["minutes"] / 1440)
        if left is None or (q.get("resets_at") and q["resets_at"] <= now):
            gauges.append((label, None, dim, ""))
            continue
        note = remain(q["resets_at"] - now) if q.get("resets_at") else ""
        if show["balance"] and q.get("balance"):
            note += "(%s)" % amount(q["balance"])
        gauges.append((label, 100 - left if own["quota"] == "used" else left, tier("quota", left), note))

    if show["balance"] and u.get("balance"):
        money += [(labels["balance"], dim), (amount(u["balance"]), None)]
    if show["cost"]:
        money += [("  ", None)] if money else []
        money.append((labels["cost"] + " " * (width(labels["cost"]) > 1), dim))
        if not u.get("cost"):
            money.append(("$--" if u.get("cost") is None else "$0.00", dim))
        for i, (kind, v) in enumerate(u.get("cost") or []):
            money += [(" + ", dim)] if i else []
            dollars = v / rules["yuan"] if kind == "CNY" else v
            money.append((("¥" if kind == "CNY" else "$") + ("%.2f" if v < 1000 else "%.0f") % v, tier("cost", dollars) if v else dim))
        money += [("*", dim)] if u.get("cost_guess") and u.get("cost") else []      # 有的型号还没有单价，按上一代的算
    return model, nums, [(g, dim, track) for g in gauges], money


def bars(gauges, long, gap=2):
    """几项余量写成一段，long 是线条的长度，0 是只写数字。"""
    out = []
    for (name, value, color, note), dim, track in gauges:
        out += [(" " * gap, None)] if out else []
        out += [(name + " ", dim)] if name else []
        if long:
            on = max(1 if value else 0, math.floor(long * (value or 0) / 100 + 0.5))
            out += [("━" * on, color), ("━" * (long - on), track), (" ", None)]
        out += [("--" if value is None else str(round(value)), color), (" " + note if note else "", dim)]
    return out


def line(parts, gap=GAP):
    out = []
    for part in filter(None, parts):
        out += ([(" " * gap, None)] if out else []) + part
    return out


def spread(nums, gap):
    """数据各项之间隔几列。"""
    return [(" " * gap, None) if s[0] == " " else s for s in nums]


def pair(model, nums, gauges, money, lengths):
    """两行：挑合适的线条长度和疏密，使两行差不多长；还差几列就加在组与组之间，两头对齐。"""
    ways = [([model, spread(nums, k)], [bars(gauges, n), money], n) for n in ([n for n in lengths if n] or lengths) for k in (1, 2)]
    upper, lower, _ = min(ways, key=lambda w: (abs(span(line(w[0])) - span(line(w[1]))), -w[2]))
    rows = [list(filter(None, r)) for r in (upper, lower)]
    longest = max(span(line(r)) for r in rows)
    out = []
    for r in rows:
        short = longest - span(line(r))
        out.append(line(r, GAP + short if len(r) > 1 and short <= 4 else GAP))
    return out


def sizes(model, nums, gauges, money, bar=True, *, wide_only=False):
    """从宽到窄的几种排法。只在组与组之间折行：一行 → 前两组一行、后两组一行 → 模型、数据、余量与金额各一行 → 四行 → 只剩余量。"""
    lengths = list(range(LONGEST, 2, -1)) + [0] if bar and gauges else [0]
    tries = [[line([model, spread(nums, 1 + (n > 8)), bars(gauges, n), money])] for n in lengths if n in (0, 4, 6, 8, 10)]
    if model or nums:
        tries += [pair(model, nums, gauges, money, lengths), pair(model, nums, gauges, money, [0])]
    if not wide_only:
        if model or nums:
            tries += [[model] + pair([], nums, gauges, money, lengths), [model] + pair([], nums, gauges, money, [0])]
        tries += [[model, nums, bars(gauges, 0), money], [bars(gauges, 0)]]
    out = []
    for rows in tries:
        rows = [r for r in rows if r]
        wide = max(map(span, rows), default=0)
        if rows and (not out or wide < out[-1]["width"]):
            out.append({"width": wide, "rows": [merge(r) for r in rows]})
    return out


def codex_rows(model, nums, gauges, money, bar=True, *, columns, limit):
    """Codex 超出行数会把后面的内容整个截掉。优先按原样排一两行，窄时让余量和金额共用一行。"""
    room = (columns or CODEX_NARROW) - CODEX_INSET
    if columns:
        wide = pick(sizes(model, nums, gauges, money, bar, wide_only=True), room, limit)
        if wide:
            return wide

    # 带供应商的长型号先省掉档位条的连线，超长的用量行先去掉项目间的空格。
    if span(model) > room:
        model = [s for s in model if s[0] not in ("━", "─")]
    if span(nums) > room:
        nums = spread(nums, 0)
    upper = [p for p in (model, nums) if p]
    # 有 Canary 提醒时只剩两行。先尝试合并相邻两组，实在放不下时优先保留数字。
    if len(upper) == limit and (gauges or money):
        rest = line([nums, bars(gauges, 0, 1), money], 1)
        if span(line(upper, 1)) <= room:
            upper = [line(upper, 1)]
        elif span(rest) <= room:
            return [merge(model), merge(rest)]
        else:
            upper = [nums]

    # 先缩短线条，还是挤就收紧间距，最后才去掉线条。每条线后还要留一格。
    best = None
    for gap, between in ((2, GAP), (2, 2), (1, 1)):
        lower = line([bars(gauges, 0, gap), money], between)
        spare = room - span(lower)
        if spare < 0:
            continue
        if best is None:
            best = lower
        if bar and gauges and spare >= 4 * len(gauges):
            n = min(LONGEST, spare // len(gauges) - 1)
            best = line([bars(gauges, n, gap), money], between)
            break
    if best is not None:
        return [merge(r) for r in upper + [best] if r]

    # 倒计时、余额或金额太长时，在各项余量之间折行。金额也可挪到前面仍有空位的一行。
    rows = []
    for part in filter(None, upper + [bars([g], 0) for g in gauges] + [money]):
        places = range(len(rows) - 1, -1, -1) if part is money else [len(rows) - 1]
        for i in places:
            if i >= 0 and span(rows[i]) + 1 + span(part) <= room:
                rows[i] = line([rows[i], part], 1)
                break
        else:
            rows.append(part)
    return [merge(r) for r in rows[-limit:]]


def merge(row):
    """相邻的同色文字并成一段。空格不论颜色。"""
    out = []
    for text, color, *bold in row:
        bold = bool(bold and bold[0])
        if not text:
            continue
        if out and out[-1][2] == bold and (out[-1][1] == color or not text.strip()):
            out[-1][0] += text
        else:
            out.append([text, color, bold])
    return out


def pick(all_sizes, columns, rows=9):
    """放得下的里面最宽的那种。"""
    return next((s["rows"] for s in all_sizes if s["width"] <= columns and len(s["rows"]) <= rows), [])


def ansi(rows):
    def paint(text, color, bold):
        rgb = color and "\033[38;2;%d;%d;%dm" % tuple(int(color[i:i + 2], 16) for i in (1, 3, 5))
        return "%s%s%s\033[0m" % ("\033[1m" if bold else "", rgb or "", text) if color or bold else text
    return "\n".join("\033[0m" + "".join(paint(*s) for s in row) for row in rows)


# ---- 数据 ----

def path(*names):
    return os.path.join(quota.folder(), *names)


def dark_theme(block):
    """终端的主题是深是浅，由大纲那边记下；没有就自己问 Rex。"""
    try:
        with open(path("tone")) as f:
            known, age = f.read().strip(), time.time() - os.fstat(f.fileno()).st_mtime
    except OSError:
        known, age = "", TONE
    if block and age >= TONE:
        area = {"from": {"tag": "screen", "x": 0, "y": 0}, "to": {"tag": "screen", "x": 1, "y": 0}}
        try:
            got = subprocess.run(["rex", "block", "call", "-b", block, "format", json.dumps({"format": "vt", "extra_palette": True, "area": area})],
                                 stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=2)
            lights = palette(json.loads(got.stdout).get("content") or "")
        except (OSError, ValueError, subprocess.SubprocessError):
            lights = []
        if len(lights) == 6:
            known = "dark" if (lights[2] + lights[3]) / 2 > 0.26 else "light"
        try:
            os.makedirs(quota.folder(), exist_ok=True)
            with open(path("tone"), "w") as f:
                f.write(known)
        except OSError:
            pass
    return known != "light"


def palette(content):
    """调色板里那六个彩色有多亮，从暗到亮。"""
    def linear(h):
        v = int(h, 16) / 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    found = re.findall(r"\x1b\]4;([1-6]);rgb:(\w\w)\w*/(\w\w)\w*/(\w\w)", content)
    return sorted(0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) for _, r, g, b in found)


def within(pid, above):
    """pid 是不是 above 底下的进程。"""
    try:
        got = subprocess.run(["ps", "-axo", "pid=,ppid="], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=2).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    parents, seen = dict(map(int, l.split()) for l in got.splitlines() if len(l.split()) == 2), set()
    while pid in parents and pid not in seen:
        seen.add(pid)
        pid = parents[pid]
        if pid == above:
            return True
    return False


# 开终端的程序可以用环境变量提两个要求，不用认识它是谁：
#   AGENT_DASH_MIN_COLS   终端窄于这么多列时，底栏让出来
#   AGENT_DASH_TONE       一个文件的路径，里面写着 dark 或 light，随时可以改

def least():
    n = os.environ.get("AGENT_DASH_MIN_COLS") or ""
    return int(n) if n.isdigit() else 0


def narrow(columns):
    """不知道多宽就照常写。"""
    return bool(columns) and columns < least()


def host_dark():
    """开终端的程序说的深浅，没说是 None。文件不在时看它启动时给的 COLORFGBG。"""
    name = os.environ.get("AGENT_DASH_TONE")
    if not name:
        return None
    try:
        with open(name) as f:
            return f.read(8).strip() != "light"
    except OSError:
        return not re.search(r";(?:7|15)$", os.environ.get("COLORFGBG") or "")


def background(agent):
    return agent == "claude" and bool(os.environ.get("CLAUDE_JOB_DIR"))


class Feed:
    """一场对话的底栏该写什么。"""

    def __init__(self, agent, sid, cwd="", block=None):
        self.agent, self.sid, self.cwd = agent, sid, cwd
        if block is None:      # 空的是不知道在哪个窗格。Claude 的后台任务继承的是后台服务启动时的窗格，不作数
            block = "" if background(agent) else os.environ.get("REX_BLOCK") or ""
        self.block = block
        self.file = path("usage", "%s-%s.json" % (agent, sid or "new"))
        self.got = usage.load(self.file) or {}
        self.trace, self.due, self.idle, self.dark, self.toned = None, 0, 0, True, 0
        self.born, self.seek = False, 0
        self.hosted = True      # 环境变量是不是自己这个终端给的
        self.stamp, self.panes, self.since = None, {}, 0
        self.settings, self.set_at = None, None
        if self.block and sid:
            self.tell()

    def tell(self):
        """告诉大纲这个窗格里是哪场对话：不是每家都会报给 Rex。带上 agent 的进程号，换了一次运行就不算数。"""
        name, mine = path("seats", self.block.split(":")[-1] + ".json"), {"agent": self.agent, "sid": self.sid, "pid": AGENT}
        old = usage.load(name)
        if old != mine and not (isinstance(old, dict) and old.get("pid") != AGENT and within(AGENT, old.get("pid"))):      # 窗格里的 agent 又起了一个，如 claude -p，不算
            usage.save(name, mine)

    def config(self):
        """大纲那边写好的设置；没有就什么都不显示。"""
        try:
            at = os.stat(path("settings.json")).st_mtime_ns
        except OSError:
            return None
        if at != self.set_at:
            self.settings, self.set_at = usage.load(path("settings.json")), at
        return self.settings

    def covered(self):
        """大纲正开在旁边。一直运行时按自己的钟算多久没更新，电脑睡着的时间不算在内。"""
        try:
            at = os.stat(path("open.json")).st_mtime_ns
        except OSError:
            return False
        if at != self.stamp:
            self.since = time.monotonic() - (max(0, time.time() - at / 1e9) if self.stamp is None else 0)
            self.stamp, self.panes = at, (usage.load(path("open.json")) or {}).get("panes") or {}
        # 不知道在哪个窗格时凭会话编号认；大纲从标题里得来的编号只有前面一段
        here = self.block in self.panes if self.block else self.sid and any(sid and self.sid.startswith(sid) for sid in self.panes.values())
        return bool(here) and time.monotonic() - self.since < STALE

    def refresh(self, hasty=False):
        """该重算就重算。hasty 为真时，刚算过不久就先用着。返回有没有变。"""
        config, now = self.config(), time.time()
        own = config and config["agents"].get(self.agent)
        if not own or not own.get("footer") or now < self.due or hasty and now - self.got.get("at", 0) < 2:
            return False
        trace, new = [self.trail(p) for p in self.got.get("watch") or []], False
        if not self.born and now >= self.seek:
            self.born, self.seek = usage.find(self.agent, self.sid), now + BORN
            new = self.born
        if self.trace is not None and trace == self.trace and now < self.idle and not new:
            return False
        show, command = own["show"], own.get("quota_command") or None
        ask = show["five_hour"] or show["week"] or bool(command and show["balance"])
        try:
            made = usage.measure(self.agent, self.sid, usage.parse(self.got.get("state")), config.get("prices") or None,
                                 ask=ask, cwd=self.cwd, command=command, every=own.get("quota_every") or 60)
        except Exception:      # 记录格式变了之类，过一阵再试，先照旧显示
            self.due = now + 30
            return False
        changed = made["status"] != self.got.get("status")
        same = made["watch"] == self.got.get("watch")
        self.got = dict(made, at=time.time())
        usage.save(self.file, self.got)
        self.trace = trace if same else []
        self.idle = now + IDLE
        for q in made["status"].get("quotas") or []:
            if now < (q.get("resets_at") or 0) < self.idle:
                self.idle = q["resets_at"]
        self.due = self.got["at"] + max(2, (self.got["at"] - now) * 20)      # 越长的对话算得越稀，不占电脑
        return changed

    @staticmethod
    def trail(name):
        try:
            s = os.stat(name)
            return s.st_size, s.st_mtime_ns
        except OSError:
            return None

    def view(self, arrange=sizes):
        config = self.config()
        own = config and config["agents"].get(self.agent)
        if not own or not own.get("footer") or self.covered():
            return {"show": False}
        now, told = time.time(), host_dark() if self.hosted else None
        if told is not None:
            self.dark = told
        elif now - self.toned > TONE:
            self.dark, self.toned = dark_theme(self.block), now
        if not self.got.get("status"):
            return {"show": True, "sizes": []}
        return {"show": True, "sizes": arrange(*groups(self.got["status"], own, config["rules"], self.dark, now), bar=own["gauge"] != "text")}


def clean():
    for name in ("usage", "seats"):
        try:
            for f in os.scandir(path(name)):
                if time.time() - f.stat().st_mtime > KEEP * 86400:
                    os.unlink(f.path)
        except OSError:
            pass


# ---- 各家的入口 ----

def watch(agent, sid, cwd):
    """跟着 agent 一起运行，它退出就退出。先把上次算好的写出去，再去算新的。"""
    parent, last, feed = os.getppid(), None, Feed(agent, sid, cwd)
    begin = time.monotonic() + (SETTLE if background(agent) else 0)
    clean()
    while os.getppid() == parent:
        view = {"show": False} if narrow(columns_of("/dev/tty")) else feed.view()      # agent 报给插件的宽度扣掉了边距，直接问终端
        early = view["show"] and time.monotonic() < begin
        view = json.dumps(view, ensure_ascii=False)
        if view != last and not early:
            print(view, flush=True)
            last = view
        if feed.covered() or not feed.refresh():
            time.sleep(TICK)


def columns_of(name):
    """某个终端现在有多少列。"""
    try:
        fd = os.open(name, os.O_RDONLY | os.O_NOCTTY | os.O_NONBLOCK)
        try:
            return struct.unpack("4H", fcntl.ioctl(fd, termios.TIOCGWINSZ, b"\0" * 8))[1] or None
        finally:
            os.close(fd)
    except OSError:
        return None


def antigravity(command):
    raw, quiet = sys.stdin.buffer.read(), command[:1] == ["--quiet"]
    command = command[quiet:]
    got = usage.parse(raw) or {}
    changed = quota.keep("antigravity", got)

    feed = Feed("antigravity", quota.session_id("antigravity", got), got.get("cwd") or "")
    columns = columns_of("/dev/tty") or got.get("terminal_width")

    def away():
        return feed.covered() or narrow(columns)

    def draw():
        if away():
            return ""
        feed.refresh(hasty=got.get("agent_state") == "working" and not changed)
        return ansi(pick(feed.view().get("sizes") or [], columns or NARROW))
    if not command:
        return print(draw())
    # 原来的命令接着用本进程跑，它靠进程号认 agent；它写了什么由子进程接住，写了就用它的
    r, w = os.pipe()
    if os.fork():
        os.dup2(w, 1)
        os.close(r)
        os.close(w)
        quota.hand_over(raw, command)
    os.close(w)
    with os.fdopen(r, "rb") as f:
        theirs = f.read().decode(errors="replace")
    print("" if away() else theirs.rstrip("\n") if theirs.strip() and not quiet else draw(), flush=True)
    os._exit(0)


URI = "ui://rex-agent-dash/footer"
TOOL = {"name": "statusline", "title": "rex-agent-dash", "description": "Terminal status line for this Codex thread.",
        "inputSchema": {"type": "object", "properties": {}}, "_meta": {"openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": URI}]}}}


def codex_tty():
    """父进程是 Codex 客户端时有终端，共用后台时是 ? 或 ??。查不到时稍后再试。"""
    try:
        return subprocess.run(["/bin/ps", "-o", "tty=", "-p", str(AGENT)], stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=2).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def rex_columns(sid):
    """共用后台不能信环境里的窗格号。用 Rex 从标题读到的会话编号匹配，同一场开了两处就取较窄的。"""
    widths = usage.load(path("columns.json"))
    if not isinstance(widths, dict):
        return None
    return min((n for prefix, n in widths.items() if len(prefix) >= 25 and sid.startswith(prefix)
                and type(n) is int and n > 0), default=None)


def codex():
    feeds, name = {}, codex_tty()

    def work():      # 计算放在后台，来取的时候立刻就给
        nonlocal name
        retry = time.monotonic() + 2
        while True:
            if not name and time.monotonic() >= retry:
                name = codex_tty()
                retry = time.monotonic() + 10
            for feed in list(feeds.values())[-1:]:
                if not feed.covered():
                    feed.refresh()
            time.sleep(TICK)

    def read(params):
        state = (params.get("_meta") or {}).get("com.openai/codex-statusline-state") or {}
        thread = state.get("thread") or {}
        sid = thread.get("id") or ""
        tty = name if name not in ("?", "??") else ""
        block = os.environ.get("REX_BLOCK", "") if tty else ""
        if sid not in feeds or feeds[sid].block != block:
            feeds.clear()
            feeds[sid] = Feed("codex", sid, state.get("cwd") or thread.get("cwd") or "", block=block)
        feeds[sid].hosted = bool(tty)
        columns = (tty and columns_of("/dev/" + tty)) or rex_columns(sid)

        def node(kind, children, **props):
            return {"type": kind, "props": {k: v for k, v in props.items() if v is not None}, "children": children}

        def row(part):
            return node("row", [node("text", [t], color=c, weight="bold" if b else None, preserveWhitespace=True) for t, c, b in part], gap=0, wrap="nowrap")

        alert = canary.line(sid, feeds[sid].block, AGENT)

        def arrange(*args, **kwargs):
            return codex_rows(*args, **kwargs, columns=columns, limit=CODEX_ROWS - bool(alert))

        rows = [] if tty and narrow(columns) else [row(r) for r in feeds[sid].view(arrange).get("sizes") or []]
        body = node("col", rows, gap=0) if columns else node("row", rows, gap=GAP, rowGap=0, wrap="wrap")
        if alert:
            body = node("col", [row([alert]), body], gap=0)
        return {"contents": [{"uri": URI, "mimeType": "application/json", "text": json.dumps(body, ensure_ascii=False)}]}

    clean()
    threading.Thread(target=work, daemon=True).start()
    sys.stdout.reconfigure(encoding="utf-8")
    for text in sys.stdin.buffer:
        ask = usage.parse(text) or {}
        method, params = ask.get("method"), ask.get("params") or {}
        if "id" not in ask:
            continue
        if method == "initialize":
            result = {"protocolVersion": params.get("protocolVersion") or "2025-06-18", "capabilities": {"tools": {}, "resources": {}},
                      "serverInfo": {"name": "rex-agent-dash", "version": "1"}}
        elif method == "tools/list":
            result = {"tools": [TOOL]}
        elif method == "tools/call":
            result = {"content": []}
        elif method == "resources/list":
            result = {"resources": [{"name": "footer", "uri": URI, "mimeType": "application/json"}]}
        elif method == "resources/templates/list":
            result = {"resourceTemplates": []}
        elif method == "resources/read":
            result = read(params)
        elif method == "ping":
            result = {}
        else:
            print(json.dumps({"jsonrpc": "2.0", "id": ask["id"], "error": {"code": -32601, "message": "Method not found"}}), flush=True)
            continue
        print(json.dumps({"jsonrpc": "2.0", "id": ask["id"], "result": result}, ensure_ascii=False), flush=True)


def main():
    kind, rest = sys.argv[1], sys.argv[2:]
    try:
        if kind == "watch":
            watch(rest[0], rest[1] if rest[1] != "-" else "", (rest + ["", ""])[2])
        elif kind == "antigravity":
            antigravity(rest)
        elif kind == "codex":
            codex()
    except (BrokenPipeError, KeyboardInterrupt):
        os._exit(0)


if __name__ == "__main__":
    main()

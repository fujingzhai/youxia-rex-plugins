#!/usr/bin/env python3
"""算一场对话的用量：模型、token、速度、金额、上下文和订阅额度。

用法：usage.py claude|codex|antigravity|pi 会话ID|-
标准输入：{"state": 上次输出里的 state 或 null, "prices": 用户自定的单价或 null, "quota": 要不要额度, "cwd": 工作目录,
          "command": 用户自定的查额度的命令或 null, "every": 隔多少秒查一次}
输出：{"state": 交给下次的进度, "watch": [变了就该重算的文件], "status": {…}}
会话记录只读新增的部分，读到哪里记在 state 里，由调用方保管。

usage.py codex-quota：请 Codex 查一次额度，存进 quota-codex.json。
usage.py quota-command：运行用户自定的命令，存下它给出的额度。这两种由上面的用法在后台启动。
"""
import fcntl
import fnmatch
import glob
import json
import os
import re
import shutil
import signal
import sqlite3
import subprocess
import sys
import threading
import time
import zlib
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)      # 用 python3 -I 运行时不会自己找这里
sys.dont_write_bytecode = True
from collect import claude_chain, claude_prompt, codex_prompt
HOME = os.path.expanduser("~")
VERSION = 7      # 重新计算旧记录中带 Gemini 变体后缀的请求
SPEED_MIN = 100      # 输出太少时，耗时几乎全是等首字，不计入速度
PIECES = 32          # 一条提问的花费最多分几段记
YUAN = 7             # 人民币折成美元再比高低
MISS_MIN = 2000      # 能从缓存拿到的不到这么多 token，重读了也不计较
WEEK = 7 * 86400
EFFORTS = ["low", "medium", "high", "xhigh", "max"]      # 查不到某个模型有几档思考时按这个
ASK = 300             # Codex 的额度旧了这么多秒就再查一次
PATIENCE = 20        # 自定的命令最多跑这么多秒
TAIL = 256 * 1024    # 从别的 Codex 会话末尾读这么多，找最近一次额度


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def parse(text):
    try:
        got = json.loads(text or "null")
    except (TypeError, ValueError):
        return None
    return got if isinstance(got, dict) else None


def stamp(text):
    try:
        return datetime.fromisoformat(re.sub(r"(\.\d{1,6})\d*", r"\1", text).replace("Z", "+00:00")).timestamp()
    except (TypeError, ValueError):
        try:
            return datetime.fromisoformat(re.sub(r"\.\d+", "", text).replace("Z", "+00:00")).timestamp()
        except (TypeError, ValueError):
            return None


# ---- 单价 ----

def gemini_variant(model):
    """保留实际返回的 ID。只在显示标记和查基础价时拆出已知后缀。"""
    m = re.fullmatch(r"(gemini-[\w.-]+)-(control|a|s|ss|h|r)", model, re.I)
    return (m[1], m[2].lower()) if m else (model, None)


def lineage(name):
    """把型号拆成系列和版本号：claude-opus-5-7 是 ("claude-opus-#", (5, 7))。看不出版本号的给 None；120b 这类是大小，不是版本。"""
    name = re.sub(r"\[.*?\]", "", name.lower()).split("/")[-1].replace(" ", "-")
    name = re.sub(r"-(20\d\d-\d\d-\d\d|20\d{6}|\d{6}|\d{4}|preview|exp|experimental|beta|latest|thinking|tiered[^:]*)(?=$|[-:])", "", name)
    name = re.sub(r"(?<=\d)-(?=\d{1,2}(?:$|[-.:]))", ".", name)
    m = re.search(r"\d+(?:\.\d+)*(?![\d.]*b\b)", name)
    return m and (name[:m.start()] + "#" + name[m.end():], tuple(int(n) for n in m.group().split(".")))


class Prices:
    """用户自定的在先，其次 Claude Code 自己缓存的官方价，最后是随插件附带的表。"""

    def __init__(self, own):
        book = load(os.path.join(HERE, "prices.json")) or {}
        self.zone = timezone(timedelta(hours=book.get("timeZone", 8)))
        self.holidays = [d.split("..") for d in book.get("holidays", [])]
        names = {"cache_read": "cacheRead", "cache_write": "cacheWrite", "cache_write_1h": "cacheWrite1h", "cache_minutes": "cacheMinutes"}
        mine = [([k.lower()], [{names.get(n, n): x for n, x in v.items()}]) for k, v in (own or {}).items()]
        self.models = [m for m in mine if "input" in m[1][0]]      # 可以只写缓存能留多久，不改单价
        self.own = [rules for _, rules in self.models]
        official = self.official()
        self.models += [([k], [r]) for k, r in official.items()]
        self.models += [(m["ids"] + [m["name"]], m["rules"]) for m in book.get("models", [])]      # 名称只给 borrow 认版本用
        self.lives = mine + self.models
        self.found, self.near = {}, {}
        self.mark = zlib.crc32(json.dumps([own or {}, official, book], sort_keys=True).encode())      # 单价变了，以前算的要重来

    @staticmethod
    def official():
        config = os.environ.get("CLAUDE_CONFIG_DIR")
        got = load(os.path.join(config, ".claude.json") if config else os.path.join(HOME, ".claude.json")) or {}
        names = {"inputTokens": "input", "outputTokens": "output", "promptCacheReadTokens": "cacheRead",
                 "promptCacheWriteTokens": "cacheWrite", "promptCacheWrite1hTokens": "cacheWrite1h"}

        def rule(raw):
            return dict({new: raw[old] for old, new in names.items() if isinstance(raw.get(old), (int, float))}, currency="USD")
        out = {}
        for model, raw in (got.get("additionalModelCostsCache") or {}).items():
            if not isinstance(raw, dict) or not {"inputTokens", "outputTokens", "promptCacheReadTokens"} <= raw.keys():
                continue
            out[model] = rule(raw)
            long = raw.get("longPrompt")
            if isinstance(long, dict) and long.get("abovePromptTokens"):
                out[model]["tiers"] = [dict(rule(long), above=long["abovePromptTokens"])]
            if isinstance(raw.get("fast"), dict):
                out[model + ":fast"] = dict(out[model], **rule(raw["fast"]))
        return out

    def rules(self, model):
        if model not in self.found:
            name = re.sub(r"\[.*\]$", "", model.lower()).split("/")[-1]
            short = re.sub(r"-(20\d{6}|n|tiered.*|thinking|latest)$", "", name)
            self.found[model] = next((rules for want in dict.fromkeys((name, short, gemini_variant(short)[0])) for ids, rules in self.models
                                      if any(fnmatch.fnmatchcase(want, i) for i in ids)), None)
        return self.found[model]

    def borrow(self, model):
        """表里没有这个型号，借同系列上一代的单价：新型号常常只改版本号，不改价。没有更早的，就借最接近的下一代。"""
        if model not in self.near:
            want, older, newer = lineage(model), {}, {}
            for ids, rules in self.models if want else ():
                for kin in filter(None, map(lineage, ids)):
                    if kin[0] == want[0]:
                        (older if kin[1] <= want[1] else newer).setdefault(kin[1], rules)
            self.near[model] = older[max(older)] if older else newer[min(newer)] if newer else None
        return self.near[model]

    def life(self, model):
        """这个模型的缓存官方说能留多久：(秒数, 到点是不是一定没了)。没有写明时长的给 None。"""
        name = re.sub(r"\[.*\]$", "", model.lower()).split("/")[-1]
        for ids, rules in self.lives:
            if any(fnmatch.fnmatchcase(name, i) for i in ids):
                for r in rules:
                    if number(r.get("cacheMinutes")):
                        return r["cacheMinutes"] * 60, not r.get("cacheMayStay")
        near = (not self.rules(model) and self.borrow(model) or [{}])[0]
        return (near["cacheMinutes"] * 60, False) if near.get("cacheMayStay") else None      # 官方说以后的型号也一样的，才能照搬

    def custom(self, model):
        """这个模型的单价是不是用户自定的。"""
        return any(self.rules(model) is r for r in self.own)

    def applies(self, when, at):
        if not when:
            return True
        if when.get("from") and at < stamp(when["from"]) or when.get("to") and at >= stamp(when["to"]):
            return False
        local = datetime.fromtimestamp(at, self.zone)
        if when.get("weekdays") and local.isoweekday() not in when["weekdays"]:
            return False
        day, clock = local.strftime("%Y-%m-%d"), local.strftime("%H:%M")
        if when.get("excludeDates") and any(d[0] <= day <= d[-1] for d in self.holidays):
            return False
        return not when.get("intervals") or any(i["start"] <= clock < i["end"] for i in when["intervals"])

    def cost(self, model, at, fresh, write, write_1h, read, out, fast=False, find=None):
        """一次请求多少钱：(币种, 金额)；没有单价给 None。find 是怎么找单价，默认要型号对得上。"""
        find = find or self.rules
        rules = fast and find(model + ":fast") or find(model)
        rule = next((r for r in rules or [] if self.applies(r.get("when"), at)), None)
        if not rule:
            return None
        rate = rule
        for tier in rule.get("tiers") or []:
            if fresh + write + write_1h + read > tier["above"]:
                rate = dict(rule, **tier)
        price = rate["input"]
        total = (fresh * price + write * (rate.get("cacheWrite") or price)
                 + write_1h * (rate.get("cacheWrite1h") or price * 2)
                 + read * rate.get("cacheRead", price) + out * rate["output"])
        return rule.get("currency", "USD"), total / 1e6


# ---- 累计 ----

class Tally:
    active = None      # 登记的会话转到后台后，实际在用的编号
    variant = None      # 最近一次请求的变体标记，只用于显示
    ask, cwd, provider, key = False, "", "", ""      # 准不准请 Codex 查额度；窗格的工作目录，记录里没有时用；模型是哪个提供商的；速度记在哪个名下

    def __init__(self, sid, state, prices):
        self.prices = prices
        if not state or state.get("v") != VERSION or state.get("sid") != sid or state.get("mark") != prices.mark:
            state = {"v": VERSION, "sid": sid, "mark": prices.mark, "files": {}, "sum": [0, 0, 0], "speed": {}, "cost": {}, "missing": False, "borrowed": False, "models": [], "turns": [],
                     "before": None, "hot": [], "misses": 0, "folded": 0, "until": None, "sure": True}
        self.s = state

    def lines(self, path, needles):
        """逐条给出文件里新增的完整行；给 (记录, 这个文件自己的进度)。文件被改短时整场重来。"""
        mine = self.s["files"].setdefault(path, {"at": 0})
        try:
            f = open(path, "rb")
        except OSError:
            return
        with f:
            if os.fstat(f.fileno()).st_size < mine["at"]:
                raise Restart
            f.seek(mine["at"])
            for line in f:
                if not line.endswith(b"\n"):
                    break
                mine["at"] += len(line)
                if any(n in line for n in needles):
                    try:
                        record = json.loads(line)
                    except ValueError:
                        continue
                    if isinstance(record, dict):
                        yield record, mine

    def prompt(self, at):
        """新的一条提问。at 是时间或步骤号，只要先后可比，和 add 的 where 是同一种。"""
        turns = self.s["turns"]
        if at is None or turns and at <= turns[-1][0]:
            return
        if len(turns) >= 60:      # 条数一多，早先的只留总数，晚到的也并进去
            old = turns[-60]
            old[1:] = [1 << 30, min(1, old[2]), [round(sum(old[3]), 5)] if old[3] else []]
        turns.append([at, 1, 0, []])      # 从哪里开始、几次请求并成一段、共几次请求、每段花了多少

    def spend(self, where, usd):
        """把一次请求的花费记到它所属的那条提问里。"""
        turns = self.s["turns"]
        if not turns:
            turns.append([0, 1, 0, []])
        t = next((t for t in reversed(turns) if where is None or t[0] <= where), turns[0])
        if len(t[3]) == PIECES and t[2] % t[1] == 0:
            t[1], t[3] = t[1] * 2, [round(a + b, 5) for a, b in zip(t[3][::2], t[3][1::2])]
        if t[2] % t[1] == 0:
            t[3].append(0)
        t[3][-1] = round(t[3][-1] + usd, 5)
        t[2] += 1

    def add(self, model, at, fresh, write, write_1h, read, out, fast=False, tokens=True, spent=None, where=None):
        if tokens:
            for i, n in enumerate((fresh + write + write_1h, out, read)):
                self.s["sum"][i] += n
        if not (fresh or write or write_1h or read or out):
            return
        if model not in self.s["models"]:
            self.s["models"].append(model)
        spend = (model or "", at or time.time(), fresh, write, write_1h, read, out, fast)
        got = self.prices.cost(*spend) or spent      # spent 是记录里现成的金额
        if not got:
            got = self.prices.cost(*spend, find=self.prices.borrow)
            self.s["borrowed"] = self.s["borrowed"] or bool(got)
        if got:
            self.s["cost"][got[0]] = self.s["cost"].get(got[0], 0) + got[1]
            self.spend(at if where is None else where, got[1] / YUAN if got[0] == "CNY" else got[1])
        else:
            self.s["missing"] = True

    def turn(self, model, at, prompt, read, life=None):
        """主对话的一次请求：缓存能留到什么时候；是不是把整段对话又重新读了一遍。

        缓存过期、换模型、改设置都会重读，能从缓存拿到的不足一半就算一次。提示明显变短的是压缩过或退回了前面，不算；
        从没命中过的模型不带缓存，也不算。
        """
        s = self.s
        if not prompt:
            return
        before = s["before"]
        if before and prompt > before[1] * 0.8 and (model in s["hot"] or before[0] in s["hot"]):
            could = min(before[1], prompt)
            s["misses"] += could >= MISS_MIN and read < could / 2
        if read and model not in s["hot"]:
            s["hot"].append(model)
        s["before"] = [model, prompt]
        s["until"], s["sure"] = [at + life[0], life[1]] if life and at else [None, True]

    def fold(self):
        """压缩了一次对话。新的内容还没进过缓存，要等下一次请求。"""
        self.s["folded"] += 1
        self.s["before"] = self.s["until"] = None

    def switch(self, model):
        """换了模型还没提问：原来的缓存用不上了。"""
        if self.s["before"] and self.s["before"][0] != model:
            self.s["until"] = None

    def pace(self, model, out, seconds):
        if out >= SPEED_MIN and seconds > 0:
            pair = self.s["speed"].setdefault(model or "", [0, 0])
            pair[0] += out
            pair[1] += seconds


class Restart(Exception):
    """记录被改写过，进度作废。"""


def number(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else 0


# ---- 额度 ----

def window(left, resets_at, minutes, now):
    """过期保留原时刻，等新数。来源没给时刻的照常显示。"""
    value = None if resets_at and resets_at <= now else max(0, min(100, round(left)))
    return {"left": value, "resets_at": resets_at or None, "minutes": minutes}


def place(cwd):
    return "~" if cwd.rstrip("/") == HOME else os.path.basename(cwd.rstrip("/")) or None


def quota_file(agent):
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state")
    return os.path.join(base, "rex-agent-dash", "quota-%s.json" % agent)


def save(path, data):
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        part = "%s.%d" % (path, os.getpid())
        with open(part, "w", encoding="utf-8") as f:
            json.dump(data, f)
        os.replace(part, path)
        return True
    except OSError:
        return False


def crossed(windows, at, asked, now):
    """上次成功以后刚过了重置时刻。查过、正在查或失败退避中，都等常规刷新。"""
    return asked <= at and any(at < number(w.get("resets_at")) <= now for w in windows if isinstance(w, dict))


def claim_query(path, saved, now):
    """多个窗格同时到点，共用一次查询。只在核对、登记时加锁。"""
    try:
        folder = os.path.dirname(path)
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, "quota.lock"), "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            return (load(path) or {}) == saved and save(path, dict(saved, asked=now))
    except OSError:
        return False


def cost_file(sid):
    return os.path.join(os.path.dirname(quota_file("")), "cost", sid + ".json")


def reporting(told):
    """只用还在运行的 agent 报来的选择。旧对话在别处续接时，仍以会话记录为准。"""
    pid = told.get("pid") if isinstance(told, dict) else None
    if not isinstance(pid, int) or pid <= 1:
        return False
    try:
        os.kill(pid, 0)
        return True
    except (OSError, OverflowError):
        return False


def saved_quotas(agent, group, now):
    """quota.py 从状态栏转存下来的额度。"""
    got = load(quota_file(agent)) or {}
    got = got.get(group) if group else got
    out = []
    for name, minutes in (("five_hour", 300), ("week", 10080)):
        w = (got or {}).get(name) if isinstance(got, dict) else None
        if isinstance(w, dict) and isinstance(w.get("left"), (int, float)):
            resets = number(w.get("resets_at"))
            if not resets or now - resets < WEEK:      # 过期一周还没有新消息，多半是换了套餐
                out.append(window(w["left"], resets, minutes, now))
    return out


# 用户自定的来源：一条命令，把额度写成 JSON 打印出来。放到后台跑，结果按 agent、提供商、模型分开存，下一轮就读得到

def custom_quotas(command, every, who, now):
    """返回 (额度, 余额, 存在哪个文件)。旧了就在后台再查一次。"""
    path = quota_file("%s-%08x" % (who["AGENT"], zlib.crc32(json.dumps([command, who["PROVIDER"], who["MODEL"]]).encode())))
    saved = load(path) or {}
    at, asked = number(saved.get("at")), number(saved.get("asked"))
    limits = saved.get("limits") or []
    due = now - max(at, asked) >= max(every, PATIENCE + 5)
    if (due or crossed(limits, at, asked, now)) and claim_query(path, saved, now):
        p = subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "quota-command"], stdin=subprocess.PIPE,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        with p.stdin:
            p.stdin.write(json.dumps({"command": command, "path": path, "who": who}).encode())
    if now - at >= WEEK:
        return [], None, path
    out = []
    for w in limits:
        q = window(w["left"], w["resets_at"], w["minutes"], now)
        out.append(dict(q, label=w["label"], balance=w.get("balance") if q["left"] is not None else None))
    return out, saved.get("balance"), path


def custom_run(asked):
    """跑一次命令。跑不成就留着上次的结果，把原因记在 error 里。"""
    command, path = asked["command"], asked["path"]
    words = ["/bin/sh", "-c", command] if isinstance(command, str) else [os.path.expanduser(w) for w in command]
    places = [os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin", os.path.join(HOME, ".local", "bin")]
    env = dict(os.environ, PATH=os.pathsep.join(filter(None, places)), **{"REX_DASH_" + k: v for k, v in asked["who"].items()})
    found, error = None, None
    try:
        p = subprocess.Popen(words, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=HOME, env=env, start_new_session=True)
        try:
            out, wrong = p.communicate(timeout=PATIENCE)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
            p.communicate()
            raise ValueError("%d 秒还没跑完" % PATIENCE)
        if p.returncode:
            raise ValueError("退出码 %d：%s" % (p.returncode, wrong.decode(errors="replace").strip()[-300:]))
        found = custom_read(json.loads(out))
    except (OSError, ValueError, TypeError) as e:
        error = str(e) or type(e).__name__
    saved = load(path) or {}
    save(path, dict(saved, error=error) if error else dict(found, asked=saved.get("asked"), at=time.time()))


def custom_read(got):
    """命令打印的内容：一列额度，或 {"limits": 一列额度, "balance": 余额}。"""
    got = {"limits": got} if isinstance(got, list) else got
    rows = (got.get("limits") or []) if isinstance(got, dict) else None
    if not isinstance(rows, list) or not all(isinstance(w, dict) for w in rows):
        raise ValueError("要打印一列额度，或 {\"limits\": …, \"balance\": …}")
    def amount(d):
        v = d.get("balance")
        return v if number(v) or isinstance(v, str) and v else None
    limits = []
    for w in rows:
        minutes, left, resets = w.get("minutes"), w.get("left"), w.get("resets_at")
        if left is None and w.get("used") is not None:
            left = 100 - w["used"]
        if not number(minutes) or left is None or number(left) != left:
            raise ValueError("额度要有 minutes，和 left 或 used：%s" % json.dumps(w, ensure_ascii=False))
        resets = stamp(resets) if isinstance(resets, str) else number(resets)
        limits.append({"minutes": minutes, "left": left, "resets_at": resets / 1000 if resets and resets > 1e11 else resets or None,
                       "label": str(w["label"])[:8] if w.get("label") else None, "balance": amount(w)})
    return {"limits": limits, "balance": amount(got)}


# ---- 各家 ----

def claude_name(model, catalog):
    if model in catalog and catalog[model].get("name"):
        return catalog[model]["name"]
    m = re.match(r"claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-|$)", model)
    return "%s %s" % (m.group(1).capitalize(), ".".join(filter(None, m.groups()[1:]))) if m else model


MANAGED = ("/Library/Application Support/ClaudeCode/managed-settings.json", "/etc/claude-code/managed-settings.json")
AUTO = 400000               # Claude Code 给原生 1M 模型定的自动压缩窗口
AUTO_SINCE = (2, 1, 334)    # 从这一版起


def tokens(v):
    """设置里写的窗口大小：200000、"500k"、"1M"。"""
    m = re.match(r"(\d+(?:\.\d+)?)([km]?)$", str(v).strip().lower())
    return max(100000, int(float(m.group(1)) * {"": 1, "k": 1000, "m": 1000000}[m.group(2)])) if m else 0


def claude_settings(base, cwd):
    """各级设置，优先的在前：(文件, 内容)。"""
    files = list(MANAGED) + [os.path.join(cwd, ".claude", n) for n in ("settings.local.json", "settings.json") if cwd]
    files = [f for f in files + [os.path.join(base, "settings.json")] if os.path.isfile(f)]
    return files, [d for d in map(load, files) if isinstance(d, dict)]


def claude_default(scopes, newest, told=""):
    """还没有回复时用的模型和思考档位。told 是 Claude Code 自己报的模型，没报才按设置推。newest 是最近一份模型表，新的型号在前。"""
    model = told or next((d["model"] for d in scopes if isinstance(d.get("model"), str)), "")
    model = re.sub(r"\[1m\]$", "", model if told else model.lower())
    if not told and not model.startswith("claude-"):      # opus、sonnet 这样的别名，指最新的那个
        family = "opus" if model == "opusplan" else model
        model = next((m for m in newest if family and m.startswith("claude-%s-" % family)), "")
    name = re.sub(r"-\d{8}$", "", model)
    effort = [((d.get("modelSettings") or {}).get(name) or {}).get("effortLevel") for d in scopes] + [d.get("effortLevel") for d in scopes]
    return model, next(filter(None, effort), None) if model else None


def claude_window(scopes, model, size, used, version):
    """这场对话实际能用多大的上下文。

    Claude Code 到了自动压缩窗口就压缩，那往往比模型的上限小。先看环境变量，再按优先级看各级设置，
    同一份设置里单给这个模型写的优先；都没有就是默认的 auto。
    """
    name = re.sub(r"-\d{8}$|\[1m\]$", "", model)
    asked = [tokens((d.get("env") or {}).get("CLAUDE_CODE_AUTO_COMPACT_WINDOW")) for d in scopes]
    for d in scopes:
        mine = (d.get("modelSettings") or {}).get(name)
        asked += [tokens((mine if isinstance(mine, dict) else {}).get("autoCompactWindow")), tokens(d.get("autoCompactWindow"))]
    found = next(filter(None, asked), 0)
    if not found and size >= 1000000 and version >= AUTO_SINCE and not re.search(r"-4-6$", name):
        home = load(os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or HOME, ".claude.json"))      # 官方随时会调，本机存着最近一份
        flags = home.get("cachedGrowthBookFeatures") if isinstance(home, dict) else None
        tuned = [f["windows"].get(name) for f in (flags or {}).values() if isinstance(f, dict) and isinstance(f.get("windows"), dict)]
        found = next((w for w in tuned if isinstance(w, int) and w >= 100000), AUTO)
    # 已经超过窗口却没压缩：续接了一场更长的对话，压缩之前按模型的上限来
    return found if found and used <= found < size else size


def claude(sid, tally, now):
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(HOME, ".claude")
    paths, sources = claude_chain(sid)
    s, watch = tally.s, list(sources)
    if s["files"] and s.get("chain") != paths:
        raise Restart      # 增加或撤掉一段，旧进度里的去重范围也变了
    s["chain"] = paths
    if paths:
        # 接续记录会复制先前的回复和压缩点。跨文件去重，文件内仍以同一回复的最后一行为准。
        previous = set()
        subs = [p for path in paths for p in glob.glob(os.path.join(glob.escape(path[:-6]), "**", "*.jsonl"), recursive=True)]
        for one in paths + sorted(subs):
            main = one in paths
            for d, mine in tally.lines(one, (b'"usage"', b'"user"', b'"queued_command"', b'"compact_boundary"')):
                if d.get("cwd") and main:      # 开场时所在的目录；之后 cd 到哪里不算
                    s.setdefault("cwd", d["cwd"])
                side = not main or bool(d.get("isSidechain"))
                if not side and claude_prompt(d):
                    tally.prompt(stamp(d.get("timestamp")))
                if d.get("type") == "user":      # 提问或工具结果写进来，就是下一次请求发出
                    if not side:
                        mine["asked"] = stamp(d.get("timestamp"))
                    continue
                if d.get("subtype") == "compact_boundary" and not side:
                    code = zlib.crc32((d.get("uuid") or "").encode())
                    if code not in previous and code not in mine.setdefault("ids", []):
                        close(tally, mine)
                        mine["ids"].append(code)
                        tally.fold()
                    continue
                m = d.get("message") or {}
                u = m.get("usage")
                if d.get("type") != "assistant" or not isinstance(u, dict) or m.get("model") == "<synthetic>":
                    continue
                # 一条回复拆成几行写，用量每行都重复，以最后一行为准：先把上次记的退掉
                code = zlib.crc32((m.get("id") or d.get("uuid") or "").encode())
                if main and code in previous:
                    continue
                made = u.get("cache_creation") or {}
                hour = number(made.get("ephemeral_1h_input_tokens"))
                write = max(0, number(u.get("cache_creation_input_tokens")) - hour)
                at = stamp(d.get("timestamp"))
                row = [m.get("model"), at, number(u.get("input_tokens")), write, hour,
                       number(u.get("cache_read_input_tokens")), number(u.get("output_tokens")), u.get("speed") == "fast"]
                last = mine.get("last")
                if last and last["code"] == code:
                    last.update(row=row, end=at)
                else:
                    if code in mine.setdefault("ids", []):      # 压缩时重写的旧回复
                        continue
                    close(tally, mine)
                    mine["ids"].append(code)
                    mine["last"] = {"code": code, "row": row, "side": side, "start": mine.get("asked"), "end": at}
                if not side:
                    s["model"], s["effort"] = m.get("model"), d.get("effort") or s.get("effort")
                    s["version"] = d.get("version") or s.get("version")
                    s["used"] = row[2] + row[3] + row[4] + row[5]
            if main and one != paths[-1]:
                done = s["files"][one]
                close(tally, done)
                previous.update(done.get("ids", []))
    # 每个文件最后那条还没定稿，算进这次的结果，不算进进度
    result = Tally(sid, json.loads(json.dumps(s)), tally.prices)
    for mine in result.s["files"].values():
        close(result, mine)
    # 压缩对话、网页搜索等请求不在记录里，以 Claude Code 自己累计的总额为准（quota.py 存的）。
    # 刚回复完它会慢一拍，那时记录算出的可能更大。别家的模型它不知道单价，用户自定了单价的也不能用它
    active = os.path.basename(paths[-1])[:-6] if paths else sid      # 后台上报的是含之前各段的累计金额，不相加
    tally.active = active
    told = (load(cost_file(active)) if active else None) or {}
    total = number(told.get("usd"))
    if total and all("claude" in (m or "").lower() and not tally.prices.custom(m) for m in result.s["models"]):
        result.s["cost"]["USD"] = total if result.s["borrowed"] else max(total, result.s["cost"].get("USD", 0))
        result.s["missing"] = result.s["borrowed"] = False
    catalog, newest = {}, []
    files = glob.glob(os.path.join(base, "cache", "model-catalog", "*.json"))
    for f in sorted((f for f in files if not f.endswith(".badges.json")), key=os.path.getmtime):
        newest = (((load(f) or {}).get("catalog") or {}).get("config") or {}).get("models") or []
        catalog.update((m.get("id"), m) for m in newest)
    files, scopes = claude_settings(base, s.get("cwd") or tally.cwd)
    model = s.get("model")
    reported = re.sub(r"\[1m\]$", "", told.get("model") or "")
    if not model:
        model, effort = claude_default(scopes, [m.get("id") or "" for m in newest], told.get("model") or "")
        result.s["model"] = model
        result.s["effort"] = told.get("effort") or effort or ((catalog.get(model) or {}).get("runtime") or {}).get("default_effort")
    elif reported == model and told.get("effort") and reporting(told):
        result.s["effort"] = told["effort"]      # 只改这次显示，s 留着最近一条回复的档位
    window = told.get("window") if model and reported == model else None
    size = ((catalog.get(model) or {}).get("runtime") or {}).get("max_input_tokens") or window or 200000
    if s.get("used", 0) > size:
        size = 1000000
    version = tuple(int(n) for n in re.findall(r"\d+", s.get("version") or "")[:3]) or AUTO_SINCE
    size = claude_window(scopes, model, size, s.get("used", 0), version) if model else 0
    efforts = ((catalog.get(model) or {}).get("runtime") or {}).get("effort_levels") or EFFORTS
    return result, watch + files + [quota_file("claude"), cost_file(active)], claude_name(model, catalog), size, saved_quotas("claude", None, now), efforts


def close(tally, mine):
    last = mine.pop("last", None)
    if last:
        model, at, fresh, write, hour, read, out, fast = last["row"]
        tally.add(model, at, fresh, write, hour, read, out, fast, tokens=not last["side"])
        if not last["side"]:
            if hour or write:      # 写缓存时才说得出留多久，之后只读不写的照旧
                tally.s["life"] = 3600 if hour else 300
            tally.turn(model, at, fresh + write + hour + read, read, (tally.s["life"], True) if read + write + hour and tally.s.get("life") else None)
        if not last["side"] and last["start"] and last["end"]:
            tally.pace(model, out, last["end"] - last["start"])


def codex_quota(raw, now):
    out = []
    for key in ("primary", "secondary"):
        w = raw.get(key)
        if isinstance(w, dict) and isinstance(w.get("used_percent"), (int, float)):
            out.append(window(100 - w["used_percent"], number(w.get("resets_at")), number(w.get("window_minutes")), now))
    return sorted(out, key=lambda w: w["minutes"] or 0)


# Codex 只在回复时往会话记录里写一次额度，在别处用掉的它不知道。所以记录旧了就请 Codex 自己查一次，
# 和 /status 是同一个来源。查询要几秒，放到后台，结果存进 quota-codex.json，下一轮就读得到

def codex_program():
    """正在运行的 codex 在哪里、用什么代理；没有就按常见位置找。"""
    found, proxy = None, {}
    try:
        for line in subprocess.run(["/bin/ps", "-xo", "pid=,comm="], capture_output=True, text=True, timeout=5).stdout.splitlines():
            pid, _, path = line.strip().partition(" ")
            if os.path.basename(path) == "codex" and os.access(path.strip(), os.X_OK) and os.path.isabs(path.strip()):
                found = path.strip()
                words = subprocess.run(["/bin/ps", "eww", "-o", "command=", "-p", pid], capture_output=True, text=True, timeout=5).stdout
                proxy = dict(re.findall(r"(?:^|\s)((?:https?|all|no)_proxy)=(\S+)", words, re.I)) or proxy
    except (OSError, subprocess.SubprocessError):
        pass
    if not found:
        places = [os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin", os.path.join(HOME, ".local", "bin")]
        found = shutil.which("codex", path=os.pathsep.join(places))
    return found, proxy


def codex_query(program, proxy, limit=20):
    """临时起一个 codex app-server，问完就关。返回和会话记录里同样格式的额度。"""
    p = subprocess.Popen([program, "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                         cwd="/", env=dict(os.environ, **proxy), start_new_session=True)
    timer = threading.Timer(limit, p.kill)
    timer.start()

    def send(message):
        p.stdin.write(json.dumps(message).encode() + b"\n")
        p.stdin.flush()
    try:
        send({"id": 1, "method": "initialize", "params": {"clientInfo": {"name": "rex-agent-dash", "version": "1"}}})
        for line in p.stdout:
            try:
                got = json.loads(line)
            except ValueError:
                continue
            if got.get("id") == 1:
                send({"method": "initialized"})
                send({"id": 2, "method": "account/rateLimits/read"})
            elif got.get("id") == 2:
                r = got.get("result") or {}
                r = (r.get("rateLimitsByLimitId") or {}).get("codex") or r.get("rateLimits") or {}
                return {key: {"used_percent": w.get("usedPercent"), "window_minutes": w.get("windowDurationMins"), "resets_at": w.get("resetsAt")}
                        for key, w in r.items() if key in ("primary", "secondary") and isinstance(w, dict)}
    except OSError:
        pass
    finally:
        timer.cancel()
        p.kill()
        p.communicate()      # 等它退出，并关掉管道
    return None


def codex_refresh():
    program, proxy = codex_program()
    limits = program and codex_query(program, proxy)
    if limits:
        save(quota_file("codex"), dict(load(quota_file("codex")) or {}, at=time.time(), limits=limits))


def codex_latest(base, newest, now, ask):
    """会话记录里的和上次查到的，取较新的。都旧了，或换过账号，就在后台再查一次。"""
    path = quota_file("codex")
    saved = load(path) or {}
    at, asked = number(saved.get("at")), number(saved.get("asked"))
    if saved.get("limits") and (not newest or at > newest[0]):
        newest = [at, saved["limits"]]
    try:
        login = os.path.getmtime(os.path.join(base, "auth.json"))
    except OSError:
        login = 0      # 登录信息也可能存在钥匙串里
    known = newest[0] if newest else 0
    due = now - known >= ASK and now - asked >= (ASK if at >= asked else 3 * ASK)      # 上次没查成，隔久一点
    reset = newest and crossed((newest[1].get(k) for k in ("primary", "secondary")), at, asked, now)
    if ask and (due or reset or login > max(known, asked)) and claim_query(path, saved, now):
        subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "codex-quota"], stdin=subprocess.DEVNULL,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    return newest


def codex(sid, tally, now):
    base = os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex")
    s, paths = tally.s, []
    if sid:
        paths = glob.glob(os.path.join(base, "sessions", "*", "*", "*", "rollout-*-%s*.jsonl" % sid))      # 从标题里得来的编号只有前面一段
    if paths:
        path = max(paths, key=os.path.getmtime)
        sid = os.path.basename(path)[-42:-6]
        paths = [path] + codex_children(base, sid)
        for one in paths:
            side = one != path
            for d, mine in tally.lines(one, (b'"session_meta"', b'"turn_context"', b'"token_usage_record"', b'"token_count"',
                                            b'"task_started"', b'"thread_settings_applied"', b'"item_completed"', b'"compacted"', b'"user"')):
                codex_line(tally, d, mine, side)
    # 额度是账号的，各场对话共用，取最近一次报上来的
    newest = s.get("limits")
    days = sorted(glob.glob(os.path.join(base, "sessions", "*", "*", "*")))[-3:]
    recent = [f for day in days for f in glob.glob(os.path.join(day, "rollout-*.jsonl"))]
    for f in sorted(recent, key=os.path.getmtime)[-3:]:
        got = codex_tail(f)
        if got and (not newest or got[0] > newest[0]):
            newest = got
    newest = codex_latest(base, newest, now, tally.ask)
    quotas = codex_quota(newest[1], now) if newest and now - newest[0] < WEEK else []
    conf, watch = os.path.join(base, "config.toml"), paths + [quota_file("codex")]
    if s.get("guess") or not s.get("model"):      # 还没提问：用配置里的默认模型，配置改了就跟着改
        s["guess"], got = True, {}
        try:
            with open(conf, encoding="utf-8") as f:
                top = re.split(r"^\s*\[", f.read(), maxsplit=1, flags=re.M)[0]
            got = dict(re.findall(r'^(model|model_reasoning_effort|model_context_window)\s*=\s*"?([^"\s#]+)', top, re.M))
        except OSError:
            pass
        s.update(model=got.get("model"), effort=got.get("model_reasoning_effort"), window=got.get("model_context_window"))
        watch = watch + [conf]
    model = s.get("model") or ""
    known = {}
    for m in (load(os.path.join(base, "models_cache.json")) or {}).get("models") or []:
        if m.get("slug") == model:
            known = m
    size = s.get("size")
    if not size:       # 记录里还没有总量：照配置和模型表算
        window = re.sub(r"\D", "", s.get("window") or "") or number(known.get("context_window"))
        size = int(window) * (number(known.get("effective_context_window_percent")) or 100) // 100
    efforts = [x.get("effort") for x in known.get("supported_reasoning_levels") or [] if isinstance(x, dict)] or EFFORTS
    name = known.get("display_name") or re.sub(r"^gpt-([\d.]+)(-?)(\w*)", lambda m: "GPT-" + m.group(1) + m.group(2) + m.group(3).capitalize(), model)
    return tally, watch, name, size, quotas, efforts


def codex_line(tally, d, mine, side):
    s, p, kind = tally.s, d.get("payload") or {}, d.get("type")
    if kind == "session_meta":
        if not side:
            s.setdefault("cwd", p.get("cwd"))
    elif kind == "turn_context":
        mine["model"] = p.get("model") or mine.get("model")
        if not side:
            s.update(model=mine["model"], effort=p.get("effort"), guess=False)
            tally.switch(mine["model"])
    elif kind == "response_item":
        if not side and codex_prompt(d):
            tally.prompt(stamp(d.get("timestamp")))
    elif kind == "compacted":
        if not side:
            tally.fold()
    elif kind == "token_usage_record":
        mine["records"] = True
        code = zlib.crc32((p.get("response_id") or "").encode())
        if code in mine.setdefault("ids", []):
            return
        mine["ids"].append(code)
        codex_usage(tally, d, mine, side, p.get("model") or mine.get("model"), p.get("usage") or {})
    elif kind == "event_msg":
        what = p.get("type")
        if what == "task_started":
            mine.update(done=stamp(d.get("timestamp")), first=None, tools=[])
        elif what == "thread_settings_applied" and not side:
            t = p.get("thread_settings") or {}
            s.update(model=t.get("model") or s.get("model"), effort=t.get("reasoning_effort") or s.get("effort"), guess=not t.get("model") and s.get("guess", False))
            tally.switch(s["model"])
        elif what == "item_completed":
            item = (p.get("item") or {}).get("type")
            if item in ("AgentMessage", "Reasoning"):
                if p.get("started_at_ms") and not mine.get("first"):
                    mine["first"] = p["started_at_ms"] / 1000
            elif item and item != "Plan" and p.get("completed_at_ms"):
                mine["tools"] = (mine.get("tools") or [])[-31:] + [p["completed_at_ms"] / 1000]
        elif what == "token_count":
            info, limits = p.get("info") or {}, p.get("rate_limits")
            if isinstance(limits, dict) and limits.get("limit_id") in (None, "codex") and (limits.get("primary") or limits.get("secondary")):
                s["limits"] = [stamp(d.get("timestamp")) or 0, limits]
            last, total = info.get("last_token_usage") or {}, (info.get("total_token_usage") or {}).get("total_tokens")
            if not side and last:
                s["used"], s["size"] = number(last.get("input_tokens")), info.get("model_context_window") or s.get("size")
            if not mine.get("records") and last and total != mine.get("total"):      # 旧版没有逐次用量，拿它代替
                mine["total"] = total
                codex_usage(tally, d, mine, side, mine.get("model"), last)


def codex_usage(tally, d, mine, side, model, u):
    read, write = number(u.get("cached_input_tokens")), number(u.get("cache_write_input_tokens"))
    out, end = number(u.get("output_tokens")), stamp(d.get("timestamp"))
    tally.add(model, end, max(0, number(u.get("input_tokens")) - read - write), write, 0, read, out, tokens=not side)
    if not side:
        tally.turn(model, end, number(u.get("input_tokens")), read, tally.prices.life(model or ""))
    first, before = mine.get("first"), mine.get("done")
    if not side and first and before and end:
        # 从请求前最后一条提问或工具结果算起，含等首字的时间
        start = max([before] + [t for t in mine.get("tools") or [] if t <= first])
        if start <= first < end:
            tally.pace(model, out, end - start)
    mine.update(done=end, first=None)


def codex_children(base, sid):
    """子代理另开会话，父子关系记在 Codex 的数据库里；金额要算上它们。"""
    found = glob.glob(os.path.join(base, "state_*.sqlite"))
    if not found:
        return []
    db = max(found, key=lambda p: int((re.findall(r"\d+", os.path.basename(p)) or ["0"])[0]))
    try:
        c = sqlite3.connect("file:%s?mode=ro" % db.replace("?", "%3f").replace("#", "%23"), uri=True, timeout=0.1)
        try:
            return [r[0] for r in c.execute(
                "WITH RECURSIVE f(id) AS (SELECT ? UNION SELECT e.child_thread_id FROM thread_spawn_edges e JOIN f ON e.parent_thread_id = f.id) "
                "SELECT t.rollout_path FROM f JOIN threads t USING (id) WHERE t.id != ?", (sid, sid)) if r[0]]
        finally:
            c.close()
    except sqlite3.Error:
        return []


def codex_tail(path):
    try:
        with open(path, "rb") as f:
            f.seek(max(0, os.fstat(f.fileno()).st_size - TAIL))
            lines = f.read().split(b"\n")
    except OSError:
        return None
    for line in reversed(lines):
        if b'"rate_limits"' in line and b'"token_count"' in line:
            try:
                d = json.loads(line)
            except ValueError:
                continue
            limits = (d.get("payload") or {}).get("rate_limits")
            if isinstance(limits, dict) and limits.get("limit_id") in (None, "codex") and (limits.get("primary") or limits.get("secondary")):
                return [stamp(d.get("timestamp")) or 0, limits]
    return None


def varint(b, i):
    value = shift = 0
    while True:
        value |= (b[i] & 0x7F) << shift
        shift += 7
        i += 1
        if b[i - 1] < 0x80:
            return value, i


def fields(b):
    """拆一层 protobuf：字段号 → 首个值。"""
    out, i = {}, 0
    while i < len(b):
        key, i = varint(b, i)
        kind = key & 7
        if kind == 0:
            value, i = varint(b, i)
        elif kind == 2:
            n, i = varint(b, i)
            value, i = b[i:i + n], i + n
        else:
            n = {1: 8, 5: 4}[kind]
            value, i = b[i:i + n], i + n
        out.setdefault(key >> 3, value)
    return out


def seconds(b):
    d = fields(b or b"")
    return d.get(1, 0) + d.get(2, 0) / 1e9


def antigravity_model(label):
    m = re.match(r"(.*?)\s*\((low|medium|high|xhigh|max|thinking)\)$", label, re.I)
    return (m.group(1), m.group(2).lower()) if m else (label, None)


def antigravity_window(sid, label):
    """到多少 token 自动压缩：这场对话报过的，同一模型别的对话最近报的，都没有就按服务端的默认值。"""
    seen = (load(quota_file("antigravity")) or {}).get("windows") or {}
    for name, size in [seen.get(sid) or ["", 0]] + list(seen.values())[::-1]:
        if size and antigravity_model(name)[0] == label:
            return size
    return 840000 if re.search("claude", label, re.I) else 200000 if re.search("gpt", label, re.I) else 512000


def antigravity(sid, tally, now):
    base = os.path.join(HOME, ".gemini", "antigravity-cli")
    db, s = os.path.join(base, "conversations", "%s.db" % sid), tally.s
    watch = []
    if sid and os.path.isfile(db):
        watch = [db, db + "-wal"]
        try:
            c = sqlite3.connect("file:%s?mode=ro" % db, uri=True, timeout=0.2)
            try:
                rows = c.execute("SELECT idx, data FROM gen_metadata WHERE idx > ? ORDER BY idx", (s.get("row", -1),)).fetchall()
                folds = c.execute("SELECT metadata FROM steps WHERE step_type = 23").fetchall()      # 压缩对话的请求只记在步骤里
                for step, in c.execute("SELECT idx FROM steps WHERE step_type = 14 ORDER BY idx").fetchall():      # 用户的提问
                    tally.prompt(step)
            finally:
                c.close()
        except sqlite3.Error:
            rows, folds = [], []
        when = os.path.getmtime(db)
        for idx, data in rows:
            s["row"] = idx
            try:
                outer = fields(data)
                m, steps = fields(outer.get(1, b"")), outer.get(2)      # 后者是这次请求写出的各步的序号
                step = varint(steps, 0)[0] if isinstance(steps, bytes) and steps else steps if isinstance(steps, int) else when
                u = fields(m.get(4, b""))
                took = seconds(m.get(11)) + seconds(m.get(12))
                model, label = m.get(19, b"").decode(errors="replace"), m.get(21, b"").decode(errors="replace")
            except (IndexError, KeyError, TypeError, AttributeError):
                continue
            fresh, read, out = number(u.get(2)), number(u.get(5)), number(u.get(3))
            tally.add(model, when, fresh, 0, 0, read, out, where=step)
            tally.pace(model, out, took)
            tally.turn(model, when, fresh + read, read)
            s["label"] = label or (s.get("label") if model == s.get("model") else None)
            s["model"] = model
            s.setdefault("codes", {})[str(m.get(3))] = model
            if fresh or read:
                s["used"] = fresh + read
        for data, in folds:
            try:
                u = fields(fields(data).get(9, b""))
                code = zlib.crc32(u.get(11) or u.get(7) or b"")
            except (IndexError, KeyError, TypeError, AttributeError):
                continue
            if not (u.get(2) or u.get(5)) or code in s.setdefault("folds", []):      # 还没压缩完，或算过了
                continue
            s["folds"].append(code)
            s["folded"] += 1      # 重读与否靠提示变没变短来判断，不用管先后
            tally.add(s.get("codes", {}).get(str(u.get(1))) or s.get("model"), when, number(u.get(2)), 0, 0, number(u.get(5)), number(u.get(3)), where=when)
    # 这一轮还可能按原档位继续生成。当前选择只用于显示，计费仍用上面逐次读到的型号。
    base_id, variant = gemini_variant(s.get("model") or "")
    label, s["effort"] = antigravity_model(s.get("label") or base_id)
    if variant and label == s["model"]:
        label = base_id
    reported = label
    if sid:
        path = os.path.join(os.path.dirname(quota_file("")), "usage", "antigravity-%s.model.json" % sid)
        watch.append(path)
        live = load(path)
        if reporting(live) and isinstance(live.get("model"), str) and live["model"]:
            name, effort = antigravity_model(live["model"])
            s["effort"] = live.get("effort") or effort or (s["effort"] if name == label else None)
            label = name
    if not label:
        settings = os.path.join(base, "settings.json")
        watch.append(settings)
        label, s["effort"] = antigravity_model((load(settings) or {}).get("model") or "")
    if variant and label == reported:      # 换档位保留，换到别的模型不带过去
        tally.variant = variant
    size = antigravity_window(sid, label)
    group = "3p" if re.search(r"claude|gpt", label, re.I) else "gemini"
    return tally, watch + [quota_file("antigravity")], label, size, saved_quotas("antigravity", group, now), EFFORTS[:3 if re.search("claude|carbon", label, re.I) else 4]


PI_LEVELS = ["off", "minimal", "low", "medium", "high", "xhigh", "max"]


def pi_model(base, provider, model):
    """这个模型的名称、上下文总量和思考档位，从 Pi 自己存的几份模型表里找；同一项以后面的为准。"""
    out, other = {}, {}

    def take(group, rows):
        for m in rows if isinstance(rows, list) else []:
            if isinstance(m, dict) and m.get("id") == model:
                (out if m.get("provider", group) == provider else other).update(m)
    for path in [os.path.join(base, "models-store.json")] + sorted(glob.glob(os.path.join(base, "*-models-cache.json"))):
        got = load(path)
        for group, v in (got if isinstance(got, dict) else {}).items():
            take(group, v if group == "models" else v.get("models") if isinstance(v, dict) else None)
    mine = ((load(os.path.join(base, "models.json")) or {}).get("providers") or {}).get(provider) or {}
    for m in mine.get("models") or []:
        take(provider, [dict({"contextWindow": 128000}, **m)])      # 没写总量时 Pi 按这个算
    change = (mine.get("modelOverrides") or {}).get(model) or {}
    levels = dict(out.get("thinkingLevelMap") or {}, **change.get("thinkingLevelMap") or {})
    return dict(out or other, **dict(change, thinkingLevelMap=levels) if out else change)


def pi(sid, tally, now):
    base = os.environ.get("PI_CODING_AGENT_DIR") or os.path.join(HOME, ".pi", "agent")
    paths = glob.glob(os.path.join(glob.escape(base), "sessions", "*", "*_%s.jsonl" % sid)) if sid else []
    s, path = tally.s, max(paths, key=os.path.getmtime) if paths else None
    for d, mine in tally.lines(path, (b'"usage"', b'"type":"session"', b'"model_change"', b'"thinking_level_change"', b'"compaction"', b'"role":"user"')) if path else ():
        kind, m = d.get("type"), d.get("message") or {}
        if kind == "session":
            s.setdefault("cwd", d.get("cwd"))
        elif kind == "model_change":
            s.update(provider=d.get("provider"), model=d.get("modelId"), guess=False)
            tally.switch("%s/%s" % (s["provider"], s["model"]))
        elif kind == "thinking_level_change":
            s["effort"] = d.get("thinkingLevel")
        elif kind == "compaction":      # 压缩之后占了多少，要等下一次回复才知道
            s["used"] = None
            tally.fold()
        if m.get("role") == "user":
            tally.prompt(stamp(d.get("timestamp")))
        u = m.get("usage") if kind == "message" else d.get("usage")
        if not isinstance(u, dict):
            continue
        reply = m.get("role") == "assistant"
        model = (m.get("model") if reply else m.get("model") or d.get("model")) or s.get("model") or ""
        if m.get("responseModel") and not tally.prices.rules(model):      # 自动选模型的，按实际用的那个算
            model = m["responseModel"]
        fresh, write, read, out = (number(u.get(k)) for k in ("input", "cacheWrite", "cacheRead", "output"))
        hour = min(write, number(u.get("cacheWrite1h")))
        spent = number((u.get("cost") or {}).get("total"))      # Pi 自己按美元单价算好的
        end, start = stamp(d.get("timestamp")), number(m.get("timestamp")) / 1000
        tally.add(model, start or end, fresh, write - hour, hour, read, out, spent=("USD", spent) if spent > 0 else None)
        if reply:
            s.update(provider=m.get("provider"), model=m.get("model"), effort=m.get("thinkingLevel") or s.get("effort"), guess=False)
            if hour or "claude" in model.lower():      # Claude 写缓存时说明留多久，默认 5 分钟
                s["life"] = 3600 if hour else 300 if write else s.get("life")
                life = (s["life"], True) if s["life"] else None
            else:
                life = tally.prices.life(model)
            tally.turn("%s/%s" % (s["provider"], s["model"]), start or end, fresh + write + read, read, life if read + write or life and not life[1] else None)
            if m.get("stopReason") in ("stop", "toolUse", "length") and start and end:
                tally.pace("%s/%s" % (s["provider"], s["model"]), out, end - start)
            if m.get("stopReason") not in ("error", "aborted") and fresh + write + read + out:
                s["used"] = number(u.get("totalTokens")) or fresh + write + read + out
    files = [os.path.join(tally.cwd or s.get("cwd") or HOME, ".pi", "settings.json"), os.path.join(base, "settings.json")]
    blank = s.get("guess") or not s.get("model")
    # 还没有记录：看 pi/index.ts 报来的，那是这个窗格里正选着的；没报就用设置里的默认模型和档位，项目里的优先
    told = os.path.join(os.path.dirname(quota_file("")), "usage", "pi-%s.model.json" % sid) if blank and sid else None
    live = load(told) if told else None
    live = live if isinstance(live, dict) and live.get("provider") and live.get("model") else None
    if live:
        s.update(guess=True, provider=live["provider"], model=live["model"], effort=live.get("effort"))
    elif blank:
        found = [d for d in map(load, files) if isinstance(d, dict)]
        pick = lambda key: next((d[key] for d in found if d.get(key)), None)
        s.update(guess=True, provider=pick("defaultProvider"), model=pick("defaultModel"))
        own = pick("modelThinkingLevels") or {}
        s["effort"] = own.get("%s/%s" % (s["provider"], s["model"])) or pick("defaultThinkingLevel")
    known = live or (pi_model(base, s.get("provider"), s.get("model")) if s.get("model") else {})
    levels = known.get("thinkingLevelMap") or {}
    efforts = [e for e in PI_LEVELS if e != "off" and (levels.get(e) or e not in ("xhigh", "max") and e not in levels)] if known.get("reasoning", True) else []
    if blank and not live and s.get("effort") != "off" and efforts and s.get("effort") not in efforts and s.get("effort") in PI_LEVELS:      # 没有这一档，Pi 会换成就近的
        at = PI_LEVELS.index(s["effort"])
        s["effort"] = next((e for e in efforts if PI_LEVELS.index(e) > at), efforts[-1])
    tally.provider, tally.key = s.get("provider") or "", "%s/%s" % (s.get("provider"), s.get("model"))
    watch = [path] if path else []
    return tally, watch + ([told] if told else []) + ([f for f in files if os.path.isfile(f)] if blank and not live else []), known.get("name") or s.get("model"), known.get("contextWindow"), [], efforts


READERS = {"claude": claude, "codex": codex, "antigravity": antigravity, "pi": pi}


def find(agent, sid):
    """这场对话有没有记录了。Codex 按日期分文件夹，新对话只会在最近两天的里面。"""
    base = {"claude": os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(HOME, ".claude"), "codex": os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex"),
            "pi": os.environ.get("PI_CODING_AGENT_DIR") or os.path.join(HOME, ".pi", "agent"), "antigravity": os.path.join(HOME, ".gemini", "antigravity-cli")}[agent]
    places = {"claude": ["projects/*/%s.jsonl"], "pi": ["sessions/*/*_%s.jsonl"], "antigravity": ["conversations/%s.db"], "codex": [
        os.path.relpath(day, base) + "/rollout-*%s.jsonl" for day in sorted(glob.glob(os.path.join(base, "sessions", "*", "*", "*")))[-2:]]}[agent]
    return bool(sid) and any(glob.glob(os.path.join(glob.escape(base), p % sid)) for p in places)


def measure(agent, sid, state, own, now=None, ask=False, cwd="", command=None, every=60):
    now = now or time.time()
    prices = Prices(own)
    for state in (state, None):
        tally = Tally(sid, state, prices)
        tally.ask, tally.cwd = ask and not command, cwd
        try:
            result, watch, name, size, quotas, efforts = READERS[agent](sid, tally, now)
            break
        except Restart:
            continue
    s, balance = result.s, None
    if ask and command:
        who = {"AGENT": agent, "PROVIDER": tally.provider, "MODEL": s.get("model") or "", "SESSION": tally.active or sid, "CWD": s.get("cwd") or cwd}
        quotas, balance, path = custom_quotas(command, every, who, now)
        watch = watch + [path]
    speed, effort = s["speed"].get(tally.key or s.get("model") or ""), s.get("effort") if efforts else None
    rule = (prices.rules(s.get("model") or "") or prices.borrow(s.get("model") or "") or [])[:1]      # 还没花钱时，按这个模型的币种写 0
    # 以后会不会写缓存还能留多久，还没读过缓存时也要知道，好留出位置。Claude 的模型都有时限，Antigravity 不写明
    model = s.get("model") or ""
    lasts = agent != "antigravity" and bool(s.get("life") or "claude" in model.lower() or prices.life(model))
    status = {
        "workspace": place(s.get("cwd") or ""),
        "model": name or None, "provider": tally.provider or None, "effort": effort,
        "level": [0 if effort == "off" else efforts.index(effort) + 1, len(efforts)] if effort in efforts + ["off"] else None,      # 第几档、共几档
        "input": s["sum"][0], "output": s["sum"][1], "cache_read": s["sum"][2],
        "cache_until": s["until"], "cache_gone": s["sure"], "cache_lasts": lasts,
        "misses": s["misses"], "folded": s["folded"],
        "speed": round(speed[0] / speed[1], 1) if speed else None,
        "cost": None if s["missing"] else [[k, round(v, 4)] for k, v in sorted(s["cost"].items(), reverse=True)] or [[r.get("currency", "USD"), 0] for r in rule],
        "spend": [] if s["missing"] else [t[3] for t in s["turns"] if t[3]],      # 每条提问花了多少，各分成几段，折成美元
        "cost_guess": s["borrowed"],      # 有的型号还没有单价，借了上一代的
        "used": s.get("used", 0), "size": size or 0,
        "quotas": quotas, "balance": balance,
    }
    if tally.variant:
        status["variant"] = tally.variant
    return {"state": json.dumps(tally.s, separators=(",", ":")), "watch": watch, "status": status}


def main():
    if sys.argv[1] == "codex-quota":
        return codex_refresh()
    agent, sid = sys.argv[1], (sys.argv + ["-"])[2]
    asked = parse(sys.stdin.read()) or {}
    if agent == "quota-command":
        return custom_run(asked)
    sid = "" if sid == "-" else sid
    got = measure(agent, sid, parse(asked.get("state")), asked.get("prices"), ask=asked.get("quota") is True, cwd=asked.get("cwd") or "",
                  command=asked.get("command") or None, every=number(asked.get("every")) or 60)
    save(os.path.join(os.path.dirname(quota_file("")), "usage", "%s-%s.json" % (agent, sid or "new")), dict(got, at=time.time()))      # 大纲收起时底栏接着用
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    json.dump(got, sys.stdout, ensure_ascii=False)


if __name__ == "__main__":
    main()

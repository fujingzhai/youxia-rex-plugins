#!/usr/bin/env python3
"""把 agent 交给状态栏脚本的订阅额度转存一份，供大纲显示。

Claude Code 和 Antigravity 只把额度交给状态栏脚本，不写进会话记录。在它们的 statusLine 命令前面加上本程序：

    python3 -I …/quota.py claude|antigravity [原来的状态栏命令及参数]

有原来的命令，就把同样的输入交给它，照常显示；没有就什么也不显示。
存到 ~/.local/state/rex-session-outline/quota-<agent>.json，格式：
    {"five_hour": {"left": 剩余百分比, "resets_at": 重置时刻的秒数}, "week": {…}}
Antigravity 的 Gemini 与其他模型分开计额度，上面这层外再分 "gemini" 和 "3p"。
"""
import json
import os
import subprocess
import sys
import time
from datetime import datetime

WINDOWS = {"claude": (("five_hour", "five_hour"), ("seven_day", "week")), "antigravity": (("5h", "five_hour"), ("weekly", "week"))}
SAME = 120      # 秒。重置时刻差这么点，算同一个窗口


def seconds(text):
    try:
        return datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError):
        return 0


def read(agent, d):
    """状态栏输入 → {分组: {窗口: {left, resets_at}}}；Claude Code 不分组，用空名。"""
    out = {}
    if agent == "claude":
        limits = d.get("rate_limits") or {}
        for old, new in WINDOWS[agent]:
            w = limits.get(old)
            if isinstance(w, dict) and w.get("used_percentage") is not None:
                out.setdefault("", {})[new] = {"left": 100 - w["used_percentage"], "resets_at": w.get("resets_at") or 0}
    else:
        for key, w in (d.get("quota") or {}).items():
            group, _, kind = key.rpartition("-")
            new = dict(WINDOWS[agent]).get(kind)
            if group and new and isinstance(w, dict) and w.get("remaining_fraction") is not None:
                out.setdefault(group, {})[new] = {"left": 100 * w["remaining_fraction"], "resets_at": seconds(w.get("reset_time"))}
    return out


def merge(old, new, sid, now):
    """几场对话各报各的，闲着的会一直重复旧数。所以只认变化：某场的数和它上次报的不同，才是新消息。

    seen 记各场上次报的数。第一次见到的对话说不准新旧：窗口更晚的算新，同一窗口取剩得少的。
    """
    kept = dict(old)
    for name, w in new.items():
        was = kept.get(name) or {}
        seen = dict(was.get("seen") or {})
        report = [round(w["left"], 2), round(w["resets_at"])]
        before, seen[sid] = seen.get(sid), report
        if before == report:
            continue
        late = w["resets_at"] - (was.get("resets_at") or 0)
        fresh = (not was or before is not None or (was.get("resets_at") or 0) <= now
                 or late > SAME or abs(late) <= SAME and w["left"] < was["left"])
        value = report if fresh else [was["left"], was["resets_at"]]
        kept[name] = {"left": value[0], "resets_at": value[1], "seen": dict(list(seen.items())[-64:])}
    return kept


def save(agent, d, now=None):
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state")
    path = os.path.join(base, "rex-session-outline", "quota-%s.json" % agent)
    new = read(agent, d)
    if not new:
        return
    try:
        with open(path, encoding="utf-8") as f:
            old = json.load(f)
    except (OSError, ValueError):
        old = {}
    if not isinstance(old, dict):
        old = {}
    sid, now, out = str(d.get("session_id") or ""), now or time.time(), dict(old)
    for group, windows in new.items():
        if group:
            out[group] = merge(old.get(group) or {}, windows, sid, now)
        else:
            out = merge(old, windows, sid, now)
    if out == old:
        return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    draft = "%s.%d" % (path, os.getpid())
    with open(draft, "w", encoding="utf-8") as f:
        json.dump(out, f)
    os.replace(draft, path)


def main():
    raw = sys.stdin.buffer.read()
    try:
        save(sys.argv[1], json.loads(raw))
    except Exception:      # 转存失败也不能耽误状态栏
        pass
    if sys.argv[2:]:
        sys.exit(subprocess.run(sys.argv[2:], input=raw).returncode)


if __name__ == "__main__":
    main()

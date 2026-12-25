#!/usr/bin/env python3
"""把 agent 交给状态栏脚本的订阅额度和总金额转存一份，供大纲显示。

Claude Code 和 Antigravity 只把额度交给状态栏脚本，不写进会话记录。在它们的 statusLine 命令前面加上本程序：

    python3 -I …/quota.py claude|antigravity [原来的状态栏命令及参数]

有原来的命令，就把同样的输入交给它，照常显示；没有就什么也不显示。
存到 ~/.local/state/rex-agent-dash/quota-<agent>.json，格式：
    {"five_hour": {"left": 剩余百分比, "resets_at": 重置时刻的秒数}, "week": {…}}
Antigravity 的 Gemini 与其他模型分开计额度，上面这层外再分 "gemini" 和 "3p"；另有 "windows"：{会话 ID: [模型, 到多少 token 自动压缩]}。
Antigravity 当前选的模型和档位另存到 usage/antigravity-<会话 ID>.model.json，与额度和压缩线无关。
Claude Code 自己报的几样按对话存到 cost/<会话 ID>.json：{"usd": 总金额, "model": 模型, "effort": 思考档位, "window": 模型的上下文上限}。
压缩对话、网页搜索等请求不写进会话记录，总金额只有它算得全。两家都记下上报的进程号，续接时不沿用前一次运行的档位。
"""
import json
import os
import sys
import time
import zlib

WINDOWS = {"claude": (("five_hour", "five_hour"), ("seven_day", "week")), "antigravity": (("5h", "five_hour"), ("weekly", "week"))}
SAME = 120      # 秒。重置时刻差这么点，算同一个窗口
KEEP = 180      # 天。对话的总金额这么久没变过就清掉


def seconds(text):
    from datetime import datetime      # 只有 Antigravity 用得着，免得每次都载入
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


def window(d):
    """Antigravity 到多少 token 自动压缩。它只写明模型的上限，但百分比是照压缩线算的，由此反推；推不出就是 None。"""
    c = d.get("context_window") or {}
    used, percent = c.get("total_input_tokens"), c.get("used_percentage")
    if not all(isinstance(n, (int, float)) for n in (used, percent)) or not 0 < percent < 100 or percent == int(percent):
        return None      # 还没开始、已经封顶，或是取过整的
    return round(used * 100 / percent)


def merge(old, new, sid, now):
    """同组的五小时和周额度是一起报来的。提前重置时，可能只有一个窗口的重置时刻往后移。"""
    kept = dict(old)
    shifts = {name: w["resets_at"] - old[name]["resets_at"] for name, w in new.items()
              if w["resets_at"] and (old.get(name) or {}).get("resets_at")}
    newer = any(delta > SAME for delta in shifts.values())
    older = any(delta < -SAME for delta in shifts.values())
    for name, w in new.items():
        was = kept.get(name) or {}
        seen = dict(was.get("seen") or {})
        report = [round(w["left"], 2), round(w["resets_at"])]
        before = seen.pop(sid, None)
        if before == report and not newer:      # 闲着的对话会一直重报旧数
            continue
        seen[sid] = report
        if not was or shifts.get(name, 0) > SAME:
            fresh = True
        elif older:      # 旧的五小时窗口不能带回重置前的周额度
            fresh = False
        elif newer or before is not None or (was.get("resets_at") or 0) <= now:
            fresh = True
        else:      # 第一次见到这场对话，窗口没变。认明确报满和正常消耗，防止旧数回流
            fresh = w["resets_at"] and (w["left"] == 100 or w["left"] < was["left"])
        value = report if fresh else [was["left"], was["resets_at"]]
        kept[name] = {"left": value[0], "resets_at": value[1], "seen": dict(list(seen.items())[-64:])}
    return kept


def folder():
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state")
    return os.path.join(base, "rex-agent-dash")


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    draft = "%s.%d" % (path, os.getpid())
    with open(draft, "w", encoding="utf-8") as f:
        json.dump(data, f)
    os.replace(draft, path)


def session_id(agent, d):
    return str((agent == "antigravity" and d.get("conversation_id")) or d.get("session_id") or "")


def save_selection(sid, model, pid):
    """同一场对话只在换模型或换档时写一次。此时可能连提问都还没有。"""
    name = model.get("display_name") or model.get("id")
    if not sid.replace("-", "").isalnum() or not isinstance(name, str) or not name.strip():
        return False
    path = os.path.join(folder(), "usage", "antigravity-%s.model.json" % sid)
    effort = model.get("effort")
    new = {"model": name.strip(), "effort": effort.lower() if isinstance(effort, str) else None, "pid": pid}
    try:
        with open(path, encoding="utf-8") as f:
            if json.load(f) == new:
                return False
    except (OSError, ValueError):
        pass
    write(path, new)
    return True


def save_session(d):
    """总金额只增不减，变小了就是没接上原来的数，不记。没报档位的，同一个模型就留着原来的。"""
    sid, total = str(d.get("session_id") or ""), (d.get("cost") or {}).get("total_cost_usd")
    if not sid.replace("-", "").isalnum():
        return
    path = os.path.join(folder(), "cost", sid + ".json")
    try:
        with open(path, encoding="utf-8") as f:
            old = json.load(f)
    except (OSError, ValueError):
        old = None
    new = dict(old) if isinstance(old, dict) else {}
    if isinstance(total, (int, float)) and total > (new.get("usd") or 0):
        new["usd"] = total
    model = (d.get("model") or {}).get("id")
    if model:
        pid = os.getppid()
        same = new.get("model") == model and new.get("pid") == pid
        effort = (d.get("effort") or {}).get("level") or (new.get("effort") if same else None)
        new.update(model=model, effort=effort, window=(d.get("context_window") or {}).get("context_window_size"), pid=pid)
    if not new or new == old:
        return
    if old is None:      # 这场对话头一次记，顺便清掉很旧的
        for f in os.scandir(os.path.dirname(path)) if os.path.isdir(os.path.dirname(path)) else ():
            if time.time() - f.stat().st_mtime > KEEP * 86400:
                os.unlink(f.path)
    write(path, new)


def save(agent, d, now=None):
    path = os.path.join(folder(), "quota-%s.json" % agent)
    new, size = read(agent, d), window(d) if agent == "antigravity" else None
    if not new and not size:
        return
    try:
        with open(path, encoding="utf-8") as f:
            old = json.load(f)
    except (OSError, ValueError):
        old = {}
    account = d.get("email") and "%08x" % zlib.crc32(d["email"].encode())      # 换了账号就从头记
    if not isinstance(old, dict) or account and old.get("account") not in (None, account):
        old = {}
    sid, now, out = session_id(agent, d), now or time.time(), dict(old)
    for group, windows in new.items():
        if group:
            out[group] = merge(old.get(group) or {}, windows, sid, now)
        else:
            out = merge(old, windows, sid, now)
    if account:
        out["account"] = account
    if size and sid:
        model = d.get("model") or {}
        windows, mine = dict(old.get("windows") or {}), [model.get("display_name") or model.get("id") or "", size]
        if windows.get(sid) != mine:      # 新报的排在最后
            windows.pop(sid, None)
            windows[sid] = mine
            out["windows"] = dict(list(windows.items())[-64:])
    if out != old:
        write(path, out)


def hand_over(raw, command):
    """换成原来的状态栏命令继续跑。进程号和父进程都不变，靠它们认 agent 的脚本照常能用。"""
    r, w = os.pipe()
    if len(raw) > 8192:      # 管道一次装不下，由子进程慢慢写
        if os.fork() == 0:
            os.close(r)
            try:
                with os.fdopen(w, "wb") as f:
                    f.write(raw)
            finally:
                os._exit(0)
    else:
        os.write(w, raw)
    os.close(w)
    os.dup2(r, 0)
    os.close(r)
    os.execvp(command[0], command)


def keep(agent, d):
    try:
        save(agent, d)
    except Exception:      # 转存失败也不能耽误状态栏
        pass
    try:
        if agent == "antigravity":
            return save_selection(session_id(agent, d), d.get("model") or {}, os.getppid())
        if agent == "claude":
            save_session(d)
    except Exception:
        pass
    return False


def main():
    raw = sys.stdin.buffer.read()
    try:
        keep(sys.argv[1], json.loads(raw))
    except ValueError:
        pass
    if sys.argv[2:]:
        hand_over(raw, sys.argv[2:])


if __name__ == "__main__":
    main()

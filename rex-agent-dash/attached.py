#!/usr/bin/env python3
"""认出 Claude Code 的窗格里实际显示的是哪场对话。

按 ← 或 /background 之后，对话搬进后台进程，窗格里原来的进程只管转播画面。这时在任务里 /clear、在列表里改看或新建任务，
原进程登记的编号都不变。哪个窗格在看哪个任务没有现成的记录，但每个后台进程的登记里写着当前对话和任务名，
没人看时带 unwatched；窗格标题就是正在看的任务名。两样合起来认。

用法：attached.py 进程号 窗格标题 [上次认出的任务]
输出：{"sid": 对话ID, "live": 后台进程用的编号, "job": 任务, "titled": 标题变了要不要重认, "watch": [变了就该重认的文件]}。
没有转到后台、或认不出时 sid 是 null，照原来登记的编号；刚转到后台、新记录里还没有对话时也是，这时只有 live。
"""
import glob
import json
import os
import re
import subprocess
import sys

SID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")
JOB = re.compile(r"[0-9a-f]{8}")
LIST = re.compile(r"\bclaude agents$")      # 任务列表的标题，前面可能有“2 awaiting input · ”


def config():
    return os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError):
        return {}
    return d if isinstance(d, dict) else {}


def alive(pid):
    try:
        os.kill(pid, 0)
    except PermissionError:
        return True
    except (OSError, TypeError, OverflowError):
        return False
    return True


def valid(pattern, text):
    return text if isinstance(text, str) and pattern.fullmatch(text) else None


def plain(text):
    return " ".join(text.split()) if isinstance(text, str) else ""


def begun(base, sid):
    """记录里有没有对话。刚转到后台时可能还没有文件，或只有一行标题，连从哪里转来的都没写。"""
    for path in glob.glob(os.path.join(glob.escape(base), "projects", "*", sid + ".jsonl")):
        try:
            with open(path, "rb") as f:
                if b'"uuid"' in f.read(65536):
                    return True
        except OSError:
            pass
    return False


def registered(folder, pid, below):
    """Claude Code 给自己写的登记。窗格里跑的可能是启动它的脚本，那就往下找（below）。"""
    path = os.path.join(folder, "%d.json" % pid)
    if os.path.isfile(path):
        return path
    if not below:
        return None
    try:
        rows = subprocess.run(["ps", "-axo", "pid=,ppid="], capture_output=True, text=True, timeout=3).stdout.split("\n")
    except (OSError, subprocess.SubprocessError):
        return None
    children = {}
    for row in rows:
        pair = row.split()
        if len(pair) == 2:
            children.setdefault(int(pair[1]), []).append(int(pair[0]))
    level = [pid]
    for _ in range(4):
        level = [child for one in level for child in children.get(one, [])]
        for one in level:
            path = os.path.join(folder, "%d.json" % one)
            if os.path.isfile(path):
                return path
    return None


def find(base, pid, title, last=None, below=True):
    """返回 (对话ID, 任务, 要盯着的文件, 后台进程用的编号)。"""
    folder = os.path.join(base, "sessions")
    path = registered(folder, pid, below)
    parked = None
    if path:
        parked = valid(JOB, load(path).get("parkedJobId"))
        if not parked:      # 对话就在这个进程里
            return None, None, [path], None
    watch, jobs = [folder] + ([path] if path else []), {}
    for one in sorted(glob.glob(os.path.join(glob.escape(folder), "*.json"))):
        d = load(one)
        if d.get("kind") != "bg":
            continue
        watch.append(one)
        job = valid(JOB, d.get("jobId"))
        if job and valid(SID, d.get("sessionId")) and not d.get("spare") and alive(d.get("pid")):
            jobs[job] = d

    title = plain(title)      # 前面可能有一个状态图标
    seen = [job for job, d in jobs.items() if not d.get("unwatched")]
    names = {title, title.partition(" ")[2]} - {""}
    hit = [job for job in seen if plain(jobs[job].get("name")) in names]
    if not hit and parked and not LIST.search(title):      # 还没起名，或标题慢了一拍
        hit = [job for job in seen if job in (last, parked)] or (seen if len(seen) == 1 else [])
    job = next((one for one in (last, parked) if one in hit), hit[0] if hit else None)
    job = job or valid(JOB, last) or parked      # 停在列表里，照旧
    if not job:
        return None, None, watch, None

    sid = valid(SID, (jobs.get(job) or {}).get("sessionId"))
    if not sid:      # 后台进程停了，看任务自己的登记
        state = os.path.join(base, "jobs", job, "state.json")
        watch.append(state)
        sid = valid(SID, load(state).get("resumeSessionId"))
    live = sid
    # 刚转到后台、还没说过话：仍用原来的，记录里写着去向，会自己接上
    if job == parked and sid and sid.startswith(job) and not begun(base, sid):
        sid = None
    return sid, job, watch, live


def main():
    sid, job, watch, live = find(config(), int(sys.argv[1]), sys.argv[2], (sys.argv + [""])[3] or None)
    json.dump({"sid": sid, "live": live, "job": job, "titled": len(watch) != 1, "watch": watch}, sys.stdout, ensure_ascii=False)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""从会话记录里取出用户的提问。

用法：collect.py claude|codex|antigravity|pi 会话ID
输出：{"path": 记录文件, "size": 字节数, "prompts": [{"text": 全文, "line": 首行, "time": 发送时间}]}，找不到给 {"error": 原因}
"""
import glob
import json
import os
import re
import sys
from datetime import datetime

HOME = os.path.expanduser("~")
TEXT_MAX = 1200
LINE_MAX = 200

CLAUDE_SKIP = ("<command-", "<local-command-", "<bash-", "<task-notification", "<system-reminder",
               "<user-memory", "<budget:", "Base directory for this skill:", "[Request interrupted", "Caveat:")
CODEX_SKIP = re.compile(r"<[a-z][a-z_ -]*>|# AGENTS\.md instructions")
COMMAND = re.compile(r"<command-name>(.*?)</command-name>.*?<command-args>(.*?)</command-args>", re.S)
IMAGE_TAG = re.compile(r"</?image\b[^>]*>")   # Codex 在图片前后加的标签
AGY_REQUEST = re.compile(r"<USER_REQUEST>(.*?)</USER_REQUEST>", re.S)
AGY_META = re.compile(r"<(ADDITIONAL_METADATA|USER_SETTINGS_CHANGE)>.*?</\1>", re.S)


def newest(paths):
    return max(paths, key=os.path.getmtime) if paths else None


def records(path, *needles):
    """逐条读记录；给了 needles 就只解析含其中之一的行，长对话省时间。"""
    with open(path, encoding="utf-8", errors="replace") as f:
        records.size = os.fstat(f.fileno()).st_size      # 开读时的大小，读的工夫里又写进来的留给下次
        for line in f:
            if needles and not any(n in line for n in needles):
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if isinstance(d, dict):
                yield d


def blocks_text(content, texts=("text",), images=("image",)):
    """消息正文拼成一段，只有图片时给“[图片]”；含工具返回的不是提问，给空串。"""
    if isinstance(content, str):
        return content
    parts, pictured = [], False
    for b in content if isinstance(content, list) else []:
        if not isinstance(b, dict):
            continue
        kind = b.get("type")
        if kind == "tool_result":
            return ""
        if kind in texts:
            parts.append(b.get("text") or "")
        elif kind in images:
            pictured = True
    text = IMAGE_TAG.sub("", "\n".join(parts)).strip()
    return text or ("[图片]" if pictured else "")


def local(stamp):
    """记录里的时间（UTC）换成本地的“年-月-日 时:分”；没有或认不出给 None。"""
    try:
        when = datetime.fromisoformat(re.sub(r"\.\d+", "", stamp).replace("Z", "+00:00"))
    except (TypeError, ValueError):
        return None
    return when.astimezone().strftime("%Y-%m-%d %H:%M")


def branch(entries, leaf):
    """从末条沿父链走回开头，返回这条分支上的 id 集合。"""
    seen = set()
    while leaf and leaf not in seen:
        seen.add(leaf)
        leaf = entries.get(leaf)
    return seen


def claude_prompt(d):
    """Claude 的这条记录里用户提问的文字；不是提问就给空串。忙时排队发出的提问记在 attachment 里。"""
    if d.get("type") == "user":
        a, content = d, (d.get("message") or {}).get("content")
        if d.get("isCompactSummary") or d.get("isVisibleInTranscriptOnly"):
            return ""
    elif d.get("type") == "attachment" and (d.get("attachment") or {}).get("type") == "queued_command":
        a = d["attachment"]
        content = a.get("prompt")
    else:
        return ""
    if a.get("isMeta") or (a.get("origin") or {}).get("kind", "human") != "human":
        return ""
    text = blocks_text(content).strip()
    command = COMMAND.search(text) if d["type"] == "user" and text.startswith("<command-") else None
    if command and command.group(2).strip():
        text = command.group(1).strip() + " " + command.group(2).strip()
    return "" if text.startswith(CLAUDE_SKIP) else text


def claude(sid):
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(HOME, ".claude")
    path = newest(glob.glob(os.path.join(base, "projects", "*", sid + ".jsonl")))
    if not path:
        return None
    parents, ends, found, leaf = {}, [], [], None
    for d in records(path):
        uid = d.get("uuid")
        if d.get("isSidechain") or uid in parents:      # 压缩时会把保留的几条重写一遍，链不完整，以先写的为准
            continue
        if uid:
            parents[uid] = d.get("parentUuid")
        if d.get("subtype") == "compact_boundary":      # 压缩后写的上级靠不住，压缩前的单算一段
            ends.append(leaf)
        kind = d.get("type")
        if kind in ("user", "assistant") and uid:
            leaf = uid
        text = claude_prompt(d)
        if text:
            found.append((uid, (text, d.get("timestamp"))))
    live = set().union(*(branch(parents, end) for end in ends + [leaf]))
    return path, [t for u, t in found if u in live] or [t for _, t in found]


def codex_prompt(d):
    """Codex 的这条记录里用户提问的文字；不是提问就给空串。"""
    p = d.get("payload")
    if d.get("type") != "response_item" or not isinstance(p, dict) or p.get("type") != "message" or p.get("role") != "user":
        return ""
    text = blocks_text(p.get("content"), ("input_text", "text"), ("input_image", "image")).strip()
    return "" if CODEX_SKIP.match(text) else text


def codex(sid):
    base = os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex")
    path = newest(glob.glob(os.path.join(base, "sessions", "*", "*", "*", "rollout-*-%s*.jsonl" % sid)))
    if not path:
        return None
    out = []
    for d in records(path, '"user"', "thread_rolled_back"):
        p = d.get("payload")
        if not isinstance(p, dict):
            continue
        if p.get("type") == "thread_rolled_back":
            n = int(p.get("num_turns") or 0)
            out = out[:-n] if n else out
        text = codex_prompt(d)
        if text:
            out.append((text, d.get("timestamp")))
    return path, out


def antigravity(sid):
    base = os.path.join(HOME, ".gemini", "antigravity-cli", "brain", sid, ".system_generated", "logs")
    path = next((p for p in (os.path.join(base, n) for n in ("transcript_full.jsonl", "transcript.jsonl"))
                 if os.path.isfile(p) and os.path.getsize(p)), None)
    if not path:
        return None
    out = []
    for d in records(path, "USER_INPUT"):
        raw = d.get("content")
        if d.get("type") != "USER_INPUT" or not isinstance(raw, str):
            continue
        m = AGY_REQUEST.search(raw)
        text = AGY_META.sub("", m.group(1) if m else raw).strip()
        if text:
            out.append((text, d.get("created_at")))
    return path, out


def pi(sid):
    base = os.environ.get("PI_CODING_AGENT_DIR") or os.path.join(HOME, ".pi", "agent")
    path = newest(glob.glob(os.path.join(base, "sessions", "*", "*_%s.jsonl" % sid)))
    if not path:
        return None
    parents, found, leaf = {}, [], None
    for d in records(path):
        uid = d.get("id")
        if d.get("type") == "session" or not uid:
            continue
        parents[uid], leaf = d.get("parentId"), uid
        m = d.get("message") or {}
        if d.get("type") == "message" and m.get("role") == "user":
            text = blocks_text(m.get("content")).strip()
            if text:
                found.append((uid, (text, d.get("timestamp"))))
    live = branch(parents, leaf)
    return path, [t for u, t in found if u in live]


READERS = {"claude": claude, "codex": codex, "antigravity": antigravity, "pi": pi}


def main():
    agent, sid = sys.argv[1:3]
    got = READERS[agent](sid)
    if got is None:
        out = {"error": "找不到这场对话的记录"}
    else:
        path, prompts = got
        out = {"path": path, "size": records.size, "prompts": [
            {"text": t[:TEXT_MAX] + ("…" if len(t) > TEXT_MAX else ""),
             "line": next(l for l in t.splitlines() if l.strip()).strip()[:LINE_MAX],
             "time": local(when)}
            for t, when in prompts]}
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")      # 记录里可能有残缺的表情符号
    json.dump(out, sys.stdout, ensure_ascii=False)


if __name__ == "__main__":
    main()

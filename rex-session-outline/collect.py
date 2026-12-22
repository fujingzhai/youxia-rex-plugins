#!/usr/bin/env python3
"""从各家会话记录里取出用户的提问。

标准输入：JSON 数组 [{"id": 窗格, "agent": "claude|codex|antigravity|pi", "sid": 会话 ID}]
标准输出：JSON 对象 {窗格: [{"time": "12-22 17:40", "text": 全文, "line": 首行}]}，读不到的给 {"error": 原因}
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


def records(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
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


def branch(entries, leaf):
    """从末条沿父链走回开头，返回这条分支上的 id 集合。"""
    seen = set()
    while leaf and leaf not in seen:
        seen.add(leaf)
        leaf = entries.get(leaf)
    return seen


def claude(sid):
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(HOME, ".claude")
    path = newest(glob.glob(os.path.join(base, "projects", "*", sid + ".jsonl")))
    if not path:
        return None
    parents, found, leaf = {}, [], None
    for d in records(path):
        uid = d.get("uuid")
        if d.get("isSidechain"):
            continue
        if uid:
            parents[uid] = d.get("parentUuid") or d.get("logicalParentUuid")
        kind = d.get("type")
        if kind in ("user", "assistant") and uid:
            leaf = uid
        if kind == "user":
            origin = (d.get("origin") or {}).get("kind", "human")
            if d.get("isMeta") or d.get("isCompactSummary") or d.get("isVisibleInTranscriptOnly") or origin != "human":
                continue
            text = blocks_text((d.get("message") or {}).get("content")).strip()
            command = COMMAND.search(text) if text.startswith("<command-") else None
            if command and command.group(2).strip():
                text = command.group(1).strip() + " " + command.group(2).strip()
        elif kind == "attachment" and (d.get("attachment") or {}).get("type") == "queued_command":
            a = d["attachment"]
            if a.get("isMeta") or (a.get("origin") or {}).get("kind", "human") != "human":
                continue
            text = blocks_text(a.get("prompt")).strip()
        else:
            continue
        if text and not text.startswith(CLAUDE_SKIP):
            found.append((uid, d.get("timestamp"), text))
    live = branch(parents, leaf)
    return [p[1:] for p in found if p[0] in live] or [p[1:] for p in found]


def codex(sid):
    base = os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex")
    path = newest(glob.glob(os.path.join(base, "sessions", "*", "*", "*", "rollout-*%s.jsonl" % sid)))
    if not path:
        return None
    out = []
    for d in records(path):
        p = d.get("payload")
        if not isinstance(p, dict):
            continue
        if p.get("type") == "thread_rolled_back":
            n = int(p.get("num_turns") or 0)
            out = out[:-n] if n else out
        if d.get("type") != "response_item" or p.get("type") != "message" or p.get("role") != "user":
            continue
        text = blocks_text(p.get("content"), ("input_text", "text"), ("input_image", "image")).strip()
        if text and not CODEX_SKIP.match(text):
            out.append((d.get("timestamp"), text))
    return out


def antigravity(sid):
    base = os.path.join(HOME, ".gemini", "antigravity-cli", "brain", sid, ".system_generated", "logs")
    path = next((p for p in (os.path.join(base, n) for n in ("transcript_full.jsonl", "transcript.jsonl"))
                 if os.path.isfile(p) and os.path.getsize(p)), None)
    if not path:
        return None
    out = []
    for d in records(path):
        raw = d.get("content")
        if d.get("type") != "USER_INPUT" or not isinstance(raw, str):
            continue
        m = AGY_REQUEST.search(raw)
        text = AGY_META.sub("", m.group(1) if m else raw).strip()
        if text:
            out.append((d.get("created_at"), text))
    return out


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
                found.append((uid, d.get("timestamp"), text))
    live = branch(parents, leaf)
    return [p[1:] for p in found if p[0] in live]


READERS = {"claude": claude, "codex": codex, "antigravity": antigravity, "pi": pi}


def clock(stamp):
    try:
        t = datetime.fromisoformat(str(stamp).replace("Z", "+00:00")).astimezone()
    except ValueError:
        return ""
    return t.strftime("%H:%M" if t.date() == datetime.now().astimezone().date() else "%m-%d %H:%M")


def main():
    out = {}
    for job in json.load(sys.stdin):
        try:
            rows = READERS[job["agent"]](job["sid"])
        except Exception as e:  # 一家读坏了不能拖累别家
            rows, reason = None, "%s: %s" % (type(e).__name__, e)
        else:
            reason = "找不到这场对话的记录"
        if rows is None:
            out[job["id"]] = {"error": reason}
            continue
        out[job["id"]] = [{"time": clock(ts), "text": text[:TEXT_MAX],
                           "line": next(l for l in text.splitlines() if l.strip()).strip()[:LINE_MAX]}
                          for ts, text in rows]
    json.dump(out, sys.stdout, ensure_ascii=False)


if __name__ == "__main__":
    main()

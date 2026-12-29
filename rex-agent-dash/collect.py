#!/usr/bin/env python3
"""从会话记录里取出用户的提问。

用法：collect.py claude|codex|antigravity|pi 会话ID
输出：{"path": 记录文件, "size": 字节数, "prompts": [{"text": 全文, "line": 首行, "time": 发送时间}]}，找不到给 {"error": 原因}
需要同时跟踪几份记录时，另给 sources（路径 → 字节数，-1 表示还没有文件）。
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


CLAUDE_ID = re.compile(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")


def claude_links(path):
    """转后台时，新记录开头记来源，原记录末尾记去向。查用量时也只需读这两小段。"""
    limit = 65536
    try:
        with open(path, "rb") as f:
            size = os.fstat(f.fileno()).st_size
            head = tail = f.read(limit)
            if size > limit:
                f.seek(size - limit)
                tail = f.read(limit)
    except FileNotFoundError:
        return -1, None, None

    sid = os.path.basename(path)[:-6]

    def entries(chunk, needle):
        if needle not in chunk:
            return
        for line in chunk.splitlines():
            if needle in line:
                try:
                    d = json.loads(line)
                except ValueError:
                    continue
                if isinstance(d, dict) and d.get("sessionId", sid) == sid:
                    yield d

    parent = child = None
    for d in entries(head, b'"derived-from"'):
        if d.get("type") == "derived-from" and isinstance(d.get("sessions"), list):
            for source in reversed(d["sessions"]):
                if isinstance(source, dict) and source.get("via") in ("fork", "clear"):
                    if source["via"] == "fork":
                        parent = source.get("id")
                    break
            break
    if b'"continued-in"' in tail:
        for d in entries(tail, b'"type"'):
            if d.get("type") == "continued-in":
                child = d.get("continuedInSessionId")
            elif d.get("type") in ("user", "assistant") and not d.get("isSidechain"):
                child = None      # 原会话重新开始独立对话，不再跟着后台走
    return size, parent, child


def claude_chain(sid):
    """Rex 可能登记转后台前或后的编号。只沿明确的 continued-in 合并，普通分叉和 /clear 各算各的。"""
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(HOME, ".claude")
    path = newest(glob.glob(os.path.join(glob.escape(base), "projects", "*", glob.escape(sid) + ".jsonl"))) if sid else None
    if not path:
        return [], {}
    size, parent, child = claude_links(path)
    paths, sizes = [path], {path: size}

    def sibling(other):
        if isinstance(other, str) and CLAUDE_ID.fullmatch(other):
            return os.path.join(os.path.dirname(path), other + ".jsonl")

    current = sid
    while len(paths) < 32:
        before = sibling(parent)
        if not before or before in sizes:
            break
        size, earlier, target = claude_links(before)
        if target != current:      # 仅有 via:fork 不能证明是同一场
            break
        paths.insert(0, before)
        sizes[before] = size
        current, parent = parent, earlier
    while len(paths) < 32:
        after = sibling(child)
        if not after or after in sizes:
            break
        size, _, child = claude_links(after)
        sizes[after] = size
        if size < 0:      # 旧记录先写了去向，新文件还没建。也盯着它，建好就再读
            break
        paths.append(after)
    return paths, sizes


def claude_entries(path):
    parents, ends, found, leaf = {}, [], [], None
    for d in records(path, '"uuid"', '"user"', '"attachment"'):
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
    return [(u, t) for u, t in found if u in live] or found


def claude(sid):
    paths, sizes = claude_chain(sid)
    if not paths:
        return None
    # 各段分别判定有效分支。后台会复制最近一次压缩后的记录，按 UUID 去重，重复问同一句仍算两问。
    seen, prompts = set(), []
    for path in paths:
        for uid, prompt in claude_entries(path):
            if not uid or uid not in seen:
                prompts.append(prompt)
                seen.add(uid)
    return paths[-1], prompts, sizes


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
    sources = {}
    for name in ("transcript_full.jsonl", "transcript.jsonl"):
        path = os.path.join(base, name)
        sources[path] = os.path.getsize(path) if os.path.isfile(path) else -1
        if sources[path] > 0:
            break
    else:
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
    return path, out, sources      # 暂用简版时，也等着完整版写出来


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
        path, prompts = got[:2]
        out = {"path": path, "size": records.size, "prompts": [
            {"text": t[:TEXT_MAX] + ("…" if len(t) > TEXT_MAX else ""),
             "line": next(l for l in t.splitlines() if l.strip()).strip()[:LINE_MAX],
             "time": local(when)}
            for t, when in prompts]}
        if len(got) > 2:
            out["sources"] = got[2]
        if agent == "claude":
            out["active"] = os.path.basename(path)[:-6]
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")      # 记录里可能有残缺的表情符号
    json.dump(out, sys.stdout, ensure_ascii=False)


if __name__ == "__main__":
    main()

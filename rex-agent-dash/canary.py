"""Codex 的 Canary 提醒。底栏由 MCP 画，单击由可选的 Rex 终端包装器接收。"""
import json
import os
import re
import shutil
import subprocess
from pathlib import Path

BUTTON = "[×]"


def read(path):
    try:
        with path.open(encoding="utf-8") as f:
            data = json.loads(f.read(65536))
        return data if isinstance(data, dict) else {}
    except (ValueError, OSError):
        return {}


def root():
    return Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex") / "codex-canary"


def runner():
    return root() / "runtime" / "bin" / "codex-canary.mjs"


def alert(sid):
    if not isinstance(sid, str) or not re.fullmatch(r"[a-zA-Z0-9_-]{1,128}", sid):
        return None
    record = read(root() / "state" / "threads" / ("thread-" + sid + ".json"))
    pending = record.get("pending")
    if record.get("sessionId") != sid or not isinstance(pending, dict) or pending.get("status") not in ("SUSPECT", "DEGRADED"):
        return None
    severe = pending["status"] == "DEGRADED"
    earlier = record.get("status") != pending["status"]
    label = "Earlier alert" if earlier else ("Possible fallback" if severe else "Unusual routing")
    return "⚠ Canary · " + label, "#ff6157" if severe else "#efb341", pending.get("at")


def seat(block, suffix):
    base = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local" / "state")
    return base / "rex-agent-dash" / "seats" / (block.split(":")[-1] + suffix)


def line(sid, block, pid):
    item = alert(sid)
    if not item:
        return None
    text, color, at = item
    clickable = block and at and read(seat(block, ".click.json")).get("pid") == pid and runner().is_file()
    return (text + " " + BUTTON if clickable else text + " · $codex-canary ack", color, True)


class Click:
    """在 Rex 的伪终端包装器里使用。只有同一窗格的 Codex 子进程能显示关闭按钮。"""

    def __init__(self, block, pid):
        if not shutil.which("node") or not shutil.which("rex"):
            raise FileNotFoundError("需要 node 和 rex")
        self.block, self.pid, self.down = block, pid, None
        self.file = seat(block, ".json")
        path = seat(block, ".click.json")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({"pid": pid}), encoding="utf-8")

    def target(self, x, y, hint):
        # 只在底栏附近、可能点到按钮时才读状态和被点的那一行。坐标以终端实际排版为准。
        if not hint or y < 1 or not 0 <= os.get_terminal_size(0).lines - y < 12:
            return None
        here = read(self.file)
        sid = here.get("sid")
        if (here.get("agent") != "codex" or here.get("pid") != self.pid
                or not isinstance(sid, str) or not sid.startswith(hint)):
            return None
        item = alert(sid)
        if not item or not item[2]:
            return None
        expected = item[0] + " " + BUTTON
        if x <= len(expected) - len(BUTTON):
            return None
        area = {"from": {"tag": "active", "x": 0, "y": y - 1}, "to": {"tag": "active", "x": 79, "y": y - 1}}
        args = json.dumps({"format": "text", "area": area, "trim": True})
        r = subprocess.run(["rex", "block", "call", "-b", self.block, "format", args],
                           stdin=subprocess.DEVNULL, capture_output=True, timeout=0.5, check=True)
        row = json.loads(r.stdout)["content"].rstrip()
        # 这行字符在 Rex 里各占一格。鼠标从 1 数，保留行首缩进，只认最右边三个格子。
        if row.lstrip(" ") == expected and len(row) - len(BUTTON) < x <= len(row):
            return sid, item[2], y
        return None

    def mouse(self, press, x, y, hint):
        """按下和松开都命中同一条提示才确认。其余鼠标输入照常交给 Codex。"""
        down, self.down = self.down, None
        if not press and not down:
            return False
        try:
            hit = self.target(x, y, hint)
            if press:
                self.down = hit
                return bool(hit)
            if hit == down:
                subprocess.run(["node", str(runner()), "ack", "--session", hit[0]], stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2, check=True)
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
            pass
        return bool(down)

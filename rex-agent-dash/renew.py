"""底栏靠 open.json 的修改时间判断大纲还在不在。内容不符时退出码 3，请大纲按最新状态重写。"""
import os
import stat
import subprocess
import sys


def renew(path, expected):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(fd).st_mode) or f.read(len(expected) + 1) != expected:
                return False
    except OSError:
        return False
    # 等写盘会耽误 Rex 处理窗格关闭事件。只让 touch 更新修改时间，文件已被移走也不创建空文件。
    subprocess.Popen(["/usr/bin/touch", "-cmh", path], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, start_new_session=True)
    return True


if __name__ == "__main__":
    if not renew(sys.argv[1], sys.stdin.buffer.read()):
        sys.exit(3)

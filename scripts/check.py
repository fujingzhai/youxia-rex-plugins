#!/usr/bin/env python3
"""检查合集里的每个插件：文档、版本、许可、语法和测试。用法：python3 scripts/check.py"""
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = "https://github.com/fujingzhai/youxia-rex-plugins"
LOCAL = re.compile(r"/Users/[A-Za-z]|/home/[a-z]|/private/tmp|[A-Z]:\\Users\\")
LUA = shutil.which("lua") or shutil.which("luajit")
RENAMED = {"rex-session-outline": "rex-agent-dash"}      # 改过名的插件，旧目录里只有一个转到新名字的 init.lua
errors = []


def expect(ok, message):
    if not ok:
        errors.append(message)


def read(*parts):
    path = os.path.join(ROOT, *parts)
    if not os.path.isfile(path):
        errors.append("缺少 " + "/".join(parts))
        return ""
    with open(path, encoding="utf-8") as f:
        return f.read()


def halves(text, where):
    """中文在前、英文在后，拆成两半。"""
    zh, mark, en = text.partition("\n## English\n")
    expect(mark, where + "：缺少「## English」一节")
    expect("[English](#english)" in zh, where + "：开头缺少英文部分的链接")
    return zh, en


def run(args, cwd):
    r = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
    return r.returncode, (r.stdout + r.stderr).strip()


def test(name, file):
    program = LUA if file.endswith(".lua") else sys.executable
    code, out = run([program, "tests/" + file], os.path.join(ROOT, name))
    # Lua 测试末行是“N 项，失败 M”
    ok = code == 0 and (file.endswith(".py") or out.endswith("失败 0"))
    return ok, "%s/tests/%s" % (name, file), out


def main():
    if not LUA:
        sys.exit("需要 lua 或 luajit")
    tracked = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split("\n")
    plugins = sorted({f.split("/")[0] for f in tracked if re.fullmatch(r"rex-[^/]+/init\.lua", f)} - RENAMED.keys())
    for old, new in RENAMED.items():
        code, out = run([LUA, "-e", 'package.preload["x.%s"] = function() return "ok" end; assert(loadfile("%s/init.lua")("x.%s") == "ok")' % (new, old, old)], ROOT)
        expect(code == 0, "%s 没有转到 %s\n%s" % (old, new, out))
    expect(plugins, "没有发现已纳入 Git 的插件")
    home, tests = halves(read("README.md"), "首页"), []
    license_text = read("LICENSE")

    for name in plugins:
        log = read(name, "CHANGELOG.md")
        found = re.search(r"^## \[(\d+\.\d+\.\d+)\] - \d{4}-\d\d-\d\d$", log, re.M)
        expect(found, name + "：CHANGELOG.md 里没有「## [版本] - 日期」")
        version = found.group(1) if found else ""
        expect(read(name, "LICENSE") == license_text, name + "：LICENSE 与根目录不一致")
        pages = halves(read(name, "README.md"), name)
        for i, lang in enumerate(("中文", "英文")):
            for where, text in (("首页", home[i]), ("插件说明", pages[i])):
                expect('require("youxia-rex-plugins.%s").setup()' % name in text, "%s：%s%s缺少启用的那一行" % (name, where, lang))
                expect("git clone %s.git" % REPO in text, "%s：%s%s缺少克隆命令" % (name, where, lang))
            row = re.search(r"^\| \[%s\]\([^)]*\) \| ([^ |]+) \|" % re.escape(name), home[i], re.M)
            expect(row and row.group(1) == version,
                   "%s：首页%s版本表写的是 %s，变更记录是 %s" % (name, lang, row.group(1) if row else "（缺）", version))
        here = sorted(f for f in os.listdir(os.path.join(ROOT, name, "tests")) if re.search(r"_test\.(lua|py)$", f))
        expect(here, name + "：没有测试")
        tests += [(name, f) for f in here]
        print("%s %s：%d 组测试" % (name, version, len(here)))

    for f in filter(None, tracked):
        path = os.path.join(ROOT, f)
        if f == "scripts/check.py" or os.path.islink(path) or not os.path.isfile(path):
            continue
        expect(not LOCAL.search(read(f)), f + "：含本机路径")
        if f.endswith(".lua"):
            code, out = run([LUA, "-e", "assert(loadfile(arg[1]))", "/dev/null", path], ROOT)
            expect(code == 0, out)

    with ThreadPoolExecutor(4) as pool:
        for ok, title, out in pool.map(lambda t: test(*t), tests):
            print(("✓ " if ok else "✗ ") + title)
            expect(ok, "%s 没有通过\n%s" % (title, out[-1500:]))

    if errors:
        sys.exit("\n".join(["", *errors]))
    print("\n%d 个插件全部通过。" % len(plugins))


if __name__ == "__main__":
    main()

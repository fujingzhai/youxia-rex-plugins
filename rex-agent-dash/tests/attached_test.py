"""转到后台的 Claude 窗格实际在看哪场对话。用临时目录里的假登记，不碰真的。"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.dont_write_bytecode = True
import attached  # noqa: E402

REST = "-1111-2222-3333-444444444444"
A, B, C = "aaaaaaaa", "bbbbbbbb", "cccccccc"      # 任务编号；任务里最初那场对话的编号以它开头
NEW = "99999999" + REST      # 在任务里 /clear 之后的对话
ME = os.getpid()
OLD = "77777777" + REST


class Attached(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        self.base = home.name
        self.dead = subprocess.Popen([sys.executable, "-c", ""])
        self.dead.wait()

    def put(self, path, data):
        path = os.path.join(self.base, path)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(data if isinstance(data, str) else json.dumps(data))
        return path

    def pane(self, **more):
        return self.put("sessions/%d.json" % ME, dict(pid=ME, kind="interactive", sessionId=OLD, **more))

    def job(self, job, name, sid=None, watched=True, record=True, pid=ME, **more):
        sid = sid or job + REST
        if record:
            self.put("projects/-x/%s.jsonl" % sid, '{"type":"user","uuid":"u"}\n' if record is True else record)
        d = dict(pid=pid, kind="bg", jobId=job, sessionId=sid, name=name, **more)
        return self.put("sessions/bg-%s.json" % job, d if watched else dict(d, unwatched=True))

    def find(self, title, last=None, pid=ME):
        return attached.find(self.base, pid, title, last)[:2]

    def test_foreground(self):
        path = self.pane()
        self.job(A, "任务甲")
        self.assertEqual(attached.find(self.base, ME, "任务甲"), (None, None, [path], None))      # 别的窗格在看，与它无关

    def test_clear_in_background(self):
        self.pane(parkedJobId=A)
        self.job(A, "任务甲")
        self.assertEqual(self.find("任务甲"), (A + REST, A))
        self.job(A, "任务甲", NEW)      # 名字不变，对话换了
        self.assertEqual(self.find("✳ 任务甲", A), (NEW, A))

    def test_other_job(self):
        self.pane(parkedJobId=A)
        self.job(A, "任务甲", watched=False)
        self.job(B, "任务乙")
        self.job(C, "任务丙")      # 另一个窗格在看
        self.assertEqual(self.find("任务乙", A), (B + REST, B))
        self.assertEqual(self.find("◐ 任务丙", A), (C + REST, C))

    def test_same_name(self):
        self.pane(parkedJobId=A)
        self.job(A, "同名")
        self.job(B, "同名")
        self.assertEqual(self.find("同名"), (A + REST, A))
        self.assertEqual(self.find("同名", B), (B + REST, B))

    def test_list(self):
        """停在任务列表里照旧，不认成别的窗格在看的那个。"""
        self.pane(parkedJobId=A)
        self.job(A, "任务甲", watched=False)
        self.job(B, "任务乙", watched=False)
        self.job(C, "任务丙")
        self.assertEqual(self.find("2 awaiting input · claude agents"), (A + REST, A))
        self.assertEqual(self.find("claude agents", B), (B + REST, B))

    def test_unnamed(self):
        self.pane(parkedJobId=A)
        self.job(A, "还没起名", watched=False)
        self.job(B, B)
        self.assertEqual(self.find("Claude"), (B + REST, B))      # 只有一个有人看
        self.job(A, "还没起名")
        self.assertEqual(self.find("Claude"), (A + REST, A))
        self.assertEqual(self.find("Claude", B), (B + REST, B))

    def test_no_record_yet(self):
        """刚转到后台还没说话，新记录是空的，先用原来登记的。"""
        self.pane(parkedJobId=A)
        self.job(A, "任务甲", record=False)
        self.assertEqual(self.find("任务甲"), (None, A))
        self.assertEqual(attached.find(self.base, ME, "任务甲")[3], A + REST)      # 底栏凭它让位
        self.job(A, "任务甲", record='{"type":"ai-title","aiTitle":"任务甲"}\n')      # 只写了标题
        self.assertEqual(self.find("任务甲"), (None, A))
        self.job(A, "任务甲")
        self.assertEqual(self.find("任务甲"), (A + REST, A))
        self.job(A, "任务甲", NEW, record=False)      # /clear 出来的新对话不能退回旧的
        self.assertEqual(self.find("任务甲"), (NEW, A))

    def test_stopped(self):
        """后台进程停了，看任务自己的登记；登记残缺就照原来的。"""
        self.pane(parkedJobId=A)
        self.job(A, "任务甲", pid=self.dead.pid)
        state = self.put("jobs/%s/state.json" % A, dict(sessionId=A + REST, resumeSessionId=NEW))
        sid, job, watch, _ = attached.find(self.base, ME, "claude agents", A)
        self.assertEqual((sid, job), (NEW, A))
        self.assertIn(state, watch)
        for bad in ("", "坏的", dict(resumeSessionId="../bad"), []):
            self.put("jobs/%s/state.json" % A, bad)
            self.assertEqual(self.find("claude agents", A), (None, A))

    def test_agents_command(self):
        """直接运行 claude agents 的进程没有登记，只按标题认，不猜。"""
        self.job(A, "任务甲")
        self.assertEqual(self.find("任务甲"), (A + REST, A))
        self.assertEqual(self.find("claude agents"), (None, None))
        self.assertEqual(self.find("别的程序"), (None, None))

    def test_wrapper(self):
        """窗格里跑的是启动 Claude Code 的脚本时，往下找它的子进程。"""
        self.pane(parkedJobId=A)
        self.job(A, "任务甲", NEW)
        self.assertEqual(self.find("任务甲", pid=os.getppid()), (NEW, A))

    def test_bad_input(self):
        self.pane(parkedJobId="../bad")
        self.job(A, "任务甲")
        self.assertEqual(self.find("任务甲"), (None, None))
        self.pane(parkedJobId=A)
        self.put("sessions/bad.json", "坏的")
        self.put("sessions/list.json", [])
        self.job(A, None, "../bad")
        self.assertEqual(self.find(""), (None, A))

    def test_command_line(self):
        self.pane(parkedJobId=A)
        self.job(A, "任务甲", NEW)
        env = dict(os.environ, CLAUDE_CONFIG_DIR=self.base)
        run = lambda *more: json.loads(subprocess.run(
            [sys.executable, "-I", os.path.join(ROOT, "attached.py"), str(ME), *more], env=env, capture_output=True, text=True, check=True).stdout)
        got = run("任务甲", "")
        self.assertEqual((got["sid"], got["live"], got["job"], got["titled"]), (NEW, NEW, A, True))
        self.pane()
        got = run("任务甲")
        self.assertEqual((got["sid"], got["titled"], len(got["watch"])), (None, False, 1))


if __name__ == "__main__":
    unittest.main()

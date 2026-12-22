# 给 agent 的仓库须知

动手前读 [CONTRIBUTING.md](CONTRIBUTING.md)，按其中「修改与验证」「发布」逐条执行。最容易漏的几件：

- 升版本要同步三处：插件 `CHANGELOG.md`、首页中文版本表、首页英文版本表。README 改了中文，英文也要跟着改。
- 提交前运行 `python3 scripts/check.py`。
- 推送、打标签、发 Release 都是对外发布，先得到仓库所有者同意。

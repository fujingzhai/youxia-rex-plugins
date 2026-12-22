# 维护约定

## 结构

- 每个 `rex-*` 子目录是一个插件，互不依赖，含 `init.lua`、README、CHANGELOG、MIT 许可和 `tests/`。
- 用户把整个仓库克隆到 `~/.config/rex/youxia-rex-plugins`，用 `require("youxia-rex-plugins.<插件名>").setup()` 启用。插件内部引用自己的文件时，用 `...` 得到的模块名拼接，不写死位置。
- 插件改名时，旧目录里留一个只转到新名字的 `init.lua`，并记进 `scripts/check.py` 的 `RENAMED`。
- 不发 npm：Rex 从 `init.lua` 加载本地 Lua 文件，不从 npm 安装插件。
- 首页列插件与通用的安装、更新方式，细节放插件目录。README 先中文后英文，两边内容一致；只写现状，改动经过写进 CHANGELOG。
- 插件不能依赖作者的路径、密钥或未公开的服务。插件自己的数据放 `~/.local/state/<插件名>/`，不写进仓库目录。

## 修改与验证

1. 只改本次涉及的插件，在根目录运行 `python3 scripts/check.py`（需要 `lua` 或 `luajit`）。插件清单取自 Git，新插件先 `git add`。
2. 执行 `rex config reload` 后再试，否则跑的可能还是旧代码。影响界面、鼠标或键盘的改动，要在真实的 Rex 窗口里试过；检查通过不等于界面已验证。

## 发布

1. 升版本：插件 `CHANGELOG.md` 顶部加 `## [版本] - 日期`，并同步首页中英文两张版本表和固定版本的示例。
2. 运行检查，看一遍 `git diff`，确认没有个人配置、会话内容、密钥或生成文件。
3. 提交并推送 `main`，等「检查」通过。
4. 打注释标签 `<插件名>@<版本>` 并推送，建同名 Release，正文取该版本的变更记录。已发布的标签不移动，有问题就发新版本。
5. 按首页的步骤在另一个目录重新克隆一份，用 `REX_CONFIG` 指向临时配置运行 `rex config check`，确认能加载。

仓库带有 `rex-plugin` 主题，[rexplugins.dev](https://rexplugins.dev) 据此自动收录，不需要另行提交。

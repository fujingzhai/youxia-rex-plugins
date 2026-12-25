# youxia-rex-plugins

[![检查](https://github.com/fujingzhai/youxia-rex-plugins/actions/workflows/check.yml/badge.svg)](https://github.com/fujingzhai/youxia-rex-plugins/actions/workflows/check.yml)

中文 | [English](#english)

自用并持续维护的 [Rex](https://www.superlogical.com/rex) 终端插件合集。整个仓库克隆一次，用哪个就启用哪个。

| 插件 | 当前版本 | 作用 |
|---|---|---|
| [rex-agent-dash](rex-agent-dash) | 0.13.5 | agent 对话的仪表盘：默认在右侧列出这场对话的每条提问，点一条就滚回原处；同时显示模型、用量、金额和订阅额度；窄栏没开着时写在 agent 的底栏里。支持 Claude Code、Codex、Antigravity 和 Pi |

用法、设置与限制见各插件目录。

## 安装

1. 把仓库克隆到 Rex 的配置目录：

   ```sh
   git clone https://github.com/fujingzhai/youxia-rex-plugins.git ~/.config/rex/youxia-rex-plugins
   ```

2. 在 `~/.config/rex/init.lua` 里为要用的插件各加一行：

   ```lua
   require("youxia-rex-plugins.rex-agent-dash").setup()
   ```

3. 检查并载入：

   ```sh
   rex config check && rex config reload
   ```

## 更新

```sh
git -C ~/.config/rex/youxia-rex-plugins pull --ff-only && rex config reload
```

插件不会自动更新。每个版本都有标签 `<插件名>@<版本>`，想停在某个版本，就检出对应的标签：

```sh
git -C ~/.config/rex/youxia-rex-plugins checkout rex-agent-dash@0.13.5
```

恢复更新时先执行 `git -C ~/.config/rex/youxia-rex-plugins checkout main`。

## 卸载

从 `init.lua` 里删掉对应的那一行，执行 `rex config reload`。rex-agent-dash 接管过 agent 的底栏，还要[运行一条命令还原](rex-agent-dash/README.md#还原与卸载)。全都不用了，再删除克隆的目录。

## 反馈与维护

- 遇到问题请提 [Issue](https://github.com/fujingzhai/youxia-rex-plugins/issues)，写明 macOS、Rex 和插件的版本，以及复现步骤。请勿上传密钥或完整的对话记录。
- 各插件的变更见各自目录的 `CHANGELOG.md`，合集本身的变更见[合集变更](CHANGELOG.md)，参与维护见[维护约定](CONTRIBUTING.md)。

## 许可

[MIT](LICENSE)

---

## English

A collection of plugins for the [Rex](https://www.superlogical.com/rex) terminal that I use every day and keep maintaining. Clone the repository once, then enable only the plugins you want.

| Plugin | Version | What it does |
|---|---|---|
| [rex-agent-dash](rex-agent-dash#english) | 0.13.5 | A dashboard for agent conversations: lists every prompt in a narrow pane on the right by default; click one to scroll back to it. Also shows the model, usage, cost and subscription limits, which go into the agent's own status line while the pane is not open. Works with Claude Code, Codex, Antigravity and Pi |

See each plugin's directory for usage, settings and limitations.

### Install

1. Clone the repository into your Rex config directory:

   ```sh
   git clone https://github.com/fujingzhai/youxia-rex-plugins.git ~/.config/rex/youxia-rex-plugins
   ```

2. Add one line per plugin to `~/.config/rex/init.lua`:

   ```lua
   require("youxia-rex-plugins.rex-agent-dash").setup()
   ```

3. Check and load it:

   ```sh
   rex config check && rex config reload
   ```

### Update

```sh
git -C ~/.config/rex/youxia-rex-plugins pull --ff-only && rex config reload
```

Nothing updates by itself. Every release is tagged `<plugin>@<version>`; check out a tag to stay on that version:

```sh
git -C ~/.config/rex/youxia-rex-plugins checkout rex-agent-dash@0.13.5
```

To follow updates again, run `git -C ~/.config/rex/youxia-rex-plugins checkout main` first.

### Uninstall

Delete the plugin's line from `init.lua` and run `rex config reload`. rex-agent-dash has taken over the agents' status lines, so [run one more command to restore them](rex-agent-dash/README.md#restoring-and-uninstalling). Once you no longer use any of the plugins, delete the cloned directory too.

### Feedback

Please open an [issue](https://github.com/fujingzhai/youxia-rex-plugins/issues) with your macOS, Rex and plugin versions and the steps to reproduce. Do not upload keys or full conversation transcripts. Changelogs and contributor notes are in Chinese.

### License

[MIT](LICENSE)

# rex-session-outline

Rex 终端里 agent 对话的大纲。在 Claude Code、Codex、Antigravity 或 Pi 的窗格里按快捷键，右侧出现一条窄栏，列出这场对话的全部提问，点一条就滚到原处。

需要 Rex 1.1.0-preview.2 或更新的版本，以及 `python3`。所用的窗格与插件接口在 Rex 里仍属实验性质。

## 安装

把本目录放到（或软链到）`~/.config/rex/rex-session-outline`，在 `~/.config/rex/init.lua` 里加一行：

```lua
require("rex-session-outline").setup{ key = "alt+cmd+o" }
```

然后执行：

```sh
rex config check && rex config reload
```

## 用法

- ⌥⌘O 打开，再按一次收起。打开时不抢焦点，可以继续在对话里输入。
- 点一条提问，对话滚到那里，焦点回到对话。
- 屏幕上看得到的提问都高亮；一条都看不到时，高亮正在读的那一轮。
- ▲ ▼ 跳到上一条、下一条。
- 新提问自动加入；换了对话，大纲跟着换；对话窗格关掉，大纲自己收起。
- 提问多时每条缩成一行，仍放不下就用滚轮翻看。

标签里已经分栏，或窗口太窄、分出窄栏后对话不足 80 列时，改为浮在当前窗格的右侧，跳转后自动收起。

焦点在大纲里时可用键盘：↑ ↓（或 k j）、Home、End 选择，↵ 跳转，Esc 回到对话（浮出时为收起），q 收起。

## 设置

| 名称 | 默认值 | 说明 |
| --- | --- | --- |
| `key` | `"alt+cmd+o"` | 快捷键；`false` 表示不绑定，可另行绑定动作 `session_outline` |
| `width` | `0.2` | 窄栏占标签宽度的比例 |
| `python` | `"python3"` | 读取会话记录所用的 Python |

## 工作方式

- 窗格里是哪场对话，取自 Rex 保存的续接命令（`program_resume_records`）。提问取自各家自己的会话记录，只读不写。
- 四家都是全屏界面，对话不在 Rex 的回滚区里。跳转时向对话窗格发送滚轮事件，边滚边读屏幕，直到看见那条提问。

## 限制

- Rex 不向自写窗格报告鼠标悬停，所以没有悬停预览。
- 压缩后被界面清掉的提问仍在大纲里，但跳不过去，底部会说明。
- 对话窗格开着对话框时滚不动，底部会说明。
- Codex 恢复的长对话分段载入，跳到很早的提问需要几秒。

## 测试

```sh
lua tests/seek_test.lua
lua tests/fold_test.lua
python3 tests/collect_test.py
```

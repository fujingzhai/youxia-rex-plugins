# rex-session-outline

中文 | [English](#english)

给 [Rex](https://www.superlogical.com/rex) 里的 agent 对话加一份目录。启动 Claude Code、Codex、Antigravity 或 Pi，右侧就出现一条窄栏，依次列出这场对话里的每条提问；点一条，对话就滚回那里。

它只在 agent 外面工作：不装 hook，不改 agent 的配置，不往对话里添加任何内容，也不联网。

## 安装

需要 macOS、Rex 1.1.0-preview.2 或更新的版本，以及 `python3`（系统自带的 3.9 即可）。

```sh
git clone https://github.com/fujingzhai/youxia-rex-plugins.git ~/.config/rex/youxia-rex-plugins
```

在 `~/.config/rex/init.lua` 里加一行：

```lua
require("youxia-rex-plugins.rex-session-outline").setup()
```

然后载入：

```sh
rex config check && rex config reload
```

更新与卸载见[合集首页](../README.md#更新)。

## 用法

| 操作 | 效果 |
|---|---|
| ⌥⌘O | 收起大纲，再按一次打开 |
| 点一条提问 | 对话滚到那里，键盘仍留在对话 |
| 右键点一条提问 | 原地展开全文（最多 1200 字），再右键收起 |
| ⌥↑、⌥↓，或点 ▲、▼ | 跳到上一条、下一条；已在最后一条时，⌥↓ 滚到最底部 |
| 滚轮 | 翻看列表 |
| 拖动大纲与对话的分界 | 调整宽度，以后打开时沿用 |

大纲会跟着对话走：

- 屏幕上看得到的提问都高亮；一条都看不到时，高亮正在读的那一条。右上角是当前条次和总条数。
- 每条提问右下方是发送时间：第一条写全年月日，之后只写时刻，换了一天再带上日期。时间取自会话记录，恢复以前的对话也看得到。
- 有新提问就加进来；开了新对话，大纲随即清空，等着列新的。
- 关掉对话，或在这个标签里再分栏，大纲自动收起。

### 浮出显示

标签里已经分了栏，或窗口太窄、放下大纲后对话不足 80 列时，大纲改为浮在 agent 窗格正中，跳转后自动收起。这时也可以用键盘：↑ ↓、Home、End 选择，↵ 跳转，Esc 关闭。

### 常驻显示

启动 agent 时大纲自动出现，退出 agent 时自动收起。想改成按 ⌥⌘O 才打开，把 `always_open` 设为 `false`：

```lua
require("youxia-rex-plugins.rex-session-outline").setup{ always_open = false }
```

- 只在标签里没有分栏、窗口也够宽时常驻。分栏后大纲收起，分栏关掉后自动回来；分栏期间按 ⌥⌘O 仍可浮出。
- 自动打开时，键盘焦点和当前标签都不变。
- 按 ⌥⌘O 或直接关掉大纲后，这个窗格不再自动打开，直到你再按 ⌥⌘O。重新载入 Rex 配置后恢复自动。

## 单击跳转与辅助功能权限

Rex 会吞掉用来切换窗格焦点的那一下点击，所以本来要点两下才能跳转。插件的办法是：大纲得到焦点后，在指针原地补一次左键点击。只有刚刚点在大纲文字区里时才补，拖动时不补。

补点击需要 Rex 有「辅助功能」权限（系统设置 → 隐私与安全性 → 辅助功能）。没有权限也能用，只是要点两下。不想要这个行为，把 `single_click` 设为 `false`。

## 设置

设置写在 `setup` 里，都可以省略：

```lua
require("youxia-rex-plugins.rex-session-outline").setup{ key = "alt+cmd+o", width = 0.2 }
```

| 名称 | 默认值 | 说明 |
|---|---|---|
| `key` | `"alt+cmd+o"` | 打开与收起。设为 `false` 则不绑定，可自行绑定动作 `session_outline` |
| `prev`、`next` | `"alt+up"`、`"alt+down"` | 上一条、下一条，设为 `false` 则不绑定。大纲没开时，按键照常交给窗格里的程序；Codex 和 Pi 有排队的消息时，⌥↑ 也留给它们 |
| `always_open` | `true` | 常驻显示，见[上文](#常驻显示) |
| `width` | `0.2` | 大纲占标签宽度的比例。拖动过分界后以拖动的为准，删除 `~/.local/state/rex-session-outline/width` 可恢复 |
| `time` | `true` | 显示每条提问的发送时间 |
| `single_click` | `true` | 单击跳转，见上一节 |
| `python` | `"python3"` | 读取会话记录所用的 Python |

## 读什么、写什么

- **会话记录**：提问和发送时间取自各家 agent 存在本机的会话文件，只读不写。
- **agent 窗格**：读取屏幕文字和窗格标题，查询 Rex 保存的续接命令以确定是哪场对话；跳转时发送滚轮事件，边滚边读屏幕，直到看见那条提问。焦点在大纲上时，你输入的文字和按键会转给对话。
- **窗格布局**：Rex 的 Autobalance Splits 会把新分栏改成对半，但不动正在放大的标签。所以打开大纲时先把标签放大，约 0.2 秒后还原，Rex 的设置不受影响。
- **Rex 事件**：监听 agent 的状态、标题和续接命令的变化，好及时更新大纲；常驻时还监听窗格的开关和大小变化，用来判断何时打开和收起。
- **磁盘**：只写一个记录宽度的文件。

## 限制

- 对话压缩后，被 agent 从界面上清掉的提问仍列在大纲里，但跳不过去，大纲底部会有说明。
- agent 正开着对话框时滚不动，大纲底部会有说明。
- Codex 恢复的长对话是分段载入的，跳到很早的提问要等几秒。
- 支持的 agent 或 Rex 改版后，跳转可能失准。Rex 的插件接口目前仍属实验性质。

## 开发

测试不需要 Rex，在本目录执行：

```sh
lua tests/seek_test.lua
lua tests/fold_test.lua
lua tests/block_test.lua
lua tests/always_test.lua
python3 tests/collect_test.py
python3 tests/click_test.py
```

## 许可

[MIT](LICENSE)

---

## English

A table of contents for agent conversations in [Rex](https://www.superlogical.com/rex). Start Claude Code, Codex, Antigravity or Pi and a narrow pane opens on the right, listing every prompt in the conversation. Click one and the conversation scrolls back to it.

It works entirely from outside the agent: no hooks, no changes to agent settings, nothing added to the conversation, no network access.

### Install

Requires macOS, Rex 1.1.0-preview.2 or later, and `python3` (the system's 3.9 is fine).

```sh
git clone https://github.com/fujingzhai/youxia-rex-plugins.git ~/.config/rex/youxia-rex-plugins
```

Add one line to `~/.config/rex/init.lua`:

```lua
require("youxia-rex-plugins.rex-session-outline").setup()
```

Then load it:

```sh
rex config check && rex config reload
```

See the [collection README](../README.md#update) for updating and uninstalling. Labels and messages in the interface are currently in Chinese only.

### Usage

| Action | Result |
|---|---|
| ⌥⌘O | Close the outline; press again to open it |
| Click a prompt | Scroll the conversation to it; the keyboard stays with the conversation |
| Right-click a prompt | Expand its full text in place (up to 1,200 characters); right-click again to collapse |
| ⌥↑ / ⌥↓, or click ▲ / ▼ | Go to the previous / next prompt; on the last one, ⌥↓ scrolls to the very bottom |
| Scroll wheel | Scroll the list |
| Drag the divider | Resize the outline; the width is remembered |

The outline follows the conversation:

- Every prompt visible on screen is highlighted; when none is, the one you are reading is. The top right corner shows the current position and the total.
- The time each prompt was sent appears at its lower right: the first one shows the full date, later ones just the time, and the date again whenever the day changes. It comes from the conversation file, so resumed conversations show it too.
- New prompts are added as you send them. When you start a new conversation, the outline clears right away and waits for new prompts.
- It closes by itself when you close the conversation or split the tab again.

#### Floating mode

If the tab is already split, or the window is too narrow to leave the conversation 80 columns, the outline floats in the middle of the agent pane and closes after a jump. You can also use the keyboard there: ↑ ↓, Home and End to select, ↵ to jump, Esc to close.

#### Always open

The outline appears when you start an agent and closes when the agent exits. To open it only when you press ⌥⌘O, set `always_open` to `false`:

```lua
require("youxia-rex-plugins.rex-session-outline").setup{ always_open = false }
```

- It stays open only while the tab is not split and the window is wide enough. Splitting the tab closes it, and closing the split brings it back. You can still press ⌥⌘O in a split tab to float it.
- Opening automatically never changes the keyboard focus or the current tab.
- If you press ⌥⌘O or close the outline yourself, it no longer opens automatically in that pane until you press ⌥⌘O again. Reloading Rex's config also resets this.

### Single click and the Accessibility permission

Rex swallows the click that moves focus to another pane, so jumping would normally take two clicks. To make one enough, the plugin repeats the left click at the pointer once the outline has focus. It does so only right after a click inside the outline's text area, and never during a drag.

This requires Rex to have the Accessibility permission (System Settings → Privacy & Security → Accessibility). Without it everything still works, but takes two clicks. Set `single_click` to `false` to turn this off.

### Settings

All settings are optional and go into `setup`:

```lua
require("youxia-rex-plugins.rex-session-outline").setup{ key = "alt+cmd+o", width = 0.2 }
```

| Name | Default | Meaning |
|---|---|---|
| `key` | `"alt+cmd+o"` | Opens and closes the outline. `false` binds nothing; bind the action `session_outline` yourself |
| `prev`, `next` | `"alt+up"`, `"alt+down"` | Previous and next prompt; `false` binds nothing. While no outline is open, the keys go to the program in the pane as usual; ⌥↑ is also left to Codex and Pi when they have queued messages |
| `always_open` | `true` | Keep the outline open, see [above](#always-open) |
| `width` | `0.2` | Share of the tab's width. Once you drag the divider, that width wins; delete `~/.local/state/rex-session-outline/width` to reset it |
| `time` | `true` | Show when each prompt was sent |
| `single_click` | `true` | One click to jump, see above |
| `python` | `"python3"` | Python used to read conversation files |

### What it reads and writes

- **Conversation files**: prompts and their times come from the files each agent keeps on your machine. They are only read.
- **The agent pane**: it reads the screen text and the pane title, and looks up the resume command Rex has stored to tell which conversation it is. To jump, it sends scroll wheel events and reads the screen until the prompt appears. Anything you type while the outline has focus is passed on to the conversation.
- **Pane layout**: Rex's Autobalance Splits would resize the new split to half, but it leaves a zoomed tab alone. So the tab is zoomed while the outline opens and restored about 0.2 seconds later. Your Rex settings are not touched.
- **Rex events**: it listens for changes in the agent's status, title and resume command to update the outline promptly. With `always_open` on, it also listens for panes opening, closing and resizing, to decide when to open and close.
- **Disk**: it writes a single file that stores the width.

### Limitations

- After a conversation is compacted, prompts the agent has cleared from its screen stay in the outline but cannot be reached; a note at the bottom says so.
- The conversation cannot be scrolled while the agent has a dialog open; a note at the bottom says so.
- Codex loads long resumed conversations in parts, so jumping to a very early prompt takes a few seconds.
- Jumping may become inaccurate after an agent or Rex changes its interface. Rex's plugin API is still experimental.

### Development

The tests do not need Rex. Run in this directory:

```sh
lua tests/seek_test.lua
lua tests/fold_test.lua
lua tests/block_test.lua
lua tests/always_test.lua
python3 tests/collect_test.py
python3 tests/click_test.py
```

### License

[MIT](LICENSE)

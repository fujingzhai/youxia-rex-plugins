# rex-session-outline

中文 | [English](#english)

给 [Rex](https://www.superlogical.com/rex) 里的 agent 对话加一份目录。启动 Claude Code、Codex、Antigravity 或 Pi，右侧就出现一条窄栏，依次列出这场对话里的每条提问；点一条，对话就滚回那里。提问下方是这场对话的模型、用量、金额和订阅额度。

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
| ⌥↑、⌥↓，或点 ▲、▼ | 跳到上一条、下一条；已在最后一条时，⌥↓ 滚到最底部。大纲没开着、标签分了栏时，这两个键照样能用 |
| 滚轮 | 翻看列表 |
| 拖动大纲与对话的分界 | 调整宽度，以后打开时沿用 |

大纲会跟着对话走：

- 屏幕上看得到的提问都高亮；一条都看不到时，高亮正在读的那一条。右上角是当前条次和总条数。
- 每条提问右下方是发送时间：第一条写全年月日，之后只写时刻，换了一天再带上日期。时间取自会话记录，恢复以前的对话也看得到。
- 有新提问就加进来；开了新对话，大纲随即清空，等着列新的。
- 关掉对话，或在这个标签里再分栏，大纲自动收起。

### 浮出显示

标签里已经分了栏，或窗口太窄、放下大纲后对话不足 80 列时，大纲改为浮在 agent 窗格正中，用量排在提问右边，窗格不够宽时排在下面。跳转后自动收起。这时也可以用键盘：↑ ↓、Home、End 选择，↵ 跳转，Esc 关闭。

### 常驻显示

启动 agent 时大纲自动出现，退出 agent 时自动收起。想改成按 ⌥⌘O 才打开，把 `always_open` 设为 `false`：

```lua
require("youxia-rex-plugins.rex-session-outline").setup{ always_open = false }
```

- 只在标签里没有分栏、窗口也够宽时常驻。分栏后大纲收起，分栏关掉后自动回来；分栏期间按 ⌥⌘O 仍可浮出。
- 自动打开时，键盘焦点和当前标签都不变。
- 按 ⌥⌘O 或直接关掉大纲后，这个窗格不再自动打开，直到你再按 ⌥⌘O。重新载入 Rex 配置后恢复自动。

## 用量

大纲下方显示这场对话的用量，支持 Claude Code、Codex 和 Antigravity。Pi 自带底栏，这里不再显示。

| 名称 | 内容 |
|---|---|
| `workspace` | 工作目录的名字 |
| `model` | 模型与思考档位 |
| `input`、`output` | ↑ 输入、↓ 输出的 token。从缓存读取的不算在输入里 |
| `cache_read` | R，从缓存读取的 token |
| `speed` | 当前模型的平均输出速度，含等首字的时间；不足 100 token 的回复不计 |
| `cache_hit` | CH，缓存命中率，即 R ÷（↑ + R） |
| `cost` | 按 API 单价折算的金额，Claude Code 和 Codex 的子代理也算在内。订阅用户并不会被收这笔钱。美国模型用美元，中国模型用人民币，都用过就分别列出 |
| `context` | 上下文还剩百分之几 |
| `five_hour`、`week` | 5 小时与每周额度还剩百分之几，以及多久后重置 |

行数随宽度和内容自动调整。余量默认画成圆环，放不下时改成一行五格或十格的进度格。

颜色随主题深浅切换。青、绿、黄、橙、红表示好坏，在各项里意思一样，红色只用于该处理的情况；思考档位没有好坏之分，另用一组冷色。

| | 红 | 橙 | 黄 | 绿 | 青 |
|---|---|---|---|---|---|
| 上下文、额度剩余 | 不足 10% | 10% 起 | 25% 起 | 50% 起 | |
| 缓存命中率 | 不足 60% | 60% 起 | 80% 起 | 90% 起 | 97% 起 |
| 金额 | $20 起 | $10 起 | $5 起 | 不足 $5 | |
| 输出速度 | | 不足 15 t/s | 15 起 | 30 起 | 80 起 |

人民币金额按 7 比 1 折算后套用同样的界线，显示的仍是原数。

### 单价

单价依次取自：设置里的 `prices`、Claude Code 缓存在本机的官方价、随插件附带的 [prices.json](prices.json)。附带的表只收主流模型的刊例价，随插件更新。有一次请求查不到单价，金额就显示 `--`。自己补充或改价，单位是每 100 万 token：

```lua
require("youxia-rex-plugins.rex-session-outline").setup{
  prices = { ["some-model*"] = { currency = "CNY", input = 2, cache_read = 0.2, cache_write = 2, output = 8 } },
}
```

### Claude Code 和 Antigravity 的额度

Codex 把额度写在会话记录里，直接就能显示。Claude Code 和 Antigravity 只把额度交给状态栏脚本，要在它们的设置里接一下，没接就不显示这两项。

Claude Code 改 `~/.claude/settings.json`：

```json
"statusLine": { "type": "command", "command": "python3 -I ~/.config/rex/youxia-rex-plugins/rex-session-outline/quota.py claude" }
```

Antigravity 改 `~/.gemini/antigravity-cli/settings.json`：

```json
"statusLine": { "type": "command", "enabled": true, "command": "python3 -I ~/.config/rex/youxia-rex-plugins/rex-session-outline/quota.py antigravity" }
```

已经有状态栏脚本的，把原来的命令接在后面，状态栏照常显示：`… quota.py claude ~/.claude/statusline.sh`。

## 只对部分 agent 生效

四家默认都生效。`agents` 里只写例外：设为 `false` 是完全不起作用，写成表则单独改其中几项。可以单独改的有 `always_open`、`status`、`gauge` 和 `time`。

```lua
require("youxia-rex-plugins.rex-session-outline").setup{
  status = { "model", "cost", "context", "five_hour", "week" },
  agents = {
    pi = { always_open = false },
    codex = { status = false },
    antigravity = false,
  },
}
```

这里 Pi 要按 ⌥⌘O 才打开大纲，Codex 只列提问、不显示用量，Antigravity 完全不受影响，其余照上面的 `status` 显示。名称是 `claude`、`codex`、`antigravity`、`pi`。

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
| `prev`、`next` | `"alt+up"`、`"alt+down"` | 上一条、下一条，设为 `false` 则不绑定。只在 agent 窗格里起作用，别的窗格照常收到按键。Codex 和 Pi 有排队的消息时，⌥↑ 留给它们；Pi 用 `/scoped-models` 排模型顺序时，两个键都留给它 |
| `always_open` | `true` | 常驻显示，见[上文](#常驻显示) |
| `width` | `0.2` | 大纲占标签宽度的比例。拖动过分界后以拖动的为准，删除 `~/.local/state/rex-session-outline/width` 可恢复 |
| `status` | 全部 | 显示哪些用量，列出[上表](#用量)里的名称即可，排列顺序固定；`false` 为不显示 |
| `gauge` | `"ring"` | 余量的样式：`"ring"` 是圆环，`"cells"` 是进度格 |
| `prices` | 无 | 补充或覆盖[单价](#单价) |
| `agents` | 四家都生效 | [按 agent 单独设置](#只对部分-agent-生效) |
| `time` | `true` | 显示每条提问的发送时间 |
| `single_click` | `true` | 单击跳转，见上一节 |
| `python` | `"python3"` | 读取会话记录所用的 Python |

## 读什么、写什么

- **会话记录**：提问、发送时间和用量取自各家 agent 存在本机的会话文件，模型名称、默认模型和 Claude 单价取自它们的设置与缓存，都只读不写。
- **agent 窗格**：读取屏幕文字和窗格标题，查询 Rex 保存的续接命令以确定是哪场对话；跳转时发送滚轮事件，边滚边读屏幕，直到看见那条提问。焦点在大纲上时，你输入的文字和按键会转给对话。
- **窗格布局**：Rex 的 Autobalance Splits 会把新分栏改成对半，但不动正在放大的标签。所以打开大纲时先把标签放大，约 0.2 秒后还原，Rex 的设置不受影响。
- **Rex 事件**：监听 agent 的状态、标题和续接命令的变化，好及时更新大纲；常驻时还监听窗格的开关和大小变化，用来判断何时打开和收起。
- **不显示的窗格**：大纲没开着时按 ⌥↑、⌥↓，会在后台建一个不放进窗口的大纲来跳转，5 分钟没再按就关掉。
- **磁盘**：只写 `~/.local/state/rex-session-outline/`，里面是记住的宽度；接了状态栏的，还有最近一次的额度。

## 限制

- 对话压缩后，被 agent 从界面上清掉的提问仍列在大纲里，但跳不过去，大纲底部会有说明。
- agent 正开着对话框时滚不动，大纲底部会有说明。
- Codex 恢复的长对话是分段载入的，跳到很早的提问要等几秒。
- 金额是按公开单价估算的，与账单会有出入。
- Claude Code 的 `/diff` 面板也用 ⌥↑、⌥↓ 滚动文件列表，会被大纲占用，可改用滚轮。
- 支持的 agent 或 Rex 改版后，跳转和用量可能失准。Rex 的插件接口目前仍属实验性质。

## 开发

测试不需要 Rex，在仓库根目录执行 `python3 scripts/check.py`，或单独运行 `tests/` 里的某一个。

## 许可

[MIT](LICENSE)

---

## English

A table of contents for agent conversations in [Rex](https://www.superlogical.com/rex). Start Claude Code, Codex, Antigravity or Pi and a narrow pane opens on the right, listing every prompt in the conversation. Click one and the conversation scrolls back to it. Below the prompts are the model, usage, cost and subscription limits of the conversation.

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
| ⌥↑ / ⌥↓, or click ▲ / ▼ | Go to the previous / next prompt; on the last one, ⌥↓ scrolls to the very bottom. Both keys also work when no outline is open and when the tab is split |
| Scroll wheel | Scroll the list |
| Drag the divider | Resize the outline; the width is remembered |

The outline follows the conversation:

- Every prompt visible on screen is highlighted; when none is, the one you are reading is. The top right corner shows the current position and the total.
- The time each prompt was sent appears at its lower right: the first one shows the full date, later ones just the time, and the date again whenever the day changes. It comes from the conversation file, so resumed conversations show it too.
- New prompts are added as you send them. When you start a new conversation, the outline clears right away and waits for new prompts.
- It closes by itself when you close the conversation or split the tab again.

#### Floating mode

If the tab is already split, or the window is too narrow to leave the conversation 80 columns, the outline floats in the middle of the agent pane and closes after a jump. Usage is shown to the right of the prompts, or below them if the pane is too narrow. You can also use the keyboard there: ↑ ↓, Home and End to select, ↵ to jump, Esc to close.

#### Always open

The outline appears when you start an agent and closes when the agent exits. To open it only when you press ⌥⌘O, set `always_open` to `false`:

```lua
require("youxia-rex-plugins.rex-session-outline").setup{ always_open = false }
```

- It stays open only while the tab is not split and the window is wide enough. Splitting the tab closes it, and closing the split brings it back. You can still press ⌥⌘O in a split tab to float it.
- Opening automatically never changes the keyboard focus or the current tab.
- If you press ⌥⌘O or close the outline yourself, it no longer opens automatically in that pane until you press ⌥⌘O again. Reloading Rex's config also resets this.

### Usage figures

Below the prompts, the outline shows the usage of the conversation for Claude Code, Codex and Antigravity. Pi has its own footer, so nothing is shown for it.

| Name | Content |
|---|---|
| `workspace` | Name of the working directory |
| `model` | Model and reasoning effort |
| `input`, `output` | ↑ input and ↓ output tokens. Tokens read from the cache are not counted as input |
| `cache_read` | R, tokens read from the cache |
| `speed` | Average output speed of the current model, including the wait for the first token; replies under 100 tokens are left out |
| `cache_hit` | CH, cache hit rate: R ÷ (↑ + R) |
| `cost` | What the tokens would cost at API prices, including subagents in Claude Code and Codex. Subscribers are not charged this. US models are in US dollars and Chinese models in yuan; if you used both, both are shown |
| `context` | Percentage of the context window left |
| `five_hour`, `week` | Percentage of the 5-hour and weekly limits left, and the time until they reset |

The number of lines adapts to the width and the content. What is left is drawn as rings, or as a row of five or ten cells where rings do not fit.

Colors follow the light or dark theme. Teal, green, yellow, orange and red run from good to bad and mean the same everywhere; red is kept for things that need attention. Reasoning effort is neither good nor bad, so it has its own set of cool colors.

| | Red | Orange | Yellow | Green | Teal |
|---|---|---|---|---|---|
| Context and limits left | under 10% | from 10% | from 25% | from 50% | |
| Cache hit rate | under 60% | from 60% | from 80% | from 90% | from 97% |
| Cost | from $20 | from $10 | from $5 | under $5 | |
| Output speed | | under 15 t/s | from 15 | from 30 | from 80 |

Amounts in yuan are divided by 7 before these thresholds apply; the number shown is the original.

#### Prices

Prices come from, in order: `prices` in the settings, the official prices Claude Code caches on your machine, and the [prices.json](prices.json) that ships with the plugin. That file lists the public prices of mainstream models and is updated with the plugin. If any request has no known price, the cost shows `--`. To add or change prices, per million tokens:

```lua
require("youxia-rex-plugins.rex-session-outline").setup{
  prices = { ["some-model*"] = { currency = "CNY", input = 2, cache_read = 0.2, cache_write = 2, output = 8 } },
}
```

#### Limits for Claude Code and Antigravity

Codex writes its limits into the conversation file, so they show up right away. Claude Code and Antigravity only pass them to a status line script, so you need to connect that in their settings; until then these two items are not shown.

For Claude Code, in `~/.claude/settings.json`:

```json
"statusLine": { "type": "command", "command": "python3 -I ~/.config/rex/youxia-rex-plugins/rex-session-outline/quota.py claude" }
```

For Antigravity, in `~/.gemini/antigravity-cli/settings.json`:

```json
"statusLine": { "type": "command", "enabled": true, "command": "python3 -I ~/.config/rex/youxia-rex-plugins/rex-session-outline/quota.py antigravity" }
```

If you already have a status line script, put its command at the end and it keeps working: `… quota.py claude ~/.claude/statusline.sh`.

### Choosing agents

All four agents are on by default. List only the exceptions in `agents`: `false` turns the plugin off for that agent, a table changes some settings for it alone. The settings that can be changed this way are `always_open`, `status`, `gauge` and `time`.

```lua
require("youxia-rex-plugins.rex-session-outline").setup{
  status = { "model", "cost", "context", "five_hour", "week" },
  agents = {
    pi = { always_open = false },
    codex = { status = false },
    antigravity = false,
  },
}
```

Here Pi opens the outline only when you press ⌥⌘O, Codex lists prompts without usage, Antigravity is left alone, and the rest use the `status` above. The names are `claude`, `codex`, `antigravity` and `pi`.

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
| `prev`, `next` | `"alt+up"`, `"alt+down"` | Previous and next prompt; `false` binds nothing. They act only in agent panes; other panes receive the keys as usual. ⌥↑ is left to Codex and Pi when they have queued messages, and both keys are left to Pi while you reorder models in `/scoped-models` |
| `always_open` | `true` | Keep the outline open, see [above](#always-open) |
| `width` | `0.2` | Share of the tab's width. Once you drag the divider, that width wins; delete `~/.local/state/rex-session-outline/width` to reset it |
| `status` | all | Which usage figures to show, as a list of names from the [table above](#usage-figures); their order is fixed. `false` shows none |
| `gauge` | `"ring"` | How to draw what is left: `"ring"` or `"cells"` |
| `prices` | none | Add or override [prices](#prices) |
| `agents` | all four on | [Settings per agent](#choosing-agents) |
| `time` | `true` | Show when each prompt was sent |
| `single_click` | `true` | One click to jump, see above |
| `python` | `"python3"` | Python used to read conversation files |

### What it reads and writes

- **Conversation files**: prompts, their times and the usage come from the files each agent keeps on your machine; model names, the default model and Claude prices come from their settings and caches. All of these are only read.
- **The agent pane**: it reads the screen text and the pane title, and looks up the resume command Rex has stored to tell which conversation it is. To jump, it sends scroll wheel events and reads the screen until the prompt appears. Anything you type while the outline has focus is passed on to the conversation.
- **Pane layout**: Rex's Autobalance Splits would resize the new split to half, but it leaves a zoomed tab alone. So the tab is zoomed while the outline opens and restored about 0.2 seconds later. Your Rex settings are not touched.
- **Rex events**: it listens for changes in the agent's status, title and resume command to update the outline promptly. With `always_open` on, it also listens for panes opening, closing and resizing, to decide when to open and close.
- **A pane you do not see**: when you press ⌥↑ or ⌥↓ with no outline open, an outline that is not placed in any window is created in the background to do the jump. It closes after 5 minutes without another press.
- **Disk**: it writes only to `~/.local/state/rex-session-outline/`: the remembered width and, if you connected a status line, the latest limits.

### Limitations

- After a conversation is compacted, prompts the agent has cleared from its screen stay in the outline but cannot be reached; a note at the bottom says so.
- The conversation cannot be scrolled while the agent has a dialog open; a note at the bottom says so.
- Codex loads long resumed conversations in parts, so jumping to a very early prompt takes a few seconds.
- The cost is an estimate based on public prices and will differ from a bill.
- The `/diff` panel in Claude Code also uses ⌥↑ and ⌥↓ to scroll its file list. The outline takes those keys; use the scroll wheel there.
- Jumping and usage figures may become inaccurate after an agent or Rex changes its interface. Rex's plugin API is still experimental.

### Development

The tests do not need Rex. Run `python3 scripts/check.py` in the repository root, or any single file in `tests/`.

### License

[MIT](LICENSE)

# rex-agent-dash

中文 | [English](#english)

给 [Rex](https://www.superlogical.com/rex) 里的 agent 对话加一个仪表盘。启动 Claude Code、Codex、Antigravity 或 Pi，默认在右侧出现一条窄栏：上面依次列出这场对话里的每条提问，点一条，对话就滚回那里；下面是这场对话的模型、用量、金额和订阅额度。窄栏没开着时，这些数据写在 agent 自己的[底栏](#底栏)里。显示哪些、什么样式都可以改，也可以按 agent 分别设置。

**安装后会接管这几家 agent 的底栏，已有自定义底栏的也会换掉。** 改动前先备份，设置里写一行就能[保留自己的，或完全不接管](#底栏)。除此之外，插件都在 agent 外面工作：不往对话里添加任何内容，自己也不联网。

本插件原名 rex-session-outline，旧配置里的名字照常能用。

## 安装

需要 macOS、Rex 1.1.0-preview.2 或更新的版本，以及 `python3`（系统自带的 3.9 即可）。

```sh
git clone https://github.com/fujingzhai/youxia-rex-plugins.git ~/.config/rex/youxia-rex-plugins
```

在 `~/.config/rex/init.lua` 里加一行：

```lua
require("youxia-rex-plugins.rex-agent-dash").setup()
```

然后载入：

```sh
rex config check && rex config reload
```

更新见[合集首页](../README.md#更新)，卸载见[底栏](#还原与卸载)一节。

## 用法

| 操作 | 效果 |
|---|---|
| ⌥⌘O | 收起大纲，再按一次打开 |
| 点一条提问 | 对话滚到那里，键盘仍留在对话 |
| 右键点一条提问 | 原地展开全文（最多 1200 字），再右键收起 |
| ⌥↑、⌥↓，或点 ▲、▼ | 跳到上一条、下一条；已在最后一条时，⌥↓ 滚到最底部。大纲没开着、标签分了栏时，这两个键照样能用 |
| ⌥←、⌥→ | 跳到第一条提问、回到对话底部。大纲收起或标签分栏时也能用 |
| 滚轮 | 翻看列表 |
| 拖动大纲与对话的分界 | 调整宽度，以后打开时沿用。各家 agent 分别记住 |

大纲读取本机的会话记录。用 `rex split -H` 把远程终端放在同一标签时，只有本机终端能打开本机大纲。文件管理器和预览器保留各自的按键。

要保留 ⌥←、⌥→ 逐词移动光标的习惯，可以在现有的 `setup` 里改键。任一项设为 `false` 即可关闭对应快捷键。

```lua
first = "ctrl+alt+left",
bottom = "ctrl+alt+right",
```

脚本可用 `rex block call -b "$id" first` 跳到第一条提问，用 `rex block call -b "$id" bottom` 回到对话底部。`$id` 是 `rex block list` 中大纲的窗格编号。新窗格类型为 `com.youxia.agent-dash.list`。Rex Server 1.1.0-preview.4 起也支持单独给大纲绑定动作，例如 `rex.bind("ctrl+alt+f", "com.youxia.agent-dash.first")`。

大纲会跟着对话走：

- 最上面一行左边是工作目录，右边是 ▲ ▼、当前条次和总条数。
- 屏幕上看得到的提问都高亮；一条都看不到时，高亮正在读的那一条。
- 每条提问右下方是发送时间：第一条写全年月日，之后只写时刻，换了一天再带上日期。时间取自会话记录，恢复以前的对话也看得到。
- 有新提问就加进来；开了新对话，大纲随即清空，等着列新的。
- 关掉对话或再开一个终端，大纲自动收起。旁边可以留一栏文件。

### 大纲在左还是在右

默认在右侧。要改到左侧，在现有的 `setup` 中加上 `side = "left"`。只改某个 agent 时，可在它的设置里单独写，例如 `agents = { codex = { side = "left" } }`。

```lua
require("youxia-rex-plugins.rex-agent-dash").setup{ side = "left" }
```

运行 `rex config reload` 后，新开的大纲按设置显示。已打开的大纲收起再打开即可。两侧沿用同一份宽度记录，浮出时仍居中。

### 浮出显示

布局或宽度不适合常驻时，按 ⌥⌘O 可让大纲浮在 agent 窗格正中，跳转后自动收起。浮出时只列提问，用量在[底栏](#底栏)里；`footer` 设成 `false` 的那家没有底栏，用量仍写在大纲下方。这时也可以用键盘：↑ ↓、Home、End 选择，↵ 跳转，Esc 关闭。

### 常驻显示

启动 agent 时大纲自动出现，退出 agent 时自动收起。Rex 重启后 agent 没有接回来的，大纲约 20 秒后收起。想改成按 ⌥⌘O 才打开，把 `always_open` 设为 `false`：

```lua
require("youxia-rex-plugins.rex-agent-dash").setup{ always_open = false }
```

- 单独使用一个终端时，打开大纲需给对话留出 80 列。旁边可以保留一个文件窗格，条件见下文。
- 自动打开时，键盘焦点和当前标签都不变。
- 按 ⌥⌘O 或直接关掉大纲后，这个窗格不再自动打开，直到你再按 ⌥⌘O。重新载入 Rex 配置后恢复自动。

### 和文件窗格并排

在标签页最左或最右打开一个占满高度的 Rex 文件管理器或预览器，大纲仍可常驻。默认文件最多占 20%，对话至少留 80 列。文件太宽、窗口太窄，或再开一个平铺窗格时，大纲自动收起，用量回到底栏。恢复到合适的布局后，大纲会自动回来。

文件和大纲的宽度都按整个标签页算。大纲紧挨对话，`side` 决定左右，`width` 是初始宽度，拖动后记住各家自己的宽度。例如文件在左占 30%、大纲在右占 15%，中间的对话占 55%。在现有的 `setup` 中可以这样设置：

```lua
width = 0.15,
with_files = { max_width = 0.30, min_agent_cols = 60 },
```

`max_width` 是允许的文件宽度上限（大于 0、小于 1），不会替你调整文件窗格。`min_agent_cols` 是有文件栏时留给对话的最少列数（正整数）。两项都可省略，也可按 agent 单独指定。`with_files = true` 使用默认值，`false` 恢复一分栏就收起的行为。

### 在 iPhone 和 iPad 上看

手机一次显示一格，对话和大纲各占一页，点屏幕底部的图标切换。大纲开着时，对话那一页的底栏也照常写用量。

在手机上启动 agent，大纲也会自动打开，不论屏幕多窄。回到电脑后，窗口放不下的自动收起。iPad 上并排显示，和电脑一样要够宽才打开。

## 用量

大纲最下方显示这场对话的用量，四家 agent 都支持。

| 位置 | 名称 | 内容 |
|---|---|---|
| 最上面一行 | `workspace` | 工作目录的名字 |
| 分隔线下面 | `model` | 模型。按出品方配色，几种颜色渐变 |
| | `provider` | 模型由哪个供应商提供，写在模型后面的括号里。只有 Pi 有这一项 |
| | `effort` | 思考档位。这个模型有几档就画几个点，点亮到当前这档 |
| 数据行 | `input` | ↑ 输入的 token，从缓存读取的不算在内 |
| | `cache_read` | 从缓存读取的 token，写在输入后面的括号里 |
| | `cache_left` | 缓存还能留多久，写在缓存读取后面，如 `42m`。过期后改写红色的 `cold`：下次提问时，整段对话都要重新读一遍 |
| | `cache_hit` | ◎ 缓存命中率，即从缓存读取的占全部输入的百分之几 |
| | `cache_miss` | ✗ 整段对话被重新读过几次，写在命中率后面，没有就不写 |
| | `output` | ↓ 输出的 token |
| | `speed` | ↯ 当前模型平均每秒输出的 token，含等首字的时间；不足 100 token 的回复不计 |
| 圆环，从左到右 | `context` | 上下文还剩百分之几，下面写总共能用多少 |
| | `compact` | ⊟ 这场对话压缩过几次，写在上下文总量后面，没有就不写 |
| | `five_hour`、`week` | 5 小时与每周额度还剩百分之几，下面写多久后重置 |
| 最下面一行 | `cost` | ≈ 按 API 单价折算的金额，Claude Code 和 Codex 的子代理也算在内。订阅用户并不会被收这笔钱。美国模型用美元，中国模型用人民币，都用过就分别列出 |
| | `spend` | 金额右边的一排细柱，从左到右是整场对话，越高花得越多，不同提问颜色不同。提问少时，一次请求一根；提问多时，几条并成一根取平均 |
| | `balance` | 供应商那里的余额或剩余积分：属于某项额度的，写在它的重置时间后面的括号里；其他的单独一行，¤ 开头。要自己[接来源](#自己接额度来源) |

每个圆环有 64 个点，圆心显示百分比。明暗交界处用过渡色，整圈始终完整。1% 时顶部亮两点，99% 时顶部留两点灰色。读不到数值时圆心显示 `--`，整圈灰色。

还是零的用淡色。每一行都铺满窗格的宽度：模型和档位写不下时，档位另起一行；数据行挤的时候省去命中率的小数，再窄就分成两行。窗格很窄或只有一项余量时，圆环改成一行进度格；窗格矮时去掉细柱，再矮就把余量合写成一行数字。

思考档位有几档、上下文总共多少，取自 Claude Code、Codex 和 Pi 存在本机的模型表和设置，查不到档位的按五档；Antigravity 不提供这张表，由插件内置。

在 Antigravity 或 Claude Code 里给同一模型换档，底栏一报出新档位，大纲和底栏就会跟着更新，无需再发提问。切换时正在生成的回复可能仍用原档位。用量和金额按实际请求计算。

Antigravity 最近一次请求返回的 Gemini 型号带有 `-control`、`-a`、`-s`、`-ss`、`-h` 或 `-r` 后缀时，模型名旁会显示这个后缀。例如 `gemini-4-neon-control` 显示为 `Gemini Neon [control]`，窄栏写作 `Gemini Neon·control`。下一次返回普通型号，标记就消失。每次请求先按完整 ID 查价，查不到再用去掉后缀的基础型号单价。

上下文的总量是实际生效的窗口，不是模型的上限。Claude Code 会在到达自动压缩窗口时压缩对话，默认约 40 万 token，可以用 `/autocompact` 逐个模型修改；插件按 Claude Code 的次序读取这些设置。Antigravity 同样按自动压缩的线算，与 `/context` 里写的一致：Gemini 是 512K，Claude 是 840K，用 `AGY_CLI_AUTO_COMPACT_OVERRIDE` 改过的，对话开始后按改过的显示。

### 缓存

`cache_left` 只在时长有依据时才写：

| 模型 | 能留多久 | 依据 |
|---|---|---|
| Claude | 1 小时或 5 分钟，过期就没了 | 每次请求的记录 |
| GPT-5.6 及以后 | 至少 30 分钟。到点后可能还在，所以不写 `cold`，只是不再写时间 | OpenAI 的说明 |
| Kimi K3、K3.1 Pro | 5 分钟 | 月之暗面的说明 |
| 其他 | 官方没有写明固定的时长，不显示 | |

每次提问都会重新计时。知道别的模型能留多久，可以在 `prices` 里补上，不必连单价一起写：

```lua
prices = { ["some-model*"] = { cache_minutes = 60 } },
```

`cache_miss` 四家都有：一次请求从缓存读到的，不足上一次已有内容的一半，就算一次。缓存过期、中途换模型或改了设置都会这样。压缩对话或退回前面以后本来就要重读，不算在内。

### 单价

单价依次取自：设置里的 `prices`、Claude Code 缓存在本机的官方价、随插件附带的 [prices.json](prices.json)。附带的表收录美国和中国主流模型的刊例价，随插件更新；DeepSeek 等分时段计价的，按每次请求的时间算。Pi 用的模型不在表里时，取 Pi 自己算出的美元金额。新出的型号还没有单价时，先按同系列上一代的算，如 Opus 5.7 按 Opus 5.6，金额后面加一个 `*`；补上单价以后，整场对话会重算。系列、快慢或大小不同的不互相借，仍然查不到的显示 `--`。自己补充或改价，单位是每 100 万 token，名称可以用 `*` 通配：

```lua
prices = { ["some-model*"] = { currency = "CNY", input = 2, cache_read = 0.2, cache_write = 2, output = 8 } },
```

### 额度从哪里来

到达重置时间后，大纲和底栏把该项百分比换成 `--`，同时隐藏上期积分。收到新数据后恢复显示。独立余额和没有重置时间的额度照常显示。

Codex 和自定义来源在额度到期时会提前查一次。多个窗格共用同一份额度时只查一次。正在查询或上次查询失败时，沿用原有的等待间隔。Claude Code 和 Antigravity 默认等下一次上报。

Codex 不用设置。它每次回复都把额度写进会话记录，插件直接读取；记录超过 5 分钟没有更新，就在后台临时启动一个 `codex app-server`，让 Codex 自己查询账号，与 `/status` 是同一个来源，几秒钟查完即退出。只在开着 Codex 的大纲或由底栏显示时才查；`five_hour` 和 `week` 都不显示就不查。

Claude Code 和 Antigravity 只把额度交给在它们里面运行的程序。插件[接管底栏](#底栏)之后就有了，不用另外设置，`footer` 设成 `"keep"` 也一样。Claude Code 的金额这时也直接用它自己累计的总额，与 `/cost` 一致；否则按会话记录逐条计算，会漏掉不写进记录的请求，比如压缩对话。

`footer` 设成 `false` 时，也可以把插件自带的 `quota.py` 填进 `statusLine`。它会保存 agent 报来的额度、金额、模型和思考档位，不显示任何内容。原来有状态栏命令的接在后面，照常显示。

```json
"statusLine": { "type": "command", "command": "python3 -I ~/.config/rex/youxia-rex-plugins/rex-agent-dash/quota.py claude ~/.claude/statusline.sh" }
```

Antigravity 写在 `~/.gemini/antigravity-cli/settings.json`，把 `claude` 换成 `antigravity`，并加上 `"enabled": true`。

### 自己接额度来源

Pi 可以用很多家供应商，各人查用量的插件也不一样，所以额度的来源由你指定：把 `quota_command` 设成一条能给出额度的命令。没设就不显示额度。另外三家也可以这样设，设了就代替上面的来源。

```lua
agents = {
  pi = { quota_command = "cat ~/.pi/agent/usage/$REX_DASH_PROVIDER.json" },
},
```

命令把额度打印成 JSON，有几项写几项，一项都没有就写 `[]`：

```json
{
  "limits": [
    { "minutes": 300, "left": 76, "resets_at": 1798761600 },
    { "minutes": 43200, "used": 35, "resets_at": "2027-01-01T00:00:00Z", "balance": 1300 }
  ],
  "balance": "$5.20"
}
```

- `limits` 是各项额度。`minutes` 是周期有多长，一天以内的归 `five_hour`，更长的归 `week`；`left` 是还剩百分之几，也可以用 `used` 写已用百分之几；`resets_at` 是重置时间，写 Unix 时间戳或 ISO 8601，可省略；`label` 是写在旁边的名称，可省略；`balance` 是这项额度还剩多少积分或次数，写数字或文字，可省略。
- 外层的 `balance` 是不属于任何一项额度的余额，写法相同，可省略。没有余额时，也可以只打印 `limits` 里的那个列表。

命令里可以用这几个环境变量：`REX_DASH_AGENT`、`REX_DASH_PROVIDER`、`REX_DASH_MODEL`、`REX_DASH_CWD`、`REX_DASH_SESSION`，依次是哪家 agent、供应商、模型、工作目录和会话 ID，查不到的为空。写成一行文字时由 `/bin/sh` 执行，也可以把程序和参数分开写成表。

命令只在开着大纲或由底栏显示时运行，每隔 `quota_every` 秒一次，默认 60；换了供应商或模型会立刻再查。每次最多运行 20 秒。没有成功时沿用上次的结果，原因记在 `~/.local/state/rex-agent-dash/` 里 `quota-` 开头的文件的 `error` 一项。

## 底栏

大纲没开着时，同样的数据写在 agent 输入框下面的底栏里；大纲一打开，底栏就空出来。大纲浮出时，或在 iPhone、iPad 上看这场对话时，底栏也照常写。

底栏程序由各家 agent 自己启动，在 Rex 以外的终端里也照常显示。打开终端的程序可以用两个环境变量调整它：

| 变量 | 作用 |
|---|---|
| `AGENT_DASH_MIN_COLS` | 终端窄于这么多列时不显示底栏，变宽后自动回来 |
| `AGENT_DASH_TONE` | 一个文件的路径，内容是 `dark` 或 `light`，决定底栏用哪套颜色，改了立即生效。文件不存在时看 `COLORFGBG` |

如果安装了 [codex-canary](https://github.com/fujingzhai/codex-canary) 0.2 或更新的版本，Codex 底栏还会显示本会话待确认的路由告警。即使大纲开着，告警也保留在底栏。无需开启 Canary 的独立底栏。

见到 `Earlier alert` 表示先前的提醒还没有确认。输入 `$codex-canary status` 查看详情。在 CLI 或桌面端的原对话里输入 `$codex-canary ack` 就能确认本次提醒。后续异常升级或恢复后再次触发时仍会提醒。

使用接入了 [canary.Click](canary.py) 的 Rex 终端包装器时，单击底栏提醒右侧的 `[×]` 即可，大纲打开或收起时都能用。点击后由本机安装的 Canary 执行 `ack --session`，只确认当前会话。没有接入鼠标的终端会显示确认命令。

插件载入时自动接管，新开的会话生效；Pi 已开着的会话执行 `/reload` 即可。动了哪几家，大纲底部会提示一次：你看到以后三分钟撤掉，之后不再出现。怎么接管由 `footer` 决定：

| `footer` | 效果 |
|---|---|
| `true`（默认） | 换成 rex-agent-dash 的，原来的自定义底栏不再显示 |
| `"keep"` | 保留自己的底栏。Claude Code 和 Antigravity 的会在大纲打开时收起；Codex 和 Pi 的原样不动。没有自定义底栏的，照样换成 rex-agent-dash 的 |
| `false` | 不接管。接管过的自动还原 |

可以对四家一起设，也可以[按 agent 分别设置](#按-agent-分别设置)：

```lua
footer = "keep",
agents = {
  codex = { footer = true },
  pi = { footer = false },
},
```

有的底栏脚本除了显示还做别的事，比如改标签标题、记录日志。Antigravity 的脚本接管后照常运行，只是不显示它的输出；Claude Code 的不再运行，需要它就用 `"keep"`。

每家只接管一次。之后你自己又改了 agent 的底栏配置，插件不会改回去；没接管成功的也只提示一次，那家的配置改动后会自动再试。想重新接管，运行一次 `python3 ~/.config/rex/youxia-rex-plugins/rex-agent-dash/takeover.py`。

内容分成四组：模型与思考档位、token 与速度、上下文与额度、金额。宽的窗格写成一行；放不下时只在组与组之间折行，先是前两组一行、后两组一行，再窄就让模型单独一行。圆环在这里改成细线条，`gauge = "text"` 时只写数字；金额右边没有细柱。[显示哪些](#显示哪些内容)、文字和颜色都与大纲用同一套设置。

| | 接管时改什么 | 要求 |
|---|---|---|
| Claude Code | 在 `settings.json` 的 `env` 里用 `CLAUDE_CODE_PLUGIN_DIRS` 载入插件自带的一个 mod；`footer = true` 时去掉 `statusLine` | 2.1.333 或更新的版本 |
| Codex | 在 `config.toml` 里加一个 MCP 服务，并把 `status_line_provider` 指向它；在 `terminal_title` 末尾加上 `thread-id`，见[下文](#怎么认出是哪场对话) | 0.179 或更新的版本 |
| Antigravity | 改 `settings.json` 的 `statusLine` | |
| Pi | 在 `extensions` 文件夹里放一个指向插件的软链 | |

版本不够的不接管，升级 agent 之后重新载入 Rex 配置即可。

### 怎么认出是哪场对话

大纲要知道窗格里是哪场对话，才能列出提问。先看 Rex 的续接登记，没有登记的由底栏程序告诉大纲。

Claude Code 把对话转到后台时可能换一个会话编号。只要本机保留着前后两份记录和明确的接续关系，大纲和用量就会接着算，复制到新记录里的部分只算一次。普通分叉和 `/clear` 后的新对话各自独立。

转到后台后，窗格里显示的是一个后台任务。在任务里用 `/clear`（`/new`），或从任务列表改看、新建别的任务，大纲和用量都换成眼前那场对话。标题跟着 Claude Code 走：后台任务用 `/clear` 后仍沿用原来的任务名，用 `/rename` 才会改。停在任务列表时大纲收起，打开任务再出现。

Codex 两样都靠不住：它不向 Rex 登记，底栏程序又由各窗格共用的后台服务启动，不知道自己在哪个窗格。所以接管时让它把会话编号写进窗格标题，大纲从标题里读。编号不会显示出来：插件给这样的标签和窗格起一个去掉编号的名字，跟着 Codex 的标题变，退出 Codex 就还原；你自己起过名字的不动。在 Rex 以外的终端里用 Codex，标题末尾会看到这串编号。

没有让插件接管底栏的，大纲可能列不出提问：

- Codex，或 `terminal_title` 设成了空的：自己在 `config.toml` 里加上下面这项。
- Claude Code：装上 Rex 的钩子（Rex 设置 → Integrations）。
- Pi：用 1.6.1 之后的版本。
- Antigravity：没有别的办法，只能接管，可以用 `"keep"` 保留自己的底栏。

```toml
[tui]
terminal_title = ["activity", "thread-name", "project-name", "thread-id"]
```

### 还原与卸载

改动前的配置文件备份在 `~/.local/state/rex-agent-dash/backup/`。还原时只改回动过的那几项，其余保持现状。

- 只想要回原来的底栏：把 `footer` 设为 `false`，执行 `rex config reload`。
- 卸载插件：先从 `init.lua` 里删掉启用它的那一行，执行 `rex config reload`；再运行下面的命令还原各家的配置，最后才删除克隆的目录。

```sh
python3 ~/.config/rex/youxia-rex-plugins/rex-agent-dash/takeover.py --restore
```

卸载时还开着 Codex 的标签，会留着插件起的名字，关掉标签或自己改名即可。

## 自定义

设置都写在 `setup` 里，都可以省略，只写要改的几项。写错名称或格式时，`rex config check` 会指出是哪一项。

### 显示哪些内容

`show` 有两种写法，名称见[上表](#用量)。写成 `名称 = false` 是去掉几项，其余照旧：

```lua
show = { workspace = false, speed = false },
```

列出名称是只显示这几项：

```lua
show = { "model", "cost", "five_hour", "week" },
```

`show = false` 是都不显示，只留提问。各项的先后固定，去掉几项后其余的自动重新排满。

提问部分另有几个开关：`time` 是发送时间，`count` 是条次，`arrows` 是 ▲ ▼，`lines` 是每条提问最多几行。工作目录、条次和 ▲ ▼ 都不显示时，最上面一行也省去。

### 已用还是剩余

`quota` 决定额度写剩余还是已用，`context` 决定上下文写哪一种，圆环和进度格也跟着变。取值都是 `"left"`（剩余，默认）或 `"used"`（已用）。颜色始终按剩余多少来定，不受影响。

```lua
quota = "used", context = "used",
```

### 样式、文字与颜色

- `gauge` 是上下文和额度的样式：`"ring"` 圆环，`"cells"` 进度格，`"text"` 只写数字。
- `effort` 是思考档位的样式：`"bar"` 档位条，`"text"` 写出名称，如 `xhigh`。
- `labels` 是各项旁边的符号或文字，设为 `""` 则不写。
- `names` 是模型和供应商的叫法，如 `names = { ["openai-codex"] = "Codex" }`，左边照大纲里显示的写。
- `colors` 是各种颜色，深色和浅色主题各一套，按当前主题自动选用。写在 `dark` 或 `light` 里只改那一套，直接写则两套都改。`dim` 用于次要文字，`track` 用于分隔线和圆环空着的部分。`model_` 开头的是各家模型名的渐变，依次写几个颜色，只写一个就是单色；`model_other` 用于没有单独配色的。
- `levels` 是变色的界线。

青、绿、黄、橙、红表示好坏，在各项里意思一样，红色只用于该处理的情况；思考档位没有好坏之分，另用一组冷色。默认的界线：

| | 红 | 橙 | 黄 | 绿 | 青 |
|---|---|---|---|---|---|
| 上下文、额度剩余 | 不足 10% | 10% 起 | 25% 起 | 50% 起 | |
| 缓存命中率 | 不足 60% | 60% 起 | 80% 起 | 90% 起 | 97% 起 |
| 金额 | $20 起 | $10 起 | $5 起 | 不足 $5 | |
| 输出速度 | | 不足 15 t/s | 15 起 | 30 起 | 80 起 |

人民币金额按 7 比 1 折算后套用同样的界线，显示的仍是原数。

### 按 agent 分别设置

四家默认都生效，名称是 `claude`、`codex`、`antigravity`、`pi`。`agents` 里只写例外：设为 `false` 是对这家完全不起作用；写成表则只改其中几项，其余沿用整体的设置。

```lua
require("youxia-rex-plugins.rex-agent-dash").setup{
  quota = "used",
  agents = {
    antigravity = false,
    pi = { always_open = false, show = { workspace = false } },
    codex = { show = { cost = false }, gauge = "cells" },
  },
}
```

这里 Antigravity 完全不受影响；Pi 要按 ⌥⌘O 才打开大纲，也不显示工作目录；Codex 不显示金额，额度用进度格；其余照默认，额度都写已用。

除了 `key`、`prev`、`next`、`first`、`bottom`、`float`、`single_click`、`prices` 和 `python`，其他设置都可以按 agent 分别写。

### 全部设置与默认值

```lua
require("youxia-rex-plugins.rex-agent-dash").setup{
  -- 快捷键。设为 false 则不绑定，可自行绑定动作 agent_dash、agent_dash_prev、agent_dash_next、agent_dash_first、agent_dash_bottom
  key = "alt+cmd+o",
  prev = "alt+up",
  next = "alt+down",
  first = "alt+left",
  bottom = "alt+right",

  -- 大纲
  with_files = { max_width = 0.20, min_agent_cols = 80 },  -- 文件宽度上限和对话最少列数
  always_open = true,      -- 启动 agent 时自动打开，见“常驻显示”
  footer = true,           -- 接管 agent 的底栏；"keep" 保留自己的，false 不接管，见“底栏”
  side = "right",          -- 大纲位置，"left" 或 "right"
  width = 0.2,             -- 占标签宽度的比例，0.05 到 0.6。拖动过分界后以拖动的为准
  float = 38,              -- 浮出时的宽度，20 到 200 列
  lines = 2,               -- 每条提问最多几行，1 到 9
  time = true,             -- 每条提问的发送时间
  count = true,            -- 当前条次和总条数
  arrows = true,           -- ▲ ▼
  single_click = true,     -- 单击跳转，见“单击跳转与辅助功能权限”

  -- 显示哪些内容
  show = {
    workspace = true,
    model = true, provider = true, effort = true,
    input = true, cache_read = true, cache_left = true, cache_hit = true, cache_miss = true,
    output = true, speed = true,
    context = true, compact = true, five_hour = true, week = true,
    cost = true, spend = true, balance = true,
  },
  quota = "left",          -- 额度写剩余；"used" 写已用
  context = "left",        -- 上下文写剩余；"used" 写已用
  quota_command = false,   -- 查额度的命令，见“自己接额度来源”
  quota_every = 60,        -- 每隔多少秒运行一次，至少 30
  gauge = "ring",          -- 上下文和额度画成圆环；"cells" 是进度格，"text" 只写数字
  effort = "bar",          -- 思考档位画成档位条；"text" 写出名称

  names = {},              -- 模型和供应商的叫法

  -- 各项旁边的符号或文字
  labels = {
    input = "↑", cache_read = "", cache_left = "", cache_hit = "◎", cache_miss = "✗",
    output = "↓", speed = "↯",
    context = "", compact = "⊟", five_hour = "", week = "",
    cost = "≈", balance = "¤",
  },

  -- 变色的界线，从小到大
  levels = {
    quota = { 10, 25, 50 },            -- 剩余百分之几
    context = { 10, 25, 50 },          -- 剩余百分之几
    cache_hit = { 60, 80, 90, 97 },    -- 百分之几
    speed = { 15, 30, 80 },            -- 每秒 token
    cost = { 5, 10, 20 },              -- 美元
  },

  -- 颜色，深色和浅色主题各一套
  colors = {
    dark = {
      red = "#f0686a", orange = "#f08f47", yellow = "#ebd060", green = "#84d17c", teal = "#5ed0c7",
      dim = "#7d8494", track = "#454b57",
      effort_low = "#7d8494", effort_medium = "#8f9cb3", effort_high = "#75aef5", effort_xhigh = "#a791fa", effort_max = "#e377ce",
      model_claude = { "#ffb48a", "#f07f8f" }, model_gpt = { "#7be0c3", "#74a8ff" },
      model_gemini = { "#6ea8ff", "#b48cff", "#ff8fb0" }, model_grok = { "#f2f4f8", "#8f9ab0" },
      model_deepseek = { "#7289ff", "#8fdcff" }, model_kimi = { "#eef2ff", "#4f9fff" },
      model_glm = { "#4fa3ff", "#8f86ff" }, model_qwen = { "#8583ff", "#d58cff" },
      model_minimax = { "#ff5fa2", "#ff9360" }, model_doubao = { "#7f8fff", "#c08fff", "#5fe3c8" },
      model_hunyuan = { "#4a90ff", "#45dcff" }, model_step = { "#5b9dff", "#8af0c8" },
      model_mimo = { "#ff8a3d", "#ffd28a" }, model_ernie = { "#5f95ff", "#ff7f8c" },
      model_other = { "#8fb4ff", "#6fd6ef" },
    },
    light = {
      red = "#be222a", orange = "#c65e0b", yellow = "#94780a", green = "#36822f", teal = "#0b7f7f",
      dim = "#8a8a85", track = "#d6d4cb",
      effort_low = "#8a8a85", effort_medium = "#707b8d", effort_high = "#2a6ac0", effort_xhigh = "#6b40c9", effort_max = "#b72494",
      model_claude = { "#c8501e", "#b0305a" }, model_gpt = { "#0b7a62", "#2356c4" },
      model_gemini = { "#1f5fd0", "#7a3fd0", "#c22f6e" }, model_grok = { "#1f2530", "#6b7587" },
      model_deepseek = { "#3350e0", "#0f82b8" }, model_kimi = { "#22283c", "#0f6fe0" },
      model_glm = { "#1a6fd8", "#504af4" }, model_qwen = { "#3a3fe0", "#9a35d0" },
      model_minimax = { "#cc1470", "#cf4a1c" }, model_doubao = { "#1e37fc", "#8a45e8", "#0b8570" },
      model_hunyuan = { "#0055e9", "#0082b0" }, model_step = { "#1f62d8", "#128560" },
      model_mimo = { "#d15400", "#a06c00" }, model_ernie = { "#0a51c3", "#c4303f" },
      model_other = { "#2f55c8", "#0b7f9c" },
    },
  },

  prices = {},             -- 补充或覆盖单价和缓存的时长
  agents = {},             -- 按 agent 分别设置
  python = "python3",      -- 读取会话记录所用的 Python
}
```

拖动过分界后，宽度按 agent 分别记在 `~/.local/state/rex-agent-dash/width-<agent>`，删除它就恢复为 `width` 的值。没有 `-<agent>` 的 `width` 是旧版本各家共用的记录，还没单独拖过的 agent 沿用它，不要了也可以删除。

⌥↑、⌥↓ 只在 agent 窗格里起作用，别的窗格照常收到按键。agent 自己正要用这两个键时也留给它：Codex 和 Pi 有排队的消息时的 ⌥↑，Pi 用 `/scoped-models` 排模型顺序时，Claude Code 的 `/diff` 面板文件太多要滚动时，以及 Claude Code 的会话列表。

## 单击跳转与辅助功能权限

Rex 会吞掉用来切换窗格焦点的那一下点击，所以本来要点两下才能跳转。插件的办法是：大纲得到焦点后，在指针原地补一次左键点击。只有刚刚点在大纲文字区里时才补，拖动时不补。

补点击需要 Rex 有「辅助功能」权限（系统设置 → 隐私与安全性 → 辅助功能）。没有权限也能用，只是要点两下。不想要这个行为，把 `single_click` 设为 `false`。

## 读什么、写什么

- **会话记录**：提问、发送时间和用量取自各家 agent 存在本机的会话文件，模型名称、思考档位、默认模型、上下文总量和 Claude 单价取自它们的设置与缓存。会话记录只读不写。
- **agent 窗格**：读取屏幕文字和窗格标题，查询 Rex 保存的续接命令以确定是哪场对话；跳转时发送滚轮事件，边滚边读屏幕，直到看见那条提问。焦点在大纲上时，你输入的文字和按键会转给对话。
- **窗格布局**：Rex 的 Autobalance Splits 会把新分栏改成对半，但不动正在放大的标签。所以打开大纲时先把标签放大，约 0.2 秒后还原，Rex 的设置不受影响。
- **Rex 事件**：监听 agent 的状态、标题和续接命令的变化，好及时更新大纲；常驻时还监听窗格的开关和大小变化，用来判断何时打开和收起。
- **标签和窗格的名字**：标题里带着 Codex 会话编号的，起一个去掉编号的名字，见[怎么认出是哪场对话](#怎么认出是哪场对话)。
- **不显示的窗格**：大纲没开着时按任一跳转快捷键，会在后台建一个不放进窗口的大纲来跳转，5 分钟没再按就关掉。
- **磁盘**：只写 `~/.local/state/rex-agent-dash/`，里面是记住的宽度、给标签和窗格起的名字、各窗格里是哪场对话、最近一次的额度、算好的用量（一个月没变过的会清掉）、Claude Code 每场对话的总额（半年没变过的会清掉），写给底栏看的设置和状态，以及接管底栏前的配置备份。
- **agent 的配置**：只为接管底栏而改，改哪些见[底栏](#底栏)；`footer = false` 就不改。接管之后，每场对话里有一个 Python 进程或命令负责底栏，随 agent 退出。
- **你设的命令**：设了 `quota_command` 才会运行，除此之外插件不执行别的外部脚本。

## 限制

- 对话压缩后，被 agent 从界面上清掉的提问仍列在大纲里，但跳不过去，大纲底部会有说明。
- agent 正开着对话框时滚不动，大纲底部会有说明。
- 在 iPhone 或 iPad 上，大纲那一格写着 “Preview unavailable” 时，先把 Rex 更新到最新版：旧版画不出插件的窗格。
- 从别的电脑远程连过来时，单击不能跳转，要点两下：补的那一下点击只能发生在插件所在的电脑上。
- Codex 恢复的长对话是分段载入的，跳到很早的提问要等几秒。
- 金额是按公开单价估算的，与账单会有出入。Claude Code 没有接管底栏、也没有填 `quota.py` 时，压缩对话、网页搜索等不写进会话记录的请求算不进去；自定了 Claude 模型的单价，或混用了别家的模型时也一样。
- 在别的设备或工具里用掉的 Codex 额度，最长约 6 分钟后才反映出来。
- Pi 压缩对话之后，上下文剩余要等下一次回复才显示。
- Claude Code 里只要设了 `statusLine` 命令，全屏时没有内容也占着一行，所以用 `"keep"` 保留了自己的底栏时，大纲开着那一行是空的。
- Codex 的底栏每秒更新一次，大纲打开或收起后，最长一秒才跟着变。
- Codex 底栏最多用三行，给快捷键提示留一行。窄窗格里会先缩短进度条、收紧间距，放不下时只写数字。共用后台或读不到终端宽度时，插件用标题里的会话编号匹配 Rex 窗格的列数，同一会话打开多次取较窄的。仍取不到时按 39 列排版，由 Codex 合并能放在同一行的内容。
- 第一次回复之前，Codex 的模型、思考档位和上下文总量按设置文件显示。用命令行参数指定的，要等对话开始后才准。Antigravity、Claude Code 和 Pi 会通过底栏报告当前模型和档位。插件收不到上报时，先按设置显示。
- 启动 Claude Code 时用 `--autocompact` 或 shell 里的环境变量临时改了自动压缩窗口，插件看不到，仍按设置文件显示。
- 支持的 agent 或 Rex 改版后，跳转和用量可能失准。Rex 的插件接口目前仍属实验性质。

## 开发

测试不需要 Rex，在仓库根目录执行 `python3 scripts/check.py`，或单独运行 `tests/` 里的某一个。

## 许可

[MIT](LICENSE)

---

## English

A dashboard for agent conversations in [Rex](https://www.superlogical.com/rex). Start Claude Code, Codex, Antigravity or Pi and a narrow pane opens on the right by default. Its upper part lists every prompt in the conversation: click one and the conversation scrolls back to it. Its lower part shows the model, usage, cost and subscription limits of the conversation. While the pane is not open, the same figures go into the agent's own [status line](#status-line). You choose what is shown and how it looks, for all agents or for each one.

**Installing the plugin takes over the status line of these agents, replacing your own if you have one.** Settings are backed up first, and one line in the config lets you [keep your own or opt out](#status-line). Apart from that, the plugin works from outside the agent: nothing added to the conversation, no network access of its own.

This plugin used to be called rex-session-outline. The old name in your config still works.

### Install

Requires macOS, Rex 1.1.0-preview.2 or later, and `python3` (the system's 3.9 is fine).

```sh
git clone https://github.com/fujingzhai/youxia-rex-plugins.git ~/.config/rex/youxia-rex-plugins
```

Add one line to `~/.config/rex/init.lua`:

```lua
require("youxia-rex-plugins.rex-agent-dash").setup()
```

Then load it:

```sh
rex config check && rex config reload
```

See the [collection README](../README.md#update) for updating and [Restoring and uninstalling](#restoring-and-uninstalling) for removing it. Labels and messages in the interface are currently in Chinese only.

### Usage

| Action | Result |
|---|---|
| ⌥⌘O | Close the outline; press again to open it |
| Click a prompt | Scroll the conversation to it; the keyboard stays with the conversation |
| Right-click a prompt | Expand its full text in place (up to 1,200 characters); right-click again to collapse |
| ⌥↑ / ⌥↓, or click ▲ / ▼ | Go to the previous / next prompt; on the last one, ⌥↓ scrolls to the very bottom. Both keys also work when no outline is open and when the tab is split |
| ⌥← / ⌥→ | Jump to the first prompt or the bottom of the conversation, even with the outline closed or the tab split |
| Scroll wheel | Scroll the list |
| Drag the divider | Resize the outline; the width is remembered for each agent |

The outline reads local conversation files. In a tab with remote terminals created by `rex split -H`, only local terminals can open a local outline. The file browser and viewer keep their own keys.

To keep ⌥← and ⌥→ for moving the cursor by word, change the shortcuts in your existing `setup` table. Set either option to `false` to disable that shortcut.

```lua
first = "ctrl+alt+left",
bottom = "ctrl+alt+right",
```

Use `rex block call -b "$id" first` to jump to the first prompt and `rex block call -b "$id" bottom` to return to the bottom. Find the pane ID with `rex block list`. New panes use `com.youxia.agent-dash.list`. Rex Server 1.1.0-preview.4 and later also support bindings specific to the outline, such as `rex.bind("ctrl+alt+f", "com.youxia.agent-dash.first")`.

The outline follows the conversation:

- The top line shows the working directory on the left, and ▲ ▼, the current position and the total on the right.
- Every prompt visible on screen is highlighted; when none is, the one you are reading is.
- The time each prompt was sent appears at its lower right: the first one shows the full date, later ones just the time, and the date again whenever the day changes. It comes from the conversation file, so resumed conversations show it too.
- New prompts are added as you send them. When you start a new conversation, the outline clears right away and waits for new prompts.
- It closes when you close the conversation or add another terminal. One file pane can stay alongside it.

#### Choosing a side

The outline opens on the right by default. Add `side = "left"` to your existing `setup` to move it to the left. To change only one agent, use its own settings, for example `agents = { codex = { side = "left" } }`.

```lua
require("youxia-rex-plugins.rex-agent-dash").setup{ side = "left" }
```

Run `rex config reload`, then close and reopen any existing outline. Both sides use the same saved width. Floating outlines stay centered.

#### Floating mode

When the layout or window size leaves no room for a docked outline, press ⌥⌘O to float it over the agent pane. It closes after a jump. A floating outline lists only the prompts, since the usage figures are in the [status line](#status-line); for an agent with `footer = false`, which has none, they stay below the outline. You can also use the keyboard there: ↑ ↓, Home and End to select, ↵ to jump, Esc to close.

#### Always open

The outline appears when you start an agent and closes when the agent exits. If Rex restarts and the agent does not come back, the outline closes after about 20 seconds. To open it only when you press ⌥⌘O, set `always_open` to `false`:

```lua
require("youxia-rex-plugins.rex-agent-dash").setup{ always_open = false }
```

- In a tab with a single terminal, opening the outline requires 80 columns for the conversation. You can also keep one file pane as described below.
- Opening automatically never changes the keyboard focus or the current tab.
- If you press ⌥⌘O or close the outline yourself, it no longer opens automatically in that pane until you press ⌥⌘O again. Reloading Rex's config also resets this.

#### Alongside a file pane

The outline can stay open with one full-height Rex file browser or viewer on either edge of the tab. By default the file pane may occupy up to 20% of the tab and the conversation needs at least 80 columns. If the file pane grows too wide, the window gets too narrow or you add another tiled pane, the outline closes and usage moves to the status line. The outline comes back when the layout fits again.

Both widths are fractions of the whole tab. The outline sits next to the conversation on the side specified by `side`. The initial size comes from `width`. Dragging the divider sets a remembered width for that agent. For example, 30% for files on the left and 15% for the outline on the right leave 55% for the conversation. In your existing `setup` table, use:

```lua
width = 0.15,
with_files = { max_width = 0.30, min_agent_cols = 60 },
```

`max_width` sets the upper limit for the file pane (between 0 and 1, exclusive) without resizing it. `min_agent_cols` sets the minimum number of conversation columns (a positive integer) when a file pane is present. Both fields are optional and can be overridden per agent. Set `with_files = true` for the defaults or `false` to close the outline on every split.

#### On iPhone and iPad

An iPhone shows one pane at a time, so the conversation and the outline are separate pages; switch between them with the icons at the bottom of the screen. The conversation page keeps the usage figures in its status line even while the outline is open.

The outline also opens when you start an agent on the phone, however narrow the screen is. Back on the computer, it closes by itself if the window is too narrow for it. An iPad shows panes side by side, so the outline opens there only when there is enough room, as on a computer.

### Usage figures

The bottom of the outline shows the usage of the conversation, for all four agents.

| Position | Name | Content |
|---|---|---|
| Top line | `workspace` | Name of the working directory |
| Below the divider | `model` | Model, in a gradient that depends on its maker |
| | `provider` | Provider the model is served by, in brackets after the model. Pi only |
| | `effort` | Reasoning effort: one dot for each level the model has, lit up to the current one |
| Line of figures | `input` | ↑ input tokens, not counting those read from the cache |
| | `cache_read` | Tokens read from the cache, in brackets after the input |
| | `cache_left` | How long the cache still lasts, after the tokens read from it, as in `42m`. Once it has expired this becomes a red `cold`: the next prompt has to read the whole conversation again |
| | `cache_hit` | ◎ cache hit rate: the share of all input that was read from the cache |
| | `cache_miss` | ✗ how many times the whole conversation was read again, after the hit rate; not shown when there were none |
| | `output` | ↓ output tokens |
| | `speed` | ↯ average output tokens per second of the current model, including the wait for the first token; replies under 100 tokens are left out |
| Rings, left to right | `context` | Percentage of the context window left, with its size below |
| | `compact` | ⊟ how many times the conversation was compacted, after the size of the context window; not shown when there were none |
| | `five_hour`, `week` | Percentage left of the 5-hour and weekly limits, with the time until they reset below |
| Bottom line | `cost` | ≈ what the tokens would cost at API prices, including subagents in Claude Code and Codex. Subscribers are not charged this. US models are in US dollars and Chinese models in yuan; if you used both, both are shown |
| | `spend` | The thin bars to the right of the cost: the whole conversation from left to right, taller where more was spent, with the color changing from prompt to prompt. With few prompts there is a bar for each request; with many, several prompts share a bar that shows their average |
| | `balance` | Balance or credits left with the provider: in parentheses after the reset time when it belongs to a limit, otherwise on its own line, marked ¤. You need to [connect a source](#connecting-your-own-source) for it |

Each ring has 64 dots and shows the percentage in the center. The color blends at the boundary so the ring has no gaps. At 1%, two dots at the top are lit. At 99%, two remain gray. An unknown value shows `--` inside a gray ring.

Anything still at zero is dimmed. Every line fills the width of the pane: when the model and the effort do not fit together, the effort takes its own line; when the figures are tight the cache hit rate loses its decimal, and in a narrower pane they take two lines. In a very narrow pane, or when there is only one of them, the rings become rows of cells; a short pane drops the bars next to the cost first, and then turns the rings into one line of numbers.

The levels of reasoning effort and the size of the context window come from the model lists and settings that Claude Code, Codex and Pi keep on your machine; models whose levels are not listed are taken to have five. Antigravity has no such list, so its levels are built into the plugin.

When you change the reasoning effort for the current model in Antigravity or Claude Code, the outline and status line update as soon as the agent reports the new level. You can change it without sending another prompt. A reply in progress may still use the previous level. Usage and cost reflect the requests actually made.

When the latest Gemini model ID returned in Antigravity ends in `-control`, `-a`, `-s`, `-ss`, `-h` or `-r`, the suffix appears beside the model name. For example, `gemini-4-neon-control` appears as `Gemini Neon [control]` or `Gemini Neon·control` in a narrow pane. The marker disappears when the next response uses the base model. For each request, the dashboard looks up the full ID first, then falls back to the base model's price.

The size of the context window is the one in effect, not the maximum of the model. Claude Code compacts a conversation when it reaches the auto-compact window, about 400K tokens by default, which you can change for each model with `/autocompact`. The plugin reads these settings in the same order as Claude Code. For Antigravity the size is also the point where it compacts, the same number as in `/context`: 512K for Gemini and 840K for Claude. If you changed it with `AGY_CLI_AUTO_COMPACT_OVERRIDE`, your value shows once the conversation has started.

#### Cache

`cache_left` is shown only where the lifetime is known:

| Model | How long it lasts | Source |
|---|---|---|
| Claude | 1 hour or 5 minutes, then it is gone | The record of each request |
| GPT-5.6 and later | At least 30 minutes. It may still be there afterwards, so there is no `cold`; the time just disappears | OpenAI's documentation |
| Kimi K3, K3.1 Pro | 5 minutes | Moonshot AI's documentation |
| Others | No fixed lifetime is documented, so nothing is shown | |

Every prompt starts the time again. If you know how long another model keeps its cache, add it to `prices`; you do not have to give prices with it:

```lua
prices = { ["some-model*"] = { cache_minutes = 60 } },
```

`cache_miss` works for all four agents: a request counts when it read less than half of what was already there from the cache. That happens when the cache has expired, or when you change the model or some settings midway. Reading again after compacting or going back to an earlier point is expected and does not count.

#### Prices

Prices come from, in order: `prices` in the settings, the official prices Claude Code caches on your machine, and the [prices.json](prices.json) that ships with the plugin. That file lists the public prices of mainstream US and Chinese models and is updated with the plugin; where prices depend on the time of day, as with DeepSeek, each request is priced by when it was made. When a model used in Pi is not in it, the amount in US dollars that Pi calculated is used. A new model without a known price is priced like the previous version in the same series, such as Opus 5.7 like Opus 5.6, and the cost gets a `*`; once its price is known, the whole conversation is calculated again. Models of another series, speed or size are not used for this; if there is still no price, the cost shows `--`. To add or change prices, per million tokens, with `*` as a wildcard in names:

```lua
prices = { ["some-model*"] = { currency = "CNY", input = 2, cache_read = 0.2, cache_write = 2, output = 8 } },
```

#### Where the limits come from

When a limit reaches its reset time, the outline and status line show `--` in place of the percentage and hide the previous period’s credits until new figures arrive. Separate balances and limits without a reset time stay visible.

Codex and custom sources get one early check at reset, shared across panes that use the same quota data. A pending or failed check keeps its normal retry interval. By default, Claude Code and Antigravity wait for the next report.

Codex needs no setup. It writes its limits into the conversation file with every reply, and the plugin reads them there. When that is more than 5 minutes old, the plugin briefly starts a `codex app-server` in the background and lets Codex look up the account itself, the same source as `/status`; it exits a few seconds later. This happens only while an outline is open for Codex or its status line shows the figures, and not at all if both `five_hour` and `week` are hidden.

Claude Code and Antigravity only pass them to programs running inside them. They are there once the plugin has [taken over the status line](#status-line), with nothing else to set up, also with `footer = "keep"`. The cost for Claude Code is then the total that Claude Code keeps itself, the same as `/cost`; otherwise it is added up from the conversation record, which leaves out requests that are not recorded, such as the ones that compact a conversation.

With `footer = false` you can still put the plugin's `quota.py` in `statusLine`. It saves the limits, cost, model and reasoning effort that the agent reports and displays nothing. If you already have a status line command, put it at the end and it keeps working.

```json
"statusLine": { "type": "command", "command": "python3 -I ~/.config/rex/youxia-rex-plugins/rex-agent-dash/quota.py claude ~/.claude/statusline.sh" }
```

For Antigravity this goes into `~/.gemini/antigravity-cli/settings.json`, with `antigravity` instead of `claude` and `"enabled": true` added.

#### Connecting your own source

Pi works with many providers, and people track their usage with different extensions, so you choose where its limits come from: set `quota_command` to a command that prints them. Without it no limits are shown. It works for the other three agents too, where it replaces the sources above.

```lua
agents = {
  pi = { quota_command = "cat ~/.pi/agent/usage/$REX_DASH_PROVIDER.json" },
},
```

The command prints JSON with as many limits as there are, or `[]` if there are none:

```json
{
  "limits": [
    { "minutes": 300, "left": 76, "resets_at": 1798761600 },
    { "minutes": 43200, "used": 35, "resets_at": "2027-01-01T00:00:00Z", "balance": 1300 }
  ],
  "balance": "$5.20"
}
```

- `limits` lists the limits. `minutes` is the length of the period: up to a day counts as `five_hour`, anything longer as `week`. `left` is the percentage left; use `used` instead for the percentage used. `resets_at` is when it resets, as a Unix timestamp or in ISO 8601, and is optional. `label` is a name to show next to it, also optional. `balance` is how many credits or requests are left in this limit, as a number or text, and is optional too.
- The outer `balance` is a balance that belongs to none of the limits, written the same way and optional. Without one you can print just the list that would go into `limits`.

The command can use these environment variables: `REX_DASH_AGENT`, `REX_DASH_PROVIDER`, `REX_DASH_MODEL`, `REX_DASH_CWD` and `REX_DASH_SESSION`, for the agent, provider, model, working directory and session ID; unknown ones are empty. A string is run by `/bin/sh`; you can also give the program and its arguments as a table.

The command runs only while an outline is open or the status line shows the figures, every `quota_every` seconds, 60 by default, and right away when the provider or model changes. Each run may take up to 20 seconds. If it fails, the last result stays and the reason is recorded under `error` in the file starting with `quota-` in `~/.local/state/rex-agent-dash/`.

### Status line

While the outline is not open, the same figures appear below the agent's input box; as soon as the outline opens, that place is empty again. The figures stay in the status line while the outline floats or you are viewing the conversation on an iPhone or iPad.

Each agent starts the status line program itself, so it also works in terminals outside Rex. The program that opens the terminal can adjust it with two environment variables:

| Variable | Effect |
|---|---|
| `AGENT_DASH_MIN_COLS` | Hides the status line while the terminal has fewer columns than this; it returns once the terminal is wide enough |
| `AGENT_DASH_TONE` | Path to a file containing `dark` or `light`, which picks the status line colors; changes apply at once. Without the file, `COLORFGBG` is used |

With [codex-canary](https://github.com/fujingzhai/codex-canary) 0.2 or later installed, the Codex status line also shows pending routing alerts for this conversation, even when the outline is open. Leave Canary’s standalone status line off.

`Earlier alert` means a previous warning still needs acknowledgement. Use `$codex-canary status` for details. Enter `$codex-canary ack` in the same conversation in the CLI or desktop app to dismiss this alert. An escalation or a new incident after recovery will still trigger a warning.

With a Rex terminal wrapper that uses [canary.Click](canary.py), click `[×]` to the right of the alert in the status line with the outline open or closed. This runs the locally installed Canary’s `ack --session` for the current conversation. Terminals without this integration show the command instead.

The plugin takes over when it loads, and new sessions show it; in a Pi session that is already open, run `/reload`. A note at the bottom of the outline says once which agents were changed; it goes away three minutes after you see it and does not come back. `footer` decides how:

| `footer` | Effect |
|---|---|
| `true` (default) | Use the one from rex-agent-dash; your own is no longer shown |
| `"keep"` | Keep your own. In Claude Code and Antigravity it is hidden while the outline is open; in Codex and Pi it is left as it is. Agents where you have none still get the one from rex-agent-dash |
| `false` | Do not take over. If the plugin already has, everything is restored |

Set it for all agents or [for each one](#settings-for-each-agent):

```lua
footer = "keep",
agents = {
  codex = { footer = true },
  pi = { footer = false },
},
```

Some status line scripts do more than display, such as setting the tab title or keeping a log. In Antigravity your script keeps running and only its output is hidden; in Claude Code it no longer runs, so use `"keep"` if you need it.

Each agent is taken over only once. If you later change its status line settings yourself, the plugin does not change them back. A failed attempt is also reported only once, and is retried after that agent's settings change. To take over again, run `python3 ~/.config/rex/youxia-rex-plugins/rex-agent-dash/takeover.py`.

The figures form four groups: model and reasoning effort, tokens and speed, context and limits, cost. A wide pane shows them on one line. When they do not fit, lines break only between groups: first two groups on each line, and in a narrower pane the model gets its own line. The rings become thin lines here, or numbers only with `gauge = "text"`, and there are no bars next to the cost. [What is shown](#what-is-shown), the labels and the colors follow the same settings as the outline.

| | What is changed | Requires |
|---|---|---|
| Claude Code | `CLAUDE_CODE_PLUGIN_DIRS` under `env` in `settings.json` loads a mod that ships with the plugin; `footer = true` also removes `statusLine` | 2.1.333 or later |
| Codex | An MCP server is added to `config.toml`, and `status_line_provider` points to it; `thread-id` is added at the end of `terminal_title`, see [below](#how-a-conversation-is-recognized) | 0.179 or later |
| Antigravity | `statusLine` in `settings.json` | |
| Pi | A link to the plugin in the `extensions` folder | |

Older versions are left alone; after upgrading the agent, reload Rex's config.

#### How a conversation is recognized

To list the prompts, the outline has to know which conversation a pane holds. It first looks at what the agent has registered with Rex for resuming; if there is nothing, the status line program tells it.

Claude Code may assign a new session ID when a conversation moves to the background. When both local transcripts are available and Claude Code explicitly links them as a continuation, the dashboard follows the conversation across both IDs and counts copied prompts and usage only once. Ordinary forks and new conversations after `/clear` stay separate.

Once a conversation is in the background, the pane shows a background task. When you use `/clear` (`/new`) inside the task, or open or start another task from the list, the prompts and usage switch to the conversation in front of you. The title follows Claude Code: a background task keeps its name after `/clear` until you use `/rename`. The outline closes while you are in the task list and returns when you open a task.

Neither works for Codex: it does not register with Rex, and its status line program is started by a background service that all panes share, so it does not know which pane it is in. The takeover therefore makes Codex write the conversation ID into the pane title, where the outline reads it. You will not see the ID: the plugin gives such tabs and panes a name without it, which follows Codex's title and is undone when Codex exits. Names you have set yourself are left alone. In terminals other than Rex, you will see the ID at the end of Codex's title.

If the plugin has not taken over the status line, the outline may be unable to list the prompts:

- Codex, or an empty `terminal_title`: add the setting below to `config.toml` yourself.
- Claude Code: install Rex's hook (Rex Settings → Integrations).
- Pi: use a version after 1.6.1.
- Antigravity: there is no other way than the takeover; `"keep"` lets you keep your own status line.

```toml
[tui]
terminal_title = ["activity", "thread-name", "project-name", "thread-id"]
```

#### Restoring and uninstalling

The settings files are backed up to `~/.local/state/rex-agent-dash/backup/` before they are changed. Restoring only undoes what the plugin changed and leaves everything else as it is now.

- To get your old status line back, set `footer` to `false` and run `rex config reload`.
- To uninstall, first delete the plugin's line from `init.lua` and run `rex config reload`; then run the command below to restore the agents' settings, and only then delete the cloned directory.

```sh
python3 ~/.config/rex/youxia-rex-plugins/rex-agent-dash/takeover.py --restore
```

Tabs in which Codex is still running when you uninstall keep the name the plugin gave them; close or rename them.

### Customizing

All settings go into `setup` and are optional; write only the ones you want to change. If a name or value is wrong, `rex config check` tells you which one.

#### What is shown

`show` can be written in two ways, using the names in the [table above](#usage-figures). `name = false` removes items and keeps the rest:

```lua
show = { workspace = false, speed = false },
```

A list of names shows only those:

```lua
show = { "model", "cost", "five_hour", "week" },
```

`show = false` leaves only the prompts. The order of the items is fixed; when you remove some, the rest fill the space again.

The prompt list has its own switches: `time` for when each prompt was sent, `count` for the position, `arrows` for ▲ ▼, and `lines` for how many lines a prompt may take. With the working directory, the position and ▲ ▼ all off, the top line is dropped too.

#### Used or left

`quota` sets whether the limits show what is left or what is used, and `context` does the same for the context window; the rings and cells follow. Both take `"left"` (the default) or `"used"`. Colors always depend on how much is left.

```lua
quota = "used", context = "used",
```

#### Style, text and colors

- `gauge` is how the context window and the limits are drawn: `"ring"`, `"cells"`, or `"text"` for numbers only.
- `effort` is how the reasoning effort is drawn: `"bar"`, or `"text"` for its name, such as `xhigh`.
- `labels` is the symbol or text next to each item; `""` removes it.
- `names` renames models and providers, as in `names = { ["openai-codex"] = "Codex" }`; write the left side as the outline shows it.
- `colors` holds one set for dark themes and one for light themes, chosen by the current theme. Colors inside `dark` or `light` change that set only; written directly, they change both. `dim` is for secondary text, `track` for the divider and the empty part of a ring. The ones starting with `model_` are the gradients of the model names, one for each maker: list the colors in order, or give just one for a plain color. `model_other` is for makers without their own.
- `levels` is where the colors change.

Teal, green, yellow, orange and red run from good to bad and mean the same everywhere; red is kept for things that need attention. Reasoning effort is neither good nor bad, so it has its own set of cool colors. The default levels:

| | Red | Orange | Yellow | Green | Teal |
|---|---|---|---|---|---|
| Context and limits left | under 10% | from 10% | from 25% | from 50% | |
| Cache hit rate | under 60% | from 60% | from 80% | from 90% | from 97% |
| Cost | from $20 | from $10 | from $5 | under $5 | |
| Output speed | | under 15 t/s | from 15 | from 30 | from 80 |

Amounts in yuan are divided by 7 before these levels apply; the number shown is the original.

#### Settings for each agent

All four agents are on by default. Their names are `claude`, `codex`, `antigravity` and `pi`. List only the exceptions in `agents`: `false` turns the plugin off for that agent; a table changes some settings for it and keeps the rest.

```lua
require("youxia-rex-plugins.rex-agent-dash").setup{
  quota = "used",
  agents = {
    antigravity = false,
    pi = { always_open = false, show = { workspace = false } },
    codex = { show = { cost = false }, gauge = "cells" },
  },
}
```

Here Antigravity is left alone; Pi opens the outline only when you press ⌥⌘O and does not show the working directory; Codex hides the cost and draws the limits as cells; everything else is the default, with limits shown as used.

Every setting can be set for each agent except `key`, `prev`, `next`, `first`, `bottom`, `float`, `single_click`, `prices` and `python`.

#### All settings and their defaults

```lua
require("youxia-rex-plugins.rex-agent-dash").setup{
  -- Shortcuts. Set a key to false to disable its binding. Actions are agent_dash, agent_dash_prev, agent_dash_next, agent_dash_first and agent_dash_bottom
  key = "alt+cmd+o",
  prev = "alt+up",
  next = "alt+down",
  first = "alt+left",
  bottom = "alt+right",

  -- Outline
  with_files = { max_width = 0.20, min_agent_cols = 80 },  -- file width limit and minimum conversation columns
  always_open = true,      -- open when an agent starts, see "Always open"
  footer = true,           -- take over the agent's status line; "keep" keeps your own, false opts out, see "Status line"
  side = "right",          -- outline position, "left" or "right"
  width = 0.2,             -- share of the tab's width, 0.05 to 0.6; once you drag the divider, that width wins
  float = 38,              -- width when floating, 20 to 200 columns
  lines = 2,               -- most lines per prompt, 1 to 9
  time = true,             -- when each prompt was sent
  count = true,            -- current position and total
  arrows = true,           -- ▲ ▼
  single_click = true,     -- one click to jump, see "Single click and the Accessibility permission"

  -- What is shown
  show = {
    workspace = true,
    model = true, provider = true, effort = true,
    input = true, cache_read = true, cache_left = true, cache_hit = true, cache_miss = true,
    output = true, speed = true,
    context = true, compact = true, five_hour = true, week = true,
    cost = true, spend = true, balance = true,
  },
  quota = "left",          -- limits show what is left; "used" shows what is used
  context = "left",        -- context shows what is left; "used" shows what is used
  quota_command = false,   -- command that prints the limits, see "Connecting your own source"
  quota_every = 60,        -- seconds between runs, at least 30
  gauge = "ring",          -- draw context and limits as rings; "cells" or "text"
  effort = "bar",          -- draw reasoning effort as a bar; "text" writes its name

  names = {},              -- names for models and providers

  -- Symbol or text next to each item
  labels = {
    input = "↑", cache_read = "", cache_left = "", cache_hit = "◎", cache_miss = "✗",
    output = "↓", speed = "↯",
    context = "", compact = "⊟", five_hour = "", week = "",
    cost = "≈", balance = "¤",
  },

  -- Where the colors change, in ascending order
  levels = {
    quota = { 10, 25, 50 },            -- percent left
    context = { 10, 25, 50 },          -- percent left
    cache_hit = { 60, 80, 90, 97 },    -- percent
    speed = { 15, 30, 80 },            -- tokens per second
    cost = { 5, 10, 20 },              -- US dollars
  },

  -- Colors for dark and light themes
  colors = {
    dark = {
      red = "#f0686a", orange = "#f08f47", yellow = "#ebd060", green = "#84d17c", teal = "#5ed0c7",
      dim = "#7d8494", track = "#454b57",
      effort_low = "#7d8494", effort_medium = "#8f9cb3", effort_high = "#75aef5", effort_xhigh = "#a791fa", effort_max = "#e377ce",
      model_claude = { "#ffb48a", "#f07f8f" }, model_gpt = { "#7be0c3", "#74a8ff" },
      model_gemini = { "#6ea8ff", "#b48cff", "#ff8fb0" }, model_grok = { "#f2f4f8", "#8f9ab0" },
      model_deepseek = { "#7289ff", "#8fdcff" }, model_kimi = { "#eef2ff", "#4f9fff" },
      model_glm = { "#4fa3ff", "#8f86ff" }, model_qwen = { "#8583ff", "#d58cff" },
      model_minimax = { "#ff5fa2", "#ff9360" }, model_doubao = { "#7f8fff", "#c08fff", "#5fe3c8" },
      model_hunyuan = { "#4a90ff", "#45dcff" }, model_step = { "#5b9dff", "#8af0c8" },
      model_mimo = { "#ff8a3d", "#ffd28a" }, model_ernie = { "#5f95ff", "#ff7f8c" },
      model_other = { "#8fb4ff", "#6fd6ef" },
    },
    light = {
      red = "#be222a", orange = "#c65e0b", yellow = "#94780a", green = "#36822f", teal = "#0b7f7f",
      dim = "#8a8a85", track = "#d6d4cb",
      effort_low = "#8a8a85", effort_medium = "#707b8d", effort_high = "#2a6ac0", effort_xhigh = "#6b40c9", effort_max = "#b72494",
      model_claude = { "#c8501e", "#b0305a" }, model_gpt = { "#0b7a62", "#2356c4" },
      model_gemini = { "#1f5fd0", "#7a3fd0", "#c22f6e" }, model_grok = { "#1f2530", "#6b7587" },
      model_deepseek = { "#3350e0", "#0f82b8" }, model_kimi = { "#22283c", "#0f6fe0" },
      model_glm = { "#1a6fd8", "#504af4" }, model_qwen = { "#3a3fe0", "#9a35d0" },
      model_minimax = { "#cc1470", "#cf4a1c" }, model_doubao = { "#1e37fc", "#8a45e8", "#0b8570" },
      model_hunyuan = { "#0055e9", "#0082b0" }, model_step = { "#1f62d8", "#128560" },
      model_mimo = { "#d15400", "#a06c00" }, model_ernie = { "#0a51c3", "#c4303f" },
      model_other = { "#2f55c8", "#0b7f9c" },
    },
  },

  prices = {},             -- add or override prices and cache lifetimes
  agents = {},             -- settings for each agent
  python = "python3",      -- Python used to read conversation files
}
```

Once you drag the divider, the width is kept for each agent in `~/.local/state/rex-agent-dash/width-<agent>`; delete the file to go back to `width`. A plain `width` file there is the shared record of older versions: agents you have not resized yet still use it, and you can delete it too.

⌥↑ and ⌥↓ act only in agent panes; other panes receive the keys as usual. They are also left to the agent when it needs them itself: ⌥↑ in Codex and Pi when messages are queued, both keys in Pi while you reorder models in `/scoped-models`, in Claude Code when the `/diff` panel has more files than fit, and in Claude Code's session list.

### Single click and the Accessibility permission

Rex swallows the click that moves focus to another pane, so jumping would normally take two clicks. To make one enough, the plugin repeats the left click at the pointer once the outline has focus. It does so only right after a click inside the outline's text area, and never during a drag.

This requires Rex to have the Accessibility permission (System Settings → Privacy & Security → Accessibility). Without it everything still works, but takes two clicks. Set `single_click` to `false` to turn this off.

### What it reads and writes

- **Conversation files**: prompts, their times and the usage come from the files each agent keeps on your machine; model names, reasoning levels, the default model, the size of the context window and Claude prices come from their settings and caches. Conversation files are only read.
- **The agent pane**: it reads the screen text and the pane title, and looks up the resume command Rex has stored to tell which conversation it is. To jump, it sends scroll wheel events and reads the screen until the prompt appears. Anything you type while the outline has focus is passed on to the conversation.
- **Pane layout**: Rex's Autobalance Splits would resize the new split to half, but it leaves a zoomed tab alone. So the tab is zoomed while the outline opens and restored about 0.2 seconds later. Your Rex settings are not touched.
- **Rex events**: it listens for changes in the agent's status, title and resume command to update the outline promptly. With `always_open` on, it also listens for panes opening, closing and resizing, to decide when to open and close.
- **Names of tabs and panes**: those whose title carries a Codex conversation ID get a name without it, see [How a conversation is recognized](#how-a-conversation-is-recognized).
- **A pane you do not see**: when you use a jump shortcut with no outline open, an outline that is not placed in any window is created in the background to do the jump. It closes after 5 minutes without another press.
- **Disk**: it writes only to `~/.local/state/rex-agent-dash/`: the remembered widths, the names given to tabs and panes, which conversation each pane holds, the latest limits, the calculated usage (removed after a month without changes), the total cost of each Claude Code conversation (removed after half a year without changes), the settings and state that the status line reads, and backups of the agents' settings from before the takeover.
- **Agent settings**: they are changed only to take over the status line, see [Status line](#status-line) for what changes, and not at all with `footer = false`. After that, a Python process or command in each conversation takes care of the status line and ends with the agent.
- **Your command**: it runs only if you set `quota_command`; the plugin runs no other outside scripts.

### Limitations

- After a conversation is compacted, prompts the agent has cleared from its screen stay in the outline but cannot be reached; a note at the bottom says so.
- The conversation cannot be scrolled while the agent has a dialog open; a note at the bottom says so.
- If the outline's pane says “Preview unavailable” on an iPhone or iPad, update Rex to the latest version first: older versions cannot draw plugin panes.
- When you connect from another computer, it takes two clicks to jump: the plugin can only add the extra click on the computer it runs on.
- Codex loads long resumed conversations in parts, so jumping to a very early prompt takes a few seconds.
- The cost is an estimate based on public prices and will differ from a bill. For Claude Code, if you have neither taken over the status line nor set up `quota.py`, requests that are not in the conversation record, such as compacting and web search, are missing; the same goes when you set your own prices for Claude models or mix in models from other companies.
- Codex usage on other devices or in other tools can take up to about 6 minutes to show up.
- After Pi compacts a conversation, the context left is shown again only after the next reply.
- In Claude Code, a `statusLine` command takes up a row in fullscreen even when it prints nothing, so if you keep your own with `"keep"`, that row is empty while the outline is open.
- Codex updates its status line once a second, so it can take up to a second to follow when the outline opens or closes.
- The Codex status line uses up to three rows, leaving one for shortcuts. In narrow panes the bars shrink and gaps tighten. When space runs out, only the numbers are shown for the gauges. With a shared daemon or no terminal width, the plugin uses the conversation ID in the title to look up the pane width in Rex. If several panes show the same conversation, the narrowest wins. If neither source provides a width, the plugin lays out the figures for 39 columns and lets Codex combine rows where they fit.
- Until the first reply, the model, reasoning effort and context size of Codex come from the settings file. Command-line overrides show up once the conversation starts. Antigravity, Claude Code and Pi report their current model and effort through the status line. The plugin falls back to settings until it gets a report.
- If you change the auto-compact window with `--autocompact` or an environment variable in your shell when starting Claude Code, the plugin cannot see it and goes by the settings files.
- Jumping and usage figures may become inaccurate after an agent or Rex changes its interface. Rex's plugin API is still experimental.

### Development

The tests do not need Rex. Run `python3 scripts/check.py` in the repository root, or any single file in `tests/`.

### License

[MIT](LICENSE)

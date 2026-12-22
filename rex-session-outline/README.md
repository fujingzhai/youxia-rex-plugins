# rex-session-outline

Rex 终端的对话大纲。按快捷键浮出一张列表，列出各窗格里 Claude Code、Codex、Antigravity、Pi 对话中的提问；选中一条，就切到那个窗格并滚到原处。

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

## 按键

| 按键 | 作用 |
| --- | --- |
| ⌥⌘O | 打开；已打开时收起 |
| ↑ ↓ 或 k j | 上一条、下一条 |
| PgUp PgDn | 移动十条 |
| Home End | 第一条、最后一条 |
| Tab、⇧Tab | 下一个、上一个窗格的提问 |
| ↵ 或单击 | 跳到原处 |
| / | 筛选 |
| r | 重新读取 |
| Esc | 清除筛选；没有筛选时收起 |

`▸` 标出打开列表时所在窗格正显示的提问，底部几行是选中提问的全文。

## 设置

| 名称 | 默认值 | 说明 |
| --- | --- | --- |
| `key` | `"alt+cmd+o"` | 快捷键；`false` 表示不绑定，可另行绑定动作 `session_outline` |
| `bounds` | `{ 0.15, 0.1, 0.7, 0.8 }` | 浮层的左、上、宽、高，按窗口比例 |
| `python` | `"python3"` | 读取会话记录所用的 Python |

## 工作方式

- 窗格里是哪场对话，取自 Rex 保存的续接命令（`program_resume_records`）。提问取自各家自己的会话记录，只读不写。
- 四家都是全屏界面，对话不在 Rex 的回滚区里。跳转时向目标窗格发送滚轮事件，边滚边读屏幕，直到看见那条提问。

## 限制

- 没有续接命令的窗格不会列出，例如还没发过消息的新对话。
- 只列当前 Rex 后台里的窗格，不含其他主机。
- 压缩后被界面清掉的提问仍在列表里，但跳不过去，底部会说明。
- 目标窗格开着对话框时滚不动，底部会说明。
- Codex 恢复的长对话分段载入，跳到很早的提问需要几秒。

## 测试

```sh
lua tests/seek_test.lua
python3 tests/collect_test.py
```

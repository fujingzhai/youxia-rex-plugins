-- 用假的 Rex 测按键归谁管：四个方向键和打开大纲。luajit tests/keys_test.lua
local root = arg[0]:match("^(.*)/tests/") or "."
local NAME = "rex-agent-dash"
local fails, count = 0, 0
local function check(name, ok, info)
  count = count + 1
  if not ok then fails = fails + 1; print("失败 " .. name .. "  " .. tostring(info or "")) end
end

local function world(options)
  for _, name in ipairs{ "status", "agents", "names", "width", "dock", "seek" } do
    package.loaded[NAME .. "." .. name] = nil
    package.preload[NAME .. "." .. name] = function() return assert(loadfile(root .. "/" .. name .. ".lua"))(NAME .. "." .. name) end
  end
  package.loaded[NAME .. ".width"] = { load = function() end }
  package.loaded[NAME .. ".store"] = { write = function(name, data) if name == "settings.json" then told = data end end }
  local W = { panes = { a = "claude-code", b = "codex", c = "pi", d = "antigravity", sh = false }, screen = {}, outlines = {}, made = 0, calls = {}, passed = {}, ids = 0 }
  local actions = {}
  W.bindings, W.info, W.asked = {}, {}, {}
  local function made(o) W.ids = W.ids + 1; local id = "o" .. W.ids; W.outlines[id] = o; return id end
  rex = {
    json = { encode = function(x) return x end },
    plugin = function(p) W.settings = p.settings end,
    action = function(a) actions[a.name] = a.run end,
    bind = function(key, action) W.bindings[key] = action end,
    sleep = function(seconds) W.nap = seconds end,
    layout = { block = function(t) return t end },
    call = function(name, args) if name == "block.close" then W.outlines[args.block_id] = nil end return {} end,
    block = { call = function(creator, name, args)
      local o = W.outlines[args.block_id]
      if creator == "com.youxia.agent-dash" or creator == "com.youxia.outline" then
        check("按窗格所在版本调用方法", creator == (o and o.legacy and "com.youxia.outline" or "com.youxia.agent-dash"))
        if not o then return nil, "没有了" end
        if name == "about" then return { from = o.from, who = W.kind } end
        W.calls[#W.calls + 1] = name .. " " .. o.from .. (o.hidden and " 隐形" or "")
        return {}
      end
      W.asked[args.block_id] = true
      local app = W.panes[args.block_id]
      if app == nil then return nil, "没有这个窗格" end
      if name == "program_status" then return { records = app and { { app = app, owner = { pid = 5 } } } or {} }
      elseif name == "process" then return { foreground = { pid = 5 } }
      elseif name == "format" then return { content = W.screen[args.block_id] or "" }
      elseif name == "size" then return { columns = 200, rows = 50 }
      elseif name == "title" then return { title = "标题" }
      elseif name == "input" then W.passed[#W.passed + 1] = args.block_id .. " " .. args.parts[1].key end
      return {}
    end },
    session = {
      focus_block = function() end, zoom_block = function() end,
      view = function()
        local blocks = {}
        for id in pairs(W.panes) do
          local info = W.info[id] or {}
          blocks[#blocks + 1] = { block_id = id, flavor = info.flavor or "com.superlogical.terminal.shell", host = info.host }
        end
        for id, o in pairs(W.outlines) do if not o.hidden then blocks[#blocks + 1] = { block_id = id, flavor = o.legacy and "com.youxia.outline.list" or "com.youxia.agent-dash.list" } end end
        return { windows = { { window_id = "w", layers = { { kind = "tiled", blocks = blocks, layout = W.layout } } } } }
      end,
      new_block = function(a)
        check("后台用新类型", a.flavor == "com.youxia.agent-dash.list")
        W.made = W.made + 1
        if W.during then local f = W.during; W.during = nil; f() end
        return { block_id = made(a.options) }
      end,
      new_split = function(a) W.split = a; made(a.layout.options); return {} end,
      new_layer = function(a) W.bounds = a.bounds; made(a.layout.options); return {} end,
    },
  }
  assert(loadfile(root .. "/init.lua"))(NAME).setup(options)
  function W.press(name, block) W.calls, W.passed = {}, {}; actions["agent_dash" .. name]({ session_id = "s", block_id = block }) end
  function W.key(key, block, action) return W.bindings[key]({ session_id = "s", block_id = block }, { action = action }) end
  function W.got() return table.concat(W.calls, ",") .. "|" .. table.concat(W.passed, ",") end
  W.made_outline = made
  return W
end

local W = world{ agents = { antigravity = false } }
W.press("_prev", "a")
check("分着栏、没开大纲也能跳", W.got() == "prev a 隐形|", W.got())
W.press("_next", "a")
check("接着用同一个", W.got() == "next a 隐形|" and W.made == 1, W.got() .. W.made)
W.press("_next", "b")
check("另一个窗格另起一个", W.got() == "next b 隐形|" and W.made == 2, W.got() .. W.made)
W.outlines = {}
W.press("_prev", "a")
check("闲置关掉以后重新起", W.got() == "prev a 隐形|" and W.made == 3, W.got() .. W.made)
W.press("_prev", "sh")
check("普通窗格原样放行", W.got() == "|sh alt+up", W.got())
check("普通终端由 Rex 原样分发", W.key("alt+up", "sh") == false and W.got() == "|sh alt+up")
W.press("_next", "d")
check("关掉的 agent 原样放行", W.got() == "|d alt+down", W.got())
W.press("", "d")
check("关掉的 agent 不开大纲", next(W.outlines) ~= nil and W.bounds == nil)
check("自定义模式使用具名动作", world{ prev = "nav/k" }.bindings["nav/k"] == "agent_dash_prev")

W = world{}
check("首尾共用后台大纲", W.key("alt+left", "b") and W.key("alt+right", "b") and W.made == 1 and W.got() == "first b 隐形,bottom b 隐形|", W.got())
check("长按不反复跳转", W.key("alt+left", "b", "repeat") and #W.calls == 2)
check("普通终端保留左右键", not W.key("alt+left", "sh") and not W.key("alt+right", "sh", "repeat"))
W = world{ first = "ctrl+alt+left", bottom = false }
check("首尾分别改键或关闭", not W.bindings["alt+left"] and not W.bindings["alt+right"] and W.key("ctrl+alt+left", "a"))
W.press("_bottom", "a")
check("关闭绑定仍可用命令", W.got() == "bottom a 隐形|", W.got())
check("首尾只允许快捷键或 false", not pcall(world, { first = 1 }) and not pcall(world, { bottom = true }))
for _, legacy in ipairs{ true, false } do
  W = world{}
  local id = W.made_outline{ from = "a", legacy = legacy }
  check("从对话和侧栏跳转", W.key("alt+left", "a") and W.key("alt+right", id) and W.got() == "first a,bottom a|", W.got())
  check("不同对话用自己的后台大纲", W.key("alt+left", "b") and W.calls[3] == "first b 隐形")
  W.press("", "a")
  check("收起新旧大纲", not W.outlines[id])
end

W = world{}
W.during = function() W.press("_prev", "a") end      -- 第一下还没起好，第二下又来了
W.press("_prev", "a")
check("连按不会起两个", W.made == 1, W.made)

W = world{}
local o = W.made_outline{ from = "a" }
W.info.b = { host = "host:other" }
W.info.c = { flavor = "com.superlogical.fs.browser" }
W.info.d = { flavor = "com.superlogical.viewer.file" }
for _, id in ipairs{ "b", "c", "d" } do
  W.press("", id)
  check("不动已有大纲 " .. id, W.outlines[o] and not W.bounds)
  check("跨主机和文件块保留按键 " .. id, W.key("alt+up", id) == false and W.key("alt+down", id) == false)
  check("跨主机和文件块保留左右键 " .. id, not W.key("alt+left", id) and not W.key("alt+right", id))
  check("不查该窗格的本机会话 " .. id, not W.asked[id] and not next(W.calls) and not next(W.passed) and W.made == 0)
end
check("大纲和本机终端响应按键", W.key("alt+up", o) and W.key("alt+down", "a") and W.got() == "prev a,next a|", W.got())
W.info = {}
W.press("_prev", "a"); check("开着大纲就用它", W.got() == "prev a|" and W.made == 0, W.got())
W.press("_prev", o); check("焦点在大纲上", W.got() == "prev a|", W.got())
W.press("_prev", "b"); check("大纲对着别的窗格", W.got() == "prev b 隐形|", W.got())

W = world{}
W.screen.b = "  ↳ 继续\n    ⌥ + ↑ edit last queued message\n\n› \n"
W.press("_prev", "b"); check("Codex 有排队的消息就放行", W.got() == "|b alt+up", W.got())
W.press("_next", "b"); check("往下不受影响", W.got() == "next b 隐形|", W.got())
W.screen.c = "  Enter toggle · Alt+Up/Alt+Down reorder · Ctrl+S save\n───\n"
W.press("_prev", "c"); check("Pi 排模型顺序时 ⌥↑ 放行", W.got() == "|c alt+up", W.got())
W.press("_next", "c"); check("Pi 排模型顺序时 ⌥↓ 放行", W.got() == "|c alt+down", W.got())

W = world{}
W.screen.a = (" "):rep(90) .. "│                         ✕ \n" .. (" "):rep(90) .. "│↓ 42 more below (opt+↓ to  \n❯ \n"
W.press("_prev", "a"); check("Claude 的 diff 面板要翻时 ⌥↑ 放行", W.got() == "|a alt+up", W.got())
W.press("_next", "a"); check("Claude 的 diff 面板要翻时 ⌥↓ 放行", W.got() == "|a alt+down", W.got())
W.screen.a = "❯ \n"
W.press("_next", "a"); check("面板关了照常跳", W.got() == "next a 隐形|", W.got())
W = world{}      -- Claude 的会话列表里不报状态，旁边的大纲知道那是谁
W.panes.a, W.kind = false, "claude"
W.made_outline{ from = "a" }
W.screen.a = "───\n❯ describe a task for a new session\n───\n"
W.press("_next", "a"); check("会话列表里放行", W.got() == "|a alt+down", W.got())

W = world{}
W.press("", "a"); check("浮出的宽度", math.abs(W.bounds[3] - 38 / 200) < 1e-9, W.bounds[3])
W = world{ float = 50 }
W.press("", "a"); check("浮出的宽度可以改", math.abs(W.bounds[3] - 50 / 200) < 1e-9, W.bounds[3])
-- 一格时按键打开，分栏比例是左边所占的部分。各家可覆盖通用设置。
local function split(options, id, side, ratio)
  local w = world(options)
  w.panes, w.layout = { [id] = w.panes[id] }, { block_id = id, rect = { 0, 0, 1, 1 } }
  w.press("", id)
  local a = w.split
  check("手动打开 " .. id .. " " .. side, a and a.side == side and math.abs(a.ratio - ratio) < 1e-9)
  check("分栏用新类型", a and a.layout.flavor == "com.youxia.agent-dash.list")
  check("分栏保留焦点和来源", a and a.focus == false and a.anchor_id == id and a.layout.options.from == id)
  check("用内置定时等待还原分栏", w.nap == 0.15)
  w.press("", id)
  check("再按一次能收起", next(w.outlines) == nil)
end
split({}, "a", "after", 0.8)
split({ side = "left", width = 0.27, always_open = false }, "b", "before", 0.27)
split({ side = "left", agents = { codex = { side = "right", width = 0.31 } } }, "b", "after", 0.69)
split({ agents = { claude = { side = "left" } } }, "a", "before", 0.2)
split({ side = "left" }, "sh", "before", 0.2)
W = world{ side = "left" }
W.press("", "b")
check("左侧设置不改变浮出位置", not W.split and W.bounds[1] == (1 - 38 / 200) / 2)
check("拒绝错误方向", not pcall(world, { side = "top" }))
check("拒绝单独配置的错误方向", not pcall(world, { agents = { codex = { side = false } } }))
check("全都不常驻就不载入常驻", world{ always_open = false }.settings.always_open == false)
check("有一家常驻就载入", world{ always_open = false, agents = { pi = { always_open = true } } }.settings.always_open == true)

print(count .. " 项，失败 " .. fails)
os.exit(fails == 0)

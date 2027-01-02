-- 用假的 Rex 测常驻：随机开关 agent、分栏、收起、改窗口大小，停手后每个标签都要符合约定。
-- luajit tests/always_test.lua [起始种子] [场数]
local root = arg[0]:match("^(.*)/tests/") or "."
local first, runs = tonumber(arg[1]) or 1, tonumber(arg[2]) or 300
local OUTLINE, SHELL = "com.youxia.agent-dash.list", "com.superlogical.terminal.shell"
local fails, count, shown = 0, 0, {}
local WIDE, KIND = { claude = 0.4, codex = 0.25, pi = 0.15 }, { ["claude-code"] = "claude", codex = "codex", antigravity = "antigravity", pi = "pi" }
local restored = 0      -- 重启后接回 agent、大纲该留着的有几次
local docked, handed, folded = 0, 0, 0      -- 开过几次、在手机上开过几次、回到电脑后收起几次
local unpack = table.unpack or unpack
local function check(name, ok, info)      -- 同一类失败只列三个
  count = count + 1
  if ok then return end
  fails = fails + 1
  shown[name] = (shown[name] or 0) + 1
  if shown[name] <= 3 then print("失败 " .. name .. "  " .. tostring(info or "")) end
end

local function world(seed)
  math.randomseed(seed)
  local R = math.random
  local W = { now = 0, tasks = {}, on = {}, windows = {}, ids = 0, moved = 0, evened = 0, opens = 0, calls = 0, seed = seed }
  local function id(kind) W.ids = W.ids + 1; return kind .. W.ids end
  local function spawn(at, f, ...) W.tasks[#W.tasks + 1] = { at = at, co = coroutine.create(f), args = { ... } } end
  function W.emit(name, e)
    for _, f in ipairs(W.on[name] or {}) do spawn(W.now + R() * 0.02, f, { session_id = "s", block_id = e.block_id }, e) end
  end
  function W.changed() W.emit("session_view_changed", {}) end
  function W.pass(seconds)
    local limit = W.now + seconds
    while true do
      local k
      for i, t in ipairs(W.tasks) do if t.at <= limit and (not k or t.at < W.tasks[k].at) then k = i end end
      if not k then break end
      local t = table.remove(W.tasks, k)
      W.now = math.max(W.now, t.at)
      local ok, wait = coroutine.resume(t.co, unpack(t.args or {}))
      t.args = nil
      check("报错", ok, seed .. " " .. tostring(wait))
      if ok and coroutine.status(t.co) ~= "dead" then t.at = W.now + (wait or 0); W.tasks[#W.tasks + 1] = t end
    end
    W.now = limit
  end

  function W.find(block)
    for _, w in ipairs(W.windows) do
      for i, b in ipairs(w.blocks) do if b.id == block then return w, b, i end end
    end
  end
  function W.outline(w) for _, b in ipairs(w.blocks) do if b.outline then return b end end end
  function W.panes(w)
    local n, pane = 0, nil
    for _, b in ipairs(w.blocks) do if not b.outline and not b.float then n, pane = n + 1, b end end
    return n, pane
  end
  local function sized(b) W.emit("terminal.size_changed", { block_id = b.id }) end
  function W.columns(w) return math.floor(w.cols * (W.outline(w) and 1 - W.outline(w).share or 1) / math.max(1, (W.panes(w)))) end
  function W.window()
    local w = { id = id("w"), cols = ({ 80, 95, 159, 220 })[R(4)], blocks = {} }
    w.blocks[1] = { id = id("b") }
    w.focus = w.blocks[1].id
    W.windows[#W.windows + 1] = w
    W.active = W.active or w.id
    W.changed()
    return w
  end
  function W.settle(w)      -- 大纲窗格自己的行为：旁边不止一个窗格，或对话没了，就收起
    local outlines = 0
    for _, b in ipairs(w.blocks) do if b.outline then outlines = outlines + 1 end end
    for _, o in ipairs(w.blocks) do
      if o.outline and (W.panes(w) + outlines > 2 or W.find(o.from) ~= w) then
        spawn(W.now + 0.02, function() if W.find(o.id) then W.always.leaving(o.id); W.close(o.id) end end)
      end
    end
  end
  function W.close(block)
    local w, b, i = W.find(block)
    if not w then return end
    if W.trace then print(("%.2f"):format(W.now), "关", block, w.id) end
    table.remove(w.blocks, i)
    if #w.blocks == 0 then
      for k, x in ipairs(W.windows) do if x == w then table.remove(W.windows, k) end end
      if W.active == w.id then W.active = W.windows[1] and W.windows[1].id end
    elseif w.focus == block then w.focus = w.blocks[1].id end
    if w.zoom == block then w.zoom = nil end
    if b.phoned then folded = folded + 1 end
    W.emit("block_closed", { block_id = block })
    W.changed()
    W.settle(w)
    for _, x in ipairs(w.blocks) do if not x.outline then sized(x) end end
  end
  function W.split(w, new)
    if not new.outline then w.parted = W.now end
    table.insert(w.blocks, new)
    if W.trace then print(("%.2f"):format(W.now), "开", new.id, w.id) end
    if not w.zoom then W.evened = W.evened + 1 end
    W.changed()
    W.settle(w)
    for _, x in ipairs(w.blocks) do if not x.outline then sized(x) end end
  end
  function W.dock(w, from, share, auto)
    local o = { id = id("o"), outline = true, from = from, share = share, auto = auto }
    local _, pane = W.panes(w)
    o.met = pane and pane.agent      -- 窗格里有过 agent，大纲自己记着
    if auto and pane and pane.agent and pane.pid == pane.told and pane.sized == "手机" and pane.ios then
      handed = handed + 1
      check("手机上宽度不是这家的", math.abs(share - (seed % 5 == 0 and WIDE[KIND[pane.app]] or 0.2)) < 0.001, seed .. " " .. share)
      o.phoned = true
    elseif auto and pane and pane.agent and pane.pid == pane.told and w.cols == pane.sized then      -- 问完以后没有再变过
      docked = docked + 1
      local want = seed % 5 == 0 and WIDE[KIND[pane.app]] or 0.2
      check("宽度不是这家的", math.abs(share - math.max(math.min(want, 0.2), math.min(want, 1 - 80 / w.cols))) < 0.02, seed .. " " .. pane.app .. " " .. share)
    end
    w.newest = o
    W.always.opened(o.id, from, auto, auto)      -- 即窗格的 create
    W.split(w, o)
  end
  -- Rex 重启：插件从头载入，什么都不记得；窗格和大纲原样恢复，agent 有的过几秒接回来，有的只剩 shell
  function W.restart()
    local back = {}
    W.tasks, W.on = {}, {}
    package.loaded["rex-agent-dash.always"] = nil
    W.always = require("rex-agent-dash.always")
    for _, w in ipairs(W.windows) do
      local n, pane = W.panes(w)
      local o = W.outline(w)
      for _, b in ipairs(w.blocks) do
        if b.hidden then b.hidden = "不论" end
        if b.agent then
          local app = b.app
          b.agent, b.app, b.child = nil, nil, nil
          if R(2) == 1 then
            if o and n == 1 and not pane.ios and not o.phoned then back[#back + 1] = { w = w, o = o, cols = w.cols } end
            spawn(W.now + 1 + R() * 9, function()
              W.ids = W.ids + 1
              b.agent, b.app, b.pid = true, app, 100 + W.ids
              W.emit("terminal.process_changed", { block_id = b.id })
              W.emit("terminal.program_status_changed", { block_id = b.id })
            end)
          end
        end
      end
      if o then o.home = true end      -- 是不是在手机上打开的，重启后就不知道了
      if o then spawn(W.now + R(), function() W.always.opened(o.id, o.from, o.auto, o.auto or o.met) end) end
    end
    spawn(W.now + R(), function() W.always.start() end)
    W.pass(40)
    for _, x in ipairs(back) do
      restored = restored + 1
      check("接回对话时大纲收了又开", W.outline(x.w) == x.o, seed .. " " .. x.w.id)
    end
  end

  local function api(f) return function(...) W.calls = W.calls + 1; if R(4) == 1 then coroutine.yield(R() * 0.05) end; return f(...) end end
  local terminal = {
    title = function() return { title = "标题" } end,
    size = function(w, b)
      b.sized = b.ios and "手机" or w.cols
      -- 换手后，那边报来自己的大小之前，还是上一家的
      return { columns = b.applied or W.columns(w), rows = 40, owner = b.ios and "手机" or "电脑",
        desired = { { client_id = "手机", columns = b.ios and 48 or nil }, not b.late and { client_id = "电脑", columns = W.columns(w) } or nil } }
    end,
    program_status = function(_, b)
      b.told = b.pid
      return { records = b.app and { { app = b.app, effective_app = b.app, owner = { pid = b.pid } } } or {} }
    end,
    process = function(_, b)
      if b.agent and b.child then return { foreground = { pid = 1 }, ancestors = { { pid = b.pid } } } end
      return { foreground = { pid = b.agent and b.pid or 1 } }
    end,
  }
  rex = {
    settings = { module = "rex-agent-dash", always_open = true },      -- agents 见下
    time = { monotonic = function() return W.now end },
    sleep = function(s) coroutine.yield(s) end,
    after = function(s, f) spawn(W.now + s, f) end,
    on = function(name, f) W.on[name] = W.on[name] or {}; table.insert(W.on[name], f) end,
    layout = { block = function(t) return t end },
    call = api(function(name, args)
      if name == "client.list" then return { clients = { { client_id = "电脑", info = { platform = "macos" } }, { client_id = "手机", info = { platform = "ios" } } } } end
      if name == "session.list" then return { sessions = { { session_id = "s" } } } end
      if name == "block.close" then
        local w, o = W.find(args.block_id)
        local n, pane = 0, nil
        if w then n, pane = W.panes(w) end
        if n == 1 and o.phoned and pane.agent and not W.off[pane.app] and not pane.ios and W.columns(w) >= 80 and W.now - (w.resized or -9) > 0.5 then W.blinked = true end
        W.close(args.block_id)
      end
      return {}
    end),
    block = { call = api(function(_, name, args)
      local w, b = W.find(args.block_id)
      if not w or b.outline then return nil, "没有这个窗格" end
      return terminal[name](w, b)
    end) },
    session = {
      view = api(function()
        local v = { active_window_id = W.active, windows = {} }
        for i, w in ipairs(W.windows) do
          local tiled, layers = {}, {}
          for _, b in ipairs(w.blocks) do
            local t = { block_id = b.id, host = b.host, flavor = b.outline and OUTLINE or b.flavor or SHELL }
            if b.float then layers[#layers + 1] = { kind = "floating", blocks = { t } } else tiled[#tiled + 1] = t end
          end
          table.insert(layers, 1, { kind = "tiled", blocks = tiled })
          v.windows[i] = { window_id = w.id, focused_block_id = w.focus, tiled_zoomed_block_id = w.zoom, layers = layers }
        end
        return v
      end),
      zoom_block = api(function(a)
        if a.block_id then W.moved = W.moved + 1 end      -- 指定窗格会抢焦点
        for _, w in ipairs(W.windows) do
          if w.id == a.window_id then
            local _, b = W.find(w.focus)
            if a.zoom then w.zoomed = W.now end
            local _, held = W.panes(w)
            if held and held.ios and W.now - held.handed > 0.5 then W.jumped = true end
            if W.trace then print(("%.2f"):format(W.now), "放大", a.zoom, w.id, w.focus) end
            w.zoom = a.zoom and not b.float and w.focus or nil      -- 焦点在浮动窗格上时，放大的是它
            W.changed()
          end
        end
        return {}
      end),
      new_split = api(function(a)
        local w = W.find(a.anchor_id)
        if not w or W.broken then return nil, "开不了" end
        if a.focus ~= false then W.moved = W.moved + 1 end
        W.opens = W.opens + 1
        if W.panes(w) ~= 1 and W.now - (w.parted or 0) > 0.29 then W.misplaced = (W.misplaced or 0) + 1 end
        local _, held = W.find(a.anchor_id)
        if not w.zoom and not held.ios and W.now - (held.handed or -9) > 0.5 and (w.touched or 0) <= (w.zoomed or W.now) - 0.3 then W.auto_evened = (W.auto_evened or 0) + 1 end      -- 用户恰好同时在动的不算
        local left = seed % 2 == 0
        check("自动打开的方向", a.side == (left and "before" or "after"), seed)
        W.dock(w, a.anchor_id, left and a.ratio or 1 - a.ratio, a.layout.options.auto)
        w.newest.held = true      -- 归创建它的插件进程管
        W.held = w.newest
        return { block_ids = { w.newest.id } }
      end),
      disown_block = api(function(a)
        for _, x in ipairs(a.block_ids) do if W.held and W.held.id == x then W.held.held = nil end end
        return {}
      end),
    },
  }
  for _, name in ipairs{ "names", "width", "status", "agents", "dock", "always" } do
    package.loaded["rex-agent-dash." .. name] = nil
    package.preload["rex-agent-dash." .. name] = function() return assert(loadfile(root .. "/" .. name .. ".lua"))("rex-agent-dash." .. name) end
  end
  package.loaded["rex-agent-dash.width"] = { load = function(who) return seed % 5 == 0 and WIDE[who] or nil end }
  -- 每三场里有一场：Pi 不常驻，Antigravity 整个关掉
  W.off = seed % 3 == 0 and { pi = true, antigravity = true } or {}
  rex.settings.agents = require("rex-agent-dash.agents").resolve{ side = seed % 2 == 0 and "left" or nil, agents = seed % 3 == 0 and { pi = { always_open = false }, antigravity = false } or nil }
  W.always = require("rex-agent-dash.always")
  return W, R, sized
end

do
  local W = world(1)
  local remote, browser, viewer = W.window(), W.window(), W.window()
  remote.blocks[1].host = "host:other"
  browser.blocks[1].flavor = "com.superlogical.fs.browser"
  viewer.blocks[1].flavor = "com.superlogical.viewer.file"
  for _, w in ipairs(W.windows) do
    local b = w.blocks[1]
    b.agent, b.app, b.pid, w.cols = true, "codex", 77, 200
  end
  W.always.start()
  W.pass(3)
  for _, w in ipairs(W.windows) do
    check("非本机终端不查询状态也不开常驻", not w.blocks[1].told and not W.outline(w))
  end
end

local APPS = { "claude-code", "codex", "antigravity", "pi" }
-- 停手后每个标签该是什么样
local function verify(W, when)
  for _, w in ipairs(W.windows) do
    local o, _, held = W.outline(w), W.panes(w)
    if o and o.phoned and held and not held.ios and held.agent and W.panes(w) == 1 then
      check("回到电脑放不下却没收起", o.home or W.columns(w) >= 80, W.seed .. " " .. when .. " " .. w.id .. " " .. w.cols)
    end
    local n, pane = W.panes(w)
    local outlines = 0
    for _, b in ipairs(w.blocks) do if b.outline then outlines = outlines + 1 end end
    local at = W.seed .. " " .. when .. " " .. w.id
    check("一个标签里不止一个大纲", outlines <= 1, at)
    for _, b in ipairs(w.blocks) do check("自动打开的大纲没有交给 App 管", not b.held, at) end
    if n ~= 1 then check("分栏时还开着大纲", outlines == 0, at)
    elseif not pane.agent then check("没有 agent 却开着大纲", outlines == 0 or pane.manual, at)
    elseif pane.hidden then check("用户收起后又弹开", outlines == 0 or pane.hidden == "不论", at)
    elseif W.off[pane.app] then check("设成不常驻却自己开了", outlines == 0 or pane.keyed, at)
    elseif pane.ios and outlines == 0 then
      check("手机上该开没开", w.focus ~= pane.id or w.zoom or W.broken, at)
    elseif outlines == 0 then
      check("该开没开", w.cols < 100 or w.focus ~= pane.id or w.zoom or W.broken, at .. " " .. w.cols)
    end
  end
end

for seed = first, first + runs - 1 do
  local W, R, sized = world(seed)
  W.trace = os.getenv("TRACE") ~= nil
  for _ = 1, R(1, 4) do W.window() end
  if R(2) == 1 then local b = W.windows[1].blocks[1]; b.agent, b.app, b.pid = true, "codex", 77 end      -- 载入前就在的
  W.always.start()
  W.pass(3)
  verify(W, "载入后")
  for turn = 1, 30 do
    local w = W.windows[R(math.max(1, #W.windows))]
    if not w then break end
    local n, pane = W.panes(w)
    local act = R(13)
    w.touched = W.now
    if W.trace then print(("%.2f"):format(W.now), "用户", act, w.id, pane and pane.id, pane and pane.agent, W.outline(w) and W.outline(w).id) end
    local function launch()
      W.ids = W.ids + 1
      pane.agent, pane.app, pane.pid = true, APPS[R(4)], 100 + W.ids
      if W.outline(w) then W.outline(w).met = true end
      W.emit("terminal.process_changed", { block_id = pane.id })
      W.emit("terminal.program_status_changed", { block_id = pane.id })
    end
    if act <= 3 and pane and not pane.agent then launch()
    elseif act == 4 and pane and pane.agent then      -- 退出；antigravity 不清理状态
      pane.agent = nil
      if W.now - (pane.keyed or -9) < 0.5 then pane.manual = true end      -- 刚按键打开就退出，来不及认出，当作在普通窗格里开的
      if pane.app ~= "antigravity" then pane.app = nil; W.emit("terminal.program_status_removed", { block_id = pane.id }) end
      W.emit("terminal.process_changed", { block_id = pane.id })
    elseif act == 5 then      -- 用户分栏，焦点到新窗格
      local new = { id = "n" .. seed .. "." .. turn }
      w.focus, w.zoom = new.id, nil
      W.split(w, new)
    elseif act == 6 and n > 1 then W.close(pane.id)
    elseif act == 7 and n == 1 then      -- 按键：开着就收起，没开就打开
      local o = W.outline(w)
      if o then      -- agent 已退出时收起的，不论再开与否；插件正好也要收起时按的也是
        pane.hidden = pane.agent and not (o.phoned and not pane.ios and W.columns(w) < 80) and "收起" or "不论"
        W.close(o.id)
      elseif w.cols >= 100 then pane.hidden, pane.manual, pane.keyed = nil, not pane.agent or nil, W.now; w.zoom = w.focus; W.dock(w, pane.id, 0.2); w.zoom = nil; W.changed() end
    elseif act == 8 then
      local o = W.outline(w)
      if o and pane and not pane.ios and W.columns(w) >= 80 then o.home = true end      -- 在电脑上放得下，之后才缩窄的，留着
      w.resized = W.now
      w.cols = ({ 80, 95, 159, 220 })[R(4)]; for _, b in ipairs(w.blocks) do if not b.outline then sized(b) end end
    elseif act == 9 and pane and pane.agent then      -- 干活时频繁报状态，或跑别的程序
      pane.child = R(2) == 1
      for _ = 1, 20 do W.emit("terminal.program_status_changed", { block_id = pane.id }) end
      W.emit("terminal.process_changed", { block_id = pane.id })
    elseif act == 10 then      -- 浮动窗格拿走焦点，过后关掉
      local f = { id = "f" .. seed .. "." .. turn, float = true }
      if pane and not pane.agent and R(2) == 1 then launch() end
      table.insert(w.blocks, f); w.focus = f.id; W.changed()
      W.pass(R() * 2); W.close(f.id); w.touched = W.now
    elseif act == 11 and R(3) == 1 then W.window()
    elseif act >= 12 and pane then      -- 拿起手机看，或回到电脑：先换手，大小随后才到
      pane.handed = W.now
      pane.applied, pane.ios, pane.late = pane.ios and 48 or W.columns(w), not pane.ios, pane.ios or nil
      W.emit("block_owner_changed", { block_id = pane.id })
      if R(2) == 1 then W.pass(R()) end
      pane.applied, pane.late = pane.ios and 48 or nil, nil
      local o = W.outline(w)
      if o and not pane.ios and W.columns(w) >= 80 then o.home = true end
      sized(pane)
    end
    if R(12) == 1 then W.pass(12); W.restart(); verify(W, "第 " .. turn .. " 步重启后")
    elseif R(3) == 1 then W.pass(12); verify(W, "第 " .. turn .. " 步") else W.pass(R() * 1.2) end
  end
  W.pass(12)
  verify(W, "最后")
  check("动了焦点或当前标签", W.moved == 0, seed)
  check("自动打开时被均分", (W.auto_evened or 0) == 0, seed)
  check("分着栏还去打开", not W.misplaced, seed)
  check("手机上开大纲时页面跳动", not W.jumped, seed)
  check("回到电脑放得下却收起", not W.blinked, seed)
  local calls = W.calls
  W.pass(60)
  check("没有动静还在查询", W.calls == calls, seed .. " " .. W.calls - calls)

  -- Rex 拒绝分栏时不许反复重试
  W.broken = true
  local w = W.window(); w.cols = 159
  local b = w.blocks[1]; b.agent, b.app, b.pid = true, "pi", 9
  W.emit("terminal.program_status_changed", { block_id = b.id })
  W.pass(5); calls = W.calls
  W.pass(30)
  check("打不开还反复重试", W.calls == calls, seed)
end
check("没测到宽度", docked > 0)
check("没测到手机", handed > 0 and folded > 0)
check("没测到重启", restored > 0)
print(count .. " 项，失败 " .. fails)

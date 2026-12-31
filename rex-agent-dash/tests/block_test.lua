-- 用假的 Rex 测大纲窗格：随机点按、滚动、撤回提问、换对话，任何时候都不许报错或画出界。
-- luajit tests/block_test.lua [起始种子] [场数]
local root = arg[0]:match("^(.*)/tests/") or "."
told = {}      -- 写给底栏的
local store = {
  later = function(name, text) told[name] = text end,
  dir = function() return "state" end,
  read = function(name) return told[name] end,
  script = function(name) return name end,
}
package.preload["rex-agent-dash.store"] = function() return store end
for _, name in ipairs{ "fold", "seek", "names", "titles", "width", "status", "agents", "panel", "dock" } do
  package.preload["rex-agent-dash." .. name] = function() return assert(loadfile(root .. "/" .. name .. ".lua"))("rex-agent-dash." .. name) end
end
local agents, status = require("rex-agent-dash.agents"), require("rex-agent-dash.status")
local first, runs = tonumber(arg[1]) or 1, tonumber(arg[2]) or 100
local fails, count = 0, 0
local shown = {}
local function check(name, ok, info)      -- 同一类失败只列三个，后面是场次种子
  count = count + 1
  if ok then return end
  fails = fails + 1
  local kind = name:gsub("%d+", "")
  shown[kind] = (shown[kind] or 0) + 1
  if shown[kind] <= 3 then print("失败 " .. name .. "  " .. tostring(info or "")) end
end

local function wide(s)      -- 显示宽度，带变体符的表情按两格算
  local n, last = 0, 0
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if c == "\239\184\143" then n, last = n + 2 - last, 2
    else last = (#c >= 3 and not ("…▲▼▕⬆⬇─│■↑↓●━◉○"):find(c, 1, true) and not c:find("^\226[\160-\163]")) and 2 or 1; n = n + last end
  end
  return n
end

local WORDS = { "继续", "很好，双击终于实现了！再稍微优化一下，现在如果会话数量太多", "⬆️⬇️这些快捷键是不是取消了⬆️⬇️⬆️⬇️",
  "看看 https://example.com/a/b?c=d 这个网站", "fix the flaky test in the scheduler please", "第一段\n\n第二段更长一些，写到一行放不下为止，再多写几个字",
  "https://example.com/very/long/path/that/never/ends/and/goes/on", "好" }

local function world(seed)
  math.randomseed(seed)
  local R = math.random
  local W = { now = 0, tasks = {}, closed = false, W = R(10, 60), H = R(3, 50), sid = 1, size = 1, off = 0, queued = 0, state = "idle", on = {} }
  local function prompts(n)
    local out = {}
    for i = 1, n do out[i] = WORDS[R(#WORDS)] .. (R(3) == 1 and "" or " " .. i) end
    return out
  end
  W.prompts = prompts(R(0, 25))
  local function doc()      -- 对话全文，每条提问后面跟几行回答
    local d = { "▝▜██████▀  Claude Code v2.1.355", "  ~/AI-Space", "" }
    for i, p in ipairs(W.shown or W.prompts) do      -- shown：界面上还剩哪些提问
      d[#d + 1] = "❯ " .. p:match("[^\n]*")
      for k = 1, 5 + i % 9 do d[#d + 1] = ("  回答 %d 的第 %d 行"):format(i, k) end
    end
    return d
  end
  local VIEW = 34
  local function screen()
    local d, s = doc(), {}
    W.off = math.max(0, math.min(W.off, #d - VIEW))
    local top = math.max(0, #d - VIEW - W.off)
    for i = 1, VIEW do s[i] = d[top + i] or "" end
    for i = VIEW + 1, 40 do s[i] = "" end
    if W.off > 0 then s[VIEW + 1] = "Jump to bottom (click) ↓" end
    return table.concat(s, "\n")
  end
  local function nap(s)
    local co, main = coroutine.running()      -- 新版 Lua 在主程序里也给值
    if co and not main then coroutine.yield(s) else W.now = W.now + s end
  end
  local function spawn(at, f) W.tasks[#W.tasks + 1] = { at = at, co = coroutine.create(f) } end
  local style = function(s) return s end
  local types
  W.set = agents.resolve{ time = seed % 4 ~= 0, gauge = ({ "ring", "cells", "text" })[seed % 5] or "ring", show = seed % 7 ~= 0,
    lines = 1 + seed % 3, count = seed % 5 ~= 1, arrows = seed % 6 ~= 1, quota = seed % 2 == 0 and "used" or "left" }
  if seed % 11 == 0 then W.set.claude.show.workspace = false end
  io.open = function(path) check("窗格里不许自己读写文件", false, path) end      -- 磁盘忙时会超时，见 block.lua 的 look
  rex = {
    settings = { python = "python3", agents = W.set }, tui = { style = function() return style end },
    text = { width = wide, wrap = function(s, w) return dofile(root .. "/fold.lua").fold(s, w, 9, wide) end },
    time = { monotonic = function() return W.now end }, sleep = nap,
    json = { decode = function(x) return x end, encode = function(x) return x end },
    block_type = function(options)
      types = { methods = {}, on = {} }
      W.types = W.types or {}
      W.types[options.name] = types
      return types
    end,
    layout = {}, client = {}, after = function() end,
    every = function(s, f)
      spawn(W.now + s, function() while true do f(); coroutine.yield(s) end end)
    end,
    on = function(name, f) W.on[name] = W.on[name] or {}; table.insert(W.on[name], f) end,
    exec = function(argv, opts)
      if argv[1] == "/usr/bin/defaults" then nap(0.01); return { ok = true, stdout = W.hover and "1\n" or "0\n" } end
      if argv[1] == "/usr/bin/stat" then
        local out = {}
        for i = 5, #argv do
          local path = argv[i]
          local mark = path == "假记录" and W.size or told[path:gsub("^state/", "")]
          if mark then out[#out + 1] = ("%d %s %s\n"):format(tonumber(mark) or 1, tostring(mark):gsub("%s", ""), path) end
        end
        nap(W.slow or 0.002)
        if W.slow then return { code = -1, timed_out = true, stdout = "" } end
        return { code = #out == #argv - 4 and 0 or 1, stdout = table.concat(out) }
      elseif argv[1] == "/bin/cat" then
        local text = told[argv[2]:gsub("^state/", "")]
        nap(0.002)
        return { ok = text ~= nil, stdout = text or "" }
      end
      if argv[3] == "attached.py" then
        W.attached = (W.attached or 0) + 1
        nap(0.03)
        return { ok = true, stdout = W.viewer and W.viewer(argv) or { titled = false, watch = { "进程登记" } } }
      end
      if argv[3] == "renew.py" then return { code = told["open.json"] == opts.stdin and 0 or 3 } end
      if tostring(argv[3]):find("click.py", 1, true) then W.clicked = true; nap(0.05); return { ok = true, stdout = "stale\n" } end
      local list, size, sid = W.prompts, W.size, W.told or W.sid
      if tostring(argv[3]):find("usage.py", 1, true) then
        check("用量问的是哪家", argv[4] == (W.codex and "codex" or "claude"), argv[4])
        check("拿别的对话的进度接着算", not opts.stdin.state or opts.stdin.state == argv[5], tostring(opts.stdin.state) .. " " .. argv[5])
        nap(R() * 2)
        if R(20) == 1 then return { ok = false, stderr = "坏了" } end
        W.metered = true
        return { ok = true, stdout = { state = argv[5], watch = { "假记录" }, status = {
          workspace = "AI-Space", model = "Opus 5.6", effort = R(4) > 1 and "xhigh" or nil, input = size, output = size, cache_read = 10 ^ R(0, 9),
          speed = R(3) > 1 and 98.5 or nil, cost = R(5) > 1 and { { "USD", 10 ^ (R() * 4) } } or nil, used = R(0, 400000), size = 400000,
          quotas = R(3) > 1 and { { left = R(0, 100), minutes = 300, resets_at = os.time() + R(18000) } } or {} } } }
      end
      nap(R() * 2)
      if R(20) == 1 then return { ok = false, stderr = "坏了" } end
      local out = {}
      for i, p in ipairs(list) do out[i] = { text = p, line = p:match("[^\n]*"), time = i % 5 > 0 and ("20%02d-12-%02d 17:%02d"):format(24 + math.floor(i / 9), 10 + math.floor(i / 3), i) or nil } end
      return { ok = true, stdout = { path = "假记录", size = size, prompts = out } }
    end,
    block = { call = function(_, name, args)
      if W.gone then return nil, "没了" end
      if name == "program_resume_records" then
        if W.codex or W.silent then return { records = {} } end
        return { records = { { chosen = true, owner = { pid = 7 }, command = { "claude", "--resume", ("%08x-0000-0000-0000-000000000000"):format(W.told or W.sid) } } } }
      elseif name == "program_status" then return { records = { { app = W.codex and "codex" or "claude-code", state = W.state, owner = { pid = 7 } } } }
      elseif name == "process" then return { foreground = { pid = 7, cwd = "/x/AI-Space" } }
      elseif name == "title" then return { title = W.title or "标题" }
      elseif name == "size" then return { columns = W.columns or 100, rows = 40, cell_width_px = 16, cell_height_px = 34 }
      elseif name == "format" then return { content = args.format == "vt" and "" or screen() }
      elseif name == "write" then
        if args.data:find("\27[<64;", 1, true) then W.up = (W.up or 0) + 1 end
        for b in args.data:gmatch("\27%[<(%d+);") do W.off = W.off + (b == "64" and 1 or -1) end
        W.off = math.max(0, W.off)
        screen()
      end
      return {}
    end },
    call = function(name) if name == "client.list" then return W.clients and { clients = W.clients } end end,
    session = { view = function(at) assert(type(at) == "table", "view 要一张表"); return W.view end, focus_block = function() W.focused = (W.focused or 0) + 1 end, set_block_label = function() end, resize_pane = function() end },
  }
  dofile(root .. "/block.lua")
  local self = setmetatable({ id = "me", cache = {}, state = {},
    options = { from = "agent", side = seed % 3 ~= 0 or nil, share = seed % 3 ~= 0 and 0.2 or nil, title = "标题" } }, { __index = types })
  function self:set_title() end
  function self:redraw() end
  function self:close() W.closed = true end
  function self:after(s, f) spawn(W.now + s, function() f(self) end) end
  function self:every(s, f)
    spawn(W.now + s, function() while not W.closed do f(self); coroutine.yield(s) end end)
  end

  local function draw(why)
    local cells, taken = {}, {}
    local frame = { width = W.W, height = W.H }
    function frame.print(_, x, y, s)
      local free, last = true, x + wide(s) - 1
      if W.W >= 16 and W.H >= 6 then      -- 大纲、分隔线、用量互不压着
        for k = y * 1000 + x, y * 1000 + last do free, taken[k] = free and not taken[k], true end
      end
      if y < 1 or y > math.max(W.H, 3) then check("越过上下边 " .. seed .. " " .. why, false, y) end
      if W.W >= 16 and last > W.W then check("越过右边 " .. seed .. " " .. why, false, W.W .. " 列 " .. x .. " " .. s) end
      if not free then check("压着别的字 " .. seed .. " " .. why, false, W.W .. "×" .. W.H .. " " .. s) end
      cells[#cells + 1] = s
    end
    local ok, err = pcall(types.draw, self, frame)
    check("画面报错或出界 " .. seed .. " " .. why, ok, err)
    return cells
  end
  local function run(why, f)
    local co = coroutine.create(f)
    local ok, wait = coroutine.resume(co)
    check("报错 " .. seed .. " " .. why, ok, wait)
    if ok and coroutine.status(co) ~= "dead" then W.tasks[#W.tasks + 1] = { at = W.now + (wait or 0), co = co } end
    draw(why)
  end
  local function pass(seconds)      -- 时间往前走，到点的都跑
    local limit = W.now + seconds
    while not W.closed do
      local k
      for i, t in ipairs(W.tasks) do if t.at <= limit and (not k or t.at < W.tasks[k].at) then k = i end end
      if not k then break end
      local t = table.remove(W.tasks, k)
      W.now = math.max(W.now, t.at)
      local ok, wait = coroutine.resume(t.co)
      check("后台报错 " .. seed, ok, wait)
      if ok and coroutine.status(t.co) ~= "dead" then t.at = W.now + (wait or 0); W.tasks[#W.tasks + 1] = t end
      draw("后台")
    end
    W.now = math.max(W.now, limit)
  end
  function W.fire(name, e)      -- Rex 发来的事件
    e.block_id = e.block_id or "agent"
    for _, f in ipairs(W.on[name] or {}) do run(name, function() f({ block_id = e.block_id }, e) end) end
  end
  function W.status(state)
    W.state = state
    W.fire("terminal.program_status_changed", { record = { state = state } })
  end
  W.draw = draw
  return W, self, types, run, pass, prompts, R
end

local KEYS = { "up", "down", "home", "end", "enter", "esc", "a" }
for seed = first, first + runs - 1 do
  local W, self, List, run, pass, prompts, R = world(seed)
  run("create", function() self:create() end)
  pass(3)
  for _ = 1, 40 do
    if W.closed then break end
    local act, x, y = R(13), R(W.W), R(W.H)
    if act <= 3 then
      local button = act == 3 and "right" or "left"
      if R(3) > 1 then run("按下", function() List.on.mouse(self, { kind = "press", button = button, x = x, y = y }) end) end
      if R(4) == 1 then run("拖动", function() List.on.mouse(self, { kind = "move", button = button, x = x, y = R(W.H) }) end) end
      run("松开", function() List.on.mouse(self, { kind = "release", button = button, x = x, y = y }) end)
    elseif act == 4 then run("滚轮", function() List.on.mouse(self, { kind = "wheel", dy = R(-40, 40), x = x, y = y }) end)
    elseif act == 5 then run("上一条", function() List.methods.prev.run(self) end)
    elseif act == 6 then run("下一条", function() List.methods.next.run(self) end)
    elseif act == 7 then W.H, W.W = R(3, 50), R(10, 90); run("改大小", function() List.on.resize(self) end)
    elseif act == 8 then for _ = 1, R(1, 6) do W.prompts[#W.prompts] = nil end; W.size = W.size + 1      -- 撤回
    elseif act == 9 then W.prompts[#W.prompts + 1] = WORDS[R(#WORDS)] .. " 新" .. R(99); W.size = W.size + 1; W.off = 0
    elseif act == 10 then W.sid = W.sid + 1; W.size = 1; W.prompts = prompts(R(0, 25)); W.off = 0      -- 换对话
      if R(2) == 1 then W.fire("terminal.program_resume_changed", {}) end
    elseif act == 11 then run("焦点", function() List.on.focus(self, { focused = R(2) == 1 }) end)
    elseif act == 13 then W.status(({ "idle", "working", "done" })[R(3)])
    else run("按键", function() self:key({ key = KEYS[R(#KEYS)] }) end) end
    pass(R() * R(0, 6))
  end
  pass(150)
  if not W.closed then      -- 停手以后，大纲要和对话对得上；浮出的跳完会自己收起，不比
    local c = self.cache
    check("条数对不上 " .. seed, #c.prompts == #W.prompts, #c.prompts .. " / " .. #W.prompts)
    check("还卡在跳转里 " .. seed, not c.busy)
    check("报错提示没有消掉 " .. seed, not c.note, c.note)
    if status.wanted(W.set.claude.show) then
      check("用量不是最新的 " .. seed, c.usage and c.usage.input == W.size and c.meter.state == (c.sid or "-"), (c.usage and c.usage.input or "没有") .. " / " .. W.size .. " " .. tostring(c.meter and c.meter.state) .. " " .. tostring(c.sid))
    else check("关了还在算用量 " .. seed, not W.metered) end
  end
end
-- 空白对话还没有记录，盯着的文件里没有它：放了很久才写出第一条，用量也要跟着出来；正在算的时候写出来的也一样
for _, racing in ipairs{ false, true } do
  local W, self, _, run, pass = world(4)
  local exec, runs = rex.exec, 0
  W.W, W.H, W.prompts, W.size = 30, 40, {}, 0
  rex.exec = function(argv, opts)
    local size = W.size
    if argv[3] == "collect.py" then
      return { ok = true, stdout = size == 0 and { error = "没有记录" } or { path = "假记录", size = size, prompts = { { text = "第一问", line = "第一问" } } } }
    elseif argv[3] ~= "usage.py" then return exec(argv, opts) end
    runs = runs + 1
    if racing and runs == 1 then coroutine.yield(3) end
    return { ok = true, stdout = { state = argv[5], watch = size > 0 and { "假记录" } or {}, status = { model = "Opus 5.6", input = size, output = size, cache_read = 0, used = size, size = 400000, quotas = {}, spend = {} } } }
  end
  run("空白对话", function() self:create() end)
  pass(racing and 1.5 or 12)
  W.size = 81
  pass(racing and 9 or 5)
  local u = self.cache.usage
  check("第一条写出来了，用量没跟上 " .. tostring(racing), #self.cache.prompts == 1 and u and u.input == 81, u and u.input)
  local before = runs
  pass(20)
  check("没有变化还在算用量", runs == before, runs - before)
end

-- 同一分钟内过期，先按钟重画。没有文件变化也重算一次，然后照旧等。
do
  local W, self, _, run, pass = world(5)
  local exec, clock, calls, now = rex.exec, os.time, 0, 1800000000
  os.time = function() return now end
  W.W, W.H = 32, 42
  W.set.claude.show = { five_hour = true, balance = true }
  rex.exec = function(argv, opts)
    if argv[3] ~= "usage.py" then return exec(argv, opts) end
    calls = calls + 1
    return { ok = true, stdout = { state = argv[5], watch = { "假记录" }, status = { input = 1, cache_read = 0, output = 1,
      quotas = { { minutes = 300, left = 17, balance = 319, resets_at = 1800000025 } } } } }
  end
  run("等额度", function() self:create() end)
  pass(12)
  local before = calls
  check("过期前有积分", table.concat(W.draw("到期前")):find("(319)", 1, true))
  now = now + 25
  local t = table.concat(W.draw("刚到期"))
  check("到期立即重画", t:find("--", 1, true) and not t:find("(319)", 1, true), t)
  pass(12)
  check("到期只加查一次", calls == before + 1, calls - before)
  os.time = clock
end

-- 先收到后台编号，稍后才有文件。Rex 登记一直指向原会话，后续只有后台文件变长。
do
  local W, self, _, run, pass = world(4)
  local exec, reads = rex.exec, 0
  W.W, W.H, W.prompts, W.size = 30, 40, { "转后台前" }, 1
  rex.exec = function(argv, opts)
    if argv[3] ~= "collect.py" then return exec(argv, opts) end
    reads = reads + 1
    local n, prompts = told["后台记录"], {}
    for i, line in ipairs(W.prompts) do prompts[i] = { text = line, line = line } end
    return { ok = true, stdout = { path = n and "后台记录" or "假记录", size = n or W.size, prompts = prompts,
      sources = { ["假记录"] = W.size, ["后台记录"] = n or -1 }, active = n and "后台编号" or argv[5] } }
  end
  run("转后台", function() self:create() end)
  pass(12)
  local sid = self.cache.sid
  check("接续文件还没创建，不反复读", reads == 1 and #self.cache.prompts == 1, reads)
  for i = 2, 3 do
    W.prompts[i], told["后台记录"] = "以后第" .. i .. "问", i
    pass(6)
    check("只写后台记录也能跟上 " .. i, self.cache.sid == sid and #self.cache.prompts == i, #self.cache.prompts)
    check("底栏知道后台编号", told["open.json"]:find("后台编号", 1, true))
  end
  W.size, W.prompts, told["后台记录"] = 2, { "回到原处" }, nil
  pass(6)
  check("原记录变化后重新判断", #self.cache.prompts == 1 and self.cache.active == sid)
end

-- 转到后台后，Rex 登记的编号不再变，要自己认：任务里 /clear、改看别的任务都跟上，没有变化就不反复认
do
  local W, self, _, run, pass = world(4)
  W.W, W.H, W.prompts, W.size, W.title = 30, 40, { "第一问" }, 1, "✳ 任务甲"
  local now, live, last = nil, nil, nil
  W.viewer = function(argv)
    last = argv
    return { sid = now, live = live, job = now and "任务" .. now, titled = now ~= nil, watch = { "进程登记", now and "任务登记" } }
  end
  told["进程登记"] = "1"
  run("后台任务", function() self:create() end)
  pass(12)
  check("没转后台时照登记的编号", self.cache.sid:find("^00000001") and #self.cache.prompts == 1, self.cache.sid)
  local before = W.attached
  for i = 1, 20 do W.title = (i % 2 == 0 and "◐" or "◑") .. " 新标题" .. i; pass(1.2) end
  check("没转后台时标题变了也不重认", W.attached == before, W.attached - before)
  live, told["进程登记"] = "甲的新编号", "333"      -- 刚转过去还没说话：提问照旧，底栏认的是新编号
  pass(4)
  check("刚转后台提问照旧", self.cache.sid:find("^00000001") and #self.cache.prompts == 1, self.cache.sid)
  check("刚转后台底栏也让位", told["open.json"]:find("甲的新编号", 1, true), told["open.json"])
  live = nil
  now, told["进程登记"], told["任务登记"], W.title, W.prompts, W.size = "甲", "22", "1", "✳ 任务甲", { "甲一", "甲二" }, 2
  pass(150)
  check("转后台后按任务认", self.cache.sid == "甲" and #self.cache.prompts == 2, self.cache.sid)
  before = W.attached
  for i = 1, 20 do W.title = (i % 2 == 0 and "◐" or "◑") .. " 任务甲"; pass(1.2) end
  check("只有图标在动不重认", W.attached == before, W.attached - before)
  now, told["任务登记"], W.prompts, W.size = "甲新", "22", {}, 1      -- 任务里 /clear：标题不变，登记变了
  pass(3)
  check("后台 /clear 后清空", self.cache.sid == "甲新" and #self.cache.prompts == 0, self.cache.sid .. " " .. #self.cache.prompts)
  W.prompts, W.size = { "新的一问" }, 2
  pass(150)
  check("后台 /clear 后列新提问", #self.cache.prompts == 1 and self.cache.prompts[1].text == "新的一问")
  check("底栏知道现在是哪场", told["open.json"]:find("甲新", 1, true))
  now, W.title, W.prompts, W.size = "乙", "任务乙", { "乙一", "乙二", "乙三" }, 3      -- 改看别的任务：标题变了
  pass(150)
  check("改看别的任务跟着换", self.cache.sid == "乙" and #self.cache.prompts == 3, self.cache.sid)
  check("认的时候带上次的任务", last[6] == "任务甲新" and last[5] == "任务乙" and last[4] == "7", table.concat(last, " "))
  W.silent, W.title, now = true, "任务丙", "丙"      -- 直接开的任务列表，Rex 没有登记
  pass(150)
  check("没有登记也认得出", self.cache.sid == "丙", self.cache.sid)
  live, told["进程登记"] = "丙的编号", "4444"
  pass(4)
  W.codex, W.title = true, "修登录 | 01a29f69-cc77-77a0-bbd8-46a60"      -- 退出 Claude，原处开了 Codex
  pass(150)
  check("换成别家不留着旧编号", not self.cache.viewer and not told["open.json"]:find("丙的编号", 1, true), told["open.json"])
  told["进程登记"], told["任务登记"] = nil, nil
end

-- 换对话时大纲要多快清空：会话编号迟迟不报，也不等它
local function talk(seed)      -- 开着大纲、列出了提问的一场对话
  local W, self, _, run, pass = world(seed * 3 + 1)      -- 取侧栏
  W.W, W.H, W.prompts, W.size = 30, 40, { "先看第一件事", "再看第二件事" }, 2
  run("create", function() self:create() end)
  pass(150)      -- 假的读取偶尔失败，多等一会
  check("列出提问 " .. seed, #self.cache.prompts == 2, #self.cache.prompts)
  return W, self, pass
end
for seed = 1, 30 do
  local W, self, pass = talk(seed)
  local function listed(n) return #self.cache.prompts == n end
  local silent = seed % 2 == 0      -- 状态没有再报
  W.told, W.sid, W.prompts, W.size = W.sid, W.sid + 1, {}, 1
  if not silent then W.status("done") end
  pass(silent and 0.45 or 0.05)
  check("画面一清大纲就清 " .. seed, listed(0), #self.cache.prompts)
  pass(0.5 + seed % 5)
  check("编号没到之前不冒出旧的 " .. seed, listed(0), #self.cache.prompts)
  W.prompts, W.size, W.told = { "新对话的第一句" }, 2, nil
  W.fire("terminal.program_resume_changed", {})
  pass(150)
  check("列出新对话的提问 " .. seed, listed(1) and self.cache.prompts[1].text == "新对话的第一句", #self.cache.prompts)

  W, self, pass = talk(seed)      -- 压缩：提问从界面上没了，对话还是那场
  W.status("working")
  pass(2)
  W.shown = {}
  if seed % 2 == 0 then pass(1) end
  W.status("done")
  for _ = 1, 40 do pass(0.25); check("压缩后提问仍在 " .. seed, listed(2), #self.cache.prompts) end

  W, self, pass = talk(seed)      -- 看错了：编号没变，提问又回到画面上
  W.shown = {}
  pass(1)
  W.shown = nil
  pass(150)
  check("看错了会改回来 " .. seed, listed(2), #self.cache.prompts)

  W, self, pass = talk(seed)      -- 撤回到开头重说：编号没变，记录接着写
  W.prompts, W.size = {}, 3
  pass(3)
  W.prompts, W.size = { "换个说法" }, 4
  pass(150)
  check("撤回到开头重说 " .. seed, listed(1), #self.cache.prompts)
end
-- 磁盘卡住，文件问不出来：大纲照旧，不清空也不乱算；缓过来就跟上
for seed = 1, 8 do
  local W, self, pass = talk(seed)
  local u, reads, exec = self.cache.usage, 0, rex.exec
  rex.exec = function(argv, opts)
    if argv[3] == "collect.py" or argv[3] == "usage.py" then reads = reads + 1 end
    return exec(argv, opts)
  end
  W.slow, W.prompts, W.size = 5, { "先看第一件事", "再看第二件事", "又问一句" }, 3
  pass(30)
  check("卡住时照旧 " .. seed, #self.cache.prompts == 2 and self.cache.usage == u and reads == 0 and not W.closed, reads)
  W.slow = nil
  pass(150)
  check("缓过来就跟上 " .. seed, #self.cache.prompts == 3 and (not u or self.cache.usage.input == 3), #self.cache.prompts)
end

-- 换对话时最下面的用量不晃：该有的几样一样不少；以前算过的直接写上，不等重算
for seed = 1, 12 do
  local W, self, pass = talk(seed)
  local kept = { workspace = "AI-Space", model = "Opus 5.6", effort = "xhigh", level = { 4, 5 }, input = 5, output = 6, cache_read = 7, used = 8, size = 400000,
    cost = { { "CNY", 9 } }, spend = { { 1 } }, cache_lasts = true, quotas = { { left = 50, minutes = 300 } } }
  while self.cache.measuring do pass(0.1) end      -- 等手上这次算完，不然会盖掉下面写的
  local exec = rex.exec
  rex.exec = function(argv, opts)
    if argv[3] == "usage.py" then rex.sleep(0.05) end      -- 重算的结果不会赶在检查之前到
    return exec(argv, opts)
  end
  self.cache.usage = kept
  local known = seed % 2 == 0
  local name = ("usage/claude-%08x-0000-0000-0000-000000000000.json"):format(W.sid + 1)
  told[name] = known and { state = ("%08x-0000-0000-0000-000000000000"):format(W.sid + 1), watch = {},
    status = { model = "Sonnet 5.6", input = 77, output = 1, cache_read = 0, used = 1, size = 400000, cost = {}, spend = { { 2 } }, quotas = {} } } or nil
  W.sid, W.prompts, W.size = W.sid + 1, { "另一场的提问" }, 3
  W.fire("terminal.program_resume_changed", {})
  pass(0.02)
  local u = self.cache.usage
  if known then check("算过的直接写上 " .. seed, u.input == 77 and u.model == "Sonnet 5.6" and u.quotas == kept.quotas, u.input)
  else
    check("没算过的从零开始 " .. seed, u.input == 0 and u.cost[1][1] == "CNY" and u.cost[1][2] == 0, u.input)
    for _, k in ipairs{ "level", "effort", "model", "spend", "quotas", "size", "cache_lasts" } do check("换对话时不缺 " .. k .. " " .. seed, u[k]) end
  end
  told[name] = nil
end
-- Codex 不向 Rex 报会话编号，从标题里认；标题里的编号不属于 Codex 时不认
for seed = 1, 20 do
  local W, self, _, run, pass = world(seed * 3 + 1)
  local one, two = "01a29f69-cc77-77a0-bbd8-46a60", "01a29f6b-18bd-7ee2-9f3d-182ff"
  W.W, W.H, W.codex, W.title = 30, 40, true, "app | " .. one .. "..."
  W.prompts, W.size = { "先看第一件事", "再看第二件事" }, 2
  run("create", function() self:create() end)
  pass(150)
  check("从标题认出对话 " .. seed, self.cache.who == "codex" and self.cache.sid == one and #self.cache.prompts == 2, self.cache.sid)
  check("告诉底栏的编号 " .. seed, told["open.json"]:find(one, 1, true), told["open.json"])
  check("大纲的标题不带编号 " .. seed, self.cache.title == "app", self.cache.title)
  W.title, W.prompts, W.size = "app | " .. two .. "...", {}, 1
  W.fire("terminal.title_changed", { title = W.title })
  pass(1)
  check("换对话就跟着换 " .. seed, self.cache.sid == two and #self.cache.prompts == 0, self.cache.sid)
  W.title = "zsh"
  pass(3)
  check("退出后不再认 " .. seed, self.cache.sid == nil, self.cache.sid)
  W.codex, W.title = false, "x | " .. one .. "..."
  pass(3)
  check("别家的标题不认 " .. seed, self.cache.who ~= "codex", self.cache.who)
end
-- 没人报给 Rex 的，看底栏写来的编号；进程号对不上的是上一次运行留下的，不认
for seed = 1, 20 do
  local W, self, _, run, pass = world(seed * 3 + 1)
  W.W, W.H, W.silent, W.prompts, W.size = 30, 40, true, { "先看第一件事", "再看第二件事" }, 2
  told["seats/agent.json"] = { agent = "claude", sid = "甲", pid = 6 }
  run("create", function() self:create() end)
  pass(5)
  check("不认上一次运行的 " .. seed, self.cache.sid == nil, self.cache.sid)
  told["seats/agent.json"] = { agent = "claude", sid = "甲", pid = 7 }
  pass(150)
  check("照底栏写来的认 " .. seed, self.cache.sid == "甲" and #self.cache.prompts == 2, self.cache.sid)
  told["seats/agent.json"] = { agent = "claude", sid = "乙", pid = 7 }
  pass(3)
  check("换对话跟着换 " .. seed, self.cache.sid == "乙", self.cache.sid)
  W.silent = false
  pass(3)
  check("Rex 有登记的以登记为准 " .. seed, self.cache.sid and #self.cache.sid == 36, self.cache.sid)
  told["seats/agent.json"] = nil
end
-- 对话首尾跳转保留大纲，不改变浮出列表原有的 Home、End 选中行为。
for _, seed in ipairs{ 3, 4 } do
  local W, self, List, run, pass = world(seed)
  local old = W.types["com.youxia.outline.list"]
  check("新旧窗格共用事件和跳转", old and W.types["com.youxia.agent-dash.list"] == List and old.methods.first == List.methods.first and old.on.mouse == List.on.mouse and old.create == List.create)
  W.prompts = {}
  for i = 1, 16 do W.prompts[i] = "第 " .. i .. " 件事" end
  run("create", function() self:create() end)
  if seed == 4 then pass(8) end
  for _, name in ipairs{ "prev", "next", "first", "bottom" } do
    check("动作可绑定 " .. name, List.methods[name].title)
  end
  run("跳到第一条", function() List.methods.first.run(self) end)
  pass(8)
  check("第一条在屏上", W.off > 0 and self.cache.landed and self.cache.landed.n == 1 and not W.closed, W.off)
  run("回到底部", function() List.methods.bottom.run(self) end)
  pass(8)
  check("底部保留大纲", W.off == 0 and not W.closed, W.off)
  W.up = 0
  run("首尾连按", function() List.methods.first.run(self); List.methods.bottom.run(self) end)
  pass(8)
  check("连按取最后一个目标，不先跑完上一趟", W.up == 0 and W.off == 0 and not self.cache.busy and not W.closed, W.up)
  run("开始往上翻", function() List.methods.first.run(self) end)
  pass(0.012)
  run("翻到一半改回底部", function() List.methods.bottom.run(self) end)
  pass(2)
  check("改道后不再往上翻", W.up == 1 and W.off == 0 and not self.cache.busy, W.up)
end
-- 不显示、只管跳转的那种：提问还没读进来就按，也要跳到；没人按就自己关掉
for seed = 1, 20 do
  local W, self, List, run, pass = world(seed * 3 + 1)
  self.options = { from = "agent", hidden = true }
  W.prompts, W.size, W.shown = {}, 9, nil
  for i = 1, 9 do W.prompts[i] = "第 " .. i .. " 件事" end
  run("create", function() self:create() end)
  local presses = 1 + seed % 3
  for _ = 1, presses do run("没读完就按", function() List.methods.prev.run(self) end) end
  pass(9)
  if not self.cache.failed then
    local at = self.cache.landed and self.cache.landed.n
    -- 末屏顶上是第 7 条，头一下到它，再按一下往上一条
    check("没读完时按的要补上 " .. seed, at == 8 - presses, tostring(at) .. " 按了 " .. presses)
  end
  check("不替看不见的算用量 " .. seed, not W.metered)
  pass(200)
  check("刚用过不关 " .. seed, not W.closed)
  pass(400)
  check("闲置后关掉 " .. seed, W.closed)
end

-- 已开的窄栏以实际位置为准，左右两边都能恢复宽度、记住拖动后的宽度。
for _, left in ipairs{ true, false } do
  local W, self, _, run, pass = world(1)
  W.codex = true
  run("create", function() self:create() end)
  local a, b = { block_id = "agent" }, { block_id = "me" }
  local cut = { before = left and b or a, after = left and a or b, ratio = 0.5, direction = "horizontal" }
  W.view = { windows = { { layers = { { kind = "tiled", blocks = { a, b }, layout = { split = cut } } } } } }
  local resized
  rex.session.resize_pane = function(args) resized = args end
  self.on.session_view_changed(self)
  check("均分后恢复宽度", resized and math.abs(resized.ratio - (left and 0.2 or 0.8)) < 1e-9)
  check("恢复时分界两侧顺序", resized and resized.before_block_id == cut.before.block_id and resized.after_block_id == cut.after.block_id)
  pass(2)
  check("大纲已就绪", self.state.settled and self.cache.kind == "codex", self.cache.kind)
  resized = nil
  told["width-codex"] = nil
  self.on.session_view_changed(self)
  pass(0.6)
  check("自动均分不记", not told["width-codex"])
  cut.ratio = left and 0.27 or 0.73
  self.on.session_view_changed(self)
  pass(0.6)
  check("只记大纲自身宽度", not resized and tonumber(told["width-codex"]) == 0.27, told["width-codex"])
end

-- 第一次通知时就保持手调宽度，不能等解除放大或拖动计时器到期才调回来。
for _, left in ipairs{ true, false } do
  local W, self, _, run, pass = world(1)
  W.codex = true
  local a, b = { block_id = "agent" }, { block_id = "me" }
  local f = { block_id = "file", flavor = left and "com.superlogical.viewer.file" or "com.superlogical.fs.browser",
    rect = { left and 0.8 or 0, 0, 0.2, 1 } }
  local cut = { before = left and b or a, after = left and a or b, ratio = left and 0.2 or 0.8, direction = "horizontal" }
  local pair = { split = cut, rect = { 0, 0, 1, 1 } }
  local layer = { kind = "tiled", blocks = { a, b }, layout = pair }
  local win = { layers = { layer } }
  W.view = { windows = { win } }
  local calls = 0
  rex.session.resize_pane = function(args) cut.ratio, calls = args.ratio, calls + 1 end
  run("create", function() self:create() end)
  pass(2)
  cut.ratio = left and 0.27 or 0.73
  self.on.session_view_changed(self)
  pass(0.6)
  told["width-codex"] = nil
  win.tiled_zoomed_block_id = "agent"
  pair.rect = { left and 0 or 0.2, 0, 0.8, 1 }
  layer.blocks = { f, a, b }
  layer.layout = { split = { before = left and pair or f, after = left and f or pair } }
  self.on.session_view_changed(self)
  check("开文件栏立即恢复整页宽度", calls == 1 and math.abs((left and cut.ratio or 1-cut.ratio)*0.8 - 0.27) < 1e-9)
  win.tiled_zoomed_block_id = nil
  self.on.session_view_changed(self)
  pass(0.6)
  check("解除放大不再调宽", calls == 1 and not W.closed)
  layer.blocks, layer.layout, pair.rect = { a, b }, pair, { 0, 0, 1, 1 }
  self.on.session_view_changed(self)
  check("关文件栏立即恢复整页宽度", calls == 2 and math.abs(cut.ratio - (left and 0.27 or 0.73)) < 1e-9)
  pass(0.6)
  check("开关文件栏不改写手调宽度", not W.closed and not told["width-codex"] and calls == 2)
end

-- 先有大纲，再把文件栏包在最外层。拖动文件栏不能覆盖用户的大纲宽度。
for _, reason in ipairs{ "wide", "narrow", "split", "off" } do
  local W, self, _, run, pass = world(1)
  W.codex = true
  local a, b = { block_id = "agent" }, { block_id = "me" }
  local f = { block_id = "file", flavor = "com.superlogical.viewer.file", rect = { 0, 0, 0.2, 1 } }
  local cut = { before = a, after = b, ratio = 0.8, direction = "horizontal" }
  local pair = { split = cut, rect = { 0.2, 0, 0.8, 1 } }
  local layer = { kind = "tiled", blocks = { f, a, b }, layout = { split = { before = f, after = pair } } }
  W.view = { windows = { { layers = { layer } } } }
  rex.session.resize_pane = function(args) cut.ratio = args.ratio end
  run("create", function() self:create() end)
  pass(2)
  check("文件栏打开，大纲占整页两成", math.abs(cut.ratio - 0.75) < 0.0001)
  told["width-codex"] = nil
  local function change(n, wait)
    f.rect[3], pair.rect[1], pair.rect[3] = n, n, 1-n
    self.on.session_view_changed(self)
    pass(wait or 0.7)
  end
  change(0.4, 0.05)
  change(0.15)
  check("拖动经过超宽区不闪退", not W.closed and not told["width-codex"] and math.abs((1-cut.ratio)*0.85 - 0.2) < 0.0001)
  cut.ratio = 1 - 0.24 / 0.85
  change(0.15, 1)
  check("记住相对整个标签的宽度", tonumber(told["width-codex"]) == 0.24, told["width-codex"])
  change(0.20)
  check("文件变宽，保持手调比例", math.abs(cut.ratio - 0.7) < 0.0001)
  if reason == "wide" then change(0.29)
  elseif reason == "narrow" then W.columns = 65; self.on.resize(self); pass(0.7)
  elseif reason == "split" then table.insert(layer.blocks, { block_id = "third" }); change(0.20)
  else W.set.codex.with_files = false; change(0.20) end
  check("条件不合就收起 " .. reason, W.closed)
end

-- 所有大纲共用一次定时更新。磁盘慢时仍能开关大纲，旧状态不能盖掉新状态。
do
  local W, self, types, run, pass = world(4)
  local later, exec = store.later, rex.exec
  local writes, beats, delay, timeout = 0, 0, 0, false
  store.later = function(name, text)
    if name == "open.json" then writes = writes + 1 end
    return later(name, text)
  end
  rex.exec = function(argv, opts)
    if argv[3] ~= "renew.py" then return exec(argv, opts) end
    check("核对的是底栏文件", argv[4] == "state/open.json")
    beats = beats + 1
    if delay > 0 then rex.sleep(delay) end
    if timeout then return { code = -1, timed_out = true } end
    return exec(argv, opts)
  end
  W.W, W.H = 40, 40
  local other = setmetatable({ id = "other", options = { from = "second", side = true }, cache = {}, state = {},
    after = self.after, every = self.every, set_title = self.set_title }, { __index = types })
  run("开两个大纲", function() self:create(); other:create() end)
  pass(10)
  local initial, both = writes, told["open.json"]
  pass(11)
  check("两个大纲每轮只续一次", beats == 1 and writes == initial and both:find("second"), writes)
  delay = 3
  pass(20)
  W.fire("block_closed", { block_id = "other" })
  local latest = told["open.json"]
  check("续期途中关闭立即生效", not latest:find("second") and latest:find("agent") and writes == initial + 1)
  pass(3)
  check("过时的检查结果不触发补写", writes == initial + 1 and told["open.json"] == latest)
  delay, timeout = 0, true
  pass(20)
  check("超时不退回同步写入", beats == 3 and writes == initial + 1)
  timeout, told["open.json"] = false, nil
  pass(20)
  check("下轮重建丢失的文件", told["open.json"] == latest and writes == initial + 2)
  told["open.json"] = "broken"
  pass(20)
  check("修复损坏的文件", told["open.json"] == latest and writes == initial + 3)
  W.fire("block_closed", { block_id = "me" })
  local empty = told["open.json"]
  pass(40)
  check("最后一个关闭后立即清空，停止续期", empty == '{"panes":{}}\n' and beats == 5 and writes == initial + 4)
  store.later, rex.exec = later, exec
end

-- 告诉底栏大纲开没开：对话放大着、窗格太矮、大纲关了，都不算开着
for seed = 1, 20 do
  local W, self, _, run, pass = world(seed * 3 + 1)
  W.W, W.H = 30, 40
  local function open(want, why) check("底栏该不该空 " .. seed .. " " .. why, (told["open.json"]:find('"agent"', 1, true) ~= nil) == want, told["open.json"]) end
  local function view(zoomed)
    W.view = { windows = { { zoomed_block_id = zoomed, layers = { { kind = "tiled", blocks = { { block_id = "agent" }, { block_id = "me" } } } } } } }
    W.fire("x", {})
    run("布局变了", function() self.on.session_view_changed(self) end)
  end
  run("create", function() self:create() end)
  open(true, "一开就算")
  view("agent")
  open(true, "刚开时的放大是自己做的")
  pass(3)
  view("agent")
  open(false, "放大着")
  view(nil)
  open(true, "还原了")
  W.H = 8
  pass(2)
  open(false, "太矮")
  W.H = 40
  pass(2)
  open(true, "又高了")
  check("带着对话编号 " .. seed, told["open.json"]:find(self.cache.sid, 1, true), told["open.json"])
  W.clients = { { client_id = "电脑", info = { platform = "macos" } }, { client_id = "手机", info = { platform = "ios" } }, { client_id = "没说" } }
  local blocks = W.view.windows[1].layers[1].blocks
  local function hold(k, owner)      -- k：1 是对话那格，2 是大纲这格
    blocks[k].owner = owner
    W.fire("block_owner_changed", { block_id = blocks[k].block_id, owner = owner })
    pass(0.1)
  end
  for _, one in ipairs{ { "手机", false }, { "电脑", true }, { "手机", false }, { "没说", true }, { "手机", false }, { "已经走了", true }, { "手机", false }, { nil, true } } do
    hold(1, one[1])
    open(one[2], "归" .. tostring(one[1]))
    check("大纲这格不受影响 " .. seed, not self.cache.phone)
  end
  blocks[1].owner = "手机"
  W.fire("block_owner_changed", { block_id = "别的窗格", owner = "手机" })
  pass(0.1)
  open(true, "别的窗格换手")
  pass(25)
  open(false, "没收到消息，过一阵也会发现")
  local clients = W.clients
  blocks[1].owner, W.clients = "电脑", nil
  W.fire("block_owner_changed", { owner = "电脑" })
  pass(0.1)
  open(false, "查不到就照旧")
  W.clients = clients
  hold(1, "电脑")
  open(true, "查到了")

  -- 大纲这格在手机上看：得到焦点就是翻到了这一页，不翻回去，也不补点击
  local fixed = { model = "Opus 5.6", effort = "xhigh", level = { 4, 5 }, input = 5, output = 6, cache_read = 7, used = 8, size = 400000, cost = { { "USD", 9 } }, spend = { { 1 } }, quotas = { { left = 50, minutes = 300 } } }
  local function rings()      -- 用量每次重填：等的工夫里会被算出来的顶掉
    self.cache.usage = fixed
    W.W, W.H = 47, 40
    return table.concat(W.draw("手机"), ""):find("\226[\160-\163]") ~= nil
  end
  self.options.side = true
  W.set.claude = agents.resolve{}.claude
  local function visit(later)
    W.focused, W.clicked = 0, false
    run("焦点", function() self.on.focus(self, { focused = true }) end)
    if later then pass(1); hold(2, later) end
    pass(5)
    return W.focused, W.clicked
  end
  check("电脑上画圆环 " .. seed, rings())
  local n, clicked = visit()
  check("电脑上过几秒还焦点 " .. seed, n == 1 and clicked, n)
  hold(2, "手机")
  check("手机上也画圆环 " .. seed, rings())
  open(true, "对话那格还在电脑上")
  n, clicked = visit()
  check("手机上不翻回去 " .. seed, n == 0 and not clicked, n)
  blocks[2].owner = "电脑"
  n = visit()
  check("消息还没到也认得出已回到电脑 " .. seed, n == 1, n)
  hold(2, "手机")
  hold(2, "电脑")
  n = visit("手机")
  check("先有焦点后换手，也不翻回去 " .. seed, n == 0, n)

  -- 浮出时底栏里就有用量，只列提问；没有底栏的那家照旧写在下面
  hold(2, "电脑")
  self.options.side = nil
  check("浮出时不写用量 " .. seed, not rings())
  W.set.claude = agents.resolve{ footer = "keep" }.claude
  check("保留自己的底栏时也不写 " .. seed, not rings())
  W.set.claude = agents.resolve{ footer = false }.claude
  check("没有底栏就写在下面 " .. seed, rings())
  self.options.side = true
  W.fire("block_closed", { block_id = "me" })
  open(false, "关了")
end
-- 在手机上看着时重新载入：大纲一建好就知道
do
  local W, self, _, run, pass = world(4)
  W.W, W.H, W.clients = 30, 40, { { client_id = "手机", info = { platform = "ios" } } }
  W.view = { windows = { { layers = { { kind = "tiled", blocks = { { block_id = "agent", owner = "手机" }, { block_id = "me", owner = "手机" } } } } } } }
  run("create", function() self:create() end)
  pass(0.1)
  check("一载入就知道在手机上", not told["open.json"]:find('"agent"', 1, true) and self.cache.phone, told["open.json"])
end

-- 改名前开着的大纲：两次都说插件没了才收掉，正常的、只断了一下的都不动
do
  world(1)
  local tasks, shut, asked, blocks = {}, {}, {}, {}
  for i, id in ipairs{ "dead", "live", "blink", "shell" } do
    blocks[i] = { block_id = id, flavor = id == "shell" and "com.superlogical.terminal.shell" or "com.youxia.outline.list" }
  end
  rex.after = function(_, f) tasks[#tasks + 1] = f end
  rex.call = function(name, args)
    if name == "session.list" then return { sessions = { { session_id = "s" } } } end
    if name == "block.close" then shut[#shut + 1] = args.block_id end
  end
  rex.session.view = function() return { windows = { { window_id = "w", label = "w", layers = { { kind = "tiled", blocks = blocks } } } } } end
  rex.block.call = function(_, name, args)
    if name ~= "about" then return {} end
    local id = args.block_id
    asked[id] = (asked[id] or 0) + 1
    if id == "dead" or id == "blink" and asked[id] == 1 then return nil, "block " .. id .. " is unavailable: the plugin was removed" end
    return {}
  end
  dofile(root .. "/block.lua")
  local i = 1
  while tasks[i] and i < 20 do tasks[i](); i = i + 1 end
  check("只收失效的", table.concat(shut, " ") == "dead", table.concat(shut, " "))
  check("不问别的窗格", not asked.shell)
end

-- 载入后照设置接管底栏，动了哪几家写在大纲底部。用户看见了才开始计时，说过就不再说
for seed = 1, 12 do
  told.news = seed % 2 == 0 and "上次没人看见的" or nil
  local W, self, _, run, pass = world(seed)
  local tasks, words = {}, nil
  local exec = rex.exec
  local app = { info = { kind = "app", name = "Rex" } }
  local clients = { { info = { kind = "other", name = "Lua plugin agent-dash" } } }
  rex.call = function(name) if name == "session.list_clients" then return { clients = clients } end end
  W.view = { session_id = "s", active_window_id = "别的", windows = { { window_id = "这个", layers = { { kind = "tiled", blocks = { { block_id = "agent" }, { block_id = "me" } } } } } } }
  rex.after = function(s, f) tasks[#tasks + 1] = { s, f } end
  rex.exec = function(argv, opts)
    if argv[4] ~= "auto" then return exec(argv, opts) end
    words = table.concat(argv, " ", 5)
    return { ok = true, stdout = { taken = { "Claude Code", "Pi" }, restored = {}, failed = { "Codex：读不了" } } }
  end
  rex.settings.agents = agents.resolve{ footer = "keep", agents = { claude = { footer = true }, codex = false, pi = { footer = false } } }
  local kind = rex.block_type
  rex.block_type = function(...) local made = kind(...); setmetatable(self, { __index = made }); return made end
  dofile(root .. "/block.lua")
  run("create", function() self:create() end)
  local n = #tasks
  for i = 1, n do tasks[i][2]() end
  check("照设置接管", words == "claude=ours codex=skip antigravity=keep pi=skip", words)
  for _, size in ipairs{ { 28, 40 }, { 37, 24 }, { 60, 14 }, { 20, 9 } } do
    W.W, W.H = size[1], size[2]
    local drawn = table.concat(W.draw("提示"), ""):gsub("%s", "")
    check("说接管了哪几家", drawn:find("已接管底栏：ClaudeCode", 1, true) or drawn:find("读取会话记录失败", 1, true) or size[2] < 10, drawn)      -- 出了错先说错在哪
    pass(1)
  end
  local function says()
    W.W, W.H = 37, 40
    local t = table.concat(W.draw("提示"), ""):gsub("%s", "")
    return t:find("已接管底栏", 1, true) and true or t:find("读取会话记录失败", 1, true) and "出错" or false, t
  end
  local function wait(s, want, why)
    for _ = 1, s do pass(1); says() end
    local got, t = says()
    check(why, got == want or got == "出错", t)
  end
  wait(400, true, "没人连着，一直留着")
  check("没人看见，文件也留着", told.news and told.news:find("已接管底栏：Claude Code、Pi", 1, true), told.news)
  check("上次没说完的接着说", seed % 2 == 1 or told.news:find("上次没人看见的", 1, true) == 1, told.news)
  clients[2] = app
  wait(400, true, "在别的标签里，也留着")
  check("文件还在", told.news)
  W.view.active_window_id = "这个"
  wait(60, true, "看见以后再留一阵")
  check("说过了，重新载入不再说", (told.news or "") == "" or select(1, says()) == "出错", told.news)
  wait(260, false, "过一阵撤掉")
  wait(300, false, "不再出现")
end

print(count .. " 项，失败 " .. fails)

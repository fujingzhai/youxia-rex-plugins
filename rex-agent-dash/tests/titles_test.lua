-- 标题里的会话编号怎么认、怎么藏。用假的 Rex 随机换标题、改名、切焦点、重新载入，停手后名字都要对。
-- luajit tests/titles_test.lua [起始种子] [场数]
local root = arg[0]:match("^(.*)/tests/") or "."
local first, runs = tonumber(arg[1]) or 1, tonumber(arg[2]) or 200
local fails, count, shown = 0, 0, {}
local function check(name, ok, info)      -- 同一类失败只列三个
  count = count + 1
  if ok then return end
  fails = fails + 1
  shown[name] = (shown[name] or 0) + 1
  if shown[name] <= 3 then print("失败 " .. name .. "  " .. tostring(info or "")) end
end
local unpack = table.unpack or unpack
local names = assert(loadfile(root .. "/names.lua"))("rex-agent-dash.names")

local A, B = "01a29f69-cc77-77a0-bbd8-46a60", "01a29f69-cc77-77a0-bbd8-46b18"
for _, case in ipairs{
  { "修登录 | app | " .. A .. "...", A, "修登录 | app" },
  { "⠋ 修登录 | app | " .. A .. "...", A, "修登录 | app" },
  { "⠹ app | " .. A .. "...", A, "app" },
  { "[ . ] Action Required | app | " .. A .. "...", A, "[ ! ] Action Required | app" },
  { "[ ! ] Action Required | app | " .. A .. "...", A, "[ ! ] Action Required | app" },
  { A .. "5632169", A .. "5632169", "\226\160\128" },
  { A .. "... | app", A, "app" },
  { "a | " .. A .. "... | b", A, "a | b" },
  { "⠐ 别家的标题", nil, "⠐ 别家的标题" },
  { "~/x/" .. A .. "5632169", nil, "~/x/" .. A .. "5632169" },      -- 路径里的不算
  { "x | 550e8400-e29b-41d4-a716-44665...", nil, "x | 550e8400-e29b-41d4-a716-44665..." },      -- 不是 Codex 的编号
  { "", nil, "\226\160\128" }, { nil, nil, "\226\160\128" },
} do
  check("认编号", (names.split(case[1])) == case[2], tostring(case[1]) .. " → " .. tostring((names.split(case[1]))))
  check("去编号", names.of(case[1]) == case[3], tostring(case[1]) .. " → " .. names.of(case[1]))
end

local TITLES = { "修登录 | app | " .. A .. "...", "⠋ 修登录 | app | " .. A .. "...", "⠙ 修登录 | app | " .. A .. "...", "app | " .. B .. "...", B .. "...", "zsh", "" }
local CLEAN = { "修登录 | app", "修登录 | app", "修登录 | app", "app", "Codex" }

for seed = first, first + runs - 1 do
  math.randomseed(seed)
  local R = math.random
  local now, tasks, on, disk, sets = 0, {}, {}, nil, 0
  local windows, titles, by_user, widths, columns = {}, {}, {}, {}, {}
  local function spawn(at, f, ...) tasks[#tasks + 1] = { at = at, co = coroutine.create(f), args = { ... } } end
  local function emit(name, block, e)
    for _, f in ipairs(on[name] or {}) do spawn(now + 0.01, f, { session_id = "s", block_id = block }, e or {}) end
  end
  local function pass(seconds)
    local limit = now + seconds
    while true do
      local k
      for i, t in ipairs(tasks) do if t.at <= limit and (not k or t.at < tasks[k].at) then k = i end end
      if not k then break end
      local t = table.remove(tasks, k)
      now = math.max(now, t.at)
      local ok, wait = coroutine.resume(t.co, unpack(t.args or {}))
      t.args = nil
      check("报错", ok, seed .. " " .. tostring(wait))
      if ok and coroutine.status(t.co) ~= "dead" then t.at = now + (wait or 0); tasks[#tasks + 1] = t end
    end
    now = limit
  end
  local function nap() coroutine.yield(R() * 0.2) end
  for i = 1, 3 do
    local tail = ("%08d"):format(i)
    windows[i] = { window_id = "window:" .. tail, label = "Window " .. tail, blocks = {} }
    for k = 1, i == 3 and 2 or 1 do
      local id = "block:" .. ("%04d%04d"):format(i, k)
      windows[i].blocks[k] = { block_id = id, label = "shell", flavor = "com.superlogical.terminal.shell", creator_name = "com.superlogical.terminal" }
      titles[id] = "zsh"
      widths[id] = 80
    end
    windows[i].blocks[#windows[i].blocks + 1] = { block_id = "outline" .. i, label = "大纲", flavor = "com.youxia.agent-dash.list", creator_name = "com.youxia.agent-dash" }
    windows[i].focused_block_id = windows[i].blocks[1].block_id
  end
  local function find(id) for _, w in ipairs(windows) do for _, b in ipairs(w.blocks) do if b.block_id == id then return b end end end end
  local function view()
    local out = {}
    for i, w in ipairs(windows) do
      local blocks = {}
      for k, b in ipairs(w.blocks) do blocks[k] = {}; for x, y in pairs(b) do blocks[k][x] = y end end
      out[i] = { window_id = w.window_id, label = w.label, focused_block_id = w.focused_block_id, layers = { { kind = "tiled", blocks = blocks } } }
    end
    return { windows = out }
  end
  local function start()
    tasks, on = {}, {}
    rex = {
      on = function(name, f) on[name] = on[name] or {}; table.insert(on[name], f) end,
      after = function(s, f) spawn(now + s, f) end, time = { monotonic = function() return now end },
      json = { encode = function(t) local c = {}; for k, v in pairs(t) do c[k] = type(v) == "number" and v or { name = v.name, old = v.old } end; return c end, decode = function(t) return t end },
      call = function() nap(); return { sessions = { { session_id = "s" } } } end,
      block = { call = function(_, method, at)
        if method == "size" then return { columns = widths[at.block_id] } end
        nap(); return { title = titles[at.block_id] }
      end },
      session = {
        view = function() local v = view(); nap(); return v end,
        set_block_label = function(at) nap(); sets = sets + 1; find(at.block_id).label = at.label; emit("session_view_changed") end,
        set_window_label = function(at)
          nap()
          sets = sets + 1
          for _, w in ipairs(windows) do if w.window_id == at.window_id then w.label = at.label ~= "" and at.label or "Window " .. at.window_id:sub(-8) end end
          emit("session_view_changed")
        end,
      },
    }
    package.loaded["rex-agent-dash.names"], package.loaded["rex-agent-dash.store"] = names, {
      read = function() return disk end, later = function(file, t)
        if file == "columns.json" then columns = t else disk = t end
      end }
    assert(loadfile(root .. "/titles.lua"))("rex-agent-dash.titles").start(function(id) return id:find("^outline") and windows[tonumber(id:sub(-1))].blocks[1].block_id or nil end)
  end
  start()
  pass(2)
  for _ = 1, 30 do
    local act, w = R(10), windows[R(3)]
    local b = w.blocks[R(#w.blocks - 1)]
    if act <= 6 then
      titles[b.block_id] = TITLES[R(#TITLES)]
      emit("terminal.title_changed", b.block_id, { title = titles[b.block_id] })
    elseif act <= 8 then w.focused_block_id = w.blocks[R(#w.blocks)].block_id; emit("session_view_changed")
    elseif act == 9 and seed % 2 == 0 then      -- 用户自己改名
      pass(3)
      local one = R(2) == 1 and w or b
      one.label, by_user[one] = "我起的", true
      emit("session_view_changed")
      pass(3)
    elseif act == 10 then pass(3); start() end      -- 重新载入
    pass(R() * R(0, 2))
  end
  pass(5)
  local expected = {}
  for block, title in pairs(titles) do
    local id = names.split(title)
    if id then expected[id] = widths[block] end
  end
  for _, id in ipairs{ A, B } do check("按会话记列数", columns[id] == expected[id], seed) end
  local function clean(id) for i, t in ipairs(TITLES) do if t == titles[id] then return CLEAN[i] end end end
  for i, w in ipairs(windows) do
    local focus = w.focused_block_id:find("^outline") and w.blocks[1].block_id or w.focused_block_id
    check("标签的名字", w.label == (by_user[w] and "我起的" or clean(focus) or "Window " .. w.window_id:sub(-8)), seed .. " " .. w.label .. " / " .. titles[focus])
    for k = 1, #w.blocks - 1 do
      local b = w.blocks[k]
      check("窗格的名字", b.label == (by_user[b] and "我起的" or clean(b.block_id) or "shell"), seed .. " " .. b.label .. " / " .. titles[b.block_id])
    end
    check("别人的窗格不动", w.blocks[#w.blocks].label == "大纲", seed)
  end
  local before = sets      -- 干活时标题一直在转，名字不跟着改
  local b = windows[1].blocks[1]
  if not by_user[b] and not by_user[windows[1]] then
    windows[1].focused_block_id = b.block_id
    emit("terminal.title_changed", b.block_id, { title = TITLES[1] })
    pass(2)
    before = sets
    for i = 1, 40 do emit("terminal.title_changed", b.block_id, { title = TITLES[2 + i % 2] }); pass(0.1) end
    check("转圈时不改名", sets == before, seed .. " " .. sets - before)
  end
  if seed == first then
    local x, y = windows[3].blocks[1].block_id, windows[3].blocks[2].block_id
    for block in pairs(titles) do emit("terminal.title_changed", block, { title = "zsh" }) end
    pass(1)
    for _, block in ipairs{ x, y } do emit("terminal.title_changed", block, { title = A }) end
    pass(1)
    check("同一会话两处打开", columns[A] == 80)
    for n = 79, 39, -1 do emit("terminal.size_changed", x, { columns = n }) end
    pass(1)
    check("拖窄后按较窄处排", columns[A] == 39)
    emit("terminal.title_changed", x, { title = B })
    pass(1)
    check("只换编号不换名字", columns[A] == 80 and columns[B] == 39)
    emit("block_closed", x)
    pass(1)
    check("关窗格不留旧宽度", columns[B] == nil and columns[A] == 80)
  end
end
print(count .. " 项，失败 " .. fails)
os.exit(fails == 0 and 0 or 1)

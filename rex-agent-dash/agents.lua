-- 支持哪几家 agent，setup 里写的设置对每家各是什么样
local ROOT = (... or "rex-agent-dash.agents"):match("^(.*)%.")
local status = require(ROOT .. ".status")

local M = {}

M.LIST = { "claude", "codex", "antigravity", "pi" }
local APPS = { ["claude-code"] = "claude", codex = "codex", antigravity = "antigravity", pi = "pi" }      -- Rex 里的叫法

-- 只能整体设的几项
local GLOBAL = { key = true, prev = true, next = true, first = true, bottom = true, float = true, single_click = true, prices = true, python = true, agents = true }

local function fail(where, want) error("rex-agent-dash：" .. where .. " " .. want, 0) end

local function names(list)
  local out = {}
  for name in pairs(list) do out[#out + 1] = tostring(name) end
  table.sort(out)
  return table.concat(out, "、")
end

local function flag(v, _, where)
  if type(v) ~= "boolean" then fail(where, "要写 true 或 false") end
  return v
end

local function one_of(...)
  local all = {}
  for _, v in ipairs{ ... } do all[v] = true end
  return function(v, _, where)
    if not all[v] then fail(where, "可写的是 " .. names(all)) end
    return v
  end
end

-- 写了哪几样就改哪几样，其余照旧
local function patch(known, check)
  return function(v, old, where)
    if type(v) ~= "table" then fail(where, "要写成表") end
    local out = {}
    for name, was in pairs(old) do out[name] = was end
    for name, x in pairs(v) do
      if known[name] == nil then fail(where, "里不认识 " .. tostring(name) .. "，可写的是 " .. names(known)) end
      out[name] = check(x, old[name], where .. "." .. name)
    end
    return out
  end
end

local function word(v, _, where)
  if type(v) ~= "string" or v:find("[%c]") then fail(where, "要写成一小段文字") end
  return v
end

local function levels(v, old, where)
  local ok = type(v) == "table" and #v == #old
  for i = 1, ok and #v or 0 do ok = ok and type(v[i]) == "number" and (i == 1 or v[i] > v[i - 1]) end
  if not ok then fail(where, "要写成 " .. #old .. " 个从小到大的数") end
  return v
end

local function color_ok(v, where)
  if type(v) ~= "string" or not v:find("^#%x%x%x%x%x%x$") then fail(where, "要写成 #rrggbb") end
  return v
end
local function color(v, old, where)
  if type(old) == "table" then      -- 模型名：几个颜色从左到右渐变，只写一个就是单色
    local list = type(v) == "table" and v or { v }
    if #list == 0 then fail(where, "至少写一个颜色") end
    for i, x in ipairs(list) do color_ok(x, where .. "[" .. i .. "]") end
    return list
  end
  return color_ok(v, where)
end

-- 显示哪些：列出名称是只要这些；写成 名称 = false／true 是在原来的基础上增减；整个写 false 是都不要
local function show(v, old, where)
  local out = {}
  if type(v) == "boolean" then
    for name in pairs(status.SHOW) do out[name] = v end
    return out
  end
  if type(v) ~= "table" then fail(where, "要写成表、true 或 false") end
  for name in pairs(status.SHOW) do out[name] = #v == 0 and old[name] or false end
  for k, x in pairs(v) do
    local name, on = k, x
    if type(k) == "number" then name, on = x, true end
    if status.SHOW[name] == nil then fail(where, "里不认识 " .. tostring(name) .. "，可写的是 " .. names(status.SHOW)) end
    out[name] = flag(on, nil, where .. "." .. name)
  end
  return out
end

-- 深浅两套一起改，或在 dark、light 里分别改
local function colors(v, old, where)
  if type(v) ~= "table" then fail(where, "要写成表") end
  local both, out = {}, {}
  for name, x in pairs(v) do if name ~= "dark" and name ~= "light" then both[name] = x end end
  local change = patch(old.dark, color)
  for _, side in ipairs{ "dark", "light" } do out[side] = change(v[side] or {}, change(both, old[side], where), where .. "." .. side) end
  return out
end

-- 查额度的命令：一行 shell 命令，或程序和参数分开写成表
local function command(v, _, where)
  local list = type(v) == "table" and v or { v }
  if v == false then return false end
  for _, w in ipairs(list) do if type(w) ~= "string" or w == "" then list = {} break end end
  if #list == 0 then fail(where, "要写成命令，如 \"my-quota --json\" 或 { \"my-quota\", \"--json\" }，或写 false") end
  return v
end

local FILES = { max_width = 0.2, min_agent_cols = 80 }
local function with_files(v, old, where)
  if v == false then return false end
  if v == true then return FILES end
  if type(v) ~= "table" then fail(where, "要写 true、false 或表") end
  local out = {}
  for k, value in pairs(old or FILES) do out[k] = value end
  for k, value in pairs(v) do
    if not FILES[k] then fail(where, "里不认识 " .. tostring(k)) end
    if k == "max_width" then
      if type(value) ~= "number" or not (value > 0 and value < 1) then fail(where .. ".max_width", "要写大于 0、小于 1 的比例") end
    elseif type(value) ~= "number" or value % 1 ~= 0 or value < 1 then
      fail(where .. ".min_agent_cols", "要写正整数")
    end
    out[k] = value
  end
  return out
end

-- 每一项：默认值、怎么读
local OPTIONS = {
  with_files = { FILES, with_files },
  always_open = { true, flag }, footer = { true, one_of(true, false, "keep") },
  side = { "right", one_of("left", "right") },
  width = { 0.2, function(v, _, where)
    if type(v) ~= "number" or v < 0.05 or v > 0.6 then fail(where, "要写占标签宽度的比例，0.05 到 0.6") end
    return v
  end },
  time = { true, flag }, count = { true, flag }, arrows = { true, flag },
  lines = { 2, function(v, _, where)
    if type(v) ~= "number" or v % 1 ~= 0 or v < 1 or v > 9 then fail(where, "要写 1 到 9 的整数") end
    return v
  end },
  show = { status.SHOW, show },
  gauge = { "ring", one_of("ring", "cells", "text") },
  quota = { "left", one_of("left", "used") },
  quota_command = { false, command },
  quota_every = { 60, function(v, _, where)
    if type(v) ~= "number" or v < 30 then fail(where, "要写秒数，至少 30") end
    return v
  end },
  context = { "left", one_of("left", "used") },
  effort = { "bar", one_of("bar", "text") },
  labels = { status.LABELS, patch(status.LABELS, word) },
  names = { {}, function(v, old, where)
    if type(v) ~= "table" then fail(where, "要写成表") end
    local out = {}
    for name, was in pairs(old) do out[name] = was end
    for name, x in pairs(v) do out[name] = word(x, nil, where .. "." .. tostring(name)) end
    return out
  end },
  levels = { status.LEVELS, patch(status.LEVELS, levels) },
  colors = { status.COLORS, colors },
}

M.GLOBAL, M.OPTIONS = GLOBAL, OPTIONS

local function read(options, base, where)
  local out = {}
  for name, o in pairs(OPTIONS) do
    if options[name] == nil then out[name] = base[name] else out[name] = o[2](options[name], base[name], where .. name) end
  end
  return out
end

-- setup 里写的 → 每家实际生效的；false 是对这家不起作用
function M.resolve(options)
  for name in pairs(options) do
    if not GLOBAL[name] and not OPTIONS[name] then fail("不认识的设置", tostring(name) .. "，名称见 README 的「设置」") end
  end
  for _, name in ipairs{ "key", "prev", "next", "first", "bottom" } do
    local key = options[name]
    if key ~= nil and key ~= false and type(key) ~= "string" then fail(name, "要写成快捷键，如 \"alt+cmd+o\"，或写 false") end
  end
  local function number(name, low, high, want)
    local v = options[name]
    if v ~= nil and (type(v) ~= "number" or v < low or v > high) then fail(name, want) end
  end
  number("float", 20, 200, "要写列数，20 到 200")
  if options.single_click ~= nil then flag(options.single_click, nil, "single_click") end
  if options.prices ~= nil and type(options.prices) ~= "table" then fail("prices", "要写成表") end
  for model, p in pairs(options.prices or {}) do
    local ok = type(model) == "string" and type(p) == "table"
    if ok and p.input == nil and p.output == nil then ok = type(p.cache_minutes) == "number"      -- 只写缓存能留多久
    else ok = ok and type(p.input) == "number" and type(p.output) == "number" end
    if not ok then
      fail("prices 里 " .. tostring(model), "的单价要写成 { input = 数, output = 数, … }，或只写 { cache_minutes = 数 }")
    end
  end
  local default = {}
  for name, o in pairs(OPTIONS) do default[name] = o[1] end
  local base, own, out = read(options, default, ""), options.agents or {}, {}
  if type(own) ~= "table" then fail("agents", "要写成表") end
  local known = {}
  for _, who in ipairs(M.LIST) do known[who] = true end
  for who, mine in pairs(own) do
    if not known[who] then fail("agents 里不认识", tostring(who) .. "，可写的是 " .. table.concat(M.LIST, "、")) end
    if type(mine) == "table" then
      for name in pairs(mine) do
        if not OPTIONS[name] then fail("agents." .. who, "里不能写 " .. tostring(name) .. "，可写的是 " .. names(OPTIONS)) end
      end
    elseif type(mine) ~= "boolean" then fail("agents." .. who, "要写 false，或写成表") end
  end
  for _, who in ipairs(M.LIST) do
    local mine = own[who]
    out[who] = mine ~= false and read(type(mine) == "table" and mine or {}, base, "agents." .. who .. ".") or false
  end
  out[""] = read({ show = { workspace = base.show.workspace } }, setmetatable({ show = show(false) }, { __index = base }), "")      -- 还没认出是哪家
  return out
end

-- 窗格里现在是哪家、在哪个目录、进程号；没有给 false，查不到给 nil。
-- 有的 agent 退出时不清理自己报过的状态，所以还要看报状态的进程在不在前台
function M.present(block_id, session_id)
  local function ask(name) return rex.block.call("com.superlogical.terminal", name, { session_id = session_id, block_id = block_id }) end
  local states, process = ask("program_status"), ask("process")
  if not states or not process then return nil end
  local alive = {}
  if process.foreground then alive[process.foreground.pid or 0] = true end
  for _, p in ipairs(process.ancestors or {}) do alive[p.pid or 0] = true end
  for _, r in ipairs(states.records or {}) do
    local who = APPS[r.effective_app or r.app or ""]
    if who and r.owner and alive[r.owner.pid] then return who, process.foreground and process.foreground.cwd, r.owner.pid end
  end
  return false
end

-- 正连着的 iPhone 和 iPad：{ 客户端编号 = true }；查不到给 nil。
-- 在哪台设备上看，窗格就归哪台（窗格的 owner）：手机点开就接过去，回到电脑的窗口又收回来
function M.phones()
  local got = rex.call("client.list", {})
  if not got then return nil end
  local out = {}
  for _, one in ipairs(got.clients or {}) do
    if one.info and one.info.platform == "ios" then out[one.client_id] = true end
  end
  return out
end

return M

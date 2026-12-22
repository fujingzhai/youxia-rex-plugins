-- 支持哪几家 agent、各用哪些设置
local ROOT = (... or "rex-session-outline.agents"):match("^(.*)%.")
local status = require(ROOT .. ".status")

local M = {}

M.LIST = { "claude", "codex", "antigravity", "pi" }
local APPS = { ["claude-code"] = "claude", codex = "codex", antigravity = "antigravity", pi = "pi" }      -- Rex 里的叫法

-- 可以按家单独设的几项
local CHECK = {
  always_open = function(v) return type(v) == "boolean" end,
  time = function(v) return type(v) == "boolean" end,
  gauge = function(v) return v == "ring" or v == "cells" end,
  status = function(v)
    if type(v) == "boolean" then return true end
    for _, name in ipairs(type(v) == "table" and v or { false }) do if not status.KNOWN[name] then return false end end
    return true
  end,
}
local DEFAULT = { always_open = true, time = true, gauge = "ring", status = true }

local function pick(options, name, where)
  local v = options[name]
  if v == nil then return nil end
  if not CHECK[name](v) then error("rex-session-outline：" .. where .. name .. " 的值不对，见 README 的「设置」", 0) end
  return v
end

-- setup 里写的 → 每家实际生效的；false 是对这家不起作用
function M.resolve(options)
  local base, out = {}, {}
  for name in pairs(CHECK) do
    local v = pick(options, name, "")
    if v == nil then base[name] = DEFAULT[name] else base[name] = v end
  end
  for model, p in pairs(options.prices or {}) do
    if type(model) ~= "string" or type(p) ~= "table" or type(p.input) ~= "number" or type(p.output) ~= "number" then
      error("rex-session-outline：prices 里 " .. tostring(model) .. " 的单价要写成 { input = 数, output = 数, … }", 0)
    end
  end
  local own = options.agents or {}
  for who in pairs(own) do
    local known = false
    for _, name in ipairs(M.LIST) do known = known or name == who end
    if not known then error("rex-session-outline：agents 里不认识 " .. tostring(who) .. "，可写的是 " .. table.concat(M.LIST, "、"), 0) end
  end
  for _, who in ipairs(M.LIST) do
    local mine = own[who]
    if mine == nil or mine == true then mine = {} end
    out[who] = mine and {} or false
    for name in pairs(mine and CHECK or {}) do
      local v = pick(mine, name, "agents." .. who .. " 的 ")
      if v == nil then v = base[name] end
      if name == "status" then v = who ~= "pi" and status.chosen(v) or {} end      -- Pi 自带底栏
      out[who][name] = v
    end
  end
  return out
end

-- 窗格里现在是哪家；没有给 false，查不到给 nil。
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
    if who and r.owner and alive[r.owner.pid] then return who, process.foreground and process.foreground.cwd end
  end
  return false
end

return M

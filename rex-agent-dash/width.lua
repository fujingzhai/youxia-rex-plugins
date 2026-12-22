-- 窄栏占标签宽度的比例：用户拖动分界后记下来，以后照用。每家 agent 各记各的
local ROOT = (... or "rex-agent-dash.width"):match("^(.*)%.")
local store = require(ROOT .. ".store")

local M = {}

local MIN, MAX = 0.08, 0.6

local function read(name)
  local v = tonumber(((store.read(name) or ""):match("^[^\n]*")))
  return v and v >= MIN and v <= MAX and v or nil
end

function M.load(who)
  return who and read("width-" .. who) or read("width")      -- width 是 0.11 以前各家共用的那一份
end

function M.save(who, v)
  if v < MIN or v > MAX then return end
  store.write("width-" .. who, ("%.4f\n"):format(v))
end

return M

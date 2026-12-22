-- 窄栏占标签宽度的比例：用户拖动分界后记下来，以后照用。每家 agent 各记各的
local M = {}

local MIN, MAX = 0.08, 0.6

local function dir()
  local state = os.getenv("XDG_STATE_HOME")
  if not state or state == "" then state = (os.getenv("HOME") or "") .. "/.local/state" end
  return state .. "/rex-session-outline"
end

local function read(name)
  local f = io.open(dir() .. "/" .. name)
  if not f then return nil end
  local v = tonumber((f:read("*l")))
  f:close()
  return v and v >= MIN and v <= MAX and v or nil
end

function M.load(who)
  return who and read("width-" .. who) or read("width")      -- width 是 0.11 以前各家共用的那一份
end

function M.save(who, v)
  if v < MIN or v > MAX then return end
  rex.exec({ "/bin/mkdir", "-p", dir() }, { timeout = 2 })
  local f = io.open(dir() .. "/width-" .. who, "w")
  if f then f:write(("%.4f\n"):format(v)); f:close() end
end

return M

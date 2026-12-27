-- 插件自己的文件都放在这里。窗格记住的宽度、写给底栏看的状态和设置
local ROOT = (... or "rex-agent-dash.store"):match("^(.*)%.")
local M = {}

local function home()
  local state = os.getenv("XDG_STATE_HOME")
  if not state or state == "" then state = (os.getenv("HOME") or "") .. "/.local/state" end
  return state
end

-- 插件文件夹里某个文件的位置
function M.script(name)
  local at = ROOT:gsub("%.", "/") .. "/" .. name
  for template in package.path:gmatch("[^;]+") do
    local path = template:gsub("%?.*$", "") .. at
    local f = io.open(path)
    if f then f:close(); return path end
  end
end

function M.dir() return home() .. "/rex-agent-dash" end

function M.read(name)
  local f = io.open(M.dir() .. "/" .. name)
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

-- 先写草稿再改名，别人读到的总是完整的一份
function M.write(name, text)
  local path = M.dir() .. "/" .. name
  local f = io.open(path .. ".new", "w")
  if not f then
    rex.exec({ "/bin/mkdir", "-p", M.dir() }, { timeout = 2 })
    f = io.open(path .. ".new", "w")
  end
  if not f then return false end
  f:write(text)
  f:close()
  return os.rename(path .. ".new", path) ~= nil
end

-- 窗格运行中的写入都走这里：排好队由外面的命令写，磁盘再慢也不占窗格的时间（见 block.lua 的 look）。
-- 同名的只写最新一份，没写成过几秒再试
local SAVE = 'mkdir -p "$1" && cat > "$1/$2.new" && mv -f "$1/$2.new" "$1/$2"'
local AGAIN, STUCK = 5, 30
local queue, busy = {}, 0      -- busy：到这个时刻还没写完，就当那次出了错，另起一次
local function flush()
  local now = rex.time.monotonic
  while next(queue) do
    busy = now() + STUCK
    local name, text = next(queue)
    local r = rex.exec({ "/bin/sh", "-c", SAVE, "sh", M.dir(), name }, { stdin = text, timeout = 10 })
    if not (r and r.ok) then rex.after(AGAIN, flush); return end
    if queue[name] == text then queue[name] = nil end      -- 写的工夫里又有新的，接着写
  end
  busy = 0
end

function M.later(name, text)
  queue[name] = text
  local now = rex.time.monotonic()
  if now < busy then return end
  busy = now + STUCK
  rex.after(0, flush)
end

-- 0.11 以前插件叫 rex-session-outline，文件夹还没有就把旧的改名接着用
os.rename(home() .. "/rex-session-outline", M.dir())

return M

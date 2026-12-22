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

function M.remove(name) os.remove(M.dir() .. "/" .. name) end

-- 0.11 以前插件叫 rex-session-outline，文件夹还没有就把旧的改名接着用
os.rename(home() .. "/rex-session-outline", M.dir())

return M

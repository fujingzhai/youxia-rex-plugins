-- 把大纲开成窄栏。按快捷键打开和自动常驻都走这里
local ROOT = (... or "rex-agent-dash.dock"):match("^(.*)%.")
local names = require(ROOT .. ".names")
local width = require(ROOT .. ".width")

local M = { CREATOR = "com.youxia.agent-dash", LEGACY = "com.youxia.outline" }
M.FLAVOR = M.CREATOR .. ".list"
M.OLD_FLAVOR = M.LEGACY .. ".list"
local MAIN = 80            -- 分出窄栏后，对话至少要留这么多列
M.MAIN = MAIN
local SHARE = 0.2          -- 收窄时，窄栏至少留标签宽度的这么多

-- Rex 按原类型恢复窗格，调用旧窗格的方法时也要用它原来的名字。
function M.creator(b)
  if b.host then return end
  if b.flavor == M.FLAVOR then return M.CREATOR end
  if b.flavor == M.OLD_FLAVOR then return M.LEGACY end
end

-- 会话记录和底栏状态都在本机。-H 的远端窗格另有文件系统。
function M.local_shell(b)
  return not b.host and b.flavor == "com.superlogical.terminal.shell"
end

function M.layout(session_id, from, share, auto)
  local got = rex.block.call("com.superlogical.terminal", "title", { session_id = session_id, block_id = from })
  local title = names.of(got and got.title)
  return rex.layout.block{
    flavor = M.FLAVOR, label = title,
    options = { from = from, side = share ~= nil or nil, share = share, title = title, auto = auto },
  }
end

-- 这家 agent 的窄栏该占多少；放不下时返回 nil。记住的宽度在这个窗口里放不下就先收窄，最窄到两成。
-- 手机上（phone）对话和大纲各占一页，谁也不挤谁，总放得下
function M.share(cols, who, wish, phone)
  local share = width.load(who) or wish
  if phone then return share end
  share = math.max(math.min(share, SHARE), math.min(share, 1 - MAIN / cols))
  return cols * (1 - share) >= MAIN - 0.01 and share or nil
end

-- App 的“自动均分窗格”会把新分栏改成对半，还弹一条提示，但不动放大着的标签。
-- 所以先放大对话，在它背后分栏，等 App 画完再还原。按标签放大，不会动焦点和当前标签。
-- 手机上（ios）不放大：一放一缩会让页面跳一下。比例万一被电脑上的 App 均分了，大纲自己会调回来
function M.open(session_id, window_id, from, share, side, nap, yield, ios)
  local left = side == "left"      -- Rex 的 ratio 始终是左边窗格所占的比例
  local function zoom(on) rex.session.zoom_block{ session_id = session_id, window_id = window_id, zoomed = on } end
  local layout = M.layout(session_id, from, share, yield)
  if not ios then zoom(true) end
  local got, err = rex.session.new_split{
    session_id = session_id, anchor_id = from, layout = layout,
    direction = "horizontal", side = left and "before" or "after", ratio = left and share or 1 - share, focus = false,
  }
  -- 窗格的大小由创建它的一方定。自动打开时那是插件进程，不交出来，App 就一直按 80×24 显示，还提示被别人占着
  if got and yield then rex.session.disown_block{ session_id = session_id, block_ids = got.block_ids } end
  if not ios then
    nap(0.15)
    zoom(false)
  end
  return got, err
end

return M

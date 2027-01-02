-- 常驻：一个本机 agent 可带一个文件边栏。always_open = false 时不载入。
-- 随插件进程一直运行，靠 Rex 的事件得知变化，不定时查询
local ROOT = (... or "rex-agent-dash.always"):match("^(.*)%.")
local dock = require(ROOT .. ".dock")
local kinds = require(ROOT .. ".agents")

local M = {}
local WAIT = 0.3           -- 有动静后等这么久再看，一连串变化只看一次
local STUCK = 10           -- 一遍看了这么久还没完，当它出了错，不再等
local GONE = 1             -- agent 不见了，过这么久再确认一次才收起
local BACK = 20            -- Rex 重启后 agent 要过几秒才接回来，等这么久还没有，才当它退出了
local PHONE = 60           -- iPhone 和 iPad 都报 ios；对话不足这么多列的当作手机，一次只显示一格

local agents = {}          -- 认出过 agent 的窗格；"before" 是插件重新载入之前认出的，这次还没见到
local owner = {}           -- 窄栏 → 它旁边的对话
local mine = {}            -- 自动打开的窄栏
local closed = {}          -- 已经关了的窄栏
local leaving = {}         -- 自己要收起的窄栏；不在这里却关了的，是用户关的
local hidden = {}          -- 用户收起过大纲的窗格，不再自动打开，直到用户自己再打开
local gone = {}            -- 从什么时候起看不到 agent 了
local opened = {}          -- 各窗格最近几次自动打开的时间
local away = {}            -- 大纲是在手机上打开的，还没在电脑上看过的窗格
local waiting, looking = {}, {}

local function terminal(session_id, block_id, name)
  return rex.block.call("com.superlogical.terminal", name, { session_id = session_id, block_id = block_id })
end

-- 窗格是不是正在 iPhone 或 iPad 上看；查不到给 nil
local function on_ios(size)
  local phones = kinds.phones()
  return phones and (phones[size.owner or ""] or false)
end

-- 手机上打开的大纲，回到电脑后对话还剩多少列。刚交回来时大小还是手机的，等电脑报来自己的才算数；没报给 nil
local function returned(session_id, pane)
  local size = terminal(session_id, pane, "size")
  if not size or not size.owner or on_ios(size) ~= false then return nil end
  for _, d in ipairs(size.desired or {}) do
    if d.client_id == size.owner then return d.columns end
  end
end

local visit
local function soon(session_id, delay)
  if not session_id or waiting[session_id] then return end      -- 已经排上了
  waiting[session_id] = true
  rex.after(delay or WAIT, function()
    waiting[session_id] = nil
    local now = rex.time.monotonic()
    if now < (looking[session_id] or 0) then return soon(session_id) end      -- 上一遍还没看完
    looking[session_id] = now + STUCK
    visit(session_id)
    looking[session_id] = nil
  end)
end

-- 反复开了又关，多半是哪里不对，就不再试
local function too_often(block_id)
  local now, list = rex.time.monotonic(), opened[block_id] or {}
  while list[1] and now - list[1] > 10 do table.remove(list, 1) end
  list[#list + 1] = now
  opened[block_id] = list
  return #list > 5
end

-- 看一个标签，该开就开、该收就收。动过手就返回 true，手上的视图已经旧了
local function look_at(session_id, w)
  local pane, file, outline
  for _, layer in ipairs(w.layers or {}) do
    local tiled = layer.kind == "tiled"
    for _, b in ipairs(layer.blocks or {}) do
      if dock.creator(b) then
        if not tiled then return end      -- 已经浮出了一个
        outline = b.block_id
      elseif tiled then
        if dock.local_shell(b) and not pane then pane = b.block_id
        elseif not file then
          file = dock.file(layer, b)
          if not file then return end
        else return end
      end
    end
  end
  if outline and closed[outline] then return true end      -- 视图比消息旧，重看
  if not pane then return end
  if outline then owner[outline] = pane
  elseif hidden[pane] then return
  else      -- 刚关或刚开，消息还没到；到了会再来看
    for _, from in pairs(owner) do if from == pane then return end end
  end

  local here = kinds.present(pane, session_id)
  if here == nil then return end
  local own = here and (rex.settings.agents or {})[here]
  local wanted = own and own.always_open      -- 没设成不常驻，也没对这家关掉
  if here then agents[pane] = true end
  if outline then
    local now = rex.time.monotonic()
    local columns = here and away[pane] and returned(session_id, pane)
    if columns then away[pane] = nil end
    local minimum = file and own and own.with_files and own.with_files.min_agent_cols or dock.MAIN
    if columns and columns < minimum then      -- 电脑的窗口放不下
      leaving[outline] = true
      rex.call("block.close", { session_id = session_id, block_id = outline })
      return true
    end
    if here and (own == false or not wanted and mine[outline]) then      -- 原地换成了不常驻的一家，或改了设置
      leaving[outline] = true
      rex.call("block.close", { session_id = session_id, block_id = outline })
      return true
    elseif here or not agents[pane] then gone[pane] = nil
    elseif not gone[pane] then
      gone[pane] = now
      rex.after(agents[pane] == "before" and BACK or GONE, function() soon(session_id, 0) end)
    elseif now - gone[pane] > (agents[pane] == "before" and BACK or GONE) * 0.9 then      -- agent 退出了，大纲也收起
      agents[pane], leaving[outline] = nil, true
      gone[pane] = nil
      rex.call("block.close", { session_id = session_id, block_id = outline })
      return true
    end
    return
  end
  if not here then agents[pane] = nil; return end
  if not wanted then return end
  -- 焦点在浮动窗格上，或标签正放大着，都先不动；情况一变会再来看
  if w.focused_block_id ~= pane and not (file and w.focused_block_id == file.id) then return end
  if w.zoomed_block_id or w.tiled_zoomed_block_id then return end
  local size = terminal(session_id, pane, "size")
  if not size then return end
  local ios = on_ios(size)
  local phone = ios and size.columns < PHONE
  local share, span = dock.share(size.columns, here, own.width, phone, file, own.with_files)
  if not share then return end
  away[pane] = phone or nil
  if too_often(pane) or not dock.open(session_id, w.window_id, pane, share, own.side, rex.sleep, true, ios, span) then hidden[pane] = true end
  return true
end

function visit(session_id)
  local view = rex.session.view{ session_id = session_id }
  for _, w in ipairs(view and view.windows or {}) do
    if look_at(session_id, w) then return soon(session_id, 0) end
  end
end

local function all()
  local got = rex.call("session.list", {})
  for _, s in ipairs(got and got.sessions or {}) do soon(s.session_id) end
end

-- 窄栏开了，或重新载入后接着用，不论是谁开的。auto：是自动打开的，不是用户按的；met：旁边的窗格里有过 agent
function M.opened(outline, from, auto, met)
  if met and not agents[from] then
    agents[from] = "before"
    rex.after(0, all)
  end
  mine[outline] = auto
  for id, other in pairs(owner) do if other == from then owner[id] = nil end end
  owner[outline], hidden[from] = from, nil
end

-- 窄栏要自己收起，不算用户关的
function M.leaving(outline)
  leaving[outline] = true
end

function M.start()
  local function on(name, wanted)
    rex.on(name, function(ctx, e)
      if not wanted or wanted(e.block_id or ctx.block_id) then soon(ctx.session_id) end
    end)
  end
  local function known(id) return agents[id] end
  local function unknown(id) return not agents[id] end
  on("session_view_changed")
  on("terminal.program_status_changed", unknown)
  on("terminal.program_status_removed", known)
  on("terminal.process_changed", known)
  on("terminal.size_changed", known)
  rex.on("block_closed", function(ctx, e)
    local id = e.block_id or ctx.block_id
    local from = owner[id]
    if from and not leaving[id] then hidden[from] = true end
    closed[id] = from ~= nil or nil
    owner[id], mine[id], leaving[id], agents[id], hidden[id], gone[id], opened[id], away[id] = nil, nil, nil, nil, nil, nil, nil, nil
    soon(ctx.session_id)
  end)
  rex.after(0, all)      -- 载入时已经开着的
end

return M

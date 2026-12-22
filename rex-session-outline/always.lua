-- 常驻：标签里只有一个 agent 窗格时，自动在右侧开着大纲。只在 always_open = true 时载入。
-- 随插件进程一直运行，靠 Rex 的事件得知变化，不定时查询
local ROOT = (... or "rex-session-outline.always"):match("^(.*)%.")
local dock = require(ROOT .. ".dock")

local M = {}
local WAIT = 0.3           -- 有动静后等这么久再看，一连串变化只看一次
local STUCK = 10           -- 一遍看了这么久还没完，当它出了错，不再等
local GONE = 1             -- agent 不见了，过这么久再确认一次才收起
local APPS = { ["claude-code"] = true, codex = true, antigravity = true, pi = true }

local agents = {}          -- 认出过 agent 的窗格
local owner = {}           -- 窄栏 → 它旁边的对话
local closed = {}          -- 已经关了的窄栏
local leaving = {}         -- 自己要收起的窄栏；不在这里却关了的，是用户关的
local hidden = {}          -- 用户收起过大纲的窗格，不再自动打开，直到用户自己再打开
local gone = {}            -- 从什么时候起看不到 agent 了
local opened = {}          -- 各窗格最近几次自动打开的时间
local waiting, looking = {}, {}

local function terminal(session_id, block_id, name)
  return rex.block.call("com.superlogical.terminal", name, { session_id = session_id, block_id = block_id })
end

-- 窗格里现在有没有 agent；查不到时返回 nil。
-- 有的 agent 退出时不清理自己报过的状态，所以还要看报状态的进程在不在前台
local function present(session_id, block_id)
  local status, process = terminal(session_id, block_id, "program_status"), terminal(session_id, block_id, "process")
  if not status or not process then return nil end
  local alive = {}
  if process.foreground then alive[process.foreground.pid or 0] = true end
  for _, p in ipairs(process.ancestors or {}) do alive[p.pid or 0] = true end
  for _, r in ipairs(status.records or {}) do
    if APPS[r.effective_app or r.app or ""] and r.owner and alive[r.owner.pid] then return true end
  end
  return false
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
  local pane, panes, outline = nil, 0, nil
  for _, layer in ipairs(w.layers or {}) do
    local tiled = layer.kind == "tiled"
    for _, b in ipairs(layer.blocks or {}) do
      if b.flavor == dock.FLAVOR then
        if not tiled then return end      -- 已经浮出了一个
        outline = b.block_id
      elseif tiled then pane, panes = b.block_id, panes + 1 end
    end
  end
  if outline and closed[outline] then return true end      -- 视图比消息旧，重看
  if panes ~= 1 then return end
  if outline then owner[outline] = pane
  elseif hidden[pane] then return
  else      -- 刚关或刚开，消息还没到；到了会再来看
    for _, from in pairs(owner) do if from == pane then return end end
  end

  local here = present(session_id, pane)
  if here == nil then return end
  if here then agents[pane] = true end
  if outline then
    local now = rex.time.monotonic()
    if here or not agents[pane] then gone[pane] = nil
    elseif not gone[pane] then
      gone[pane] = now
      rex.after(GONE, function() soon(session_id, 0) end)
    elseif now - gone[pane] > GONE * 0.9 then      -- agent 退出了，大纲也收起
      agents[pane], leaving[outline] = nil, true
      gone[pane] = nil
      rex.call("block.close", { session_id = session_id, block_id = outline })
      return true
    end
    return
  end
  if not here then agents[pane] = nil; return end
  -- 焦点在浮动窗格上，或标签正放大着，都先不动；情况一变会再来看
  if w.focused_block_id ~= pane or w.zoomed_block_id or w.tiled_zoomed_block_id then return end
  local size = terminal(session_id, pane, "size")
  local share = size and dock.share(size.columns, rex.settings.width)
  if not share then return end
  if too_often(pane) or not dock.open(session_id, w.window_id, pane, share, rex.sleep, true) then hidden[pane] = true end
  return true
end

function visit(session_id)
  local view = rex.session.view{ session_id = session_id }
  for _, w in ipairs(view and view.windows or {}) do
    if look_at(session_id, w) then return soon(session_id, 0) end
  end
end

-- 窄栏开了，不论是谁开的
function M.opened(outline, from)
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
    owner[id], leaving[id], agents[id], hidden[id], gone[id], opened[id] = nil, nil, nil, nil, nil, nil
    soon(ctx.session_id)
  end)
  rex.after(0, function()      -- 载入时已经开着的
    local got = rex.call("session.list", {})
    for _, s in ipairs(got and got.sessions or {}) do soon(s.session_id) end
  end)
end

return M

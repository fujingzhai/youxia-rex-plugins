-- rex-session-outline：当前这场 agent 对话的大纲。平时是右侧一条窄栏，标签已分栏或太窄时改为浮出。
-- 用法（~/.config/rex/init.lua）：require("youxia-rex-plugins.rex-session-outline").setup()

local NAME = ... or "rex-session-outline"      -- 自己的模块名，随安装位置而变
local dock = require(NAME .. ".dock")
local agents = require(NAME .. ".agents")
local seek = require(NAME .. ".seek")

local M = {}
local FLOAT, BOTH = 38, 72      -- 浮出时的列数；后者是旁边还要显示用量时

-- 某个窗格在标签里的位置 {x, y, w, h}，按标签大小的比例
local function rect_of(node, id)
  if not node then return nil end
  if node.block_id == id then return node.rect end
  local s = node.split
  return s and (rect_of(s.before, id) or rect_of(s.after, id))
end

-- 按键时所在的标签：{ 已开的大纲, 平铺窗格数, 所在窗格的位置 }
local function look(session_id, block_id)
  local view = rex.session.view{ session_id = session_id }
  for _, w in ipairs(view and view.windows or {}) do
    local found = { panes = 0 }
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == block_id then found.here = true end
        if b.flavor == dock.FLAVOR then found.open = b.block_id
        elseif layer.kind == "tiled" then found.panes = found.panes + 1 end
      end
      if layer.kind == "tiled" then found.rect = rect_of(layer.layout, block_id) end
    end
    if found.here then found.window_id = w.window_id; return found end
  end
end

-- 大纲对着哪个窗格、是哪家 agent
local function target(outline)
  local about = rex.block.call("com.youxia.outline", "about", { block_id = outline }) or {}
  return about.from, about.who
end

-- 旁边没有大纲时，起一个不放进窗口的来跳转，闲置一阵会自己关掉
local spare, making = {}, {}      -- agent 窗格 → 替它跳转的大纲
local function stand_in(session_id, from)
  local id = spare[from]
  if id and rex.block.call("com.youxia.outline", "about", { session_id = session_id, block_id = id }) then return id end
  if making[from] then return nil end      -- 连按时上一下还没起好
  making[from] = true
  local got = rex.session.new_block{
    session_id = session_id, flavor = dock.FLAVOR, label = "对话大纲", options = { from = from, hidden = true } }
  spare[from], making[from] = got and got.block_id, nil
  return spare[from]
end

-- 上一条、下一条，大纲开没开着都行。返回 false 表示这个键不归大纲管：不是 agent、设成了不起作用，或 agent 自己正要用
local function step(ctx, name, each)
  local at = look(ctx.session_id, ctx.block_id)
  if not at then return false end
  local from, outline = ctx.block_id, nil
  if at.open then
    local beside = target(at.open)
    if at.open == ctx.block_id then from = beside end
    if from == beside then outline = at.open end
  end
  local who = from and agents.present(from, ctx.session_id)
  if not outline and not (who and each[who]) then return false end
  if who == "codex" or who == "pi" then
    local got = rex.block.call("com.superlogical.terminal", "format", {
      block_id = from, format = "text", area = { from = { tag = "active", x = 0, y = 0 } } })
    if seek.claims(got and got.content, who, name) then return false end
  end
  outline = outline or stand_in(ctx.session_id, from)
  if outline then rex.block.call("com.youxia.outline", name, { session_id = ctx.session_id, block_id = outline }) end
  return true
end

local function nap(seconds) rex.exec({ "/bin/sleep", tostring(seconds) }, { timeout = 2 }) end

function M.setup(options)
  options = options or {}
  local each = agents.resolve(options)
  local always = false
  for _, own in pairs(each) do always = always or own and own.always_open end
  rex.plugin{
    name = "session-outline",
    module = NAME .. ".block",
    settings = {
      module = NAME, python = options.python or "python3", width = options.width, always_open = always,
      single_click = options.single_click ~= false, agents = each, prices = options.prices,
    },
  }
  rex.action{
    name = "session_outline",
    title = "对话大纲",
    description = "在右侧列出当前这场对话的提问，点一条就跳到原处；再按一次收起。",
    category = "Agents",
    run = function(ctx)
      local at = look(ctx.session_id, ctx.block_id)
      if not at then return end
      if at.open then
        local from = target(at.open)
        rex.call("block.close", { session_id = ctx.session_id, block_id = at.open })
        if at.open == ctx.block_id or from == ctx.block_id then
          if from and at.open == ctx.block_id then
            rex.session.focus_block{ session_id = ctx.session_id, block_id = from }
          end
          return
        end
      end

      local who = agents.present(ctx.block_id, ctx.session_id)
      local own = who and each[who]
      if own == false then return end      -- 设成了对这家不起作用
      local size = rex.block.call("com.superlogical.terminal", "size", { block_id = ctx.block_id })
      local cols = size and size.columns or 80
      local share = dock.share(cols, options.width)
      if at.panes == 1 and at.rect and share then
        local _, err = dock.open(ctx.session_id, at.window_id, ctx.block_id, share, nap)
        if err then error(err, 0) end
        return
      end
      local r = at.rect or { 0, 0, 1, 1 }
      local wide = own and #own.status > 0 and BOTH or FLOAT
      local w, h = math.min(r[3] * 0.9, r[3] * wide / cols), r[4] * 0.7
      local _, err = rex.session.new_layer{
        session_id = ctx.session_id, window_id = at.window_id, focus = true, layout = dock.layout(ctx.session_id, ctx.block_id),
        bounds = { r[1] + (r[3] - w) / 2, r[2] + (r[4] - h) / 2, w, h },      -- agent 窗格的正中
      }
      if err then error(err, 0) end
    end,
  }
  if options.key ~= false then rex.bind(options.key or "alt+cmd+o", "session_outline") end
  for name, title in pairs{ prev = "上一条提问", next = "下一条提问" } do
    local key = options[name]
    if key == nil then key = name == "prev" and "alt+up" or "alt+down" end
    rex.action{
      name = "session_outline_" .. name, title = "对话大纲：" .. title, category = "Agents", repeats = true,
      run = function(ctx)
        if not step(ctx, name, each) and key then      -- 不归大纲管，就把键原样交给窗格里的程序
          rex.block.call("com.superlogical.terminal", "input", { block_id = ctx.block_id, parts = { { key = key } } })
        end
      end,
    }
    if key then rex.bind(key, "session_outline_" .. name) end
  end
end

return M

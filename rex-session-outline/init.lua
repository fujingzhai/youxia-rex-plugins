-- rex-session-outline：当前这场 agent 对话的大纲。平时是右侧一条窄栏，标签已分栏或太窄时改为浮出。
-- 用法（~/.config/rex/init.lua）：require("rex-session-outline").setup{ key = "alt+cmd+o" }

local M = {}
local FLAVOR = "com.youxia.outline.list"
local MAIN = 80            -- 分出窄栏后，对话至少要留这么多列，不够就浮出
local FLOAT = 38           -- 浮出时的列数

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
        if b.flavor == FLAVOR then found.open = b.block_id
        elseif layer.kind == "tiled" then found.panes = found.panes + 1 end
      end
      if layer.kind == "tiled" then found.rect = rect_of(layer.layout, block_id) end
    end
    if found.here then found.window_id = w.window_id; return found end
  end
end

-- 大纲对着哪个窗格
local function target(outline)
  local about = rex.block.call("com.youxia.outline", "about", { block_id = outline })
  return about and about.from
end

-- 上一条、下一条。只在大纲开着时接管，否则把键原样留给窗格里的程序
local function step(name)
  return function(ctx)
    local at = look(ctx.session_id, ctx.block_id)
    if not at or not at.open then return false end
    local from = target(at.open)
    if at.open ~= ctx.block_id and from ~= ctx.block_id then return false end
    if name == "prev" then      -- Codex 和 Pi 用同一个键取回排队的消息，有排队时让给它们
      local got = rex.block.call("com.superlogical.terminal", "format", {
        block_id = from, format = "text", area = { from = { tag = "active", x = 0, y = 0 } } })
      if got and (got.content or ""):sub(-2500):find("queued message", 1, true) then return false end
    end
    rex.block.call("com.youxia.outline", name, { block_id = at.open })
    return true
  end
end

function M.setup(options)
  options = options or {}
  local share = options.width or 0.2
  rex.plugin{
    name = "session-outline",
    module = "rex-session-outline.block",
    settings = { python = options.python or "python3" },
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

      local size = rex.block.call("com.superlogical.terminal", "size", { block_id = ctx.block_id })
      local cols = size and size.columns or 80
      local side = at.panes == 1 and cols * (1 - share) >= MAIN
      local layout = rex.layout.block{
        flavor = FLAVOR,
        options = { from = ctx.block_id, side = side, share = side and share or nil },
      }
      local _, err
      if side then
        _, err = rex.session.new_split{
          session_id = ctx.session_id, anchor_id = ctx.block_id,
          direction = "horizontal", side = "after", ratio = 1 - share, focus = false, layout = layout,
        }
      else
        local r = at.rect or { 0, 0, 1, 1 }
        local w = math.min(r[3] * 0.9, r[3] * FLOAT / cols)
        _, err = rex.session.new_layer{
          session_id = ctx.session_id, window_id = at.window_id, focus = true, layout = layout,
          bounds = { r[1] + r[3] - w - r[3] / cols, r[2] + r[4] * 0.04, w, r[4] * 0.7 },
        }
      end
      if err then error(err, 0) end
    end,
  }
  if options.key ~= false then rex.bind(options.key or "alt+cmd+o", "session_outline") end
  if options.prev ~= false then rex.bind(options.prev or "alt+up", step("prev")) end
  if options.next ~= false then rex.bind(options.next or "alt+down", step("next")) end
end

return M

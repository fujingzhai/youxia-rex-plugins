-- rex-session-outline：当前这场 agent 对话的大纲。平时是右侧一条窄栏，标签已分栏或太窄时改为浮出。
-- 用法（~/.config/rex/init.lua）：require("youxia-rex-plugins.rex-session-outline").setup()

local NAME = ... or "rex-session-outline"      -- 自己的模块名，随安装位置而变
local names = require(NAME .. ".names")
local width = require(NAME .. ".width")

local M = {}
local FLAVOR = "com.youxia.outline.list"
local MAIN = 80            -- 分出窄栏后，对话至少要留这么多列，不够就浮出
local SHARE = 0.2          -- 窄栏默认占标签宽度的比例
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

-- 大纲对着哪个窗格、是哪家 agent
local function target(outline)
  local about = rex.block.call("com.youxia.outline", "about", { block_id = outline }) or {}
  return about.from, about.who
end

-- 上一条、下一条。返回 false 表示这个键不归大纲管：没开大纲，或有排队的消息
local function step(ctx, name)
  local at = look(ctx.session_id, ctx.block_id)
  if not at or not at.open then return false end
  local from, who = target(at.open)
  if at.open ~= ctx.block_id and from ~= ctx.block_id then return false end
  if name == "prev" and (who == "codex" or who == "pi") then      -- 这两家用同一个键取回排队的消息，有排队时让给它们
    local got = rex.block.call("com.superlogical.terminal", "format", {
      block_id = from, format = "text", area = { from = { tag = "active", x = 0, y = 0 } } })
    if got and (got.content or ""):sub(-2500):find("queued message", 1, true) then return false end
  end
  rex.block.call("com.youxia.outline", name, { block_id = at.open })
  return true
end

-- App 的“自动均分窗格”会把新分栏改成对半，还弹一条提示。开窄栏的这一下先停掉它，开好马上恢复。
-- 只在按键或命令面板触发时这样做：命令行让 App 代为执行时，App 腾不出手改设置，会互相等到超时
local BALANCE = "client.setting.interface.splits_focus.autobalance"
local function balanced(ctx)
  if not ctx.client_id or ctx.origin == "api" then return false end
  local got = rex.exec({ "/usr/bin/defaults", "read", "com.superlogical.rex", "Workspace.balancesSplitsOnCreation" }, { timeout = 2 })
  return got ~= nil and not (got.stdout or ""):find("^0")      -- 没写过这一项就是默认的开
end

function M.setup(options)
  options = options or {}
  local function layout(from, share)
    local got = rex.block.call("com.superlogical.terminal", "title", { block_id = from })
    local title = names.of(got and got.title)
    return rex.layout.block{
      flavor = FLAVOR, label = title,
      options = { from = from, side = share ~= nil or nil, share = share, title = title },
    }
  end
  rex.plugin{
    name = "session-outline",
    module = NAME .. ".block",
    settings = { module = NAME, python = options.python or "python3", single_click = options.single_click ~= false, time = options.time ~= false },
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
      local share = width.load() or options.width or SHARE
      -- 记住的宽度在这个窗口里放不下时先收窄，窄到默认宽度还放不下才浮出
      share = math.max(math.min(share, SHARE), math.min(share, 1 - MAIN / cols))
      if at.panes == 1 and cols * (1 - share) >= MAIN - 0.01 then
        local pause = balanced(ctx)
        if pause then rex.client.perform{ action = BALANCE, args = { value = false } } end
        local _, err = rex.session.new_split{
          session_id = ctx.session_id, anchor_id = ctx.block_id, layout = layout(ctx.block_id, share),
          direction = "horizontal", side = "after", ratio = 1 - share, focus = false,
        }
        if pause then
          rex.exec({ "/bin/sleep", "0.15" }, { timeout = 2 })      -- 等 App 画完再恢复
          rex.client.perform{ action = BALANCE, args = { value = true } }
        end
        if err then error(err, 0) end
        return
      end
      local r = at.rect or { 0, 0, 1, 1 }
      local w, h = math.min(r[3] * 0.9, r[3] * FLOAT / cols), r[4] * 0.7
      local _, err = rex.session.new_layer{
        session_id = ctx.session_id, window_id = at.window_id, focus = true, layout = layout(ctx.block_id),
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
        if not step(ctx, name) and key then      -- 不归大纲管，就把键原样交给窗格里的程序
          rex.block.call("com.superlogical.terminal", "input", { block_id = ctx.block_id, parts = { { key = key } } })
        end
      end,
    }
    if key then rex.bind(key, "session_outline_" .. name) end
  end
end

return M

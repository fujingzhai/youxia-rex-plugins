-- rex-session-outline：按快捷键浮出所有 agent 的提问列表，选一条就跳到原处。
-- 用法（~/.config/rex/init.lua）：require("rex-session-outline").setup{ key = "alt+cmd+o" }

local M = {}
local FLAVOR = "com.youxia.outline.list"

local function opened(session_id)
  local listed = rex.session.list_blocks{ session_id = session_id }
  for _, b in ipairs(listed and listed.blocks or {}) do
    if b.flavor == FLAVOR then return b.layer_id end
  end
end

function M.setup(options)
  options = options or {}
  rex.plugin{
    name = "session-outline",
    module = "rex-session-outline.block",
    settings = { python = options.python or "python3" },
  }
  rex.action{
    name = "session_outline",
    title = "对话大纲",
    description = "列出所有 agent 的提问，选一条就跳到原处；再按一次收起。",
    category = "Agents",
    run = function(ctx)
      local layer = opened(ctx.session_id)
      if layer then
        rex.session.close_layer{ session_id = ctx.session_id, layer_id = layer }
        return
      end
      local _, err = rex.session.new_layer{
        session_id = ctx.session_id,
        bounds = options.bounds or { 0.15, 0.1, 0.7, 0.8 },
        focus = true,
        layout = rex.layout.block{
          flavor = FLAVOR,
          options = { client_id = ctx.client_id or "", from = ctx.block_id or "" },
        },
      }
      if err then error(err, 0) end
    end,
  }
  if options.key ~= false then rex.bind(options.key or "alt+cmd+o", "session_outline") end
end

return M

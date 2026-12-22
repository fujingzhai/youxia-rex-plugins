-- Rex 拿不到 Codex 的会话编号，只能让 Codex 写在窗格标题里（见 takeover.py）。
-- 标题里有编号的窗格和标签，由这里起个去掉编号的名字；标题不带编号了，就还原成跟着标题走。
-- 用户自己起过名字的不动。随插件进程一直运行
local ROOT = (... or "rex-agent-dash.titles"):match("^(.*)%.")
local names = require(ROOT .. ".names")
local store = require(ROOT .. ".store")

local M = {}
local WAIT = 0.1           -- 有动静后等这么久再看，一连串变化只看一次
local STUCK = 10           -- 一遍看了这么久还没完，当它出了错，不再等
local TERMINAL = "com.superlogical.terminal"
local FILE = "labels.json"

local wanted = {}          -- 终端窗格 → 去掉编号的标题；标题里没有编号的不记
local given                -- 窗格或标签 → { name = 起的名字, old = 原来的名字 }。存盘，重新载入后还认得出是自己起的
local waiting, looking = {}, {}

-- 记下窗格的新标题，返回该起的名字变没变
local function note(block_id, title)
  local name = names.split(title) and names.of(title) or nil
  if name == names.of("") then name = "Codex" end
  local changed = wanted[block_id] ~= name
  wanted[block_id] = name
  return changed
end

-- 该叫什么就叫什么。plain：现在是不是 Rex 给的默认名；reset：还原成什么
local function put(id, label, name, plain, reset, set)
  local had = given[id]
  if had and label ~= had.name then given[id], had = nil, nil end      -- 用户改过了
  if name == (had and had.name) or not had and not plain then return end
  given[id] = name and { name = name, old = had and had.old or label } or nil
  set(name or reset or had.old)
  store.write(FILE, rex.json.encode(given))
end

local function visit(session_id, beside)
  local view = rex.session.view{ session_id = session_id }
  for _, w in ipairs(view and view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.creator_name == TERMINAL then
          local plain = b.label == (b.flavor or ""):match("[^.]*$") or b.label == "Block " .. b.block_id:sub(-8)
          put(b.block_id, b.label, wanted[b.block_id], plain, nil, function(label)
            rex.session.set_block_label{ session_id = session_id, block_id = b.block_id, label = label }
          end)
        end
      end
    end
    local focus = w.focused_block_id      -- 标签显示的是焦点窗格的标题；焦点在大纲上时，算它旁边的对话
    put(w.window_id, w.label, wanted[focus and beside(focus) or focus or ""], w.label == "Window " .. w.window_id:sub(-8), "", function(label)
      rex.session.set_window_label{ session_id = session_id, window_id = w.window_id, label = label }
    end)
  end
end

-- beside：大纲 → 它对着的窗格
function M.start(beside)
  local text = store.read(FILE)
  given = text and rex.json.decode(text) or {}
  local soon
  function soon(session_id)
    if not session_id or waiting[session_id] then return end
    waiting[session_id] = true
    rex.after(WAIT, function()
      waiting[session_id] = nil
      local now = rex.time.monotonic()
      if now < (looking[session_id] or 0) then return soon(session_id) end      -- 一遍一遍来，不然会把自己刚起的名字当成用户改的
      looking[session_id] = now + STUCK
      visit(session_id, beside)
      looking[session_id] = nil
    end)
  end
  rex.on("terminal.title_changed", function(ctx, e)
    if note(e.block_id or ctx.block_id, e.title) then soon(ctx.session_id) end
  end)
  rex.on("session_view_changed", function(ctx) if next(wanted) or next(given) then soon(ctx.session_id) end end)
  rex.on("block_closed", function(ctx, e) wanted[e.block_id or ctx.block_id] = nil end)
  rex.after(0, function()      -- 载入时已经开着的；已经关掉的不再记
    local got, alive = rex.call("session.list", {}), {}
    for _, s in ipairs(got and got.sessions or {}) do
      local view = rex.session.view{ session_id = s.session_id }
      for _, w in ipairs(view and view.windows or {}) do
        alive[w.window_id] = true
        for _, layer in ipairs(w.layers or {}) do
          for _, b in ipairs(layer.blocks or {}) do
            alive[b.block_id] = true
            if b.creator_name == TERMINAL then
              local title = rex.block.call(TERMINAL, "title", { session_id = s.session_id, block_id = b.block_id })
              if title then note(b.block_id, title.title) end
            end
          end
        end
      end
      if next(wanted) or next(given) then soon(s.session_id) end
    end
    for id in pairs(given) do if not alive[id] then given[id] = nil end end
  end)
end

return M

-- 大纲窗格：列出一场对话的提问，高亮正在读的，点一条就滚过去。由 init.lua 声明，Rex 在单独的进程里运行。

local fold = require("rex-session-outline.fold").fold
local seek = require("rex-session-outline.seek")
local names = require("rex-session-outline.names")

local PYTHON = (rex.settings or {}).python or "python3"
local LOOK = 0.35        -- 多久看一眼对话滚到了哪里
local CHECK = 1.2        -- 多久查一次有没有换对话、有没有新提问
local LINGER = 3         -- 焦点落在窄栏上又没有下文时，过几秒还给对话
local HEAD = 2           -- 顶上留给 ▲▼ 和计数的行数

local style = rex.tui.style
local dim, warn = style{ dim = true }, style{ fg = "red" }
local accent, mark = style{ fg = "yellow" }, style{ fg = "yellow", bold = true }
local chosen = style{ reverse = true }

-- 续接命令里的程序名 → 哪家
local PROGRAMS = {
  { "claude", "claude" }, { "codex", "codex" }, { "agent%-terminal", "codex" },
  { "agy", "antigravity" }, { "antigravity", "antigravity" }, { "pi", "pi" },
}

local function script()
  for template in package.path:gmatch("[^;]+") do
    local path = template:gsub("%?.*$", "") .. "rex-session-outline/collect.py"
    local f = io.open(path)
    if f then f:close(); return path end
  end
end

local function size_of(path)
  local f = path and io.open(path, "rb")
  if not f then return nil end
  local n = f:seek("end")
  f:close()
  return n
end

local List = rex.block_type({
  name = "com.youxia.outline.list",
  title = "对话大纲",
  description = "当前这场对话的提问，点一条就滚到原处。",
})

-- 对着的那个 agent 窗格
local function agent(self, name, args)
  args = args or {}
  args.block_id = self.options.from
  return rex.block.call("com.superlogical.terminal", name, args)
end

local function screen(self)
  local got = agent(self, "format", { format = "text", area = { from = { tag = "active", x = 0, y = 0 } } })
  if not got then return nil end
  local lines = {}
  for line in ((got.content or "") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  return lines, got.content
end

-- 是哪家的哪场对话：看窗格上报给 Rex 的续接命令
local function identify(self)
  local got = agent(self, "program_resume_records")
  local best
  for _, r in ipairs(got and got.records or {}) do
    if not best or r.chosen then best = r end
  end
  local sid, who
  for _, word in ipairs(best and best.command or {}) do
    sid = word:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") or sid
    local name = word:match("([^/]+)$") or word
    for _, p in ipairs(PROGRAMS) do
      if not who and (name:find("^" .. p[1] .. "$") or name:find("^" .. p[1] .. "[%-%.]")) then who = p[2] end
    end
  end
  if sid and who then return who, sid end
end

-- 标题与 agent 窗格一致：顶栏显示的是 label，焦点在大纲上时标签页显示的是 title
local function entitle(self)
  local got = agent(self, "title")
  if not got then return end
  local title = names.of(got.title)
  if title ~= self.cache.title then
    self.cache.title = title
    self:set_title(title)
    rex.session.set_block_label{ block_id = self.id, label = title }
  end
end

-- 对话换了或记录变长了，就重读提问
local function refresh(self)
  local c, now = self.cache, rex.time.monotonic()
  entitle(self)
  local who, sid = identify(self)
  if sid ~= c.sid then
    c.who, c.sid, c.path, c.size, c.prompts, c.keys, c.at, c.pick, c.landed = who, sid, nil, nil, {}, {}, nil, nil, nil
    c.again = 0
  end
  if not sid then return end
  local size = size_of(c.path)
  if (c.path and size == c.size) or now < (c.again or 0) then return end
  local r, err = rex.exec({ PYTHON, "-I", script() or "collect.py", who, sid }, { timeout = 15 })
  local took = rex.time.monotonic() - now
  c.again = rex.time.monotonic() + math.max(2, took * 20)     -- 越长的对话读得越稀，不占电脑
  if not (r and r.ok) then c.note = "读取会话记录失败：" .. tostring(err or r and r.stderr); return end
  local got = rex.json.decode(r.stdout) or {}
  if got.error then return end
  c.path, c.size, c.prompts, c.keys = got.path, size or size_of(got.path), got.prompts, {}
  for i, q in ipairs(c.prompts) do c.keys[i] = seek.canon(q.line) end
  c.seen = nil
end

-- 看对话滚到了哪里
local function follow(self)
  local c = self.cache
  if c.busy then return end
  local lines, raw = screen(self)
  if not lines then      -- 对着的窗格没了，自己也收起
    c.gone = (c.gone or 0) + 1
    if c.gone >= 3 then self:close() end
    return
  end
  c.gone = 0
  if raw == c.seen then return end
  c.seen = raw
  local was = c.at
  c.at = seek.reading(lines, c.keys or {}, c.who, was)
  if not (was and c.at and was.from == c.at.from and was.to == c.at.to) then c.top = nil end
end

-- 自己在标签里的处境：对话还在不在旁边、平铺着几个别的窗格、分界在哪
local function around(self)
  local view = rex.session.view{}
  local function border(node)      -- 直接把自己分出来的那条分界
    local cut = node and node.split
    if not cut then return nil end
    if cut.after and cut.after.block_id == self.id then return cut.ratio end
    return border(cut.before) or border(cut.after)
  end
  for _, w in ipairs(view and view.windows or {}) do
    local mine, at = false, { panes = 0 }
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == self.id then mine = true
        else
          if b.block_id == self.options.from then at.from = true end
          if layer.kind == "tiled" then at.panes = at.panes + 1 end
        end
      end
      if layer.kind == "tiled" then at.ratio = border(layer.layout) end
    end
    if mine then return at end
  end
end

-- 布局一变就看看自己还该不该在：对话关了或挪走了、标签又分了栏，都立刻收起
local function settle(self)
  local at, share = around(self), self.options.share
  if not at then return end
  if not at.from or self.options.side and at.panes > 1 then return self:close() end
  -- 刚打开时比例若被 Rex 的“自动均分窗格”改掉，就调回来；之后听凭用户自己拖
  if share and at.ratio and not self.state.settled and math.abs(at.ratio - (1 - share)) > 0.02 then
    rex.session.resize_pane{
      direction = "horizontal", before_block_id = self.options.from, after_block_id = self.id, ratio = 1 - share,
    }
  end
end

function List:create()
  self.cache.prompts, self.cache.keys = {}, {}
  if self.options.title then self:set_title(self.options.title) end
  self:after(1.5, function(me) me.state.settled, me.cache.sized = true, true end)
  self:after(0.01, function(me)
    refresh(me)
    follow(me)
    me:every(LOOK, follow)
    me:every(CHECK, refresh)
  end)
end

local function back(self)
  rex.session.focus_block{ block_id = self.options.from }
end

-- 滚到第 n 条；n 比总数大就是滚到底部。stay：浮出时跳完也不收起
local function jump(self, n, stay)
  local c = self.cache
  if c.busy or not n or #c.prompts == 0 then return end
  c.busy, c.note, c.pick = n, nil, nil
  self:after(0.01, function(me)
    local size = agent(me, "size") or {}
    local x, y = math.floor((size.columns or 80) / 2), math.floor((size.rows or 24) / 3)
    local done, why = seek.run({
      screen = function() return (screen(me)) end,
      wheel = function(up, k)
        agent(me, "write", { data = ("\27[<%d;%d;%dM"):format(up and 64 or 65, x, y):rep(k) })
      end,
      sleep = rex.sleep,
      now = rex.time.monotonic,
    }, c.keys, n, c.who)
    local more = c.next
    c.busy, c.seen, c.next = nil, nil, nil
    if done and more and more ~= n then return jump(me, more, stay) end
    c.landed = nil
    if done then
      if n <= #c.prompts then
        c.at = { from = n, to = n, row = 4, low = 4, seen = true, hinted = c.at and c.at.hinted }
      end
      if not me.options.side and not stay then
        back(me)
        return me:close()
      end
    else
      c.note = why
      me:after(5, function(m) if m.cache.note == why then m.cache.note = nil end end)
    end
    follow(me)
    if done and n <= #c.prompts and c.at then c.landed = { n = n, from = c.at.from, to = c.at.to, row = c.at.row } end
  end)
end

-- 刚跳到的那条；对话又滚动过就不算了
local function held(self)
  local at, l = self.cache.at, self.cache.landed
  return at and l and l.from == at.from and l.to == at.to and l.row == at.row and l.n or nil
end

-- 正在第几条：刚跳到的、在顶上的、或屏上最靠后的那条
local function current(self)
  local at = self.cache.at
  if not at then return #self.cache.prompts end
  return held(self) or at.seen and at.row <= seek.TOP and not at.bottom and at.from or at.to
end

-- 上一条、下一条，以对话区顶上为准；最后一条再往下就是底部
local function neighbor(self, delta)
  local at, n = self.cache.at, #self.cache.prompts
  if not at or n == 0 then return nil end
  local i = held(self)
  if i then i = i + delta
  elseif delta < 0 then i = at.seen and at.from - 1 or at.from
  elseif at.seen and at.row > seek.TOP and not at.bottom then i = at.from
  else i = at.bottom and n + 1 or at.from + 1 end
  if i < 1 or i > n and at.bottom then return nil end
  return i
end

-- 跳转途中又按了，就记下最终要去的那条，跳完接着走
local function step(self, delta)
  local c = self.cache
  if c.busy then c.next = math.max(1, math.min(#c.prompts + 1, (c.next or c.busy) + delta))
  else jump(self, neighbor(self, delta), true) end
end

List.methods.about = { run = function(self) return { from = self.options.from, busy = self.cache.busy ~= nil } end }
List.methods.prev = { run = function(self) step(self, -1); return {} end }
List.methods.next = { run = function(self) step(self, 1); return {} end }

local function pick(self, i)
  local c = self.cache
  c.pick, c.top = math.max(1, math.min(#c.prompts, i)), nil
end

-- 窄栏里键盘始终归对话：焦点落在这里时，打的字、按的键都转过去，焦点也还回去。
-- Esc 只还焦点、不转，免得误中断 agent
local function forward(self, part)
  agent(self, "input", { parts = { part } })
  back(self)
end

function List:key(ev)
  local c, k = self.cache, ev.key
  if self.options.side then
    if k == "esc" then return back(self) end
    return forward(self, ev.text and { text = ev.text } or { key = k })
  end
  local now = c.pick or current(self)
  if k == "up" then pick(self, now - 1)
  elseif k == "down" then pick(self, now + 1)
  elseif k == "home" then pick(self, 1)
  elseif k == "end" then pick(self, #c.prompts)
  elseif k == "enter" then jump(self, now)
  elseif k == "esc" then back(self); self:close() end
end

List.on.resize = function(self) self.cache.sized = true end
List.on.session_view_changed = settle
List.on.block_closed = function(self, e)
  if e.block_id == self.options.from then self:close() end
end

-- 窄栏用完就把焦点还给对话。App 会吞掉用来切换焦点的那一下点击，所以拿到焦点后要留几秒等第二下；
-- 开着“焦点跟随鼠标”时，指针移过来就有焦点，移走自会离开，不替它还
local function follows_mouse()
  local got = rex.exec({ "/usr/bin/defaults", "read", "com.superlogical.rex", "Workspace.focusFollowsMouse" }, { timeout = 2 })
  return got ~= nil and (got.stdout or ""):find("^1") ~= nil
end

List.on.focus = function(self, e)
  local c = self.cache
  c.turn = (c.turn or 0) + 1
  if not (e.focused and self.options.side) then return end
  local turn = c.turn
  c.hover = follows_mouse()
  if c.hover then return end
  self:after(LINGER, function(me)
    if me.cache.turn == turn then back(me) end
  end)
end

List.on.paste = function(self, e) forward(self, { paste = e.text }) end

List.on.mouse = function(self, e)
  local c = self.cache
  if e.kind == "wheel" then
    if c.most and c.most > 1 then c.top = math.max(1, math.min(c.most, (c.top or c.first or 1) + (e.dy > 0 and 2 or -2))) end
  elseif (e.kind == "press" or e.kind == "release") and e.button == "left" then
    local click = e.kind == "press" or not c.pressed      -- 只等到松开的（按下那一下被 App 拿去切换焦点了）也算点击
    c.pressed = e.kind == "press"
    if not click then
    elseif e.y == 1 and e.x <= 3 then step(self, -1)
    elseif e.y == 1 and e.x <= 6 then step(self, 1)
    else jump(self, c.rows and c.rows[e.y]) end
    -- 松开了再还焦点：按着时还，App 会在松开时又切回来
    if e.kind == "release" and self.options.side and not c.hover then back(self) end
  end
end

-- 每条写成一两行；放得下就疏朗些，放不下就收紧
local function layout(prompts, width, room)
  for _, d in ipairs{ { 2, 1 }, { 2, 0 }, { 1, 0 } } do
    local items, total = {}, 0
    for i, q in ipairs(prompts) do
      items[i] = fold(q.text, width, d[1], rex.text.width)
      total = total + #items[i] + d[2]
    end
    if total - d[2] <= room or d[1] == 1 then return items, d[2], d[1] end
  end
end

function List:draw(frame)
  local c, w, h = self.cache, frame.width, frame.height
  local text = rex.text
  local n, at = #c.prompts, c.at
  c.rows = {}
  -- 窗格刚开时先按默认的 80×24 画，App 随后才给真实大小。先空着，免得排好又重排
  if not c.sized and w == 80 and h == 24 then return end
  if n == 0 then
    for i, l in ipairs(c.note and text.wrap(c.note, math.max(4, w - 4)) or {}) do frame:print(3, HEAD + i, dim(l)) end
    return
  end

  frame:print(2, 1, neighbor(self, -1) and "▲" or dim("▲"))
  frame:print(5, 1, neighbor(self, 1) and "▼" or dim("▼"))
  local count = current(self) .. "/" .. n
  if w > 14 then frame:print(w - text.width(count), 1, dim(count)) end

  local width = math.max(4, w - 4)
  local room = math.max(1, h - HEAD - (c.note and 2 or 0))
  local items, gap, tall = layout(c.prompts, width, room)
  -- 只有一行一条还放不下时才滚动：以正在读的那条居中
  c.most = tall == 1 and n > room and n - room + 1 or 1
  local focus = c.pick or (at and at.to) or n
  c.first = math.max(1, math.min(c.most, c.top or focus - math.floor(room / 2)))
  if c.pick then c.first = math.max(math.min(c.first, c.pick), c.pick - room + 1) end

  local y = HEAD + 1
  for i = c.first, n do
    if y > HEAD + room then break end
    local on = at and i >= at.from and i <= at.to
    if c.busy then on = i == c.busy end
    frame:print(2, y, on and mark("━") or dim("─"))
    for _, l in ipairs(items[i]) do
      if y > HEAD + room then break end
      frame:print(4, y, i == c.pick and chosen(l) or on and accent(l) or l)
      c.rows[y] = i
      y = y + 1
    end
    if gap > 0 then c.rows[y], y = i, y + 1 end
  end
  if c.note then frame:print(2, h, warn(fold(c.note, w - 2, 1, text.width)[1])) end
end

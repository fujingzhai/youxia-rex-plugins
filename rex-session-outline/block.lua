-- 大纲窗格：列出一场对话的提问，高亮正在读的，点一条就滚过去。由 init.lua 声明，Rex 在单独的进程里运行。

local fold = require("rex-session-outline.fold").fold
local seek = require("rex-session-outline.seek")

local PYTHON = (rex.settings or {}).python or "python3"
local LOOK = 0.35        -- 多久看一眼对话滚到了哪里
local CHECK = 1.2        -- 多久查一次有没有换对话、有没有新提问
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
  title = "大纲",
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

-- 对话换了或记录变长了，就重读提问
local function refresh(self)
  local c, now = self.cache, rex.time.monotonic()
  local who, sid = identify(self)
  if sid ~= c.sid then
    c.who, c.sid, c.path, c.size, c.prompts, c.keys, c.at, c.pick = who, sid, nil, nil, {}, {}, nil, nil
    c.again = 0
  end
  if not sid then c.ready = true; return end
  local size = size_of(c.path)
  if (c.path and size == c.size) or now < (c.again or 0) then return end
  local r, err = rex.exec({ PYTHON, "-I", script() or "collect.py", who, sid }, { timeout = 15 })
  local took = rex.time.monotonic() - now
  c.again = rex.time.monotonic() + math.max(2, took * 20)     -- 越长的对话读得越稀，不占电脑
  c.ready = true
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

-- Mac App 新开分栏时不理会给定的比例，先画成一半。所以打开后量实际列数，不对就调边界，
-- 对上了就不再管，之后用户可以自己拖。
local function fit(self, tries)
  local c, share = self.cache, self.options.share
  local size = agent(self, "size")
  local mine, total = c.width, size and c.width and size.columns + c.width
  c.fits = c.fits or {}
  c.fits[#c.fits + 1] = ("%s/%s"):format(tostring(mine), tostring(total))
  if mine and size.owner and math.abs(mine / total - share) <= 0.03 then return end
  if tries <= 0 then return end
  if mine and math.abs(mine / total - share) > 0.03 then
    -- 比例每次略有出入，免得 App 当成没变而不重画
    rex.session.resize_pane{
      direction = "horizontal", before_block_id = self.options.from, after_block_id = self.id,
      ratio = 1 - share + (tries % 2) * 0.002,
    }
  end
  self:after(tries > 12 and 0.08 or 0.3, function(me) fit(me, tries - 1) end)
end

function List:create()
  self.cache.prompts, self.cache.keys = {}, {}
  if self.options.share then self:after(0.03, function(me) fit(me, 20) end) end
  self:after(0.01, function(me)
    refresh(me)
    follow(me)
    me:every(LOOK, follow)
    me:every(CHECK, refresh)
  end)
end

List.methods.about = { run = function(self) return { from = self.options.from, busy = self.cache.busy ~= nil, fits = self.cache.fits } end }

local function back(self)
  rex.session.focus_block{ block_id = self.options.from }
end

local function jump(self, n)
  local c = self.cache
  if c.busy or not n or not c.prompts[n] then return end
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
    c.busy, c.seen = nil, nil
    if done then
      c.at = { from = n, to = n, row = 4, low = 4, seen = true, hinted = c.at and c.at.hinted }
      back(me)
      if not me.options.side then return me:close() end
    else
      c.note = why
      me:after(5, function(m) if m.cache.note == why then m.cache.note = nil end end)
    end
    follow(me)
  end)
end

-- 上一条、下一条：以对话区顶上为准
local function neighbor(self, delta)
  local at, n = self.cache.at, #self.cache.prompts
  if not at then return nil end
  local i
  if delta < 0 then i = at.seen and at.from - 1 or at.from
  elseif at.seen and at.row > 5 then i = at.from
  else i = at.from + 1 end
  return i >= 1 and i <= n and i or nil
end

local function pick(self, delta)
  local c = self.cache
  local now = c.pick or (c.at and c.at.to) or #c.prompts
  if not c.pick and self.options.side then delta = 0 end      -- 头一下只把光标亮出来
  c.pick = math.max(1, math.min(#c.prompts, now + delta))
  c.top = nil
end

local K = List.keys
K.up = function(self) pick(self, -1) end
K.down = function(self) pick(self, 1) end
K.k, K.j = K.up, K.down
K.home = function(self) self.cache.pick, self.cache.top = 1, nil end
K["end"] = function(self) self.cache.pick, self.cache.top = #self.cache.prompts, nil end
K.enter = function(self) jump(self, self.cache.pick or (self.cache.at and self.cache.at.to)) end
K.escape = function(self)
  back(self)
  if self.options.side then self.cache.pick = nil else self:close() end
end
K.q = function(self) back(self); self:close() end

List.on.mouse = function(self, e)
  local c = self.cache
  if e.kind == "wheel" then
    if c.most and c.most > 1 then c.top = math.max(1, math.min(c.most, (c.top or c.first or 1) + (e.dy > 0 and 2 or -2))) end
  elseif e.kind == "press" and e.button == "left" then
    if e.y == 1 and e.x <= 3 then jump(self, neighbor(self, -1))
    elseif e.y == 1 and e.x <= 6 then jump(self, neighbor(self, 1))
    else jump(self, c.rows and c.rows[e.y]) end
    if not c.busy then back(self) end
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
  c.width = w
  local text = rex.text
  local n, at = #c.prompts, c.at
  c.rows = {}
  if n == 0 then
    if c.ready then
      for i, l in ipairs(text.wrap(c.note or "发出第一条提问后，这里会列出大纲。", math.max(4, w - 4))) do
        frame:print(3, HEAD + i, dim(l))
      end
    end
    return
  end

  frame:print(2, 1, neighbor(self, -1) and "▲" or dim("▲"))
  frame:print(5, 1, neighbor(self, 1) and "▼" or dim("▼"))
  local count = n .. " 条"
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

-- 大纲窗格：列出各 agent 窗格的提问，回车或点击跳过去。由 init.lua 声明，Rex 在单独的进程里运行。

local seek = require("rex-session-outline.seek")

local TERMINAL = "com.superlogical.terminal"
local PYTHON = (rex.settings or {}).python or "python3"
local PREVIEW = 4   -- 底部预览最多几行

local style = rex.tui.style
local dim, bold = style{ dim = true }, style{ bold = true }
local chosen, warn = style{ reverse = true }, style{ fg = "red" }
local NAMES = { claude = "Claude", codex = "Codex", antigravity = "Antigravity", pi = "Pi" }
local COLORS = {
  claude = style{ fg = "yellow", bold = true }, codex = style{ fg = "green", bold = true },
  antigravity = style{ fg = "blue", bold = true }, pi = style{ fg = "magenta", bold = true },
}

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

local function method(pane, name, args)
  return rex.call("block.method", {
    session_id = pane.session_id, block_id = pane.id, method = name, args = args or {},
  })
end

-- 窗格里是哪家的哪场对话：看它上报给 Rex 的续接命令
local function identify(pane)
  local got = method(pane, "program_resume_records")
  local best
  for _, r in ipairs(got and got.records or {}) do
    if not best or r.chosen then best = r end
  end
  if not best then return nil end
  local sid
  for _, word in ipairs(best.command or {}) do
    sid = word:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") or sid
  end
  if not sid then return nil end
  for _, word in ipairs(best.command) do
    local name = word:match("([^/]+)$") or word
    for _, p in ipairs(PROGRAMS) do
      if name:find("^" .. p[1] .. "$") or name:find("^" .. p[1] .. "[%-%.]") then return p[2], sid end
    end
  end
end

-- 窗格默认只能碰自己所在的会话，要先接入别的会话；用完退出
local function attach(session_id)
  local got = rex.call("session.attach", { session_id = session_id })
  return got and got.view
end
local function detach(session_id) rex.call("session.detach", { session_id = session_id }) end

-- 各会话、各标签里的 agent 窗格，按标签顺序
local function panes()
  local out = {}
  local sessions = rex.call("session.list", {})
  for _, s in ipairs(sessions and sessions.sessions or {}) do
    local view = attach(s.session_id)
    for _, w in ipairs(view and view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.creator_name == TERMINAL then
            local pane = { id = b.block_id, session_id = s.session_id, window_id = w.window_id }
            pane.agent, pane.sid = identify(pane)
            if pane.agent then
              local t = method(pane, "title")
              pane.title = t and t.title or ""
              out[#out + 1] = pane
            end
          end
        end
      end
    end
    detach(s.session_id)
  end
  return out
end

local function screen(pane)
  local got = method(pane, "format", { format = "text", area = { from = { tag = "active", x = 0, y = 0 } } })
  if not got then return nil end
  local lines = {}
  for line in ((got.content or "") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  return lines
end

local List = rex.block_type({
  name = "com.youxia.outline.list",
  title = "对话大纲",
  description = "所有 agent 窗格里的提问清单，选一条就滚到原处。",
})

-- 读一遍所有窗格与会话记录
local function load(self)
  local cache = self.cache
  local groups = panes()
  local jobs = {}
  for _, p in ipairs(groups) do jobs[#jobs + 1] = { id = p.id, agent = p.agent, sid = p.sid } end
  local got = {}
  if #jobs > 0 then
    local path = script()
    local r, err = rex.exec({ PYTHON, "-I", path or "collect.py" }, { stdin = rex.json.encode(jobs), timeout = 15 })
    if r and r.ok then got = rex.json.decode(r.stdout) or {}
    else cache.note = "读取会话记录失败：" .. tostring(err or r.stderr) end
  end
  for _, p in ipairs(groups) do
    local list = got[p.id]
    if list and list.error then p.error, list = list.error, nil end
    p.prompts, p.keys = list or {}, {}
    for i, q in ipairs(p.prompts) do p.keys[i] = seek.canon(q.line) end
  end
  cache.groups, cache.loading = groups, false
end

-- 摊平成行：标题行 {group=}，提问行 {group=, n=}；筛选时只留对得上的
local function flatten(self)
  local cache, want = self.cache, (self.cache.filter or ""):lower()
  local rows, clock = {}, 5
  for _, p in ipairs(cache.groups or {}) do
    local head = { group = p }
    local kept = {}
    for n, q in ipairs(p.prompts) do
      if want == "" or q.text:lower():find(want, 1, true) then kept[#kept + 1] = { group = p, n = n } end
    end
    if want == "" or #kept > 0 then
      rows[#rows + 1] = head
      for _, r in ipairs(kept) do
        rows[#rows + 1] = r
        clock = math.max(clock, #p.prompts[r.n].time)
      end
    end
  end
  cache.rows, cache.clock = rows, clock   -- clock：时间列宽，都是今天的就只留 5 格
end

local function nearest(self, from, delta)
  local rows, i = self.cache.rows or {}, from
  while rows[i] and not rows[i].n do i = i + delta end
  return rows[i] and i
end

local function select(self, i)
  if i then self.cache.at = i end
end

local function move(self, delta)
  local rows, at = self.cache.rows or {}, self.cache.at or 0
  local goal = math.max(1, math.min(#rows, at + delta))
  select(self, nearest(self, goal, delta > 0 and 1 or -1) or nearest(self, goal, delta > 0 and -1 or 1))
end

-- 起始光标：来处那个窗格里屏幕上正看着的提问，看不出就取最后一条
local function start_at(self)
  local rows, from = self.cache.rows, self.options.from
  local shown = {}
  for _, p in ipairs(self.cache.groups) do
    if p.id == from then
      attach(p.session_id)
      for _, v in ipairs(seek.visible(screen(p) or {}, p.keys, p.agent)) do
        shown[v.cands[#v.cands]] = true
      end
      detach(p.session_id)
      p.shown = shown
    end
  end
  local last, seen
  for i, r in ipairs(rows) do
    if r.n and r.group.id == from then
      last = i
      if shown[r.n] then seen = i end
    end
  end
  self.cache.at = seen or last or nearest(self, #rows, -1)
end

local function reload(self)
  self.cache.note = nil
  load(self)
  flatten(self)
  start_at(self)
end

function List:create()
  self.cache.loading = true
  self:after(0.01, function(me) reload(me or self) end)
end

-- 让发起的 App 切到目标标签
local function show(self, p)
  rex.call("session.focus_block", { session_id = p.session_id, block_id = p.id })
  local client = self.options.client_id
  if client and client ~= "" then
    rex.call("client.perform", { client_id = client, action = "session.select",
      args = { session_id = p.session_id, window_id = p.window_id } })
  end
end

local function jump(self)
  local row = (self.cache.rows or {})[self.cache.at or 0]
  if not row or not row.n or self.cache.busy then return end
  self.cache.busy, self.cache.note = true, nil
  self:after(0.01, function()
    local p = row.group
    attach(p.session_id)
    local size = method(p, "size") or {}
    local x, y = math.floor((size.columns or 80) / 2), math.floor((size.rows or 24) / 3)
    local done, why = seek.run({
      screen = function() return screen(p) end,
      wheel = function(up, n)
        method(p, "write", { data = ("\27[<%d;%d;%dM"):format(up and 64 or 65, x, y):rep(n) })
      end,
      sleep = rex.sleep,
      now = rex.time.monotonic,
    }, p.keys, row.n, p.agent)
    self.cache.busy = false
    if done then show(self, p) end
    detach(p.session_id)
    if done then self:close() else self.cache.note = why end
  end)
end

local K = List.keys
K.up = function(self) move(self, -1) end
K.down = function(self) move(self, 1) end
K.k, K.j = K.up, K.down
K.page_up = function(self) move(self, -10) end
K.page_down = function(self) move(self, 10) end
K.home = function(self) select(self, nearest(self, 1, 1)) end
K["end"] = function(self) select(self, nearest(self, #(self.cache.rows or {}), -1)) end
K.enter = jump
K.q = function(self) self:close() end
K.r = function(self) reload(self) end
K.escape = function(self)
  if (self.cache.filter or "") ~= "" then
    self.cache.filter = nil
    flatten(self)
    start_at(self)
  else
    self:close()
  end
end
K["/"] = function(self)
  local text = self:input{ title = "筛选提问" }
  if text == nil then return end
  self.cache.filter = text
  flatten(self)
  self.cache.at = nearest(self, #self.cache.rows, -1)
end

-- 换一家：跳到下一组（或上一组）的最后一条提问
local function hop(self, delta)
  local rows, at = self.cache.rows or {}, self.cache.at
  if not at then return end
  local group, i = rows[at].group, at
  while rows[i] and (rows[i].group == group or not rows[i].n) do i = i + delta end
  if not rows[i] then i = delta > 0 and nearest(self, 1, 1) or nearest(self, #rows, -1) end
  while rows[i + 1] and rows[i + 1].group == rows[i].group do i = i + 1 end
  self.cache.at = i
end
K.tab = function(self) hop(self, 1) end
K["shift+tab"] = function(self) hop(self, -1) end

List.on.mouse = function(self, e)
  if e.kind == "wheel" then
    if e.dy and e.dy ~= 0 then move(self, e.dy > 0 and 3 or -3) end
  elseif e.kind == "press" and e.button == "left" then
    local i = e.y - 1 + (self.cache.first or 1) - 1
    local row = (self.cache.rows or {})[i]
    if e.y >= 2 and e.y <= (self.cache.bottom or 0) and row and row.n then
      self.cache.at = i
      jump(self)
    end
  end
end

function List:draw(frame)
  local cache, w, h = self.cache, frame.width, frame.height
  local text = rex.text
  local function line(y, x, s, st)
    s = text.truncate(s, math.max(0, w - x))
    frame:print(x, y, st and st(s) or s)
  end

  line(1, 2, "对话大纲", bold)
  if (cache.filter or "") ~= "" then line(1, 12, "筛选：" .. cache.filter, dim) end
  if cache.loading then return line(3, 2, "读取中…", dim) end

  local rows = cache.rows or {}
  local current = rows[cache.at or 0]
  local preview = current and text.wrap(current.group.prompts[current.n].text, w - 3) or {}
  local keep = math.min(PREVIEW, #preview, math.max(0, h - 8))
  local room = math.max(1, h - 4 - keep)      -- 第 2 行起放列表
  cache.bottom = 1 + room

  if #rows == 0 then
    line(3, 2, (cache.filter or "") ~= "" and "没有对得上的提问" or "没有找到正在进行的 agent 对话", dim)
  end
  local at = cache.at or 1
  local first = cache.first or 1
  if at < first + 1 then first = at - 1 elseif at > first + room - 1 then first = at - room + 1 end
  cache.first = math.max(1, math.min(first, math.max(1, #rows - room + 1)))

  for y = 2, 1 + room do
    local i = cache.first + y - 2
    local r = rows[i]
    if not r then break end
    if r.n then
      local q = r.group.prompts[r.n]
      local s = (r.group.shown and r.group.shown[r.n] and "▸ " or "  ") .. text.pad(q.time, cache.clock) .. "  " .. q.line
      if i == at then line(y, 2, text.pad(text.truncate(s, w - 2), w - 2), chosen) else line(y, 2, s) end
    else
      local p = r.group
      local name = NAMES[p.agent] or p.agent
      line(y, 2, name, COLORS[p.agent])
      line(y, 3 + text.width(name), p.title .. (p.error and ("  " .. p.error) or ("  " .. #p.prompts .. " 条")), dim)
    end
  end

  for i = 1, keep do line(h - 1 - keep + i - 1, 2, preview[i]) end
  if cache.busy then line(h, 2, "正在滚过去…", bold)
  elseif cache.note then line(h, 2, cache.note, warn)
  else line(h, 2, "↑↓ 选择  ⇥ 换一家  ↵ 跳过去  / 筛选  r 重读  esc 关闭", dim) end
end

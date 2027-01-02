-- 大纲窗格：列出一场对话的提问，高亮正在读的，点一条就滚过去；另显示这场对话的用量。
-- 由 init.lua 声明，Rex 在单独的进程里运行。

local SET = rex.settings or {}
local NAME = SET.module or "rex-agent-dash"
local dock = require(NAME .. ".dock")
local fold = require(NAME .. ".fold")
local seek = require(NAME .. ".seek")
local names = require(NAME .. ".names")
local width = require(NAME .. ".width")
local kinds = require(NAME .. ".agents")
local status = require(NAME .. ".status")
local panel = require(NAME .. ".panel")
local store = require(NAME .. ".store")
local titles = require(NAME .. ".titles")
local always = SET.always_open and require(NAME .. ".always") or nil

local PYTHON = SET.python or "python3"
local COLLECT, USAGE = store.script("collect.py") or "collect.py", store.script("usage.py") or "usage.py"
local RENEW, CLICK = store.script("renew.py"), store.script("click.py")
local ATTACHED = store.script("attached.py") or "attached.py"
local LOOK = 0.35        -- 多久看一眼对话滚到了哪里
local CHECK = 1.2        -- 多久查一次有没有换对话、有没有新提问
local FRESH = 0.6        -- 这么短的时间里刚看过文件，就不再看
local SOON = { 0, 0.1, 0.25, 0.5 }      -- agent 一有动静，隔这几个时刻各看一眼，不等上面两样
local HOLD = 2           -- agent 忙完、窗格改大小后的几秒里画面会重排，不凭它断定换了对话
local DOUBT = 5          -- 凭画面断定换了对话，过这么久还对不上，就当看错了
local SHOW = 1           -- 停止滚动后，滚动条再显示几秒
local AGAIN = 0.6        -- 这么短的时间里又点同一处，算同一次点击
local LINGER = 3         -- 焦点落在窄栏上又没有下文时，过几秒还给对话
local HEAD = 2           -- 顶上留给工作目录、▲▼ 和计数的行数，都不显示就不留
local IDLE = 60          -- 记录没变时，隔这么久也重算一次用量：别的对话会用掉同一份额度
local TONE = 5           -- 多久看一次主题换没换深浅
local SHARE = 0.45       -- 用量最多占窗格高度的比例
local SPARE = 300        -- 不显示、只管跳转的那种，这么多秒没人按就关掉
local ALIVE = 20         -- 每隔几秒告诉底栏一次大纲还开着
local LOW = 12           -- 窗格矮于这么多行就不写用量
local TOLD = 180         -- 接管了底栏，这件事从用户看见起说几秒
local HEARD = 10         -- 在眼前停了这么多秒，就算说过了，重新载入也不再说
local news               -- 要说的话 { text, since = 什么时候开始看见的 }

local style = rex.tui.style
local dim, warn = style{ dim = true }, style{ fg = "red" }
local accent, mark = style{ fg = "blue" }, style{ fg = "blue", bold = true }
local chosen = style{ reverse = true }

-- 续接命令里的程序名 → 哪家
local PROGRAMS = {
  { "claude", "claude" }, { "codex", "codex" }, { "agent%-terminal", "codex" },
  { "agy", "antigravity" }, { "antigravity", "antigravity" }, { "pi", "pi" },
}

local outlines = {}      -- 开着的大纲，按窗格编号

-- 底栏给这个窗格记的对话编号存在哪
local function seat(self) return store.dir() .. "/seats/" .. self.options.from:gsub("^block:", "") .. ".json" end

local function watched(self)
  local c, list = self.cache, { seat(self) }
  list[#list + 1] = c.path
  for path in pairs(c.sources or {}) do list[#list + 1] = path end
  list[#list + 1] = c.left and c.left.path
  for _, path in ipairs(c.meter and c.meter.watch or {}) do list[#list + 1] = path end
  for _, path in ipairs(c.viewer and c.viewer.watch or {}) do list[#list + 1] = path end
  return list
end

-- 看看文件变没变：路径 → { size, mark }，没有这个文件是 false，还没问过是 nil。没问成就整个返回 nil，留到下一轮。
-- Rex 限每次回调 1 秒，超时就在窗格里挂上红框，直到重新载入；等外面的命令不算在内。
-- 磁盘忙时开一个文件也可能超过 1 秒，所以窗格里不直接读写文件。各个大纲要看的一次问完，省得各起一个进程
local seen, asked = {}, -FRESH
local function look(self, fresh)
  local now = rex.time.monotonic()
  local known = not fresh and now - asked < FRESH
  for _, path in ipairs(watched(self)) do known = known and seen[path] ~= nil end
  if known then return seen end
  asked = now
  local argv, new = { "/usr/bin/stat", "-L", "-f", "%z %i:%Fm %N" }, {}
  for _, me in pairs(outlines) do
    for _, path in ipairs(watched(me)) do
      if new[path] == nil then new[path], argv[#argv + 1] = false, path end
    end
  end
  if #argv == 4 then return new end
  local r = rex.exec(argv, { timeout = 5 })
  if not r or r.timed_out or r.code ~= 0 and r.code ~= 1 then return nil end      -- 1 是有的文件不存在
  for size, mark, path in r.stdout:gmatch("(%d+) (%S+) ([^\n]+)") do new[path] = { size = tonumber(size), mark = size .. ":" .. mark } end
  if asked == now then seen = new end      -- 等的工夫里别处又问过，以那次为准
  return new
end

-- 这几个文件合起来的记号，有一个还没问过就是 nil
local function trace(files, paths)
  local out = {}
  for i, path in ipairs(paths) do
    if files[path] == nil then return nil end
    out[i] = files[path] and files[path].mark or ""
  end
  return table.concat(out, "\n")
end

local function fetch(path)
  local r = rex.exec({ "/bin/cat", path }, { timeout = 5 })
  return r and r.ok and r.stdout or nil
end

-- 哪些对话旁边开着大纲。写给底栏看：开着时它就空出来
local told
local function tell()
  local panes = {}
  for _, me in pairs(outlines) do
    local c = me.cache
    if me.options.side and not c.hidden and not c.away and not (c.frame and c.frame.h < LOW) then panes[me.options.from] = c.viewer and c.viewer.live or c.active or c.sid or "" end
  end
  local list = {}
  for from, sid in pairs(panes) do list[#list + 1] = ("%q:%q"):format(from, sid) end
  table.sort(list)
  local text = '{"panes":{' .. table.concat(list, ",") .. "}}\n"
  if text ~= told then told = text; store.later("open.json", text) end
end

-- 所有大纲共用一份 open.json。每轮只更新一次时间，开关、换对话仍由 tell 立即写。
-- 文件缺失或损坏才补写，超时留到下一轮。检查期间换了对话就丢弃旧结果。
rex.every(ALIVE, function()
  if not next(outlines) and told then return end
  local before = told
  if before and RENEW then
    local r = rex.exec({ PYTHON, "-IS", RENEW, store.dir() .. "/open.json" }, { stdin = before, timeout = 1 })
    if r and r.code == 3 and not r.timed_out and before == told then told = nil end
  end
  if not told then tell() end
end)

local legacy = rex.block_type({
  name = dock.OLD_FLAVOR,
  title = "对话大纲（旧版兼容）",
  description = "用于恢复升级前已打开的对话大纲。",
})
local List = rex.block_type({
  name = dock.FLAVOR,
  title = "对话大纲",
  description = "当前这场对话的提问，点一条就滚到原处。",
})

-- 对话和大纲是不是正在 iPhone 或 iPad 上看。手机一次只看得到一格，大纲开着时对话那格的底栏也照常写
local function device(self)
  if not self.options.side then return end
  local view, phones = rex.session.view{}, kinds.phones()
  if not view or not phones then return end
  local function held(id)
    for _, w in ipairs(view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do if b.block_id == id then return phones[b.owner or ""] or false end end
      end
    end
  end
  local c, away = self.cache, held(self.options.from)
  c.phone = held(self.id)
  if away == nil or away == (c.away or false) then return end
  c.away = away
  tell()
end

-- 自己收起；用户关的不走这里
local function leave(self)
  if always and self.options.side then always.leaving(self.id) end
  self:close()
end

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

-- Claude 转到后台后，窗格里的进程只管转播，登记的编号不再变；实际在看哪场由 attached.py 认。
-- 相关的登记和标题都没变就不重认。对话没转到后台、或认不出时返回 nil
local function viewing(self, pid, title, files)
  local v = self.cache.viewer
  if v and v.pid ~= pid then v = nil end
  title = title:gsub("^[\194-\244][\128-\191]*%s+", "")      -- 工作时图标一直在换，不算标题变了
  local now = v and trace(files, v.watch)
  if now and now == v.trace and (v.title == title or not v.titled) then return v.sid end
  local r = rex.exec({ PYTHON, "-I", ATTACHED, tostring(pid), title, v and v.job or "" }, { timeout = 5 })
  local got = r and r.ok and rex.json.decode(r.stdout)
  if not got then return v and v.sid end
  local same = v and table.concat(v.watch, "\n") == table.concat(got.watch, "\n")      -- 要盯的文件换了，下一轮再认一次才算数
  local live = v and v.live
  self.cache.viewer = { pid = pid, title = title, sid = got.sid, live = got.live, job = got.job, titled = got.titled, watch = got.watch, trace = same and now or nil }
  if live ~= got.live then tell() end
  return got.sid
end

-- 是哪家的哪场对话。Codex 的写在窗格标题里，只有前面一段，也够用了；别家看窗格上报给 Rex 的续接命令，没报的看底栏写来的。
-- 底栏写来的没读成，返回 false
local function identify(self, files)
  local c, title = self.cache, agent(self, "title")
  local id = names.split(title and title.title)
  if id and (c.marked == id or kinds.present(self.options.from) == "codex") then
    c.marked = id
    return "codex", id
  end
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
  title = title and title.title or ""
  if sid and who then
    local pid = who == "claude" and best.owner and best.owner.pid
    return who, pid and viewing(self, pid, title, files) or sid
  end
  local here, _, pid = kinds.present(self.options.from)
  if here == "claude" then      -- 直接开的任务列表（claude agents、claude attach）没有续接登记
    sid = viewing(self, pid, title, files)
    if sid then return here, sid end
  end
  local path = seat(self)
  local at = files[path]
  if not at then return end
  if not c.seat or c.seat.mark ~= at.mark then
    local text = fetch(path)
    if not text then return false end
    c.seat = { mark = at.mark, told = rex.json.decode(text) or {} }
  end
  local s = c.seat.told
  if here and here == s.agent and pid == s.pid then return s.agent, s.sid end
end

-- 对这家 agent 生效的设置。还没认出是哪家时，只显示工作目录
local NONE = kinds.resolve{}[""]
local function own(self)
  local c, all = self.cache, SET.agents or {}
  return all[c.kind or c.who or ""] or all[""] or NONE
end

-- 顶上占几行
local function head(set) return (set.show.workspace or set.arrows or set.count) and HEAD or 0 end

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

-- 以前算过的用量：大纲和底栏每次算完都存一份，回到那场对话时先拿来写
local function saved(who, sid)
  local text = who and sid and fetch(store.dir() .. "/usage/" .. who .. "-" .. sid .. ".json")
  local got = text and rex.json.decode(text)
  local u = got and got.status
  return u and u.input and u.spend and got or nil
end

-- 从零算起的用量。模型、档位和额度照旧；该有的几样都给零，不留空，行数才不会先少后多
local function blank(u)
  local money = u.cost and u.cost[1]
  return { workspace = u.workspace, model = u.model, provider = u.provider, effort = u.effort, level = u.level, size = u.size,
    quotas = u.quotas, balance = u.balance, cache_lasts = u.cache_lasts,
    input = 0, output = 0, cache_read = 0, used = 0, cost = { { money and money[1] or "USD", 0 } }, spend = {} }
end

local measure

-- 换成另一场对话，提问待读；sid 为 nil 就是空白对话。画面只变这一次：算过的（old）直接写上，没算过的从零开始，随即去算
local function turn_to(self, who, sid, old)
  local c = self.cache
  c.sources, c.active = nil, nil
  c.who, c.sid, c.path, c.size, c.prompts, c.keys, c.at, c.pick, c.landed = who, sid, nil, nil, {}, {}, nil, nil, nil
  c.again, c.reading, c.top, c.free, c.open, c.anchor = 0, 0, nil, nil, nil, nil
  local u = c.usage
  c.meter, c.measuring, c.due = old and { state = old.state, watch = old.watch or {}, at = 0 }, nil, 0
  if old then
    c.usage = old.status
    if u then c.usage.quotas, c.usage.balance = u.quotas, u.balance end      -- 额度各场共用，眼前的更新
  else c.usage = u and blank(u) end
  tell()
  if not self.options.hidden then self:after(0, measure) end
end

-- Claude 转后台后登记的编号可能没变，原记录和接续记录都要看。-1 表示尚未创建。
local function unchanged(c, files)
  if not c.path then return false end
  if c.sources then
    for path, size in pairs(c.sources) do
      local at = files[path]
      if at ~= nil and (at and at.size or -1) ~= size then return false end
    end
    return true
  end
  local at = files[c.path]
  return at == nil or (at and at.size) == c.size
end

-- 对话换了或记录变长了，就重读提问
local function refresh(self, fresh)
  local c = self.cache
  entitle(self)
  local files = look(self, fresh)
  if not files then return end
  local who, sid = identify(self, files)
  if who == false then return end
  if who ~= "claude" then c.viewer = nil end
  local l = c.left
  if l then      -- 画面已是新对话，报上来的还是旧的那场
    local at = l.path and files[l.path]
    if at and not l.size then l.size = at.size end
    -- 迟迟没报新编号，画面又不像新对话了，或原来那场还在往下写（如撤回到开头重说），就是没换
    local wrong = rex.time.monotonic() - l.at > DOUBT and (not c.fresh or at and at.size ~= l.size)
    if sid == l.sid and not wrong then return end
    c.left = nil
  end
  if sid ~= c.sid then
    local was, old = c.sid, saved(who, sid)
    if c.sid ~= was then return end      -- 等的工夫里又换了，下一轮再看
    turn_to(self, who, sid, old)
  end
  if not sid then return end
  local now = rex.time.monotonic()
  if unchanged(c, files) or now < c.again or now < c.reading then return end
  c.reading = now + 20      -- 上一次还没读完就不再读
  local r, err = rex.exec({ PYTHON, "-I", COLLECT, who, sid }, { timeout = 15 })
  if sid ~= c.sid then return end      -- 读的工夫里换了对话
  local took = rex.time.monotonic() - now
  c.reading = 0
  c.again = rex.time.monotonic() + math.max(2, took * 20)     -- 越长的对话读得越稀，不占电脑
  if not (r and r.ok) then c.failed = "读取会话记录失败：" .. tostring(err or r and r.stderr); return end
  c.failed = nil
  local got = rex.json.decode(r.stdout) or {}
  if got.error then return end
  c.path, c.size, c.sources, c.prompts, c.keys = got.path, got.size, got.sources, got.prompts, {}
  if c.active ~= got.active then c.active = got.active; tell() end
  for i, q in ipairs(c.prompts) do c.keys[i] = seek.canon(q.line) end
  c.seen = nil
  local n = #c.prompts      -- 在 agent 里撤回过提问，条数会变少
  if c.at and c.at.to > n then c.at, c.landed = nil, nil end
  if c.pick then c.pick = n > 0 and math.min(c.pick, n) or nil end
end

-- 额度可能在一分钟中途到期。旧窗口只触发一次重画和重算。
local function next_reset(u, now)
  local at
  for _, q in ipairs(u.quotas or {}) do
    if q.resets_at and q.resets_at > now and (not at or q.resets_at < at) then at = q.resets_at end
  end
  return at
end

-- 算用量。记录变长就重算，每次只读新增的部分：上次读到哪里记在 meter.state 里
function measure(self)
  local c, now = self.cache, rex.time.monotonic()
  if now < (c.measuring or 0) or now < (c.due or 0) then return end
  local m, before = c.meter, nil
  if m then
    local files = look(self)
    now = rex.time.monotonic()
    if not files or m ~= c.meter or now < (c.measuring or 0) then return end
    before = trace(files, m.watch)
    if not before then return end
    if before == m.trace and now < m.at + IDLE and (not c.path or m.path) and (not m.reset or os.time() < m.reset) then return end
  end
  c.measuring = now + 20
  local sid, path = c.sid, c.path
  local kind, cwd = kinds.present(self.options.from)
  if kind then self.state.met = true end      -- 插件重新载入后还在，退出 agent 时好知道该不该收起
  if sid ~= c.sid then return end      -- 问的工夫里换了对话，由新的一轮去算
  c.kind, c.cwd = c.who or kind or c.kind, cwd or c.cwd
  local set = own(self)
  local show, command = set.show, set.quota_command
  if c.kind and status.wanted(show) then
    local started = os.time()
    local r = rex.exec({ PYTHON, "-I", USAGE, c.kind, sid or "-" },
      { timeout = 15, stdin = rex.json.encode{ state = m and m.state, prices = SET.prices, cwd = c.cwd,
        quota = show.five_hour or show.week or command and show.balance, command = command, every = set.quota_every } })
    if sid ~= c.sid then return end
    local got = r and r.ok and rex.json.decode(r.stdout)
    if got then
      local watch = got.watch or {}
      watch[#watch + 1] = c.path
      local same = m and table.concat(m.watch, "\n") == table.concat(watch, "\n")
      c.meter = { state = got.state, watch = watch, trace = same and before or nil, at = now, path = path, reset = next_reset(got.status, started) }
      local u, last = got.status, c.usage
      if not u.model and last then u.model, u.effort, u.level, u.size = last.model, last.effort, last.level, last.size end      -- 新对话还没有记录，先照旧
      c.usage = u
    end
  end
  local done = rex.time.monotonic()
  c.measuring, c.due = nil, done + (path and math.max(2, (done - now) * 20) or 2)      -- 越长的对话算得越稀；还没有记录的不必等
end

-- 主题是深是浅，决定用哪套颜色
local function tone(self)
  if not status.wanted(own(self).show) then return end
  local corner = { from = { tag = "screen", x = 0, y = 0 }, to = { tag = "screen", x = 1, y = 0 } }
  local got = agent(self, "format", { format = "vt", extra_palette = true, area = corner })
  local dark = status.dark(got and got.content)
  if dark == nil or dark == self.cache.dark then return end
  self.cache.dark = dark
  store.later("tone", dark and "dark" or "light")
end

-- 凭画面认出刚开了新对话。会话编号要晚一阵才报上来（Codex 最慢），不等它，先把大纲清空
local function notice(self, lines)
  local c, now = self.cache, rex.time.monotonic()
  local old = c.left or c
  local before = c.fresh
  c.fresh = seek.fresh(lines, old.keys, old.who)
  if c.left then
    if #seek.visible(lines, old.keys, old.who) > 0 then c.left = nil end      -- 又看到原来的提问，看错了
  elseif c.fresh and before == false and c.sid and #c.keys > 0 and c.state ~= "working" and now > (c.hold or 0) then
    local l = { sid = c.sid, who = c.who, keys = c.keys, at = now, path = c.path }
    c.left = l
    turn_to(self, nil, nil)
    local files = look(self, true)      -- 记下这时多大，往后变了就是还在往下写
    local at = files and l.path and files[l.path]
    l.size = l.size or at and at.size or nil
  end
end

-- 看对话滚到了哪里
local function follow(self)
  local c = self.cache
  if c.busy then return end
  local lines, raw = screen(self)
  if not lines then      -- 对着的窗格没了，自己也收起
    c.gone = (c.gone or 0) + 1
    if c.gone >= 3 then leave(self) end
    return
  end
  c.gone = 0
  if raw ~= c.seen then
    c.seen = raw
    notice(self, lines)
    c.at = seek.reading(lines, c.keys or {}, c.who, c.at)
  end
end

-- 自己在标签里的处境：对话还在不在旁边、平铺着几个别的窗格、分界在哪
local function around(self)
  local view = rex.session.view{}
  local function border(node)      -- 直接把自己分出来的那条分界
    local cut = node and node.split
    if not cut then return nil end
    if cut.before and cut.after and (cut.before.block_id == self.id or cut.after.block_id == self.id) then return node end
    return border(cut.before) or border(cut.after)
  end
  for _, w in ipairs(view and view.windows or {}) do
    local mine, at = false, { panes = 0 }
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == self.id then mine = true
        else
          if b.block_id == self.options.from then at.from = true end
          if layer.kind == "tiled" then
            at.panes = at.panes + 1
            at.file = at.file or dock.file(layer, b)
          end
        end
      end
      if layer.kind == "tiled" then at.parent = border(layer.layout) end
    end
    if mine then
      at.zoom = w.tiled_zoomed_block_id or w.zoomed_block_id
      at.hidden = at.zoom == self.options.from
      return at
    end
  end
end

-- 用户拖动了分界就记住新的宽度，停手半秒后存下。恰好对半的是 Rex 均分出来的，不算
local function remember(self, share, ratio)
  local c, old = self.cache, self.state.share or self.options.share
  if math.abs(share - old) < 0.002 or math.abs(ratio - 0.5) < 0.0005 then return end
  self.state.share = share
  c.drag = (c.drag or 0) + 1
  local turn = c.drag
  self:after(0.5, function(me)
    local who = me.cache.kind or me.cache.who
    if me.cache.drag == turn and who then width.save(who, share) end
  end)
end

-- 拖动文件分隔线时，Rex 会同时改变对话和大纲的列数。等布局和终端尺寸都更新再判断。
local settle
local function delayed(self)
  local c = self.cache
  c.layout_turn = (c.layout_turn or 0) + 1
  local turn = c.layout_turn
  self:after(0.25, function(me)
    if me.cache.layout_turn == turn then settle(me, true) end
  end)
end

function settle(self, stable)
  local at = around(self)
  if not at then return end
  if not at.from then return leave(self) end
  if not self.options.side then return end
  if at.panes > 1 and not (at.panes == 2 and at.file) then return leave(self) end
  if self.state.settled then self.cache.hidden = at.hidden; tell() end      -- 刚打开时的放大是自己做的，不算
  local parent = at.parent
  local cut = parent and parent.split
  if not cut or not cut.ratio or not self.options.share then return end
  local span = parent.rect and parent.rect[3] or 1
  local was = self.state.span or self.options.span or 1
  local changed = math.abs(span - was) > 0.00001
  -- 开关文件栏时立即换算整页宽度，临时放大期间也要在恢复显示前调好。
  local toggled = changed and (span == 1 or was == 1)
  if at.zoom and not toggled then return end
  self.cache.with_file = at.file ~= nil
  if not toggled and (at.file or changed) and not stable then return delayed(self) end
  local limits = own(self).with_files
  if at.file and not (self.cache.kind or self.cache.who) then
    local who = kinds.present(self.options.from)
    if who and SET.agents[who] then limits = SET.agents[who].with_files end
  end
  if at.file and not dock.fits(limits, at.file, true) then return leave(self) end

  -- 文件栏开关或变宽时，保持大纲占整个标签的比例。只有单独拖动大纲才记新宽度。
  local left = cut.before.block_id == self.id
  local actual = left and cut.ratio or 1 - cut.ratio
  local share = self.state.share or self.options.share
  if share >= span then return leave(self) end
  self.state.span = span
  local ratio = left and share / span or 1 - share / span
  local balanced = not self.state.settled and math.abs(actual - 0.5) < 0.0005
  local adjust = (changed or balanced) and math.abs(cut.ratio - ratio) > 0.001
  if adjust then
    rex.session.resize_pane{
      direction = "horizontal", before_block_id = left and self.id or self.options.from,
      after_block_id = left and self.options.from or self.id, ratio = ratio,
    }
  end
  if toggled or adjust then
    if at.file then delayed(self) end
    return
  end
  if at.file and not self.cache.phone then
    local size = agent(self, "size")
    if size and size.columns < limits.min_agent_cols - 1 then return leave(self) end
  end
  remember(self, span * actual, actual)
end

-- 旁边的 agent 有了动静（换对话、开工、停工），马上看几眼：画面和标题会比消息晚一点到
local function hurry(self)
  local c = self.cache
  c.hurry = (c.hurry or 0) + 1
  local turn = c.hurry
  for _, delay in ipairs(SOON) do
    self:after(delay, function(me)
      if me.cache.hurry ~= turn then return end
      follow(me)
      refresh(me, true)
    end)
  end
end

local function hear(name, act)
  rex.on(name, function(ctx, e)
    local id = e.block_id or ctx.block_id
    for _, me in pairs(outlines) do
      if me.options.from == id and act(me, e) ~= false then hurry(me) end
    end
  end)
end

rex.on("block_closed", function(ctx, e)
  local id = e.block_id or ctx.block_id
  if outlines[id] then outlines[id] = nil; tell() end
end)
rex.on("block_owner_changed", function(ctx, e)
  local id = e.block_id or ctx.block_id
  for _, me in pairs(outlines) do
    if me.options.from == id or me.id == id then me:after(0, device) end
  end
end)
hear("terminal.program_resume_changed", function() end)
-- 本来就空闲时换对话，状态不会再报一次，标题却会变；干活时的标题常带动画，不理
hear("terminal.title_changed", function(me) return me.cache.state ~= "working" end)
hear("terminal.program_status_changed", function(me, e)
  local c, state = me.cache, e.record and e.record.state
  if (e.id or "") ~= "" or not state or state == c.state then return false end      -- 只看 agent 自己的，不看它手下的任务
  if c.state == "working" then c.hold = rex.time.monotonic() + HOLD end
  c.state = state
end)

-- 接管底栏的事只说一次：画在用户眼前了才开始计时。在别的标签里、没人连着的会话里都不算
local function heard(self)
  if not news or self.cache.told ~= news then return end
  local now = rex.time.monotonic()
  if not news.since then
    local view = rex.session.view{}
    local got = view and rex.call("session.list_clients", { session_id = view.session_id })
    local someone
    for _, one in ipairs(got and got.clients or {}) do      -- 插件自己也在名单里，不算
      if not tostring(one.info and one.info.name):find("^Lua plugin") then someone = true end
    end
    for _, w in ipairs(someone and view.windows or {}) do
      if w.window_id == view.active_window_id then
        for _, layer in ipairs(w.layers or {}) do
          for _, b in ipairs(layer.blocks or {}) do if b.block_id == self.id then news.since = now end end
        end
      end
    end
  elseif now - news.since >= HEARD and not news.kept then
    news.kept = true
    store.later("news", "")
  end
end

local ready      -- 提问头一次读完，补上之前按的

function List:create()
  self.cache.asked = rex.time.monotonic()
  self.cache.prompts, self.cache.keys = {}, {}
  outlines[self.id] = self
  tell()
  if always and self.options.side then always.opened(self.id, self.options.from, self.options.auto, self.options.auto or self.state.met) end
  if self.options.title then self:set_title(self.options.title) end
  self:after(1.5, function(me) me.state.settled, me.cache.sized = true, true end)
  if self.options.side then delayed(self) end
  self:after(0.01, function(me)
    device(me)
    refresh(me)
    follow(me)
    ready(me)
    local got = agent(me, "program_status")
    for _, r in ipairs(got and got.records or {}) do
      if (r.id or "") == "" then me.cache.state = me.cache.state or r.state end
    end
    me:every(LOOK, follow)
    me:every(CHECK, function(m) refresh(m) end)
    me:every(ALIVE, device)
    if me.options.hidden then
      return me:every(SPARE / 5, function(m)
        if rex.time.monotonic() - (m.cache.asked or 0) > SPARE then m:close() end
      end)
    end
    measure(me)
    tone(me)
    me:every(CHECK, measure)
    me:every(CHECK, heard)
    me:every(TONE, tone)
  end)
end

local function back(self)
  rex.session.focus_block{ block_id = self.options.from }
end

-- 滚到第 n 条；n 比总数大就是滚到底部。stay：浮出时跳完也不收起
local function jump(self, n, stay)
  local c = self.cache
  if c.busy or not n or #c.prompts == 0 then return end
  c.busy, c.note, c.pick, c.open, c.free = n, nil, nil, nil, nil
  -- rex.sleep 会把整个插件堵到跳转结束。等画面时交还控制权，让新按键能改道。
  local sid, now = c.sid
  local size = agent(self, "size") or {}
  local x, y = math.floor((size.columns or 80) / 2), math.floor((size.rows or 24) / 3)
  -- Rex 只准在回调里调 API。协程只做定位，读屏、写滚轮和计时都交给 advance。
  local task = coroutine.create(function()
    return seek.run({
      screen = function() return coroutine.yield("screen") end,
      wheel = function(up, k) coroutine.yield("wheel", up, k) end,
      sleep = coroutine.yield,
      now = function() return now end,
    }, c.keys, n, c.who)
  end)
  local function advance(me)
    if c.sid ~= sid or c.next and c.next ~= n then
      local more = c.next
      c.busy, c.seen, c.next = nil, nil, nil
      if c.sid == sid then jump(me, more, stay) end
      return
    end
    now = rex.time.monotonic()
    local ok, action, arg, count = coroutine.resume(task)
    while ok and coroutine.status(task) == "suspended" do
      local lines
      if action == "screen" then lines = screen(me)
      elseif action == "wheel" then
        agent(me, "write", { data = ("\27[<%d;%d;%dM"):format(arg and 64 or 65, x, y):rep(count) })
      else return me:after(action, advance) end
      ok, action, arg, count = coroutine.resume(task, lines)
    end
    c.busy, c.seen, c.next = nil, nil, nil
    if not ok then error(action, 0) end
    local done, why = action, arg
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
  end
  self:after(0.01, advance)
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

-- 跳转途中又按了，就记下最终要去的那条，下次读屏时改道；提问还没读进来，也先记着
local function step(self, delta)
  local c = self.cache
  c.asked = rex.time.monotonic()
  if not c.ready then c.pending = (c.pending or 0) + delta
  elseif c.busy then c.next = math.max(1, math.min(#c.prompts + 1, (c.next or c.busy) + delta))
  else jump(self, neighbor(self, delta), true) end
end

-- 点到首尾时，以最后一次指定的位置为准。加载和跳转过程中也接收指令。
local function edge(self, where)
  local c = self.cache
  c.asked = rex.time.monotonic()
  if not c.ready then c.edge, c.pending = where, nil; return end
  local n = where == "first" and 1 or #c.prompts + 1
  if c.busy then c.next = n else jump(self, n, true) end
end

function ready(self)
  local c = self.cache
  local n, where = c.pending or 0, c.edge
  c.ready, c.pending, c.edge = true, nil, nil
  if where then edge(self, where) end
  for _ = 1, math.abs(n) do step(self, n > 0 and 1 or -1) end
end

List.methods.about = { run = function(self) return { from = self.options.from, who = self.cache.who, busy = self.cache.busy ~= nil, click = self.cache.click } end }
List.methods.prev = { title = "上一条提问", run = function(self) step(self, -1); return {} end }
List.methods.next = { title = "下一条提问", run = function(self) step(self, 1); return {} end }
List.methods.first = { title = "第一条提问", run = function(self) edge(self, "first"); return {} end }
List.methods.bottom = { title = "回到对话底部", run = function(self) edge(self, "bottom"); return {} end }

local function pick(self, i)
  local c = self.cache
  if #c.prompts == 0 then return end
  c.pick = math.max(1, math.min(#c.prompts, i))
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

List.on.resize = function(self)
  self.cache.sized, self.cache.hold = true, rex.time.monotonic() + HOLD
  if self.cache.with_file then delayed(self) end
end
List.on.session_view_changed = function(self) settle(self) end
List.on.block_closed = function(self, e)
  if e.block_id == self.options.from then leave(self) end
end

-- App 会吞掉用来切换焦点的那一下点击，也不说点在哪里。所以一拿到焦点就在指针原地补一下，单击便能跳转
local function click_again(self)
  local hit = self.cache.hit
  if hit and rex.time.monotonic() - hit < 0.08 then return end      -- 从别的程序点进来时 App 会放行，不用补
  local path = SET.single_click ~= false and CLICK
  local size = path and self.cache.frame and agent(self, "size")
  if not (size and size.cell_width_px) then return end
  local got = rex.exec({ PYTHON, "-I", path, tostring(self.cache.frame.w), tostring(self.cache.frame.h),
    tostring(size.cell_width_px), tostring(size.cell_height_px) }, { timeout = 2 })
  self.cache.click = got and (got.stdout or ""):match("%a+")
end

-- 窄栏用完就把焦点还给对话。没能补上点击时，留几秒等用户点第二下；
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
  c.used = nil
  c.hover = follows_mouse()
  if c.hover then return end
  device(self)
  if c.phone then return end      -- 手机上得到焦点就是翻到了这一页，不替它翻回去；指针也不在这台电脑上
  self:after(0, click_again)
  self:after(LINGER, function(me)
    if me.cache.turn == turn and not me.cache.phone then back(me) end
  end)
end

List.on.paste = function(self, e) forward(self, { paste = e.text }) end

-- 用户自己滚动列表。滚动条只在这时显示，停下就隐去
local function scroll_to(self, top)
  local c = self.cache
  c.top, c.free = math.max(0, math.min(c.most, top)), true
  c.sliding = (c.sliding or 0) + 1
  local turn = c.sliding
  self:after(SHOW, function(me)
    if me.cache.sliding == turn and not me.cache.grab then me.cache.sliding = nil end
  end)
end

-- 点按或拖动滚动条：滑块中间对准指针
local function slide(self, y)
  local c, bar = self.cache, self.cache.bar
  local part = (y - bar.y - (bar.thumb - 1) / 2) / math.max(1, bar.room - bar.thumb)
  scroll_to(self, math.floor(part * c.most + 0.5))
end

-- 展开或收起一条的全文，它在屏幕上的位置不动
local function unfold(self, i, open)
  local c = self.cache
  if not (i and c.spots) then return end
  c.anchor, c.open = { i = i, y = c.spots[i] - c.top }, open and i or nil
end

-- 同一次点击收到了两下：补的一下和用户自己的第二下。▲ ▼ 连点则各算各的
local function repeated(self, y)
  local c, now = self.cache, rex.time.monotonic()
  local same = c.hit and now - c.hit < AGAIN and math.abs(y - c.hit_y) <= 1 and (c.used or y ~= 1 or not c.arrows)
  c.used = true
  if not same then c.hit, c.hit_y = now, y end
  return same and not c.hover
end

List.on.mouse = function(self, e)
  local c = self.cache
  local row = c.rows and c.rows[e.y] or nil      -- 点在哪一条上
  local a = e.y == 1 and c.arrows
  if e.kind == "wheel" then
    if c.top and c.most > 0 then scroll_to(self, c.top + e.dy) end      -- 滚得快时几格并成一次，dy 是格数
  elseif e.kind == "move" then
    if c.grab and c.bar then slide(self, e.y) end
  elseif e.button == "right" then
    if e.kind == "press" then unfold(self, row, c.open ~= row)
    elseif self.options.side and not c.hover then back(self) end
  elseif (e.kind == "press" or e.kind == "release") and e.button == "left" then
    local click = e.kind == "press" or not c.pressed      -- 只等到松开的（按下那一下被 App 拿去切换焦点了）也算点击
    c.pressed = e.kind == "press"
    local held = c.grab
    c.grab = c.pressed and c.bar ~= nil and e.x == c.bar.x and e.y >= c.bar.y and e.y < c.bar.y + c.bar.room
    if c.grab then slide(self, e.y)
    elseif held then scroll_to(self, c.top)      -- 松开滑块，重新计时隐去
    elseif not click or repeated(self, e.y) then
    elseif a and e.x >= a[1] - 1 and e.x <= a[1] + 1 then step(self, -1)
    elseif a and e.x > a[1] and e.x <= a[2] + 1 then step(self, 1)
    else
      if c.open then unfold(self, row, false) end
      jump(self, row)
    end
    -- 松开了再还焦点：按着时还，App 会在松开时又切回来
    if e.kind == "release" and self.options.side and not c.hover then back(self) end
  end
end

local paints = {}      -- 设置 → 深浅两套画法
local function paint_of(set, dark)
  local p = paints[set]
  if not p then
    p = { dark = status.palette(set.colors.dark, style), light = status.palette(set.colors.light, style) }
    paints[set] = p
  end
  return dark == false and p.light or p.dark
end

-- 在最下面画用量，返回留给大纲的高度
local function board(self, frame, set)
  local c, w, h = self.cache, frame.width, frame.height
  if not c.usage or not status.wanted(set.show) or h < LOW or w < 14 then return h end
  if not self.options.side and set.footer then return h end      -- 浮出时底栏里就有，地方全留给提问
  local W, H = w - 2, math.floor(h * SHARE)
  local now, b = os.time(), c.board
  local left = status.cache(c.usage, now)
  local minute = math.floor(now / 60) .. (left and left[1] or "")      -- 时间都写到分钟，分钟一变就重画
  if not b or b.usage ~= c.usage or b.W ~= W or b.H ~= H or b.minute ~= minute or b.set ~= set or b.reset and now >= b.reset then
    local rows = panel.layout(status.items(c.usage, set, now), W, H, rex.text.width, set.gauge)
    b = { usage = c.usage, W = W, H = H, minute = minute, set = set, rows = rows, reset = next_reset(c.usage, now) }
    c.board = b
  end
  if #b.rows == 0 then return h end
  local paint, y = paint_of(set, c.dark), h - #b.rows
  for i, row in ipairs(b.rows) do
    for _, s in ipairs(row) do
      if s[2] ~= "" then frame:print(2 + s[1], y + i, s[3] and paint[s[3]](s[2]) or s[2]) end
    end
  end
  return y
end

-- 顶上一行：工作目录靠左，▲▼ 和计数靠右；不显示工作目录时 ▲▼ 靠左
local function top_line(self, frame, w, set)
  local c, measure = self.cache, rex.text.width
  local n = #c.prompts
  local place = set.show.workspace and status.place(c.usage, c.cwd)
  local count = set.count and n > 0 and w > 14 and current(self) .. "/" .. n or nil
  local right = count and w - 2 * #tostring(n) - 1 or w      -- 按最宽的计数留位置，▲▼ 才不会左右挪
  c.arrows = nil
  if count then frame:print(w - #count, 1, dim(count)) end
  if set.arrows and n > 0 then
    local a, gap = 2, 3
    if place and right > 14 then
      if measure(place) > right - 9 then gap = 2 end      -- 名称放不下就挤一挤
      a = right - (count and 2 or 1) * gap
    else place = nil end
    c.arrows = { a, a + gap }
    frame:print(a, 1, neighbor(self, -1) and "▲" or dim("▲"))
    frame:print(a + gap, 1, neighbor(self, 1) and "▼" or dim("▼"))
    right = a
  end
  if place and right > 5 then frame:print(2, 1, dim(panel.clip(place, right - 3, measure))) end
end

function List:draw(frame)
  local c, w, h = self.cache, frame.width, frame.height
  local text = rex.text
  local n, at = #c.prompts, c.at
  local low = c.frame and c.frame.h < LOW
  c.rows, c.bar, c.frame = {}, nil, { w = w, h = h }
  if (h < LOW) ~= (low or false) then tell() end
  -- 窗格刚开时先按默认的 80×24 画，App 随后才给真实大小。先空着，免得排好又重排
  if not c.sized and w == 80 and h == 24 then return end
  local set = own(self)
  h = board(self, frame, set)
  local HEAD, timed = head(set), set.time
  if HEAD > 0 then top_line(self, frame, w, set) end
  local note = c.note or c.failed
  local foot = note and { warn(fold.fold(note, w - 2, 1, text.width)[1]) } or {}      -- 写在列表底下的话
  if news and news.since and rex.time.monotonic() - news.since >= TOLD then news = nil end
  c.told = news and not note and h - HEAD >= 4 and news or nil
  if c.told then
    foot = fold.fold(news.text, math.max(4, w - 2), 6, text.width)
    for i, l in ipairs(foot) do foot[i] = dim(l) end
  end
  if n == 0 then
    for i, l in ipairs((note or c.told) and text.wrap(note or news.text, math.max(4, w - 4)) or {}) do
      if HEAD + i <= h then frame:print(3, HEAD + i, dim(l)) end
    end
    return
  end

  -- 每条前面是序号，行数有限（右键展开的那条除外），条间空一行；放不下就滚动
  local digits = #tostring(n)
  local left = digits + 3
  local wide = math.max(4, w - left - 1)
  if c.laid ~= c.prompts or c.wide ~= wide or c.opened ~= c.open or c.set ~= set then
    c.laid, c.wide, c.opened, c.set, c.items, c.times = c.prompts, wide, c.open, set, {}, {}
    local before
    for i, q in ipairs(c.prompts) do
      c.items[i] = i == c.open and fold.full(q.text, wide, text.width) or fold.fold(q.text, wide, set.lines, text.width)
      c.times[i] = timed and fold.clock(q.time, before, wide) or nil
      before = q.time or before
    end
    c.spots, c.total = fold.stack(c.items, timed)
  end
  local room = math.max(1, h - HEAD - (#foot > 0 and #foot + 1 or 0))
  local focus = c.pick or math.min(c.busy or at and at.to or n, n)
  if focus ~= c.focus then c.focus, c.free = focus, nil end      -- 换了条目，列表就跟过去
  if c.anchor then
    local i, y = c.anchor.i, c.anchor.y
    local spot, tall = c.spots[i], math.min(#c.items[i], room)
    c.top, c.free, c.anchor = math.max(spot - math.max(0, y), spot + tall - room), true, nil
  end
  local first = c.spots[focus]
  local tall = math.max(1, math.min(#c.items[focus] + (timed and 1 or 0), room))
  local top, most = fold.scroll(c.top, first, first + tall - 1, room, c.total)
  if c.free then top = math.max(0, math.min(most, c.top)) end      -- 用户自己滚过，就停在那里
  c.top, c.most = top, most

  for i, lines in ipairs(c.items) do
    local on = at and i >= at.from and i <= at.to
    if c.busy then on = i == c.busy end
    for k = 0, #lines do      -- 末了多的一行是条间的空行，写发送时间，点它也算点这条
      local y = c.spots[i] + k - top
      if y >= 0 and y < room then
        y = y + HEAD + 1
        if k == 0 then
          local number = ("%-" .. digits .. "d"):format(i)
          frame:print(2, y, on and mark(number) or dim(number))
        end
        local l = lines[k + 1]
        if l then frame:print(left, y, i == c.pick and chosen(l) or on and accent(l) or l) end
        -- 正文已滚出顶上的不写，免得看成下一条的
        local time = k == #lines and y > HEAD + 1 and c.times[i]
        if time then frame:print(w - #time, y, dim(time)) end
        c.rows[y] = i
      end
    end
  end
  if most > 0 and c.sliding then
    local thumb = math.min(room, math.max(2, math.floor(room * room / c.total + 0.5)))
    local from = math.floor(top / most * (room - thumb) + 0.5)
    for y = from, from + thumb - 1 do frame:print(w, HEAD + 1 + y, dim("▕")) end
    c.bar = { x = w, y = HEAD + 1, thumb = thumb, room = room }
  end
  for i, l in ipairs(foot) do frame:print(2, h - #foot + i, l) end
end

-- 旧窗格沿用同一套方法和事件，保留原来的 ID、状态和位置。
for k, v in pairs(List) do legacy[k] = v end

-- 更早改过插件名的版本可能留下失效窗格。隔一会儿看两次都失效才收掉。
local function sweep(before)
  local dead = {}
  local got = rex.call("session.list", {})
  for _, s in ipairs(got and got.sessions or {}) do
    local view = rex.session.view{ session_id = s.session_id }
    for _, w in ipairs(view and view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          local creator = dock.creator(b)
          if creator then
            local at = { session_id = s.session_id, block_id = b.block_id }
            local ok, err = rex.block.call(creator, "about", at)
            if not ok and tostring(type(err) == "table" and err.message or err):find("plugin was removed", 1, true) then
              dead[b.block_id] = true
              if before and before[b.block_id] then
                if always then always.leaving(b.block_id) end
                rex.call("block.close", at)
              end
            end
          end
        end
      end
    end
  end
  if not before and next(dead) then rex.after(1, function() sweep(dead) end) end
end

rex.after(1, function() sweep() end)

-- 照设置接管各家的底栏，做过的不会再做。动了哪几家，在大纲底部说一声；还没人看见就留着，下次载入接着说
rex.after(2, function()
  local words = { PYTHON, "-I", store.script("takeover.py") or "takeover.py", "auto" }
  for _, who in ipairs(kinds.LIST) do
    local footer = SET.agents and SET.agents[who] and SET.agents[who].footer
    words[#words + 1] = who .. "=" .. (footer == true and "ours" or footer or "skip")
  end
  local r = rex.exec(words, { timeout = 120 })
  local got = r and r.ok and rex.json.decode(r.stdout) or {}
  local said = {}
  for i, kind in ipairs{ "taken", "restored", "failed" } do
    local list = got[kind] or {}
    if #list > 0 then said[#said + 1] = ({ "已接管底栏：", "已还原底栏：", "底栏没有接管成功：" })[i] .. table.concat(list, "、") .. (i == 1 and "。新开的会话生效，不想要就把 footer 设为 false" or "") end
  end
  local left = store.read("news")
  if left and left ~= "" and #(got.restored or {}) == 0 then table.insert(said, 1, left) end      -- 又还原了，前面的就不用说了
  if #said == 0 then return end
  news = { text = table.concat(said, "；") }
  store.later("news", news.text)
end)
rex.after(3, tell)      -- 重新载入后，上次没收尾的不算数
if always then always.start() end
titles.start(function(id) return outlines[id] and outlines[id].options.from end)

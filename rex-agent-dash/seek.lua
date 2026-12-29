-- 把某个 agent 窗格滚到指定的提问。
-- agent 都是全屏界面，对话不在 Rex 的回滚区里，只能替用户拨滚轮、读屏幕，看到那句为止。
-- 只依赖传进来的 io 表，便于脱离窗格测试：
--   io.screen() → 各行文字，读不到给 nil   io.wheel(up, n)   io.sleep(秒)   io.now() → 秒

local M = {}

-- 各家在提问行首画的记号；没列出的（Pi）不画记号
local MARK = { claude = "❯", codex = "›", antigravity = ">" }
-- 滚轮一格走几行、一次最多认几格；没列出的按一格一行、一次 BURST 格。
local BURST = 40
-- Codex 重绘时可能暂停读输入。只限制单次写入还会积压，必须等画面跟上再发下一批。
local PACE = {
  antigravity = { rows = 3, burst = 5, quiet = 0.05 },
  codex = { rows = 1.5, per_frame = 32, settle = 0.016 },
}
-- Codex 恢复的长对话分段载入，底部有这句时上面还有；撞到顶它就不载了，要退几行再翻
local MORE = { codex = "Earlier messages available" }

-- 右缘可能画着滚动条或刻度轨，会粘在提问行末
local RAIL = { "─", "━", "▲", "▼", "│", "┃", "█", "▐", "▕", "▓", "░" }

local FOOT = 6      -- 屏幕底部留给输入框的行数，里面的草稿不算提问；Antigravity 另算，见 foot
local STICKY = 2    -- 顶上这几行可能是吸顶条：只说明正读到哪条，不是原处
M.TOP = STICKY + 6   -- 跳过去以后，提问停在这几行以内（各家一格滚的行数不同，停得不一样准）
local LONG = 24     -- 字节数；半句至少这么长才敢按开头比对
-- 离开底部时界面会画出“回到底部”一类的提示；Pi 的来自扩展，未必有
local AWAY = { "%(click%) ↓", "Jump to bottom", "↓ Back to bottom", "↓ Jump to latest", "↓ %d+ lines?" }
local TELLS = { claude = true, codex = true, antigravity = true }
-- 各家新对话开场画的标志；Pi 换对话时当即报告，用不着看画面
local BANNER = { claude = "Claude Code v%d", codex = "OpenAI Codex %(v", antigravity = "Antigravity CLI %d" }
local GONE = "读不到那个窗格的画面"
local LOST = "界面上已经没有这一条了（多半是对话压缩过）"
local STUCK = "那个窗格滚不动（可能开着对话框，或内容不足一屏）"

-- 去掉空白和会被界面渲染掉的标记，两边才好比对
function M.canon(s)
  return (s:gsub("\194\160", ""):gsub("\227\128\128", ""):gsub("[%s%*`_#~]", ""))
end

local function starts(s, head) return s:sub(1, #head) == head end

local function same(row, key)
  if row == "" or key == "" then return false end
  if row == key then return true end
  local cut = row:match("^(.-)%.%.%.$") or row:match("^(.-)…$")   -- 吸顶条会截断长句
  if cut then return #cut >= LONG / 2 and starts(key, cut) end
  if #key >= LONG and starts(row, key) then return true end
  return #row >= LONG and starts(key, row)
end

local function trim(line)
  local cut
  repeat
    cut = false
    line = line:gsub("%s+$", "")
    for _, g in ipairs(RAIL) do
      if line:sub(-#g) == g then line, cut = line:sub(1, -#g - 1), true end
    end
  until not cut
  return line
end

local function body(line, agent)
  local mark = MARK[agent]
  line = trim(line):gsub("^[%s\194\160]+", "")
  if mark then
    if not starts(line, mark) then return nil end
    line = line:sub(#mark + 1)
  end
  return M.canon(line)
end

-- 屏幕底部有几行是输入框，里面的草稿不算提问。Antigravity 刚发出的提问紧贴着输入框，照固定行数会连它一起略过，
-- 所以找框上下那两条一样长的横线（下面还可能有几行底栏）；没找到（如开着对话框）仍按固定行数
local function foot(lines, agent)
  if agent ~= "antigravity" then return FOOT end
  local low
  for i = #lines, math.max(1, #lines - 20), -1 do
    local rule = lines[i]:gsub("%s+$", "")
    if rule ~= "" and rule:gsub("─", "") == "" then
      if low then return rule == low and #lines - i + 1 or FOOT end
      low = rule
    elseif not low and #lines - i >= 4 then return FOOT end
  end
  return FOOT
end

-- 屏幕上每一行可能是哪几条提问：{ {row=, cands={序号…}}, … }
function M.visible(lines, keys, agent)
  local out, last = {}, #lines - foot(lines, agent)
  for row = 1, last do
    local text = body(lines[row], agent)
    if text and text ~= "" then
      local cands = {}
      local function match(t)
        for i, key in ipairs(keys) do
          if same(t, key) then cands[#cands + 1] = i end
        end
      end
      match(text)
      -- 中英混排的长句会在空格处提前折行，首行太短认不出，接上后两行再比
      if #cands == 0 and #text < LONG and row > 1 then
        local long = text
        for k = row + 1, math.min(row + 2, last) do long = long .. M.canon(trim(lines[k])) end
        if #long >= LONG then match(long) end
      end
      if #cands > 0 then out[#out + 1] = { row = row, cands = cands } end
    end
  end
  return out
end

-- 两屏之间内容往下挪了几行（往回翻为正）；看不出来给 nil。guess 是预计行数，难分时取最近的
function M.shift(old, new, guess)
  local top, bottom = STICKY + 1, math.min(#old, #new) - FOOT
  -- 只拿一屏里不重复的行对位，且不看右缘（那里可能有滚动条）
  local function pick(lines)
    local out, count = {}, {}
    for i = top, bottom do
      local t = lines[i]:sub(1, 90):gsub("%s+$", "")
      out[i], count[t] = t, (count[t] or 0) + 1
    end
    for i, t in pairs(out) do if #t <= 6 or count[t] > 1 then out[i] = nil end end
    return out
  end
  local was, is = pick(old), pick(new)
  local best, score = nil, 1
  for d = -(bottom - top), bottom - top do
    if not guess or d * guess > 0 and math.abs(d) <= math.abs(guess) * 1.6 + 2 then
      local n = 0
      for i = math.max(top, top - d), math.min(bottom, bottom - d) do
        if was[i] and was[i] == is[i + d] then n = n + 1 end
      end
      if n > score or (n == score and best and guess and math.abs(d - guess) < math.abs(best - guess)) then
        best, score = d, n
      end
    end
  end
  return best
end

-- 给每行定序号。重复的提问（如几个“继续”）单看文字分不清，靠它上下已认出的提问推。
-- seen: 序号 → 虚拟行号（累计滚动量 + 屏幕行）
local function number(vis, seen, offset)
  local at = {}
  for _, v in ipairs(vis) do
    if #v.cands == 1 then
      at[v.row] = v.cands[1]
      if v.row > STICKY then seen[v.cands[1]] = offset + v.row end
    end
  end
  for k = #vis, 1, -1 do
    local v = vis[k]
    if #v.cands > 1 and v.row > STICKY then
      local pos, below, above, pick = offset + v.row, nil, nil, nil
      for i, p in pairs(seen) do
        if math.abs(p - pos) <= 1 then pick = i
        elseif p > pos then below = math.min(below or i, i)
        else above = math.max(above or i, i) end
      end
      if not pick then
        for _, c in ipairs(v.cands) do
          if below and c < below and (not above or c > above) then pick = c end
          if not below and above and c > above then pick = pick or c end
        end
      end
      if pick then at[v.row] = pick; seen[pick] = pos end
    end
  end
  return at
end

-- 是否离开了底部（只看下半截，免得把对话里的字当成提示）
local function away(lines)
  for i = math.max(1, #lines - 13), #lines do
    for _, p in ipairs(AWAY) do if lines[i]:find(p) then return true end end
  end
  return false
end

-- 像不像刚开的新对话：开场标志在屏上，原来的提问一条也不在，也不是往回翻到了开头
function M.fresh(lines, keys, agent)
  local banner = BANNER[agent]
  if not banner or away(lines) then return false end
  for row = 1, #lines - FOOT do
    if lines[row]:find(banner) then return #M.visible(lines, keys, agent) == 0 end
  end
  return false
end

-- 正读到哪里。规则：屏幕上看得到的提问都算；一条都看不到时，算正在读的那一轮。
-- last 是上次的结果（没有就给 nil）。返回 { from=, to=, row=第一条所在行, seen=是否真在屏上, bottom=是否在底部 }
function M.reading(lines, keys, agent, last)
  if #keys == 0 then return nil end
  last = last or { from = #keys, to = #keys }
  local vis = M.visible(lines, keys, agent)
  local function settle(k)      -- 重名的取夹在上下两条之间、离上次最近的
    local v = vis[k]
    if #v.cands == 1 then return v.cands[1] end
    local low, high = 0, #keys + 1
    for i, o in ipairs(vis) do
      if #o.cands == 1 then
        if i < k then low = math.max(low, o.cands[1]) elseif i > k then high = math.min(high, o.cands[1]) end
      end
    end
    local best
    for _, c in ipairs(v.cands) do
      if c > low and c < high and (not best or math.abs(c - last.to) < math.abs(best - last.to)) then best = c end
    end
    return best or v.cands[1]
  end
  local up = away(lines)
  -- 见过提示的界面，没有提示就是在底部
  local now, sticky = { seen = false, hinted = last.hinted or up or TELLS[agent] or false }, nil
  now.bottom = now.hinted and not up
  for k, v in ipairs(vis) do
    local i = settle(k)
    if v.row <= STICKY then sticky = i
    else
      if not now.from or i < now.from then now.from, now.row = i, v.row end
      if not now.to or i > now.to then now.to, now.low = i, v.row end
    end
  end
  if now.from then now.seen = true; return now end
  if sticky then now.from = sticky
  elseif now.bottom then now.from = #keys
  elseif last.seen then
    -- 上次还看得到、这次没了：靠上的是往下读过去了，靠下的是往回翻走了
    now.from = last.low <= (#lines - FOOT) / 2 and last.to or math.max(1, last.from - 1)
  else now.from = math.min(last.from, #keys) end
  now.to = now.from
  return now
end

local function changed(a, b)
  for i = 1, math.max(#a, #b) - FOOT do
    if a[i] ~= b[i] then return true end
  end
  return false
end

-- keys: 每条提问首行（canon 过）；want: 目标序号，比最后一条还大就是滚到底部。
-- 成功给 true，失败给 nil 和原因
function M.run(io, keys, want, agent, limit)
  local deadline = io.now() + (limit or 25)
  local pace = PACE[agent] or { rows = 1 }
  local s = io.screen()
  if not s then return nil, GONE end
  local twins = 0
  for _, k in ipairs(keys) do
    if keys[want] and (same(k, keys[want]) or same(keys[want], k)) then twins = twins + 1 end
  end
  -- 有重名的要逐屏对齐才数得准，每步多留些重叠
  local page = math.max(4, #s - FOOT - STICKY - (twins > 1 and 12 or 5))
  local seen, offset = {}, 0
  local budged = false   -- 这一趟到底有没有滚动过

  -- 拨 rows 行，等画面停稳；返回有没有动
  -- calm：等画面真停稳了再返回。赶路时不必，收尾时才要
  local function step(up, rows, calm)
    if pace.per_frame then rows = math.min(rows, pace.per_frame * pace.rows) end
    local before, left = s, math.max(1, math.floor(rows / pace.rows))
    while left > 0 do
      local n = math.min(left, pace.burst or BURST)
      io.wheel(up, n)
      left = left - n
      if left > 0 then io.sleep(pace.burst and 0.012 or 0.006) end
    end
    local start, moved, last = io.now(), false, before
    local still = start      -- 画面从什么时候起没再动
    while io.now() - start < (moved and 0.6 or 0.3) do
      io.sleep(0.008)
      local new = io.screen()
      if not new then s = nil; return false end
      moved = moved or changed(before, new)
      if changed(last, new) then still = io.now()
      elseif moved and io.now() - still >= (calm and pace.quiet or pace.settle or 0) then last = new; break end
      last = new
    end
    s, budged = last, budged or moved
    if moved then
      local d = rows <= page and M.shift(before, s, up and rows or -rows)
      if d then offset = offset - d else seen, offset = {}, 0 end
    end
    return moved
  end

  local function lost() return nil, budged and LOST or STUCK end
  local function more() return MORE[agent] and table.concat(s, "\n", #s - 3):find(MORE[agent], 1, true) end

  if want > #keys then
    -- agent 正在输出时画面一直在变，不能只等它不动：见过离底提示的，提示没了就是到了
    local told = away(s)
    while io.now() < deadline and step(false, page * 20) do
      local now = away(s)
      if told and not now then break end
      told = told or now
    end
    if not s then return nil, GONE end
    return true
  end

  if twins > 1 then   -- 先回到底部，从最后一条往上数
    while io.now() < deadline and step(false, page * 6) do end
    if not s then return nil, GONE end
    seen, offset = { [#keys + 1] = #s }, 0
  end

  local known, up = #keys + 1, nil   -- 最近认出的序号；开头当作在最底下
  local topped, turns, edge = false, 0, nil
  while io.now() < deadline do
    local at = number(M.visible(s, keys, agent), seen, offset)
    local here, first, final
    for row, i in pairs(at) do
      if i == want and (row > STICKY or edge == "top") then here = row end
      first, final = math.min(first or i, i), math.max(final or i, i)
    end
    if here then
      -- 收尾：把它挪到靠近顶端的地方，回答才看得全。各家停得快慢不一，停稳了再量，挪完再核对
      local top      -- 屏上最靠前的是第几条，目标不在屏上时靠它判断往哪边找
      local function locate()
        io.sleep(pace.quiet or 0.03)
        for _ = 1, 20 do
          local fresh = io.screen()
          if not fresh then s = nil; return nil end
          local same_view = not changed(s, fresh)
          s = fresh
          if same_view then break end
          io.sleep(pace.quiet or 0.03)
        end
        local found
        top = nil
        for row, i in pairs(number(M.visible(s, keys, agent), seen, offset)) do
          if i == want and (row > STICKY or edge == "top") then found = row end
          top = math.min(top or i, i)
        end
        return found
      end
      if pace.quiet then here = locate() end
      for _ = 1, 6 do
        if not s then return nil, GONE end
        local extra = here and here - (STICKY + 2)
        if not extra then      -- 滚过头了，往回找
          step(top and top >= want or not top and not up, page / 2, true)
        elseif extra >= pace.rows and not step(false, extra, true) then break end   -- 已经到底，挪不上去
        if not s then return nil, GONE end
        here = locate()
        if here and here <= M.TOP then break end
      end
      return true
    end
    if first then
      -- 从顶上往下走，头一个认出的就已经在目标之后：目标不在界面里
      if topped and known == 0 and first > want then return lost() end
      known = first > want and first or final < want and final or want
      -- 前后两条都在眼前，中间那条认不出文字（如只有图片）：就停在这里
      if first < want and final > want then
        for _, i in pairs(at) do      -- 或者它紧贴在吸顶条下面，往下让两行
          if i == want then step(true, STICKY + 1, true); break end
        end
        return s and true or nil, GONE
      end
    end

    local was = up
    up = known >= want
    if was ~= nil and up ~= was then
      turns = turns + 1
      if turns > 5 then return lost() end
    end
    -- 离得远就大步走；冲过头折回来以后改成一页一页，免得来回跨过它。
    -- 重名的要数着走、分段载入的翻快了会撞顶，也都不大步
    local gap = math.abs(known - want)
    local leap = (twins > 1 or turns > 0 or up and more()) and 1 or gap >= 6 and (up and 6 or 20) or gap >= 3 and 3 or 1
    if step(up, page * leap) then
      edge = nil
    elseif not s then
      return nil, GONE
    elseif up and more() then
      step(false, 9)
      io.sleep(0.15)
    elseif up then
      if edge == "top" then return lost() end
      edge, topped = "top", true
      local got = number(M.visible(s, keys, agent), seen, offset)
      if not next(got) then known = 0 end
      for _, i in pairs(got) do if i > want then return lost() end end
    else
      if edge == "bottom" then return lost() end
      edge, known = "bottom", #keys + 1
    end
  end
  return nil, "滚了太久没找到，已停下"
end

-- agent 自己这时要不要用 ⌥↑（prev）、⌥↓（next）：看屏幕底部写着的按键提示。
-- Codex 和 Pi 用 ⌥↑ 取回排队的消息；Pi 的 /scoped-models 用这两个键给模型排序；Claude 的会话列表用它们跳到上一组、下一组。
-- 只认底部那几行里完整的提示，免得对话里谈到这些字眼也算
local LIST = { "\n❯ describe a task for a new session", "enter to %a+ · space to reply · ", "enter to create · esc twice to clear" }
local HINTS = {
  claude = { prev = LIST, next = LIST },
  codex = { prev = { "edit last queued message" } },
  pi = { prev = { "↳ [^\n]- to edit all queued messages", "/%S+%s+reorder%s+·" }, next = { "/%S+%s+reorder%s+·" } },
}
local BOTTOM = 14

-- Claude 的 /diff 面板开在右侧，头一行末尾是关闭按钮。文件多得放不下时用这两个键翻，列表上下写着还有几个没露出来
local function diff_panel(lines)
  local open = false
  for i = 1, math.min(3, #lines) do open = open or lines[i]:find("│%s+✕%s*$") ~= nil end
  for _, l in ipairs(open and lines or {}) do
    if l:find("│%s*↑ %d+ more above") or l:find("│%s*↓ %d+ more below") then return true end
  end
  return false
end

-- 这家有没有可能自己要用，值不值得读一遍屏幕
function M.wary(who) return HINTS[who] ~= nil end

function M.claims(text, who, name)
  local hints = HINTS[who] and HINTS[who][name]
  if not hints then return false end
  local lines = {}
  for line in (text or ""):gmatch("[^\n]+") do
    if line:find("%S") then lines[#lines + 1] = line end
  end
  if who == "claude" and diff_panel(lines) then return true end
  local tail = "\n" .. table.concat(lines, "\n", math.max(1, #lines - BOTTOM + 1))
  for _, h in ipairs(hints) do if tail:find(h) then return true end end
  return false
end

return M

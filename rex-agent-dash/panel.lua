-- 用量的排版：给定宽高，返回一行行的 { {x, 文字, 颜色名}, … }，x 从 0 数。measure(s) 给显示宽度，便于脱离 Rex 测试。
-- d = { model = {名称, 渐变色名, 供应商, 变体}, effort = { at = 第几档, of = 共几档, text, color }, nums = {数据…},
--       cost = {一种货币一段…}, cost_label, cost_more = 金额后面的记号,
--       spend = 每条提问花了多少，各分成几段, tint = 柱子用的渐变色名, balance = {label, value}, gauges = {余量…} }
--   数据 = { label, value = {文字, 颜色名}, more = 紧跟在后面的几段文字, room = 它们至少按几列算, least = 数值按至少几列算, short、tight = 挤的时候的写法和列数, row = 分两行时在第几行 }
--   余量 = { name, value = 百分比（不知道就空着）, color, note = 名称后面的小字, room = 小字最多几列, more = 小字后面的括注或次数 }
-- 从上到下：分隔线，模型与档位，一行数据，几个圆环，余额，金额与每条提问的花费
local M = {}

local atan2 = math.atan2 or math.atan
local floor, max, min = math.floor, math.max, math.min
local unpack = table.unpack or unpack
local width

local function span(list) local n = 0 for _, s in ipairs(list) do n = n + width(s[1]) end return n end
local function put(row, x, list)
  for _, s in ipairs(list) do
    if s[1] ~= "" then row[#row + 1] = { x, s[1], s[2] } end
    x = x + width(s[1])
  end
end
local function stack(...)
  local out = {}
  for _, rows in ipairs{ ... } do for _, r in ipairs(rows) do out[#out + 1] = r end end
  return out
end
local function chars(s) return s:gmatch("[%z\1-\127\194-\244][\128-\191]*") end

-- 太长就截短
function M.clip(s, W, measure)
  width = measure or width
  if width(s) <= W then return s end
  local out, n = "", 0
  for c in chars(s) do
    if n + width(c) > W - 1 then break end
    out, n = out .. c, n + width(c)
  end
  return W > 0 and out .. "…" or ""
end

-- 几段文字铺满一行，隔得一样开：给出各段从哪一列起。除不尽的从两头往中间一格一格加，左右对称；剩下一格就空在行末
local function places(sizes, W)
  local out, free, n = {}, W, #sizes - 1
  for _, w in ipairs(sizes) do free = free - w end
  local gap = n > 0 and floor(free / n) or 0
  local extra, x = floor((free - gap * n) / 2), n == 0 and floor(free / 2) or 0
  for i, w in ipairs(sizes) do
    out[i] = x
    x = x + w + gap + ((i <= extra or i > n - extra) and 1 or 0)
  end
  return out, gap
end
local function justify(texts, W)
  local row, sizes = {}, {}
  for i, text in ipairs(texts) do sizes[i] = span(text) end
  for i, x in ipairs(places(sizes, W)) do put(row, x, texts[i]) end
  return row
end

-- ---- 模型与档位 ----

-- 档位条：一档一个点，到当前这档为止点亮，把 room 列铺满，点与点至少隔一格。放不下返回 nil。
-- 和模型名同在一行时点距都一样，除不尽的留在左边；自己占一行时首尾贴边，点距至多差一格
local function dots(e, room, alone)
  local step = floor((room - 1) / (e.of - 1))
  if step < 2 then return nil end
  local out = {}
  local function spot(i) return alone and floor((room - 1) * (i - 1) / (e.of - 1) + 0.5) or step * (i - 1) end
  for i = 1, e.of do
    local on = i <= e.at
    if i > 1 then out[#out + 1] = { (on and "━" or "─"):rep(spot(i) - spot(i - 1) - 1), on and e.color or "track" } end
    out[#out + 1] = { i < e.at and "●" or on and "◉" or "○", on and e.color or "dim" }
  end
  return out
end

-- 模型（供应商）和档位依次写在一行，放不下就从供应商或档位那里换行。一行都写不下的名称才截短
local function head(d, W)
  local e, m, rows = d.effort, d.model, {}
  local bar = e and e.at and e.of > 1
  local function finish(row, x)      -- 从 x 往右写上档位，隔一格；放不下返回 false
    local tail = bar and dots(e, W - x - 1) or e and not bar and width(e.text) < W - x and { { e.text, e.color } }
    if tail then put(row, W - span(tail), tail) end
    return tail and true or false
  end
  if m then
    local row, after, below = {}, m[3], nil
    if after and width(m[1]) + 1 + width(after) > W and width(after) <= W then
      below = {}
      put(below, 0, { { after, "dim" } })
      if e and not finish(below, width(after)) then below = nil end
    end
    after = not below and after and M.clip(after, W - min(6, width(m[1])) - 1) or ""
    local room = W - (after ~= "" and width(after) + 1 or 0)
    local mark = m[4] and " [" .. m[4] .. "]" or ""
    if m[4] and width(m[1] .. mark) + (bar and 2 * e.of or 0) > room then
      mark = "·" .. m[4]      -- 窄栏给档位条让两列
    end
    local name = M.clip(m[1], room - width(mark)) .. M.clip(mark, room)
    local n, i, x = 0, 0, 0
    for _ in chars(name) do n = n + 1 end
    for c in chars(name) do
      if c ~= " " then row[#row + 1] = { x, c, ("%s@%.2f"):format(m[2], i / max(1, n - 1)) } end
      i, x = i + 1, x + width(c)
    end
    if below then return { row, below } end
    if after ~= "" then put(row, x + 1, { { after, "dim" } }); x = x + 1 + width(after) end
    rows[1] = row
    if finish(row, x) then return rows end
  end
  if e then
    local row = {}
    put(row, 0, bar and dots(e, W, true) or { { M.clip(e.text, W), e.color } })
    rows[#rows + 1] = row
  end
  return rows
end

-- ---- 数据与金额 ----

-- 一项数据：标签是一个符号就紧贴数值，是字母就隔一格
local function word(it, brief)
  local v = { brief and it.short or it.value[1], it.value[2] }
  local text = { { it.label .. (width(it.label) > 1 and " " or ""), "dim" }, v }
  for _, s in ipairs(it.more or {}) do text[#text + 1] = s end
  return text
end
local function size(it, brief)      -- 按数值最长时算，免得数字一变就换样子
  local text = word(it, brief)
  return max(span(text), width(text[1][1]) + (brief and it.tight or it.least) + (it.room or 0))
end
local function total(list, brief)
  local n = max(0, #list - 1)
  for _, it in ipairs(list) do n = n + size(it, brief) end
  return n
end

-- 能写一行就写一行，挤了先省去小数，再不行分两行、各项上下对齐，还不行就一项一行
local function numbers(list, W)
  if #list == 0 then return {} end
  for _, brief in ipairs{ false, true } do
    if total(list, brief) + (brief and 0 or #list - 1) <= W then      -- 不省小数时至少隔两格
      local texts = {}
      for i, it in ipairs(list) do texts[i] = word(it, brief) end
      return { justify(texts, W) }
    end
  end
  local two = { {}, {} }
  for _, it in ipairs(list) do table.insert(two[it.row], it) end
  for _, brief in ipairs{ false, true } do
    local rows, sizes = { {}, {} }, {}
    for _, items in ipairs(two) do for i, it in ipairs(items) do sizes[i] = max(sizes[i] or 0, size(it, brief)) end end
    local at, gap = places(sizes, W)
    if #two[1] > 0 and #two[2] > 0 and gap > 0 then
      for k, items in ipairs(two) do for i, it in ipairs(items) do put(rows[k], at[i], word(it, brief)) end end
      return rows
    end
  end
  local rows = {}
  for i, it in ipairs(list) do
    local n = width(it.value[1])
    rows[i] = {}
    local tail = it.more and n + span(it.more) <= W and it.more or {}
    n = n + span(tail)
    if width(it.label) + 1 + n <= W then put(rows[i], 0, { { it.label, "dim" } }) end
    put(rows[i], max(0, W - n), { it.value, unpack(tail) })
  end
  return rows
end

local function centre(lines, W)
  local rows = {}
  for i, text in ipairs(lines) do
    rows[i] = {}
    put(rows[i], max(0, floor((W - span(text)) / 2)), text)
  end
  return rows
end

local function braille(bits)
  local v = 0x2800 + bits
  return string.char(0xE0 + floor(v / 4096), 0x80 + floor(v / 64) % 64, 0x80 + v % 64)
end
local DOTS = { 64, 4, 2, 1 }      -- 盲文左边一列，从下往上
local BARS = 6      -- 至少要画得下这么多根

-- 整场对话的花费分成至多 N 段：{ 高低, 渐变色里的位置 }。条数少时一条提问拆成几段，每段是一次或几次请求；
-- 条数多时几条并成一段，取平均。所以总是从头画到尾，两头都不缺
local function slices(spend, N)
  local out, n = {}, #spend
  if n >= N then
    for j = 1, N do
      local from, to, sum = floor(n * (j - 1) / N) + 1, floor(n * j / N), 0
      for i = from, to do for _, v in ipairs(spend[i]) do sum = sum + v end end
      out[j] = { sum / (to - from + 1), (j - 1) / max(1, N - 1) }
    end
    return out
  end
  local share, free = {}, N - n
  for i = 1, n do share[i] = 1 end
  while free > 0 do      -- 每条先占一根，余下的轮流给拆得最粗的
    local at, low
    for i, v in ipairs(spend) do
      if share[i] < #v and (not low or share[i] / #v < low) then at, low = i, share[i] / #v end
    end
    if not at then break end
    share[at], free = share[at] + 1, free - 1
  end
  for i, v in ipairs(spend) do
    for j = 1, share[i] do
      local from, to, sum = floor(#v * (j - 1) / share[i]) + 1, floor(#v * j / share[i]), 0
      for k = from, to do sum = sum + v[k] end
      out[#out + 1] = { sum / (to - from + 1) * #v / share[i], n > 1 and (i - 1) / (n - 1) or #out / max(1, N - 1) }
    end
  end
  return out
end

-- 点阵细柱，两行高，一段一根，从第 x 列画起。还没用到的位置留一个暗点。高低差压小一些，便宜的也看得见
local function chart(d, x, N, upper, lower)
  local list, top = slices(d.spend, N), 0
  for _, s in ipairs(list) do top = max(top, s[1]) end
  for i = 1, N do
    local s = list[i]
    local tall = s and max(1, floor(8 * (top > 0 and s[1] / top or 0) ^ 0.6 + 0.5)) or 0
    local bits = { 0, 0 }
    for k = 1, tall do bits[k > 4 and 2 or 1] = bits[k > 4 and 2 or 1] + DOTS[(k - 1) % 4 + 1] end
    local color = s and ("%s~%.2f"):format(d.tint, s[2]) or "track"
    lower[#lower + 1] = { x + i - 1, braille(max(bits[1], 64)), color }
    if bits[2] > 0 then upper[#upper + 1] = { x + i - 1, braille(bits[2]), color } end
  end
end

-- 金额写在最下面，右边画每条提问的花费；放不下，或 flat 为真时，金额单独居中。余额另写一行。几种货币用加号连着，放不下就分行
local function money(d, W, flat)
  local lines, all = {}, nil
  if #d.cost > 0 then
    all = word{ label = d.cost_label, value = d.cost[1] }
    lines = { all }
    for i = 2, #d.cost do
      all[#all + 1] = { " + ", "dim" }
      all[#all + 1] = d.cost[i]
    end
    if span(all) + (d.cost_more and 1 or 0) > W then
      lines = {}
      for i, c in ipairs(d.cost) do lines[i] = i == 1 and span{ all[1], c } <= W and { all[1], c } or { c } end
    end
  end
  if d.cost_more and lines[1] and span(lines[#lines]) < W then table.insert(lines[#lines], d.cost_more) end
  local left = lines[1] and max(7, span(lines[1])) + 2 or 0      -- 金额按七列算，免得多一位数柱子就挪动
  if d.spend and not flat and #lines < 2 and W - left >= BARS then
    local upper, lower = {}, {}
    if lines[1] then put(lower, 0, lines[1]) end
    chart(d, left, W - left, upper, lower)
    return stack(centre({ d.balance and word(d.balance) }, W), { upper, lower })
  end
  if d.balance then table.insert(lines, 1, word(d.balance)) end
  return centre(lines, W)
end

-- ---- 余量 ----

local BIT = { { 1, 8 }, { 2, 16 }, { 4, 32 }, { 64, 128 } }
local RING = 8      -- 每个圆环连同两边的空隙占几列

local function number(g) return g.value and tostring(g.value) or "--", g.value and g.color or "dim" end
local function small(g) return (g.note or "") .. (g.more or "") end
local function room(g) return g.room + width(g.more or "") end      -- 小字按最长时算

-- 写在圆环下面的字，次数紧跟着总量：400k⊟8
local function under(g)
  local note = (g.note or "") .. (g.more or ""):gsub("^ ", "")
  return g.name .. (g.name ~= "" and note ~= "" and " " or "") .. note
end

-- 宽 14 点、高 12 点，共 64 点。右上角各排从离中线第几点画到第几点，翻转后拼出整圈。
-- 内圈留出直径 10 点的圆，空白从上往下逐排扩宽到 4、6、8、10 点。顶端仍只用两点标出首尾 1%。
local ARC = { { 1, 3 }, { 3, 5 }, { 4, 6 }, { 5, 7 }, { 6, 7 }, { 6, 7 } }

-- 一个盲文字符里的点只能同色，轮廓始终画全。从十二点起顺时针排，正左、正右同角度的两格一起变色。
-- 数字是一位或三位时 odd = 1，整个圆环右移一个点（半列），圆心才对得准。
local function shape(odd)
  local cells = {}
  for i = 0, 3 * RING - 1 do
    local r, c = floor(i / RING), i % RING
    local bits, count, u, v = 0, 0, 0, 0
    for y = 4 * r, 4 * r + 3 do
      local arc = ARC[min(y, 11 - y) + 1]
      for x = 2 * c, 2 * c + 1 do
        local right = x - RING - odd + 0.5
        local dx = math.abs(right) + 0.5
        if dx >= arc[1] and dx <= arc[2] then
          bits, count = bits + BIT[y % 4 + 1][x % 2 + 1], count + 1
          u, v = u + right, v + 5.5 - y
        end
      end
    end
    if count > 0 then
      cells[#cells + 1] = { row = r + 1, col = c, glyph = braille(bits), count = count, turn = atan2(u, v) % (2 * math.pi) }
    end
  end
  table.sort(cells, function(a, b) return a.turn < b.turn end)
  local segments, total = {}, 0
  for _, cell in ipairs(cells) do
    local part = segments[#segments]
    if not part or part.turn ~= cell.turn then
      part = { turn = cell.turn }
      segments[#segments + 1] = part
    end
    part[#part + 1] = cell
    total = total + cell.count
    part.stop = total
  end
  -- 各段按点数分配百分比。头尾各留给一个百分点，只调整紧邻的两段。
  for i, part in ipairs(segments) do
    part.start = i == 1 and 0 or segments[i - 1].stop
    part.stop = part.stop * 100 / total
    if i == 1 then part.stop = 1 end
    if i == #segments - 1 then part.stop = 99 end
  end
  return segments
end
local SHAPES = { [0] = shape(0), [1] = shape(1) }

local function ring(g)
  local s, color = number(g)
  local odd, rows = #s % 2, { {}, {}, {} }
  local parts, value = SHAPES[odd], g.value or 0
  -- 明暗交界的整段按比例过渡，同一格里的灰点不会再被挖掉。
  for _, part in ipairs(parts) do
    local ink = "track"
    if value >= part.stop then ink = color
    elseif value > part.start then ink = ("%s~%.4f"):format(color, (value - part.start) / (part.stop - part.start)) end
    for _, cell in ipairs(part) do
      table.insert(rows[cell.row], { cell.col, cell.glyph, ink })
    end
  end
  table.insert(rows[2], { (RING + odd - #s) / 2, s, color })
  return rows
end

-- 几个圆环等距并排，名称和小字居中写在各自下面。按小字最长时算，放得下才画，免得时间一变就换样子
local function rings(d, W)
  local n = #d.gauges
  if n < 2 then return nil end
  local pitch = floor(W / n)      -- 每个圆环占多宽
  local left, free, rows = floor((W - pitch * (n - 1) - RING) / 2), 0, { {}, {}, {}, {} }
  if left < 0 or pitch < RING then return nil end
  for i, g in ipairs(d.gauges) do
    local heart = left + pitch * (i - 1) + RING / 2
    local w = (g.name ~= "" and width(g.name) + 1 or 0) + room(g)
    if heart - floor(w / 2) < free then return nil end
    free = heart + math.ceil(w / 2) + 1
  end
  if free - 1 > W then return nil end
  for i, g in ipairs(d.gauges) do
    for k, row in ipairs(ring(g)) do for _, s in ipairs(row) do table.insert(rows[k], { left + pitch * (i - 1) + s[1], s[2], s[3] }) end end
    local heart, text = left + pitch * (i - 1) + RING / 2, under(g)
    put(rows[4], heart - floor(width(text) / 2), { { text, "dim" } })
  end
  return rows
end

-- 一项一行。bar 为真时画进度格，把数字以外的地方铺满，至少五格；再窄或 bar 为假时只写数字
local function cells(d, W, bar)
  local name, note, short = 0, 0, 0
  for _, g in ipairs(d.gauges) do name, note, short = max(name, width(g.name)), max(note, room(g)), max(short, g.room) end
  if name > 0 then name = name + 1 end
  local k, tail = 0, 0
  for _, try in ipairs(bar and { { 5, note }, { 5, short }, { 5, 0 }, { 0, short } } or { { 0, note }, { 0, short } }) do
    local free = W - name - 3 - (try[2] > 0 and try[2] + 1 or 0)
    if free >= (try[1] > 0 and try[1] + 1 or 1) then k, tail = try[1] > 0 and free - 1 or 0, try[2]; break end
  end
  local rows = {}
  for i, g in ipairs(d.gauges) do
    local row, x, s, color = {}, name, number(g)
    if name + 3 <= W then put(row, 0, { { g.name, "dim" } }) else x = 0 end
    if k > 0 then
      local v = g.value or 0
      local on = floor(k * v / 100 + 0.5)
      if v > 0 and v < 100 then on = max(1, min(k - 1, on)) end
      put(row, x, { { ("■"):rep(on), g.color }, { ("■"):rep(k - on), "track" } })
      x = x + k + 1
    end
    put(row, name == 0 and k == 0 and 0 or x + 3 - #s, { { s, color } })
    local text = tail == note and small(g) or tail > 0 and g.note or ""
    put(row, W - width(text), { { text, "dim" } })
    rows[i] = row
  end
  return rows
end

-- 全写在一行，几项之间隔得一样开。没有标签的带上小字才认得出。放不下返回 nil
local function line(d, W)
  local texts, all = {}, #d.gauges - 1
  for i, g in ipairs(d.gauges) do
    local s, color = number(g)
    local bare = g.name == ""
    local note = bare and small(g) or (g.more or ""):gsub("^ ", "")
    texts[i] = { { g.name .. (bare and "" or " "), "dim" }, { s, color }, { (note ~= "" and " " or "") .. note, "dim" } }
    all = all + width(texts[i][1][1]) + 3 + (bare and room(g) or width(g.more or ""))
  end
  if all > W then return nil end
  return #texts > 0 and { justify(texts, W) } or {}
end

local GAP, HALF = 4, 27      -- 够宽时余量挪到右边：和左边隔开多少、占多宽

-- H 是最多能占的行数，连分隔线在内。放不下就依次去掉柱子、把圆环改成进度格、改成一行数字，再不行舍掉 token、舍掉余量
function M.layout(d, W, H, measure, gauge)
  width = measure
  if not (d.model or d.effort or #d.nums + #d.gauges + #d.cost > 0 or d.balance or d.spend) then return {} end
  local rule = { { { 0, ("─"):rep(W), "track" } } }
  local function gauges(w)
    return gauge == "ring" and rings(d, w) or cells(d, w, gauge ~= "text")
  end

  if #d.nums > 0 and #d.gauges > 0 and W >= 2 * HALF + GAP then
    local L, right = W - HALF - GAP, gauges(HALF)
    local rows, cost = stack(head(d, L), numbers(d.nums, L)), money(d, L)
    while #rows + #cost < #right do rows[#rows + 1] = {} end      -- 金额和右边的末行齐平
    rows = stack(rows, cost)
    for i, r in ipairs(right) do
      rows[i] = rows[i] or {}
      for _, s in ipairs(r) do table.insert(rows[i], { s[1] + L + GAP, s[2], s[3] }) end
    end
    if #rows < H then return stack(rule, rows) end
  end

  local top, nums, cost = head(d, W), numbers(d.nums, W), money(d, W, true)
  local short = line(d, W) or cells(d, W, false)
  for _, rows in ipairs{ stack(rule, top, nums, gauges(W), money(d, W)), stack(rule, top, nums, gauges(W), cost), stack(rule, top, nums, cells(d, W, gauge ~= "text"), cost),
    stack(rule, top, nums, short, cost), stack(rule, top, short, cost), stack(rule, top, short), stack(rule, top) } do
    if #rows <= H then return rows end
  end
  return {}
end

return M

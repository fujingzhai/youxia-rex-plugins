-- 用量的排版：给定宽高，返回一行行的 { {x, 文字, 颜色名}, … }，x 从 0 数。measure(s) 给显示宽度，便于脱离 Rex 测试。
-- d = { model = {名称, 渐变色名}, effort = { at = 第几档, of = 共几档, text, color }, nums = {数据…},
--       cost = {一种货币一段…}, cost_label, gauges = {余量…} }
--   数据 = { label, value = {文字, 颜色名}, least = 数值按至少几列算, short、tight = 挤的时候的写法和列数, row = 分两行时在第几行 }
--   余量 = { name, value = 百分比（不知道就空着）, color, note = 名称后面的小字, room = 小字最多几列 }
-- 从上到下：分隔线，模型与档位，一行数据，几个圆环，金额
local M = {}

local atan2 = math.atan2 or math.atan
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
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

-- ---- 模型与档位 ----

-- 档位条：一档一个点，到当前这档为止点亮。step 是点与点隔几列，1 就是只有点、没有连线
local function dots(e, step)
  local out = {}
  for i = 1, e.of do
    local on = i <= e.at
    if i > 1 and step > 1 then out[#out + 1] = { (on and "━" or "─"):rep(step - 1), on and e.color or "track" } end
    out[#out + 1] = { i < e.at and "●" or on and "◉" or "○", on and e.color or "dim" }
  end
  return out
end

-- 模型靠左，档位靠右、约占一半。放不下时先缩短档位条，再截短模型名
local function head(d, W)
  local e, row, name, tail = d.effort, {}, d.model and d.model[1], nil
  if e and e.at and e.of > 1 then
    local step = floor((min(20, ceil((W - 3) / 2) + 1, name and W - width(name) - 1 or W) - 1) / (e.of - 1))
    if step < 1 then step = W - 2 * e.of >= 10 and 2 or 1 end
    tail = dots(e, step)
  elseif e then tail = { { e.text, e.color } } end
  if tail and span(tail) > (name and W - 5 or W) then tail = nil end
  if tail then put(row, name and W - span(tail) or 0, tail) end
  if name then
    name = M.clip(name, tail and W - span(tail) - 1 or W)
    local n, i, x = 0, 0, 0
    for _ in chars(name) do n = n + 1 end
    for c in chars(name) do
      if c ~= " " then row[#row + 1] = { x, c, ("%s@%.2f"):format(d.model[2], i / max(1, n - 1)) } end
      i, x = i + 1, x + width(c)
    end
  end
  return #row > 0 and { row } or {}
end

-- ---- 数据与金额 ----

-- 一项数据：标签是一个符号就紧贴数值，是字母就隔一格
local function word(it, brief)
  local v = { brief and it.short or it.value[1], it.value[2] }
  return { { it.label .. (width(it.label) > 1 and " " or ""), "dim" }, v }
end
local function size(it, brief)      -- 按数值最长时算，免得数字一变就换样子
  local text = word(it, brief)
  return max(span(text), width(text[1][1]) + (brief and it.tight or it.least))
end
local function total(list, brief)
  local n = max(0, #list - 1)
  for _, it in ipairs(list) do n = n + size(it, brief) end
  return n
end

-- 写在一行：首尾贴边，中间隔得一样开，除不尽的留在前后两组之间；太宽时最多隔八列，整体居中
local function spread(list, W, brief)
  local row, free, texts, split = {}, W, {}, nil
  for i, it in ipairs(list) do
    texts[i] = word(it, brief)
    free = free - span(texts[i])
    if i > 1 and it.row ~= list[i - 1].row then split = i end
  end
  local n = #list - 1
  local gap = n > 0 and min(8, floor(free / n)) or 0
  local spare = free - gap * n
  local x = (gap == 8 or n == 0 or not split) and floor(spare / 2) or 0
  for i, text in ipairs(texts) do
    if i == split and gap < 8 then x = x + spare end
    put(row, x, text)
    x = x + span(text) + gap
  end
  return row
end

-- 能写一行就写一行，不行先省去小数，再不行分两行、各项上下对齐，还不行就一项一行
local function numbers(list, W)
  if #list == 0 then return {} end
  for _, brief in ipairs{ false, true } do if total(list, brief) <= W then return { spread(list, W, brief) } end end
  local two, n = { {}, {} }, 0
  for _, it in ipairs(list) do table.insert(two[it.row], it) end
  n = max(#two[1], #two[2])
  for _, brief in ipairs{ false, true } do
    local rows, ok = {}, #two[1] > 0 and #two[2] > 0
    for k, items in ipairs(two) do
      local row, free = {}, 0
      for i, it in ipairs(items) do
        local x = floor(W * (i - 1) / n + 0.5)
        ok = ok and x >= free and x + size(it, brief) <= W
        put(row, x, word(it, brief))
        free = x + size(it, brief) + 1
      end
      rows[k] = row
    end
    if ok then return rows end
  end
  local rows = {}
  for i, it in ipairs(list) do
    local n = width(it.value[1])
    rows[i] = {}
    if width(it.label) + 1 + n <= W then put(rows[i], 0, { { it.label, "dim" } }) end
    put(rows[i], max(0, W - n), { it.value })
  end
  return rows
end

-- 金额居中，几种货币用加号连着；放不下就一种一行
local function money(d, W)
  if #d.cost == 0 then return {} end
  local label = { d.cost_label .. (d.cost_label ~= "" and " " or ""), "dim" }
  local all, rows = { label }, {}
  for i, c in ipairs(d.cost) do
    if i > 1 then all[#all + 1] = { " + ", "dim" } end
    all[#all + 1] = c
  end
  local lines = { all }
  if span(all) > W then
    lines = {}
    for i, c in ipairs(d.cost) do lines[i] = i == 1 and span{ label, c } <= W and { label, c } or { c } end
  end
  for i, text in ipairs(lines) do
    rows[i] = {}
    put(rows[i], max(0, floor((W - span(text)) / 2)), text)
  end
  return rows
end

-- ---- 余量 ----

local function braille(bits)
  local v = 0x2800 + bits
  return string.char(0xE0 + floor(v / 4096), 0x80 + floor(v / 64) % 64, 0x80 + v % 64)
end
local BIT = { { 1, 8 }, { 2, 16 }, { 4, 32 }, { 64, 128 } }
local RING = 6      -- 圆环多宽

local function number(g) return g.value and tostring(g.value) or "--", g.value and g.color or "dim" end

-- 圆环：盲文点拼成，6 列 3 行即 12×12 点。只用下面 11 排，点距竖着略大，这样才圆，也和上一行的字隔开一点。
-- 从十二点起顺时针画，数字写在圆心
local function ring(g)
  local rows = {}
  for r = 0, 2 do
    local row = {}
    for c = 0, RING - 1 do
      local on, off, bits = 0, 0, 0
      for y = 0, 3 do
        for x = 0, 1 do
          local dx, dy = c * 2 + x - 5.5, (r * 4 + y - 6) * 1.1
          local far = math.sqrt(dx * dx + dy * dy)
          if r * 4 + y > 0 and far <= 6.05 and far > 4.1 then
            local turn = atan2(dx, -dy) / (2 * math.pi) % 1
            bits = bits + BIT[y + 1][x + 1]
            if turn < (g.value or 0) / 100 then on = on + 1 else off = off + 1 end
          end
        end
      end
      if bits > 0 then row[#row + 1] = { c, braille(bits), on > off and g.color or "track" } end
    end
    rows[#rows + 1] = row
  end
  local s, color = number(g)
  local at = 3 - ceil(#s / 2)
  local middle = { { at, s, color } }
  for _, dot in ipairs(rows[2]) do if dot[1] < at or dot[1] >= at + #s then middle[#middle + 1] = dot end end      -- 给数字让出位置
  rows[2] = middle
  return rows
end

-- 圆环从哪一列起：三个以上时首尾贴边，两个时各居一半的正中
local function spot(i, n, W)
  if n < 3 then return floor(W * (i - 0.5) / n - RING / 2) end
  return floor((W - RING) * (i - 1) / (n - 1))
end
local function under(x, n, W) return max(0, min(W - n, x + RING / 2 - floor(n / 2))) end      -- n 列宽的字写在圆环正下方

-- 几个圆环并排，下面一行写名称和小字。按小字最长时算，放得下才画，免得时间一变就换样子
local function rings(d, W)
  local n, free = #d.gauges, 0
  if n < 2 then return nil end
  for i, g in ipairs(d.gauges) do
    local x, w = spot(i, n, W), width(g.name) + 1 + g.room
    local from = under(x, w, W)
    if min(x, from) < free then return nil end
    free = max(x + RING, from + w) + 1
  end
  if free - 1 > W then return nil end
  local rows = { {}, {}, {}, {} }
  for i, g in ipairs(d.gauges) do
    local x = spot(i, n, W)
    for k, row in ipairs(ring(g)) do for _, s in ipairs(row) do table.insert(rows[k], { x + s[1], s[2], s[3] }) end end
    local text = { { g.name .. (g.note and g.name ~= "" and " " or "") .. (g.note or ""), "dim" } }
    put(rows[4], under(x, span(text), W), text)
  end
  return rows
end

-- 一项一行。bar 为真时画进度格，宽就分十格，窄就五格；再窄或 bar 为假时只写数字
local function cells(d, W, bar)
  local name, note = 0, 0
  for _, g in ipairs(d.gauges) do name, note = max(name, width(g.name)), max(note, g.room) end
  if name > 0 then name = name + 1 end
  local k, tail = 0, 0
  for _, try in ipairs(bar and { { 10, note }, { 5, note }, { 10, 0 }, { 5, 0 }, { 0, note } } or { { 0, note } }) do
    if name + (try[1] > 0 and try[1] + 1 or 0) + 3 + (try[2] > 0 and try[2] + 2 or 0) <= W then k, tail = try[1], try[2]; break end
  end
  local rows = {}
  for i, g in ipairs(d.gauges) do
    local row, x, s, color = {}, name, number(g)
    if name + 3 <= W then put(row, 0, { { g.name, "dim" } }) else x = 0 end
    if k > 0 then
      local v = g.value or 0
      local on = max(v > 0 and 1 or 0, floor(k * v / 100 + 0.5))
      put(row, x, { { ("■"):rep(on), g.color }, { ("■"):rep(k - on), "track" } })
      x = x + k + 1
    end
    put(row, x + 3 - #s, { { s, color } })
    if tail > 0 and g.note then put(row, W - width(g.note), { { g.note, "dim" } }) end
    rows[i] = row
  end
  return rows
end

-- 全写在一行，几项之间隔得一样开。放不下返回 nil
local function line(d, W)
  local row, n, all, x = {}, #d.gauges, 0, 0
  for _, g in ipairs(d.gauges) do all = all + width(g.name) + (g.name ~= "" and 1 or 0) + 3 end
  if all + n - 1 > W then return nil end
  for i, g in ipairs(d.gauges) do
    local s, color = number(g)
    local text = { { g.name .. (g.name ~= "" and " " or ""), "dim" }, { s, color } }
    put(row, i == n and n > 1 and W - span(text) or floor(x), text)
    x = x + span(text) - #s + 3 + (W - all) / max(1, n - 1)
  end
  return n > 0 and { row } or {}
end

local GAP, HALF = 4, 27      -- 够宽时余量挪到右边：和左边隔开多少、占多宽

-- H 是最多能占的行数，连分隔线在内。放不下就依次把圆环改成进度格、改成一行数字，再不行舍掉 token、舍掉余量
function M.layout(d, W, H, measure, gauge)
  width = measure
  if not (d.model or d.effort or #d.nums + #d.gauges + #d.cost > 0) then return {} end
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

  local top, nums, cost = head(d, W), numbers(d.nums, W), money(d, W)
  local short = line(d, W) or cells(d, W, false)
  for _, rows in ipairs{ stack(rule, top, nums, gauges(W), cost), stack(rule, top, nums, cells(d, W, gauge ~= "text"), cost),
    stack(rule, top, nums, short, cost), stack(rule, top, short, cost), stack(rule, top, short), stack(rule, top) } do
    if #rows <= H then return rows end
  end
  return {}
end

return M

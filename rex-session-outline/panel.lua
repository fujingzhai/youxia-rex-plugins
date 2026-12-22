-- 用量的排版：给定宽高，返回一行行的 { {x, 文字, 颜色名}, … }，x 从 0 数。measure(s) 给显示宽度，便于脱离 Rex 测试。
-- d = { title = {文字…}, blocks = { {数据…}, {数据…} }, cost = {一种货币一段…}, cost_label, gauges = {额度…} }
--   文字 = {文字, 颜色名}    数据 = { label, value = {文字…}, extra = 放不下时可省的文字, least = 数值至少留几列 }
--   额度 = { name, value = 百分比, color, reset = 多久后重置 }
-- 同组的数据竖着排成一块，标签靠左、数值靠右。各块的边缘不随数字长短挪动
local M = {}

local atan2 = math.atan2 or math.atan
local floor, max, min = math.floor, math.max, math.min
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

local function braille(bits)
  local v = 0x2800 + bits
  return string.char(0xE0 + math.floor(v / 4096), 0x80 + math.floor(v / 64) % 64, 0x80 + v % 64)
end
local BIT = { { 1, 8 }, { 2, 16 }, { 4, 32 }, { 64, 128 } }

-- 圆环：盲文点拼成，6 列 3 行即 12×12 点。只用下面 11 排，点距竖着略大，这样才圆，也和上一行的字隔开一点。
-- 从十二点起顺时针画，数字写在圆心
local function ring(g)
  local rows = {}
  for r = 0, 2 do
    local row = {}
    for c = 0, 5 do
      local on, off, bits = 0, 0, 0
      for y = 0, 3 do
        for x = 0, 1 do
          local dx, dy = c * 2 + x - 5.5, (r * 4 + y - 6) * 1.1
          local far = math.sqrt(dx * dx + dy * dy)
          if r * 4 + y > 0 and far <= 6.05 and far > 4.1 then
            local turn = atan2(dx, -dy) / (2 * math.pi) % 1
            bits = bits + BIT[y + 1][x + 1]
            if turn < g.value / 100 then on = on + 1 else off = off + 1 end
          end
        end
      end
      if bits > 0 then row[#row + 1] = { c, braille(bits), on > off and g.color or "track" } end
    end
    rows[#rows + 1] = row
  end
  local s = tostring(g.value)
  local at, middle = 3 - math.ceil(#s / 2), { { 0, "", nil } }
  for _, dot in ipairs(rows[2]) do if dot[1] < at or dot[1] >= at + #s then middle[#middle + 1] = dot end end      -- 给数字让出位置
  middle[1] = { at, s, g.color }
  rows[2] = middle
  return rows
end

-- 太长就截短
function M.clip(s, W, measure)
  width = measure or width
  if width(s) <= W then return s end
  local out, n = "", 0
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if n + width(c) > W - 1 then break end
    out, n = out .. c, n + width(c)
  end
  return W > 0 and out .. "…" or ""
end

-- 分隔线，模型和思考档位写在线的左端。放不下就截短模型名，档位留着
local function title(list, W)
  local row, x = {}, 0
  if #list > 0 then
    local first, rest = list[1], { select(2, (table.unpack or unpack)(list)) }
    local room = W - span(rest)
    if room < 4 then rest, room = {}, W end
    local text = { { M.clip(first[1], room), first[2] } }
    for _, s in ipairs(rest) do text[#text + 1] = s end
    put(row, 0, text)
    x = span(text) + 1
  end
  if x < W then put(row, x, { { ("─"):rep(W - x), "track" } }) end
  return row
end

-- ---- 数据 ----

local function value_of(it, brief)
  local v = {}
  for _, s in ipairs(it.value) do v[#v + 1] = s end
  if it.extra and not brief then v[#v + 1] = it.extra end
  return v
end

local function need(block, brief)      -- 一块至少多宽
  local lw, vw = 0, 0
  for _, it in ipairs(block) do
    lw = max(lw, width(it.label))
    vw = max(vw, span(value_of(it, brief)), brief and 0 or it.least or 0)
  end
  return lw + vw + (lw > 0 and 1 or 0)
end

-- 一块占 w 列、从 x 起，画进 rows 的头几行
local function column(rows, block, x, w, brief)
  for i, it in ipairs(block) do
    local row, v = rows[i] or {}, value_of(it, brief)
    local label = width(it.label)
    if label + 1 + span(v) > w then v = value_of(it, true) end
    if label + 1 + span(v) <= w then put(row, x, { { it.label, "dim" } }) end
    put(row, x + max(0, w - span(v)), v)
    rows[i] = row
  end
  return rows
end

-- 两块并排时各多宽，right 是右块至少要多宽。多出来的先拉开中间，再加宽两块；放不下返回 nil
local function fit(W, sets, brief, right)
  local a, b = 0, right or 0
  for _, s in ipairs(sets) do a, b = max(a, need(s[1], brief)), max(b, need(s[2], brief)) end
  local free = W - a - b
  if free < 2 then return nil end
  local more = min(3, floor(max(0, free - 4) / 2))
  return { a = a + more, b = b + more, brief = brief }
end

local function table_of(blocks, W, cut)
  local a, b = blocks[1], blocks[2]
  if #a == 0 or #b == 0 then return column({}, #a > 0 and a or b, 0, W) end
  if not cut then return stack(column({}, a, 0, W), column({}, b, 0, W)) end      -- 太窄，上下叠放
  return column(column({}, a, 0, cut.a, cut.brief), b, W - cut.b, cut.b, cut.brief)
end

-- ---- 金额与额度 ----

-- 圆环下面一行写标签。金额在左块，额度在右块，和上面的数据共用左右边缘
local RING, TAG = 6, 7      -- 圆环多宽，标签连重置时间多宽

local function rings(d, W, cut)
  local rows, n = { {}, {}, {}, {} }, #d.gauges
  local from, w = 0, W
  if #d.cost > 0 then
    from, w = W - cut.b, cut.b
    for i, c in ipairs(d.cost) do put(rows[i + 1], 0, { c }) end
    put(rows[4], 0, { { d.cost_label, "dim" } })
  end
  for i, g in ipairs(d.gauges) do
    local x = floor(from + w * (i - 0.5) / n - RING / 2)
    if #d.cost > 0 and n > 1 then x = floor(from + (w - RING) * (i - 1) / (n - 1)) end      -- 首尾两个贴着右块的边
    for k, row in ipairs(ring(g)) do for _, s in ipairs(row) do table.insert(rows[k], { x + s[1], s[2], s[3] }) end end
    local text = { { g.name, "dim" }, g.reset and { (g.name ~= "" and " " or "") .. g.reset, "dim" } or nil }
    if span(text) > max(TAG, floor(w / n) - 1) then text[2] = nil end
    local spare = (RING - span(text)) / 2
    put(rows[4], max(from, min(W - span(text), x + (i == n and n > 1 and math.ceil(spare) or floor(spare)))), text)
  end
  return rows
end

local function rings_fit(d, W, cut)
  local n = #d.gauges
  local w = #d.cost > 0 and (cut and cut.b or 0) or W
  if n == 0 or #d.cost > 2 or w < n * (TAG + 1) - 1 then return false end
  for _, c in ipairs(d.cost) do if width(c[1]) > W - w - 2 then return false end end
  for _, g in ipairs(d.gauges) do if width(g.name) > w / n - 1 then return false end end
  return #d.cost == 0 or width(d.cost_label) <= W - w - 2
end

-- 金额一行：标签靠左，几种货币用加号连着靠右；放不下就一种一行
local function money(d, W)
  local all = {}
  for i, c in ipairs(d.cost) do
    if i > 1 then all[#all + 1] = { " + ", "dim" } end
    all[#all + 1] = c
  end
  local block = {}
  if #d.cost > 0 and width(d.cost_label) + 1 + span(all) <= W then block[1] = { label = d.cost_label, value = all }
  else for i, c in ipairs(d.cost) do block[i] = { label = i == 1 and d.cost_label or "", value = { c } } end end
  return column({}, block, 0, W)
end

-- 进度格：一条额度占一行，宽就分十格，窄就五格，再窄只写数字
local function cells(d, W)
  local name, reset = 0, 0
  for _, g in ipairs(d.gauges) do name, reset = max(name, width(g.name)), max(reset, g.reset and width(g.reset) or 0) end
  if name > 0 then name = name + 1 end
  local k, tail = 0, 0
  for _, try in ipairs{ { 10, reset }, { 5, reset }, { 10, 0 }, { 5, 0 }, { 0, reset } } do
    if name + (try[1] > 0 and try[1] + 1 or 0) + 3 + (try[2] > 0 and try[2] + 2 or 0) <= W then k, tail = try[1], try[2]; break end
  end
  local rows = {}
  for _, g in ipairs(d.gauges) do
    local row, x = {}, name
    if name + 3 <= W then put(row, 0, { { g.name, "dim" } }) else x = 0 end
    if k > 0 then
      local on = max(g.value > 0 and 1 or 0, floor(k * g.value / 100 + 0.5))
      put(row, x, { { ("■"):rep(on), g.color }, { ("■"):rep(k - on), "track" } })
      x = x + k + 1
    end
    local value = tostring(g.value)
    put(row, x + 3 - #value, { { value, g.color } })
    if tail > 0 and g.reset then put(row, W - width(g.reset), { { g.reset, "dim" } }) end
    rows[#rows + 1] = row
  end
  return stack(money(d, W), rows)
end

-- 只写数字：和上面一样分左右两块，左边金额、右边额度
local function plain(d)
  local a, b, tail = {}, {}, 0
  for i, c in ipairs(d.cost) do a[i] = { label = i == 1 and d.cost_label or "", value = { c } } end
  for _, g in ipairs(d.gauges) do tail = max(tail, g.reset and width(g.reset) or 0) end
  for i, g in ipairs(d.gauges) do
    local reset = tail > 0 and { (" "):rep(tail + 1 - width(g.reset or "")) .. (g.reset or ""), "dim" } or nil
    b[i] = { label = g.name, value = { { g.value .. "%", g.color } }, extra = reset }
  end
  return { a, b }
end

local GAP, HALF = 4, 27      -- 够宽时圆环挪到右边：和左边隔开多少、占多宽

-- H 是最多能占的行数，连分隔线在内。放不下就依次把圆环改成格子、改成数字，再不行舍掉 token
function M.layout(d, W, H, measure, gauge)
  width = measure
  local top, text = { title(d.title, W) }, plain(d)
  local have, n = #d.blocks[1] + #d.blocks[2] > 0, #d.gauges + #d.cost
  if not have and n == 0 and #d.title == 0 then return {} end
  local function cut_of(w, sets, right) return fit(w, sets, false, right) or fit(w, sets, true, right) end
  local pair = #d.gauges * (TAG + 1) - 1      -- 右块要放得下几个圆环

  if have and n > 0 and W >= 2 * HALF + GAP then
    local L, cut = W - HALF - GAP, cut_of(HALF, { text }, pair)
    local rows, right = table_of(d.blocks, L, cut_of(L, { d.blocks })), nil
    if gauge == "ring" and rings_fit(d, HALF, cut) then right = rings(d, HALF, cut)
    elseif gauge == "text" then right = table_of(text, HALF, cut)
    else right = cells(d, HALF) end
    for i, r in ipairs(right) do
      rows[i] = rows[i] or {}
      for _, s in ipairs(r) do table.insert(rows[i], { s[1] + L + GAP, s[2], s[3] }) end
    end
    if #rows < H then return stack(top, rows) end
  end

  local tries = {}
  local function try(cut, below) tries[#tries + 1] = stack(top, table_of(d.blocks, W, cut), below) end
  if gauge == "ring" then
    local cut = cut_of(W, { d.blocks }, pair)
    if rings_fit(d, W, cut) then try(cut, rings(d, W, cut)) end
  end
  if gauge ~= "text" then try(cut_of(W, { d.blocks }), cells(d, W)) end
  local both = cut_of(W, { d.blocks, text })
  try(both, table_of(text, W, both))
  tries[#tries + 1] = stack(top, table_of(text, W, both))
  tries[#tries + 1] = top
  for _, rows in ipairs(tries) do if #rows <= H then return rows end end
  return {}
end

return M

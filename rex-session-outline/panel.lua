-- 用量的排版：给定宽高，返回一行行的 { {x, 文字, 颜色名}, … }，x 从 0 数。measure(s) 给显示宽度，便于脱离 Rex 测试。
-- d = { head = {文字…}, nums = {{ group = 组号, text = 文字 }…}, cost = {一种货币一段…}, cost_label, gauges = {额度…} }
--   文字 = { {文字, 颜色名}, … }    额度 = { name, value = 百分比, color, reset = 多久后重置 }
local M = {}

local unpack = table.unpack or unpack
local atan2 = math.atan2 or math.atan
local width

local function span(list) local n = 0 for _, s in ipairs(list) do n = n + width(s[1]) end return n end
local function put(row, x, list)
  for _, s in ipairs(list) do
    if s[1] ~= "" then row[#row + 1] = { x, s[1], s[2] } end
    x = x + width(s[1])
  end
end

local function braille(bits)
  local v = 0x2800 + bits
  return string.char(0xE0 + math.floor(v / 4096), 0x80 + math.floor(v / 64) % 64, 0x80 + v % 64)
end
local BIT = { { 1, 8 }, { 2, 16 }, { 4, 32 }, { 64, 128 } }

-- 圆环：盲文点拼成，6 列 3 行即 12×12 点。从十二点起顺时针画，数字写在圆心
local function ring(g)
  local rows = {}
  for r = 0, 2 do
    local row = {}
    for c = 0, 5 do
      local on, off, bits = 0, 0, 0
      for y = 0, 3 do
        for x = 0, 1 do
          local dx, dy = c * 2 + x - 5.5, r * 4 + y - 5.5
          local far = math.sqrt(dx * dx + dy * dy)
          if far <= 6.05 and far > 4.2 then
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
  table.insert(rows[2], { 3 - math.ceil(#s / 2), s, g.color })
  return rows
end

local RING = 9      -- 一个圆环连同下面的字至少要这么宽

-- 金额和各圆环等宽并排，下面一行是标签。两种货币上下摞着，中间一个加号
local function rings(d, W)
  local rows, n, k = { {}, {}, {}, {} }, #d.gauges, 0
  if #d.cost > 0 then n, k = n + 1, 1 end
  local cell = math.min(W / n, 14)
  local left = (W - cell * n) / 2
  local function center(i, w)      -- 第 i 格里居中，左半边的往左靠、右半边的往右靠，整体才对称
    local mid = left + cell * (i - 0.5)
    local x = mid - w / 2
    x = mid <= W / 2 and math.floor(x) or math.ceil(x)
    return math.max(0, math.min(W - w, x))
  end
  if k == 1 then
    for i, c in ipairs(d.cost) do put(rows[#d.cost == 1 and 2 or i * 2 - 1], center(1, width(c[1])), { c }) end
    if #d.cost > 1 then put(rows[2], center(1, 1), { { "+", "dim" } }) end
    put(rows[4], center(1, width(d.cost_label)), { { d.cost_label } })
  end
  for i, g in ipairs(d.gauges) do
    local x = center(k + i, 6)
    for r, row in ipairs(ring(g)) do for _, s in ipairs(row) do table.insert(rows[r], { x + s[1], s[2], s[3] }) end end
    local text = { { g.name }, g.reset and { (g.name ~= "" and " " or "") .. g.reset, "dim" } or nil }
    if span(text) > cell then text[2] = nil end
    put(rows[4], center(k + i, span(text)), text)
  end
  return rows
end

local function rings_fit(d, W)
  local n = #d.gauges + (#d.cost > 0 and 1 or 0)
  if #d.gauges == 0 or W < n * RING then return false end
  for _, c in ipairs(d.cost) do if width(c[1]) >= W / n then return false end end
  for _, g in ipairs(d.gauges) do if width(g.name) > W / n then return false end end
  return width(d.cost_label) < W / n
end

-- 合成一行时，两种货币之间用加号连着
local function joined(cost)
  local out = {}
  for i, c in ipairs(cost) do
    if i > 1 then out[#out + 1] = { "+", "dim" } end
    out[#out + 1] = c
  end
  return out
end

-- 进度格：一条余量占一行，宽就分十格，窄就五格，再窄只写数字
local function cells_width(d, k, reset)
  local nw, tw = #d.cost > 0 and width(d.cost_label) or 0, 0
  for _, g in ipairs(d.gauges) do nw, tw = math.max(nw, width(g.name)), math.max(tw, reset and g.reset and width(g.reset) or 0) end
  if nw > 0 then nw = nw + 1 end
  return nw + 3 + (k > 0 and k + 1 or 0) + (tw > 0 and tw + 1 or 0), nw
end

local function cells(d, W)
  local k, reset = 0, false
  for _, try in ipairs{ { 10, true }, { 5, true }, { 10, false }, { 5, false }, { 0, true } } do
    if cells_width(d, try[1], try[2]) <= W then k, reset = try[1], try[2]; break end
  end
  local _, nw = cells_width(d, k, reset)
  local rows = {}
  if #d.cost > 0 then
    local text = joined(d.cost)
    if #d.gauges == 0 or nw + span(text) > W then      -- 只有金额，或一行放不下：标签靠左，各种货币靠右、一种一行
      for i, c in ipairs(nw + span(text) <= W and { text } or d.cost) do
        local list = c == text and text or { c }
        rows[i] = {}
        if i == 1 and nw + span(list) <= W then put(rows[i], 0, { { d.cost_label } }) end
        put(rows[i], math.max(0, W - span(list)), list)
      end
    else
      rows[1] = {}
      put(rows[1], 0, { { d.cost_label } })
      put(rows[1], nw, text)
    end
  end
  for _, g in ipairs(d.gauges) do
    local row, x = {}, nw
    put(row, 0, { { g.name } })
    if k > 0 then
      local on = math.max(g.value > 0 and 1 or 0, math.floor(k * g.value / 100 + 0.5))
      put(row, x, { { ("■"):rep(on), g.color }, { ("■"):rep(k - on), "track" } })
      x = x + k + 1
    end
    local value = tostring(g.value)
    put(row, x + 3 - #value, { { value, g.color } })
    if reset and g.reset then put(row, W - width(g.reset), { { g.reset, "dim" } }) end
    rows[#rows + 1] = row
  end
  return rows
end

-- 把几项分成几行：行数尽量少；同样行数时，各行差不多多、断在组与组之间的优先
local function split(items, W)
  local n = #items
  local function fits(a, b) local s = 2 * (b - a) for i = a, b do s = s + span(items[i].text) end return s <= W end
  for lines = 1, n do
    local best, score
    local function go(from, left, cuts)
      if left == 1 then
        if not fits(from, n) then return end
        local ends = { unpack(cuts) }
        ends[#ends + 1] = n
        local at, most, least, bad = 1, 0, n, 0
        for _, e in ipairs(ends) do
          most, least, at = math.max(most, e - at + 1), math.min(least, e - at + 1), e + 1
          if e < n and items[e].group == items[e + 1].group then bad = bad + 1 end
        end
        local s = (most - least) * 2 + bad
        if not score or s < score then best, score = ends, s end
        return
      end
      for e = from, n - left + 1 do
        if fits(from, e) then
          local t = { unpack(cuts) }
          t[#t + 1] = e
          go(e + 1, left - 1, t)
        end
      end
    end
    go(1, lines, {})
    if best then return best end
  end
  local ends = {}
  for i = 1, n do ends[i] = i end
  return ends
end

-- 一行里第一项靠左、末一项靠右，中间的空隙匀开，左右两边总是齐的
local function justify(items, a, b, W)
  local row, x, free = {}, 0, W
  for i = a, b do free = free - span(items[i].text) end
  for i = a, b do
    put(row, x + math.floor(free * (i - a) / math.max(1, b - a)), items[i].text)
    x = x + span(items[i].text)
  end
  return row
end

local function spread(items, W)
  local out, a = {}, 1
  for _, e in ipairs(#items > 0 and split(items, W) or {}) do out[#out + 1] = justify(items, a, e, W); a = e + 1 end
  return out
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

-- 模型靠左、思考档位靠右；放不下就截短模型名，档位留着
local function title(head, W)
  if #head == 0 then return {} end
  local a, b = head[1], head[2]
  local room = W - (b and span(b) + 1 or 0)
  if b and room < 4 then a, b, room = head[1], nil, W end
  local row = {}
  put(row, 0, { { M.clip(a[1][1], room), a[1][2] } })
  if b then put(row, W - span(b), b) end
  return { row }
end

-- 只写数字：金额、额度排成一两行
local function plain(d, W)
  local items = {}
  if #d.cost > 0 then
    local text = { { d.cost_label ~= "" and d.cost_label .. " " or "", "dim" }, unpack(joined(d.cost)) }
    if span(text) <= W then items[1] = { group = 1, text = text }
    else for i, c in ipairs(d.cost) do items[i] = { group = 1, text = { c } } end end
  end
  for i, g in ipairs(d.gauges) do
    local text = { { g.name ~= "" and g.name .. " " or "", "dim" }, { g.value .. "%", g.color } }
    if g.reset then text[3] = { " " .. g.reset, "dim" } end
    if span(text) > W then text[3] = nil end
    if span(text) > W then table.remove(text, 1) end
    items[#items + 1] = { group = 1 + i, text = text }
  end
  return spread(items, W)
end

local function stack(...)
  local out = {}
  for _, rows in ipairs{ ... } do for _, r in ipairs(rows) do out[#out + 1] = r end end
  return out
end

-- H 是最多能占的行数。放不下就依次把圆环改成格子、改成数字，再不行舍掉 token、舍掉模型
function M.layout(d, W, H, measure, gauge)
  width = measure
  local n = #d.gauges + (#d.cost > 0 and 1 or 0)
  local styles = { ring = rings, cells = cells, text = plain }
  local function pick(room)
    if gauge ~= "ring" then return gauge end
    if rings_fit(d, room) then return "ring" end
    return #d.gauges == 0 and "text" or "cells"
  end
  if n > 0 and #d.head + #d.nums > 0 then      -- 够宽时文字在左、金额与额度在右
    local R = gauge == "ring" and n * 10 or math.max(cells_width(d, 10, true), #d.cost > 0 and span(joined(d.cost)) + 4 or 0, 24)
    local L = W - R - 3
    if L >= 27 then
      local l, r = stack(title(d.head, L), spread(d.nums, L)), styles[pick(R)](d, R)
      if math.max(#l, #r) <= H then
        local out = {}
        for i = 1, math.max(#l, #r) do
          out[i] = {}
          for _, s in ipairs(l[i] or {}) do table.insert(out[i], s) end
          for _, s in ipairs(r[i] or {}) do table.insert(out[i], { s[1] + L + 3, s[2], s[3] }) end
        end
        return out
      end
    end
  end
  local head, nums = title(d.head, W), spread(d.nums, W)
  local first = n > 0 and styles[pick(W)](d, W) or {}
  local second = n > 0 and gauge ~= "text" and cells(d, W) or first
  local least = n > 0 and plain(d, W) or {}
  for _, try in ipairs{ { head, nums, first }, { head, nums, second }, { head, nums, least }, { head, least }, { least }, { head } } do
    local out = stack(unpack(try))
    if #out > 0 and #out <= H then return out end
  end
  return {}
end

return M

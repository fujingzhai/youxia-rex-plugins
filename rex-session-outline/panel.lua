-- 用量的排版：给定宽高，返回一行行的 { {x, 文字, 颜色名}, … }，x 从 0 数。measure(s) 给显示宽度，便于脱离 Rex 测试。
-- d = { head = {项…}, nums = {项…}, gauges = {…} }
--   项 = { group = 组号, text = { {文字, 颜色名}, … } }    余量 = { name, left = 百分比, color, reset = 多久后重置 }
local M = {}

local unpack = table.unpack or unpack
local atan2 = math.atan2 or math.atan
local width

local function span(list) local n = 0 for _, s in ipairs(list) do n = n + width(s[1]) end return n end
local function put(row, x, list) for _, s in ipairs(list) do row[#row + 1] = { x, s[1], s[2] }; x = x + width(s[1]) end end

local function braille(bits)
  local v = 0x2800 + bits
  return string.char(0xE0 + math.floor(v / 4096), 0x80 + math.floor(v / 64) % 64, 0x80 + v % 64)
end
local BIT = { { 1, 8 }, { 2, 16 }, { 4, 32 }, { 64, 128 } }

-- 圆环：盲文点拼成，6 列 3 行即 12×12 点。剩余的从十二点起顺时针画，数字写在圆心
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
            if turn < g.left / 100 then on = on + 1 else off = off + 1 end
          end
        end
      end
      if bits > 0 then row[#row + 1] = { c, braille(bits), on > off and g.color or "track" } end
    end
    rows[#rows + 1] = row
  end
  local s = tostring(g.left)
  table.insert(rows[2], { 3 - math.ceil(#s / 2), s, g.color })
  return rows
end

local RING = 9      -- 一个圆环连同下面的字至少要这么宽

local function rings(gs, W)
  local rows, n = { {}, {}, {}, {} }, #gs
  local cell = math.min(W / n, 14)
  local left = (W - cell * n) / 2
  for i, g in ipairs(gs) do
    local mid = left + cell * (i - 0.5)
    local x = mid < W / 2 and math.floor(mid - 3) or mid > W / 2 and math.ceil(mid - 3) or math.floor(mid - 2.5)
    for r, row in ipairs(ring(g)) do for _, s in ipairs(row) do table.insert(rows[r], { x + s[1], s[2], s[3] }) end end
    local text = { { g.name }, g.reset and { " " .. g.reset, "dim" } or nil }
    if span(text) > cell then text[2] = nil end
    local w = span(text)
    put(rows[4], math.max(0, math.min(W - w, math.floor(x + 3 - w / 2 + (mid > W / 2 and 0.5 or 0)))), text)
  end
  return rows
end

-- 进度格：一条余量占一行，宽就分十格，窄就五格，再窄只写数字
local function cells_width(gs, k, reset)
  local nw, tw = 0, 0
  for _, g in ipairs(gs) do nw, tw = math.max(nw, width(g.name)), math.max(tw, reset and g.reset and width(g.reset) or 0) end
  return nw + 4 + (k > 0 and k + 1 or 0) + (tw > 0 and tw + 1 or 0), nw
end

local function cells(gs, W)
  local k, reset = 0, false
  for _, try in ipairs{ { 10, true }, { 5, true }, { 10, false }, { 5, false }, { 0, true } } do
    if cells_width(gs, try[1], try[2]) <= W then k, reset = try[1], try[2]; break end
  end
  local _, nw = cells_width(gs, k, reset)
  local rows = {}
  for i, g in ipairs(gs) do
    local row, x = {}, nw + 1
    put(row, 0, { { g.name } })
    if k > 0 then
      local on = math.max(g.left > 0 and 1 or 0, math.floor(k * g.left / 100 + 0.5))
      put(row, x, { { ("■"):rep(on), g.color }, { ("■"):rep(k - on), "track" } })
      x = x + k + 1
    end
    local left = tostring(g.left)
    put(row, x + 3 - #left, { { left, g.color } })
    if reset and g.reset then put(row, W - width(g.reset), { { g.reset, "dim" } }) end
    rows[i] = row
  end
  return rows
end

-- 把几个数字分成几行：行数尽量少；同样行数时，各行差不多多、断在组与组之间的优先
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

-- 一行里第一项靠左、末一项靠右、中间的居中，左右两边总是齐的
local function justify(items, a, b, W)
  local row, k, x = {}, b - a + 1, 0
  for i = a, b do
    local w, j, rest = span(items[i].text), i - a, 0
    for q = i + 1, b do rest = rest + span(items[q].text) + 1 end
    local at = 0
    if j > 0 and j == k - 1 then at = W - w
    elseif j > 0 then at = math.max(x + 1, math.min(W - rest - w, math.floor(W / k * j + (W / k - w) / 2 + 0.5))) end
    put(row, at, items[i].text)
    x = at + w
  end
  return row
end

-- 太长的一项截短第一段，末段（思考档位）留着；实在放不下才舍掉
local function clip(list, W)
  if span(list) <= W then return list end
  local tail = list[2]
  local room = W - 1 - (tail and width(tail[1]) + 1 or 0)
  if tail and room < 2 then return clip({ { (list[1][1]:gsub(" $", "")), list[1][2] } }, W) end
  local s, n = "", 0
  for c in list[1][1]:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if n + width(c) > room then break end
    s, n = s .. c, n + width(c)
  end
  return { { s .. "…" .. (tail and " " or ""), list[1][2] }, tail }
end

local function texts(d, W)
  local head, nums, items = {}, {}, {}
  for _, it in ipairs(d.nums) do      -- 两种货币并排放不下，就当成两项
    if span(it.text) > W and #it.text > 2 then
      for k = 1, #it.text, 2 do items[#items + 1] = { group = it.group, text = { it.text[k] } } end
    else items[#items + 1] = it end
  end
  local h = d.head
  if #h == 1 and #items == 1 and span(h[1].text) + span(items[1].text) + 2 <= W then      -- 各剩一项就并成一行
    h, items = { h[1], items[1] }, {}
  end
  if #h == 2 and span(h[1].text) + span(h[2].text) + 2 <= W then head[1] = justify(h, 1, 2, W)
  else for i, it in ipairs(h) do head[i] = {}; put(head[i], 0, clip(it.text, W)) end end
  local a = 1
  for _, e in ipairs(#items > 0 and split(items, W) or {}) do nums[#nums + 1] = justify(items, a, e, W); a = e + 1 end
  return head, nums
end

local function stack(parts, air)
  local out = {}
  for _, rows in ipairs(parts) do
    if #rows > 0 and #out > 0 and air then out[#out + 1] = {} end
    for _, r in ipairs(rows) do out[#out + 1] = r end
  end
  return out
end

-- H 是最多能占的行数。放不下就依次去掉空行、圆环改成格子，再不行就舍掉数字、舍掉名称
function M.layout(d, W, H, measure, gauge)
  width = measure
  local gs, round = d.gauges, gauge ~= "cells"
  local n = #gs
  if n > 0 and #d.head + #d.nums > 0 then      -- 够宽时文字在左、余量在右
    local R = round and n * 10 or math.max(cells_width(gs, 10, true), 24)
    local L = W - R - 3
    if L >= 27 then
      local l, r = stack({ texts(d, L) }, true), round and rings(gs, R) or cells(gs, R)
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
  local head, nums = texts(d, W)
  local small = n > 0 and cells(gs, W) or {}
  local big = n > 0 and round and W >= n * RING and rings(gs, W) or small
  for _, try in ipairs{
    { { head, nums, big }, true }, { { head, nums, big } }, { { head, nums, small }, true }, { { head, nums, small } },
    { { head, small } }, { { small } }, { { head } },
  } do
    local out = stack(try[1], try[2])
    if #out > 0 and #out <= H then return out end
  end
  return {}
end

return M

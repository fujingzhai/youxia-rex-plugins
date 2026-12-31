-- 测用量的写法与排版：任意宽高、任意选几项，都不许出界、重叠、丢数据。luajit tests/panel_test.lua [组合数]
local root = arg[0]:match("^(.*)/tests/") or "."
for _, name in ipairs{ "status", "agents", "panel" } do
  package.preload["rex-agent-dash." .. name] = function() return assert(loadfile(root .. "/" .. name .. ".lua"))("rex-agent-dash." .. name) end
end
local status, agents, panel = require("rex-agent-dash.status"), require("rex-agent-dash.agents"), require("rex-agent-dash.panel")
local runs = tonumber(arg[1]) or 8000
local fails, count, shown = 0, 0, {}
local function check(name, ok, info)
  count = count + 1
  if ok then return end
  fails = fails + 1
  shown[name] = (shown[name] or 0) + 1
  if shown[name] <= 3 then print("失败 " .. name .. "  " .. tostring(info or "")) end
end
local function wide(s)
  local n = 0
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    local b = c:byte()
    n = n + ((b >= 228 and b <= 233 or b == 240) and 2 or 1)
  end
  return n
end
local NOW = 1800000000
local function usage(more)
  local u = { workspace = "AI-Space", model = "GPT-6.3-Astra", effort = "xhigh", level = { 4, 7 }, input = 63590, output = 13157, cache_read = 1228206,
    speed = 42.3, cost = { { "USD", 1.5263 } }, used = 60000, size = 400000,
    quotas = { { left = 24, resets_at = NOW + 9720, minutes = 300 }, { left = 43, resets_at = NOW + 421200, minutes = 10080 } } }
  for k, v in pairs(more or {}) do u[k] = v end
  return u
end
local function set(options) return agents.resolve(options or {}).claude end
local function lay(u, o, W, H) return panel.layout(status.items(u, o, NOW), W, H, wide, o.gauge) end
local function text(rows)      -- 画成一行行的字
  local out = {}
  for i, row in ipairs(rows) do
    local line, x = "", 0
    table.sort(row, function(a, b) return a[1] < b[1] end)
    for _, s in ipairs(row) do line = line .. (" "):rep(s[1] - x) .. s[2]; x = s[1] + wide(s[2]) end
    out[i] = line
  end
  return out
end
local function page(u, options, W, H) return table.concat(text(lay(u, set(options), W or 27, H or 18)), "\n") end

-- 写法。want 里的一个空格代表任意多个
local function has(name, u, want, options)
  local t = page(u, options, 40, 40)
  check(name, t:gsub(" +", " "):find(want, 1, true), want .. " 不在：\n" .. t)
end
local WORDS = { context = "CTX", five_hour = "H", week = "W", cost = "API" }
has("缓存命中率", usage(), "◎95.0%")
has("命中率不四舍五入成满", usage{ input = 1, cache_read = 99999 }, "◎99.9%")
has("缓存读取括注在输入后面", usage(), "↑64k(1.2M) ◎")
has("不要缓存读取", usage(), "↑64k ◎", { show = { cache_read = false } })
has("没读过缓存就不写", usage{ cache_read = 0 }, "↑64k ◎")
has("只要缓存读取", usage(), "\n(1.2M) ", { show = { input = false } })
has("缓存还能留多久", usage{ cache_until = NOW + 2550 }, "↑64k(1.2M·42m) ◎")
has("不到一分钟", usage{ cache_until = NOW + 20 }, "(1.2M·<1m)")
has("缓存过期", usage{ cache_until = NOW, cache_gone = true }, "(1.2M·cold)")
has("只保底的时长，到点不说过期", usage{ cache_until = NOW - 9, cache_gone = false }, "↑64k(1.2M) ◎")
has("还没读过缓存", usage{ cache_until = NOW + 2550, cache_read = 0 }, "↑64k(42m) ◎")
has("不要缓存读取，只要时间", usage{ cache_until = NOW + 2550 }, "↑64k(42m) ◎", { show = { cache_read = false } })
has("不要时间", usage{ cache_until = NOW + 2550 }, "↑64k(1.2M) ◎", { show = { cache_left = false } })
has("只要时间", usage{ cache_until = NOW + 2550 }, "(42m)", { show = { "cache_left" } })
has("时间前面加字", usage{ cache_until = NOW + 2550 }, "(1.2M·T42m)", { labels = { cache_left = "T" } })
has("整段重读的次数", usage{ misses = 2 }, "%✗2 ↓13k")
has("没重读过就不写", usage{ misses = 0 }, "% ↓13k")
has("不要重读次数", usage{ misses = 2 }, "% ↓13k", { show = { cache_miss = false } })
has("只要重读次数", usage{ misses = 2 }, "✗2", { show = { "cache_miss" } })
has("压缩过几次", usage{ folded = 3 }, "400k⊟3")
has("不要压缩次数", usage{ folded = 3 }, "400k 2h42m", { show = { compact = false } })
has("上下文写成一行也有", usage{ folded = 3 }, "85 400k ⊟3", { gauge = "text" })
has("总量不带小数", usage{ size = 1048576, used = 0 }, "1M ")
has("零头照写", usage{ size = 1500000, used = 0 }, "1.5M ")
has("进位", usage{ input = 999600 }, "↑1.0M")
has("上下文写剩余和上限", usage(), "85 400k", { gauge = "text" })
has("上下文写已用", usage(), "15 400k", { gauge = "text", context = "used" })
has("标出名称", usage(), "CTX 85 400k", { gauge = "text", labels = WORDS })
has("不知道上下文上限", usage{ size = 0 }, "CTX --", { gauge = "text", labels = WORDS })
has("刚压缩过，不知道占了多少", usage{ used = false }, "CTX -- 400k", { gauge = "text", labels = WORDS })
has("速度", usage(), "↯42")
has("没有速度", usage{ speed = false }, "↯--")
has("缺单价", usage{ cost = false }, "≈$--")
has("还没花钱", usage{ cost = {} }, "≈$0.00")
has("有的型号借了上一代的单价", usage{ cost_guess = true }, "≈$1.53*")
has("两种货币，记号写在最后", usage{ cost_guess = true, cost = { { "USD", 1 }, { "CNY", 2 } } }, "$1.00 + ¥2.00*")
has("还没花钱，按人民币写", usage{ cost = { { "CNY", 0 } } }, "≈¥0.00")
has("重置倒计时", usage(), "H 2h42m", { labels = WORDS })
has("余额单独一行，在金额上面", usage{ balance = 2000 }, "¤2000\n ≈$1.53")
has("余额写短", usage{ balance = 12345.6 }, "¤12k")
has("余额照抄文字", usage{ balance = "¥3.50" }, "¤¥3.50")
has("只有余额", usage{ balance = 7.25 }, "¤7.25", { show = { "balance" } })
has("不要余额", usage{ balance = 7.25 }, "≈$1.53", { show = { balance = false } })
local function pool(more) local q = { left = 28, resets_at = NOW + 770400, minutes = 43200, balance = 2523 } for k, v in pairs(more or {}) do q[k] = v end return usage{ quotas = { q } } end
has("额度还剩多少，括注在时间后面", pool(), "8d22h(2523)")
has("改成一行数字也写", pool(), "28 8d22h(2523)", { gauge = "text" })
has("标了名称也写", pool{ label = "M" }, "M 8d22h(2523)")
has("没有重置时间", pool{ resets_at = false }, " (2523)")
has("过了重置时刻，剩余数量作废", pool{ resets_at = NOW - 5 }, "■ --\n", { gauge = "cells", show = { context = false } })
has("不要余额，额度里的也不写", pool(), "8d22h\n", { show = { balance = false } })
has("少于一天只写小时", usage{ quotas = { { left = 5, resets_at = NOW + 86000, minutes = 10080 } } }, "W 23h", { labels = WORDS })
has("别的周期照实写", usage{ quotas = { { left = 5, resets_at = NOW + 86000, minutes = 43200 } } }, "30d 23h", { labels = WORDS })
has("命令给的标签", usage{ quotas = { { left = 5, resets_at = NOW + 86000, minutes = 43200, label = "Plus" } } }, "Plus 23h")
has("自己起的标签", usage(), "ctx 400k", { labels = { context = "ctx" } })
do
  for _, mode in ipairs{ "left", "used" } do
    for _, gauge in ipairs{ "ring", "cells", "text" } do
      local u = usage{ balance = 51, quotas = { { left = 3, resets_at = NOW, minutes = 300, balance = 160 },
        { left = 100, resets_at = NOW + 86400, minutes = 10080 } } }
      local opts = { quota = mode, gauge = gauge, show = { "five_hour", "week", "balance" }, labels = WORDS }
      local t = page(u, opts, 36, 12)
      check("到点等新数", t:find("--", 1, true) and not t:find("160", 1, true) and t:find("¤51", 1, true), t)
      local d = status.items(u, set(opts), NOW)
      check("另一项照常显示", d.gauges[2].value == (mode == "left" and 100 or 0) and d.gauges[2].note == "1d0h", t)
      u.quotas[1].left, u.quotas[1].balance = nil, nil
      check("重算前后画面相同", t == page(u, opts, 36, 12), t)
    end
  end
  check("没有额度就不画", #lay(usage{ quotas = {} }, set{ show = { "five_hour", "week" } }, 27, 20) == 0)
end

local function braille(s)
  if s:byte() == 226 and s:byte(2) >= 160 and s:byte(2) < 164 then
    return (s:byte(2) - 160) * 64 + s:byte(3) - 128
  end
end

-- 逐点读出纯亮、纯灰和过渡色，按过渡比例折算亮度；轮廓扣掉奇数位时右移的半列。
local function dots(rows, y, x, pitch, odd)
  local on, off, level, points, gap = 0, 0, 0, {}, {}
  for i = y, y + 2 do
    for _, s in ipairs(rows[i]) do
      local bits = s[1] >= x and s[1] < x + pitch and braille(s[2])
      if bits then
        local mix = tonumber(s[3]:match("~([%d.]+)$"))
        for j, pair in ipairs{ { 1, 8 }, { 2, 16 }, { 4, 32 }, { 64, 128 } } do
          for col, bit in ipairs(pair) do
            if math.floor(bits / bit) % 2 == 1 then
              local line, at = (i - y) * 4 + j, (s[1] - x) * 2 + col - odd
              points[#points + 1] = line * 16 + at
              gap[line] = math.min(gap[line] or 16, math.abs(2 * at - 17) - 1)
              if s[3] == "track" then off = off + 1
              elseif mix then level = level + mix
              else on = on + 1 end
            end
          end
        end
      end
    end
  end
  table.sort(points)
  return on, off, level + on, #points, table.concat(points, ","), table.concat(gap, " ")
end

-- 各个圆环的圆心在第几列：按盲文点的左右边缘算，精确到半列。y 是圆环的第一行
local function hearts(rows, y)
  local left = {}
  for i = y, y + 2 do
    for _, s in ipairs(rows[i]) do
      local bits = braille(s[2])
      if bits then
        local l, r = bits % 8 > 0 or math.floor(bits / 64) % 2 == 1, math.floor(bits / 8) % 8 > 0 or bits >= 128
        for _, x in ipairs{ l and s[1] or false, r and s[1] + 0.5 or false } do
          if x then left[#left + 1] = x end
        end
      end
    end
  end
  table.sort(left)
  local out, from = {}, nil
  for k, x in ipairs(left) do
    from = from or x
    if not left[k + 1] or left[k + 1] - from >= 7 then out[#out + 1], from = (from + x + 0.5) / 2, nil end
  end
  return out
end

-- 从上到下：模型与档位、一行数据、圆环、居中的金额
local ZERO = usage{ input = 0, output = 0, cache_read = 0, speed = false, cost = {}, used = 0 }
do
  local two = usage{ cost = { { "USD", 128.4 }, { "CNY", 36.2 } } }
  local big = usage{ input = 999400, output = 888e3, cache_read = 99e6, speed = 321, used = 399000 }
  local function first(u, o, W) return text(lay(u, set(o), W or 27, 18))[2] end
  local function nums(u, o, W) return text(lay(u, set(o), W or 27, 18))[3] end
  local function same(name, got, want) check(name, got == want, "\n[" .. tostring(got) .. "]\n[" .. want .. "]") end
  local t = text(lay(usage(), set(), 27, 18))
  check("共八行", #t == 8, #t)
  same("最上面是分隔线", t[1], ("─"):rep(27))
  same("模型与档位条", t[2], "GPT-6.3-Astra ●━●━●━◉─○─○─○")
  same("数据一行，先输入后输出", t[3], "↑64k(1.2M)  ◎95%  ↓13k  ↯42")
  same("圆环下面写总量和重置时间", t[7], "  400k     2h42m    4d21h")
  same("金额居中", t[8], "          ≈$1.53")
  same("开场也是一行", nums(ZERO), "↑0      ◎--     ↓0      ↯--")
  same("最长也是一行", nums(big), "↑999k(99M) ◎99% ↓888k ↯321")
  same("宽了写出小数", nums(usage(), {}, 36), "↑64k(1.2M)    ◎95.0%    ↓13k    ↯42")
  t = text(lay(usage(), set{ labels = WORDS }, 27, 18))
  same("圆环标出名称", t[7], "CTX 400k  H 2h42m  W 4d21h")
  t = text(lay(two, set(), 27, 18))
  check("两种货币写在一行，不多占行", #t == 8 and t[8] == "     ≈$128.40 + ¥36.20", t[8])
  t = text(lay(usage{ cost = { { "USD", 128.4 }, { "CNY", 36.2 } }, balance = 20000 }, set(), 25, 18))
  check("余额和金额各自居中", t[#t - 1] == "          ¤20k" and t[#t] == "    ≈$128.40 + ¥36.20", t[#t - 1] .. "\n" .. t[#t])
  t = text(lay(pool(), set(), 27, 18))
  check("括注不多占行", #t == 8 and t[7] == "     400k      8d22h(2523)", table.concat(t, "\n"))
  t = text(lay(pool(), set(), 16, 18))
  check("太窄就省去括注，留着时间", t[7] == "■■       28 8d22h" or t[#t - 1]:find("28 8d22h$"), table.concat(t, "\n"))
  t = text(lay(big, set(), 22, 18))
  check("窄了分两行，上下对齐", t[4] == "↑999k(99M)      ◎99.0%" and t[5] == "↓888k           ↯321", t[4] .. "\n" .. t[5])
  t = text(lay(big, set(), 12, 18))
  check("再窄一项一行", t[4] == "↑  999k(99M)" and t[5] == "◎      99.0%", table.concat(t, "\n"))

  for _, W in ipairs{ 24, 25, 26, 27, 28, 30, 31, 36, 57 } do
    for name, u in pairs{ ["平常"] = usage(), ["开场"] = ZERO, ["两种货币"] = two, ["很大"] = big, ["不知道上限"] = usage{ size = 0 } } do
      local rows, o = lay(u, set(), W, 18), nil
      if W >= 27 then check(name .. "时行数不变 " .. W, #rows == 8, #rows) end
      for i, row in ipairs(rows) do
        table.sort(row, function(a, b) return a[1] < b[1] end)
        local from, to = row[1][1], row[#row][1] + wide(row[#row][2])
        if i == 2 or i == 3 and W >= 27 then
          check(name .. "时铺满一行 " .. W, from == 0 and W - to <= (i == 2 and W >= 27 and 0 or i == 2 and W or 1), i .. " " .. from .. "-" .. to)
        end
        if i > #rows - 5 and not (i == #rows - 1 and u.size == 0) then check(name .. "时居中 " .. W, math.abs(from - (W - to)) <= (i == #rows - 1 and 2 or 1), i .. " " .. from .. "-" .. to) end
        if i == 3 and W >= 27 then      -- 各项之间隔得一样开，至多差一格
          local low, high, last = 99, 0, nil
          for _, s in ipairs(row) do
            if last and s[1] > last then low, high = math.min(low, s[1] - last), math.max(high, s[1] - last) end
            last = s[1] + wide(s[2])
          end
          check(name .. "时间隔均匀 " .. W, high - low <= 1, low .. " " .. high)
        end
      end
      -- 圆环等距（数字是一位或三位的偏一个点），下面的字对着各自的圆心，单双不合时差半格
      local spots, notes = hearts(rows, #rows - 4), {}
      for _, s in ipairs(rows[#rows - 1]) do notes[#notes + 1] = s[1] + wide(s[2]) / 2 end
      check(name .. "时圆环等距 " .. W, #spots == 3 and math.abs(spots[2] - spots[1] - spots[3] + spots[2]) <= 1, table.concat(spots, " "))
      for k, x in ipairs(notes) do check(name .. "时字在圆环正下方 " .. W, #notes < 3 or math.abs(x - spots[k]) <= 0.5, k .. " " .. x) end
    end
  end
  local shape, previous
  for left = 0, 100 do
    local week = (left + 50) % 101
    local rows = lay(usage{ used = 4000 * (100 - left), quotas = { { left = 100 - left, resets_at = NOW + 9000, minutes = 300 }, { left = week, resets_at = NOW + 9000, minutes = 10080 } } }, set(), 27, 18)
    local spots, k = hearts(rows, #rows - 4), 0
    table.sort(rows[#rows - 3], function(a, b) return a[1] < b[1] end)
    for _, s in ipairs(rows[#rows - 3]) do
      if s[2]:find("^%d+$") then
        k = k + 1
        check("数字正在圆心", spots[k] == s[1] + #s[2] / 2, left .. " 第" .. k .. "个 " .. tostring(spots[k]))
        local on, off, level, all, got = dots(rows, #rows - 4, (k - 1) * 9, 9, #s[2] % 2)
        local value = ({ left, 100 - left, week })[k]
        shape = shape or got
        check("数字精确，整圈始终 64 点", tonumber(s[2]) == value and all == 64, value .. " 共 " .. all)
        check("明暗变化不丢点也不挪点", got == shape, value)
        check("只有零才全灰，满额才全亮", value == 0 and off == all or value == 100 and on == all
          or value > 0 and value < 100 and on > 0 and off > 0, value)
        if value == 1 then check("1% 亮两点", on == 2 and off == 62) end
        if value == 99 then check("99% 灰两点", off == 2 and on == 62) end
        -- 头尾的两点占 3.125%，因此在 1% 和 99% 偏差最大。中段只容许过渡色的舍入误差。
        local tolerance = (value < 10 or value > 90) and 2.125 or 0.001
        check("色阶与数值相符", math.abs(100 * level / all - value) <= tolerance, value)
        if k == 1 then
          check("每增加一个百分点都向前走", not previous or level > previous, value)
          previous = level
        end
      end
    end
    check("三个圆环都有数字", k == 3, left)
  end
  local unknown = lay(usage{ size = 0 }, set(), 27, 18)
  local on, off, _, all, got, gap = dots(unknown, #unknown - 4, 0, 9, 0)
  check("未知时整圈灰点", on == 0 and off == 64 and all == 64 and got == shape, all)
  check("内圈逐排展开，圆心不再呈十字形", gap == "0 4 6 8 10 10 10 10 8 6 4 0", gap)
  for _, row in ipairs(lay(ZERO, set(), 27, 18)) do
    for _, s in ipairs(row) do if s[2] == "0" or s[2] == "--" or s[2] == "$0.00" or s[2] == "¥0.00" then check("还是零的用淡色", s[3] == "dim", s[2]) end end
  end
  check("只要工作目录就什么都不画", page(usage(), { show = { "workspace" } }) == "")
  check("没有中文", not page(usage()):find("[\228-\233]"))
  -- 有缓存时限的几家：新对话、刚切过来的、读过缓存又重读过的、缓存过期的，行数都一样，切换时才不晃
  local spend = { { .3, .2 }, { .1 } }
  for W = 20, 80 do
    local want
    for i, more in ipairs{ { spend = {}, input = 0, output = 0, cache_read = 0, speed = false, cost = { { "USD", 0 } }, used = 0 }, { spend = spend, cache_until = NOW + 2550, misses = 2 },
      { spend = spend, cache_until = NOW - 9, cache_gone = true }, { spend = spend, cache_until = NOW - 9, cache_gone = false }, { spend = spend, input = 1200, cache_read = 20000, cache_until = NOW + 20 } } do
      more.cache_lasts = true
      local n = #lay(usage(more), set(), W, 18)
      want = want or n
      check("换对话行数不变 " .. W, n == want, i .. "：" .. want .. " → " .. n)
    end
  end

  local long = usage{ model = "claude-some-unknown-model-20270101" }
  local variant = usage{ model = "Gemini Neon", variant = "control", level = { 4, 4 } }
  same("变体与档位同排", first(variant), "Gemini Neon·control ●━●━●━◉")
  same("变体全称", first(variant, {}, 29), "Gemini Neon [control] ●━●━●━◉")
  same("窄栏保留变体", first(variant, {}, 16), "Gemini …·control")
  same("改名保留变体", first(variant, { names = { ["Gemini Neon"] = "Neon" }, show = { effort = false } }), "Neon [control]")
  local function both(u, o, W) local t = text(lay(u, set(o), W or 27, 18)) return t[2] .. "\n" .. t[3] end
  same("三档", first(usage{ level = { 2, 3 }, model = "Opus" }), "Opus  ●━━━━━━━━━◉─────────○")
  same("五档", first(usage{ level = { 5, 5 }, model = "Opus" }), "Opus  ●━━━━●━━━━●━━━━●━━━━◉")
  same("第一档", first(usage{ level = { 1, 4 }, model = "Opus" }), "Opus ◉──────○──────○──────○")
  same("关掉思考", first(usage{ level = { 0, 3 }, effort = "off", model = "Opus" }), "Opus  ○─────────○─────────○")
  same("窄了档位自己占一行", both(usage(), {}, 22), "GPT-6.3-Astra\n●━━━●━━●━━━◉──○───○──○")
  same("长模型名也是", both(long), "claude-some-unknown-model-…\n●━━━●━━━━●━━━◉───○────○───○")
  same("档位不在表里就写文字", first(usage{ level = false }), "GPT-6.3-Astra         xhigh")
  same("设成写文字", first(usage(), { effort = "text" }), "GPT-6.3-Astra         xhigh")
  same("只有模型", first(usage(), { show = { effort = false } }), "GPT-6.3-Astra")
  same("只有档位", first(usage(), { show = { model = false } }), "●━━━●━━━━●━━━◉───○────○───○")
  check("都没有就省去这一行", #lay(usage(), set{ show = { model = false, effort = false } }, 27, 18) == 7)

  -- 供应商括注在模型后面，写不下就换行
  local function from(model, provider, level) return usage{ model = model, provider = provider, level = level or { 3, 3 } } end
  same("一行写完", first(from("GLM-5.4", "workbuddy")), "GLM-5.4 (workbuddy) ●━━●━━◉")
  same("档位换行", both(from("DeepSeek-Flash", "qoder-cn")), "DeepSeek-Flash (qoder-cn)\n●━━━━━━━━━━━━●━━━━━━━━━━━━◉")
  same("供应商也换行", both(from("GPT-6.3 Astra", "openai-codex", { 5, 6 })), "GPT-6.3 Astra\n(openai-codex)  ●━●━●━●━◉─○")
  same("换行也写不下就截短", both(from("DeepSeek V4.1 Flash", "some-long-provider", { 5, 6 })), "DeepS… (some-long-provider)\n●━━━━●━━━━●━━━━━●━━━━◉────○")
  same("换个叫法", first(from("DeepSeek V4.1 Flash", "qoder-cn"), { names = { ["qoder-cn"] = "Qoder" } }), "DeepSeek V4.1 Flash (Qoder)")
  same("模型也能换叫法", first(from("m-1", "p"), { names = { ["m-1"] = "Mine" }, show = { effort = false } }), "Mine (p)")
  same("不要供应商", first(from("GLM-5.4", "workbuddy"), { show = { provider = false } }), "GLM-5.4 ●━━━━━━━━●━━━━━━━━◉")

  -- 模型名的颜色：按出品方配，从左到右渐变
  for name, want in pairs{ ["Opus 5.6"] = "claude", ["claude-x"] = "claude", ["Claude Opus 5.5"] = "claude", ["GPT-6.3-Astra"] = "gpt", ["Gemini Helium"] = "gemini", ["Grok 4.7"] = "grok",
    ["DeepSeek-V4-Pro"] = "deepseek", ["Kimi-K3.2-Flash"] = "kimi", ["GLM-5.4"] = "glm", ["Qwen4-Max"] = "qwen", ["MiniMax-M4"] = "minimax", ["doubao-seed-2-1-pro"] = "doubao",
    ["Hy4"] = "hunyuan", ["Step-5"] = "step", ["MiMo-V2.6-Pro"] = "mimo", ["ERNIE-5.1"] = "ernie", ["subq-savant-1.4"] = "other" } do
    want = "model_" .. want
    local row = lay(usage{ model = name }, set(), 40, 18)[2]
    local a, b
    for _, s in ipairs(row) do
      if s[3]:find("@0.00", 1, true) then a = s end
      if s[3]:find("@1.00", 1, true) then b = s end
    end
    check("模型配色 " .. name, a and b and a[3] == want .. "@0.00" and a[2] == name:sub(1, 1) and b[2] == name:sub(-1), a and a[3])
  end
  check("渐变两头", status.blend({ "#000000", "#ff8000" }, 0) == "#000000" and status.blend({ "#000000", "#ff8000" }, 1) == "#ff8000")
  check("渐变中间", status.blend({ "#000000", "#ff8000" }, 0.5) == "#804000" and status.blend({ "#000000", "#102030", "#ffffff" }, 0.5) == "#102030", status.blend({ "#000000", "#ff8000" }, 0.5))
  check("单色", status.blend({ "#123456" }, 0.7) == "#123456")
  local paint = status.palette(status.COLORS.dark, function(x) return x end)
  check("渐变样式", paint["model_gpt@0.00"].bold and paint["model_gpt@0.00"].fg == "#7be0c3" and paint.red.fg == status.COLORS.dark.red and paint.nothing == nil)
  for _, colors in ipairs{ status.COLORS.dark, status.COLORS.light, { track = "#eeeeee", red = "#ff0000" } } do
    local palette = status.palette(colors, function(x) return x end)
    check("圆环过渡色跟随主题和自定义配色", palette["red~0.5000"].fg == status.blend({ colors.track, colors.red }, 0.5))
  end
end

-- 每条提问的花费：金额右边一排细柱
do
  local function bars(spend, W, more)      -- 每一列有多高、什么颜色；没用到的位置高 0
    local u = usage{ spend = spend }
    for k, v in pairs(more or {}) do u[k] = v end
    local rows, out = lay(u, set(), W or 29, 18), {}
    for k, row in ipairs{ rows[#rows], rows[#rows - 1] } do
      for _, s in ipairs(row) do
        if s[2]:byte() == 226 and s[2]:byte(2) >= 160 and s[2]:byte(2) < 164 then
          local bits, n = (s[2]:byte(2) - 160) * 64 + s[2]:byte(3) - 128, 0
          for _, b in ipairs{ 64, 4, 2, 1 } do if math.floor(bits / b) % 2 == 1 then n = n + 1 end end
          local at = out[s[1]] or { tall = 0, color = s[3] }
          out[s[1]], at.tall = at, at.tall + (s[3] == "track" and 0 or n)
          check("上半截接着下半截", k == 1 or at.tall == 4 + n and at.color == s[3], s[1])
        end
      end
    end
    local list = {}
    for x = 0, (W or 29) - 1 do if out[x] then list[#list + 1] = out[x] end end
    return list, rows
  end
  local function tall(list) local t = {} for i, b in ipairs(list) do t[i] = b.tall end return table.concat(t, " ") end
  local flat = lay(usage(), set(), 29, 18)
  local list, rows = bars({})
  check("还没花钱是一排暗点", #list == 20 and tall(list) == ("0 "):rep(19) .. "0" and list[1].color == "track", tall(list))
  check("比单写金额多一行", #rows == #flat + 1, #rows)
  check("金额在左边", rows[#rows][1][1] == 0 and rows[#rows][1][2] == "≈" and rows[#rows][2][2] == "$1.53")
  list = bars{ { 1, 1, 1 }, { 8 } }
  check("一次请求一根，越贵越高", tall(list) == "2 2 2 8" .. (" 0"):rep(16), tall(list))
  check("同一条提问同一个颜色", list[1].color == "model_gpt~0.00" and list[3].color == list[1].color and list[4].color == "model_gpt~1.00", list[4].color)
  local many = {}
  for i = 1, 40 do many[i] = 1 end
  list = bars{ many, many }
  check("请求多了就并，每条提问分到一样多", tall(list) == ("8 "):rep(19) .. "8" and list[10].color == "model_gpt~0.00" and list[11].color == "model_gpt~1.00", tall(list))
  list = bars{ { 1, 1, 1, 1, 1, 1, 1 }, many }
  check("并得不匀也不改变高低", tall(list):gsub("8", "") == (" "):rep(19), tall(list))
  local long = {}
  for i = 1, 300 do long[i] = { i == 1 and 40 or i == 300 and 40 or 1, 0 } end
  list = bars(long)
  check("几百条也从头画到尾", #list == 20 and list[1].tall == 8 and list[20].tall == 8 and list[10].tall < 8, tall(list))
  local a, b = bars({ { 1 } }, 29, { cost = { { "USD", 1 } } }), bars({ { 1 } }, 29, { cost = { { "USD", 99 } } })
  check("金额多一位，柱子不挪动", #a == #b, #a .. " " .. #b)
  check("两种货币，柱子让出位置", #bars({ { 1 } }, 29, { cost = { { "USD", 22.9 }, { "CNY", 6.2 } } }) == 12)
  check("太窄就只写金额", #(select(2, bars({ { 1 } }, 14))) == #lay(usage(), set(), 14, 18))
  check("不够高也只写金额", #lay(usage{ spend = { { 1 } } }, set(), 29, #flat) == #flat)
  check("可以不要柱子", #lay(usage{ spend = { { 1 } } }, set{ show = { spend = false } }, 29, 18) == #flat)
  check("只要柱子就铺满", #lay(usage{ spend = { { 1 } } }, set{ show = { "spend" } }, 29, 18)[3] == 29)
  local paint = status.palette(status.COLORS.dark, function(x) return x end)
  check("柱子不加粗", not paint["model_gpt~0.50"].bold and paint["model_gpt@0.50"].bold and paint["model_gpt~0.50"].fg == paint["model_gpt@0.50"].fg)
end

-- 剩余与已用：数字和圆环换个说法，颜色只看还剩多少
do
  local a, b = status.items(usage(), set(), NOW).gauges, status.items(usage(), set{ quota = "used" }, NOW).gauges
  check("剩余", a[1].value == 85 and a[2].value == 24 and a[3].value == 43, a[2].value)
  check("已用", b[1].value == 85 and b[2].value == 76 and b[3].value == 57, b[2].value)
  check("颜色不跟着换", a[2].color == b[2].color and a[3].color == b[3].color and a[2].color == "orange", a[2].color)
  local function lit(g)
    local n = 0
    for _, row in ipairs(lay(usage{ quotas = { { left = 20, minutes = 300 }, { left = 90, minutes = 10080 } } }, set{ quota = g, show = { "five_hour", "week" } }, 27, 9)) do
      for _, s in ipairs(row) do if s[3] == "orange" and #s[2] == 3 then n = n + 1 end end
    end
    return n
  end
  check("圆环也跟着换", lit("used") > lit("left"), lit("used") .. " " .. lit("left"))
end

-- 颜色
local function ink(u, options) return status.items(u, set(options), NOW).cost[1][2] end
check("金额四档", ink(usage{ cost = { { "USD", 4.9 } } }) == "green" and ink(usage{ cost = { { "USD", 5 } } }) == "yellow"
  and ink(usage{ cost = { { "USD", 19 } } }) == "orange" and ink(usage{ cost = { { "USD", 20 } } }) == "red")
check("人民币折算后上色", ink(usage{ cost = { { "CNY", 30 } } }) == "green" and ink(usage{ cost = { { "CNY", 36 } } }) == "yellow")
check("界线可以改", ink(usage{ cost = { { "USD", 20 } } }, { levels = { cost = { 50, 100, 200 } } }) == "green")
local function theme(colors)
  local s = ""
  for i, c in ipairs(colors) do s = s .. "\27]4;" .. i .. ";rgb:" .. c .. "\27\\" end
  return s
end
check("深色主题", status.dark(theme{ "e0/6c/75", "98/c3/79", "e5/c0/7b", "61/af/ef", "c6/78/dd", "56/b6/c2" }) == true)
check("浅色主题", status.dark(theme{ "cf/22/2e", "11/63/29", "4d/2d/00", "09/69/da", "82/50/df", "1b/7c/83" }) == false)
check("读不到调色板", status.dark("") == nil)

-- 设置
do
  local each = agents.resolve{ show = { "cost" }, agents = { codex = false, antigravity = { always_open = false }, claude = { show = false, gauge = "cells" }, pi = { show = { workspace = true } } } }
  check("整个关掉", each.codex == false)
  check("单项覆盖，其余照旧", each.antigravity.always_open == false and each.antigravity.show.cost and not each.antigravity.show.model and each.antigravity.time)
  check("一家单独不显示用量", not status.wanted(each.claude.show) and each.claude.gauge == "cells" and each.claude.always_open)
  check("Pi 单独设置", each.pi.show.workspace and each.pi.show.cost and not each.pi.show.model)
  check("没认出是哪家时没有用量", not status.wanted(each[""].show) and not each[""].show.workspace)
  each = agents.resolve{}
  for _, who in ipairs(agents.LIST) do for name in pairs(status.SHOW) do check("默认全显示 " .. name, each[who].show[name]) end end
  check("没认出是哪家时只有工作目录", each[""].show.workspace and not status.wanted(each[""].show))
  each = agents.resolve{ quota_command = "q", names = { a = "A", b = "B" }, agents = { pi = { quota_command = { "q", "--json" }, quota_every = 300, names = { b = "Bee" } }, codex = { quota_command = false } } }
  check("各家的额度命令", each.claude.quota_command == "q" and each.pi.quota_command[2] == "--json" and each.pi.quota_every == 300 and each.codex.quota_command == false and each.codex.quota_every == 60)
  check("各家的叫法", each.pi.names.a == "A" and each.pi.names.b == "Bee" and each.claude.names.b == "B")
  each = agents.resolve{ show = { week = false }, agents = { codex = { show = { week = true, cost = false } } } }
  check("在原来基础上去掉一项", not each.claude.show.week and each.claude.show.cost)
  check("单家在整体设置上再改", each.codex.show.week and not each.codex.show.cost and each.codex.show.model)
  each = agents.resolve{ labels = { week = "7d" }, colors = { red = "#ff0000", light = { red = "#aa0000" } }, levels = { speed = { 1, 2, 3 } }, agents = { codex = { labels = { cost = "$$" } } } }
  check("标签逐个改", each.claude.labels.week == "7d" and each.claude.labels.speed == "↯" and each.codex.labels.week == "7d" and each.codex.labels.cost == "$$")
  check("颜色深浅各改", each.claude.colors.dark.red == "#ff0000" and each.claude.colors.light.red == "#aa0000" and each.claude.colors.dark.green == status.COLORS.dark.green)
  each = agents.resolve{ colors = { model_gpt = "#112233", dark = { model_claude = { "#000000", "#ffffff", "#000000" } } } }
  check("模型名可以单色或渐变", each.claude.colors.light.model_gpt[1] == "#112233" and #each.claude.colors.dark.model_claude == 3 and #each.claude.colors.light.model_claude == 2)
  check("改设置不动默认值", status.LABELS.week == "" and status.COLORS.dark.red ~= "#ff0000" and status.LEVELS.speed[1] ~= 1 and status.SHOW.week)
end
for name, bad in pairs{ ["写错 agent"] = { agents = { gemini = false } }, ["写错数据名"] = { show = { "money" } }, ["写错数据名（开关）"] = { show = { money = false } },
  ["写错样式"] = { gauge = "bar" }, ["写错设置名"] = { allways_open = true }, ["写错单家的设置名"] = { agents = { pi = { key = "x" } } },
  ["单价不全"] = { prices = { ["some-model"] = { input = 1 } } }, ["写错类型"] = { agents = { pi = { always_open = "no" } } },
  ["行数不对"] = { lines = 0 }, ["额度写法不对"] = { quota = "剩余" }, ["界线个数不对"] = { levels = { cost = { 1, 2 } } }, ["界线没有从小到大"] = { levels = { cost = { 5, 3, 9 } } },
  ["颜色写法不对"] = { colors = { red = "red" } }, ["渐变写法不对"] = { colors = { model_gpt = { "#112233", "blue" } } }, ["渐变没有颜色"] = { colors = { model_gpt = {} } },
  ["别的颜色不能渐变"] = { colors = { red = { "#112233", "#445566" } } }, ["档位写法不对"] = { effort = "dots" }, ["标签不是文字"] = { labels = { week = 7 } }, ["叫法不是文字"] = { names = { a = 1 } }, ["命令写法不对"] = { quota_command = { 1 } }, ["命令是空的"] = { quota_command = "" }, ["隔得太短"] = { quota_every = 5 }, ["宽度不对"] = { width = 30 }, ["浮出宽度不对"] = { float = 0.5 }, ["快捷键不对"] = { key = true } } do
  local ok, why = pcall(agents.resolve, bad)
  check(name .. "要报错", not ok and why:find("^rex%-agent%-dash："), why)
end

-- 说明里列的全部设置：一项不缺，值就是默认值；举的例子都写得进去
do
  local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
  end
  local f = assert(io.open(root .. "/README.md"))
  local readme, whole, load = f:read("*a"), 0, loadstring or load
  f:close()
  for code in readme:gmatch("```lua\n(.-)```") do
    local got
    local body = code:match("%.setup(%b{})") or not code:find("require", 1, true) and "{" .. code .. "}"
    if body then got = assert(load("return " .. body))() end
    if got then
      local ok, each = pcall(agents.resolve, got)
      check("说明里的例子", ok, tostring(each) .. "\n" .. code)
      if got.colors and got.python then
        whole = whole + 1
        check("说明里的默认值", ok and same(each, agents.resolve{}), "和代码里的对不上")
        for _, list in ipairs{ agents.OPTIONS, agents.GLOBAL } do
          for name in pairs(list) do check("说明里漏了 " .. name, got[name] ~= nil) end
        end
      end
    end
  end
  check("中英文各列一遍", whole == 2, whole)
end

-- 进度格与文字
do
  local function gauges(o, W, H) o.labels = o.labels or WORDS return text(lay(usage(), set(o), W or 27, H or 18)) end
  local t = gauges{ gauge = "cells" }
  check("进度格铺满一行", t[4] == "CTX ■■■■■■■■■■■■■  85  400k" and t[5] == "H   ■■■■■■■■■■■■■  24 2h42m" and t[6] == "W   ■■■■■■■■■■■■■  43 4d21h", table.concat(t, "\n"))
  check("进度格下面是金额", #t == 7 and t[7] == "         API $1.53", t[7])
  t = gauges({ gauge = "cells", labels = {} }, 27)
  check("不标名称时更长", t[4] == "■■■■■■■■■■■■■■■■■  85  400k", t[4])
  for W = 21, 23 do
    check("三环放不下就用进度格", page(usage(), {}, W):find("■", 1, true), W)
  end
  t = gauges({}, 20)
  check("窄了圆环改成进度格", t[6] == "CTX ■■■■■■  85  400k", table.concat(t, "\n"))
  local rows = lay(usage{ quotas = { { left = 1, minutes = 300 } } }, set{ gauge = "cells", show = { "five_hour" }, labels = WORDS }, 12, 9)
  check("还剩一点也亮一格", rows[2][2][2] == "■" and rows[2][3][2] == "■■■■■", rows[2][3][2])
  rows = lay(usage{ quotas = { { left = 99, minutes = 300 } } }, set{ gauge = "cells", show = { "five_hour" }, labels = WORDS }, 12, 9)
  check("刚用一点也灰一格", rows[2][2][2] == "■■■■■" and rows[2][3][2] == "■" and rows[2][3][3] == "track")
  t = text(lay(usage{ quotas = {} }, set(), 27, 18))
  check("只有一项时用进度格，不画圆环", #t == 5 and t[4] == "■■■■■■■■■■■■■■■■■■  85 400k", table.concat(t, "\n"))
  t = gauges{ gauge = "text" }
  check("只写数字", t[4] == "CTX  85                400k" and t[6] == "W    43               4d21h", table.concat(t, "\n"))
  t = gauges{ gauge = "text", labels = {} }
  check("不标名称时数字靠左", t[4] == "85                     400k", t[4])
  t = gauges({}, 27, 7)
  check("矮了圆环改成格子", #t == 7 and t[4]:find("■"), table.concat(t, "\n"))
  for H = 6, 5, -1 do
    t = gauges({}, 27, H)
    check("再矮写成一行数字", #t == 5 and t[4] == "CTX 85      H 24      W 43", table.concat(t, "\n"))
    t = gauges({ labels = {} }, 27, H)
    check("没有名称就带上小字", #t == 5 and t[4] == "85 400k  24 2h42m  43 4d21h", table.concat(t, "\n"))
  end
  t = gauges({}, 27, 4)
  check("再矮舍掉 token", #t == 4 and t[3]:find("^CTX 85") and t[4]:find("API"), table.concat(t, "\n"))
  t = gauges({}, 70)
  check("够宽时圆环放在右边", #t == 5 and t[2]:find("^GPT") and t[5]:find("API") and t[5]:find("W 4d21h$"), table.concat(t, "\n"))
end

-- 任意组合
local ALL = {}
for name in pairs(status.SHOW) do ALL[#ALL + 1] = name end
table.sort(ALL)
math.randomseed(7)
local R = math.random
local WS = { "AI-Space", "youxia-rex-plugins", "~", "古籍整理", "a-very-long-workspace-name-that-never-ends" }
local PROVIDERS = { false, false, "x", "qoder-cn", "openai-codex", "a-very-long-provider-name-indeed" }
local MODELS = { "Opus 5.6", "GPT-6.3-Astra", "Gemini Helium", "DeepSeek-V4-Pro", "claude-some-unknown-model-20270101" }
local EFFORTS = { "low", "medium", "high", "xhigh", "max", false }
for i = 1, runs do
  local chosen = {}
  for _, name in ipairs(ALL) do if R(3) > 1 then chosen[#chosen + 1] = name end end
  local W, H, gauge = R(12, 110), R(3, 30), ({ "cells", "text", "ring", "ring" })[R(4)]
  local own = set{ show = #chosen > 0 and chosen or false, gauge = gauge, quota = R(2) == 1 and "used" or "left", context = R(2) == 1 and "used" or "left", effort = R(4) == 1 and "text" or "bar",
    labels = ({ {}, WORDS, { cost = "", speed = "", balance = "" }, { cost = "COST", cache_read = "R", five_hour = "5小时", week = "week", balance = "余额" } })[R(4)] }
  local function big() return math.floor(10 ^ (R() * 10)) end
  local u = usage{ workspace = WS[R(#WS)], model = MODELS[R(#MODELS)], provider = PROVIDERS[R(#PROVIDERS)], effort = EFFORTS[R(#EFFORTS)], level = R(5) > 1 and ({ { 2, 3 }, { 4, 4 }, { 1, 5 }, { 6, 7 }, { 1, 1 } })[R(5)], input = big(), output = big(), cache_read = R(4) == 1 and 0 or big(),
    speed = R(5) > 1 and R() * 400, cost = R(9) > 1 and ({ {}, { { "USD", 10 ^ (R() * 5) } }, { { "USD", 10 ^ (R() * 4) }, { "CNY", 10 ^ (R() * 4) } } })[R(3)], used = R(9) > 1 and 10 ^ (R() * 6), balance = ({ false, false, R() * 1e6, R(9999), "$12.50" })[R(5)], size = ({ 200000, 400000, 1048576, 0 })[R(4)] }
  u.cache_until, u.cache_gone, u.misses, u.folded, u.cost_guess = R(3) > 1 and NOW + R(-60, 3700) or nil, R(2) == 1, ({ 0, 3, 120 })[R(3)], ({ 0, 2, 34 })[R(3)], R(3) == 1
  if R(3) > 1 then
    u.spend = {}
    for k = 1, math.floor(10 ^ (R() * 2.3)) - 1 do u.spend[k] = {} for j = 1, R(R(32)) do u.spend[k][j] = R(5) == 1 and 0 or 10 ^ (R() * 4 - 3) end end
  end
  u.quotas = {}
  if R(4) > 1 then u.quotas[1] = { left = R(0, 100), resets_at = R(3) > 1 and NOW + R(18000) or nil, minutes = 300 } end
  if R(4) > 1 then u.quotas[#u.quotas + 1] = { left = R(0, 100), resets_at = NOW + R(604800), minutes = R(9) == 1 and 43200 or 10080 } end
  local at = i .. " " .. W .. "×" .. H .. " " .. gauge .. " " .. table.concat(chosen, ",")
  local ok, rows = pcall(lay, u, own, W, H)
  check("排版报错", ok, at .. " " .. tostring(rows))
  if ok then
    check("超出行数", #rows <= H, at .. " " .. #rows)
    for _, row in ipairs(rows) do
      local spans = {}
      for _, s in ipairs(row) do if s[2] ~= "" then spans[#spans + 1] = s end end
      table.sort(spans, function(a, b) return a[1] < b[1] end)
      local x = 0
      for _, s in ipairs(spans) do
        check("位置不是整数", s[1] % 1 == 0, at)
        check("重叠", s[1] >= x, at .. " " .. s[2])
        x = s[1] + wide(s[2])
      end
      check("出界", x <= W, at .. " " .. x)
    end
    if H >= 24 and W >= 16 then      -- 高度够时，每个数字都要写全
      local t = table.concat(text(rows), "\n")
      local d = status.items(u, own, NOW)
      for _, it in ipairs(d.nums) do check("丢了数字", t:find(it.value[1], 1, true) or it.short and t:find(it.short, 1, true), at .. " " .. it.value[1]) end
      if d.balance then check("丢了余额", t:find(d.balance.value[1], 1, true), at) end
      for _, c in ipairs(d.cost) do check("丢了金额", t:find(c[1], 1, true), at .. " " .. c[1]) end
      for _, g in ipairs(d.gauges) do check("丢了余量", t:find(g.name, 1, true) and t:find(tostring(g.value or "--"), 1, true), at .. " " .. g.name) end
    end
  end
end

print(count .. " 项，失败 " .. fails)
os.exit(fails == 0)

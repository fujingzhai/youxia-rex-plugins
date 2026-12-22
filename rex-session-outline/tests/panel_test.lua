-- 测用量的写法与排版：任意宽高、任意选几项，都不许出界、重叠、丢数据。luajit tests/panel_test.lua [组合数]
local root = arg[0]:match("^(.*)/tests/") or "."
for _, name in ipairs{ "status", "agents", "panel" } do
  package.preload["rex-session-outline." .. name] = function() return assert(loadfile(root .. "/" .. name .. ".lua"))("rex-session-outline." .. name) end
end
local status, agents, panel = require("rex-session-outline.status"), require("rex-session-outline.agents"), require("rex-session-outline.panel")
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
  local u = { workspace = "AI-Space", model = "GPT-6.3-Astra", effort = "xhigh", input = 63590, output = 13157, cache_read = 1228206,
    speed = 42.3, cost = { { "USD", 1.5263 } }, context = 85,
    quotas = { { left = 24, resets_at = NOW + 9720, minutes = 300 }, { left = 43, resets_at = NOW + 421200, minutes = 10080 } } }
  for k, v in pairs(more or {}) do u[k] = v end
  return u
end
local function lay(u, chosen, W, H, gauge) return panel.layout(status.items(u, chosen, "/x/y", NOW), W, H, wide, gauge) end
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
local ALL = status.chosen(true)

-- 写法
local function has(name, u, want) local t = table.concat(text(lay(u, ALL, 60, 40)), "\n"); check(name, t:find(want, 1, true), want .. " 不在：\n" .. t) end
has("缓存命中率", usage(), "CH95.0%")
has("命中率不四舍五入成满", usage{ input = 1, cache_read = 99999 }, "CH99.9%")
has("缓存读取", usage(), "R1.2M")
has("进位", usage{ input = 999600 }, "↑1.0M")
has("两种货币", usage{ cost = { { "USD", 128.4 }, { "CNY", 36.2 } } }, "$128.40+¥36.20")
has("缺单价", usage{ cost = false }, "$--")
has("还没花钱", usage{ cost = {} }, "$0.00")
has("没有速度", usage{ speed = false }, "--t/s")
has("重置倒计时", usage(), "2h42m")
has("少于一天只写小时", usage{ quotas = { { left = 5, resets_at = NOW + 86000, minutes = 10080 } } }, "周 23h")
do
  local t = table.concat(text(lay(usage{ quotas = { { left = 3, resets_at = NOW - 5, minutes = 300 } } }, { "five_hour" }, 27, 9)), "\n")
  check("过了重置时刻就是满额", t:find("100", 1, true) and t:find("5h", 1, true), t)
end
do      -- 没有额度数据就不画，不写成 0
  local rows = lay(usage{ quotas = {} }, { "five_hour", "week" }, 27, 20)
  check("没有额度就不画", #rows == 0, #rows)
end

-- 颜色
local function color_of(u, name) return status.items(u, { name }, nil, NOW) end
local function ink(u) return color_of(u, "cost").nums[1].text[1][2] end
check("金额四档", ink(usage{ cost = { { "USD", 4.9 } } }) == "green" and ink(usage{ cost = { { "USD", 5 } } }) == "yellow"
  and ink(usage{ cost = { { "USD", 19 } } }) == "orange" and ink(usage{ cost = { { "USD", 20 } } }) == "red")
check("人民币折算后上色", ink(usage{ cost = { { "CNY", 30 } } }) == "green" and ink(usage{ cost = { { "CNY", 36 } } }) == "yellow")
local function theme(colors)
  local s = ""
  for i, c in ipairs(colors) do s = s .. "\27]4;" .. i .. ";rgb:" .. c .. "\27\\" end
  return s
end
check("深色主题", status.dark(theme{ "e0/6c/75", "98/c3/79", "e5/c0/7b", "61/af/ef", "c6/78/dd", "56/b6/c2" }) == true)
check("浅色主题", status.dark(theme{ "cf/22/2e", "11/63/29", "4d/2d/00", "09/69/da", "82/50/df", "1b/7c/83" }) == false)
check("读不到调色板", status.dark("") == nil)

-- 按家设置
local each = agents.resolve{ status = { "cost" }, agents = { codex = false, antigravity = { always_open = false }, claude = { status = false, gauge = "cells" } } }
check("整个关掉", each.codex == false)
check("单项覆盖", each.antigravity.always_open == false and #each.antigravity.status == 1 and each.antigravity.time)
check("单独不显示用量", #each.claude.status == 0 and each.claude.gauge == "cells" and each.claude.always_open)
check("Pi 不显示用量", #each.pi.status == 0 and each.pi.always_open)
check("默认全开", #agents.resolve{}.claude.status == #ALL and agents.resolve{}.codex.always_open)
for name, bad in pairs{ ["写错 agent"] = { agents = { gemini = false } }, ["写错数据名"] = { status = { "money" } }, ["写错样式"] = { gauge = "bar" },
  ["单价不全"] = { prices = { ["some-model"] = { input = 1 } } }, ["写错类型"] = { agents = { pi = { always_open = "no" } } } } do
  check(name .. "要报错", not pcall(agents.resolve, bad))
end

-- 进度格
do
  local t = text(lay(usage(), { "context", "five_hour", "week" }, 27, 9, "cells"))
  check("十格", t[1] == "上下文 ■■■■■■■■■■  85" and t[2] == "5h     ■■■■■■■■■■  24 2h42m", table.concat(t, "\n"))
  local rows = lay(usage{ context = 1 }, { "context" }, 16, 9, "cells")
  check("还剩一点也亮一格", rows[1][2][2] == "■" and rows[1][3][2] == "■■■■", rows[1][2][2])
  check("矮了圆环改成格子", #lay(usage(), ALL, 27, 8) <= 8)
end

-- 任意组合
math.randomseed(7)
local R = math.random
local WS = { "AI-Space", "youxia-rex-plugins", "~", "古籍整理", "a-very-long-workspace-name-that-never-ends" }
local MODELS = { "Opus 5.6", "GPT-6.3-Astra", "Gemini Helium", "DeepSeek-V4-Pro", "claude-some-unknown-model-20270101" }
local EFFORTS = { "low", "medium", "high", "xhigh", "max", false }
for i = 1, runs do
  local chosen = {}
  for _, name in ipairs(ALL) do if R(3) > 1 then chosen[#chosen + 1] = name end end
  local W, H, gauge = R(12, 110), R(3, 30), R(3) == 1 and "cells" or "ring"
  local function big() return math.floor(10 ^ (R() * 10)) end
  local u = usage{ workspace = WS[R(#WS)], model = MODELS[R(#MODELS)], effort = EFFORTS[R(#EFFORTS)], input = big(), output = big(), cache_read = R(4) == 1 and 0 or big(),
    speed = R(5) > 1 and R() * 400, cost = R(9) > 1 and ({ {}, { { "USD", 10 ^ (R() * 5) } }, { { "USD", 10 ^ (R() * 4) }, { "CNY", 10 ^ (R() * 4) } } })[R(3)], context = R(0, 100) }
  u.quotas = {}
  if R(4) > 1 then u.quotas[1] = { left = R(0, 100), resets_at = R(3) > 1 and NOW + R(18000) or nil, minutes = 300 } end
  if R(4) > 1 then u.quotas[#u.quotas + 1] = { left = R(0, 100), resets_at = NOW + R(604800), minutes = R(9) == 1 and 43200 or 10080 } end
  local at = i .. " " .. W .. "×" .. H .. " " .. gauge .. " " .. table.concat(chosen, ",")
  local ok, rows = pcall(lay, u, chosen, W, H, gauge)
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
      local d = status.items(u, chosen, "/x/y", NOW)
      for _, it in ipairs(d.nums) do
        for k = 1, #it.text, 1 do if it.text[k][1] ~= "+" then check("丢了数字", t:find(it.text[k][1], 1, true), at .. " " .. it.text[k][1]) end end
      end
      for _, g in ipairs(d.gauges) do check("丢了余量", t:find(g.name, 1, true) and t:find(tostring(g.left), 1, true), at .. " " .. g.name) end
    end
  end
end

print(count .. " 项，失败 " .. fails)
os.exit(fails == 0)

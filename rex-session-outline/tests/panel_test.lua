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
has("缓存命中率", usage(), "CH 95.0%")
has("命中率不四舍五入成满", usage{ input = 1, cache_read = 99999 }, "CH 99.9%")
has("缓存读取", usage(), "R 1.2M")
has("进位", usage{ input = 999600 }, "↑ 1.0M")
has("上下文写已用和上限", usage(), "CTX 15.0%/400k")
has("上下文写剩余", usage(), "CTX 85.0%/400k", { context = "left" })
has("不知道上下文上限", usage{ size = 0 }, "CTX --")
has("速度", usage(), "TPS 42")
has("没有速度", usage{ speed = false }, "TPS --")
has("缺单价", usage{ cost = false }, "$--")
has("还没花钱", usage{ cost = {} }, "$0.00")
has("重置倒计时", usage(), "H 2h42m")
has("少于一天只写小时", usage{ quotas = { { left = 5, resets_at = NOW + 86000, minutes = 10080 } } }, "W 23h")
has("别的周期照实写", usage{ quotas = { { left = 5, resets_at = NOW + 86000, minutes = 43200 } } }, "30d 23h")
has("自己起的标签", usage(), "ctx 15.0%", { labels = { context = "ctx" } })
do
  local t = page(usage{ quotas = { { left = 3, resets_at = NOW - 5, minutes = 300 } } }, { show = { "five_hour" } }, 27, 9)
  check("过了重置时刻就是满额", t:find("100", 1, true) and t:find("H", 1, true), t)
  check("没有额度就不画", #lay(usage{ quotas = {} }, set{ show = { "five_hour", "week" } }, 27, 20) == 0)
end

-- 分组与对齐：模型（档位）写在分隔线上，下面每组一块；各块边缘不随数字长短挪动
local ZERO = usage{ input = 0, output = 0, cache_read = 0, speed = false, cost = {}, used = 0 }
do
  local two = usage{ cost = { { "USD", 128.4 }, { "CNY", 36.2 } } }
  local t = text(lay(usage(), set(), 27, 18))
  check("共八行", #t == 8, #t)
  check("模型和档位在分隔线上", t[1] == "GPT-6.3-Astra (xhigh) ─────", t[1])
  check("输入与缓存并排", t[2] == "↑    64k    R          1.2M", t[2])
  check("速度与上下文并排", t[4] == "TPS   42    CTX  15.0%/400k", t[4])
  check("末行是标签", t[8] == "API         H 2h42m W 4d21h", t[8])
  t = text(lay(two, set(), 27, 18))
  check("两种货币上下摞着", t[6]:find("^%$128%.40 ") and t[7]:find("^¥36%.20 "), table.concat(t, "\n"))
  local function edges(u, W)      -- 每项标签从哪里起、数值到哪里止
    local out = {}
    for i, row in ipairs(lay(u, set(), W, 18)) do
      if i >= 2 and i <= 4 then
        table.sort(row, function(a, b) return a[1] < b[1] end)
        local starts, b = {}, nil
        for _, s in ipairs(row) do
          for _, name in ipairs{ "R", "CH", "CTX" } do if s[2] == name then b = s[1] end end
        end
        for _, s in ipairs(row) do if s[1] < b then starts[#starts + 1] = s[1] + wide(s[2]) end end
        local last = row[#row]
        out[#out + 1] = row[1][1] .. "-" .. math.max((table.unpack or unpack)(starts)) .. " " .. b .. "-" .. last[1] + wide(last[2])
      end
    end
    return out
  end
  for _, W in ipairs{ 25, 27, 30, 36, 50 } do
    local want = edges(usage(), W)
    check("三行边缘一致 " .. W, want[1] == want[2] and want[2] == want[3], table.concat(want, " | "))
    for name, u in pairs{ ["开场"] = ZERO, ["两种货币"] = two, ["很大"] = usage{ input = 99e6, output = 888e3, cache_read = 5e9, speed = 1234, used = 399000 }, ["不知道上限"] = usage{ size = 0 } } do
      check(name .. "时边缘不动 " .. W, table.concat(edges(u, W), " | ") == table.concat(want, " | "), table.concat(edges(u, W), " | ") .. " 应为 " .. table.concat(want, " | "))
    end
  end
  local rows, b = lay(usage(), set(), 27, 18), nil
  for _, s in ipairs(rows[2]) do if s[2] == "R" then b = s[1] end end
  local first, last = 99, 0
  for _, s in ipairs(rows[7]) do if #s[2] == 3 then first, last = math.min(first, s[1]), math.max(last, s[1] + 1) end end
  check("圆环与右块同宽", first == b and last == 27, first .. " " .. last .. " " .. tostring(b))
  for _, row in ipairs(lay(ZERO, set(), 27, 18)) do
    for _, s in ipairs(row) do if s[2] == "0" or s[2] == "--" or s[2] == "$0.00" or s[2] == "0.0%" then check("还是零的用淡色", s[3] == "dim", s[2]) end end
  end
  check("只要工作目录就什么都不画", page(usage(), { show = { "workspace" } }) == "")
  check("没有中文", not page(usage()):find("[\228-\233]"))
  check("长模型名截短，档位留着", text(lay(usage{ model = "claude-some-unknown-model-20270101" }, set(), 27, 18))[1] == "claude-some-unknow… (xhigh)", text(lay(usage{ model = "claude-some-unknown-model-20270101" }, set(), 27, 18))[1])
  check("只有模型", text(lay(usage(), set{ show = { effort = false } }, 27, 18))[1] == "GPT-6.3-Astra ─────────────")
  check("只有档位", text(lay(usage(), set{ show = { model = false } }, 27, 18))[1] == "xhigh ─────────────────────")
  check("都没有就是一条线", text(lay(usage(), set{ show = { model = false, effort = false } }, 27, 18))[1] == ("─"):rep(27))
end

-- 剩余与已用：数字和圆环换个说法，颜色只看还剩多少
do
  local a, b = status.items(usage(), set(), NOW).gauges, status.items(usage(), set{ quota = "used" }, NOW).gauges
  check("剩余", a[1].value == 24 and a[2].value == 43, a[1].value)
  check("已用", b[1].value == 76 and b[2].value == 57, b[1].value)
  check("颜色不跟着换", a[1].color == b[1].color and a[2].color == b[2].color and a[1].color == "orange", a[1].color)
  local function lit(g)
    local n = 0
    for _, row in ipairs(lay(usage{ quotas = { { left = 20, minutes = 300 } } }, set{ quota = g, show = { "five_hour" } }, 27, 9)) do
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
  check("Pi 只有工作目录", each.pi.show.workspace and not status.wanted(each.pi.show))
  each = agents.resolve{}
  for name in pairs(status.SHOW) do check("默认都显示 " .. name, each.claude.show[name]) end
  check("Pi 默认", each.pi.always_open and each.pi.show.workspace and not each.pi.show.cost)
  each = agents.resolve{ show = { week = false }, agents = { codex = { show = { week = true, cost = false } } } }
  check("在原来基础上去掉一项", not each.claude.show.week and each.claude.show.cost)
  check("单家在整体设置上再改", each.codex.show.week and not each.codex.show.cost and each.codex.show.model)
  each = agents.resolve{ labels = { week = "7d" }, colors = { red = "#ff0000", light = { red = "#aa0000" } }, levels = { speed = { 1, 2, 3 } }, agents = { codex = { labels = { cost = "$$" } } } }
  check("标签逐个改", each.claude.labels.week == "7d" and each.claude.labels.five_hour == "H" and each.codex.labels.week == "7d" and each.codex.labels.cost == "$$")
  check("颜色深浅各改", each.claude.colors.dark.red == "#ff0000" and each.claude.colors.light.red == "#aa0000" and each.claude.colors.dark.green == status.COLORS.dark.green)
  check("改设置不动默认值", status.LABELS.week == "W" and status.COLORS.dark.red ~= "#ff0000" and status.LEVELS.speed[1] ~= 1 and status.SHOW.week)
end
for name, bad in pairs{ ["写错 agent"] = { agents = { gemini = false } }, ["写错数据名"] = { show = { "money" } }, ["写错数据名（开关）"] = { show = { money = false } },
  ["写错样式"] = { gauge = "bar" }, ["写错设置名"] = { allways_open = true }, ["写错单家的设置名"] = { agents = { pi = { key = "x" } } },
  ["单价不全"] = { prices = { ["some-model"] = { input = 1 } } }, ["写错类型"] = { agents = { pi = { always_open = "no" } } },
  ["行数不对"] = { lines = 0 }, ["额度写法不对"] = { quota = "剩余" }, ["界线个数不对"] = { levels = { cost = { 1, 2 } } }, ["界线没有从小到大"] = { levels = { cost = { 5, 3, 9 } } },
  ["颜色写法不对"] = { colors = { red = "red" } }, ["标签不是文字"] = { labels = { week = 7 } }, ["宽度不对"] = { width = 30 }, ["浮出宽度不对"] = { float = 0.5 }, ["快捷键不对"] = { key = true } } do
  local ok, why = pcall(agents.resolve, bad)
  check(name .. "要报错", not ok and why:find("^rex%-session%-outline："), why)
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
  local t = text(lay(usage(), set{ gauge = "cells", show = { "cost", "five_hour", "week" } }, 27, 9))
  check("十格", t[2] == "API                   $1.53" and t[3] == "H ■■■■■■■■■■  24      2h42m" and t[4] == "W ■■■■■■■■■■  43      4d21h", table.concat(t, "\n"))
  t = text(lay(usage{ cost = { { "USD", 128.4 }, { "CNY", 36.2 } } }, set{ gauge = "cells", show = { "cost" } }, 27, 9))
  check("两种货币写在一行", t[2] == "API        $128.40 + ¥36.20", t[2])
  local rows = lay(usage{ quotas = { { left = 1, minutes = 300 } } }, set{ gauge = "cells", show = { "five_hour" } }, 12, 9)
  check("还剩一点也亮一格", rows[2][2][2] == "■" and rows[2][3][2] == "■■■■", rows[2][2][2])
  t = text(lay(usage(), set{ gauge = "text" }, 27, 9))
  check("只写数字", t[5] == "API $1.53    H    24% 2h42m" and t[6] == "             W    43% 4d21h", table.concat(t, "\n"))
  check("矮了圆环改成格子", #lay(usage(), set(), 27, 7) == 7 and page(usage(), {}, 27, 7):find("■"))
  check("再矮改成数字", #lay(usage(), set(), 27, 6) == 6 and page(usage(), {}, 27, 6):find("24%%"))
end

-- 任意组合
local ALL = {}
for name in pairs(status.SHOW) do ALL[#ALL + 1] = name end
table.sort(ALL)
math.randomseed(7)
local R = math.random
local WS = { "AI-Space", "youxia-rex-plugins", "~", "古籍整理", "a-very-long-workspace-name-that-never-ends" }
local MODELS = { "Opus 5.6", "GPT-6.3-Astra", "Gemini Helium", "DeepSeek-V4-Pro", "claude-some-unknown-model-20270101" }
local EFFORTS = { "low", "medium", "high", "xhigh", "max", false }
for i = 1, runs do
  local chosen = {}
  for _, name in ipairs(ALL) do if R(3) > 1 then chosen[#chosen + 1] = name end end
  local W, H, gauge = R(12, 110), R(3, 30), ({ "cells", "text", "ring", "ring" })[R(4)]
  local own = set{ show = #chosen > 0 and chosen or false, gauge = gauge, quota = R(2) == 1 and "used" or "left",
    labels = ({ {}, {}, { cost = "", five_hour = "", week = "" }, { cost = "COST", five_hour = "5小时", week = "week" } })[R(4)] }
  local function big() return math.floor(10 ^ (R() * 10)) end
  local u = usage{ workspace = WS[R(#WS)], model = MODELS[R(#MODELS)], effort = EFFORTS[R(#EFFORTS)], input = big(), output = big(), cache_read = R(4) == 1 and 0 or big(),
    speed = R(5) > 1 and R() * 400, cost = R(9) > 1 and ({ {}, { { "USD", 10 ^ (R() * 5) } }, { { "USD", 10 ^ (R() * 4) }, { "CNY", 10 ^ (R() * 4) } } })[R(3)], used = 10 ^ (R() * 6), size = ({ 200000, 400000, 1048576, 0 })[R(4)] }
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
      for _, block in ipairs(d.blocks) do
        for _, it in ipairs(block) do for _, v in ipairs(it.value) do check("丢了数字", t:find(v[1], 1, true), at .. " " .. v[1]) end end
      end
      for _, c in ipairs(d.cost) do check("丢了金额", t:find(c[1], 1, true), at .. " " .. c[1]) end
      for _, g in ipairs(d.gauges) do check("丢了余量", t:find(g.name, 1, true) and t:find(tostring(g.value), 1, true), at .. " " .. g.name) end
    end
  end
end

print(count .. " 项，失败 " .. fails)
os.exit(fails == 0)

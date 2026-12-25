-- 用量显示：有哪些数据、写成什么样、用什么颜色。排版在 panel.lua，设置怎么读在 agents.lua
local M = {}
local max, min = math.max, math.min

-- 能显示的数据，默认要不要
M.SHOW = {
  workspace = true, model = true, provider = true, effort = true, input = true, cache_read = true, cache_left = true, cache_hit = true, cache_miss = true, output = true, speed = true,
  context = true, compact = true, cost = true, spend = true, five_hour = true, week = true, balance = true,
}
-- 标在数字旁边的字。上下文和额度默认不标：圆环的次序固定，下面写的总量和重置时间也认得出来
M.LABELS = {
  input = "↑", cache_read = "", cache_left = "", cache_hit = "◎", cache_miss = "✗", output = "↓", speed = "↯", context = "", compact = "⊟", five_hour = "", week = "", cost = "≈", balance = "¤",
}

-- 青绿黄橙红表示好坏，在哪一项里意思都一样：青极好，绿正常，黄留意，橙偏糟，红该处理了。
-- 各项档数不同，只是从这条色阶上各取几格。思考档位是自己选的，不分好坏，另用一组冷色，越高越浓。
-- 模型名按出品方配色，几个颜色从左到右渐变，取自各家的图标和拟人形象
M.COLORS = {
  dark = {
    red = "#f0686a", orange = "#f08f47", yellow = "#ebd060", green = "#84d17c", teal = "#5ed0c7", dim = "#7d8494", track = "#454b57",
    effort_low = "#7d8494", effort_medium = "#8f9cb3", effort_high = "#75aef5", effort_xhigh = "#a791fa", effort_max = "#e377ce",
    model_claude = { "#ffb48a", "#f07f8f" }, model_gpt = { "#7be0c3", "#74a8ff" }, model_gemini = { "#6ea8ff", "#b48cff", "#ff8fb0" }, model_grok = { "#f2f4f8", "#8f9ab0" },
    model_deepseek = { "#7289ff", "#8fdcff" }, model_kimi = { "#eef2ff", "#4f9fff" }, model_glm = { "#4fa3ff", "#8f86ff" }, model_qwen = { "#8583ff", "#d58cff" },
    model_minimax = { "#ff5fa2", "#ff9360" }, model_doubao = { "#7f8fff", "#c08fff", "#5fe3c8" }, model_hunyuan = { "#4a90ff", "#45dcff" }, model_step = { "#5b9dff", "#8af0c8" },
    model_mimo = { "#ff8a3d", "#ffd28a" }, model_ernie = { "#5f95ff", "#ff7f8c" }, model_other = { "#8fb4ff", "#6fd6ef" },
  },
  light = {
    red = "#be222a", orange = "#c65e0b", yellow = "#94780a", green = "#36822f", teal = "#0b7f7f", dim = "#8a8a85", track = "#d6d4cb",
    effort_low = "#8a8a85", effort_medium = "#707b8d", effort_high = "#2a6ac0", effort_xhigh = "#6b40c9", effort_max = "#b72494",
    model_claude = { "#c8501e", "#b0305a" }, model_gpt = { "#0b7a62", "#2356c4" }, model_gemini = { "#1f5fd0", "#7a3fd0", "#c22f6e" }, model_grok = { "#1f2530", "#6b7587" },
    model_deepseek = { "#3350e0", "#0f82b8" }, model_kimi = { "#22283c", "#0f6fe0" }, model_glm = { "#1a6fd8", "#504af4" }, model_qwen = { "#3a3fe0", "#9a35d0" },
    model_minimax = { "#cc1470", "#cf4a1c" }, model_doubao = { "#1e37fc", "#8a45e8", "#0b8570" }, model_hunyuan = { "#0055e9", "#0082b0" }, model_step = { "#1f62d8", "#128560" },
    model_mimo = { "#d15400", "#a06c00" }, model_ernie = { "#0a51c3", "#c4303f" }, model_other = { "#2f55c8", "#0b7f9c" },
  },
}
local EFFORT = { none = "low", off = "low", minimal = "low", low = "low", medium = "medium", xhigh = "xhigh", max = "max", ultra = "max", persistent = "max" }

-- 换颜色的界线。余量按还剩百分之几，速度按每秒 token，金额按美元
M.LEVELS = { quota = { 10, 25, 50 }, context = { 10, 25, 50 }, cache_hit = { 60, 80, 90, 97 }, speed = { 15, 30, 80 }, cost = { 5, 10, 20 } }
local LADDER = {
  quota = { "red", "orange", "yellow", "green" }, context = { "red", "orange", "yellow", "green" },
  cache_hit = { "red", "orange", "yellow", "green", "teal" }, speed = { "orange", "yellow", "green", "teal" },
  cost = { "green", "yellow", "orange", "red" },
}
local YUAN = 7      -- 人民币金额按这个比例折算后，和美元用同一把尺上色；显示的仍是原数

-- 主题是深是浅：看终端调色板里那六个彩色有多亮。浅底的主题用深字，反之用亮字
function M.dark(content)
  local lights = {}
  local function line(hex)
    local v = tonumber(hex, 16) / 255
    return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
  end
  for n, r, g, b in (content or ""):gmatch("\27%]4;(%d+);rgb:(%x%x)%x*/(%x%x)%x*/(%x%x)") do
    if n:find("^[1-6]$") then
      lights[#lights + 1] = 0.2126 * line(r) + 0.7152 * line(g) + 0.0722 * line(b)
    end
  end
  if #lights < 6 then return nil end
  table.sort(lights)
  return (lights[3] + lights[4]) / 2 > 0.26
end

-- 渐变上 0 到 1 之间某一点的颜色
function M.blend(list, t)
  local x = t * (#list - 1)
  local i = min(math.floor(x), max(0, #list - 2))
  local a, b, out = list[i + 1], list[i + 2] or list[i + 1], "#"
  for at = 2, 6, 2 do
    local p, q = tonumber(a:sub(at, at + 1), 16), tonumber(b:sub(at, at + 1), 16)
    out = out .. ("%02x"):format(math.floor(p + (q - p) * (x - i) + 0.5))
  end
  return out
end

-- 颜色名 → 样式。渐变色写成 名称@位置，用到哪一点才算哪一点
function M.palette(colors, style)
  local out = {}
  for name, color in pairs(colors) do if type(color) == "string" then out[name] = style{ fg = color } end end
  return setmetatable(out, { __index = function(all, key)
    local name, kind, t = key:match("^(.*)([@~])(.*)$")      -- @ 用于模型名，加粗；~ 用于柱子和圆环
    if not name then return nil end
    local stops = colors[name]
    if type(stops) == "string" then stops = { colors.track, stops } end      -- 圆环明暗交界
    local made = style{ fg = M.blend(stops, tonumber(t)), bold = kind == "@" or nil }
    rawset(all, key, made)
    return made
  end })
end

-- 模型名里有哪个词就是哪家的
local MAKER = {
  { "claude", "opus", "sonnet", "haiku", "fable" }, { "gpt", "codex" }, { "gemini" }, { "grok" }, { "deepseek" }, { "kimi", "moonshot" }, { "glm" }, { "qwen", "qwq" },
  { "minimax" }, { "doubao", "^seed%-" }, { "hunyuan", "^hy%d" }, { "step" }, { "mimo" }, { "ernie" },
}
M.RULES = { effort = EFFORT, ladder = LADDER, yuan = YUAN, maker = MAKER }      -- 底栏也照这些来，见 footer.py
local function maker(model)
  local s = model:lower()
  for _, names in ipairs(MAKER) do for _, word in ipairs(names) do if s:find(word) then return "model_" .. names[1] end end end
  return "model_other"
end

-- ---- 写法 ----

local function count(n)
  if n < 1e3 then return tostring(n) end
  if n < 9950 then return ("%.1fk"):format(n / 1e3) end
  if n < 999500 then return ("%.0fk"):format(n / 1e3) end
  if n < 9.95e6 then return ("%.1fM"):format(n / 1e6) end
  if n < 9.995e8 then return ("%.0fM"):format(n / 1e6) end
  return ("%.1fB"):format(n / 1e9)
end

-- 余额：数字写短，文字照抄
local function balance(v)
  if type(v) ~= "number" then return tostring(v) end
  return v >= 1e4 and count(v) or v % 1 == 0 and ("%d"):format(v) or ("%.2f"):format(v)
end

local function money(v) return (v < 1000 and "%.2f" or "%.0f"):format(v) end

-- 不四舍五入，免得 99.96 写成 100
local function percent(v) return v >= 100 and "100%" or ("%.1f%%"):format(math.floor(v * 10 + 1e-6) / 10) end

-- 还有多久重置，最多五格宽
local function remain(s)
  if s < 60 then return nil end
  local d, h, m = math.floor(s / 86400), math.floor(s % 86400 / 3600), math.floor(s % 3600 / 60)
  if d > 0 then return d < 10 and ("%dd%dh"):format(d, h) or d .. "d" end
  if h > 0 then return h < 10 and ("%dh%dm"):format(h, m) or h .. "h" end
  return m .. "m"
end

-- 缓存还能留多久：{ 文字, 颜色 }。时长只是保底的，到点了也可能还在，就不写
function M.cache(u, now)
  if not u.cache_until then return nil end
  local s = u.cache_until - now
  if s <= 0 then return u.cache_gone and { "cold", "red" } or nil end
  return { s < 60 and "<1m" or ("%dm"):format(math.floor(s / 60)), "dim" }
end

function M.place(u, cwd)
  if u and u.workspace then return u.workspace end
  if not cwd or cwd == "" then return nil end
  if cwd == os.getenv("HOME") then return "~" end
  return cwd:match("([^/]+)/*$") or "/"
end

-- 除了工作目录，还要不要显示别的
function M.wanted(show)
  for name, on in pairs(show) do if on and name ~= "workspace" then return true end end
  return false
end

-- 用量 → 排版用的数据，见 panel.lua。u 是 usage.py 的 status，set 是这家 agent 的设置。
-- 还是零的一律用淡色，刚开场时才清静
function M.items(u, set, now)
  local show, labels = set.show, set.labels
  local function tier(name, v)
    local k = 1
    for i, c in ipairs(set.levels[name]) do if v >= c then k = i + 1 end end
    return LADDER[name][k]
  end
  local d = { nums = {}, cost = {}, gauges = {}, cost_label = labels.cost }
  local function add(name, row, least, value, tight, short)
    if not show[name] then return end
    d.nums[#d.nums + 1] = { label = labels[name], row = row, least = least, value = value or { "--", "dim" }, tight = tight or least, short = short }
    return d.nums[#d.nums]
  end
  local function tokens(n) return { count(n), n == 0 and "dim" or nil } end

  local provider = show.provider and u.provider and (set.names[u.provider] or u.provider) or ""
  if show.model and u.model then
    d.model = { set.names[u.model] or u.model, maker(u.model), provider ~= "" and "(" .. provider .. ")" or nil, u.variant }
  end
  if show.effort and u.effort then
    local level = set.effort == "bar" and u.level or {}
    d.effort = { text = u.effort, color = "effort_" .. (EFFORT[u.effort] or "high"), at = level[1], of = level[2] }
  end

  local seen = u.input + u.cache_read
  local hit = seen > 0 and 100 * u.cache_read / seen
  -- 从缓存读取的和缓存还能留多久，括注在输入后面。room 是括注最宽几列，如 (999M·cold)
  local input, more = add("input", 1, 4, tokens(u.input)), {}
  local left = show.cache_left and M.cache(u, now)
  if show.cache_read and (u.cache_read > 0 or not input) then more[1] = { labels.cache_read .. count(u.cache_read), "dim" } end
  if left then
    if #more > 0 or labels.cache_left ~= "" then more[#more + 1] = { (#more > 0 and "·" or "") .. labels.cache_left, "dim" } end
    more[#more + 1] = left
  end
  if #more > 0 then
    table.insert(more, 1, { "(", "dim" })
    more[#more + 1] = { ")", "dim" }
    input = input or add("cache_read", 1, 0, { "", "dim" }) or add("cache_left", 1, 0, { "", "dim" })
    if not show.input then input.label = "" end
    input.more = more
  end
  -- 眼下没有括注也留出位置，免得新对话先写成一行，有了括注又变两行
  local lasts = show.cache_left and (left or u.cache_lasts)
  if input and (show.cache_read or lasts) then input.room = 2 + (show.cache_read and 4 or 0) + (lasts and 5 or 0) end
  local ratio = add("cache_hit", 1, 5, hit and { percent(hit), tier("cache_hit", hit) }, 3, hit and math.floor(hit) .. "%")
  if show.cache_miss and (u.misses or 0) > 0 then      -- 整段对话重新读了几次
    ratio = ratio or add("cache_miss", 1, 0, { "", "dim" })
    if not show.cache_hit then ratio.label = "" end
    ratio.more = { { labels.cache_miss .. u.misses, "dim" } }
  end
  if ratio and show.cache_miss and lasts then ratio.room = 2 end
  add("output", 2, 4, tokens(u.output))
  add("speed", 2, 3, u.speed and { ("%.0f"):format(u.speed), tier("speed", u.speed) })

  if show.cost then
    for _, c in ipairs(u.cost or {}) do
      local yuan = c[1] == "CNY"
      d.cost[#d.cost + 1] = { (yuan and "¥" or "$") .. money(c[2]), c[2] == 0 and "dim" or tier("cost", yuan and c[2] / YUAN or c[2]) }
    end
    if u.cost_guess and #d.cost > 0 then d.cost_more = { "*", "dim" } end      -- 有的型号还没有单价，按上一代的算
    if #d.cost == 0 then d.cost[1] = { u.cost and "$0.00" or "$--", "dim" } end      -- 有一次请求查不到单价，就不给总数
  end

  if show.spend then d.spend, d.tint = u.spend, maker(u.model or "") end

  if show.context then
    local g = { name = labels.context, room = 4 }
    if u.size and u.size > 0 then
      g.note = count(u.size):gsub("%.0(%a)$", "%1")      -- 1M，不写 1.0M
      if u.used then      -- 刚压缩过，要等下一次回复才知道占了多少
        local used = max(0, min(100, math.floor(100 * u.used / u.size + 0.5)))
        g.value, g.color = set.context == "used" and used or 100 - used, tier("context", 100 - used)
      end
    end
    if show.compact and (u.folded or 0) > 0 then g.more = (g.note and " " or "") .. labels.compact .. u.folded end      -- 压缩过几次
    d.gauges[1] = g
  end
  for _, q in ipairs(u.quotas or {}) do
    local name = q.minutes <= 1440 and "five_hour" or "week"
    if show[name] then
      local live = not q.resets_at or q.resets_at > now      -- 过了重置时刻就是满额
      local left = live and q.left or 100
      local label = labels[name]
      if q.label then label = q.label
      elseif label ~= "" and q.minutes ~= 300 and q.minutes ~= 10080 then      -- 套餐用了别的周期，照实写
        label = q.minutes < 1440 and ("%.0fh"):format(q.minutes / 60) or ("%.0fd"):format(q.minutes / 1440)
      end
      d.gauges[#d.gauges + 1] = { name = label, value = set.quota == "used" and 100 - left or left, color = tier("quota", left),
        note = live and q.resets_at and remain(q.resets_at - now) or nil, room = 5,
        more = live and show.balance and q.balance and "(" .. balance(q.balance) .. ")" or nil }
    end
  end
  if show.balance and u.balance then d.balance = { label = labels.balance, value = { balance(u.balance) } } end
  return d
end

return M

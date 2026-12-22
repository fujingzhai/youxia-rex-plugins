-- 用量显示：有哪些数据、写成什么样、用什么颜色。排版在 panel.lua，设置怎么读在 agents.lua
local M = {}
local max, min = math.max, math.min

-- 能显示的数据
M.SHOW = {
  workspace = true, model = true, effort = true, input = true, output = true, speed = true,
  cache_read = true, cache_hit = true, context = true, cost = true, five_hour = true, week = true,
}
-- 标在数字旁边的字
M.LABELS = {
  input = "↑", output = "↓", speed = "TPS", cache_read = "R", cache_hit = "CH", context = "CTX", cost = "API", five_hour = "H", week = "W",
}

-- 青绿黄橙红表示好坏，在哪一项里意思都一样：青极好，绿正常，黄留意，橙偏糟，红该处理了。
-- 各项档数不同，只是从这条色阶上各取几格。思考档位是自己选的，不分好坏，另用一组冷色，越高越浓
M.COLORS = {
  dark = {
    red = "#f0686a", orange = "#f08f47", yellow = "#ebd060", green = "#84d17c", teal = "#5ed0c7", dim = "#7d8494", track = "#454b57",
    effort_low = "#7d8494", effort_medium = "#8f9cb3", effort_high = "#75aef5", effort_xhigh = "#a791fa", effort_max = "#e377ce",
  },
  light = {
    red = "#be222a", orange = "#c65e0b", yellow = "#94780a", green = "#36822f", teal = "#0b7f7f", dim = "#8a8a85", track = "#d6d4cb",
    effort_low = "#8a8a85", effort_medium = "#707b8d", effort_high = "#2a6ac0", effort_xhigh = "#6b40c9", effort_max = "#b72494",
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

function M.palette(colors, style)
  local out = {}
  for name, color in pairs(colors) do out[name] = style{ fg = color } end
  return out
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

-- 用量 → 排版用的 { title, blocks, cost, gauges }，见 panel.lua。u 是 usage.py 的 status，set 是这家 agent 的设置。
-- 还是零的一律用淡色，刚开场时才清静
function M.items(u, set, now)
  local show, labels = set.show, set.labels
  local function tier(name, v)
    local k = 1
    for i, c in ipairs(set.levels[name]) do if v >= c then k = i + 1 end end
    return LADDER[name][k]
  end
  local d = { title = {}, blocks = { {}, {} }, cost = {}, gauges = {}, cost_label = labels.cost }
  local function add(name, block, least, value, extra)
    if show[name] then table.insert(d.blocks[block], { label = labels[name], least = least, value = { value or { "--", "dim" } }, extra = extra }) end
  end
  local function tokens(n) return { count(n), n == 0 and "dim" or nil } end

  local model, effort = show.model and u.model, show.effort and u.effort
  local tint = effort and "effort_" .. (EFFORT[effort] or "high")
  if model then d.title = effort and { { model }, { " (", "dim" }, { effort, tint }, { ")", "dim" } } or { { model } }
  elseif effort then d.title = { { effort, tint } } end

  add("input", 1, 4, tokens(u.input))
  add("output", 1, 4, tokens(u.output))
  add("speed", 1, 4, u.speed and { ("%.0f"):format(u.speed), tier("speed", u.speed) })
  local seen = u.input + u.cache_read
  local hit = seen > 0 and 100 * u.cache_read / seen
  add("cache_read", 2, 4, tokens(u.cache_read))
  add("cache_hit", 2, 5, hit and { percent(hit), tier("cache_hit", hit) })
  local used = u.size and u.size > 0 and max(0, min(100, 100 * u.used / u.size))
  add("context", 2, 10, used and { percent(set.context == "left" and 100 - used or used), u.used > 0 and tier("context", 100 - used) or "dim" },
    used and { "/" .. count(u.size), "dim" })

  if show.cost then
    for _, c in ipairs(u.cost or {}) do
      local yuan = c[1] == "CNY"
      d.cost[#d.cost + 1] = { (yuan and "¥" or "$") .. money(c[2]), tier("cost", yuan and c[2] / YUAN or c[2]) }
    end
    if #d.cost == 0 then d.cost[1] = { u.cost and "$0.00" or "$--", "dim" } end      -- 有一次请求查不到单价，就不给总数
  end

  for _, q in ipairs(u.quotas or {}) do
    local name = q.minutes <= 1440 and "five_hour" or "week"
    if show[name] then
      local live = not q.resets_at or q.resets_at > now      -- 过了重置时刻就是满额
      local left = live and q.left or 100
      local label = labels[name]
      if q.minutes ~= 300 and q.minutes ~= 10080 then      -- 套餐用了别的周期，照实写
        label = q.minutes < 1440 and ("%.0fh"):format(q.minutes / 60) or ("%.0fd"):format(q.minutes / 1440)
      end
      d.gauges[#d.gauges + 1] = { name = label, value = set.quota == "used" and 100 - left or left, color = tier("quota", left),
        reset = live and q.resets_at and remain(q.resets_at - now) or nil }
    end
  end
  return d
end

return M

-- 用量显示：显示哪些数据、写成什么样、用什么颜色。排版在 panel.lua
local M = {}

local ORDER = { "workspace", "model", "input", "output", "cache_read", "speed", "cache_hit", "cost", "context", "five_hour", "week" }
M.KNOWN = {}
for _, name in ipairs(ORDER) do M.KNOWN[name] = true end

-- true 是全部，false 是都不要，表是只要列出的
function M.chosen(v)
  if type(v) == "table" then return v end
  return v and ORDER or {}
end

-- ---- 颜色 ----
-- 青绿黄橙红表示好坏，在哪一项里意思都一样：青极好，绿正常，黄留意，橙偏糟，红该处理了。
-- 各项档数不同，只是从这条色阶上各取几格。思考档位是自己选的，不分好坏，另用一组冷色，越高越浓

local COLORS = {
  dark = {
    red = "#f0686a", orange = "#f08f47", yellow = "#ebd060", green = "#84d17c", teal = "#5ed0c7",
    dim = "#7d8494", track = "#454b57", e2 = "#8f9cb3", e3 = "#75aef5", e4 = "#a791fa", e5 = "#e377ce",
  },
  light = {
    red = "#be222a", orange = "#c65e0b", yellow = "#94780a", green = "#36822f", teal = "#0b7f7f",
    dim = "#8a8a85", track = "#d6d4cb", e2 = "#707b8d", e3 = "#2a6ac0", e4 = "#6b40c9", e5 = "#b72494",
  },
}
local EFFORT = {
  none = "dim", off = "dim", minimal = "dim", low = "dim", medium = "e2", high = "e3", thinking = "e3", xhigh = "e4",
  max = "e5", ultra = "e5", persistent = "e5",
}
local YUAN = 7      -- 人民币金额按这个比例折算后，和美元用同一把尺上色；显示的仍是原数

local function tier(v, cuts, names)
  local k = 1
  for i, c in ipairs(cuts) do if v >= c then k = i + 1 end end
  return names[k]
end
local function left_color(v) return tier(v, { 10, 25, 50 }, { "red", "orange", "yellow", "green" }) end
local function hit_color(v) return tier(v, { 60, 80, 90, 97 }, { "red", "orange", "yellow", "green", "teal" }) end
local function cost_color(v) return tier(v, { 5, 10, 20 }, { "green", "yellow", "orange", "red" }) end
local function speed_color(v) return tier(v, { 15, 30, 80 }, { "orange", "yellow", "green", "teal" }) end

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

function M.palette(dark, style)
  local out = {}
  for name, color in pairs(dark and COLORS.dark or COLORS.light) do out[name] = style{ fg = color } end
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

-- 还有多久重置，最多五格宽
local function remain(s)
  if s < 60 then return nil end
  local d, h, m = math.floor(s / 86400), math.floor(s % 86400 / 3600), math.floor(s % 3600 / 60)
  if d > 0 then return d < 10 and ("%dd%dh"):format(d, h) or d .. "d" end
  if h > 0 then return h < 10 and ("%dh%dm"):format(h, m) or h .. "h" end
  return m .. "m"
end

local function window_name(minutes)
  if minutes == 10080 then return "周" end
  return minutes < 1440 and ("%.0fh"):format(minutes / 60) or ("%.0fd"):format(minutes / 1440)
end

local function base(path)
  if not path or path == "" then return nil end
  if path == os.getenv("HOME") then return "~" end
  return path:match("([^/]+)/*$") or "/"
end

-- 用量 → 排版用的 { head, nums, gauges }。u 是 usage.py 的 status；cwd 是窗格所在目录，u 里没有时用它
function M.items(u, chosen, cwd, now)
  local want, d = {}, { head = {}, nums = {}, gauges = {} }
  for _, name in ipairs(chosen) do want[name] = true end
  local function add(list, name, group, text) if want[name] then list[#list + 1] = { group = group, text = text } end end

  local place = u.workspace or base(cwd)
  if place then add(d.head, "workspace", nil, { { place } }) end
  if u.model then
    add(d.head, "model", nil, u.effort and { { u.model .. " " }, { u.effort, EFFORT[u.effort] or "e3" } } or { { u.model } })
  end

  local seen = u.input + u.cache_read
  local hit = seen > 0 and 100 * u.cache_read / seen
  add(d.nums, "input", 1, { { "↑", "dim" }, { count(u.input) } })
  add(d.nums, "output", 1, { { "↓", "dim" }, { count(u.output) } })
  add(d.nums, "cache_read", 1, { { "R", "dim" }, { count(u.cache_read) } })
  add(d.nums, "speed", 2, { u.speed and { ("%.0f"):format(u.speed), speed_color(u.speed) } or { "--", "dim" }, { "t/s", "dim" } })
  add(d.nums, "cache_hit", 2, { { "CH", "dim" }, hit and { hit == 100 and "100%" or ("%.1f%%"):format(math.floor(hit * 10) / 10), hit_color(hit) } or { "--", "dim" } })
  local cost = {}
  for _, c in ipairs(u.cost or {}) do
    if #cost > 0 then cost[#cost + 1] = { "+", "dim" } end
    local yuan = c[1] == "CNY"
    cost[#cost + 1] = { (yuan and "¥" or "$") .. money(c[2]), cost_color(yuan and c[2] / YUAN or c[2]) }
  end
  if #cost == 0 then cost[1] = u.cost and { "$0.00", "green" } or { "$--", "dim" } end      -- 有一次请求查不到单价，就不给总数
  add(d.nums, "cost", 2, cost)

  local function gauge(name, label, left, resets_at)
    if want[name] then
      d.gauges[#d.gauges + 1] = { name = label, left = left, color = left_color(left), reset = resets_at and remain(resets_at - now) }
    end
  end
  gauge("context", "上下文", u.context)
  for _, q in ipairs(u.quotas or {}) do
    local live = not q.resets_at or q.resets_at > now
    gauge(q.minutes <= 1440 and "five_hour" or "week", window_name(q.minutes), live and q.left or 100, live and q.resets_at or nil)
  end
  return d
end

return M

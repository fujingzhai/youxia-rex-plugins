-- 把一条提问排成窄栏里的一两行。measure(s) 给显示宽度，便于脱离 Rex 测试。

local M = {}

local NO_HEAD = "，。、；：？！）》」』】〉”’…,.;:?!)]}"     -- 不能落在行首的标点
local WORD = 12     -- 不超过这么长的英文词不拆开

-- 网址只留域名，后面的话才看得见；整条就是网址的照原样
function M.flat(text)
  local s = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  if s:find("^https?://[%w%p]+$") then return s end
  return (s:gsub("https?://([%w%.%-]+)[%w/%-%._~%%?=&#:+@!]*", "%1/… "):gsub("  +", " "):gsub(" $", ""))
end

local function chars(s)
  local out = {}
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = c end
  return out
end

local function head_ban(c) return c and NO_HEAD:find(c, 1, true) ~= nil end

-- 从第 i 个字起装满一行，返回这行末字的序号
local function fill(cs, i, width, measure)
  local used, j = 0, i
  while cs[j] do
    local w = measure(cs[j])
    if used + w > width then break end
    used, j = used + w, j + 1
  end
  if not cs[j] then return j - 1 end
  local stop = j - 1
  if cs[j]:match("%w") and cs[stop] and cs[stop]:match("%w") then
    local k = stop
    while k > i and cs[k]:match("[%w_%-]") do k = k - 1 end
    if k > i and stop - k <= WORD then stop = k end
  end
  while stop > i and head_ban(cs[stop + 1]) do stop = stop - 1 end
  return stop
end

function M.fold(text, width, most, measure)
  local cs, lines, i = chars(M.flat(text)), {}, 1
  while cs[i] and #lines < most do
    while cs[i] == " " do i = i + 1 end
    if not cs[i] then break end
    local stop = math.max(i, fill(cs, i, width, measure))
    if #lines == most - 1 and cs[stop + 1] then      -- 末行放不下，留一格给省略号
      local used, j = 0, i
      while cs[j] and used + measure(cs[j]) <= width - 1 do used, j = used + measure(cs[j]), j + 1 end
      j = j - 1
      while j > i and (cs[j] == " " or head_ban(cs[j])) do j = j - 1 end
      lines[#lines + 1] = table.concat(cs, "", i, math.max(i, j)) .. "…"
      return lines
    end
    lines[#lines + 1] = (table.concat(cs, "", i, stop):gsub("%s+$", ""))
    i = stop + 1
  end
  return lines
end

-- 展开看全文：保留原来的分段，不限行数
function M.full(text, width, measure)
  local lines = {}
  for part in (text .. "\n"):gmatch("(.-)\n") do
    for _, l in ipairs(M.fold(part, width, math.huge, measure)) do lines[#lines + 1] = l end
  end
  return lines
end

-- 各条从上到下摆开，条间空一行。返回每条从第几行起（从 0 数）和总行数
function M.stack(items)
  local spots, y = {}, 0
  for i, lines in ipairs(items) do spots[i], y = y, y + #lines + 1 end
  return spots, math.max(0, y - 1)
end

-- 该从第几行显示起，好让 first 到 last 这几行看得见。top 是现在的位置：没有就摆在中间，
-- 有就只在快出界时才挪，免得点一条整列都动。另返回最多能滚到第几行
function M.scroll(top, first, last, room, total)
  local most = math.max(0, total - room)
  if not top then top = math.floor((first + last + 1 - room) / 2)
  else
    local edge = math.max(0, math.min(3, math.floor((room - (last - first + 1)) / 2)))
    if first - edge < top then top = first - edge
    elseif last + edge > top + room - 1 then top = last + edge - room + 1 end
  end
  return math.max(0, math.min(most, top)), most
end

return M

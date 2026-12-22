-- agent 窗格的标题：大纲照用；Codex 写在里面的会话编号取出来，不给用户看
local M = {}
local X = "%x%x%x%x"
local ID = X .. X .. "%-" .. X .. "%-7%x%x%x%-[89abAB]%x%x%x%-%x+"      -- Codex 的编号都是 UUIDv7，在标题里只写得下前 29 位

-- 标题里单独成一段的会话编号，和去掉它的标题。如“修登录 | app | 01a29f69-cc77-77a0-bbd8-46a60...”
function M.split(title)
  title = title or ""
  local from, to = title:find(ID)
  if not from then return nil, title end
  local id, before, after = title:sub(from, to), title:sub(1, from - 1), title:sub(to + 1):gsub("^%.%.%.", "")
  if not (before == "" or before:find("%s$")) or not (after == "" or after:find("^%s")) then return nil, title end
  before, after = before:gsub("[%s|]+$", ""), after:gsub("^[%s|]+", "")
  return id:lower(), before .. (before ~= "" and after ~= "" and " | " or "") .. after
end

-- 空标签会被 Rex 换成窗格编号，所以 agent 没有标题时给一个看不见的字符
function M.of(title)
  local id, rest = M.split(title)
  if id then rest = rest:gsub("\226[\160-\163][\128-\191]%s*", ""):gsub("^%[ %. %]", "[ ! ]") end      -- 去掉转圈和闪烁，免得名字一秒改十次
  title = rest:gsub("^%s+", ""):gsub("%s+$", "")
  if title == "" then return "\226\160\128" end
  while #title > 120 do title = title:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") end      -- 标签最长 128
  return title
end

return M

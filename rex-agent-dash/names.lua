-- 大纲用什么标题：照用 agent 窗格的。空标签会被 Rex 换成窗格编号，所以 agent 没有标题时给一个看不见的字符
local M = {}

function M.of(title)
  title = (title or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if title == "" then return "\226\160\128" end
  while #title > 120 do title = title:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") end      -- 标签最长 128
  return title
end

return M

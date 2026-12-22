-- 对话还没起名时，终端标题只是程序名或模型名，等于没有标题
local M = {}
local UNNAMED = {}
for name in ("Claude Code,Codex,Antigravity,Pi,π,GPT,Claude,Gemini,DeepSeek,Kimi,Grok,Qwen,GLM,MiniMax,MiMo,Step,"
  .. "Hunyuan,Doubao,Muse,Mistral"):gmatch("[^,]+") do UNNAMED[name] = true end

-- 窗格顶栏上写什么。空的或只有空格会被 Rex 换成窗格编号，所以没有标题时给一个看不见的字符
local BLANK = "\226\160\128"
function M.label(title)
  title = (title or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if title == "" or UNNAMED[title] then return BLANK end
  while #title > 120 do title = title:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") end      -- 标签最长 128
  return title
end

return M

-- 给 footer_test.py 用：标准输入是一行行 Lua 写法的用量，输出 status.lua 给出的文字和颜色名，一场一行
local root = arg[0]:match("^(.*)/tests/") or "."
for _, name in ipairs{ "status", "agents" } do
  package.preload["rex-agent-dash." .. name] = function() return assert(loadfile(root .. "/" .. name .. ".lua"))("rex-agent-dash." .. name) end
end
local status, agents = require("rex-agent-dash.status"), require("rex-agent-dash.agents")
local load = loadstring or load

local function json(v)
  if type(v) == "table" then
    local out = {}
    if #v > 0 then
      for i, x in ipairs(v) do out[i] = json(x) end
      return "[" .. table.concat(out, ",") .. "]"
    end
    for k, x in pairs(v) do out[#out + 1] = ("%q:"):format(k) .. json(x) end
    return "{" .. table.concat(out, ",") .. "}"
  end
  return type(v) == "string" and '"' .. v:gsub('[\\"]', "\\%0") .. '"' or tostring(v)
end

for text in io.lines() do
  local case = assert(load("return " .. text))()
  if case.settings then      -- 头一行：设置
    print(json{ agents = agents.resolve(case.settings), rules = status.RULES })
    SET = agents.resolve(case.settings)
  else
    local d, words = status.items(case, SET[case.who], case.now), {}
    local function add(...) for _, s in ipairs{ ... } do if s ~= "" then words[#words + 1] = s end end end
    if d.model then add(d.model[1], d.model[2], d.model[3] or "") end
    if d.effort then add(d.effort.color, d.effort.at and d.effort.at .. "/" .. d.effort.of or d.effort.text) end
    for _, it in ipairs(d.nums) do
      local short = it.short or it.value[1]
      add(it.label, short, it.value[2] or "")
      for _, s in ipairs(it.more or {}) do add(s[1], s[2]) end
    end
    for _, g in ipairs(d.gauges) do add(g.name, tostring(g.value or "--"), g.value and g.color or "dim", (g.note or "") .. (g.more or "")) end
    if d.balance then add(d.balance.label, d.balance.value[1]) end
    if #d.cost > 0 then add(d.cost_label) end
    for _, c in ipairs(d.cost) do add(c[1], c[2] or "") end
    print(json(words))
  end
end

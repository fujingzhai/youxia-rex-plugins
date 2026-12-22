-- 测宽度的记法：各家 agent 各记各的，没记过的沿用旧版共用的那份。lua tests/width_test.lua
local root = arg[0]:match("^(.*)/tests/") or "."
local home = os.tmpname()
os.remove(home)
local dir = home .. "/rex-agent-dash"
os.execute("mkdir -p '" .. home .. "/rex-session-outline'")
local old = assert(io.open(home .. "/rex-session-outline/width-antigravity", "w")); old:write("0.33\n"); old:close()
local getenv = os.getenv
os.getenv = function(name) if name == "XDG_STATE_HOME" then return home end return getenv(name) end      -- luacheck: ignore
rex = { exec = function(list) os.execute(("%s %s '%s'"):format(list[1], list[2], list[3])) end }
package.preload["rex-agent-dash.names"] = function() return { of = function() end } end
for _, name in ipairs{ "store", "width", "dock" } do
  package.preload["rex-agent-dash." .. name] = function() return assert(loadfile(root .. "/" .. name .. ".lua"))("rex-agent-dash." .. name) end
end
local width, dock = require("rex-agent-dash.width"), require("rex-agent-dash.dock")

local count, fails = 0, 0
local function same(name, got, want)
  count = count + 1
  if got == want or got and want and math.abs(got - want) < 1e-9 then return end
  fails = fails + 1
  print("失败 " .. name, got, want)
end
local function write(name, s) local f = assert(io.open(dir .. "/" .. name, "w")); f:write(s); f:close() end

same("改名前记的还在", width.load("antigravity"), 0.33)
same("都没记过", width.load("claude"), nil)
same("没记过就用设置里的", dock.share(200, "claude", 0.2), 0.2)
width.save("claude", 0.31)
width.save("pi", 0.25)
same("记住了", width.load("claude"), 0.31)
same("各记各的", width.load("pi"), 0.25)
same("别家不受影响", width.load("codex"), nil)
same("记住的优先于设置", dock.share(200, "claude", 0.2), 0.31)
same("别家照设置", dock.share(200, "codex", 0.22), 0.22)
same("放不下先收窄", dock.share(110, "claude", 0.2), 1 - 80 / 110)
same("最窄到两成", dock.share(100, "claude", 0.2), 0.2)
same("再窄就不开", dock.share(99, "claude", 0.2), nil)
write("width", "0.4\n")
same("旧版共用的那份给没记过的用", width.load("codex"), 0.4)
same("记过的不受它影响", width.load("pi"), 0.25)
same("不是 agent 的窗格也用它", width.load(false), 0.4)
for _, bad in ipairs{ "", "abc", "0.9", "0.01" } do
  write("width", bad)
  same("坏的不认 " .. bad, width.load("codex"), nil)
end
width.save("codex", 0.7)
same("太宽的不记", width.load("codex"), nil)

os.execute("rm -r '" .. home .. "'")
print(count .. " 项，失败 " .. fails)
os.exit(fails == 0 and 0 or 1)

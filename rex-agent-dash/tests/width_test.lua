-- 测宽度的记法：各家 agent 各记各的，没记过的沿用旧版共用的那份。lua tests/width_test.lua
local root = arg[0]:match("^(.*)/tests/") or "."
local home = os.tmpname()
os.remove(home)
local dir = home .. "/rex-agent-dash"
os.execute("mkdir -p '" .. home .. "/rex-session-outline'")
local old = assert(io.open(home .. "/rex-session-outline/width-antigravity", "w")); old:write("0.33\n"); old:close()
local getenv = os.getenv
os.getenv = function(name) if name == "XDG_STATE_HOME" then return home end return getenv(name) end      -- luacheck: ignore
local tasks, broken, runs = {}, false, 0
rex = {
  time = { monotonic = function() return 0 end }, after = function(s, f) tasks[#tasks + 1] = { s, f } end,
  exec = function(list, opts)
    runs = runs + 1
    if broken then return { code = -1, timed_out = true } end
    for i, word in ipairs(list) do list[i] = "'" .. word .. "'" end
    local p = io.popen(table.concat(list, " "), "w")
    p:write(opts.stdin or "")
    p:close()
    return { ok = true, code = 0 }
  end,
}
local function settle()      -- 排着队的都写完
  local wait = 0
  while #tasks > 0 and wait == 0 do local t = table.remove(tasks, 1); t[2](); wait = tasks[1] and tasks[1][1] or 0 end
  return wait
end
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
same("排队时不碰磁盘", runs, 0)
settle()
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
settle()
same("太宽的不记", width.load("codex"), nil)

-- 磁盘卡住时写不进去：隔一会儿再试，只写最新的一份
broken = true
width.save("codex", 0.22)
same("没写成过几秒再试", settle(), 5)
width.save("codex", 0.24)
same("已经排上了就不另起", #tasks, 1)
broken, tasks[1][1] = false, 0
settle()
same("写的是最新的", width.load("codex"), 0.24)
same("写完就停", #tasks, 0)

os.execute("rm -r '" .. home .. "'")
print(count .. " 项，失败 " .. fails)
os.exit(fails == 0 and 0 or 1)

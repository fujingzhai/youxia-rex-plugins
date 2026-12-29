-- 用假界面测跳转：lua tests/seek_test.lua
package.path = (arg[0]:match("^(.*)/tests/") or ".") .. "/?.lua;" .. package.path
local seek = require("seek")
local HEIGHT, FOOT = 40, 6
local fails, count = 0, 0
local function check(name, ok, info)
  count = count + 1
  if not ok then fails = fails + 1; print("失败 " .. name .. "  " .. tostring(info or "")) end
end

-- 一场假对话：prompts 是提问，opt 说明这家界面的脾气
local function fake(prompts, opt)
  local doc, at = {}, {}
  for i, p in ipairs(prompts) do
    if not (opt.missing and opt.missing[i]) then
      at[i] = #doc + 1
      for k, l in ipairs(opt.wrap and opt.wrap[i] or { p }) do doc[#doc + 1] = (k == 1 and opt.mark or "  ") .. l end
    end
    for n = 1, opt.box and i == #prompts and 0 or (opt.gap or 60) + i % 7 do doc[#doc + 1] = n % 5 == 0 and "" or ("  回答 %d 的第 %d 行"):format(i, n) end
  end
  local view = HEIGHT - (opt.box and #opt.box + 1 or FOOT)      -- box：输入框紧贴着对话，中间只有一行转圈提示
  local last = math.max(0, #doc - view)
  local pos, clock, loaded = last, 0, opt.chunk and last - opt.chunk or 0
  local io = {}
  function io.now() return clock end
  function io.sleep(s) clock = clock + s end
  function io.wheel(up, n)
    if up ~= io.way then io.way, io.turns = up, (io.turns or 0) + 1 end
    if n > 80 then opt.stuck = true end      -- 一次写入太多会卡死
    if opt.stuck then return end
    n = math.min(n, opt.burst or n)
    local d = math.floor(n * (opt.rows or 1))
    if up and pos == loaded and opt.chunk then return end       -- 撞着顶不载
    pos = up and math.max(loaded, pos - d) or math.min(last, pos + d)
    if opt.chunk and not up and pos > loaded then loaded = math.max(0, loaded - opt.chunk) end
  end
  function io.screen()
    clock = clock + 0.002
    local s = {}
    for i = 1, view do s[i] = doc[pos + i] or "" end
    if opt.sticky then
      local cur
      for i in pairs(at) do if at[i] <= pos + 1 and (not cur or i > cur) then cur = i end end
      if cur then s[1] = opt.mark .. prompts[cur]:sub(1, 60) .. "..." end
    end
    if opt.rail then for i = 1, view do s[i] = s[i] .. "   " .. (i % 4 == 0 and "━━" or "─") end end
    for i = view + 1, HEIGHT do s[i] = i == HEIGHT and loaded > 0 and "Earlier messages available" or "" end
    if opt.box then
      s[view + 1] = "⣾ Working..."
      for i, l in ipairs(opt.box) do s[view + 1 + i] = l end
    end
    if opt.hint and pos < last then s[view + 1] = opt.hint end
    if opt.live and pos == last then s[3] = "正在输出 " .. clock end      -- 在底部时画面一直在动
    return s
  end
  local function row(i) return at[i] and at[i] - pos end
  return io, row
end

local function sweep(name, agent, prompts, opt)
  local keys = {}
  for i, p in ipairs(prompts) do keys[i] = seek.canon(p) end
  local io, row = fake(prompts, opt)
  local order = {}
  for i = 1, #prompts do order[i] = (i * 7) % #prompts + 1 end   -- 来回跳
  for _, w in ipairs(order) do
    local ok, why = seek.run(io, keys, w, agent, 25)
    if opt.missing and opt.missing[w] then
      check(name .. " 缺第" .. w .. "条", not ok or (row(w - 1) and row(w + 1)), "不该说找到")
    else
      local r = row(w)
      check(name .. " 第" .. w .. "条", ok and r >= 1 and r <= HEIGHT - FOOT, ("%s %s 行%s"):format(tostring(ok), tostring(why), tostring(r)))
    end
  end
end

local many = {}
for i = 1, 16 do many[i] = ("第 %d 个问题，看看这里是怎么回事"):format(i) end
sweep("Claude", "claude", many, { mark = "❯ ", sticky = true })
sweep("Codex 分段载入", "codex", many, { mark = "› ", sticky = true, rows = 1.5, chunk = 150 })
sweep("Pi 右缘刻度轨", "pi", many, { mark = " ", rail = true })
sweep("agy 三行一格", "antigravity", many, { mark = "> ", sticky = true, rows = 3, burst = 5 })

local short = { "看看", "继续", "改一下标题", "继续", "好", "继续", "收尾" }
sweep("重名提问", "claude", short, { mark = "❯ ", gap = 45 })
sweep("重名提问且有刻度轨", "pi", short, { mark = " ", gap = 45, rail = true })

local mixed = { "先看一下", "明确有 单日 10,000 字硬上限，这没法搞啊", "/huidian-fetch 帮我抓一下这部书", "好" }
sweep("提前折行", "antigravity", mixed, { mark = "> ", rows = 3, burst = 5, wrap = {
  [2] = { "明确有 单日 10,000", "字硬上限，这没法搞啊" }, [3] = { "/huidian-fetch", "帮我抓一下这部书" } } })
sweep("压缩掉开头", "claude", many, { mark = "❯ ", missing = { true, true, true } })

local io = fake(many, { mark = "❯ ", stuck = true })
local keys = {}
for i, p in ipairs(many) do keys[i] = seek.canon(p) end
-- 模拟重绘时暂时不读输入。按写入大小分批仍会在同一帧积压好几千字节。
do
  local fio, row = fake(many, { mark = "› ", rows = 1.5, hint = "↓ Back to bottom · esc" })
  local pending, peak, due, up = 0, 0
  local slow = { sleep = fio.sleep, now = fio.now }
  function slow.wheel(direction, n)
    if pending == 0 then due, up = fio.now() + 0.09, direction end
    pending = pending + n
    peak = math.max(peak, pending)
  end
  function slow.screen()
    if pending > 0 and fio.now() >= due then
      fio.wheel(up, pending)
      pending = 0
    end
    return fio.screen()
  end
  local last = row(#keys)
  local first = seek.run(slow, keys, 1, "codex")
  check("Codex 慢重绘能到第一条", first and row(1) >= 1 and row(1) <= seek.TOP, row(1))
  local bottom = seek.run(slow, keys, #keys + 1, "codex")
  check("Codex 慢重绘能回底", bottom and row(#keys) == last and pending == 0, row(#keys))
  check("Codex 两帧之间只发一小批滚轮", peak <= 32, peak)
end
local ok, why = seek.run(io, keys, 3, "claude", 25)
check("滚不动时说明原因", not ok and why:find("滚不动"), why)
ok, why = seek.run({ screen = function() end, now = os.clock, sleep = function() end, wheel = function() end }, keys, 3, "claude", 25)
check("窗格没了", not ok and why:find("读不到"), why)

-- 高亮：看得到的都算；看不到时算正在读的那轮
local function blank() local s = {}; for i = 1, HEIGHT do s[i] = "  回答" end; return s end
local function read(name, set, agent, last, from, to, ks)
  local s = blank()
  for row, text in pairs(set) do s[row] = text end
  local r = seek.reading(s, ks or keys, agent, last)
  check(name, r.from == from and r.to == to, r.from .. "-" .. r.to)
  return r
end
read("刚打开", {}, "pi", nil, 16, 16)
read("看得到两条", { [5] = "❯ " .. many[3], [20] = "❯ " .. many[4] }, "claude", nil, 3, 4)
read("只有吸顶条", { [1] = "❯ " .. many[7] }, "claude", nil, 7, 7)
read("吸顶条与下一条", { [1] = "❯ " .. many[7], [12] = "❯ " .. many[8] }, "claude", nil, 8, 8)
local r = read("Pi 看得到", { [4] = " " .. many[5] }, "pi", nil, 5, 5)
read("Pi 往下读过去", {}, "pi", r, 5, 5)
r = read("Pi 靠下", { [30] = " " .. many[5] }, "pi", nil, 5, 5)
r = read("Pi 往回翻走", {}, "pi", r, 4, 4)
r = read("Pi 离底提示", { [33] = "↓ Jump to latest message" }, "pi", r, 4, 4)
read("Pi 回到底部", {}, "pi", r, 16, 16)
local twin = {}
for i, p in ipairs(short) do twin[i] = seek.canon(p) end
read("重名夹在中间", { [4] = "❯ 改一下标题", [12] = "❯ 继续", [25] = "❯ 好" }, "claude", nil, 3, 5, twin)
read("重名取最近", { [9] = "❯ 继续" }, "claude", { from = 3, to = 3 }, 2, 2, twin)

-- 底部：不在底部时界面会有提示；没见过提示的界面不下结论
local function bottom(name, set, agent, last, want)
  local s = blank()
  for row, text in pairs(set) do s[row] = text end
  local got = seek.reading(s, keys, agent, last).bottom
  check(name, got == want, tostring(got))
end
bottom("Claude 在底部", {}, "claude", nil, true)
bottom("Claude 离底", { [33] = "        Jump to bottom (click) ↓" }, "claude", nil, false)
bottom("Codex 离底", { [33] = "      ↓ Back to bottom · esc" }, "codex", nil, false)
bottom("agy 离底", { [33] = "  ↓ 30 lines · 2 turns" }, "antigravity", nil, false)
bottom("Pi 没见过提示", {}, "pi", nil, false)
bottom("Pi 见过提示", {}, "pi", { from = 3, to = 3, hinted = true }, true)
bottom("对话里提到那句话", { [8] = "点 Jump to bottom 就行" }, "claude", nil, true)
for _, a in ipairs{ "claude", "codex", "pi", "antigravity", "claude 有提示", "claude 有提示且在输出" } do
  local fio, frow = fake(many, { mark = "❯ ", sticky = true, live = a:find("输出"),
    hint = a:find("提示") and "Jump to bottom (click) ↓" })
  a = a:match("^%a+")
  seek.run(fio, keys, 4, a, 25)
  local t = fio.now()
  local done = seek.run(fio, keys, #keys + 1, a, 25)
  local before = frow(16)
  fio.wheel(false, 40)
  check(a .. " 滚到底部", done and frow(16) == before and fio.now() - t < 5, frow(16) - before)
end

-- Antigravity 刚发出、还没回答的提问紧贴输入框，上一条的回答又超过一屏：要一次走到，不来回翻
do
  local rule = ("─"):rep(80)
  for name, box in pairs{ ["没有底栏"] = { rule, "> ", rule }, ["有底栏"] = { rule, "> ", rule, "Gemini Neon  ↑0 ↓0" },
    ["有草稿"] = { rule, "> " .. many[3], "  第二行", rule } } do
    local opt = { mark = "> ", sticky = true, rows = 3, burst = 5, box = box, hint = "⣾ Working...   ↓ 30 lines · 1 turn" }
    local fio, frow = fake(many, opt)
    local view = HEIGHT - #box - 1
    local got = seek.reading(fio.screen(), keys, "antigravity")
    check("刚发出的提问认得出 " .. name, frow(16) == view and got.seen and got.from == 16 and got.to == 16 and got.bottom, got.from .. "-" .. got.to)
    for _, w in ipairs{ 15, 16, 15, 17, 14, 16 } do
      fio.way, fio.turns = nil, 0
      local ok, why = seek.run(fio, keys, w, "antigravity", 25)
      local r = frow(math.min(w, 16))
      check(("刚发出时去第 %d 条 %s"):format(w, name), ok and r >= 1 and r <= view and (w < 16 or r == view and fio.turns <= 1),
        ("%s %s 行%s 掉头%d"):format(tostring(ok), tostring(why), r, fio.turns))
    end
  end
  local s = blank()
  s[HEIGHT - 9], s[HEIGHT - 3], s[HEIGHT - 1] = "──────", "> " .. many[3], rule
  check("两条横线不一样长就不当输入框", #seek.visible(s, keys, "antigravity") == 0)
end

local folded = blank()
folded[1], folded[2], folded[3], folded[20] = "> 先看一下", "> 明确有 单日 10,000", "字硬上限，这没法搞啊", "> 好"
local fk = {}
for i, p in ipairs(mixed) do fk[i] = seek.canon(p) end
local v = seek.visible(folded, fk, "antigravity")
check("折行的落在第二行也认得", v[2] and v[2].row == 2 and v[2].cands[1] == 2)

local a, b = {}, {}
for i = 1, 40 do a[i] = "这一行的编号是 " .. i; b[i] = "这一行的编号是 " .. i - 9 end
check("算位移", seek.shift(a, b) == 9, seek.shift(a, b))

-- 新对话的开场画面
do
  local keys = { seek.canon("看看这个网站"), seek.canon("继续") }
  local function page(rows, foot)
    local out = {}
    for i = 1, HEIGHT do out[i] = rows[i] or "" end
    out[HEIGHT - 7] = foot or ""
    return out
  end
  local banners = { claude = "▝▜██████▀  Claude Code v2.1.355", codex = "  >_ OpenAI Codex (v0.179.0)", antigravity = "  ▄▀▀▄   Antigravity CLI 1.6.2" }
  local marks = { claude = "❯ ", codex = "› ", antigravity = "> " }
  for who, banner in pairs(banners) do
    check("认出新对话 " .. who, seek.fresh(page{ "", banner, "  ~/AI-Space" }, keys, who))
    check("提问还在不算 " .. who, not seek.fresh(page{ "", banner, "", marks[who] .. "继续" }, keys, who))
    check("没有开场标志不算 " .. who, not seek.fresh(page{ "", "  正在回答" }, keys, who))
    check("往回翻到开头不算 " .. who, not seek.fresh(page({ "", banner, "  ~/AI-Space" }, "Jump to bottom (click) ↓"), keys, who))
  end
  check("Pi 不看画面", not seek.fresh(page{ "", banners.claude }, keys, "pi"))
end

-- 这时按键该不该让给 agent
do
  local foot = "\n\n  Enter toggle · Ctrl+A all · Ctrl+X clear · Ctrl+P provider · %s reorder · Ctrl+S save · 3/40 enabled\n────\n~/AI-Space\n↑1k ↓2k  Opus 5.6\n"
  local sorting = "Model Configuration\n" .. foot:format("Alt+Up/Alt+Down")
  for _, name in ipairs{ "prev", "next" } do
    check("Pi 排模型顺序时让给它 " .. name, seek.claims(sorting, "pi", name))
    check("窄栏里折了行也认得 " .. name, seek.claims(foot:format("Alt+Up/Alt+Down"):gsub(" reorder", "\n  reorder"), "pi", name))
    check("别家不看这句 " .. name, not seek.claims(sorting, "codex", name) and not seek.claims(sorting, "claude", name))
    check("对话里谈到不算 " .. name, not seek.claims("用 alt+up/alt+down reorder 模型\nqueued message\n────\n>\n────\n~/AI-Space\n", "pi", name))
    check("读不到画面 " .. name, not seek.claims(nil, "pi", name))
  end
  local queued = " Follow-up: 再看看\n ↳ Alt+Up to edit all queued messages\n────\n\n────\n~/AI-Space\n↑1k\n"
  check("Pi 有排队的消息", seek.claims(queued, "pi", "prev") and not seek.claims(queued, "pi", "next"))
  check("Codex 有排队的消息", seek.claims("• Queued follow-up inputs\n  ↳ 继续\n    ⌥ + ↑ edit last queued message\n\n› \n", "codex", "prev"))
  check("翻上去的旧提示不算", not seek.claims(queued .. ("一行回答\n"):rep(20), "pi", "prev"))
end
do      -- Claude 的 /diff 面板：右侧一栏，列表放不下时两个键都归它；放得下、没开、或只是对话里提到就不归它
  local function panel(first, list)
    local out = { (" "):rep(90) .. first }
    for i = 1, 30 do out[i + 1] = ("  回答第 %d 行"):format(i) .. (" "):rep(75) .. (list[i] or "│") end
    out[#out + 1] = ("─"):rep(118) .. "\n❯ \n" .. ("─"):rep(118)
    return table.concat(out, "\n")
  end
  local shut, files = "│                         ✕ ", { "│60 files changed +60       ", "│file_1.txt              +1 " }
  for _, name in ipairs{ "prev", "next" } do
    local function claims(first, list) return seek.claims(panel(first, list), "claude", name) end
    check("列表下面还有 " .. name, claims(shut, { files[1], files[2], "│↓ 42 more below (opt+↓ to  ", "│scroll) · 10 not shown     " }))
    check("翻到底上面还有 " .. name, claims(shut, { files[1], "│↑ 42 more above            ", files[2] }))
    check("列表放得下 " .. name, not claims(shut, files))
    check("没开面板只是谈到 " .. name, not claims("", { "↓ 42 more below", "│↓ 42 more below (opt+↓ to  " }))
    local list = "  Completed\n%s\n❯ %s\n───\n  ⏵⏵ bypass permissions · %s"
    check("Claude 的会话列表 " .. name, seek.claims(list:format("───", "describe a task for a new session", "? for shortcuts"), "claude", name)
      and seek.claims(list:format("───", "abc", "enter to create · esc twice to clear · ctrl+f to find"), "claude", name)
      and seek.claims(list:format("───", "", "enter to open · space to reply · ctrl+x to remove"), "claude", name))
    check("平常的输入框 " .. name, not seek.claims(list:format("───", "继续", "(shift+tab to cycle) · ← for agents"), "claude", name))
  end
  check("只有会抢键的几家才读屏", seek.wary("claude") and seek.wary("codex") and seek.wary("pi") and not seek.wary("antigravity") and not seek.wary(nil))
end

print(("%d 项，失败 %d"):format(count, fails))
os.exit(fails == 0)

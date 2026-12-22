-- 测排行：lua tests/fold_test.lua
package.path = (arg[0]:match("^(.*)/tests/") or ".") .. "/?.lua;" .. package.path
local fold = require("fold")
local function measure(s)
  local n = 0
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + (#c >= 3 and c ~= "…" and 2 or 1) end
  return n
end
local fails, count = 0, 0
local function check(name, got, want)
  count = count + 1
  if got ~= want then fails = fails + 1; print("失败 " .. name .. "\n  得 " .. tostring(got) .. "\n  应 " .. tostring(want)) end
end
local function f(s, w, n) return table.concat(fold.fold(s, w, n or 2, measure), "|") end

check("一行放得下", f("现在呢", 10), "现在呢")
check("换行并成空格", f("第一行\n第二行", 20), "第一行 第二行")
check("逗号不落行首", f("有了图形窗格之后，意味着什么", 16), "有了图形窗格之|后，意味着什么")
check("短词不拆开", f("更新之后，codex和pi都退出", 18), "更新之后，codex和|pi都退出")
check("超出加省略号", f("一二三四五六七八九十甲乙丙", 10), "一二三四五|六七八九…")
check("一行时的省略号", f("一二三四五六七八", 10, 1), "一二三四…")
check("网址缩成域名", f("https://x.com/a/status/21?a=Bz&s=20 解释一下", 30), "x.com/… 解释一下")
check("网址紧跟中文", f("更新吧。https://x.com/a/1?s=20根据这个", 40), "更新吧。x.com/… 根据这个")
check("只有网址照原样", f("https://x.com/ab/1", 30), "https://x.com/ab/1")
check("省略号前不留标点", f("一二三，四五六七八九", 9, 1), "一二三…")
check("长词只好拆开", f("abcdefghijklmnopqrstuvwxyz", 10), "abcdefghij|klmnopqrs…")
for w = 4, 40 do
  for _, l in ipairs(fold.fold("帮我看看 rex-session-outline，“大纲”怎么改？https://a.b/c 好（不好）。继续", w, 2, measure)) do
    if measure(l) > w then check("宽 " .. w .. " 不超", l, "") end
  end
end
check("展开全文", table.concat(fold.full("一二三四五六七\n\n第二段，更多字", 10, measure), "|"), "一二三四五|六七|第二段，更|多字")
check("展开时网址完整", table.concat(fold.full("看 https://a.cn/b?c=1", 40, measure), "|"), "看 https://a.cn/b?c=1")
local function emoji(s) return s == "⬆️" and 2 or measure(s) == 2 and s ~= "⬆" and 2 or 1 end      -- 合在一起量才是两格
check("带变体符的表情", table.concat(fold.fold("⬆️⬆️⬆️⬆️", 6, 2, emoji), "|"), "⬆️⬆️⬆️|⬆️")
local spots, total = fold.stack{ { "a", "b" }, { "c" }, { "d", "e" } }
check("摆开", table.concat(spots, " ") .. "/" .. total, "0 3 5/7")
check("没有条目", select(2, fold.stack{}), 0)
check("末条后面也留一行", select(2, fold.stack({ { "a" }, { "b" } }, true)), 4)
check("第一条写全", fold.clock("2026-12-22 17:24", nil, 23), "2026-12-22 17:24")
check("同一天只写时刻", fold.clock("2026-12-22 17:29", "2026-12-22 17:24", 23), "17:29")
check("换了一天带日期", fold.clock("2026-12-23 09:10", "2026-12-22 17:24", 23), "12-23 09:10")
check("换了一年写全", fold.clock("2027-01-01 09:10", "2026-12-31 17:24", 23), "2027-01-01 09:10")
check("刚好放得下", fold.clock("2026-12-22 17:24", nil, 16), "2026-12-22 17:24")
check("放不下就省年份", fold.clock("2026-12-22 17:24", nil, 15), "12-22 17:24")
check("再窄只写时刻", fold.clock("2026-12-22 17:24", nil, 10), "17:24")
check("太窄就不写", fold.clock("2026-12-22 17:24", nil, 4), nil)
check("没有时间", fold.clock(nil, "2026-12-22 17:24", 23), nil)
local function sc(...) return table.concat({ fold.scroll(...) }, "/") end
check("放得下不滚", sc(nil, 5, 6, 20, 7), "0/0")
check("初次摆在中间", sc(nil, 50, 51, 10, 100), "46/90")
check("初次在末尾", sc(nil, 98, 99, 10, 100), "90/90")
check("看得见就不动", sc(40, 45, 46, 20, 100), "40/80")
check("快到下边才挪", sc(40, 58, 59, 20, 100), "43/80")
check("快到上边才挪", sc(40, 41, 42, 20, 100), "38/80")
check("变短后收回", sc(80, 28, 29, 20, 30), "10/10")
for room = 2, 12 do for top = 0, 40 do for first = 0, 48 do
  local t, most = fold.scroll(top, first, math.min(49, first + 1), room, 50)
  if t < 0 or t > most or first < t or first >= t + room then check(("看得见 %d %d %d"):format(room, top, first), t, "") end
end end end
print(("%d 项，失败 %d"):format(count, fails))
os.exit(fails == 0)

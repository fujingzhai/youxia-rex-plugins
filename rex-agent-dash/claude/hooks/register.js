// Claude Code 的底栏。画在输入框下面那一处，不设 statusLine 命令：设了命令，全屏时没内容也占着一行。
// 写什么由 footer.py 决定，这里只管画；另把额度和总金额交给 quota.py 存下。
let view = { show: false, sizes: [] }
let sid = null      // 正在跟着哪场对话
let turn = 0
let python = 'python3'

async function settings($) {
  const base = (await $.env.get('XDG_STATE_HOME')) || `${await $.env.get('HOME')}/.local/state`
  const text = await $.fs.read(`${base}/rex-agent-dash/settings.json`).catch(() => '')
  try { python = JSON.parse(text).python || python } catch {}
}

async function follow($, id) {
  id ??= await $.session.id()
  if (id === sid) return
  sid = id
  const mine = ++turn
  await settings($)
  let rest = ''
  try {
    const argv = [python, '-I', `${$.plugin.root}/../footer.py`, 'watch', 'claude', id, await $.session.cwd()]
    for await (const { stream, text } of $.process.spawn({ argv })) {
      if (mine !== turn) return      // 换了对话，由新的一份接着跟
      if (stream !== 'stdout') continue
      const lines = (rest + text).split('\n')
      rest = lines.pop()
      if (!lines.length) continue
      view = JSON.parse(lines[lines.length - 1])
      $.ui.invalidate('ui.render')
    }
  } catch {}
  if (mine === turn) view = { show: false, sizes: [] }
}

async function record($, usage) {
  const windows = {}
  for (const w of usage.rateLimits ?? []) {
    windows[w.kind] = { used_percentage: w.percentUsed, resets_at: w.resetsAt ? Date.parse(w.resetsAt) / 1000 : 0 }
  }
  const stdin = JSON.stringify({ session_id: await $.session.id(), rate_limits: windows, cost: { total_cost_usd: usage.cost?.usd } })
  await $.process.run([python, '-I', `${$.plugin.root}/../quota.py`, 'claude'], { stdin, timeoutMs: 5000 }).catch(() => {})
}

export function register(on) {
  on('classic.SessionStart', ($, e, next) => {      // /clear 或换到别的对话后，不等重画就跟上
    void follow($, e.session_id)
    return next(e)
  })
  on('session.measure', async ($, e, next) => {
    await settings($)
    void $.session.usage().then(usage => record($, usage))
    return next(e)
  })
  on('ui.render', { component: 'StatusLine' }, async ($, e, next) => {
    void follow($)
    const { columns, maxRows, text } = e.props
    if (text !== null) return next(view.show ? e : { ...e, props: { ...e.props, text: null } })      // 用户有自己的状态栏，只在大纲开着时收起
    const size = view.show && view.sizes.find(s => s.width <= columns - 2 && s.rows.length <= maxRows)
    if (!size) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    return Box({
      flexDirection: 'column',
      children: size.rows.map(row => Text({
        wrap: 'truncate',
        children: row.map(([text, color, bold]) => Text({ ...(color && { color }), ...(bold && { bold }), children: [text] })),
      })),
    })
  })
}

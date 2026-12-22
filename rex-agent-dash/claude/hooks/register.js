// Claude Code 的底栏。画在输入框下面那一处，不设 statusLine 命令：设了命令，全屏时没内容也占着一行。
// 写什么由 footer.py 决定，这里只管画；另把额度、总金额和正在用的模型交给 quota.py 存下。
let view = { show: false, sizes: [] }
let sid = null      // 正在跟着哪场对话
let turn = 0
let effort = null      // 思考档位只写在画面开头的抬头里
let told = ''
let queue = Promise.resolve()      // 一份一份地存，免得互相盖掉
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

function record($, usage) {
  return queue = queue.then(() => store($, usage)).catch(() => {})
}

async function store($, usage) {
  const windows = {}
  for (const w of usage.rateLimits ?? []) {
    windows[w.kind] = { used_percentage: w.percentUsed, resets_at: w.resetsAt ? Date.parse(w.resetsAt) / 1000 : 0 }
  }
  const stdin = JSON.stringify({
    session_id: await $.session.id(), rate_limits: windows, cost: { total_cost_usd: usage.cost?.usd },
    model: { id: await $.session.model() }, effort: { level: effort }, context_window: { context_window_size: usage.context?.window },
  })
  await $.process.run([python, '-I', `${$.plugin.root}/../quota.py`, 'claude'], { stdin, timeoutMs: 5000 }).catch(() => {})
}

// 第一次回复之前没有会话记录，模型和档位由这里报；中途换了也报
async function tell($) {
  const now = [await $.session.id(), await $.session.model(), effort].join(' ')
  if (now === told) return
  told = now
  await settings($)
  await record($, await $.session.usage())
}

export function register(on) {
  on('classic.SessionStart', ($, e, next) => {      // /clear 或换到别的对话后，不等重画就跟上
    void follow($, e.session_id)
    void tell($).catch(() => {})
    return next(e)
  })
  on('classic.PostModelSwitch', ($, e, next) => {
    void tell($).catch(() => {})
    return next(e)
  })
  on('ui.render', { component: 'Welcome' }, ($, e, next) => {
    if (e.props.isLive) {
      effort = / with (\w+) effort/.exec(e.props.model)?.[1] ?? null
      void tell($).catch(() => {})
    }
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

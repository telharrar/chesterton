import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On } from 'claude-code'

import { askPrompt } from './items'
import { parseRecords } from './cards'

const RECORDS = [
  { id: 'TODO-0012', kind: 'deferred', title: 'Export to PDF loses the footnotes of long documents', disposition: 'open', reason: 'The library drops them.', path: 'docs/registry/TODO-0012-x.md', open: true, created: '2026-11-27', affects: ['a.json', 'b.ts', 'c.ts', 'd.ts'] },
  { id: 'TODO-0019', kind: 'deferred', title: 'Choose how long deleted notes are kept', disposition: 'in-progress', reason: '', path: 'docs/registry/TODO-0019-x.md', open: true, created: '2026-11-01', affects: ['a.ts'] },
  { id: 'CONS-0027', kind: 'constant', title: 'AUTOSAVE_SECONDS: how often a draft is saved', disposition: 'unreviewed', reason: '', path: 'docs/registry/CONS-0027-x.md', open: true, created: '2026-12-20', affects: ['t.ts'] },
  { id: 'ADR-0001', kind: 'decision', title: 'Settled', disposition: 'accepted', reason: '', path: 'docs/adr/ADR-0001-x.md', open: false, created: '2026-12-24', affects: ['z.ts'] },
]
const NOTICE = 'reg query: 1 record file(s) could not be read and are left out; run reg lint:\n  docs/x.md: line 3\n'

type Answer = { exitCode: number; stdout: string; stderr: string }
const ok = (records: unknown[], stderr = ''): Answer => ({ exitCode: 0, stdout: JSON.stringify(records), stderr })

// What stands beneath the mod. `now` is read at each call, so a test changes an
// answer by assigning to it.
function beneath(on: On, over: { hasConfig?: boolean } = {}) {
  const now = {
    answer: ok(RECORDS), hasReg: true, draft: '', isFilled: true, placed: true,
    queries: 0, fills: [] as unknown[], toasts: [] as string[], opened: [] as unknown[], submitted: 0,
    commands: [] as unknown[], writes: [] as string[], closed: [] as string[],
  }
  const clock = mock.clock(on, { now: Date.UTC(2026, 11, 26, 12) })
  on('session.start', (_$, e) => ({ cwd: e.cwd }))
  on('session.cwd', () => ({ value: '/repo/reglib' }))
  on('command.register', (_$, e) => {
    now.commands.push({ name: e.name, immediate: e.immediate })
    return { value: { command: e.name } }
  })
  on('state.set', (_$, e, next) => { now.writes.push(e.key); return next(e) })
  on('tool.call', { tool: 'Bash' }, () => ({ result: { stdout: '', stderr: '', interrupted: false } }))
  on('fs.stat', (_$, e, next) => {
    if (e.path === '/repo/.git') return { value: { kind: 'dir', size: 0, mtimeMs: 0, isLink: false } }
    if (e.path === '/repo/.reg/config' && over.hasConfig !== false) {
      return { value: { kind: 'file', size: 1, mtimeMs: 0, isLink: false } }
    }
    return next(e)
  })
  // Only TODO-0012's file is there, under the root and not under the session's directory.
  on('fs.read', (_$, e, next) =>
    e.path === '/repo/docs/registry/TODO-0012-x.md'
      ? { value: '---\nid: TODO-0012\n---\n\nOnly documents over forty pages are hit.\n\nMore.\n' }
      : next(e))
  on('process.run', () => {
    if (!now.hasReg) throw new Error('spawn reg ENOENT')
    now.queries++
    return { value: { ...now.answer, isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('prompt.read', () => ({ value: { text: now.draft, cursor: now.draft.length } }))
  on('prompt.fill', (_$, e) => {
    now.fills.push({ text: e.text, mode: e.mode })
    return { isFilled: now.isFilled, text: '', cursor: 0 }
  })
  on('prompt.submit', (_$, e, next) => { now.submitted++; return next(e) })
  on('ui.toast', (_$, e) => { now.toasts.push(String(e.text)); return { value: undefined } })
  on('ui.close', (_$, e) => { now.closed.push(e.id); return { value: undefined } })
  on('ui.open', (_$, e) => {
    now.opened.push({ id: e.id, title: e.title })
    return { value: now.placed ? { isPlaced: true as const } : { isPlaced: false as const, reason: 'no room' } }
  })
  return { now, clock }
}

const start = ($: Engine) => $.session.start({ cwd: '/repo/reglib', surface: 'terminal', isInteractive: true })

const mountPane = ($: Engine, surface: 'terminal' | 'desktop' = 'terminal') =>
  $.ui.mount({
    plugin: 'reg-hover',
    surface,
    component: 'Pane',
    requestId: 'registry',
    props: {
      title: 'Registry: open items', isFocused: false, bodyColumns: 46, placement: 'dock',
      scroll: { offset: 0, bodyRows: 30 }, view: {},
    },
  })
type Pane = Awaited<ReturnType<typeof mountPane>>

const press = (ui: Pane, button: string) => ui.press({ key: button })
const buttons = async (ui: Pane, prefix: string) =>
  (await ui.findAll({ type: 'Button' })).filter(b => String(b.key).startsWith(prefix))
const keys = async (ui: Pane, prefix: string) => (await buttons(ui, prefix)).map(b => b.key)
const shows = async (ui: Pane, text: string | RegExp) => (await ui.find({ type: 'Text', text })) !== undefined

const SURFACES = ['terminal', 'desktop'] as const
const ALL_THREE = ['item-TODO-0019', 'item-CONS-0027', 'item-TODO-0012']

test('it lists the open records and counts them by type', async ($, on) => {
  const { clock } = beneath(on)
  await start($)
  await clock.settle()
  for (const surface of SURFACES) {
    const ui = await mountPane($, surface)
    expect(await keys(ui, 'item-')).toEqual(ALL_THREE)
    const filters = [...await buttons(ui, 'all'), ...await buttons(ui, 'kind-')]
    expect(filters.map(b => b.text)).toEqual(['All 3', 'Deferred 2', 'Constant 1'])
    expect(filters.map(b => b.props['variant'])).toEqual(['primary', 'secondary', 'secondary'])
    await ui.unmount()
  }
})

test('a type button filters, and All brings the rest back', async ($, on) => {
  const { clock } = beneath(on)
  await start($)
  await clock.settle()
  for (const surface of SURFACES) {
    const ui = await mountPane($, surface)
    await press(ui, 'kind-constant')
    expect(await keys(ui, 'item-')).toEqual(['item-CONS-0027'])
    expect((await ui.find({ key: 'kind-constant' }))?.props['variant']).toBe('primary')
    await press(ui, 'all')
    expect(await keys(ui, 'item-')).toEqual(ALL_THREE)
    await ui.unmount()
  }
})

// The three open records with an area each, or none for the ids left out.
const inAreas = (areas: Record<string, string>) =>
  ok(RECORDS.map(r => (areas[r.id] === undefined ? r : { ...r, area: areas[r.id] })))
const dropdown = async (ui: Pane) => {
  const found = await ui.find({ key: 'area' })
  if (found === undefined) return undefined
  const options = found.props['options'] as Array<{ value: string; label: string }>
  return { labels: options.map(o => o.label), shown: options.find(o => o.value === found.props['value'])?.label }
}
const pick = async (ui: Pane, label: string) => {
  const options = (await ui.find({ key: 'area' }))?.props['options'] as Array<{ value: string; label: string }>
  const option = options.find(o => o.label === label)
  if (option === undefined) throw new Error(`no option ${label} in ${options.map(o => o.label).join(', ')}`)
  await ui.select({ key: 'area', value: option.value })
}
const kinds = async (ui: Pane) => [...await buttons(ui, 'all'), ...await buttons(ui, 'kind-')].map(b => b.text)

test('a dropdown filters by area, and each filter counts within the other', async ($, on) => {
  const { now, clock } = beneath(on)
  now.answer = inAreas({ 'TODO-0012': 'licensing', 'CONS-0027': 'licensing' })
  await start($)
  await clock.settle()
  for (const surface of SURFACES) {
    const ui = await mountPane($, surface)
    expect(await dropdown(ui)).toEqual({ labels: ['All areas 3', 'Licensing 2', 'No area 1'], shown: 'All areas 3' })

    await pick(ui, 'Licensing 2')
    expect(await keys(ui, 'item-')).toEqual(['item-CONS-0027', 'item-TODO-0012'])
    expect(await kinds(ui)).toEqual(['All 2', 'Constant 1', 'Deferred 1'])
    await press(ui, 'kind-deferred')
    expect(await keys(ui, 'item-')).toEqual(['item-TODO-0012'])
    expect(await dropdown(ui)).toEqual({ labels: ['All areas 2', 'Licensing 1', 'No area 1'], shown: 'Licensing 1' })

    await pick(ui, 'No area 1')
    expect(await keys(ui, 'item-')).toEqual(['item-TODO-0019'])
    await pick(ui, 'All areas 2')
    expect(await keys(ui, 'item-')).toEqual(['item-TODO-0019', 'item-TODO-0012'])
    await press(ui, 'all')
    expect(await keys(ui, 'item-')).toEqual(ALL_THREE)
    await ui.unmount()
  }
})

test('without an area on any open record there is no dropdown', async ($, on) => {
  const { now, clock } = beneath(on)
  // A closed record's area is not one to filter open work by.
  now.answer = inAreas({ 'ADR-0001': 'licensing' })
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  expect(await keys(ui, 'item-')).toEqual(ALL_THREE)
  expect(await dropdown(ui)).toBe(undefined)
})

test('the dropdown stays when the type picked has no area on any item', async ($, on) => {
  const { now, clock } = beneath(on)
  now.answer = inAreas({ 'CONS-0027': 'licensing' })
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  await press(ui, 'kind-deferred')
  expect(await dropdown(ui)).toEqual({ labels: ['All areas 2', 'No area 2'], shown: 'All areas 2' })
})

test('filters that stop matching anything after a reload hide nothing', async ($, on) => {
  const { now, clock } = beneath(on)
  now.answer = inAreas({ 'TODO-0012': 'licensing', 'CONS-0027': 'licensing' })
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  await pick(ui, 'Licensing 2')
  await press(ui, 'kind-constant')
  expect(await keys(ui, 'item-')).toEqual(['item-CONS-0027'])
  // The constant moves to another area: both filters still name something open,
  // and together they name nothing.
  now.answer = inAreas({ 'TODO-0012': 'licensing', 'CONS-0027': 'product' })
  await start($)
  await clock.settle()
  expect(await keys(ui, 'item-')).toEqual(['item-CONS-0027'])
  expect((await dropdown(ui))?.shown).toBe('All areas 1')
})

test('a press keeps the filters that are shown, not one the reload dropped', async ($, on) => {
  const { now, clock } = beneath(on)
  now.answer = inAreas({ 'TODO-0012': 'licensing', 'CONS-0027': 'licensing' })
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  await pick(ui, 'Licensing 2')
  await press(ui, 'kind-constant')
  now.answer = inAreas({ 'TODO-0012': 'licensing', 'CONS-0027': 'product' })
  await start($)
  await clock.settle()
  expect((await dropdown(ui))?.shown).toBe('All areas 1')
  await press(ui, 'all')
  expect((await dropdown(ui))?.shown).toBe('All areas 3')
  expect(await keys(ui, 'item-')).toEqual(ALL_THREE)
})

test('an area written by hand never blanks the pane or splits in two', async ($, on) => {
  const { now, clock } = beneath(on)
  // lint reports `*` where the repository lists areas; elsewhere nothing does.
  now.answer = inAreas({ 'TODO-0012': '*', 'TODO-0019': 'product ', 'CONS-0027': 'product' })
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  expect(await keys(ui, 'item-')).toEqual(ALL_THREE)
  expect((await dropdown(ui))?.labels).toEqual(['All areas 3', 'Product 2', '* 1'])
  await pick(ui, '* 1')
  expect(await keys(ui, 'item-')).toEqual(['item-TODO-0012'])
})

test('an expanded item names its area', async ($, on) => {
  const { now, clock } = beneath(on)
  now.answer = inAreas({ 'TODO-0012': 'infrastructure-security' })
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  await press(ui, 'item-TODO-0012')
  expect(await shows(ui, 'open · 29 days old · Infrastructure security')).toBe(true)
})

test('an item expands to what it is about, one at a time', async ($, on) => {
  const { clock } = beneath(on)
  await start($)
  await clock.settle()
  for (const surface of SURFACES) {
    const ui = await mountPane($, surface)
    await press(ui, 'item-TODO-0012')
    for (const text of ['Export to PDF loses the footnotes of long documents', 'open · 29 days old',
      'The library drops them.', 'Only documents over forty pages are hit.', 'Files: a.json, b.ts, c.ts +1']) {
      expect(await shows(ui, text)).toBe(true)
    }
    expect(await keys(ui, 'ask-')).toEqual(['ask-TODO-0012'])
    // CONS-0027's file cannot be read: it expands without a paragraph.
    await press(ui, 'item-CONS-0027')
    expect(await keys(ui, 'ask-')).toEqual(['ask-CONS-0027'])
    expect(await shows(ui, 'unreviewed · 6 days old')).toBe(true)
    await press(ui, 'item-CONS-0027')
    expect(await keys(ui, 'ask-')).toEqual([])
    await ui.unmount()
  }
})

test('Ask Claude adds its question to the draft and sends nothing', async ($, on) => {
  const { now, clock } = beneath(on)
  await start($)
  await clock.settle()
  const question = askPrompt(parseRecords(JSON.stringify(RECORDS))['TODO-0012']!)
  const ui = await mountPane($)
  await press(ui, 'item-TODO-0012')
  await press(ui, 'ask-TODO-0012')
  now.draft = 'fix the'
  await press(ui, 'ask-TODO-0012')
  expect(now.fills).toEqual([
    { text: question, mode: 'append' },
    { text: `\n\n${question}`, mode: 'append' },
  ])
  expect(now.submitted).toBe(0)
  expect(now.toasts).toEqual([])
  now.isFilled = false
  await press(ui, 'ask-TODO-0012')
  expect(now.toasts).toEqual(['Could not add the question to the prompt box.'])
})

test('closing the last item of the filtered type shows the others', async ($, on) => {
  const { now, clock } = beneath(on)
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  await press(ui, 'kind-constant')
  now.answer = ok(RECORDS.map(r => (r.id === 'CONS-0027' ? { ...r, disposition: 'accepted', open: false } : r)))
  await $.tool.call({ tool: 'Bash', command: 'reg set CONS-0027 --disposition accepted' })
  await clock.settle()
  expect(await keys(ui, 'item-')).toEqual(['item-TODO-0019', 'item-TODO-0012'])
  expect((await ui.find({ key: 'all' }))?.props['variant']).toBe('primary')
})

test('a reload that fails says so and keeps no stale item', async ($, on) => {
  const { now, clock } = beneath(on)
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  expect(await keys(ui, 'item-')).toEqual(ALL_THREE)
  now.answer = { exitCode: 2, stdout: '', stderr: 'reg: error: boom\n' }
  await $.tool.call({ tool: 'Bash', command: 'reg set TODO-0012 --owner x' })
  await clock.settle()
  expect(await shows(ui, 'Could not read the registry: reg: error: boom')).toBe(true)
  expect(await keys(ui, 'item-')).toEqual([])
  expect(await keys(ui, 'all')).toEqual([])
})

test('an empty pane says why', async ($, on) => {
  const { now, clock } = beneath(on)
  const said = async (answer: Answer) => {
    now.answer = answer
    await start($)
    await clock.settle()
    const ui = await mountPane($)
    const texts = (await ui.findAll({ type: 'Text' })).map(t => t.text)
    await ui.unmount()
    return texts
  }
  expect(await said(ok([], NOTICE))).toEqual(['1 record could not be read; run reg lint'])
  expect(await said(ok([]))).toEqual(['Nothing open.'])
  expect(await said({ exitCode: 0, stdout: 'not json', stderr: '' }))
    .toEqual(['Could not read the registry: reg query printed no JSON'])
  expect(await said({ exitCode: 3, stdout: '', stderr: '' })).toEqual(['Could not read the registry: reg exited 3'])
})

test('a record reg returns but the pane cannot place is counted, never dropped', async ($, on) => {
  const { now, clock } = beneath(on)
  const open = { ...RECORDS[0] }
  const said = async (records: unknown[]) => {
    now.answer = ok(records)
    await start($)
    await clock.settle()
    const ui = await mountPane($)
    const seen = [await shows(ui, '1 record could not be read; run reg lint'), await shows(ui, 'Nothing open.'), await keys(ui, 'item-')]
    await ui.unmount()
    return seen
  }
  // Two branches that each took the next number, merged: reg returns both.
  expect(await said([open, { ...open, open: false }])).toEqual([true, false, []])
  expect(await said([open, open])).toEqual([true, false, ['item-TODO-0012']])
  expect(await said([{ ...open, id: '' }])).toEqual([true, false, []])
})

test('no moment of a reload reads as nothing open', async ($, on) => {
  const { now, clock } = beneath(on)
  const order = async () => {
    now.writes = []
    await start($)
    await clock.settle()
    return now.writes.filter(k => k === 'load' || k === 'records')
  }
  // A pane redraws between two writes: a good load says so once its records
  // are there, a failed one before the old records go.
  expect(await order()).toEqual(['records', 'load'])
  now.answer = { exitCode: 2, stdout: '', stderr: 'boom' }
  expect(await order()).toEqual(['load', 'records'])
})

test('the list scrolls under the filters', async ($, on) => {
  const { now, clock } = beneath(on)
  now.answer = inAreas({ 'TODO-0012': 'licensing' })
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  const scrolling = (await ui.findAll({ type: 'Box' })).filter(b => b.props['overflowY'] === 'scroll')
  expect(scrolling).toHaveLength(1)
  expect(scrolling[0]?.text).toMatch(/TODO-0012/)
  expect(scrolling[0]?.text.includes('All 3')).toBe(false)
  expect(scrolling[0]?.text.includes('All areas')).toBe(false)
})

test('a repository without a registry is not one with nothing open', async ($, on) => {
  const { now, clock } = beneath(on, { hasConfig: false })
  now.answer = ok([])
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  expect(await shows(ui, 'No registry in this repository.')).toBe(true)
})

test('no reg on PATH is said', async ($, on) => {
  const { now, clock } = beneath(on)
  now.hasReg = false
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  expect(await shows(ui, /^Could not read the registry: ./)).toBe(true)
})

test('/registry reads the records again and opens the pane', async ($, on) => {
  const { now, clock } = beneath(on)
  await start($)
  await clock.settle()
  // At once, not when the running turn ends: a long turn is when one looks.
  expect(now.commands).toEqual([{ name: 'registry', immediate: true }])
  const before = now.queries
  const run = async () => {
    const ran = await $.command.run({
      command: 'registry', args: '', origin: { kind: 'composer' }, presentation: { isFullscreen: true, columns: 160 },
    })
    // The reload the command starts in the background.
    await clock.settle()
    return ran
  }
  expect(await run()).toMatchObject({ text: 'Open items pane opened.' })
  expect(now.queries).toBe(before + 1)
  expect(now.opened).toEqual([{ id: 'registry', title: 'Registry: open items' }])
  now.placed = false
  expect(await run()).toMatchObject({ text: 'Could not show the pane: no room' })
})

test('a Close button is at hand, with items, without any, and after a failed load', async ($, on) => {
  const { now, clock } = beneath(on)
  const answers = [ok(RECORDS), ok([]), { exitCode: 2, stdout: '', stderr: 'boom' }]
  for (const answer of answers) {
    now.answer = answer
    now.closed = []
    await start($)
    await clock.settle()
    for (const surface of SURFACES) {
      const ui = await mountPane($, surface)
      // Not in the part that scrolls, or it would leave with the first items.
      // Only the terminal has such a part; the desktop app scrolls the whole pane.
      const scrolling = (await ui.findAll({ type: 'Box' })).filter(b => b.props['overflowY'] === 'scroll')
      expect(scrolling.map(b => b.text.includes('Close'))).toEqual(surface === 'terminal' ? [false] : [])
      await press(ui, 'close')
      await ui.unmount()
    }
    expect(now.closed).toEqual(['registry', 'registry'])
  }
})

test('250 open records are all listed, each on one row', async ($, on) => {
  const { now, clock } = beneath(on)
  now.answer = ok(Array.from({ length: 250 }, (_, i) => ({
    ...RECORDS[0], id: `TODO-${1000 + i}`, title: 'A title that is a good deal longer than the pane is wide',
  })))
  await start($)
  await clock.settle()
  const ui = await mountPane($)
  const rows = await buttons(ui, 'item-')
  expect(rows).toHaveLength(250)
  expect(rows.filter(r => r.text.length > 46)).toEqual([])
})

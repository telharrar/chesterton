import { describe, expect, mock, test } from 'claude-code/testing'

import { findIds, firstLine, firstParagraph, isRecordFile, mayWriteRecords, parseRecords, unreadableCount, wrap } from './cards'

const RECORDS = JSON.stringify([
  { id: 'ADR-0471', kind: 'decision', title: 'Nothing here pins or copies reg', disposition: 'accepted', reason: '', path: 'docs/adr/ADR-0471-x.md' },
  { id: 'TODO-0520', kind: 'deferred', title: 'GB10 services bind loopback with no key', disposition: 'open', reason: 'The owner decides.', path: 'docs/registry/TODO-0520-x.md' },
])

const FILE = `---
id: ADR-0471
title: x
---

setup_reg.sh installs the newest tag
from a temporary clone.

Second paragraph.
`

describe('cards', () => {
  test('only IDs the registry knows, once each', () => {
    const records = parseRecords(RECORDS)
    expect(findIds('ADR-0471, TODO-0520, ADR-0471 and ADR-9999', records)).toEqual(['ADR-0471', 'TODO-0520'])
  })

  test('a record body summarises as its first paragraph', () => {
    expect(firstParagraph(FILE)).toBe('setup_reg.sh installs the newest tag from a temporary clone.')
  })

  test('a body opening with a heading summarises as the paragraph under it', () => {
    expect(firstParagraph('---\nid: ADR-0272\n---\n\n## Context\n\nIds are a counter.\n')).toBe('Ids are a counter.')
  })

  test('IDs past 9999 and any prefix the registry knows', () => {
    const records = parseRecords(JSON.stringify([
      { id: 'ADR-10000', kind: 'decision', title: 't', disposition: 'accepted', reason: '', path: 'p' },
      { id: 'RISK-0001', kind: 'risk', title: 't', disposition: 'open', reason: '', path: 'p' },
    ]))
    expect(findIds('ADR-10000 and RISK-0001', records)).toEqual(['ADR-10000', 'RISK-0001'])
  })

  test('commands and files that may change records', () => {
    for (const c of ['reg set ADR-0516 --title x', 'python3 reg.py set ADR-0516', './reg.py new --kind decision', 'reg compact', 'reg retire TODO-0001', 'git pull --rebase', 'git checkout main']) {
      expect(mayWriteRecords(c)).toBe(true)
    }
    for (const c of ['reg query --json', 'reg lint', 'git status', 'git log --oneline']) {
      expect(mayWriteRecords(c)).toBe(false)
    }
    expect(isRecordFile('/repo/docs/adr/ADR-0516-reg-setup.md')).toBe(true)
    expect(isRecordFile('docs/registry/TODO-10000-x.md')).toBe(true)
    expect(isRecordFile('/repo/reglib/setup.py')).toBe(false)
    expect(isRecordFile('/repo/docs/adr/README.md')).toBe(false)
  })

  test('what the pane needs is parsed, and absent fields are empty', () => {
    const records = parseRecords(JSON.stringify([
      { id: 'TODO-0001', open: true, created: '2026-12-01', affects: ['a.ts', 'b.ts'] },
      { id: 'TODO-0002' },
    ]))
    expect(records['TODO-0001']).toMatchObject({ open: true, created: '2026-12-01', affects: ['a.ts', 'b.ts'] })
    expect(records['TODO-0002']).toMatchObject({ open: false, created: '', affects: [] })
  })

  test('the count of unreadable records is read off the notice on stderr', () => {
    const notice = 'reg query: 3 record file(s) could not be read and are left out; run reg lint:\n  a: b\n'
    expect(unreadableCount(notice)).toBe(3)
    expect(unreadableCount(`some warning\n${notice}`)).toBe(3)
    expect(unreadableCount('')).toBe(0)
    expect(unreadableCount('reg query: showing 2 of 9 (--limit)')).toBe(0)
  })

  test('firstLine skips blank lines', () => {
    expect(firstLine('\n  reg: error: boom  \nmore')).toBe('reg: error: boom')
    expect(firstLine('')).toBe('')
  })

  test('wrap cuts to the line budget with an ellipsis', () => {
    expect(wrap('aaa bbb ccc ddd', 7, 2)).toEqual(['aaa bbb', 'ccc ddd'])
    expect(wrap('aaa bbb ccc ddd eee', 7, 2)).toEqual(['aaa bbb', 'ccc dd…'])
  })
})

test('a reply naming records gets hoverable chips under the engine drawing', async ($, on) => {
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  // Started in a subdirectory: record paths are relative to the root above it.
  on('session.cwd', () => ({ value: '/repo/reglib' }))
  on('fs.stat', (_$, e, next) =>
    e.path === '/repo/.git' ? { value: { kind: 'dir', size: 0, mtimeMs: 0, isLink: false } } : next(e))
  on('process.run', () => ({
    value: { exitCode: 0, stdout: RECORDS, stderr: '', isStdoutTruncated: false, isStderrTruncated: false },
  }))
  on('fs.read', (_$, e, next) => (e.path === '/repo/docs/adr/ADR-0471-x.md' ? { value: FILE } : next(e)))
  on('ui.render', { component: 'AssistantMessage' }, ($, e) => {
    const { Text } = $.ui.resolve(e)
    return Text({ children: 'engine drawing' })
  })

  await $.session.start({ cwd: '/repo/reglib', surface: 'terminal', isInteractive: true })

  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({
      plugin: 'reg-hover',
      surface,
      component: 'AssistantMessage',
      props: { text: 'Per ADR-0471 and TODO-0520 (not ADR-9999).', isFirstOfReply: true },
      viewport: { columns: 100, rows: 40 },
    })
    expect(await ui.find({ type: 'Text', text: 'engine drawing' })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: 'ADR-0471' })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: 'TODO-0520' })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: 'ADR-9999' })).toBeUndefined()
    // A 100-column viewport makes a 64-cell card: 62 cells inside its border,
    // every one written, or the transcript beneath shows through.
    const summary = await ui.find({ type: 'Text', text: /The owner decides/ })
    expect(summary?.text).toBe(` ${'The owner decides.'.padEnd(60)} `)
    expect(await ui.find({ type: 'Text', text: /setup_reg\.sh installs/ })).toBeDefined()
    await ui.unmount()
  }

  const plain = await $.ui.mount({
    plugin: 'reg-hover',
    surface: 'terminal',
    component: 'AssistantMessage',
    props: { text: 'No records here.', isFirstOfReply: true },
  })
  expect(await plain.drawn()).toMatchObject({ type: 'Text', children: ['engine drawing'] })
})

test('a record write reloads the cards, and a directory with no registry clears them', async ($, on) => {
  const clock = mock.clock(on)
  const answers = [
    { exitCode: 0, stdout: RECORDS },
    { exitCode: 0, stdout: RECORDS.replace('Nothing here pins or copies reg', 'Retitled through reg.py') },
    { exitCode: 2, stdout: '' },
  ]
  let runs = 0
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.cwd', () => ({ value: '/repo' }))
  on('process.run', () => ({
    value: { ...answers[Math.min(runs++, answers.length - 1)], stderr: '', isStdoutTruncated: false, isStderrTruncated: false },
  }))
  on('tool.call', { tool: 'Bash' }, () => ({ result: { stdout: '', stderr: '', interrupted: false } }))
  on('ui.render', { component: 'AssistantMessage' }, ($, e) => $.ui.resolve(e).Text({ children: 'engine drawing' }))
  const chip = async (text: string | RegExp) => {
    const ui = await $.ui.mount({
      plugin: 'reg-hover',
      surface: 'terminal',
      component: 'AssistantMessage',
      props: { text: 'Per ADR-0471.', isFirstOfReply: true },
      viewport: { columns: 100, rows: 40 },
    })
    const found = await ui.find({ type: 'Text', text })
    await ui.unmount()
    return found
  }

  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true })
  await clock.settle()
  expect(await chip(/Nothing here pins/)).toBeDefined()

  await $.tool.call({ tool: 'Bash', command: 'python3 reg.py set ADR-0471 --title x' })
  await clock.settle()
  expect(await chip(/Retitled through reg\.py/)).toBeDefined()

  await $.session.start({ cwd: '/elsewhere', surface: 'terminal', isInteractive: true })
  await clock.settle()
  expect(await chip('ADR-0471')).toBeUndefined()
})

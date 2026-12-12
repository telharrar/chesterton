import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { RegRecord } from '../types'
import { findIds, firstParagraph, isRecordFile, kindColor, mayWriteRecords, parseRecords, wrap } from './cards'

const records = atom({ plugin: 'reg-hover', key: 'records' } as const, {})
const root = atom({ plugin: 'reg-hover', key: 'root' } as const, null)

const CARD_MAX_W = 64
const SUMMARY_LINES = 5

// Record bodies, read once per load; a missing file caches as ''.
const bodies = new Map<string, string>()
// Only the newest load writes, so a slow one cannot land over a later one.
let loads = 0

// The directory reg resolves from `cwd` (store.find_repo_root): the nearest
// `.reg/config` or `.git` walking up. `reg query --json` paths are relative
// to it, not to the session's directory.
async function findRoot($: EngineInterface, cwd: string): Promise<string> {
  let dir = cwd.replace(/\/+$/, '') || '/'
  for (;;) {
    const config = await $.fs.stat(`${dir}/.reg/config`).catch(() => undefined)
    if (config?.kind === 'file') return dir
    if (await $.fs.stat(`${dir}/.git`).then(() => true, () => false)) return dir
    const parent = dir.slice(0, dir.lastIndexOf('/')) || '/'
    if (parent === dir) return cwd
    dir = parent
  }
}

async function loadRecords($: EngineInterface) {
  const load = ++loads
  let parsed: Record<string, RegRecord> = {}
  let base: string | null = null
  try {
    const cwd = await $.session.cwd()
    const q = await $.process.run(['reg', 'query', '--json'], { cwd, timeoutMs: 15_000 })
    if (q.exitCode === 0) {
      parsed = parseRecords(q.stdout)
      base = await findRoot($, cwd)
    }
  } catch {
    // No reg on PATH: the mod stays inert.
  }
  // Not a registry, or no reg: nothing from an earlier directory stays.
  if (load !== loads) return
  await update($, records, () => parsed)
  await update($, root, () => base)
  bodies.clear()
}

async function summaryOf($: EngineInterface, base: string, id: string, path: string, reason: string) {
  if (reason !== '') return reason
  let body = bodies.get(id)
  if (body === undefined) {
    try {
      body = firstParagraph(await $.fs.read(`${base}/${path}`))
    } catch {
      body = ''
    }
    bodies.set(id, body)
  }
  return body
}

export const register: Register = on => {
  // Loaded in the background: a session never waits on reg to start.
  on('session.start', async ($, e, next) => {
    void loadRecords($)
    return next(e)
  })

  // Records changed through the CLI, git, or an edit of a record file: pick
  // up the new titles and bodies, after the call has returned.
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const ran = await next(e)
    if (mayWriteRecords(e.command)) void loadRecords($)
    return ran
  })
  on('tool.call', { tool: 'Edit' }, async ($, e, next) => {
    const ran = await next(e)
    if (isRecordFile(e.file_path)) void loadRecords($)
    return ran
  })
  on('tool.call', { tool: 'Write' }, async ($, e, next) => {
    const ran = await next(e)
    if (isRecordFile(e.file_path)) void loadRecords($)
    return ran
  })

  on('ui.render', { component: 'AssistantMessage' }, async ($, e, next) => {
    const drawn = await next(e)
    if (e.surface !== 'terminal' && e.surface !== 'desktop') return drawn
    const known = await read($, records)
    const ids = findIds(e.props.text, known)
    if (ids.length === 0) return drawn
    const base = (await read($, root)) ?? ''

    const { Box, Text } = $.ui.resolve(e)
    const columns = e.viewport?.columns ?? 100
    const cardW = Math.min(CARD_MAX_W, columns - 4)
    const innerW = cardW - 4

    // Chips that fit on one row; the rest are counted.
    const PREFIX = 4
    let x = PREFIX
    const shown: Array<{ id: string; x: number }> = []
    for (const id of ids) {
      if (x + id.length + 1 > columns - 6) break
      shown.push({ id, x })
      x += id.length + 1
    }
    const hidden = ids.length - shown.length

    const chips = []
    for (const { id, x: chipX } of shown) {
      const r = known[id]
      if (r === undefined) continue
      const color = kindColor(r.kind)
      const header = `${r.id} · ${r.kind} · ${r.disposition}`
      const title = wrap(r.title, innerW, 3)
      const summary = wrap(await summaryOf($, base, r.id, r.path, r.reason), innerW, SUMMARY_LINES)
      // The card paints over the transcript, and a cell no Text writes keeps
      // whatever was there: so every row is spaces edge to edge, its one-cell
      // margins included (a Box's padding is never painted).
      const row = (s: string) => ` ${s.slice(0, innerW).padEnd(innerW)} `
      const height = 2 + 1 + title.length + (summary.length > 0 ? 1 + summary.length : 0)
      // Shift left so the card stays inside the transcript column.
      const left = Math.min(0, columns - 2 - (chipX + cardW))

      chips.push(
        <Box key={`reg-${id}`} marginRight={1}>
          <Text color={color} bold={r.disposition === 'open'} underline hover={{ inverse: true }}>
            {id}
          </Text>
          <Box
            position="absolute"
            top={-height}
            left={left}
            width={cardW}
            height={height}
            display="none"
            hover={{ display: 'flex' }}
            flexDirection="column"
            borderStyle="round"
            borderColor={color}
          >
            <Text color={color} bold wrap="truncate-end">{row(header)}</Text>
            {title.map((line, i) => <Text key={`t${i}`} bold wrap="truncate-end">{row(line)}</Text>)}
            {summary.length > 0 && <Text>{row('')}</Text>}
            {summary.map((line, i) => <Text key={`s${i}`} dimColor wrap="truncate-end">{row(line)}</Text>)}
          </Box>
        </Box>,
      )
    }

    return (
      <Box flexDirection="column">
        {drawn}
        <Box flexDirection="row" marginLeft={2}>
          <Text dimColor>⎿ </Text>
          {chips}
          {hidden > 0 && <Text dimColor>+{hidden}</Text>}
        </Box>
      </Box>
    )
  })
}

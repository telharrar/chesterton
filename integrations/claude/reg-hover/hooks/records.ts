import { atom, update } from 'claude-code'
import type { EngineInterface } from 'claude-code'

import type { RegLoad, RegRecord } from '../types'
import { firstLine, firstParagraph, placeRecords, unreadableCount } from './cards'

// Every file that reads one of these declares it again, with the same key,
// initial value and shape: the engine accepts only an atom made in the file
// that uses it.
const records = atom({ plugin: 'reg-hover', key: 'records' } as const, {}, { shape: 'records-3' })
const loaded = atom({ plugin: 'reg-hover', key: 'load' } as const, { state: 'loading' }, { shape: 'load-1' })
const root = atom({ plugin: 'reg-hover', key: 'root' } as const, null)

// Record bodies, read once per load; a missing file caches as ''.
const bodies = new Map<string, string>()
// Only the newest load writes, so a slow one cannot land over a later one.
let loads = 0

// The directory reg resolves from `cwd` (store.find_repo_root): the nearest
// `.reg/config` or `.git` walking up. `reg query --json` paths are relative
// to it, not to the session's directory.
async function findRoot($: EngineInterface, cwd: string): Promise<{ dir: string; hasConfig: boolean }> {
  let dir = cwd.replace(/\/+$/, '') || '/'
  for (;;) {
    const config = await $.fs.stat(`${dir}/.reg/config`).catch(() => undefined)
    if (config?.kind === 'file') return { dir, hasConfig: true }
    if (await $.fs.stat(`${dir}/.git`).then(() => true, () => false)) return { dir, hasConfig: false }
    const parent = dir.slice(0, dir.lastIndexOf('/')) || '/'
    if (parent === dir) return { dir: cwd, hasConfig: false }
    dir = parent
  }
}

type Loaded = { load: RegLoad; records: Record<string, RegRecord>; root: string | null }

const failed = (error: string): Loaded => ({ load: { state: 'failed', error }, records: {}, root: null })

async function readRegistry($: EngineInterface): Promise<Loaded> {
  try {
    const cwd = await $.session.cwd()
    const q = await $.process.run(['reg', 'query', '--json'], { cwd, timeoutMs: 15_000 })
    if (q.exitCode !== 0) return failed(firstLine(q.stderr) || `reg exited ${q.exitCode}`)
    let placed: ReturnType<typeof placeRecords>
    try {
      placed = placeRecords(JSON.parse(q.stdout))
    } catch {
      return failed('reg query printed no JSON')
    }
    const { dir, hasConfig } = await findRoot($, cwd)
    // Counted together: `reg lint` names a record that did not parse and one
    // whose id is missing or taken alike.
    const unreadable = unreadableCount(q.stderr) + placed.unplaced
    return { load: { state: 'ready', unreadable, hasConfig }, records: placed.records, root: dir }
  } catch (e) {
    // No reg on PATH, or it timed out: the cards stay inert, the pane says so.
    return failed(firstLine(e instanceof Error ? e.message : String(e)) || 'reg could not be run')
  }
}

/** Loads the records, and with them how the load went. Never rejects for what reg did. */
export async function loadRecords($: EngineInterface): Promise<void> {
  const load = ++loads
  const next = await readRegistry($)
  // Not a registry, or no reg: nothing from an earlier directory stays.
  if (load !== loads) return
  // Each write redraws an open pane. Bodies go first, or a redraw reads the old
  // ones; and a failure is said before the records go, or the pane reads
  // "Nothing open." for as long as it takes to write the next value.
  bodies.clear()
  if (next.load.state === 'failed') await update($, loaded, () => next.load)
  await update($, root, () => next.root)
  await update($, records, () => next.records)
  if (next.load.state !== 'failed') await update($, loaded, () => next.load)
}

/** The first paragraph of a record's body; '' when its file cannot be read. */
export async function bodyOf($: EngineInterface, base: string, id: string, path: string): Promise<string> {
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

/** What a card says under the title: the record's reason, else its body's first paragraph. */
export async function summaryOf(
  $: EngineInterface, base: string, id: string, path: string, reason: string,
): Promise<string> {
  return reason !== '' ? reason : bodyOf($, base, id, path)
}

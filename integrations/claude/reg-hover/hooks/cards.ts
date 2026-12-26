import type { RegRecord } from '../types'

// reg's id grammar (ID_PREFIX and ID_NUMBER in reglib/record.py): any prefix,
// and numbers past 9999. findIds keeps only the records the registry knows.
export const ID_PATTERN = /\b[A-Z]{3,4}-\d{1,6}\b/g
const RECORD_FILE = /(?:^|[\\/])[A-Z]{3,4}-\d{1,6}(?:-[^\\/]*)?\.md$/
// reg's writing verbs however reg is run (`reg`, `python3 reg.py`, `./reg.py`),
// and git commands that move the work tree.
const RECORD_WRITE =
  /\breg(?:\.py)?\s+(?:new|set|supersede|renumber|reanchor|import|compact|retire)\b|\bgit\s+(?:pull|checkout|switch|merge|rebase|reset|restore|stash|cherry-pick|revert|am)\b/

/** Whether a Bash command may have added, changed or removed records. */
export function mayWriteRecords(command: string): boolean {
  return RECORD_WRITE.test(command)
}

/** Whether `path` names a record file (`ADR-0102-....md`), by its filename. */
export function isRecordFile(path: string): boolean {
  return RECORD_FILE.test(path)
}

/** Registry IDs in `text` that the registry knows, first mention first. */
export function findIds(text: string, records: Record<string, RegRecord>): string[] {
  const seen = new Set<string>()
  for (const m of text.matchAll(ID_PATTERN)) {
    if (records[m[0]] !== undefined) seen.add(m[0])
  }
  return [...seen]
}

/** `reg query --json` reduced to what a card and the pane show. */
export function parseRecords(json: string): Record<string, RegRecord> {
  return placeRecords(JSON.parse(json)).records
}

/** The rows of `reg query --json` by id, and how many had none or one already
 * taken: two branches that each took the next number leave two such files. */
export function placeRecords(rows: Array<Record<string, unknown>>): { records: Record<string, RegRecord>; unplaced: number } {
  const out: Record<string, RegRecord> = {}
  for (const r of rows) {
    const s = (k: string) => (typeof r[k] === 'string' ? (r[k] as string) : '')
    if (s('id') === '') continue
    out[s('id')] = {
      id: s('id'),
      kind: s('kind'),
      title: s('title'),
      disposition: s('disposition'),
      reason: s('reason'),
      path: s('path'),
      open: r['open'] === true,
      created: s('created'),
      affects: Array.isArray(r['affects']) ? r['affects'].filter(a => typeof a === 'string') : [],
      area: s('area').trim(),
    }
  }
  return { records: out, unplaced: rows.length - Object.keys(out).length }
}

/** How many record files reg said it could not read (`_note_unreadable` in reg.py). */
export function unreadableCount(stderr: string): number {
  return Number(/^reg query: (\d+) record file\(s\) could not be read/m.exec(stderr)?.[1] ?? 0)
}

/** The first line of `text` that is not blank, trimmed; '' when there is none. */
export function firstLine(text: string): string {
  return text.split('\n').map(l => l.trim()).find(l => l !== '') ?? ''
}

/** The first paragraph of a record file's body, after its front matter and
 * past any heading: a body may open with `## Context`. */
export function firstParagraph(file: string): string {
  const body = file.replace(/^---\n[\s\S]*?\n---\n/, '')
  for (const block of body.trim().split(/\n\s*\n/)) {
    const para = block.replace(/^#+\s.*$/gm, '').replace(/\s+/g, ' ').trim()
    if (para !== '') return para
  }
  return ''
}

/** Greedy word wrap to `width`, at most `maxLines` lines, the last one ellipsised when cut. */
export function wrap(text: string, width: number, maxLines: number): string[] {
  const lines: string[] = []
  let line = ''
  for (const word of text.split(/\s+/).filter(w => w !== '')) {
    const w = word.length > width ? `${word.slice(0, width - 1)}…` : word
    if (line === '') line = w
    else if (line.length + 1 + w.length <= width) line += ` ${w}`
    else {
      lines.push(line)
      line = w
    }
  }
  if (line !== '') lines.push(line)
  if (lines.length > maxLines) {
    const kept = lines.slice(0, maxLines)
    const last = kept[maxLines - 1] ?? ''
    kept[maxLines - 1] = `${last.slice(0, Math.max(0, width - 1))}…`
    return kept
  }
  return lines
}

export function kindColor(kind: string): string {
  switch (kind) {
    case 'decision':
      return 'blue'
    case 'deferred':
      return 'yellow'
    case 'fallback':
      return 'magenta'
    case 'assumption':
      return 'cyan'
    default:
      return 'green'
  }
}

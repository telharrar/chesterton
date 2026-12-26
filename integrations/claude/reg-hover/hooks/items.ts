import type { RegLoad, RegRecord } from '../types'

// What the open-items pane lists and says, without drawing any of it.

const DAY_MS = 86_400_000
const FILES_SHOWN = 3

/** `YYYY-MM-DD` as milliseconds, or undefined for anything else. */
function dateMs(created: string): number | undefined {
  const ms = /^\d{4}-\d{2}-\d{2}$/.test(created) ? Date.parse(created) : NaN
  return Number.isNaN(ms) ? undefined : ms
}

const numberOf = (r: RegRecord) => Number(r.id.split('-')[1])

/** The records reg calls open: in progress first, then newest, undated ones last. */
export function openItems(records: Record<string, RegRecord>): RegRecord[] {
  const waiting = (r: RegRecord) => (r.disposition === 'in-progress' ? 0 : 1)
  return Object.values(records)
    .filter(r => r.open)
    .sort((a, b) =>
      waiting(a) - waiting(b)
      || (dateMs(b.created) ?? -Infinity) - (dateMs(a.created) ?? -Infinity)
      || numberOf(b) - numberOf(a))
}

/** How many items each kind has, most first; a kind with none is absent. */
export function kindCounts(items: RegRecord[]): Array<{ kind: string; count: number }> {
  const counts = new Map<string, number>()
  for (const r of items) counts.set(r.kind, (counts.get(r.kind) ?? 0) + 1)
  return [...counts]
    .map(([kind, count]) => ({ kind, count }))
    .sort((a, b) => b.count - a.count || (a.kind < b.kind ? -1 : 1))
}

/** The kind to filter by: `wanted` while an item has it, else null for all of them. */
export function activeKind(wanted: string | null, items: RegRecord[]): string | null {
  return items.some(r => r.kind === wanted) ? wanted : null
}

export function kindLabel(kind: string): string {
  return kind.charAt(0).toUpperCase() + kind.slice(1)
}

/** How old a record is in whole days; '' when it has no readable date. */
export function ageText(created: string, nowMs: number): string {
  const ms = dateMs(created)
  if (ms === undefined) return ''
  const days = Math.floor((nowMs - ms) / DAY_MS)
  if (days <= 0) return 'today'
  return days === 1 ? '1 day old' : `${days} days old`
}

/** The first files a record governs, and how many more there are. */
export function filesText(affects: string[]): string {
  const more = affects.length - FILES_SHOWN
  return affects.slice(0, FILES_SHOWN).join(', ') + (more > 0 ? ` +${more}` : '')
}

export function askPrompt(r: RegRecord): string {
  return `Explain ${r.id} ("${r.title}"): why it is open, what closing it would take, ` +
    'and whether it is worth doing now.'
}

export function unreadableLine(load: RegLoad): string | null {
  if (load.state !== 'ready' || load.unreadable === 0) return null
  return `${load.unreadable} ${load.unreadable === 1 ? 'record' : 'records'} could not be read; run reg lint`
}

/** What stands in place of the list, or null where the list (or the unreadable line) says enough. */
export function emptyMessage(load: RegLoad, total: number, open: number): string | null {
  if (load.state === 'failed') return `Could not read the registry: ${load.error}`
  if (open > 0) return null
  if (load.state === 'loading') return 'Loading…'
  if (load.unreadable > 0) return null
  return total === 0 && !load.hasConfig ? 'No registry in this repository.' : 'Nothing open.'
}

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

/** How many items have each name `nameOf` gives, most first; a name with none is absent. */
function tally(items: RegRecord[], nameOf: (r: RegRecord) => string): Array<[name: string, count: number]> {
  const counts = new Map<string, number>()
  for (const r of items) counts.set(nameOf(r), (counts.get(nameOf(r)) ?? 0) + 1)
  return [...counts].sort(([a, m], [b, n]) => n - m || (a < b ? -1 : 1))
}

export function kindCounts(items: RegRecord[]): Array<{ kind: string; count: number }> {
  return tally(items, r => r.kind).map(([kind, count]) => ({ kind, count }))
}

/** What `reg query --area` calls the records without an area; no area can have this name. */
const NO_AREA = 'none'

export function areaOf(r: RegRecord): string {
  return r.area === '' ? NO_AREA : r.area
}

/** How many items each area has, most first, and those without one last. */
export function areaCounts(items: RegRecord[]): Array<{ area: string; count: number }> {
  const all = tally(items, areaOf).map(([area, count]) => ({ area, count }))
  return [...all.filter(c => c.area !== NO_AREA), ...all.filter(c => c.area === NO_AREA)]
}

/** The area to filter by: `wanted` while an item has it, else null for all of them. */
export function activeArea(wanted: string | null, items: RegRecord[]): string | null {
  return items.some(r => areaOf(r) === wanted) ? wanted : null
}

export function areaLabel(area: string): string {
  return area === NO_AREA ? 'No area' : kindLabel(area.replaceAll('-', ' '))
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

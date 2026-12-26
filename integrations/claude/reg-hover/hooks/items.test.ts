import { describe, expect, test } from 'claude-code/testing'

import type { RegLoad, RegRecord } from '../types'
import {
  activeArea, activeKind, ageText, areaCounts, areaLabel, askPrompt, emptyMessage, filesText, kindCounts, kindLabel,
  openItems, unreadableLine,
} from './items'

const rec = (id: string, over: Partial<RegRecord> = {}): RegRecord => ({
  id, kind: 'deferred', title: `Title of ${id}`, disposition: 'open', reason: '', path: `docs/registry/${id}.md`,
  open: true, created: '2026-12-01', affects: [], area: '', ...over,
})
const byId = (...list: RegRecord[]) => Object.fromEntries(list.map(r => [r.id, r]))
const ready = (unreadable = 0, hasConfig = true): RegLoad => ({ state: 'ready', unreadable, hasConfig })

describe('items', () => {
  test('open records only: in progress first, then newest, then highest number', () => {
    const items = openItems(byId(
      rec('TODO-0001'),
      rec('TODO-0002', { created: '2026-12-20' }),
      rec('TODO-0010'),
      rec('ADR-0003', { kind: 'decision', disposition: 'accepted', open: false }),
      rec('TODO-0004', { disposition: 'in-progress', created: '2026-01-01' }),
    ))
    expect(items.map(r => r.id)).toEqual(['TODO-0004', 'TODO-0002', 'TODO-0010', 'TODO-0001'])
  })

  test('areas are counted, most first, and records without one last', () => {
    const items = [
      rec('TODO-0001'), rec('TODO-0002'), rec('TODO-0003'),
      rec('TODO-0004', { area: 'product' }),
      rec('TODO-0005', { area: 'licensing' }), rec('TODO-0006', { area: 'licensing' }),
      rec('TODO-0007', { area: 'engineering' }),
    ]
    expect(areaCounts(items)).toEqual([
      { area: 'licensing', count: 2 }, { area: 'engineering', count: 1 }, { area: 'product', count: 1 },
      { area: 'none', count: 3 },
    ])
  })

  test('an area nothing open has any more is not filtered by', () => {
    const items = [rec('TODO-0001', { area: 'product' }), rec('TODO-0002')]
    expect(activeArea('product', items)).toBe('product')
    expect(activeArea('none', items)).toBe('none')
    expect(activeArea('licensing', items)).toBe(null)
    expect(activeArea(null, items)).toBe(null)
  })

  test('an area is named in words', () => {
    expect(areaLabel('infrastructure-security')).toBe('Infrastructure security')
    expect(areaLabel('none')).toBe('No area')
  })

  test('a record with no readable date comes last', () => {
    const items = openItems(byId(
      // The dated one has the lowest number: by number alone it would be last.
      rec('TODO-0001', { created: '2020-01-01' }),
      rec('TODO-0002', { created: '' }),
      rec('TODO-0003', { created: 'soon' }),
    ))
    expect(items.map(r => r.id)).toEqual(['TODO-0001', 'TODO-0003', 'TODO-0002'])
  })

  test('kinds are counted most first, ties by name', () => {
    const items = [
      rec('FLBK-0001', { kind: 'fallback' }), rec('TODO-0002'), rec('TODO-0003'),
      rec('CONS-0004', { kind: 'constant' }),
    ]
    expect(kindCounts(items)).toEqual([
      { kind: 'deferred', count: 2 }, { kind: 'constant', count: 1 }, { kind: 'fallback', count: 1 },
    ])
    expect(kindLabel('deferred')).toBe('Deferred')
  })

  test('a filter with no item left falls back to all', () => {
    const items = [rec('CONS-0004', { kind: 'constant' })]
    expect(activeKind('constant', items)).toBe('constant')
    expect(activeKind('deferred', items)).toBeNull()
    expect(activeKind(null, items)).toBeNull()
  })

  test('ages', () => {
    const now = Date.UTC(2026, 11, 26, 12)
    const ages = ['2026-12-26', '2026-12-25', '2026-11-27', '2026-12-30', '', 'soon'].map(d => ageText(d, now))
    expect(ages).toEqual(['today', '1 day old', '29 days old', 'today', '', ''])
  })

  test('at most three files are named', () => {
    expect(filesText(['a'])).toBe('a')
    expect(filesText(['a', 'b', 'c', 'd', 'e'])).toBe('a, b, c +2')
    expect(filesText([])).toBe('')
  })

  test('the question for Claude', () => {
    expect(askPrompt(rec('TODO-0012', { title: 'Export loses footnotes' }))).toBe(
      'Explain TODO-0012 ("Export loses footnotes"): why it is open, what closing it would take, ' +
      'and whether it is worth doing now.')
  })

  test('unreadable records are counted in words', () => {
    expect(unreadableLine(ready(0))).toBeNull()
    expect(unreadableLine(ready(1))).toBe('1 record could not be read; run reg lint')
    expect(unreadableLine(ready(2))).toBe('2 records could not be read; run reg lint')
    expect(unreadableLine({ state: 'loading' })).toBeNull()
    expect(unreadableLine({ state: 'failed', error: 'x' })).toBeNull()
  })

  test('an empty list says why, and never "Nothing open." over records that were not read', () => {
    expect(emptyMessage({ state: 'loading' }, 0, 0)).toBe('Loading…')
    expect(emptyMessage({ state: 'failed', error: 'boom' }, 0, 0)).toBe('Could not read the registry: boom')
    expect(emptyMessage(ready(0, false), 0, 0)).toBe('No registry in this repository.')
    expect(emptyMessage(ready(0, true), 0, 0)).toBe('Nothing open.')
    expect(emptyMessage(ready(0, false), 5, 0)).toBe('Nothing open.')
    for (const hasConfig of [true, false]) {
      expect(emptyMessage(ready(1, hasConfig), 0, 0)).toBeNull()
      expect(emptyMessage(ready(1, hasConfig), 5, 0)).toBeNull()
      expect(emptyMessage(ready(0, hasConfig), 5, 2)).toBeNull()
    }
  })
})

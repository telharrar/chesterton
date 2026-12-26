import { atom, read, update } from 'claude-code'
import type { EngineInterface, On } from 'claude-code'

import type { RegRecord } from '../types'
import { kindColor, wrap } from './cards'
import {
  activeArea, activeKind, ageText, areaCounts, areaLabel, areaOf, askPrompt, emptyMessage, filesText, kindCounts,
  kindLabel, openItems, unreadableLine,
} from './items'
import { bodyOf, loadRecords } from './records'

export const PANE = 'registry'
const TITLE = 'Registry: open items'
// The dropdown's value for every area. A record's area is trimmed when read, so
// none can start with a space, whatever was written by hand.
const ALL_AREAS = ' all'

const records = atom({ plugin: 'reg-hover', key: 'records' } as const, {}, { shape: 'records-3' })
const loaded = atom({ plugin: 'reg-hover', key: 'load' } as const, { state: 'loading' }, { shape: 'load-1' })
const root = atom({ plugin: 'reg-hover', key: 'root' } as const, null)
const kindFilter = atom({ plugin: 'reg-hover', key: 'kindFilter' } as const, null)
const areaFilter = atom({ plugin: 'reg-hover', key: 'areaFilter' } as const, null)
const expanded = atom({ plugin: 'reg-hover', key: 'expanded' } as const, null)

/** Adds a question about `r` after whatever is typed in the prompt box; sends nothing. */
async function ask($: EngineInterface, r: RegRecord) {
  const { text: draft } = await $.prompt.read()
  const gap = draft.trim() === '' ? '' : '\n\n'
  const filled = await $.prompt.fill({ text: gap + askPrompt(r), mode: 'append' })
  if (!filled.isFilled) $.ui.toast('Could not add the question to the prompt box.')
}

/** `/registry` and the pane it opens. The command itself is registered at session.start. */
export function registerPane(on: On) {
  on('command.run', { command: 'registry' }, async $ => {
    // Not awaited: the pane shows what is known and redraws when the load lands.
    void loadRecords($)
    const opened = await $.ui.open({ id: PANE, title: TITLE, columns: 56 })
    return { text: opened.isPlaced ? 'Open items pane opened.' : `Could not show the pane: ${opened.reason}` }
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Button, Select, Text } = $.ui.resolve(e)
    const known = await read($, records)
    const load = await read($, loaded)
    const base = (await read($, root)) ?? ''
    const items = openItems(known)
    const empty = emptyMessage(load, Object.keys(known).length, items.length)
    const unreadable = unreadableLine(load)
    // The area is looked for among the kind's items, so the two never filter
    // down to nothing, and each one's counts are those within the other.
    const kind = activeKind(await read($, kindFilter), items)
    const ofKind = items.filter(r => kind === null || r.kind === kind)
    const area = activeArea(await read($, areaFilter), ofKind)
    const inArea = items.filter(r => area === null || areaOf(r) === area)
    const openId = await read($, expanded)

    // Both are written on each press: a filter that stopped applying after a
    // reload is then forgotten, not brought back by pressing the other one.
    const filterBy = async (nextKind: string | null, nextArea: string | null) => {
      await update($, kindFilter, () => nextKind)
      await update($, areaFilter, () => nextArea)
    }
    const filter = (key: string, label: string, value: string | null) => (
      <Button
        key={key}
        label={label}
        variant={value === kind ? 'primary' : 'secondary'}
        onPress={() => filterBy(value, area)}
      />
    )

    const rows = []
    for (const r of empty === null ? ofKind : []) {
      if (area !== null && areaOf(r) !== area) continue
      const isOpen = r.id === openId
      const room = e.props.bodyColumns - r.id.length - 4
      rows.push(
        <Button key={`item-${r.id}`} plain onPress={() => update($, expanded, id => (id === r.id ? null : r.id))}>
          {isOpen ? '▾ ' : '▸ '}
          <Text color={kindColor(r.kind)}>{r.id}</Text>
          {`  ${wrap(r.title, room, 1)[0] ?? ''}`}
        </Button>,
      )
      if (!isOpen) continue
      const about = [r.disposition, ageText(r.created, await $.clock.now()), r.area === '' ? '' : areaLabel(r.area)]
        .filter(s => s !== '').join(' · ')
      const body = await bodyOf($, base, r.id, r.path)
      const files = filesText(r.affects)
      rows.push(
        <Box key={`about-${r.id}`} flexDirection="column" paddingLeft={4} marginBottom={1}>
          <Text bold>{r.title}</Text>
          <Text dimColor>{about}</Text>
          {r.reason !== '' && <Text>{r.reason}</Text>}
          {body !== '' && <Text>{body}</Text>}
          {files !== '' && <Text dimColor>{`Files: ${files}`}</Text>}
          <Button key={`ask-${r.id}`} label="Ask Claude" onPress={() => ask($, r)} />
        </Box>,
      )
    }

    return (
      <Box flexDirection="column">
        <Box flexDirection="row" justifyContent="space-between" columnGap={1} marginBottom={1}>
          <Box flexDirection="row" flexWrap="wrap" flexShrink={1} columnGap={1}>
            {empty === null && items.length > 0 && filter('all', `All ${inArea.length}`, null)}
            {empty === null && kindCounts(inArea).map(c => filter(`kind-${c.kind}`, `${kindLabel(c.kind)} ${c.count}`, c.kind))}
          </Box>
          <Box flexShrink={0}>
            <Button key="close" label="Close" onPress={() => $.ui.close({ id: PANE })} />
          </Box>
        </Box>
        {empty === null && items.some(r => r.area !== '') && (
          <Box marginBottom={1}>
            <Select
              key="area"
              label="Area"
              value={area ?? ALL_AREAS}
              options={[
                { value: ALL_AREAS, label: `All areas ${ofKind.length}` },
                ...areaCounts(ofKind).map(c => ({ value: c.area, label: `${areaLabel(c.area)} ${c.count}` })),
              ]}
              onSelect={value => filterBy(kind, value === ALL_AREAS ? null : value)}
            />
          </Box>
        )}
        {unreadable !== null && <Text color="yellow">{unreadable}</Text>}
        {/* The terminal keeps what is above this Box in place; other surfaces scroll the whole pane. */}
        <Box flexDirection="column" overflowY="scroll">
          {empty !== null ? <Text dimColor>{empty}</Text> : rows}
        </Box>
      </Box>
    )
  })
}

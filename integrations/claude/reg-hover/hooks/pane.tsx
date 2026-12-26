import { atom, read, update } from 'claude-code'
import type { EngineInterface, On } from 'claude-code'

import type { RegRecord } from '../types'
import { kindColor, wrap } from './cards'
import {
  activeKind, ageText, askPrompt, emptyMessage, filesText, kindCounts, kindLabel, openItems, unreadableLine,
} from './items'
import { bodyOf, loadRecords } from './records'

export const PANE = 'registry'
const TITLE = 'Registry: open items'

const records = atom({ plugin: 'reg-hover', key: 'records' } as const, {}, { shape: 'records-2' })
const loaded = atom({ plugin: 'reg-hover', key: 'load' } as const, { state: 'loading' }, { shape: 'load-1' })
const root = atom({ plugin: 'reg-hover', key: 'root' } as const, null)
const kindFilter = atom({ plugin: 'reg-hover', key: 'kindFilter' } as const, null)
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
    const { Box, Button, Text } = $.ui.resolve(e)
    const known = await read($, records)
    const load = await read($, loaded)
    const base = (await read($, root)) ?? ''
    const items = openItems(known)
    const empty = emptyMessage(load, Object.keys(known).length, items.length)
    const unreadable = unreadableLine(load)
    const kind = activeKind(await read($, kindFilter), items)
    const openId = await read($, expanded)

    const filter = (key: string, label: string, value: string | null) => (
      <Button
        key={key}
        label={label}
        variant={value === kind ? 'primary' : 'secondary'}
        onPress={() => update($, kindFilter, () => value)}
      />
    )

    const rows = []
    for (const r of empty === null ? items : []) {
      if (kind !== null && r.kind !== kind) continue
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
      const about = [r.disposition, ageText(r.created, await $.clock.now())].filter(s => s !== '').join(' · ')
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
        {empty === null && items.length > 0 && (
          <Box flexDirection="row" flexWrap="wrap" columnGap={1} marginBottom={1}>
            {filter('all', `All ${items.length}`, null)}
            {kindCounts(items).map(c => filter(`kind-${c.kind}`, `${kindLabel(c.kind)} ${c.count}`, c.kind))}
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

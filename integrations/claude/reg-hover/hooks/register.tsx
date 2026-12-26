import { atom, read } from 'claude-code'
import type { Register } from 'claude-code'

import { findIds, isRecordFile, kindColor, mayWriteRecords, wrap } from './cards'
import { registerPane } from './pane'
import { loadRecords, summaryOf } from './records'

const records = atom({ plugin: 'reg-hover', key: 'records' } as const, {}, { shape: 'records-3' })
const root = atom({ plugin: 'reg-hover', key: 'root' } as const, null)

const CARD_MAX_W = 64
const SUMMARY_LINES = 5

export const register: Register = on => {
  // Loaded in the background: a session never waits on reg to start.
  // The command comes second, so a refused registration costs the pane alone.
  on('session.start', async ($, e, next) => {
    void loadRecords($)
    await $.command.register({
      name: 'registry',
      description: "List this repository's open registry records in a pane",
      immediate: true,
    })
    return next(e)
  })

  registerPane(on)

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

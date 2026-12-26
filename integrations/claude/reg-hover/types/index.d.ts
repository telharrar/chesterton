export type RegRecord = {
  id: string
  kind: string
  title: string
  disposition: string
  reason: string
  path: string
  open: boolean
  created: string
  affects: string[]
  /** The area of work from the repository's `areas:` list; '' when it has none. */
  area: string
}

/** How the last load of the records ended: a failed one never reads as an empty registry. */
export type RegLoad =
  | { state: 'loading' }
  | { state: 'failed'; error: string }
  | { state: 'ready'; unreadable: number; hasConfig: boolean }

declare module 'claude-code' {
  interface PluginState {
    'reg-hover': {
      root: string | null
      records: Shaped<Record<string, RegRecord>>
      load: Shaped<RegLoad>
      kindFilter: string | null
      areaFilter: string | null
      expanded: string | null
    }
  }
}

export type RegRecord = {
  id: string
  kind: string
  title: string
  disposition: string
  reason: string
  path: string
}

declare module 'claude-code' {
  interface PluginState {
    'reg-hover': { root: string | null; records: Record<string, RegRecord> }
  }
}

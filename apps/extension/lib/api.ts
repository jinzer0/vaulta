import type { Site, Target } from './policy'
export type Entry = {
  id: string
  title: string
  username: string
  kind?: string
  editVersion?: string
  hasOtp?: boolean
  fieldNames?: string[]
}
export type RecordItem = { op: string; time: number; ok: boolean }
export type Request = {
  op:
    | 'pair'
    | 'unpair'
    | 'status'
    | 'read'
    | 'site'
    | 'login'
    | 'otp'
    | 'review'
    | 'save'
    | 'generate'
    | 'custom'
    | 'inline'
    | 'basic'
    | 'cancelBasic'
    | 'passkeyCreate'
    | 'passkeyGet'
  nonce?: string
  editVersion?: string
  target?: Target
  site?: Site
  id?: string
  username?: string
  entries?: Entry[]
  mapping?: Record<string, string>
  submit?: boolean
}
export type View = {
  nonce?: string
  editVersion?: string
  target?: Target
  origin?: string
  paired: boolean
  ready: boolean
  site?: Site
  entries?: Entry[]
  selected?: string
  candidate?: string
  intent?: 'change' | 'signup' | 'login'
  history?: RecordItem[]
  error?: string
}

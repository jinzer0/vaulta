import { nextBasic, cancelBasic } from '../lib/challenge'
import { runPasskey } from '../lib/passkeys'
import { choose } from '../lib/chooser'
import { browser } from 'wxt/browser'
import {
  preferenceKey,
  matchesRule,
  approvedTab,
  permitted,
  otpDeadline,
  type Site,
  type Target,
} from '../lib/policy'
import { formAction, type FormRequest } from '../lib/forms'
import type { Entry, Request, View, RecordItem } from '../lib/api'

const session = browser.storage.session
// Unpair invalidates pending responses even if a later pairing gets the same token.
let connection = new AbortController()
const host = 'local.vaulta.connector'
class EditConflict extends Error {}
type Reply = {
  error?: string
  editVersion?: string
  ok: boolean
  credential?: unknown
  token?: string
  paired?: boolean
  locked?: boolean
  entries?: Entry[]
  fields?: Record<string, string>
  remaining?: number
  value?: string
  id?: string
}
async function native(op: string, token?: string, data: object = {}): Promise<Reply> {
  if (op !== 'pair' && !token) throw Error('Disconnected')
  const { signal } = connection
  let cancel = () => {}
  let timer: ReturnType<typeof setTimeout> | undefined
  const result = await Promise.race([
    new Promise<never>((_, reject) => {
      cancel = () => reject(Error('Canceled'))
      signal.addEventListener('abort', cancel, { once: true })
    }),
    browser.runtime.sendNativeMessage(host, {
      op,
      ...(token ? { token } : {}),
      ...data,
    }) as Promise<Reply>,
    new Promise<never>((_, reject) => {
      timer = setTimeout(() => reject(Error('Timeout')), op === 'status' ? 3500 : 60000)
    }),
  ]).finally(() => {
    clearTimeout(timer)
    signal.removeEventListener('abort', cancel)
  })
  if (op === 'save' && result?.error === 'conflict') throw new EditConflict()
  if (result?.ok !== true) throw Error('App unavailable or denied')
  return result
}
async function alive(token: string) {
  const status = await native('status', token)
  if (!status.paired || status.locked !== false || (await session.get('token')).token !== token)
    throw Error('Session ended')
}
async function tab(): Promise<Target> {
  const [active] = await browser.tabs.query({ active: true, lastFocusedWindow: true })
  if (!active) throw Error()
  const { id, active: focused, url, incognito, windowId } = active
  return { id, active: focused, url, incognito, windowId }
}
function settings(target: Target) {
  return target.incognito ? session : browser.storage.local
}
function choiceKey(target: Target) {
  return target.incognito ? 'private:' + target.windowId + ':choice' : 'choice'
}
async function policy(target: Target): Promise<Site> {
  const key = preferenceKey(target)
  const site = ((await settings(target).get(key))[key] as Site) ?? {}
  const restriction = 'rule:' + key
  site.rule = (await session.get(restriction))[restriction] as Site['rule']
  return site
}
async function verify(target: Target, token: string, op: 'fill' | 'save') {
  await alive(token)
  const site = await policy(target)
  if (
    !permitted(op, site, target.incognito) ||
    !matchesRule(approvedTab(await tab(), target), site.rule)
  )
    throw Error('Disabled')
}
async function run(target: Target, request: FormRequest) {
  const [frame] = await browser.scripting.executeScript({
    target: { tabId: target.id!, frameIds: [0] },
    func: formAction,
    args: [request],
  })
  if (!frame?.result || frame.frameId !== 0) throw Error('Unsafe or missing form')
  return frame.result
}
async function read(withEntries: boolean, expected?: Target, preview = withEntries): Promise<View> {
  const current = await tab()
  // A popup can still be polling when focus moves between private and normal windows.
  if (expected && expected.incognito !== current.incognito) return { paired: false, ready: false }
  const key = choiceKey(current)
  const {
    token,
    history,
    [key]: choice,
  } = await session.get(['token', key, ...(current.incognito ? [] : ['history'])])
  const state: View = { paired: !!token && !current.incognito, ready: false }
  if (!current.incognito) state.history = history as RecordItem[]
  try {
    state.origin = approvedTab(current, expected ?? current).origin
    state.target = current
    state.site = await policy(current)
  } catch {
    return state
  }
  if (current.incognito && !state.site.privateMode) {
    state.paired = false
    return state
  }
  if (!token) return state
  state.paired = true
  try {
    await alive(String(token))
    if (!matchesRule(new URL(current.url!), state.site.rule)) {
      state.error = 'This page is outside your site restriction.'
      return state
    }
    state.ready = true
    if (preview && permitted('save', state.site, current.incognito)) {
      const preview = await run(current, { url: current.url!, mode: 'inspect' }).catch(() => null)
      state.candidate = preview?.values?.username
      state.intent = preview?.intent
    }
    if (withEntries && permitted('fill', state.site, current.incognito)) {
      const { entries } = await native('search', String(token), { url: state.origin })
      await verify(current, String(token), 'fill')
      state.entries = entries
      const selected = choice as { tab: number; origin: string; id: string; until: number } | undefined
      if (
        selected &&
        selected.tab === current.id &&
        selected.origin === state.origin &&
        selected.until > Date.now()
      )
        state.selected = entries?.find((e) => e.id === selected.id)?.id
    }
  } catch {
    state.ready = false
    delete state.candidate
    delete state.intent
  }
  return state
}
async function perform(req: Request) {
  const { token } = (await session.get('token')) as { token?: string }
  if (req.op === 'cancelBasic' || req.op === 'unpair' || req.op === 'site') cancelBasic()
  if (req.op === 'cancelBasic') return
  if (req.op === 'unpair') {
    connection.abort()
    connection = new AbortController()
    const keys = Object.keys(await session.get(null))
    await session.remove([
      'token',
      'choice',
      'history',
      ...keys.filter((key) => key.startsWith('private:') || key.startsWith('rule:private:')),
    ])
    if (token) await native('unpair', token)
    return
  }
  const target = req.target!
  const { href: url, hostname, origin } = approvedTab(await tab(), target)
  const key = preferenceKey(target)
  if (req.op === 'site') {
    const { rule, ...site } = req.site ?? {}
    const restriction = 'rule:' + key
    if (rule) {
      if (rule.value.length > 256 || /[?#]/.test(rule.value)) throw Error()
      await session.set({ [restriction]: rule })
    } else await session.remove(restriction)
    await settings(target).set({ [key]: site })
    return
  }
  if (req.op === 'pair') {
    if (token || (target.incognito && !(await policy(target)).privateMode)) throw Error()
    const reply = await native('pair')
    if (!reply.token) throw Error()
    await session.remove('choice')
    await session.set({ token: reply.token })
    return
  }
  if (!token) throw Error()
  if (req.op === 'passkeyCreate' || req.op === 'passkeyGet') {
    await runPasskey(
      req.op,
      target,
      () => verify(target, token, req.op === 'passkeyCreate' ? 'save' : 'fill'),
      (op, data) => native(op, token, data),
    )
    return
  }
  const control = req.op === 'save' || req.op === 'review' ? 'save' : 'fill'
  await verify(target, token, control)
  if (req.op === 'review') return { nonce: (await run(target, { url, mode: 'save' })).nonce }
  if (req.op === 'save') {
    if (!req.nonce) throw Error()
    if (req.id && !req.editVersion) throw new EditConflict()
    const { values } = await run(target, { url, mode: 'save', nonce: req.nonce })
    if (!values?.password || !req.username || (values.username && values.username !== req.username))
      throw Error()
    await verify(target, token, 'save')
    const reply = await native('save', token, {
      url: origin,
      id: req.id,
      editVersion: req.editVersion,
      title: hostname,
      username: req.username,
      password: values.password,
    })
    if (!reply.id) throw Error()
    return { editVersion: reply.editVersion }
  }
  if (req.op === 'basic') {
    if (!req.id) throw Error()
    await nextBasic(target, async (challengedUrl) => {
      if (!matchesRule(new URL(challengedUrl), (await policy(target)).rule)) throw Error()
      await verify(target, token, 'fill')
      const { fields } = await native('fill', token, {
        url: origin,
        id: req.id,
        fields: ['username', 'password'],
      })
      await verify(target, token, 'fill')
      if (!fields?.username || !fields.password) throw Error()
      return { username: fields.username, password: fields.password }
    })
    return
  }
  if (req.op === 'inline') {
    const entries = req.entries
    if (!entries?.length) throw Error()
    const frame = { tabId: target.id!, frameIds: [0] }
    const poll = setInterval(() => {
      void verify(target, token, 'fill').catch(() =>
        browser.scripting
          .executeScript({
            target: frame,
            func: () => {
              ;(globalThis as { dismissVaulta?: () => void }).dismissVaulta?.()
            },
          })
          .catch(() => {}),
      )
    }, 1500)
    try {
      const [result] = await browser.scripting.executeScript({
        target: frame,
        func: choose,
        args: [{ url, entries }],
      })
      const id = result?.result
      if (!id || !entries.some((e) => e.id === id)) throw Error()
      await verify(target, token, 'fill')
      req = { ...req, op: 'login', id }
    } finally {
      clearInterval(poll)
    }
  }
  if (!['login', 'generate', 'custom', 'otp'].includes(req.op)) throw Error()
  const request: FormRequest = {
    url,
    mode: req.op as FormRequest['mode'],
    mapping: req.mapping,
    submit: req.submit,
  }
  const { fields, nonce } = await run(target, request)
  const start = Date.now()
  const response =
    req.op === 'generate'
      ? await native('generate', token, { url: origin, options: { kind: 'password', length: 24 } })
      : await native('fill', token, { url: origin, id: req.id, fields })
  await verify(target, token, 'fill')
  const values = req.op === 'generate' ? { password: response.value! } : response.fields
  if (!values || fields.some((key) => typeof values[key] !== 'string')) throw Error()
  const deadline = req.op === 'otp' ? otpDeadline(start, response.remaining, Date.now()) : undefined
  await run(target, { ...request, nonce, values, deadline })
  if (req.op === 'login')
    await session.set({
      [choiceKey(target)]: { tab: target.id, origin, id: req.id, until: Date.now() + 120000 },
    })
}

let pending = false
async function handle(req: Request): Promise<View> {
  if (req.op === 'status' || req.op === 'read') return read(req.op === 'read', req.target)
  if (pending && req.op !== 'unpair')
    return { paired: false, ready: false, error: 'Another request is pending.' }
  let result: Pick<View, 'nonce' | 'editVersion'> | undefined
  const original = connection
  let conflict = false
  let ok = false
  const locked = req.op !== 'unpair'
  if (locked) pending = true
  try {
    result = await perform(req)
    ok = true
  } catch (error) {
    conflict = error instanceof EditConflict
    // Do not expose host errors, URLs, form values or account details.
  } finally {
    if (locked) pending = false
  }
  if (original !== connection && req.op !== 'unpair') return { paired: false, ready: false }
  if (!req.target?.incognito && req.op !== 'unpair') {
    const history = (await session.get('history')).history as RecordItem[] | undefined
    await session.set({
      history: [{ op: req.op, time: Date.now(), ok }, ...(history ?? [])].slice(0, 12),
    })
  }
  const view = await read(req.op === 'pair' || req.op === 'site', req.target, req.op !== 'unpair')
  if (result && view.ready) Object.assign(view, result)
  if (conflict) view.error = 'The vault changed. Reopen Vaulta’s popup to review the latest login.'
  else if (!ok)
    view.error =
      req.op === 'unpair'
        ? 'Disconnected here. Verify revocation in Vaulta.'
        : 'Request stopped. Check the app, visible fields and active tab.'
  return view
}
export default defineBackground(() => {
  browser.runtime.onMessage.addListener((message, sender, respond) => {
    if (sender.id !== browser.runtime.id || sender.url !== browser.runtime.getURL('/popup.html'))
      return false
    void handle(message as Request).then(respond, () =>
      respond({ paired: false, ready: false, error: 'Connection unavailable.' }),
    )
    return true
  })
  browser.windows.onRemoved.addListener(async (id) => {
    const prefix = 'private:' + id + ':'
    const keys = Object.keys(await session.get(null)).filter(
      (key) => key.startsWith(prefix) || key.startsWith('rule:' + prefix),
    )
    if (keys.length) await session.remove(keys)
  })
  browser.runtime.onInstalled.addListener(() => {
    browser.contextMenus.create({
      id: 'open',
      title: 'Choose a Vaulta login',
      contexts: ['editable'],
      documentUrlPatterns: ['https://*/*'],
    })
  })
  browser.contextMenus.onClicked.addListener((info, source) => {
    if (info.menuItemId !== 'open' || info.frameId || !info.editable || !source) return
    try {
      // Keep the user gesture synchronous and the popup in the originating window.
      approvedTab(source, { ...source, url: info.pageUrl })
      void browser.action.openPopup({ windowId: source.windowId }).catch(() => {})
    } catch {
      // A closed or navigated tab no longer identifies the requested page.
    }
  })
})

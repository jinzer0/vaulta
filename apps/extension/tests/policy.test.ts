import test, { before, beforeEach, describe } from 'node:test'
import assert from 'node:assert/strict'
import { defineBackground } from 'wxt/utils/define-background'
import type { Request, View } from '../lib/api'
import type { FormRequest } from '../lib/forms'
import { permitted, otpDeadline, approvedTab } from '../lib/policy'

const tab = { id: 7, url: 'https://shop.test/login', incognito: false, active: true }
test('approval is for one active HTTPS tab and route', () => {
  assert.equal(approvedTab(tab, tab)?.origin, 'https://shop.test')
  for (const change of [
    { active: false },
    { id: 8 },
    { incognito: true },
    { url: 'https://shop.test.evil.test/login' },
    { url: 'https://shop.test/other' },
  ])
    assert.throws(() => approvedTab({ ...tab, ...change }, tab))
  for (const url of ['http://localhost', 'https://user@shop.test', 'file:///tmp', 'about:blank'])
    assert.throws(() => approvedTab({ ...tab, url }, { ...tab, url }))
})
test('site controls are independent and private access defaults off', () => {
  assert.equal(permitted('save', {}, false), true)
  assert.equal(permitted('save', { save: false }, false), false)
  assert.equal(permitted('fill', { save: false }, false), true)
  assert.equal(permitted('save', { fill: false }, false), true)
  assert.equal(permitted('fill', { fill: false }, false), false)
  assert.equal(permitted('fill', {}, true), false)
  assert.equal(permitted('fill', { privateMode: true }, true), true)
})
test('OTP deadline accounts for transport and fractional seconds', () => {
  assert.equal(otpDeadline(1000, 5, 2000), 5000)
  for (const remaining of [0, 1, 2, NaN, Infinity, 3601, undefined])
    assert.throws(() => otpDeadline(1000, remaining, 2000))
})

import { matchesChallenge } from '../lib/basic'
test('Basic Auth requires the same origin, port, top level, tab and server', () => {
  const challenge = {
    type: 'main_frame',
    frameId: 0,
    tabId: 7,
    isProxy: false,
    scheme: 'basic',
    url: tab.url,
    challenger: { host: 'shop.test', port: 443 },
  }
  expectMatch(challenge, true)
  for (const change of [
    { type: 'sub_frame' },
    { frameId: 1 },
    { tabId: 8 },
    { isProxy: true },
    { scheme: 'digest' },
    { url: 'http://shop.test/' },
    { url: 'https://shop.test:444/' },
    { url: 'https://shop.test.lookalike.test/' },
    { challenger: { host: 'evil.test', port: 443 } },
    { challenger: { host: 'shop.test', port: 8443 } },
  ])
    expectMatch({ ...challenge, ...change }, false)
  function expectMatch(value: typeof challenge, expected: boolean) {
    assert.equal(matchesChallenge(tab, value), expected)
  }
})
import { matchesRule } from '../lib/policy'
test('matching rules narrow trusted origins and never include query strings or fragments in a saved location', () => {
  const url = new URL('https://auth.shop.test/login')
  for (const [mode, good, bad] of [
    ['domain', 'shop.test', 'test'],
    ['host', 'auth.shop.test', 'shop.test'],
    ['exact', 'https://auth.shop.test/login', 'https://auth.shop.test/login/'],
    ['regex', 'https://auth[.]shop[.]test/(login|signup)', '.*payment'],
  ] as const) {
    assert.equal(matchesRule(url, { mode, value: good }), true)
    assert.equal(matchesRule(url, { mode, value: bad }), false)
    assert.equal(
      matchesRule(new URL('https://auth.shop.test.evil.test/login'), { mode, value: good }),
      false,
    )
  }
  assert.equal(
    matchesRule(new URL('https://shop.test/login?token=secret'), {
      mode: 'exact',
      value: 'https://shop.test/login',
    }),
    false,
  )
  assert.equal(matchesRule(url, { mode: 'regex', value: '(' }), false)
})
import { preferenceKey } from '../lib/policy'
test('regular site preferences persist across windows and private opt-ins stay in their own window', () => {
  const a = { ...tab, windowId: 1 },
    b = { ...tab, windowId: 2 }
  assert.equal(preferenceKey(a), preferenceKey(b))
  assert.equal(preferenceKey(a), preferenceKey({ ...a, url: 'https://shop.test/path?token=never' }))
  assert.notEqual(preferenceKey(a), preferenceKey({ ...a, incognito: true }))
  assert.notEqual(preferenceKey({ ...a, incognito: true }), preferenceKey({ ...b, incognito: true }))
  assert.throws(() => approvedTab(b, a))
})

describe('M1 D05 and D11 background regressions', () => {
  const loginTab = { ...tab, windowId: 1 }
  let activeTab = loginTab
  const entries = [
    { id: 'first', title: 'First account', username: 'first' },
    { id: 'second', title: 'Second account', username: 'second' },
  ]
  const session = new Map<string, unknown>()
  const nativeOps: string[] = []
  const formModes: FormRequest['mode'][] = []
  const extensionId = 'synthetic-extension'
  const getURL = (path: string) => `chrome-extension://${extensionId}${path}`
  type Listener = (
    request: Request,
    sender: { id: string; url: string },
    respond: (view: View) => void,
  ) => boolean
  let onMessage: Listener | undefined
  const browser = {
    tabs: { query: async () => [activeTab] },
    storage: {
      local: { get: async () => ({}) },
      session: {
        get: async (keys: string | string[]) =>
          Object.fromEntries([keys].flat().map((key) => [key, session.get(key)])),
        set: async (values: Record<string, unknown>) => {
          for (const [key, value] of Object.entries(values)) session.set(key, value)
        },
      },
    },
    runtime: {
      id: extensionId,
      getURL,
      onMessage: {
        addListener: (listener: Listener) => {
          onMessage = listener
        },
      },
      onInstalled: { addListener: () => {} },
      sendNativeMessage: async (_host: string, req: { op: string; id?: string }) => {
        nativeOps.push(req.op)
        if (req.op === 'status') return { ok: true, paired: true, locked: false }
        if (req.op === 'search') return { ok: true, entries }
        if (req.op === 'fill') return { ok: true, fields: { username: req.id } }
        throw Error(`Unexpected native operation: ${req.op}`)
      },
    },
    scripting: {
      executeScript: async ({ args: [req] }: { args: [FormRequest] }) => {
        formModes.push(req.mode)
        const plan = { nonce: 'fixture', fields: ['username'] }
        const result = req.mode === 'inspect' ? { ...plan, values: { username: 'second' } } : plan
        return [{ frameId: 0, result }]
      },
    },
    windows: { onRemoved: { addListener: () => {} } },
    contextMenus: { onClicked: { addListener: () => {} } },
  }

  before(async () => {
    // Supply the browser API and WXT auto-import before loading the background entry point.
    Object.assign(globalThis, { browser, defineBackground })
    try {
      const background = (await import('../entrypoints/background')).default
      background.main()
    } finally {
      Reflect.deleteProperty(globalThis, 'browser')
      Reflect.deleteProperty(globalThis, 'defineBackground')
    }
  })

  function send(request: Request) {
    const receive = onMessage
    assert.ok(receive)
    return new Promise<View>((resolve) => {
      const sender = { id: extensionId, url: getURL('/popup.html') }
      assert.equal(receive(request, sender, resolve), true)
    })
  }

  beforeEach(() => {
    activeTab = loginTab
    session.clear()
    session.set('token', 'synthetic')
    nativeOps.length = 0
    formModes.length = 0
  })

  test('D05 keeps the same-tab same-origin selection at 119999 ms and clears it at 120000 ms', async ({ mock }) => {
    const selectedAt = 1_800_000_000_000
    let now = selectedAt
    mock.method(Date, 'now', () => now)
    const filled = await send({ op: 'login', target: activeTab, id: 'second' })
    assert.equal(filled.error, undefined)
    assert.ok(nativeOps.includes('fill'))

    activeTab = { ...loginTab, url: 'https://shop.test/password' }
    now = selectedAt + 119_999
    assert.equal((await send({ op: 'read' })).selected, 'second')

    now = selectedAt + 120_000
    const expired = await send({ op: 'read' })
    assert.equal(expired.selected, undefined)
    assert.deepEqual(expired.entries, entries)
  })

  test('D11 suppresses entries, native search and form inspection on exact URL mismatch', async () => {
    session.set('rule:site:https://shop.test', { mode: 'exact', value: loginTab.url })
    const matching = await send({ op: 'read' })
    assert.deepEqual(matching.entries, entries)
    assert.equal(matching.candidate, 'second')
    assert.ok(nativeOps.includes('search'))
    assert.deepEqual(formModes, ['inspect'])

    activeTab = { ...loginTab, url: 'https://shop.test/checkout' }
    nativeOps.length = 0
    formModes.length = 0
    const restricted = await send({ op: 'read' })
    assert.equal(restricted.error, 'This page is outside your site restriction.')
    assert.equal(restricted.ready, false)
    assert.equal(restricted.entries, undefined)
    assert.equal(restricted.candidate, undefined)
    assert.equal(nativeOps.includes('search'), false)
    assert.deepEqual(formModes, [])
  })
})

import test, { before, beforeEach, describe } from 'node:test'
import assert from 'node:assert/strict'
import { defineBackground } from 'wxt/utils/define-background'
import { oneShotRequest, requestPort, type Request, type View } from '../lib/api'
import type { FormRequest } from '../lib/forms'
import { permitted, otpDeadline, approvedTab } from '../lib/policy'
import { installNativeFixture, type NativeFixture } from './native-fixture'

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

test('Firefox may omit the challenger port only for the default HTTPS port', () => {
  const challenge = {
    type: 'main_frame',
    frameId: 0,
    tabId: 7,
    isProxy: false,
    scheme: 'basic',
    url: tab.url,
    challenger: { host: 'shop.test', port: -1 },
  }
  assert.equal(matchesChallenge(tab, challenge), true)
  const explicitDefault = 'https://shop.test:443/'
  assert.equal(
    matchesChallenge({ ...tab, url: explicitDefault }, { ...challenge, url: explicitDefault }),
    true,
  )
  const nonDefault = 'https://shop.test:8443/'
  assert.equal(
    matchesChallenge({ ...tab, url: nonDefault }, { ...challenge, url: nonDefault }),
    false,
  )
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

function browserEvent<Args extends unknown[]>() {
  const listeners = new Set<(...args: Args) => void>()
  return {
    addListener: (listener: (...args: Args) => void) => listeners.add(listener),
    removeListener: (listener: (...args: Args) => void) => listeners.delete(listener),
    dispatch(...args: Args) {
      for (const listener of listeners) listener(...args)
      return listeners.size
    },
  }
}

describe('M1 browser background regressions', () => {
  const loginTab = { ...tab, windowId: 1 }
  const privateTab = { ...loginTab, id: 8, windowId: 2, incognito: true }
  const formNonce = 'fixture'
  let activeTab = loginTab
  const entries = [
    { id: 'first', title: 'First account', username: 'first' },
    { id: 'second', title: 'Second account', username: 'second' },
  ]
  const session = new Map<string, unknown>()
  const nativeOps: string[] = []
  let searchGate: { started: () => void; reply: Promise<unknown> } | undefined
  let saveGate: { started: () => void; reply: Promise<unknown> } | undefined
  const formModes: FormRequest['mode'][] = []
  const extensionId = 'synthetic-extension'
  const getURL = (path: string) => `chrome-extension://${extensionId}${path}`
  type Listener = (
    request: Request,
    sender: { id: string; url: string },
    respond: (view: View) => void,
  ) => boolean
  let onMessage: Listener | undefined
  const popupSender = { id: extensionId, url: getURL('/popup.html') }
  type PopupPort = {
    name: string
    sender: typeof popupSender
    onMessage: ReturnType<typeof browserEvent<[Request]>>
    onDisconnect: ReturnType<typeof browserEvent<[]>>
    postMessage: (view: View) => void
    disconnect: () => void
  }
  const nativeFixture: Required<NativeFixture<{ op: string; id?: string }>> = {
    ports: [],
    oneShots: [],
    reply: (_host, req) => {
      nativeOps.push(req.op)
      if (req.op === 'status') return { ok: true, paired: true, locked: false }
      if (req.op === 'search') {
        searchGate?.started()
        return searchGate?.reply ?? { ok: true, entries }
      }
      if (req.op === 'fill') return { ok: true, fields: { username: req.id } }
      if (req.op === 'save') {
        saveGate?.started()
        return saveGate?.reply ?? { ok: true, id: 'saved', editVersion: 'fixture-version' }
      }
      if (req.op === 'passkeyCreate') return { ok: false }
      throw Error(`Unexpected native operation: ${req.op}`)
    },
  }
  const nativeRuntime = { sendNativeMessage: undefined, connectNative: undefined }
  installNativeFixture({ chrome: { runtime: nativeRuntime }, nativeFixture })
  const browser = {
    tabs: {
      query: async () => [activeTab],
      onUpdated: browserEvent<[number, { status?: string; url?: string }]>(),
      onRemoved: browserEvent<[number]>(),
      onActivated: browserEvent<[{ tabId: number; windowId: number }]>(),
    },
    storage: {
      local: { get: async () => ({}) },
      session: {
        get: async (keys: string | string[]) =>
          Object.fromEntries([keys].flat().map((key) => [key, session.get(key)])),
        set: async (values: Record<string, unknown>) => {
          for (const [key, value] of Object.entries(values)) session.set(key, value)
        },
        remove: async (keys: string | string[]) => {
          for (const key of [keys].flat()) session.delete(key)
        },
      },
    },
    runtime: {
      id: extensionId,
      getURL,
      ...nativeRuntime,
      onConnect: browserEvent<[PopupPort]>(),
      onMessage: {
        addListener: (listener: Listener) => {
          onMessage = listener
        },
      },
      onInstalled: { addListener: () => {} },
    },
    scripting: {
      executeScript: async ({ args: [req] }: {
        args: [FormRequest | { phase: string }]
        target: { tabId: number }
      }) => {
        if ('phase' in req) {
          if (req.phase === 'begin') {
            const options = {
              challenge: 'AAECAwQFBgcICQoLDA0ODw',
              rp: { id: 'shop.test', name: 'Fixture Shop' },
              user: { id: 'AQ', name: 'second', displayName: 'Second account' },
              pubKeyCredParams: [{ type: 'public-key', alg: -7 }],
            }
            return [{ frameId: 0, result: JSON.stringify(options) }]
          }
          return [{ frameId: 0, result: req.phase === 'check' ? 'ready' : null }]
        }
        formModes.push(req.mode)
        const plan = { nonce: formNonce, fields: ['username'] }
        if (req.mode === 'inspect') return [{ frameId: 0, result: { ...plan, values: { username: 'second' } } }]
        if (req.mode === 'save' && req.nonce === formNonce) {
          return [{ frameId: 0, result: { ...plan, values: { username: 'second', password: 'synthetic' } } }]
        }
        return [{ frameId: 0, result: plan }]
      },
    },
    windows: {
      onRemoved: { addListener: () => {} },
      onFocusChanged: browserEvent<[number]>(),
    },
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
    if (!oneShotRequest(request.op)) {
      const { response, port } = openPopup(request)
      return response.finally(port.disconnect)
    }
    const receive = onMessage
    assert.ok(receive)
    return new Promise<View>((resolve) => {
      assert.equal(receive(request, popupSender, resolve), true)
    })
  }

  function openPopup(request: Request) {
    const response = Promise.withResolvers<View>()
    const onDisconnect = browserEvent<[]>()
    const port: PopupPort = {
      name: requestPort,
      sender: popupSender,
      onMessage: browserEvent<[Request]>(),
      onDisconnect,
      postMessage: response.resolve,
      disconnect: () => onDisconnect.dispatch(),
    }
    assert.equal(browser.runtime.onConnect.dispatch(port), 1)
    assert.equal(port.onMessage.dispatch(request), 1)
    return { response: response.promise, port }
  }

  async function optInPrivateWindow(site: Request['site'] = {}) {
    activeTab = privateTab
    const view = await send({ op: 'site', target: privateTab, site: { ...site, privateMode: true } })
    assert.equal(view.error, undefined)
    assert.equal(view.site?.privateMode, true)
  }

  beforeEach(() => {
    activeTab = loginTab
    session.clear()
    session.set('token', 'synthetic')
    nativeOps.length = 0
    nativeFixture.ports.length = 0
    nativeFixture.oneShots.length = 0
    formModes.length = 0
  })

  test('returns a View on the popup port and uses a native port for its search', async () => {
    const view = await send({ op: 'read' })

    assert.equal(view.paired, true)
    assert.equal(view.ready, true)
    assert.deepEqual(view.entries, entries)
    assert.deepEqual(nativeFixture.ports, [{
      host: 'local.vaulta.connector',
      requests: [{ op: 'search', token: 'synthetic', url: 'https://shop.test', lifetime: true }],
      disconnected: true,
    }])
    assert.ok(nativeFixture.oneShots.length > 0)
    for (const message of nativeFixture.oneShots) {
      assert.deepEqual(message, {
        host: 'local.vaulta.connector',
        request: { op: 'status', token: 'synthetic' },
      })
    }
  })

  test('reloading the same tab cancels its pending native search', { timeout: 4000 }, async () => {
    const requested = Promise.withResolvers<void>()
    const reply = Promise.withResolvers<unknown>()
    searchGate = { started: requested.resolve, reply: reply.promise }
    try {
      const view = send({ op: 'read', target: loginTab })
      await requested.promise
      assert.equal(nativeFixture.ports[0]?.disconnected, false)
      browser.tabs.onUpdated.dispatch(loginTab.id, { status: 'loading' })
      assert.deepEqual(await view, {
        paired: false, ready: false, error: 'Request stopped. Check the app, visible fields and active tab.',
      })
      assert.equal(nativeFixture.ports[0]?.disconnected, true)
    } finally {
      reply.resolve({ ok: true, entries })
      searchGate = undefined
    }
  })

  test('D06 closing the popup cancels its pending save and allows a freshly reviewed retry', { timeout: 4000 }, async () => {
    const target = loginTab
    const username = 'second'
    const review = await send({ op: 'review', target, username })
    assert.ok(review.nonce)
    const originalHistory = session.get('history')
    const started = Promise.withResolvers<void>()
    const reply = Promise.withResolvers<unknown>()
    saveGate = { started: started.resolve, reply: reply.promise }
    try {
      const pending = openPopup({ op: 'save', target, username, nonce: review.nonce })
      let responded = false
      void pending.response.then(() => { responded = true })
      await started.promise
      const save = nativeFixture.ports.find((port) => port.requests[0]?.op === 'save')
      assert.equal(save?.disconnected, false)
      pending.port.disconnect()
      await new Promise<void>((resolve) => setImmediate(resolve))
      assert.equal(save?.disconnected, true)
      reply.resolve({ ok: true, id: 'canceled', editVersion: 'canceled-version' })
      await new Promise<void>((resolve) => setImmediate(resolve))
      assert.equal(responded, false)
      assert.deepEqual(session.get('history'), originalHistory)
    } finally {
      reply.resolve({ ok: false })
      saveGate = undefined
    }
    const fresh = await send({ op: 'review', target, username })
    assert.ok(fresh.nonce)
    const saved = await send({ op: 'save', target, username, nonce: fresh.nonce })
    assert.equal(saved.editVersion, 'fixture-version')
    assert.equal(nativeOps.filter((op) => op === 'save').length, 2)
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

  test('D16 allows fill only in the opted-in private window', async () => {
    await optInPrivateWindow()
    const filled = await send({ op: 'login', target: privateTab, id: 'second' })
    assert.equal(filled.error, undefined)
    assert.ok(nativeOps.includes('fill'))
    assert.deepEqual(formModes.filter((mode) => mode === 'login'), ['login', 'login'])

    activeTab = { ...privateTab, id: 9, windowId: 3 }
    nativeOps.length = 0
    const blocked = await send({ op: 'login', target: activeTab, id: 'second' })
    assert.ok(blocked.error)
    assert.equal(nativeOps.includes('fill'), false)
  })

  test('D16 blocks save review in an opted-in private window', async () => {
    await optInPrivateWindow()
    const reviewed = await send({ op: 'review', target: privateTab })
    assert.equal(reviewed.nonce, undefined, 'Private review must not issue a save nonce')
    assert.equal(formModes.includes('save'), false)
    assert.equal(nativeOps.includes('save'), false)
  })

  test('D16 blocks native save even with an explicit save preference in an opted-in private window', async () => {
    await optInPrivateWindow({ save: true })
    const saved = await send({ op: 'save', target: privateTab, nonce: formNonce, username: 'second' })
    assert.equal(nativeOps.includes('save'), false, 'Private save reached Native Messaging')
    assert.ok(saved.error)
  })

  test('D16 blocks native passkey creation in an opted-in private window', async () => {
    await send({ op: 'passkeyCreate', target: loginTab })
    assert.ok(nativeOps.includes('passkeyCreate'), 'The passkey fixture must reach Native Messaging')

    await optInPrivateWindow()
    nativeOps.length = 0
    const created = await send({ op: 'passkeyCreate', target: privateTab })
    assert.equal(nativeOps.includes('passkeyCreate'), false, 'Private passkey creation reached Native Messaging')
    assert.ok(created.error)
  })

  test('cancels ordinary-window passkey registration when focus changes during the readiness check', async ({ mock }) => {
    const otherTab = { ...loginTab, id: 9 }
    const checkStarted = Promise.withResolvers<{ tabId: number; ready: boolean }>()
    const releaseCheck = Promise.withResolvers<void>()
    const { executeScript } = browser.scripting
    mock.method(browser.scripting, 'executeScript', async (script: Parameters<typeof executeScript>[0]) => {
      const frames = await executeScript(script)
      const [request] = script.args
      if ('phase' in request && request.phase === 'check') {
        // Hold the page's ready result in flight while the browser changes tabs.
        checkStarted.resolve({ tabId: script.target.tabId, ready: frames[0]?.result === 'ready' })
        await releaseCheck.promise
      }
      return frames
    })

    const registration = send({ op: 'passkeyCreate', target: loginTab })
    const check = await Promise.race([checkStarted.promise, registration.then(() => undefined)])
    const focusedAtCheck = activeTab
    const nativeStartedAtCheck = nativeOps.includes('passkeyCreate')
    activeTab = otherTab
    releaseCheck.resolve()
    const created = await registration

    assert.deepEqual(check, { tabId: loginTab.id, ready: true }, 'The approved tab must report ready')
    assert.equal(focusedAtCheck, loginTab)
    assert.equal(nativeStartedAtCheck, false)
    assert.equal(
      nativeOps.includes('passkeyCreate'),
      false,
      `Native passkeyCreate was called for approved tab ${loginTab.id} after focus moved to tab ${otherTab.id}`,
    )
    assert.ok(created.error)
  })

  test('D16 allows save review and native save in an ordinary window', async () => {
    const reviewed = await send({ op: 'review', target: loginTab })
    assert.equal(reviewed.error, undefined)
    assert.equal(reviewed.nonce, formNonce)

    const saved = await send({ op: 'save', target: loginTab, nonce: reviewed.nonce, username: 'second' })
    assert.equal(saved.error, undefined)
    assert.equal(saved.editVersion, 'fixture-version')
    assert.equal(nativeOps.filter((op) => op === 'save').length, 1)
  })
})

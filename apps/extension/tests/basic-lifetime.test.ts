import test from 'node:test'
import assert from 'node:assert/strict'
import { matchesChallenge } from '../lib/basic'

function event<Args extends unknown[]>() {
  const listeners = new Set<(...args: Args) => void>()
  return {
    addListener: (listener: (...args: Args) => void) => listeners.add(listener),
    removeListener: (listener: (...args: Args) => void) => listeners.delete(listener),
    emit: (...args: Args) => listeners.forEach((listener) => listener(...args)),
    get size() {
      return listeners.size
    },
  }
}

test('closing a Basic Auth tab or stopping its request cancels the active approval', async (t) => {
  type Challenge = Parameters<typeof matchesChallenge>[1] & { requestId: string }
  const auth = event<[Challenge, (reply: unknown) => void]>()
  const errors = event<[{ requestId: string }]>()
  const updated = event<[number, { url?: string }]>()
  const removed = event<[number]>()
  Object.assign(globalThis, {
    browser: {
      runtime: { id: 'synthetic-extension' },
      permissions: { contains: async () => true },
      tabs: { onUpdated: updated, onRemoved: removed },
      webRequest: { onAuthRequired: auth, onErrorOccurred: errors },
    },
  })
  const { nextBasic, cancelBasic } = await import('../lib/challenge')
  t.after(() => {
    cancelBasic()
    Reflect.deleteProperty(globalThis, 'browser')
  })
  const url = 'https://shop.test/login'
  const target = { id: 7, active: true, incognito: false, url }
  for (const cancel of [() => removed.emit(7), () => errors.emit({ requestId: 'fixture' })]) {
    const approval = Promise.withResolvers<AbortSignal>()
    await nextBasic(target, (_, signal) => {
      approval.resolve(signal)
      return new Promise((_, reject) => {
        signal.addEventListener('abort', () => reject(signal.reason), { once: true })
      })
    })
    const reply = new Promise((resolve) => {
      auth.emit({
        type: 'main_frame', frameId: 0, tabId: 7, isProxy: false, requestId: 'fixture',
        scheme: 'basic', url, challenger: { host: 'shop.test', port: 443 },
      }, resolve)
    })
    const signal = await approval.promise
    removed.emit(8)
    errors.emit({ requestId: 'other' })
    assert.equal(signal.aborted, false)
    cancel()
    assert.equal(signal.aborted, true)
    assert.deepEqual(await reply, { cancel: true })
    assert.equal(auth.size + updated.size + removed.size + errors.size, 0)
  }
})

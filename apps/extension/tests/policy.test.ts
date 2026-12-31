import test from 'node:test'
import assert from 'node:assert/strict'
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

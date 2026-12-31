import { strict as assert } from 'node:assert'
import { test } from 'node:test'
import { installChromeExtension, triggerBrowserAction } from './chrome.mjs'

function stubContext(result) {
  const calls = []
  const session = {
    async send(method, params) {
      calls.push([method, params])
      if (result instanceof Error) throw result
      return result
    },
    async detach() {
      calls.push('detach')
    },
  }
  const context = { browser: () => ({ newBrowserCDPSession: async () => session }) }
  return { context, calls }
}

test('Chrome installs the isolated extension over the browser session', async () => {
  const { context, calls } = stubContext({ id: 'expected' })
  await installChromeExtension(context, '/tmp/test/extension', 'expected')
  assert.deepEqual(calls, [
    ['Extensions.loadUnpacked', { path: '/tmp/test/extension' }],
    'detach',
  ])
})

test('Chrome rejects a different ID before proceeding to the popup', async () => {
  const { context, calls } = stubContext({ id: 'other' })
  await assert.rejects(installChromeExtension(context, '/tmp/test/extension', 'expected'), {
    message: /unexpected Chrome extension ID/,
  })
  assert.equal(calls.at(-1), 'detach')
})

test('Chrome installation failure closes the CDP session and propagates', async () => {
  const { context, calls } = stubContext(new Error('installation refused'))
  await assert.rejects(installChromeExtension(context, '/tmp/test/extension', 'expected'), /refused/)
  assert.equal(calls.at(-1), 'detach')
})

const url = 'https://shop.test/login'
const tab = { type: 'tab', url, targetId: 'fixture' }

test('the browser action targets the fixture tab, never the page or a different tab', async () => {
  const { context, calls } = stubContext({
    targetInfos: [
      { ...tab, type: 'page', targetId: 'page' },
      { ...tab, url: 'https://other.test/', targetId: 'other' },
      tab,
    ],
  })
  await triggerBrowserAction(context, 'expected', url)
  assert.deepEqual(calls, [
    ['Target.getTargets', { filter: [{}] }],
    ['Extensions.triggerAction', { id: 'expected', targetId: 'fixture' }],
    'detach',
  ])
})

test('missing or ambiguous fixture tab cannot grant activeTab', async () => {
  for (const targetInfos of [[], [tab, { ...tab, targetId: 'another' }]]) {
    const { context, calls } = stubContext({ targetInfos })
    await assert.rejects(triggerBrowserAction(context, 'expected', url), /fixture tab/)
    assert.deepEqual(calls, [['Target.getTargets', { filter: [{}] }], 'detach'])
  }
})

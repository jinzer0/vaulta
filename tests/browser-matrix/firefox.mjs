import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { writeFileSync } from 'node:fs'
import { strict as assert } from 'node:assert'
import { setTimeout as sleep } from 'node:timers/promises'

// Use the stock browser's WebDriver BiDi server so the test exercises the
// actual Gecko extension implementation, without a patched browser or driver.
export async function firefox({ profile, exe, extension, env, exercise, html, hostname }) {
  writeFileSync(
    profile + '/user.js',
    [
      'user_pref("datareporting.policy.dataSubmissionEnabled", false);',
      'user_pref("browser.startup.page", 0);',
      'user_pref("toolkit.telemetry.enabled", false);',
    ].join('\n'),
  )
  const child = spawn(
    exe,
    ['-headless', '-no-remote', '-profile', profile, '--remote-debugging-port', '0', 'about:blank'],
    { env },
  )
  const exited = once(child, 'exit')
  let socket
  const watchdog = setTimeout(() => child.kill(), 60000)
  try {
    const addr = await new Promise((resolve, reject) => {
      child.once('error', reject)
      child.once('exit', () => reject(Error('Firefox startup failed')))
      for (const out of [child.stdout, child.stderr])
        out.on('data', (data) => {
          const url = data.toString().match(/WebDriver BiDi listening on (ws:\/\/127\.0\.0\.1:\d+)/)
          if (url) resolve(url[1])
        })
    })
    socket = new WebSocket(addr + '/session')
    await once(socket, 'open')
    let id = 0
    const pending = new Map()
    const call = (method, params = {}) =>
      new Promise((resolve, reject) => {
        const key = ++id
        const timer = setTimeout(() => reject(Error('BiDi timeout: ' + method)), 10000)
        pending.set(key, (reply) => {
          clearTimeout(timer)
          pending.delete(key)
          if (reply.type === 'success') resolve(reply.result)
          else reject(Error(method + ' failed: ' + reply.error + ' ' + reply.message))
        })
        socket.send(JSON.stringify({ id: key, method, params }))
      })
    socket.onmessage = ({ data }) => {
      const reply = JSON.parse(data)
      if (reply.id) return pending.get(reply.id)?.(reply)
      if (reply.method === 'network.beforeRequestSent' && reply.params.isBlocked) {
        void call('network.provideResponse', {
          request: reply.params.request.request,
          statusCode: 200,
          headers: [{ name: 'Content-Type', value: { type: 'string', value: 'text/html' } }],
          body: { type: 'string', value: html },
        })
      }
    }
    const { capabilities } = await call('session.new', { capabilities: { alwaysMatch: {} } })
    assert.equal(capabilities.acceptInsecureCerts, false)
    const tabs = async () => (await call('browsingContext.getTree')).contexts
    const page = (await tabs())[0].context
    await call('session.subscribe', { events: ['network.beforeRequestSent'] })
    await call('network.addIntercept', {
      phases: ['beforeRequestSent'],
      urlPatterns: [{ type: 'pattern', hostname }],
    })
    await call('browsingContext.navigate', {
      context: page,
      url: 'https://' + hostname + '/login',
      wait: 'complete',
    })
    const addon = await call('webExtension.install', {
      extensionData: { type: 'path', path: extension },
    })
    assert.equal(addon.extension, 'vaulta@vaulta.local')
    let popup
    for (let i = 0; i < 50 && !popup; i++) {
      await sleep(100)
      popup = (await tabs()).find((t) =>
        /^moz-extension:\/\/[^/]+\/popup\.html$/.test(t.url),
      )?.context
    }
    assert.ok(popup, 'Firefox popup unavailable')
    await exercise(async () => {
      const response = await call('script.evaluate', {
        target: { context: page },
        expression: 'document.title',
        awaitPromise: false,
      })
      assert.equal(response.type, 'success')
      return response.result.value
    })
    await call('webExtension.uninstall', { extension: addon.extension })
    await call('session.end')
  } finally {
    clearTimeout(watchdog)
    socket?.close()
    if (child.exitCode === null && child.signalCode === null) child.kill()
    await exited
  }
}

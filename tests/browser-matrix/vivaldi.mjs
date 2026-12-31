import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { setTimeout as sleep } from 'node:timers/promises'
export async function vivaldi({ exe, env, extension, profile, html, exercise, id, hostname }) {
  const child = spawn(
    exe,
    [
      '--headless=new',
      '--disable-background-networking',
      '--disable-sync',
      '--disable-component-update',
      '--no-first-run',
      '--no-default-browser-check',
      '--use-mock-keychain',
      '--user-data-dir=' + profile,
      '--remote-debugging-port=0',
      '--load-extension=' + extension,
      'about:blank',
    ],
    { env },
  )
  const exited = once(child, 'exit')
  const watchdog = setTimeout(() => child.kill(), 50000)
  let socket
  try {
    const addr = await new Promise((resolve, reject) => {
      child.on('exit', () => reject(Error('Vivaldi closed')))
      child.on('error', reject)
      child.stderr.on('data', (buf) => {
        const url = String(buf).match(/DevTools listening on (ws:\/\/127\.0\.0\.1:\d+)/)
        if (url) resolve(url[1].replace('ws:', 'http:'))
      })
    })
    // Playwright's persistent launcher stalled on Vivaldi's internal UI.
    // Attach only to the fixture tab with a loopback DevTools connection.
    let page
    for (let i = 0; i < 80 && !page; i++) {
      await sleep(100)
      const tabs = await (await fetch(addr + '/json/list')).json()
      if (
        tabs.some(
          (t) =>
            t.type === 'service_worker' && t.url === 'chrome-extension://' + id + '/background.js',
        )
      )
        page = tabs.find((t) => t.type === 'page' && t.url === 'about:blank')
    }
    if (!page) throw Error('Vivaldi extension or tab unavailable')
    socket = new WebSocket(page.webSocketDebuggerUrl)
    await once(socket, 'open')
    let next = 0
    const send = (method, params) => socket.send(JSON.stringify({ id: ++next, method, params }))
    socket.onmessage = (event) => {
      const reply = JSON.parse(event.data)
      if (reply.method === 'Fetch.requestPaused')
        send('Fetch.fulfillRequest', {
          requestId: reply.params.requestId,
          responseCode: 200,
          responseHeaders: [{ name: 'Content-Type', value: 'text/html' }],
          body: Buffer.from(html).toString('base64'),
        })
      if (reply.error) console.error('Vivaldi fixture command failed', reply.error.code)
    }
    send('Fetch.enable', { patterns: [{ urlPattern: 'https://' + hostname + '/*' }] })
    send('Page.navigate', { url: 'https://' + hostname + '/login' })
    await exercise(async () => {
      const tabs = await (await fetch(addr + '/json/list')).json()
      return tabs.find((t) => t.id === page.id)?.title
    })
  } finally {
    clearTimeout(watchdog)
    socket?.close()
    child.kill()
    await exited
  }
}

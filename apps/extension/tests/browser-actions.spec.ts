import { chromium, expect, test, type CDPSession } from '@playwright/test'
import { cpSync, readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { installNativeFixture, type NativeFixture } from './native-fixture'

test.beforeEach(({ browserName }) => {
  test.skip(browserName !== 'chromium', 'Chromium MV3 extension action API')
})

function launch(extension: string) {
  return chromium.launchPersistentContext('', {
    channel: 'chromium',
    headless: true,
    args: ['--disable-extensions-except=' + extension, '--load-extension=' + extension],
  })
}

// Toolbar popups are separate CDP targets, outside Playwright's context.pages().
async function popupInput(browser: CDPSession, targetId: string) {
  const { sessionId } = await browser.send('Target.attachToTarget', { targetId })
  let id = 0
  return async (method: string, params: object) => {
    const message = JSON.stringify({ id: ++id, method, params })
    const result = new Promise<unknown>((resolve, reject) => {
      const listener = (event: { sessionId: string; message: string }) => {
        if (event.sessionId !== sessionId) return
        const reply = JSON.parse(event.message)
        if (reply.id !== id) return
        browser.off('Target.receivedMessageFromTarget', listener)
        if (reply.error) reject(Error(reply.error.message))
        else resolve(reply.result)
      }
      browser.on('Target.receivedMessageFromTarget', listener)
    })
    await browser.send('Target.sendMessageToTarget', { sessionId, message })
    return result
  }
}

test('registered shortcut action grants activeTab and popup keyboard selection fills only the chosen login', async () => {
  const context = await launch(resolve('.output/chrome-mv3'))
  try {
    const worker = context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'))
    const page = context.pages()[0]!
    await page.route('**/*', (route) =>
      route.fulfill({
        contentType: 'text/html',
        body: '<form><input name=username><input type=password></form>',
      }),
    )
    await page.goto('https://shop.test/login')
    const command = await worker.evaluate(async () => {
      const api = Reflect.get(globalThis, 'chrome')
      const env = globalThis as typeof globalThis & {
        nativeFixture: NativeFixture<Record<string, unknown> & { op: string }>
      }
      await api.storage.session.set({ token: 'synthetic' })
      const reply: typeof env.nativeFixture.reply = (_, request) => {
        if (request.token !== 'synthetic') return { ok: false }
        if (request.op === 'status') return { ok: true, paired: true, locked: false }
        if (request.url !== 'https://shop.test') return { ok: false }
        if (request.op === 'search')
          return {
            ok: true,
            entries: [
              { id: '1', title: 'Shop', username: 'first' },
              { id: '2', title: 'Shop', username: 'second' },
            ],
          }
        if (request.op !== 'fill') return { ok: false }
        const username = request.id === '2' ? 'second' : 'first'
        return { ok: true, fields: { username, password: 'sample-' + username } }
      }
      env.nativeFixture = { reply }
      return {
        commands: await api.commands.getAll(),
        suggested: api.runtime.getManifest().commands._execute_action.suggested_key.default,
        hosts: api.runtime.getManifest().host_permissions,
      }
    })
    await worker.evaluate(installNativeFixture, undefined)
    expect(command.hosts).toBeUndefined()
    expect(command.suggested).toBe('Alt+Shift+L')
    expect(command.commands).toContainEqual(
      expect.objectContaining({ name: '_execute_action', shortcut: expect.stringMatching(/L$/i) }),
    )
    const activeUrl = () =>
      worker.evaluate(
        async () => (await Reflect.get(globalThis, 'chrome').tabs.query({ active: true }))[0].url,
      )
    expect(await activeUrl()).toBeUndefined()
    const browser = await context.browser()!.newBrowserCDPSession()
    const targets = async () =>
      (await browser.send('Target.getTargets', { filter: [{}] })).targetInfos
    const tab = (await targets()).find((t) => t.type === 'tab' && t.url === page.url())!
    // Invoke the action behind _execute_action. Page key events cannot drive browser accelerators.
    await browser.send('Extensions.triggerAction', {
      id: new URL(worker.url()).host,
      targetId: tab.targetId,
    })
    await expect.poll(activeUrl).toBe(page.url())
    const popup = async () =>
      (await targets()).find(
        (t) => t.type === 'page' && t.url === new URL('popup.html', worker.url()).href,
      )
    await expect.poll(popup).toBeDefined()
    const send = await popupInput(browser, (await popup())!.targetId)
    await expect
      .poll(() =>
        send('Runtime.evaluate', {
          expression: 'document.activeElement.matches("input[type=search]:enabled")',
        }),
      )
      .toMatchObject({ result: { value: true } })
    await send('Input.insertText', { text: 'second' })
    await send('Input.dispatchKeyEvent', {
      type: 'keyDown',
      key: 'Enter',
      code: 'Enter',
      windowsVirtualKeyCode: 13,
    })
    await expect(page.locator('[name=username]')).toHaveValue('second')
    await expect(page.locator('[type=password]')).toHaveValue('sample-second')
    await page.goto('https://other.test/')
    await expect.poll(activeUrl).toBeUndefined()
  } finally {
    await context.close()
  }
})

test('editable menu listener rejects unsafe clicks and opening a popup alone grants no tab access', async ({}, info) => {
  const extension = info.outputPath('extension')
  cpSync(resolve('.output/chrome-mv3'), extension, { recursive: true })
  const workerPath = resolve(extension, 'background.js')
  // Retain the actual listener while still registering it with Chromium. No extra permissions.
  writeFileSync(
    workerPath,
    `
    const create = chrome.contextMenus.create.bind(chrome.contextMenus)
    chrome.contextMenus.create = (options, ...args) => {
      globalThis.installedMenu = options
      return create(options, ...args)
    }
    const clicks = chrome.contextMenus.onClicked
    const register = clicks.addListener.bind(clicks)
    clicks.addListener = (listener) => {
      globalThis.clickMenu = listener
      register(listener)
    }
    const open = chrome.action.openPopup.bind(chrome.action)
    globalThis.opens = 0
    chrome.action.openPopup = (...args) => {
      globalThis.opens++
      return open(...args)
    }
  ;` + readFileSync(workerPath, 'utf8'),
  )
  const context = await launch(extension)
  try {
    const worker = context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'))
    await expect
      .poll(() => worker.evaluate(() => Reflect.get(globalThis, 'installedMenu')))
      .toMatchObject({
        id: 'open',
        contexts: ['editable'],
        documentUrlPatterns: ['https://*/*'],
      })
    const page = context.pages()[0]!
    await page.route('**/*', (route) =>
      route.fulfill({ contentType: 'text/html', body: '<input>' }),
    )
    await page.goto('https://shop.test/')
    const click = (valid: boolean) =>
      worker.evaluate(async (valid) => {
        const api = Reflect.get(globalThis, 'chrome')
        const [tab] = await api.tabs.query({ active: true })
        const listener = Reflect.get(globalThis, 'clickMenu')
        const info = {
          menuItemId: 'open',
          frameId: 0,
          editable: true,
          pageUrl: 'https://shop.test/',
        }
        const source = { ...tab, url: info.pageUrl }
        if (valid) await listener(info, source)
        else {
          await listener({ ...info, menuItemId: 'other' }, source)
          await listener({ ...info, frameId: 2 }, source)
          await listener({ ...info, editable: false }, source)
          const insecure = 'http://shop.test/'
          await listener({ ...info, pageUrl: insecure }, { ...source, url: insecure })
          await listener(info, { ...source, active: false })
          await listener(info, { ...source, url: 'https://other.test/' })
        }
        return Reflect.get(globalThis, 'opens')
      }, valid)
    expect(await click(false)).toBe(0)
    expect(await click(true)).toBe(1)
    await expect
      .poll(() =>
        worker.evaluate(async () => {
          const api = Reflect.get(globalThis, 'chrome')
          return (await api.runtime.getContexts({ contextTypes: ['POPUP'] })).length
        }),
      )
      .toBe(1)
    expect(
      await worker.evaluate(
        async () => (await Reflect.get(globalThis, 'chrome').tabs.query({ active: true }))[0].url,
      ),
    ).toBeUndefined()
  } finally {
    await context.close()
  }
})

// No incognito preference is changed. Exercise the real onRemoved event in
// headless Chromium with synthetic private keys belonging to a disposable window.
test('closing a Chromium window clears only its private grants, restrictions and choice', async () => {
  const context = await launch(resolve('.output/chrome-mv3'))
  try {
    const worker = context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'))
    const retained = await worker.evaluate(async () => {
      const api = Reflect.get(globalThis, 'chrome')
      const { id } = await api.windows.create({ focused: false, url: 'about:blank' })
      const prefix = 'private:' + id + ':'
      const keep = [
        'private:' + id + '0:choice',
        'rule:private:' + id + '0:https://shop.test',
        'history',
      ]
      const clear = [
        prefix + 'choice',
        prefix + 'https://shop.test',
        'rule:' + prefix + 'https://shop.test',
      ]
      await api.storage.session.set(
        Object.fromEntries([...keep, ...clear].map((key) => [key, true])),
      )
      await api.windows.remove(id)
      return keep.sort()
    })
    await expect
      .poll(() =>
        worker.evaluate(async () => {
          const api = Reflect.get(globalThis, 'chrome')
          return Object.keys(await api.storage.session.get(null)).sort()
        }),
      )
      .toEqual(retained)
  } finally {
    await context.close()
  }
})

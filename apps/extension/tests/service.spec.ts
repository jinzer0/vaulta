import { chromium, expect, test, type Page } from '@playwright/test'
import { execFileSync, spawn } from 'node:child_process'
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { once } from 'node:events'
import { resolve } from 'node:path'
import { createInterface } from 'node:readline'
import { localRP } from './passkeys-service'

const popupUrl = 'chrome-extension://nogghgfkkepcmjpkgckkhjnofnnknmpg/'
const origin = 'https://shop.example.org'

type Harness = {
  popup: Page
  page: Page
  click: (name: string, account?: string) => Promise<void>
  next: (op: string) => Promise<void>
  restart: (mode?: 'reopen' | 'backup') => Promise<void>
  pair: () => Promise<void>
}

async function withService(run: (harness: Harness) => Promise<void>) {
  test.setTimeout(90000)
  const root = mkdtempSync('/tmp/vaulta-service-')
  const env = { ...process.env, VAULTA_RUNTIME_DIR: root + '/ipc' }
  const profile = root + '/profile'
  const extension = root + '/extension'
  try {
    execFileSync('swiftc', [
      '-I',
      '../macos/Sources/vault_ffiFFI',
      '-L',
      '../../target/debug',
      '-lvault_ffi',
      '../macos/Sources/VaultBridge/vault_ffi.swift',
      'tests/ServiceFixture.swift',
      '-o',
      root + '/service',
    ])
    cpSync(resolve('../../target/debug/native-host'), root + '/native-host')
    mkdirSync(profile + '/NativeMessagingHosts', { recursive: true })
    writeFileSync(
      profile + '/NativeMessagingHosts/local.vaulta.connector.json',
      JSON.stringify({
        name: 'local.vaulta.connector',
        type: 'stdio',
        description: 'Synthetic',
        path: root + '/native-host',
        allowed_origins: [popupUrl],
      }),
    )
    cpSync(resolve('.output/chrome-mv3'), extension, { recursive: true })
    const manifest = JSON.parse(readFileSync(extension + '/manifest.json', 'utf8'))
    manifest.host_permissions = ['https://shop.example.org/*']
    writeFileSync(extension + '/manifest.json', JSON.stringify(manifest))
    const context = await chromium.launchPersistentContext(profile, {
      env: { ...env, HOME: root, CFFIXED_USER_HOME: root },
      headless: true,
      channel: 'chromium',
      args: ['--disable-extensions-except=' + extension, '--load-extension=' + extension],
    })
    let service = spawn(root + '/service', [], { env })
    let lines = createInterface({ input: service.stdout })[Symbol.asyncIterator]()
    const next = async (op?: string) => {
      if (op) service.stdin.write(op + '\n')
      expect((await lines.next()).value, op ?? 'startup').toBe('ready')
    }
    const restart = async (mode: 'reopen' | 'backup' = 'reopen') => {
      const stopped = once(service, 'exit')
      service.stdin.end()
      const [code] = await stopped
      expect(code).toBe(0)
      service = spawn(root + '/service', [mode], { env })
      lines = createInterface({ input: service.stdout })[Symbol.asyncIterator]()
      await next()
    }
    try {
      await next()
      const popup = context.pages()[0]!
      const page = await context.newPage()
      const click = async (name: string, account?: string) => {
        const group = account
          ? popup.locator('section').filter({ has: popup.getByText(account, { exact: true }) })
          : popup
        const button = group.getByRole('button', { name, exact: true })
        await expect(button).toBeEnabled()
        await button.evaluate((b) => (b as HTMLButtonElement).click())
      }
      const pair = async () => {
        await click('Pair with Mac app')
        await next('pair')
        await next('search')
        await expect(popup.getByText('Connected', { exact: true })).toBeVisible()
      }
      await run({ popup, page, click, next, restart, pair })
    } finally {
      service.stdin.end()
      await context.close()
      if (service.exitCode == null) service.kill()
    }
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
}

// Run explicitly on macOS after building native-host and the Swift bridge.
if (process.env.VAULTA_TEST_SERVICE === '1') {
  for (const algorithm of [-7, -8]) {
    test(`passkeys verify with local RP before and after KDBX export (COSE ${algorithm})`, async () => {
      await withService(async ({ popup, page, click, next, pair, restart }) => {
        const requestRP = await localRP(page, origin, algorithm)
        const connect = async () => {
          await pair()
          await popup.getByText('Passkeys · experimental').evaluate((e) => (e as HTMLElement).click())
        }
        let attempt = 0
        const ceremony = async (create: boolean, approved: boolean) => {
          await click(create ? 'Register passkey' : 'Sign in with passkey')
          if (approved) await next(create ? 'passkeyCreate' : 'passkeyGet')
          await expect(page.locator('output')).toHaveText((approved ? 'Verified ' : 'Denied ') + ++attempt)
          await next('idle')
        }
        await popup.goto(popupUrl + 'popup.html')
        await connect()
        await ceremony(true, true)
        await ceremony(false, true)
        await next('export-passkeys')
        await next('delete-passkey')
        await ceremony(false, false)
        await restart('backup')
        await popup.reload()
        await expect(popup.getByText('Unavailable')).toBeVisible()
        await click('Disconnect')
        await connect()
        for (const other of ['unrelated.test', 'example.org']) {
          requestRP(other)
          await ceremony(false, false)
        }
        requestRP()
        await ceremony(false, true)
      })
    })
  }

  test('built Chromium extension → Rust native host → app VaultService', async () => {
    await withService(async ({ popup, page, click, next, pair }) => {
      // Change only the ephemeral test profile, through the browser's own UI.
      await popup.goto('chrome://password-manager/settings')
      const saving = popup.locator('[pref-key="credentials_enable_service"]').getByRole('switch')
      await expect(saving).toBeVisible()
      if (await saving.isChecked()) await saving.click()
      await expect(saving).not.toBeChecked()
      await popup.reload()
      await expect(saving).not.toBeChecked()
      const password = page.locator('input[type=password]')
      const html =
        readFileSync('tests/passkeys-rp.html', 'utf8') +
        '<form><input name=username><input type=password><input autocomplete=one-time-code></form>'
      await page.route('**/*', (route) => route.fulfill({ contentType: 'text/html', body: html }))
      await page.goto('https://shop.example.org/login')
      await popup.goto(popupUrl + 'popup.html')
      await pair()
      await click('Fill login')
      await next('fill')
      await expect(password).toHaveValue('sample')
      await click('Fill OTP')
      await next('fill')
      await expect(page.locator('input').last()).toHaveValue(/^\d{6}$/)
      await click('Generate & insert password')
      await next('generate')
      await expect(popup.getByRole('status')).toContainText('Inserted')
      const generated = await password.inputValue()
      expect(generated.length).toBe(24)
      await click('Update Shop')
      await click('Confirm save')
      await next('save')
      await expect(popup.getByRole('status')).toHaveText('Saved in Vaulta.')
      // A second update must use the revision returned by the first.
      await click('Update Shop')
      await click('Confirm save')
      await next('save')
      await expect(popup.getByRole('status')).toHaveText('Saved in Vaulta.')
      await password.fill('')
      await click('Fill login')
      await next('fill')
      await expect(popup.getByRole('status')).toHaveText('Filled.')
      expect((await password.inputValue()) === generated).toBe(true)
      await popup.getByText('Passkeys · experimental').evaluate((e) => (e as HTMLElement).click())
      for (const [label, op] of [
        ['Register passkey', 'passkeyCreate'],
        ['Sign in with passkey', 'passkeyGet'],
      ] as const) {
        await page.reload()
        await click(label)
        await next(op)
        await expect(page.locator('output')).toHaveText('Received')
      }
      // Registering the passkey advanced the vault revision. A stale account
      // suggestion must not overwrite the original password.
      await click('Fill login')
      await next('fill')
      await expect(popup.getByRole('status')).toHaveText('Filled.')
      await password.fill('synthetic-stale-change')
      await click('Update Shop')
      await click('Confirm save')
      await next('save')
      await expect(popup.getByRole('status')).toContainText('Reopen')
      await click('Fill login')
      await next('fill')
      await expect(popup.getByRole('status')).toHaveText('Filled.')
      expect((await password.inputValue()) === generated).toBe(true)
      await password.fill('')
      await click('Fill login')
      await next('lock')
      await expect(popup.getByText('Unavailable')).toBeVisible()
      await expect(password).toHaveValue('')
      await expect(popup.getByText('Shop', { exact: true })).toHaveCount(0)
      await popup.goto('chrome://password-manager/settings')
      await expect(saving).not.toBeChecked()
    })
  })

  test('confirmed signup and changed passwords survive independent KDBX reopens', async () => {
    await withService(async ({ page, popup, pair, next, click, restart }) => {
      const current = '<input type=password autocomplete=current-password>'
      const fresh = '<input type=password autocomplete=new-password>'.repeat(2)
      await page.route('**/*', (route) => {
        const path = new URL(route.request().url()).pathname
        const form = path === '/signup' ? fresh : path === '/change' ? current + fresh : current
        return route.fulfill({
          contentType: 'text/html',
          body:
            '<form><input name=username ' +
            (path === '/login' ? '' : 'value=signup') +
            '>' +
            form +
            '</form>',
        })
      })
      const generate = async () => {
        await click('Generate & insert password')
        await next('generate')
        await expect(popup.getByRole('status')).toContainText('Inserted')
        const fields = page.locator('[autocomplete=new-password]')
        const value = await fields.first().inputValue()
        expect(value.length).toBe(24)
        expect((await fields.last().inputValue()) === value).toBe(true)
        return value
      }
      const old = page.locator('[autocomplete=current-password]')
      const saved = async (expected: string) => {
        await restart()
        await page.goto(origin + '/login')
        await popup.reload()
        await expect(popup.getByText('Unavailable')).toBeVisible()
        await expect(popup.getByRole('button', { name: 'Fill login' })).toHaveCount(0)
        await click('Disconnect')
        await pair()
        await expect(popup.getByRole('button', { name: 'Fill login' })).toHaveCount(2)
        await click('Fill login', 'signup')
        await next('fill')
        await expect(popup.getByRole('status')).toHaveText('Filled.')
        await expect(page.locator('[name=username]')).toHaveValue('signup')
        expect((await old.inputValue()) === expected).toBe(true)
      }
      await page.goto(origin + '/signup')
      await popup.goto(popupUrl + 'popup.html')
      await pair()
      const initial = await generate()
      await click('Save new login')
      await click('Cancel')
      await popup.reload()
      await next('search')
      await expect(popup.getByRole('button', { name: 'Fill login' })).toHaveCount(1)
      await click('Save new login')
      await click('Confirm save')
      await next('deny:save')
      await expect(popup.getByRole('status')).toContainText('Request stopped')
      await click('Save new login')
      await click('Confirm save')
      await next('save')
      await expect(popup.getByRole('status')).toHaveText('Saved in Vaulta.')
      await saved(initial)
      await page.goto(origin + '/change')
      await old.fill(initial)
      await popup.reload()
      await next('search')
      const continuation = popup.locator('section').first()
      await expect(continuation).toContainText('Continue')
      await expect(continuation).toContainText('signup')
      const changed = await generate()
      expect(changed !== initial && (await old.inputValue()) === initial).toBe(true)
      await click('Update shop.example.org')
      await click('Confirm save')
      await next('save')
      await expect(popup.getByRole('status')).toHaveText('Saved in Vaulta.')
      await saved(changed)
      await click('Fill login', 'fixture')
      await next('fill')
      await expect(old).toHaveValue('sample')
    })
  })

  test('reunlock and service restart do not resume canceled approvals', async () => {
    await withService(async ({ page, popup, pair, next, click, restart }) => {
      await page.route('**/*', (route) =>
        route.fulfill({
          contentType: 'text/html',
          body: '<form><input name=username><input type=password></form>',
        }),
      )
      await page.goto(origin + '/login')
      await popup.goto(popupUrl + 'popup.html')
      await pair()
      const password = page.locator('input[type=password]')
      const reconnect = async () => {
        await popup.reload()
        await expect(popup.getByText('Unavailable')).toBeVisible()
        await expect(popup.getByText('Shop', { exact: true })).toHaveCount(0)
        await click('Disconnect')
        await pair()
        await next('idle')
        await expect(password).toHaveValue('')
      }
      // Losing the original active tab or navigating removes the pending approval.
      await click('Fill login')
      await next('hold:fill')
      const otherTab = await page.context().newPage()
      await otherTab.route('**/*', (route) =>
        route.fulfill({
          contentType: 'text/html',
          body: '<input type=password>',
        }),
      )
      await otherTab.goto(origin + '/login')
      await next('cancel')
      await expect(popup.locator('fieldset')).toBeEnabled()
      await expect(popup.getByRole('button', { name: 'Fill login' })).toHaveCount(0)
      await expect(otherTab.locator('input')).toHaveValue('')
      await expect(password).toHaveValue('')
      await otherTab.close()
      await page.bringToFront()
      await popup.reload()
      await next('search')
      await click('Fill login')
      await next('hold:fill')
      await page.goto('https://other.example.org/login')
      await next('cancel')
      await expect(popup.locator('fieldset')).toBeEnabled()
      await expect(popup.getByRole('button', { name: 'Fill login' })).toHaveCount(0)
      await expect(password).toHaveValue('')
      await page.goto(origin + '/login')
      await popup.reload()
      await next('search')
      await click('Fill login')
      await next('relock:fill')
      await expect(popup.getByText('Unavailable')).toBeVisible()
      await reconnect()
      await click('Fill login')
      await next('fill')
      await expect(password).toHaveValue('sample')
      await password.fill('synthetic-interrupted-update')
      await click('Update Shop')
      await click('Confirm save')
      await next('hold:save')
      await restart()
      await expect(popup.getByText('Unavailable')).toBeVisible()
      await page.reload()
      await reconnect()
      await click('Fill login')
      await next('fill')
      await expect(password).toHaveValue('sample')
    })
  })

  test('lock and reopen discard a genuine fill reply already approved by VaultService', async () => {
    await withService(async ({ page, popup, pair, next, click }) => {
      await page.route('**/*', (route) =>
        route.fulfill({
          contentType: 'text/html',
          body: '<form><input name=username><input type=password></form>',
        }),
      )
      await page.goto(origin + '/login')
      // The popup's periodic status check can supersede the in-flight action.
      // Pause it so the action's own result is the completion barrier.
      const now = Date.now()
      await popup.clock.install({ time: now })
      await popup.clock.pauseAt(now + 60_000)
      await popup.goto(popupUrl + 'popup.html')
      await pair()
      const context = page.context()
      const worker = context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'))
      // Hold one real reply before the worker's fill handler can consume it.
      const held = await worker.evaluateHandle(() => {
        type Port = {
          onMessage: { addListener: (listener: (reply: unknown) => void) => void }
          onDisconnect: { addListener: (listener: () => void) => void }
          postMessage: (request: { op: string }) => void
          disconnect: () => void
        }
        const { chrome } = globalThis as typeof globalThis & {
          chrome: { runtime: { connectNative: (host: string) => Port } }
        }
        const runtime = chrome.runtime
        const connect = runtime.connectNative
        const gate = Promise.withResolvers<void>()
        const received = Promise.withResolvers<unknown>()
        runtime.connectNative = (host) => {
          const port = connect.call(runtime, host)
          if (host !== 'local.vaulta.connector') return port
          let hold = false
          return {
            postMessage(request) {
              hold = request.op === 'fill'
              if (hold) runtime.connectNative = connect
              port.postMessage(request)
            },
            onMessage: {
              addListener(listener) {
                port.onMessage.addListener((reply) => {
                  if (!hold) return listener(reply)
                  received.resolve(reply)
                  void gate.promise.then(() => listener(reply))
                })
              },
            },
            onDisconnect: {
              addListener(listener) {
                port.onDisconnect.addListener(() => {
                  if (!hold) return listener()
                  received.resolve(null)
                  void gate.promise.then(listener)
                })
              },
            },
            disconnect: () => port.disconnect(),
          }
        }
        return { received: received.promise, release: gate.resolve }
      })
      const username = page.locator('[name=username]')
      const password = page.locator('input[type=password]')
      await click('Fill login')
      await next('fill')
      expect(await held.evaluate(({ received }) => received)).toEqual({
        ok: true,
        fields: { username: 'fixture', password: 'sample' },
      })
      await expect(popup.getByText('Checking…', { exact: true })).toBeVisible()
      await expect(username).toHaveValue('')
      await expect(password).toHaveValue('')
      await next('lock-reopen')
      await held.evaluate(({ release }) => release())
      await expect(popup.getByRole('status')).toContainText('Request stopped')
      await expect(username).toHaveValue('')
      await expect(password).toHaveValue('')
      // A new popup read still uses the obsolete token until disconnected.
      await popup.reload()
      await expect(popup.getByText('Unavailable', { exact: true })).toBeVisible()
      await expect(popup.getByRole('button', { name: 'Fill login' })).toHaveCount(0)
      await click('Disconnect')
      await pair()
      await click('Fill login')
      await next('fill')
      await expect(popup.getByRole('status')).toHaveText('Filled.')
      await expect(username).toHaveValue('fixture')
      await expect(password).toHaveValue('sample')
    })
  })

  test('card, identity and address fills disclose only the chosen field to one unambiguous input', async () => {
    await withService(async ({ page, popup, pair, next, click }) => {
      await next('seed-mappings')
      await page.route('**/*', (route) =>
        route.fulfill({
          contentType: 'text/html',
          body:
            '<form><input autocomplete=cc-number><input id=first><input name=city>' +
            '<input name=unmapped><input name=duplicate><input name=duplicate></form>',
        }),
      )
      await page.goto(origin + '/checkout')
      await popup.goto(popupUrl + 'popup.html')
      await pair()
      const controls = page.locator('input')
      const expected = ['', '', '', '', '', '']
      const assertInputs = async () =>
        expect(
          await controls.evaluateAll((inputs) => inputs.map((n) => (n as HTMLInputElement).value)),
        ).toEqual(expected)
      let index = 0
      for (const [title, mapping, value] of [
        ['Synthetic card', 'cc-number', '0000000000000000'],
        ['Synthetic identity', 'first', 'Test Person'],
        ['Synthetic address', 'city', 'Test City'],
      ] as const) {
        const item = popup.locator('section').filter({ has: popup.getByText(title, { exact: true }) })
        await item.getByText('Map fields').evaluate((e) => (e as HTMLElement).click())
        const field = item.getByLabel('Selected', { exact: true })
        await field.fill('duplicate')
        await click('Fill mapped fields', title)
        await expect(popup.getByRole('status')).toContainText('Request stopped')
        await next('idle')
        await assertInputs()
        await field.fill(mapping)
        await click('Fill mapped fields', title)
        await next('fill-selected')
        await expect(popup.getByRole('status')).toHaveText('Filled.')
        expected[index++] = value
        await assertInputs()
      }
    })
  })
}

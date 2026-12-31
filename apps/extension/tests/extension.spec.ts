import { test, expect, chromium } from '@playwright/test'
import { cpSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'

function prepareExtension(extension: string) {
  cpSync(resolve('.output/chrome-mv3'), extension, { recursive: true })
  // Headless tabs have no extension toolbar gesture to grant activeTab.
  const manifest = JSON.parse(readFileSync(extension + '/manifest.json', 'utf8'))
  expect(manifest.host_permissions).toBeUndefined()
  manifest.host_permissions = ['https://shop.test/*']
  writeFileSync(extension + '/manifest.json', JSON.stringify(manifest))
  return (profile = '') =>
    chromium.launchPersistentContext(profile, {
      headless: true,
      channel: 'chromium',
      args: ['--disable-extensions-except=' + extension, '--load-extension=' + extension],
    })
}

test.afterEach(({}, testInfo) => {
  rmSync(testInfo.outputPath('profile'), { recursive: true, force: true })
})

test('built Chromium popup → worker → isolated page with synthetic native transport', async ({
  browserName,
}, testInfo) => {
  test.skip(browserName !== 'chromium', 'Chromium MV3 service worker only')
  const launch = prepareExtension(testInfo.outputPath('extension'))
  const context = await launch()
  try {
    const worker = context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'))
    expect(new URL(worker.url()).host).toBe('nogghgfkkepcmjpkgckkhjnofnnknmpg')
    await worker.evaluate(() => {
      const env = globalThis as typeof globalThis & {
        chrome: { runtime: { sendNativeMessage: unknown } }
        saved?: boolean
        staleChecked?: boolean
        locked?: boolean
        interrupt?: 'disconnect' | 'lock' | 'hold'
        release?: () => void
      }
      env.chrome.runtime.sendNativeMessage = async (host: string, message: Record<string, string>) => {
        if (host !== 'local.vaulta.connector') throw Error()
        if (message.op === 'pair') return { ok: true, token: 'ephemeral' }
        if (message.token !== 'ephemeral') return { ok: false }
        if (message.op === 'unpair') return { ok: true }
        if (message.op === 'status') return { ok: true, paired: true, locked: !!env.locked }
        if (message.url !== 'https://shop.test') return { ok: false }
        if (message.op === 'search')
          return {
            ok: true,
            entries: [
              { id: '1', title: 'Shop', kind: 'login', username: 'fixture', editVersion: 'revision-1' },
            ],
          }
        if (message.op === 'fill') {
          if (env.interrupt === 'hold')
            await new Promise<void>((resolve) => {
              env.release = resolve
            })
          if (env.interrupt === 'disconnect') throw Error('Disconnected')
          if (env.interrupt === 'lock') env.locked = true
          return { ok: true, fields: { username: 'fixture', password: 'mock-password' } }
        }
        if (message.op === 'generate') return { ok: true, value: 'generated-password' }
        if (message.op === 'save') {
          if (env.saved) {
            env.staleChecked = message.editVersion === 'revision-2'
            return { ok: false, error: 'conflict' }
          }
          env.saved =
            message.password === 'generated-password' &&
            message.username === 'fixture' &&
            message.editVersion === 'revision-1' &&
            message.id === '1'
          return { ok: env.saved, id: '1', editVersion: 'revision-2' }
        }
        throw Error()
      }
    })
    const popup = context.pages()[0]!
    const page = await context.newPage()
    await page.route('**/*', (r) =>
      r.fulfill({
        contentType: 'text/html',
        body: '<form><input name=username><input type=password></form>',
      }),
    )
    await page.goto('https://shop.test/')
    await popup.goto('chrome-extension://nogghgfkkepcmjpkgckkhjnofnnknmpg/popup.html')
    const click = async (name: string) => {
      const button = popup.getByRole('button', { name, exact: true })
      await expect(button).toBeEnabled()
      await button.evaluate((b) => (b as HTMLButtonElement).click())
    }
    await click('Pair with Mac app')
    await expect(popup.getByText('Save new login')).toHaveCount(0)
    await page.locator('input').first().fill('signup')
    await page.locator('input').last().fill('synthetic-hidden')
    await popup.reload()
    await expect(popup.getByText('New login detected')).toBeVisible()
    await click('Save new login')
    await expect(popup.getByRole('button', { name: 'Confirm save' })).toBeVisible()
    expect(await popup.locator('body').textContent()).not.toContain('synthetic-hidden')
    await click('Cancel')
    expect(await worker.evaluate(() => Reflect.get(globalThis, 'saved'))).toBeUndefined()
    const toggle = async (name: string) => {
      const box = popup.getByLabel(name, { exact: true })
      await expect(box).toBeEnabled()
      await box.evaluate((n) => (n as HTMLInputElement).click())
      await expect(popup.getByRole('button', { name: 'Disconnect' })).toBeEnabled()
    }
    await toggle('Save credentials')
    await expect(popup.getByText('New login detected')).toHaveCount(0)
    await popup.reload()
    await expect(popup.getByRole('button', { name: 'Fill login' })).toBeEnabled()
    await expect(popup.getByLabel('Save credentials')).not.toBeChecked()
    await toggle('Save credentials')
    await toggle('Fill credentials')
    await expect(popup.getByRole('button', { name: 'Fill login' })).toHaveCount(0)
    await expect(popup.getByText('Save new login')).toBeVisible()
    await toggle('Fill credentials')
    // Only the tab identity is simulated. Use the actual worker's storage
    // and popup to check per-window permission isolation without changing
    // browser-level private access settings.
    await worker.evaluate(() => {
      const runtime = globalThis as typeof globalThis & {
        chrome: { tabs: { query: (options: object) => Promise<Array<Record<string, unknown>>> } }
        privateWindow?: number
      }
      const query = runtime.chrome.tabs.query.bind(runtime.chrome.tabs)
      runtime.chrome.tabs.query = async (options) =>
        (await query(options)).map((tab) =>
          runtime.privateWindow ? { ...tab, incognito: true, windowId: runtime.privateWindow } : tab,
        )
      runtime.privateWindow = 701
    })
    await popup.reload()
    await expect(popup.getByLabel('Allow in this private window')).not.toBeChecked()
    await expect(popup.getByText('Recent requests')).toHaveCount(0)
    await expect(popup.getByText('Fill login')).toHaveCount(0)
    await toggle('Allow in this private window')
    await expect(popup.getByText('Fill login')).toBeVisible()
    await expect(popup.getByLabel('Save credentials')).toHaveCount(0)
    await expect(popup.getByText('Save new login', { exact: true })).toHaveCount(0)
    await expect(popup.getByText('Register passkey', { exact: true })).toHaveCount(0)
    await expect(popup.getByText('Sign in with passkey', { exact: true })).toHaveCount(1)
    await expect(popup.getByText('Recent requests')).toHaveCount(0)
    // A private popup polling after focus returns to a normal window must
    // clear its content without rendering that window's pairing or history.
    await worker.evaluate(() => Reflect.deleteProperty(globalThis, 'privateWindow'))
    await expect(popup.getByText('Fill login')).toHaveCount(0)
    await expect(popup.getByText('Recent requests')).toHaveCount(0)
    await expect(popup.getByText('Disconnect', { exact: true })).toHaveCount(0)
    await worker.evaluate(() => Reflect.set(globalThis, 'privateWindow', 702))
    await popup.reload()
    await expect(popup.getByLabel('Allow in this private window')).not.toBeChecked()
    await expect(popup.getByText('Fill login')).toHaveCount(0)
    await worker.evaluate(() => Reflect.deleteProperty(globalThis, 'privateWindow'))
    await popup.reload()
    await expect(popup.getByRole('searchbox')).toBeEnabled()
    await popup
      .getByRole('searchbox')
      .evaluate((n) => n.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })))

    await expect(page.locator('input').last()).toHaveValue('mock-password')
    await click('Generate & insert password')
    await expect(page.locator('input').last()).toHaveValue('generated-password')
    await expect(popup.getByText('Update matching login')).toBeVisible()
    await expect(popup.getByText('Save new login')).toHaveCount(0)
    await click('Update Shop')
    expect(await worker.evaluate(() => Reflect.get(globalThis, 'saved'))).toBeUndefined()
    await expect(popup.getByRole('button', { name: 'Confirm save' })).toBeEnabled()
    await page.locator('input').last().fill('different')
    await click('Confirm save')
    await expect(popup.getByRole('status')).toContainText('Request stopped')
    expect(await worker.evaluate(() => Reflect.get(globalThis, 'saved'))).toBeUndefined()
    await page.locator('input').last().fill('generated-password')
    await click('Update Shop')
    await click('Confirm save')
    await expect(popup.getByRole('status')).toHaveText('Saved in Vaulta.')
    expect(await worker.evaluate(() => Reflect.get(globalThis, 'saved'))).toBe(true)
    await click('Update Shop')
    await click('Confirm save')
    await expect(popup.getByRole('status')).toContainText('Reopen')
    expect(await worker.evaluate(() => Reflect.get(globalThis, 'staleChecked'))).toBe(true)
    // A failed transfer must not deliver a partial result. A valid-looking
    // response that races with a lock must also fail the final status check.
    await page.locator('input').last().fill('')
    await worker.evaluate(() => Reflect.set(globalThis, 'interrupt', 'disconnect'))
    await click('Fill login')
    await expect(popup.getByRole('status')).toContainText('Request stopped')
    await expect(page.locator('input').last()).toHaveValue('')
    await worker.evaluate(() => Reflect.set(globalThis, 'interrupt', 'hold'))
    await click('Fill login')
    await expect
      .poll(() => worker.evaluate(() => typeof Reflect.get(globalThis, 'release')))
      .toBe('function')
    await click('Disconnect')
    await expect(popup.getByText('Disconnected')).toBeVisible()
    await worker.evaluate(() => Reflect.get(globalThis, 'release')())
    await expect(page.locator('input').last()).toHaveValue('')
    await click('Pair with Mac app')
    await worker.evaluate(() => Reflect.set(globalThis, 'interrupt', 'lock'))
    await click('Fill login')
    await expect(popup.getByText('Unavailable')).toBeVisible()
    await expect(page.locator('input').last()).toHaveValue('')
    await expect(popup.getByText('Shop', { exact: true })).toHaveCount(0)
    await click('Disconnect')
    await expect(popup.getByText('Disconnected')).toBeVisible()
  } finally {
    await context.close()
  }
})

test('Chromium restart retains site controls but clears pairing, history and POST consent', async ({
  browserName,
}, testInfo) => {
  test.skip(browserName !== 'chromium', 'Chromium MV3 service worker only')
  const launch = prepareExtension(testInfo.outputPath('extension'))
  for (const restarted of [false, true]) {
    const context = await launch(testInfo.outputPath('profile'))
    try {
      const worker = context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'))
      await worker.evaluate(() => {
        const env = globalThis as typeof globalThis & {
          chrome: { runtime: { sendNativeMessage: unknown } }
          searches: number
        }
        env.searches = 0
        env.chrome.runtime.sendNativeMessage = async (_: string, { op }: { op: string }) => {
          if (op === 'pair') return { ok: true, token: 'synthetic' }
          if (op === 'status') return { ok: true, paired: true, locked: false }
          if (op === 'search') {
            env.searches++
            return { ok: true, entries: [{ id: '1', title: 'Shop', username: 'fixture' }] }
          }
          if (op === 'fill') return { ok: true, fields: { username: 'fixture', password: 'sample' } }
          return { ok: false }
        }
      })
      const popup = context.pages()[0]!
      const page = await context.newPage()
      await page.route('**/*', (route) =>
        route.fulfill({
          contentType: 'text/html',
          body:
            '<form method=post><input name=username value=fixture>' +
            '<input type=password value=sample></form>',
        }),
      )
      await page.goto('https://shop.test/login')
      await page.evaluate(() => {
        const form = document.querySelector('form')!
        form.onsubmit = (event) => {
          event.preventDefault()
          form.dataset.sent = String(Number(form.dataset.sent ?? 0) + 1)
        }
      })
      await popup.goto('chrome-extension://' + new URL(worker.url()).hostname + '/popup.html')
      const click = async (name: string) => {
        const control = popup
          .getByRole('button', { name, exact: true })
          .or(popup.getByLabel(name, { exact: true }))
        await expect(control).toBeEnabled()
        await control.evaluate((node) => (node as HTMLElement).click())
        await expect(popup.locator('fieldset')).toBeEnabled()
      }
      const submit = popup.getByLabel('Submit after login or OTP (POST only)')
      const searches = () => worker.evaluate(() => Reflect.get(globalThis, 'searches'))
      await expect(popup.getByText('Pair with Mac app')).toBeVisible()
      await expect(popup.getByText('Recent requests')).toHaveCount(0)
      if (restarted) {
        await expect(popup.getByLabel('Fill credentials')).not.toBeChecked()
        await expect(popup.getByLabel('Save credentials')).not.toBeChecked()
      }
      await click('Pair with Mac app')
      await expect(popup.getByText('Connected', { exact: true })).toBeVisible()
      if (!restarted) {
        await expect(submit).not.toBeChecked()
        await click('Submit after login or OTP (POST only)')
        await click('Fill login')
        await expect(page.locator('form')).toHaveAttribute('data-sent', '1')
        await click('Fill credentials')
        await expect(popup.getByLabel('Fill credentials')).not.toBeChecked()
        await click('Save credentials')
        await expect(popup.getByLabel('Save credentials')).not.toBeChecked()
        await expect(popup.getByText('Recent requests')).toHaveCount(1)
        await expect
          .poll(() =>
            worker.evaluate(async () => {
              const { storage } = Reflect.get(globalThis, 'chrome')
              return (await storage.session.get('history')).history
            }),
          )
          .toEqual(
            ['site', 'site', 'login', 'pair'].map((op) => ({ op, time: expect.any(Number), ok: true })),
          )
      } else {
        expect(await searches()).toBe(0)
        await expect(popup.getByText('Fill login')).toHaveCount(0)
        await expect(popup.getByText('Save new login')).toHaveCount(0)
        await click('Save credentials')
        await expect(popup.getByText('Save new login')).toBeVisible()
        expect(await searches()).toBe(0)
        await click('Save credentials')
        await expect(popup.getByLabel('Save credentials')).not.toBeChecked()
        await click('Fill credentials')
        await expect(popup.getByText('Fill login')).toBeVisible()
        expect(await searches()).toBe(1)
        await expect(popup.getByText('Update Shop')).toHaveCount(0)
        await expect(submit).not.toBeChecked()
        await click('Fill login')
        await expect(popup.getByRole('status')).toHaveText('Filled.')
        await expect(page.locator('form')).not.toHaveAttribute('data-sent')
      }
    } finally {
      await context.close()
    }
  }
})

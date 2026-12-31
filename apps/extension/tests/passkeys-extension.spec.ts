import { test, expect, chromium } from '@playwright/test'
import { cpSync, readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { installNativeFixture, type NativeFixture } from './native-fixture'

test('passkeys popup and isolated Chromium frame use one origin-bound approval per ceremony', async ({
  browserName,
}, testInfo) => {
  test.skip(browserName !== 'chromium', 'Chromium MV3 worker integration')
  const extension = testInfo.outputPath('extension')
  cpSync(resolve('.output/chrome-mv3'), extension, { recursive: true })
  const manifest = JSON.parse(readFileSync(extension + '/manifest.json', 'utf8'))
  // Headless cannot click a toolbar action. Only this temporary build has a fixture host grant.
  expect(manifest.host_permissions).toBeUndefined()
  manifest.host_permissions = ['https://shop.test/*']
  writeFileSync(extension + '/manifest.json', JSON.stringify(manifest))
  const context = await chromium.launchPersistentContext('', {
    headless: true,
    channel: 'chromium',
    args: ['--disable-extensions-except=' + extension, '--load-extension=' + extension],
  })
  try {
    const worker = context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'))
    await worker.evaluate(() => {
      const env = globalThis as typeof globalThis & {
        nativeFixture: NativeFixture<{
          op: string
          token: string
          origin: string
          options: { challenge: string }
        }>
        approvals: number
      }
      env.approvals = 0
      const reply: typeof env.nativeFixture.reply = (host, msg) => {
        if (host !== 'local.vaulta.connector') return { ok: false }
        if (msg.op === 'pair') return { ok: true, token: 'synthetic' }
        if (msg.token !== 'synthetic') return { ok: false }
        if (msg.op === 'status') return { ok: true, paired: true, locked: false }
        if (msg.op === 'search') return { ok: true, entries: [] }
        if (msg.origin !== 'https://shop.test' || !['passkeyCreate', 'passkeyGet'].includes(msg.op))
          return { ok: false }
        if (++env.approvals > 2) return { ok: false }
        const create = msg.op === 'passkeyCreate'
        const client = {
          origin: msg.origin,
          challenge: msg.options.challenge,
          type: create ? 'webauthn.create' : 'webauthn.get',
        }
        const clientDataJSON = btoa(JSON.stringify(client))
          .replace(/\+/g, '-')
          .replace(/\//g, '_')
          .replace(/=+$/, '')
        return {
          ok: true,
          credential: {
            type: 'public-key',
            id: 'AQ',
            rawId: 'AQ',
            clientExtensionResults: {},
            response: {
              clientDataJSON,
              authenticatorData: 'Ag',
              ...(create ? { attestationObject: 'AA' } : { signature: 'AQ' }),
            },
          },
        }
      }
      env.nativeFixture = { reply }
    })
    await worker.evaluate(installNativeFixture, undefined)
    const popup = context.pages()[0]!
    const page = await context.newPage()
    await page.route('**/*', (route) => route.fulfill({ path: resolve('tests/passkeys-rp.html') }))
    await page.goto('https://shop.test/login')
    await popup.goto('chrome-extension://' + new URL(worker.url()).hostname + '/popup.html')
    const click = async (name: string) => {
      const button = popup.getByRole('button', { name, exact: true })
      await expect(button).toBeEnabled()
      await button.evaluate((e) => (e as HTMLButtonElement).click())
    }
    await click('Pair with Mac app')
    await popup.getByText('Passkeys · experimental').evaluate((e) => (e as HTMLElement).click())
    expect(await worker.evaluate(() => Reflect.get(globalThis, 'approvals'))).toBe(0)
    for (const [action, outcome] of [
      ['Register passkey', 'Received'],
      ['Sign in with passkey', 'Received'],
      ['Sign in with passkey', 'Denied'],
    ] as const) {
      await page.reload()
      await click(action)
      await expect(page.locator('output')).toHaveText(outcome)
    }
    expect(await worker.evaluate(() => Reflect.get(globalThis, 'approvals'))).toBe(3)
  } finally {
    await context.close()
  }
})

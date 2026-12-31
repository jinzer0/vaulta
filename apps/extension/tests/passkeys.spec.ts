import { test, expect } from '@playwright/test'
import { resolve } from 'node:path'
import { passkeyFrame } from '../lib/passkeys'
const url = 'https://shop.test/login'
const begin = { phase: 'begin', nonce: 'synthetic', op: 'passkeyCreate', url } as const
const finish = { ...begin, phase: 'finish', credential: { type: 'public-key' }, deadline: Number.MAX_SAFE_INTEGER } as const
test.beforeEach(async ({ page }) => {
  await page.route('**/*', (route) => route.fulfill({ path: resolve('tests/passkeys-rp.html') }))
  await page.goto(url)
})
test('passkeys only answer a pending request on a dedicated channel once', async ({ page }) => {
  const messages: string[] = []
  page.on('console', (event) => messages.push(event.text()))
  const raw = await page.evaluate(passkeyFrame, begin)
  expect(JSON.parse(raw!).rp.id).toEqual('shop.test')
  expect(await page.evaluate(passkeyFrame, { ...finish, nonce: 'different' })).toBeNull()
  expect(await page.evaluate(passkeyFrame, finish)).toBe('sent')
  await expect(page.locator('output')).toHaveText('Received')
  expect(await page.evaluate(passkeyFrame, finish)).toBeNull()
  expect(messages).toEqual([])
})
test('passkeys reject subframes and same-URL replacement', async ({ page }) => {
  await page.evaluate(() => {
    const f = document.createElement('iframe')
    f.src = location.href
    document.body.appendChild(f)
  })
  await page.frameLocator('iframe').locator('output').waitFor()
  expect(await page.frames()[1]!.evaluate(passkeyFrame, begin)).toBeNull()
  expect(await page.evaluate(passkeyFrame, begin)).toBeTruthy()
  await page.reload()
  expect(await page.evaluate(passkeyFrame, finish)).toBeNull()
  await expect(page.locator('output')).toHaveText('Waiting')
})
test('passkeys reject a finish delivered after the ceremony deadline', async ({ page }) => {
  expect(await page.evaluate(passkeyFrame, begin)).toBeTruthy()
  expect(await page.evaluate(passkeyFrame, { ...finish, deadline: 1 })).toBeNull()
  await expect(page.locator('output')).toHaveText('Denied')
  expect(await page.evaluate(passkeyFrame, finish)).toBeNull()
})
test('passkeys deny cancellation, route changes and insecure contexts', async ({ page }) => {
  expect(await page.evaluate(passkeyFrame, begin)).toBeTruthy()
  await page.evaluate(() => history.pushState(null, '', '/changed'))
  expect(await page.evaluate(passkeyFrame, finish)).toBeNull()
  await expect(page.locator('output')).toHaveText('Denied')
  await page.goto(url)
  expect(await page.evaluate(passkeyFrame, begin)).toBeTruthy()
  expect(await page.evaluate(passkeyFrame, { ...begin, phase: 'cancel' as const })).toBeNull()
  await expect(page.locator('output')).toHaveText('Denied')
  await page.goto('http://shop.test/login')
  expect(await page.evaluate(passkeyFrame, { ...begin, url: page.url() })).toBeNull()
})

test('passkeys respect an explicitly disabled browser feature policy', async ({ page, browserName }) => {
  test.skip(browserName !== 'chromium', 'Chromium exposes document.featurePolicy')
  await page.route(url, (route) =>
    route.fulfill({
      path: resolve('tests/passkeys-rp.html'),
      headers: { 'Permissions-Policy': 'publickey-credentials-create=(), publickey-credentials-get=()' },
    }),
  )
  await page.reload()
  expect(await page.evaluate(passkeyFrame, begin)).toBeNull()
  await expect(page.locator('output')).toHaveText('Waiting')
})

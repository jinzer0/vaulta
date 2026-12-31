import { test, expect } from '@playwright/test'
import { formAction } from '../lib/forms'

const url = 'https://shop.test/login'
const login = '<form><input name="username"><input type="password"></form>'
const values = { username: 'fixture', password: 'synthetic' }
test.beforeEach(async ({ page }) => {
  await page.route('**/*', (route) => route.fulfill({ contentType: 'text/html', body: login }))
  await page.goto(url)
})
test('sign-in and save on the approved document only', async ({ page }) => {
  const plan = await page.evaluate(formAction, { url, mode: 'login' as const })
  expect(plan?.fields).toEqual(['username', 'password'])
  expect(
    await page.evaluate(formAction, { url, mode: 'login' as const, nonce: plan?.nonce, values }),
  ).toBeTruthy()
  const save = await page.evaluate(formAction, { url, mode: 'save' as const })
  expect(save?.values).toBeUndefined()
  expect(
    (await page.evaluate(formAction, { url, mode: 'save' as const, nonce: save?.nonce }))?.values,
  ).toEqual(values)
  await page.reload()
  expect(
    await page.evaluate(formAction, { url, mode: 'login' as const, nonce: plan?.nonce, values }),
  ).toBeNull()
})
test('reject invisible, ambiguous and off-origin destinations', async ({ page }) => {
  for (const style of [
    'display:none',
    'opacity:0',
    'visibility:hidden',
    'transform:translateX(-1000px)',
    'clip-path:inset(100%)',
    'position:absolute;left:-1000px',
    'pointer-events:none',
  ]) {
    await page.setContent('<div style="' + style + '">' + login + '</div>')
    expect(await page.evaluate(formAction, { url, mode: 'login' as const }), style).toBeNull()
  }
  for (const body of [
    login + login,
    login.replace('<form>', '<form action="https://evil.test">'),
    login.replace('</form>', '<button formaction="http://shop.test"></button></form>'),
  ]) {
    await page.setContent(body)
    expect(await page.evaluate(formAction, { url, mode: 'login' as const })).toBeNull()
  }
  await page.setContent('<iframe src="/login"></iframe>')
  await page.frameLocator('iframe').locator('form').waitFor()
  expect(await page.frames()[1]!.evaluate(formAction, { url, mode: 'login' as const })).toBeNull()
})
test('signup and change password target new fields and require matching confirmation', async ({
  page,
}) => {
  await page.setContent(
    '<form><input name="email" value="fixture"><input type=password autocomplete=current-password value=old><input type=password autocomplete=new-password><input type=password autocomplete=new-password></form>',
  )
  const plan = await page.evaluate(formAction, { url, mode: 'generate' as const })
  expect(
    await page.evaluate(formAction, {
      url,
      mode: 'generate' as const,
      nonce: plan?.nonce,
      values: { password: 'synthetic' },
    }),
  ).toBeTruthy()
  await expect(page.locator('input').nth(1)).toHaveValue('old')
  const save = await page.evaluate(formAction, { url, mode: 'save' as const })
  expect(save?.values).toBeUndefined()
  expect(
    (await page.evaluate(formAction, { url, mode: 'save' as const, nonce: save?.nonce }))?.values,
  ).toEqual(values)
  await page.locator('input').last().fill('mismatch')
  expect(await page.evaluate(formAction, { url, mode: 'save' as const })).toBeNull()
})
test('OTP single, split and stale', async ({ page }) => {
  for (const count of [1, 6]) {
    await page.setContent(
      '<form>' +
        ('<input autocomplete=one-time-code maxlength="' + 6 / count + '">').repeat(count) +
        '</form>',
    )
    const plan = await page.evaluate(formAction, { url, mode: 'otp' as const })
    const request = { url, mode: 'otp' as const, nonce: plan?.nonce, values: { otp: '123456' } }
    expect(await page.evaluate(formAction, { ...request, deadline: 0 })).toBeNull()
    expect(
      await page.evaluate(formAction, {
        ...request,
        nonce: (await page.evaluate(formAction, { url, mode: 'otp' as const }))?.nonce,
        deadline: Date.now() + 3000,
      }),
    ).toBeTruthy()
    expect(
      await page
        .locator('input')
        .evaluateAll((nodes) => nodes.map((n) => (n as HTMLInputElement).value).join('')),
    ).toBe('123456')
  }
})

for (const expiryField of [1, 6]) {
  test(`split OTP rolls back when the deadline is reached on field ${expiryField}`, async ({ page }) => {
    const priorValues = ['9', '', '8', '7', '', '0']
    const code = '123456'
    const deadline = 1000
    await page.setContent(
      '<form method=post>' +
        '<input autocomplete=one-time-code maxlength=1>'.repeat(priorValues.length) +
        '</form>',
    )
    await page.evaluate(
      ({ priorValues, expiryField, code, deadline }) => {
        const form = document.querySelector('form')!
        const inputs = form.querySelectorAll('input')
        inputs.forEach((input, i) => {
          input.value = priorValues[i]!
        })
        for (const type of ['input', 'change', 'submit']) {
          form.addEventListener(type, (event) => {
            event.preventDefault()
            form.dataset.events = (form.dataset.events ?? '') + event.type + ' '
          })
        }
        const watched = inputs[expiryField - 1]!
        let now = deadline - 1
        // Advance within the synchronous batch as soon as the chosen field has changed.
        Date.now = () => {
          if (watched.value === code[expiryField - 1]) now = deadline
          return now
        }
      },
      { priorValues, expiryField, code, deadline },
    )
    const req = { url, mode: 'otp' as const }
    const plan = await page.evaluate(formAction, req)
    expect(plan?.fields).toEqual(['otp'])

    const result = await page.evaluate(formAction, {
      ...req,
      nonce: plan?.nonce,
      values: { otp: code },
      deadline,
      submit: true,
    })
    const fieldValues = await page.locator('input').evaluateAll((inputs) =>
      inputs.map((input) => (input as HTMLInputElement).value),
    )
    const events = await page.locator('form').getAttribute('data-events')
    expect({ result, fieldValues, events }).toEqual({
      result: null,
      fieldValues: priorValues,
      events: null,
    })
  })
}

test('OTP expiry during input notification skips automatic submission', async ({ page }) => {
  const deadline = 1000
  await page.setContent(
    '<form method=post>' + '<input autocomplete=one-time-code maxlength=1>'.repeat(6) + '</form>',
  )
  await page.evaluate((deadline) => {
    const form = document.querySelector('form')!
    let now = deadline - 1
    Date.now = () => now
    form.addEventListener(
      'input',
      () => { now = deadline },
      { once: true },
    )
    form.addEventListener('submit', (event) => {
      event.preventDefault()
      form.dataset.submitted = 'yes'
    })
  }, deadline)
  const request = { url, mode: 'otp' as const }
  const plan = await page.evaluate(formAction, request)
  const result = await page.evaluate(formAction, {
    ...request,
    nonce: plan?.nonce,
    values: { otp: '012345' },
    deadline,
    submit: true,
  })
  expect(result?.fields).toEqual(['otp'])
  const fieldValues = await page.locator('input').evaluateAll((inputs) =>
    inputs.map((input) => (input as HTMLInputElement).value).join(''),
  )
  expect(fieldValues).toBe('012345')
  expect(await page.locator('form').getAttribute('data-submitted')).toBeNull()
})

test('split sign-in and explicit field mappings', async ({ page }) => {
  for (const [html, key] of [
    ['<input autocomplete=username>', 'username'],
    ['<input type=password>', 'password'],
  ] as const) {
    await page.setContent(html)
    const plan = await page.evaluate(formAction, { url, mode: 'login' as const })
    expect(plan?.fields).toEqual([key])
    expect(
      await page.evaluate(formAction, {
        url,
        mode: 'login' as const,
        nonce: plan?.nonce,
        values: { [key]: values[key] },
      }),
    ).toBeTruthy()
    await expect(page.locator('input')).toHaveValue(values[key])
  }
  await page.setContent('<input name=city><input autocomplete=cc-number><input name=unmapped>')
  const req = { url, mode: 'custom' as const, mapping: { City: 'city', Number: 'cc-number' } }
  const plan = await page.evaluate(formAction, req)
  expect(
    await page.evaluate(formAction, {
      ...req,
      nonce: plan?.nonce,
      values: { City: 'Sample', Number: '0000' },
    }),
  ).toBeTruthy()
  await expect(page.locator('[name=city]')).toHaveValue('Sample')
  await expect(page.locator('[autocomplete=cc-number]')).toHaveValue('0000')
  await expect(page.locator('[name=unmapped]')).toHaveValue('')
})
test('replacing a field while approval is pending invalidates the whole request', async ({ page }) => {
  const plan = await page.evaluate(formAction, { url, mode: 'login' as const })
  await page.evaluate(() => {
    const p = document.querySelector('input[type=password]')!
    p.replaceWith(p.cloneNode())
  })
  expect(
    await page.evaluate(formAction, { url, mode: 'login' as const, nonce: plan?.nonce, values }),
  ).toBeNull()
  await expect(page.locator('input').first()).toHaveValue('')
})
import { choose } from '../lib/chooser'
test('inline chooser uses trusted keyboard selection and isolates labels', async ({ page }) => {
  const id = page.evaluate(choose, {
    url,
    entries: [
      { id: '1', title: 'Shop', username: 'first' },
      { id: '2', title: 'Shop', username: 'second' },
    ],
  })
  await page.waitForFunction(() => !!Reflect.get(globalThis, 'dismissVaulta'))
  expect(await page.locator('body').textContent()).not.toContain('second')
  await page.keyboard.type('second')
  await page.keyboard.press('Enter')
  expect(await id).toBe('2')
})

test('OTP controls never receive account passwords or become saved credentials', async ({ page }) => {
  for (const attrs of ['name=otp', 'autocomplete="section-auth ONE-TIME-CODE "']) {
    await page.setContent('<form><input type=password value=123456 ' + attrs + '></form>')
    for (const mode of ['login', 'generate', 'inspect', 'save'] as const) {
      expect(await page.evaluate(formAction, { url, mode })).toBeNull()
    }
    expect((await page.evaluate(formAction, { url, mode: 'otp' as const }))?.fields).toEqual(['otp'])
  }
  await page.setContent('<input type=password autocomplete=" NEW-PASSWORD ">')
  expect(await page.evaluate(formAction, { url, mode: 'login' as const })).toBeNull()
})

test('changing the form or destination invalidates a pending approval', async ({ page }) => {
  for (const change of ['owner', 'destination', 'method', 'name']) {
    await page.setContent(login + '<form id=other></form>')
    const plan = await page.evaluate(formAction, { url, mode: 'login' as const })
    expect(plan).toBeTruthy()
    await page.evaluate((change) => {
      const form = document.querySelector('form')!
      if (change === 'owner') document.getElementById('other')!.append(...form.children)
      if (change === 'destination') form.action = '/other'
      if (change === 'method') form.method = 'POST'
      if (change === 'name') form.querySelector('input[type=password]')!.setAttribute('name', 'other')
    }, change)
    expect(
      await page.evaluate(formAction, {
        url,
        mode: 'login' as const,
        nonce: plan?.nonce,
        values,
      }),
      change,
    ).toBeNull()
    await expect(page.locator('input').first()).toHaveValue('')
  }
})

test('a current-password login can be saved without approving generation into that field', async ({
  page,
}) => {
  await page.setContent(
    '<form><input name=username value=fixture><input type=password autocomplete=current-password value=synthetic></form>',
  )
  const save = await page.evaluate(formAction, { url, mode: 'save' as const })
  expect(save?.nonce).toBeTruthy()
  expect(
    (await page.evaluate(formAction, { url, mode: 'save' as const, nonce: save?.nonce }))?.values,
  ).toEqual(values)
  expect(await page.evaluate(formAction, { url, mode: 'generate' as const })).toBeNull()
})

test('submission requires opt-in and an unchanged POST destination', async ({ page }) => {
  for (const [method, submit, change, expected] of [
    ['post', false, false, false],
    ['get', true, false, false],
    ['post', true, true, false],
    ['post', true, false, true],
  ] as const) {
    await page.setContent(login.replace('<form>', '<form method="' + method + '">'))
    await page.evaluate((change) => {
      const form = document.querySelector('form')!
      form.onsubmit = (event) => {
        event.preventDefault()
        form.dataset.submitted = 'yes'
      }
      if (change)
        form.oninput = () => {
          form.action = '/different'
        }
    }, change)
    const plan = await page.evaluate(formAction, { url, mode: 'login' as const })
    await page.evaluate(formAction, { url, mode: 'login' as const, nonce: plan?.nonce, values, submit })
    expect(await page.locator('form').getAttribute('data-submitted')).toBe(expected ? 'yes' : null)
  }
})

test('save inspection reports only a ready username and intent, never the password', async ({
  page,
}) => {
  const inspect = () => page.evaluate(formAction, { url, mode: 'inspect' as const })
  expect(await inspect()).toBeNull()
  await page.setContent(
    '<form><input name=username value=alice><input type=password autocomplete=current-password value=old><input type=password autocomplete=new-password value=sample><input type=password autocomplete=new-password></form>',
  )
  expect(await inspect()).toBeNull()
  await page.locator('input').last().fill('sample')
  const change = await inspect()
  expect(change?.intent).toBe('change')
  expect(change?.values).toEqual({ username: 'alice' })
  expect(JSON.stringify(change)).not.toContain('sample')
  await page.locator('[autocomplete=current-password]').evaluate((n) => n.remove())
  expect((await inspect())?.intent).toBe('signup')
  await page.locator('input').last().fill('different')
  expect(await inspect()).toBeNull()
})

test('username-only next step submits once and only when approved', async ({ page }) => {
  await page.setContent('<form method=post><input autocomplete=username></form>')
  await page.evaluate(
    () =>
      (document.querySelector('form')!.onsubmit = (event) => {
        event.preventDefault()
        document.body.dataset.sent = 'yes'
      }),
  )
  for (const submit of [false, true]) {
    const plan = await page.evaluate(formAction, { url, mode: 'login' as const })
    await page.evaluate(formAction, {
      url,
      mode: 'login' as const,
      nonce: plan?.nonce,
      values: { username: 'sample' },
      submit,
    })
    expect(await page.locator('body').getAttribute('data-sent')).toBe(submit ? 'yes' : null)
  }
})

// Temporary popup copy only. Report fixed checkpoints to the test page.
// All pairing, approval and vault traffic uses the product connector.
import { check, click, form, status, wait } from './popup.js'

;(async () => {
  const inputs = await form('https://shop.example.org/login')
  const pair = async () => {
    await click('Pair with Mac app')
    check(status() === 'Connected')
  }
  const username = '<input name=username>'
  const current = '<input type=password autocomplete=current-password>'
  const fresh = '<input type=password autocomplete=new-password>'.repeat(2)
  const generate = async () => {
    await click('Generate & insert password', 'Inserted.')
    const fields = await inputs()
    const password = fields.at(-1)
    check(password.length === 24 && password === fields.at(-2))
    return password
  }
  const saved = async (step, expected, form) => {
    await inputs(form, step)
    await wait(() => status() === 'Unavailable')
    check(!document.querySelector('section'))
    await click('Disconnect')
    await pair()
    const buttons = [...document.querySelectorAll('button')]
    check(buttons.filter((b) => b.textContent === 'Fill login').length === 2)
    await click('Fill login', 'Filled.', 'signup')
    const fields = await inputs()
    check(fields[0] === 'signup' && fields[1] === expected)
  }
  try {
    await wait(() => status() === 'Disconnected')
    await pair()
    await click('Fill login', 'Filled.')
    const fields = await inputs()
    check(fields[0] === 'fixture' && fields[1] === 'sample')
    await inputs('<input autocomplete=one-time-code>')
    await click('Fill OTP', 'Filled.')
    check(/^\d{6}$/.test((await inputs())[0]))
    await inputs('<input name=username value=signup>' + fresh)
    const initial = await generate()
    await click('Save new login')
    await click('Cancel')
    await click('Save new login')
    await click('Confirm save', 'Request stopped')
    await click('Save new login')
    await click('Confirm save', 'Saved in Vaulta.')
    await saved('signup', initial, username + current + fresh)
    const changed = await generate()
    check(changed !== initial && (await inputs())[1] === initial)
    await click('Update shop.example.org')
    await click('Confirm save', 'Saved in Vaulta.')
    await saved('update', changed, username + current)
    await inputs(username + current)
    await click('Fill login', undefined, 'fixture')
    await wait(() => status() === 'Unavailable')
    check(!document.querySelector('section') && (await inputs()).every((value) => !value))
    await click('Disconnect')
    check(status() === 'Disconnected')
    await inputs(null, 'done')
  } catch {
    await inputs(null, 'failed')
  }
})()

// Loaded ONLY by a disposable copy of popup.html. Using the same driver in
// both engines avoids privileged Firefox automation or a real toolbar click.
import { api, check, click, form, ready, status, wait } from './popup.js'

;(async () => {
  let step = 'startup'
  const report = (mode = '', state = 'running') =>
    api.runtime.sendNativeMessage('local.vaulta.test', { op: 'matrix', step, mode, state })
  try {
    await wait(ready)
    step = 'pair'
    await click('Pair with Mac app')
    check(status() === 'Connected')
    const inputs = await form('https://shop.test/login')
    const expect = async (...values) =>
      check(JSON.stringify(await inputs()) === JSON.stringify(values))
    const login = '<input name=username><input type=password>'
    step = 'login'
    await click('Fill login', 'Filled.')
    await expect('fixture', 'fixture-password')
    step = 'split-login'
    await inputs('<input name=username>')
    await click('Fill login', 'Filled.')
    await expect('fixture')
    await inputs('<input type=password>')
    await click('Fill login', 'Filled.')
    await expect('fixture-password')
    step = 'signup'
    const fresh = '<input type=password autocomplete=new-password>'.repeat(2)
    await inputs('<input name=username value=signup>' + fresh)
    await click('Generate & insert password', 'Inserted.')
    await expect('signup', 'generated-fixture', 'generated-fixture')
    await click('Save new login')
    check((await report()).saves === '')
    await click('Confirm save', 'Saved in Vaulta.')
    check((await report()).saves === 'new\n')
    step = 'change'
    await inputs(
      '<input name=username value=fixture><input type=password autocomplete=current-password value=old>' +
        fresh.replaceAll('type=password', 'type=password value=changed-fixture'),
    )
    // A fill updates the popup's save candidate without touching new-password fields.
    await click('Fill login', 'Filled.')
    await expect('fixture', 'fixture-password', 'changed-fixture', 'changed-fixture')
    await click('Update Shop')
    check((await report()).saves === 'new\n')
    await click('Confirm save', 'Saved in Vaulta.')
    check((await report()).saves === 'new\nupdate\n')
    step = 'single-otp'
    await inputs('<input autocomplete=one-time-code>')
    await click('Fill OTP', 'Filled.')
    await expect('012345')
    step = 'split-otp'
    await inputs('<input name=otp maxlength=1 size=1>'.repeat(6))
    await click('Fill OTP', 'Filled.')
    await expect(...'012345')
    for (const mode of ['expired', 'interrupt', 'lock']) {
      step = mode
      await report(mode)
      const otp = mode === 'expired'
      await inputs(otp ? '<input autocomplete=one-time-code>' : login)
      await click(otp ? 'Fill OTP' : 'Fill login', 'Request stopped')
      if (otp) await expect('')
      else await expect('', '')
    }
    check(status() === 'Unavailable' && !document.querySelector('section'))
    step = 'disconnect'
    await click('Disconnect')
    check(status() === 'Disconnected')
    await report('', 'pass')
  } catch {
    await report('', 'fail')
  }
})()

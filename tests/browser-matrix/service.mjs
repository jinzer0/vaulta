import { strict as assert } from 'node:assert'
import { execFileSync, spawn } from 'node:child_process'
import { once } from 'node:events'
import { cpSync } from 'node:fs'
import { createInterface } from 'node:readline'
import { setTimeout as sleep } from 'node:timers/promises'

// The test fixture runs the same VaultService as the app. It accepts only the
// expected extension, action and synthetic origin in each approval prompt.
export async function withService(root, browser, env, run) {
  const home = env.HOME
  env.VAULTA_RUNTIME_DIR = home + '/ipc'
  cpSync(root + '/target/debug/native-host', home + '/native-host')
  // The shared directory belongs only to this disposable test home.
  const options = browser === 'brave' ? ['--share-with-chrome'] : []
  const install = (action) =>
    execFileSync(root + '/scripts/install-native.sh', [browser, action, ...options], {
      env: { ...env, VAULTA_NATIVE_HOST: home + '/native-host' },
    })
  execFileSync(
    '/usr/bin/swiftc',
    [
      ...(browser === 'firefox' ? ['-D', 'FIREFOX'] : []),
      '-I',
      'apps/macos/Sources/vault_ffiFFI',
      '-L',
      'target/debug',
      '-lvault_ffi',
      'apps/macos/Sources/VaultBridge/vault_ffi.swift',
      'apps/extension/tests/ServiceFixture.swift',
      '-o',
      home + '/service',
    ],
    { cwd: root, env },
  )
  install('install')
  install('status')
  let child, lines, exited
  const next = async (op) => {
    if (op) child.stdin.write(op + '\n')
    assert.ok(
      (await lines.next()).value === 'ready',
      'unexpected approval or service exit at ' + (op ?? 'startup'),
    )
  }
  async function start(...args) {
    child = spawn(home + '/service', args, { env, cwd: home })
    exited = once(child, 'exit')
    lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]()
    await next()
  }
  async function stop() {
    child.stdin.end()
    const [code] = await exited
    assert.equal(code, 0)
  }
  try {
    await start()
    await run((title) =>
      exercise(title, next, async () => {
        await stop()
        await start('reopen')
      }),
    )
    await stop()
    install('remove')
  } finally {
    if (child?.exitCode === null) {
      child.kill()
      await exited
    }
  }
}

async function exercise(title, next, restart) {
  async function waitFor(step) {
    for (let attempt = 0; attempt < 100; attempt++) {
      const state = await title()
      if (state === step) return
      if (state === 'failed') throw Error('popup failed before ' + step)
      await sleep(100)
    }
    throw Error('missing step ' + step)
  }
  for (const op of ['pair', 'search', 'fill', 'fill', 'generate', 'deny:save', 'save']) await next(op)
  await waitFor('signup')
  await restart()
  for (const op of ['pair', 'search', 'fill', 'generate', 'save']) await next(op)
  await waitFor('update')
  await restart()
  for (const op of ['pair', 'search', 'fill', 'lock']) await next(op)
  await waitFor('done')
  await next('idle')
}

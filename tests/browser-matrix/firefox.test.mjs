import { strict as assert } from 'node:assert'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { readFirefoxBiDiEndpoint } from './firefox.mjs'

test('Firefox publishes its loopback endpoint without writing a console announcement', (t) => {
  const profile = mkdtempSync(join(tmpdir(), 'vaulta-firefox-endpoint-'))
  t.after(() => rmSync(profile, { recursive: true }))
  const report = join(profile, 'WebDriverBiDiServer.json')

  assert.equal(readFirefoxBiDiEndpoint(profile), undefined)
  writeFileSync(report, '{"ws_host":')
  assert.equal(readFirefoxBiDiEndpoint(profile), undefined)
  for (const [host, address] of [
    ['127.0.0.1', '127.0.0.1'],
    ['::1', '[::1]'],
    ['localhost', 'localhost'],
  ]) {
    writeFileSync(report, JSON.stringify({ ws_host: host, ws_port: 49152 }))
    assert.equal(readFirefoxBiDiEndpoint(profile), 'ws://' + address + ':49152')
  }
})

test('Firefox endpoint rejects external hosts and invalid ports', (t) => {
  const profile = mkdtempSync(join(tmpdir(), 'vaulta-firefox-endpoint-'))
  t.after(() => rmSync(profile, { recursive: true }))
  const report = join(profile, 'WebDriverBiDiServer.json')

  writeFileSync(report, JSON.stringify({ ws_host: 'example.org', ws_port: 49152 }))
  assert.throws(() => readFirefoxBiDiEndpoint(profile), /loopback host/)
  for (const port of [0, 65536, '49152']) {
    writeFileSync(report, JSON.stringify({ ws_host: '127.0.0.1', ws_port: port }))
    assert.throws(() => readFirefoxBiDiEndpoint(profile), /invalid port/)
  }
})

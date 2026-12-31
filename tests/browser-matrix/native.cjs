// One synthetic Native Messaging reply per process. No actual vault or IPC.
const fs = require('node:fs')
const file = (name) => __dirname + '/' + name
const read = (key) => (fs.existsSync(file(key)) ? fs.readFileSync(file(key), 'utf8') : '')
function reply(m) {
  if (m.op === 'matrix') {
    fs.writeFileSync(file('mode'), m.mode)
    fs.writeFileSync(file('state'), m.state + ' ' + m.step)
    return { saves: read('saves') }
  }
  if (m.op === 'pair' || m.op === 'unpair') fs.appendFileSync(file('events'), m.op + '\n')
  if (m.op === 'pair') return { ok: true, token: 'matrix' }
  if (m.token !== 'matrix') return { ok: false }
  if (m.op === 'unpair') return { ok: true }
  if (m.op === 'status') return { ok: true, paired: true, locked: !!read('locked') }
  if (m.url !== 'https://shop.test') return { ok: false }
  if (m.op === 'search')
    return {
      ok: true,
      entries: [
        {
          id: '1',
          title: 'Shop',
          username: 'fixture',
          kind: 'login',
          hasOtp: true,
          editVersion: 'v1',
        },
      ],
    }
  if (m.op === 'generate') return { ok: true, value: 'generated-fixture' }
  if (m.op === 'fill') {
    const mode = read('mode')
    if (mode) fs.appendFileSync(file('events'), mode + '\n')
    if (mode === 'interrupt') process.exit(1)
    if (mode === 'lock') fs.writeFileSync(file('locked'), 'yes')
    const data = { username: 'fixture', password: 'fixture-password', otp: '012345' }
    return {
      ok: true,
      remaining: mode === 'expired' ? 0 : 30,
      fields: Object.fromEntries(m.fields.map((k) => [k, data[k]])),
    }
  }
  if (m.op === 'save') {
    const valid =
      m.id === '1'
        ? m.editVersion === 'v1' && m.username === 'fixture' && m.password === 'changed-fixture'
        : m.id == null && m.username === 'signup' && m.password === 'generated-fixture'
    fs.appendFileSync(file('saves'), valid ? (m.id ? 'update\n' : 'new\n') : 'error\n')
    return { ok: valid, id: m.id ?? '2', editVersion: 'v2' }
  }
  return { ok: false }
}

let input = Buffer.alloc(0)
process.stdin.on('data', (chunk) => {
  input = Buffer.concat([input, chunk])
  if (input.length < 4 || input.length < 4 + input.readUInt32LE(0)) return
  const out = Buffer.from(JSON.stringify(reply(JSON.parse(input.subarray(4)))))
  const n = Buffer.alloc(4)
  n.writeUInt32LE(out.length)
  process.stdout.write(Buffer.concat([n, out]), () => process.exit(0))
})

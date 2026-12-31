import test from 'node:test'
import assert from 'node:assert/strict'
import { passkeyOptions, publicCredential } from '../lib/passkeys'

const url = new URL('https://login.example.org/path')
const options = { challenge: 'AAECAwQFBgcICQoLDA0ODw', rpId: 'example.org' }
test('passkeys require a matching RP and reject supplied authority or unsupported options', () => {
  assert.deepEqual(passkeyOptions('passkeyGet', url, options), options)
  for (const patch of [
    { rpId: 'evil.test' },
    { rpId: 'notexample.org' },
    { rpId: 'org' },
    { rpId: 'example.org:443' },
    { origin: url.origin },
    { approved: true },
    { topOrigin: url.origin },
    { challenge: 'AA' },
    { userVerification: 'required' },
    { extensions: { prfAlreadyHashed: {} } },
    { extensions: { appid: 'x' } },
    { crossOrigin: true },
    { id: 'foo' },
  ]) {
    assert.throws(() => passkeyOptions('passkeyGet', url, { ...options, ...patch }))
  }
  assert.throws(() => passkeyOptions('passkeyGet', new URL('http://login.example.org'), options))
  assert.throws(() => passkeyOptions('passkeyCreate', url, options))
})
test('passkeys responses must match ceremony type, challenge and trusted origin', () => {
  const client = { origin: url.origin, challenge: options.challenge, type: 'webauthn.get' }
  const response = {
    clientDataJSON: Buffer.from(JSON.stringify(client)).toString('base64url'),
    signature: 'AQ',
    authenticatorData: 'Ag',
    userHandle: 'Aw',
  }
  const credential = { type: 'public-key', id: 'AQ', rawId: 'AQ', response, clientExtensionResults: {} }
  assert.deepEqual(publicCredential('passkeyGet', url, options, credential), credential)
  for (const patch of [
    { origin: 'https://other.example.org' },
    { challenge: 'x' },
    { type: 'webauthn.create' },
    { crossOrigin: true },
  ]) {
    const clientDataJSON = Buffer.from(JSON.stringify({ ...client, ...patch })).toString('base64url')
    assert.throws(() =>
      publicCredential('passkeyGet', url, options, {
        ...credential,
        response: { ...response, clientDataJSON },
      }),
    )
  }
  assert.throws(() => publicCredential('passkeyGet', url, options, { ...credential, record: 'private' }))
  assert.throws(() =>
    publicCredential('passkeyGet', url, options, {
      ...credential,
      clientExtensionResults: { prf: { results: { first: 'AA' } } },
    }),
  )
})

test('passkeys accept requested PRF bytes only with valid inputs and output shape', () => {
  const valid = { ...options, extensions: { prf: { eval: { first: 'AQ' } } } }
  assert.deepEqual(passkeyOptions('passkeyGet', url, valid), valid)
  for (const prf of [
    { eval: { first: '!' } },
    { eval: { second: 'Ag' } },
    { eval: { first: 'AQ', origin: 'x' } },
    { evalByCredential: {} },
  ]) {
    assert.throws(() => passkeyOptions('passkeyGet', url, { ...options, extensions: { prf } }))
  }
  const client = { origin: url.origin, challenge: options.challenge, type: 'webauthn.get' }
  const response = {
    clientDataJSON: Buffer.from(JSON.stringify(client)).toString('base64url'),
    signature: 'AQ',
    authenticatorData: 'Ag',
  }
  const fixture = Buffer.alloc(32).toString('base64url')
  const withPrf = (results: object) => ({
    id: 'Ag',
    rawId: 'Ag',
    type: 'public-key',
    response,
    clientExtensionResults: { prf: { results } },
  })
  const credential = withPrf({ first: fixture })
  assert.deepEqual(publicCredential('passkeyGet', url, valid, credential), credential)
  assert.throws(() =>
    publicCredential('passkeyGet', url, valid, withPrf({ first: fixture, second: fixture })),
  )
  assert.throws(() => publicCredential('passkeyGet', url, valid, withPrf({ first: 'AQ' })))
  assert.throws(() => publicCredential('passkeyGet', url, options, credential))
})

test('passkeys accept empty WebAuthn hints without forwarding unsupported preferences', async () => {
  const { generateRegistrationOptions, generateAuthenticationOptions } = await import('@simplewebauthn/server')
  const rpID = url.hostname
  const registration = await generateRegistrationOptions({ rpID, rpName: 'Fixture', userName: 'test' })
  const authentication = await generateAuthenticationOptions({ rpID })
  for (const [op, input] of [
    ['passkeyCreate', registration],
    ['passkeyGet', authentication],
  ] as const) {
    const wire = JSON.parse(JSON.stringify(input))
    const { hints, ...expected } = wire
    assert.deepEqual(passkeyOptions(op, url, { ...wire, hints: [] }), expected)
    for (const hints of [null, 'bad', ['security-key']]) {
      assert.throws(() => passkeyOptions(op, url, { ...wire, hints }))
    }
  }
})

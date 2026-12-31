import { expect, type Page } from '@playwright/test'
import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
  type WebAuthnCredential,
} from '@simplewebauthn/server'
import { cose, decodeCredentialPublicKey } from '@simplewebauthn/server/helpers'

// All requests terminate in this test process. The RP survives service restarts.
export async function localRP(page: Page, origin: string, algorithm: number) {
  const rpID = new URL(origin).hostname
  let credential: WebAuthnCredential | undefined
  let pending: { create: boolean; challenge: string } | undefined
  let requestedRP = rpID
  await page.route('**/*', async route => {
    const request = route.request()
    const url = new URL(request.url())
    if (url.origin !== origin) return route.abort()
    if (url.pathname === '/login') return route.fulfill({ path: 'tests/passkeys-service.html' })
    if (url.pathname === '/options/create' || url.pathname === '/options/get') {
      const create = url.pathname === '/options/create'
      const options = create
        ? await generateRegistrationOptions({
            rpID,
            rpName: 'Shop',
            userName: 'synthetic',
            userID: Uint8Array.of(1),
            supportedAlgorithmIDs: [-257, algorithm, algorithm === -7 ? -8 : -7],
          })
        : await generateAuthenticationOptions({
            rpID: requestedRP,
            allowCredentials: [{ id: credential!.id }],
          })
      pending = { create, challenge: options.challenge }
      return route.fulfill({ json: options })
    }
    if (url.pathname !== '/verify' || request.method() !== 'POST' || !pending)
      return route.fulfill({ status: 404 })
    const { create, challenge } = pending
    pending = undefined
    const response = request.postDataJSON()
    expect(response.clientExtensionResults).not.toHaveProperty('prf')
    const expected = {
      expectedChallenge: challenge,
      expectedOrigin: origin,
      expectedRPID: rpID,
      requireUserVerification: false,
    }
    if (create) {
      const result = await verifyRegistrationResponse({
        ...expected,
        response,
        supportedAlgorithmIDs: [algorithm],
      })
      expect(result.verified).toBe(true)
      credential = result.registrationInfo!.credential
      expect(credential.id).toBe(response.id)
      expect(decodeCredentialPublicKey(credential.publicKey).get(cose.COSEKEYS.alg)).toBe(algorithm)
    } else {
      expect(response.id).toBe(credential!.id)
      expect(response.response.userHandle).toBe('AQ')
      const result = await verifyAuthenticationResponse({ ...expected, response, credential: credential! })
      expect(result.verified).toBe(true)
      credential!.counter = result.authenticationInfo.newCounter
    }
    return route.fulfill({ status: 204 })
  })
  await page.goto(origin + '/login')
  return (rp = rpID) => { requestedRP = rp }
}

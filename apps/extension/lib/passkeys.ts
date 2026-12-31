import { browser } from 'wxt/browser'
import { approvedTab, type Target } from './policy'

type Action = 'passkeyCreate' | 'passkeyGet'
type Json = Record<string, unknown>
type Command = {
  op: Action
  url: string
  nonce: string
  phase: 'begin' | 'check' | 'finish' | 'cancel'
  credential?: Json
  deadline?: number
}
type Reply = { ok: boolean; credential?: unknown }

function requireSafe(value: unknown): asserts value {
  if (!value) throw Error('Passkey request stopped')
}
function object(value: unknown, keys: string[]): Json {
  requireSafe(value && typeof value === 'object' && !Array.isArray(value))
  requireSafe(Object.keys(value).every((key) => keys.includes(key)))
  return value as Json
}
function decode(value: unknown) {
  requireSafe(typeof value === 'string' && /^[A-Za-z0-9_-]+$/.test(value))
  const bytes = atob(value.replace(/-/g, '+').replace(/_/g, '/'))
  requireSafe(btoa(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') === value)
  return bytes
}

// WebAuthn JSON publicKey options only. Neither the operation nor any
// authorization, account ID or origin is copied from the page.
export function passkeyOptions(op: Action, url: URL, value: unknown) {
  requireSafe(url.protocol === 'https:' && !url.username && !url.password)
  const create = op === 'passkeyCreate'
  const { hints, ...options } = object(value, [
    'hints',
    'challenge',
    'timeout',
    'extensions',
    ...(create
      ? ['rp', 'user', 'pubKeyCredParams', 'excludeCredentials', 'authenticatorSelection', 'attestation']
      : ['rpId', 'allowCredentials', 'userVerification']),
  ])
  // Some RPs serialize an empty default. No authenticator preferences are supported.
  requireSafe(hints === undefined || (Array.isArray(hints) && hints.length === 0))
  const length = decode(options.challenge).length
  requireSafe(length >= 16 && length <= 4096)
  const rp = (create ? object(options.rp, ['name', 'id']).id : options.rpId) ?? url.hostname
  requireSafe(
    typeof rp === 'string' &&
      /^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/.test(rp) &&
      (url.hostname === rp || url.hostname.endsWith('.' + rp)),
  )
  // The native client enforces public suffix and authenticator policy.
  const selection =
    create && options.authenticatorSelection !== undefined
      ? object(options.authenticatorSelection, [
          'residentKey',
          'requireResidentKey',
          'authenticatorAttachment',
          'userVerification',
        ])
      : {}
  requireSafe(
    selection.userVerification !== 'required' &&
      selection.authenticatorAttachment !== 'cross-platform' &&
      options.userVerification !== 'required' &&
      (options.attestation === undefined || options.attestation === 'none'),
  )
  if (create) {
    const user = object(options.user, ['name', 'displayName', 'id'])
    requireSafe(
      typeof user.name === 'string' &&
        user.name.length > 0 &&
        decode(user.id).length <= 64 &&
        Array.isArray(options.pubKeyCredParams),
    )
  }
  if (options.extensions !== undefined) {
    const extensions = object(options.extensions, ['prf', 'credProps'])
    if (extensions.prf !== undefined) {
      const prf = object(extensions.prf, ['eval'])
      if (prf.eval !== undefined) {
        const salts = object(prf.eval, ['first', 'second'])
        decode(salts.first)
        if (salts.second !== undefined) decode(salts.second)
      }
    }
  }
  if (options.timeout !== undefined)
    requireSafe(
      typeof options.timeout === 'number' &&
        Number.isSafeInteger(options.timeout) &&
        options.timeout > 0,
    )
  return options
}

// Accept only the public WebAuthn response for this specific ceremony.
export function publicCredential(op: Action, url: URL, options: Json, value: unknown) {
  const credential = object(value, [
    'id',
    'rawId',
    'type',
    'authenticatorAttachment',
    'response',
    'clientExtensionResults',
  ])
  requireSafe(
    credential.type === 'public-key' && credential.id === credential.rawId && decode(credential.id),
  )
  const create = op === 'passkeyCreate'
  const response = object(credential.response, [
    'clientDataJSON',
    'authenticatorData',
    ...(create
      ? ['attestationObject', 'publicKey', 'publicKeyAlgorithm', 'transports']
      : ['signature', 'userHandle']),
  ])
  requireSafe(
    decode(response.authenticatorData) &&
      decode(create ? response.attestationObject : response.signature),
  )
  const client = JSON.parse(decode(response.clientDataJSON))
  requireSafe(
    client.origin === url.origin &&
      client.challenge === options.challenge &&
      client.type === (create ? 'webauthn.create' : 'webauthn.get') &&
      !client.crossOrigin &&
      !client.topOrigin,
  )
  const extensions = object(credential.clientExtensionResults ?? {}, ['prf', 'credProps'])
  if (extensions.prf !== undefined) {
    requireSafe((options.extensions as Json | undefined)?.prf)
    const prf = object(extensions.prf, ['enabled', 'results'])
    if (prf.results !== undefined) {
      const request = object((options.extensions as Json).prf, ['eval'])
      const salts = object(request.eval, ['first', 'second'])
      const results = object(prf.results, ['first', 'second'])
      requireSafe((results.second === undefined) === (salts.second === undefined))
      requireSafe(
        decode(results.first).length === 32 &&
          (results.second === undefined || decode(results.second).length === 32),
      )
    }
  }
  return credential
}

// Self-contained for scripting.executeScript. The document's isolated world
// owns the return port. No result goes into the DOM or a window broadcast.
export async function passkeyFrame(cmd: Command): Promise<string | null> {
  const scope = globalThis as typeof globalThis & {
    vaultaPasskey?: { nonce: string; op: Action; finish: (credential?: Json) => void }
  }
  type Policy = { allowsFeature: (feature: string) => boolean }
  const doc = document as Document & { permissionsPolicy?: Policy; featurePolicy?: Policy }
  const policy = doc.permissionsPolicy ?? doc.featurePolicy
  const feature =
    cmd.op === 'passkeyCreate' ? 'publickey-credentials-create' : 'publickey-credentials-get'
  const valid = () =>
    policy?.allowsFeature(feature) !== false &&
    window.top === window &&
    isSecureContext &&
    location.protocol === 'https:' &&
    location.href === cmd.url &&
    globalThis.origin === location.origin &&
    document.visibilityState === 'visible'
  const pending = scope.vaultaPasskey
  if (cmd.phase !== 'begin') {
    if (!pending || pending.nonce !== cmd.nonce || pending.op !== cmd.op) return null
    if (cmd.phase === 'check') return valid() ? 'ready' : null
    const send = cmd.phase === 'finish' && cmd.deadline !== undefined &&
      Date.now() < cmd.deadline && valid() && !!cmd.credential
    pending.finish(send ? cmd.credential : undefined)
    return send ? 'sent' : null
  }
  if (!valid() || pending) return null
  const channel = new MessageChannel()
  const port = channel.port1
  return new Promise((resolve) => {
    let timer: number
    const cancel = () => finish()
    const finish = (credential?: Json) => {
      clearTimeout(timer)
      removeEventListener('pagehide', cancel)
      document.removeEventListener('visibilitychange', cancel)
      delete scope.vaultaPasskey
      port.postMessage(credential ? { credential } : { error: 'NotAllowedError' })
      port.close()
      resolve(null)
    }
    scope.vaultaPasskey = { nonce: cmd.nonce, op: cmd.op, finish }
    addEventListener('pagehide', cancel, { once: true })
    document.addEventListener('visibilitychange', cancel, { once: true })
    timer = window.setTimeout(cancel, 2500)
    port.onmessage = (event) => {
      port.onmessage = null
      clearTimeout(timer)
      if (!valid() || typeof event.data !== 'string' || event.data.length > 65536) return cancel()
      timer = window.setTimeout(cancel, 120000)
      resolve(event.data)
    }
    window.postMessage(
      { type: 'vaulta.passkey.v1', operation: cmd.op === 'passkeyCreate' ? 'create' : 'get' },
      location.origin,
      [channel.port2],
    )
  })
}

export async function runPasskey(
  op: Action,
  target: Target,
  verify: () => Promise<void>,
  native: (op: Action, data: object, deadline: AbortSignal) => Promise<Reply>,
) {
  const url = approvedTab(target, target)
  const nonce = crypto.randomUUID()
  async function inject(phase: Command['phase'], credential?: Json, deadline?: number) {
    const command: Command = { op, url: url.href, nonce, phase, credential, deadline }
    const frames = await browser.scripting.executeScript({
      target: { tabId: target.id!, frameIds: [0] },
      world: 'ISOLATED',
      func: passkeyFrame,
      args: [command],
    })
    requireSafe(frames.length === 1 && frames[0]?.frameId === 0)
    return frames[0].result
  }
  await verify()
  const raw = await inject('begin')
  requireSafe(typeof raw === 'string')
  try {
    const options = passkeyOptions(op, url, JSON.parse(raw))
    const deadline = Date.now() + Math.min(120000, Number(options.timeout ?? 120000))
    await verify()
    requireSafe((await inject('check')) === 'ready')
    await verify()
    const remaining = deadline - Date.now()
    requireSafe(remaining > 0)
    const reply = await native(op, { origin: url.origin, options }, AbortSignal.timeout(remaining))
    requireSafe(reply.ok === true)
    const credential = publicCredential(op, url, options, reply.credential)
    await verify()
    requireSafe(Date.now() < deadline && (await inject('finish', credential, deadline)) === 'sent')
  } catch {
    await inject('cancel').catch(() => null)
    throw Error('Passkey request stopped')
  }
}

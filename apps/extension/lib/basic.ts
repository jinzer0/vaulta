import type { Target } from './policy'
type Challenge = {
  type: string
  tabId: number
  frameId: number
  isProxy: boolean
  scheme: string
  url: string
  challenger: { host: string; port: number }
}
export function matchesChallenge(target: Target, challenge: Challenge) {
  try {
    const expected = new URL(target.url!)
    const requested = new URL(challenge.url)
    return (
      expected.protocol === 'https:' &&
      expected.origin === requested.origin &&
      !requested.username &&
      !requested.password &&
      challenge.type === 'main_frame' &&
      challenge.frameId === 0 &&
      challenge.tabId === target.id &&
      !challenge.isProxy &&
      challenge.scheme.toLowerCase() === 'basic' &&
      challenge.challenger.host.toLowerCase() === expected.hostname &&
      challenge.challenger.port === Number(expected.port || 443)
    )
  } catch {
    return false
  }
}
export const basicPermissions = {
  permissions: ['webRequest', 'webRequestAuthProvider'] as ('webRequest' | 'webRequestAuthProvider')[],
}

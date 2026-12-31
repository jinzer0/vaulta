import { browser } from 'wxt/browser'
import { basicPermissions, matchesChallenge } from './basic'
import type { Target } from './policy'

let stop: (() => void) | undefined
export function cancelBasic() {
  stop?.()
}

// No stored credentials. activeTab grants access only on the invoked site.
// Register only for a short, user-initiated window and consume the first challenge.
export async function nextBasic(
  target: Target,
  obtain: (url: string, signal: AbortSignal) => Promise<{ username: string; password: string }>,
) {
  if (!(await browser.permissions.contains(basicPermissions))) throw Error()
  cancelBasic()
  const url = new URL(target.url!)
  const event = browser.webRequest.onAuthRequired
  const errors = browser.webRequest.onErrorOccurred
  const until = Date.now() + 25000
  const lifetime = new AbortController()
  let requestID: string | undefined
  const cleanup = () => {
    lifetime.abort()
    clearTimeout(timer)
    event.removeListener(listener)
    errors.removeListener(onError)
    browser.tabs.onUpdated.removeListener(onUpdate)
    browser.tabs.onRemoved.removeListener(onRemove)
    if (stop === cleanup) stop = undefined
  }
  const onUpdate = (id: number, change: { url?: string }) => {
    if (id === target.id && change.url && new URL(change.url).origin !== url.origin) cleanup()
  }
  const onRemove = (id: number) => {
    if (id === target.id) cleanup()
  }
  const onError = (details: { requestId: string }) => {
    if (details.requestId === requestID) cleanup()
  }
  const listener: Parameters<typeof event.addListener>[0] = (details, respond) => {
    if (!respond) return undefined
    if (lifetime.signal.aborted || requestID !== undefined || !matchesChallenge(target, details)) {
      respond({})
      return undefined
    }
    requestID = details.requestId
    void obtain(details.url, lifetime.signal)
      .then(
        (credentials) => {
          if (lifetime.signal.aborted || Date.now() >= until) return respond({ cancel: true })
          respond({ authCredentials: credentials })
        },
        () => respond({ cancel: true }),
      )
      .finally(cleanup)
    return undefined
  }
  const timer = setTimeout(cleanup, 25000)
  stop = cleanup
  const filter = {
    urls: ['https://' + url.hostname + '/*'], types: ['main_frame' as const], tabId: target.id,
  }
  event.addListener(listener, filter, ['asyncBlocking'])
  errors.addListener(onError, filter)
  browser.tabs.onUpdated.addListener(onUpdate)
  browser.tabs.onRemoved.addListener(onRemove)
}

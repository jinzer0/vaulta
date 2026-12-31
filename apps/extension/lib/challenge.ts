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
  obtain: (url: string) => Promise<{ username: string; password: string }>,
) {
  if (!(await browser.permissions.contains(basicPermissions))) throw Error()
  cancelBasic()
  const url = new URL(target.url!)
  const event = browser.webRequest.onAuthRequired
  const until = Date.now() + 25000
  let cancelled = false
  let consumed = false
  const cleanup = () => {
    cancelled = true
    clearTimeout(timer)
    event.removeListener(listener)
    browser.tabs.onUpdated.removeListener(onUpdate)
    if (stop === cleanup) stop = undefined
  }
  const onUpdate = (id: number, change: { url?: string }) => {
    if (id === target.id && change.url && new URL(change.url).origin !== url.origin) cleanup()
  }
  const listener: Parameters<typeof event.addListener>[0] = (details, respond) => {
    if (!respond) return undefined
    if (cancelled || consumed || !matchesChallenge(target, details)) {
      respond({})
      return undefined
    }
    consumed = true
    void obtain(details.url)
      .then(
        (credentials) => {
          if (cancelled || Date.now() >= until) return respond({ cancel: true })
          respond({ authCredentials: credentials })
        },
        () => respond({ cancel: true }),
      )
      .finally(cleanup)
    return undefined
  }
  const timer = setTimeout(cleanup, 25000)
  stop = cleanup
  event.addListener(
    listener,
    { urls: ['https://' + url.hostname + '/*'], types: ['main_frame'], tabId: target.id },
    ['asyncBlocking'],
  )
  browser.tabs.onUpdated.addListener(onUpdate)
}

export type Site = { rule?: Rule; fill?: boolean; save?: boolean; privateMode?: boolean }
export type Target = {
  windowId?: number
  id?: number
  active: boolean
  url?: string
  incognito: boolean
}

export function approvedTab(now: Target, approved: Target) {
  if (
    !now.active ||
    now.id == null ||
    now.id !== approved.id ||
    now.windowId !== approved.windowId ||
    !now.url ||
    now.url !== approved.url ||
    now.incognito !== approved.incognito
  )
    throw Error('changed')
  const url = new URL(now.url)
  if (url.protocol !== 'https:' || url.username || url.password) throw Error('insecure')
  return url
}
export function permitted(operation: 'fill' | 'save', site: Site, incognito: boolean) {
  if (incognito && (site.privateMode !== true || operation === 'save')) return false
  return site[operation] !== false
}
export function otpDeadline(start: number, remaining: unknown, now: number) {
  if (typeof remaining !== 'number' || !Number.isInteger(remaining) || remaining > 3600)
    throw Error('invalid')
  const until = start + (remaining - 1) * 1000
  if (now >= until || now < start) throw Error('expired')
  return until
}

import { RE2JS } from 're2js'
import { getDomain } from 'tldts'
export type Rule = { mode: 'domain' | 'host' | 'exact' | 'regex'; value: string }

// Optional restrictions apply after the app's same-origin check. They cannot
// add allowed origins. Never copy query parameters or fragments into a rule.
export function matchesRule(url: URL, rule?: Rule) {
  if (!rule) return true
  const { mode, value } = rule
  if (!value || value.length > 256 || url.protocol !== 'https:' || url.username || url.password)
    return false
  if (mode === 'domain') return getDomain(url.hostname, { allowPrivateDomains: true }) === value
  if (mode === 'host') return url.host === value
  if (mode === 'exact') return !url.search && !url.hash && value === url.href
  if (mode === 'regex') {
    const path = url.origin + url.pathname
    try {
      return path.length <= 4096 && RE2JS.matches(value, path)
    } catch {
      return false
    }
  }
  return false
}

export function preferenceKey(target: Target) {
  if (target.incognito && target.windowId == null) throw Error('Unknown window')
  return (
    (target.incognito ? 'private:' + target.windowId + ':' : 'site:') +
    approvedTab(target, target).origin
  )
}

import type { Entry } from './api'

// Only non-secret labels enter this closed shadow tree. The app still grants
// disclosure separately, after selection and a fresh status / URL check.
export function choose({ url, entries }: { url: string; entries: Entry[] }): Promise<string | null> {
  return new Promise((resolve) => {
    if (window.top !== window || location.href !== url || document.visibilityState !== 'visible') {
      resolve(null)
      return
    }
    const state = globalThis as typeof globalThis & { dismissVaulta?: () => void }
    state.dismissVaulta?.()
    const host = document.createElement('div')
    const root = host.attachShadow({ mode: 'closed' })
    const dialog = document.createElement('dialog')
    const title = document.createElement('strong')
    const search = document.createElement('input')
    const results = document.createElement('div')
    const close = document.createElement('button')
    const style = document.createElement('style')
    style.textContent = `
      dialog { border:1px solid #c1d1cb; border-radius:12px; background:white;
        color:#142a34; width:320px; font:15px/1.5 system-ui; max-height:70vh; }
      dialog::backdrop { background:rgba(0,0,0,.25) }
      input,button { font:inherit; width:100%; box-sizing:border-box; text-align:left;
        border:1px solid #bbb; border-radius:7px; padding:7px; margin-top:7px; color:inherit; background:white }
      button { cursor:pointer }
      button:focus,button:hover { background:#12624f; color:white }
    `
    title.textContent = 'Vaulta · ' + location.host
    search.placeholder = 'Search logins'
    close.textContent = 'Cancel'
    function finish(id: string | null) {
      clearInterval(timer)
      delete state.dismissVaulta
      dialog.close()
      host.remove()
      resolve(id)
    }
    const timer = setInterval(() => {
      if (
        location.href !== url ||
        !host.isConnected ||
        document.visibilityState !== 'visible' ||
        Date.now() >= until
      )
        finish(null)
    }, 250)
    const until = Date.now() + 30000
    state.dismissVaulta = () => finish(null)
    close.onclick = () => finish(null)
    dialog.oncancel = () => finish(null)
    function render() {
      results.replaceChildren()
      for (const entry of entries) {
        const label = entry.title + ' · ' + entry.username
        if (!label.toLowerCase().includes(search.value.toLowerCase())) continue
        const button = document.createElement('button')
        button.textContent = label
        button.onclick = (e) => {
          if (e.isTrusted) finish(entry.id)
        }
        results.append(button)
      }
    }
    search.oninput = render
    search.onkeydown = (e) => {
      if (e.isTrusted && e.key === 'Enter' && results.childElementCount === 1) {
        const item = entries.filter((v) =>
          (v.title + ' · ' + v.username).toLowerCase().includes(search.value.toLowerCase()),
        )
        if (item.length === 1) finish(item[0]!.id)
      }
    }
    render()
    dialog.append(title, search, results, close)
    root.append(style, dialog)
    document.documentElement.append(host)
    dialog.showModal()
    search.focus()
  })
}

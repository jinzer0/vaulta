// These helpers run only in the disposable extension's popup document.
export const api = globalThis.browser ?? globalThis.chrome
export function check(ok) {
  if (!ok) throw Error('matrix assertion failed')
}
export const status = () => document.querySelector('header span')?.textContent
export const ready = () => status() && status() !== 'Checking…'
export function wait(predicate) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      watch.disconnect()
      reject(Error('popup timeout'))
    }, 8000)
    const test = () => {
      if (predicate()) {
        clearTimeout(timer)
        watch.disconnect()
        resolve()
      }
    }
    const watch = new MutationObserver(test)
    watch.observe(document.body, {
      childList: true,
      subtree: true,
      attributes: true,
      characterData: true,
    })
    test()
  })
}

export async function click(label, notice, account) {
  const button = [...document.querySelectorAll('button')].find(
    (b) =>
      b.textContent === label &&
      (!account || b.closest('section')?.querySelector('div')?.textContent === account),
  )
  check(button && !button.matches(':disabled'))
  button.click()
  await Promise.resolve()
  await wait(ready)
  if (notice) check(document.querySelector('[role=status]')?.textContent.includes(notice))
}

export async function form(url) {
  const [tab] = await api.tabs.query({ active: true, lastFocusedWindow: true })
  check(tab.url === url)
  return async (markup = null, step = null) => {
    const [frame] = await api.scripting.executeScript({
      target: { tabId: tab.id, frameIds: [0] },
      args: [markup, step],
      func: (markup, step) => {
        if (markup !== null) document.body.innerHTML = '<form>' + markup + '</form>'
        if (step) document.title = step
        return Array.from(document.querySelectorAll('input'), (n) => n.value)
      },
    })
    return frame.result
  }
}

import { strict as assert } from 'node:assert'

// Chrome no longer accepts --load-extension. Use the browser-level CDP command
// behind WebDriver BiDi webExtension.install on Playwright's private pipe.
export async function installChromeExtension(context, extension, expectedId) {
  const session = await context.browser().newBrowserCDPSession()
  try {
    const { id } = await session.send('Extensions.loadUnpacked', { path: extension })
    assert.equal(id, expectedId, 'unexpected Chrome extension ID')
  } finally {
    await session.detach()
  }
}

// The browser action grants activeTab and opens the actual toolbar popup.
// A CDP page target is not the tab target required by Extensions.triggerAction.
export async function triggerBrowserAction(context, id, url) {
  const session = await context.browser().newBrowserCDPSession()
  try {
    const { targetInfos } = await session.send('Target.getTargets', { filter: [{}] })
    const tabs = targetInfos.filter((target) => target.type === 'tab' && target.url === url)
    assert.equal(tabs.length, 1, 'expected exactly one fixture tab')
    await session.send('Extensions.triggerAction', { id, targetId: tabs[0].targetId })
  } finally {
    await session.detach()
  }
}

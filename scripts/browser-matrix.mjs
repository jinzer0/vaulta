import { execFileSync } from 'node:child_process'
import { strict as assert } from 'node:assert'
import { randomUUID } from 'node:crypto'
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { resolve } from 'node:path'
import { createRequire } from 'node:module'
import { setTimeout as sleep } from 'node:timers/promises'
import { installChromeExtension, triggerBrowserAction } from '../tests/browser-matrix/chrome.mjs'
import { firefox } from '../tests/browser-matrix/firefox.mjs'
import { withService } from '../tests/browser-matrix/service.mjs'
import { vivaldi } from '../tests/browser-matrix/vivaldi.mjs'

const html = '<form><input name=username><input type=password></form>'
async function exercise(home) {
  let state = 'starting'
  for (let i = 0; i < 300; i++) {
    await sleep(100)
    try {
      state = readFileSync(home + '/state', 'utf8')
    } catch (e) {
      if (e.code !== 'ENOENT') throw e
    }
    if (state === 'pass disconnect') {
      assert.equal(readFileSync(home + '/saves', 'utf8'), 'new\nupdate\n')
      assert.equal(
        readFileSync(home + '/events', 'utf8'),
        'pair\nexpired\ninterrupt\nlock\nunpair\n',
      )
      return
    }
    if (state.startsWith('fail ')) break
  }
  throw Error('matrix stopped: ' + state)
}

const root = resolve(import.meta.dirname, '..')
const app = root + '/apps/extension'
const load = createRequire(app + '/package.json')
const { chromium } = load('playwright')
const id = 'nogghgfkkepcmjpkgckkhjnofnnknmpg'
const vendors = {
  firefox: ['Firefox', 'org.mozilla.firefox', '43AQ936H96'],
  chrome: ['Google Chrome', 'com.google.Chrome', 'EQHXZ8M8AV'],
  edge: ['Microsoft Edge', 'com.microsoft.edgemac', 'UBF8T346G9'],
  brave: ['Brave Browser', 'com.brave.Browser', 'KL8N8XSYF4'],
  vivaldi: ['Vivaldi', 'com.vivaldi.Vivaldi', '4XF3XNRN6Y'],
}
function verify(browser) {
  const [name, identifier, team] = vendors[browser]
  const apps = browser === 'firefox' ? '/Applications' : root + '/.tools/browser-matrix'
  const bundle = apps + '/' + name + '.app'
  const requirement =
    'anchor apple generic and identifier "' +
    identifier +
    '" and certificate leaf[subject.OU] = "' +
    team +
    '"'
  execFileSync('/usr/bin/codesign', ['--verify', '--deep', '-R=' + requirement, bundle])
  execFileSync('/usr/sbin/spctl', ['--assess', '--type', 'execute', bundle])
  const field = (key) =>
    execFileSync('/usr/bin/plutil', ['-extract', key, 'raw', bundle + '/Contents/Info.plist'], {
      encoding: 'utf8',
    }).trim()
  console.log(browser, field('CFBundleShortVersionString'))
  return bundle + '/Contents/MacOS/' + field('CFBundleExecutable')
}

function fixtureHost(home, gecko, hosts) {
  mkdirSync(hosts, { recursive: true })
  const name = 'local.vaulta.test_' + randomUUID().replaceAll('-', '')
  const host = home + '/test.cjs'
  writeFileSync(
    host,
    '#!' +
      process.execPath +
      '\n' +
      readFileSync(root + '/tests/browser-matrix/native.cjs', 'utf8'),
    { mode: 0o700 },
  )
  writeFileSync(
    hosts + '/' + name + '.json',
    JSON.stringify({
      name,
      description: 'Vaulta synthetic test',
      type: 'stdio',
      path: host,
      ...(gecko
        ? { allowed_extensions: ['vaulta@vaulta.local'] }
        : { allowed_origins: ['chrome-extension://' + id + '/'] }),
    }),
  )
  return name
}

function setup(home, gecko, browser, service) {
  const hostname = service ? 'shop.example.org' : 'shop.test'
  const extension = home + '/extension'
  const vendor = {
    brave: 'BraveSoftware/Brave-Browser',
    vivaldi: 'Vivaldi',
    chrome: 'Google/Chrome',
    edge: 'Microsoft Edge',
  }[browser]
  const support = home + '/Library/Application Support/'
  const profile = gecko ? home + '/profile' : support + vendor
  for (const path of [profile, home + '/Downloads', support]) mkdirSync(path, { recursive: true })
  // The Brave build under test finds the per-user Chrome host path in an
  // isolated home. Never register the fixture in a developer's real account.
  const hostRoot = gecko
    ? support + 'Mozilla'
    : browser === 'brave'
      ? support + 'Google/Chrome'
      : profile
  const hosts = hostRoot + '/NativeMessagingHosts'

  cpSync(app + '/.output/' + (gecko ? 'firefox' : 'chrome') + '-mv3', extension, {
    recursive: true,
  })
  const manifest = JSON.parse(readFileSync(extension + '/manifest.json', 'utf8'))
  assert.equal(manifest.host_permissions, undefined)
  // Only these two adapters open popup.html in a tab without an action gesture.
  if (gecko || browser === 'vivaldi') {
    manifest.host_permissions = ['https://' + hostname + '/*']
    writeFileSync(extension + '/manifest.json', JSON.stringify(manifest))
  }
  const name = service ? 'local.vaulta.connector' : fixtureHost(home, gecko, hosts)
  const bg = extension + '/background.js'
  const source = readFileSync(bg, 'utf8')
  assert.ok(source.includes('local.vaulta.connector'))
  cpSync(root + '/tests/browser-matrix/popup.js', extension + '/popup.js')
  const script = service ? 'service-driver.js' : 'driver.js'
  const driver = readFileSync(root + '/tests/browser-matrix/' + script, 'utf8')
  writeFileSync(
    extension + '/popup.html',
    readFileSync(extension + '/popup.html', 'utf8').replace(
      '</body>',
      '<script type="module" src="driver.js"></script></body>',
    ),
  )
  writeFileSync(extension + '/driver.js', driver.replace('local.vaulta.test', name))
  const open = gecko
    ? '\nbrowser.tabs.create({url:browser.runtime.getURL("/popup.html"),active:false})'
    : browser === 'vivaldi'
      ? `
      ;(() => {
        let opened = false
        const openOnce = (tab) => {
          if (opened || tab.status !== "complete" || tab.url !== "https://${hostname}/login") return
          opened = true
          chrome.tabs.create({url:chrome.runtime.getURL("/popup.html"),active:false})
        }
        chrome.tabs.onUpdated.addListener((id,change,tab) => openOnce(tab))
        // The fixture can finish loading before the worker registers its listener.
        chrome.tabs.query({url:"https://${hostname}/login"}).then(tabs => tabs.forEach(openOnce))
      })()
    `
      : ''
  writeFileSync(bg, source.replaceAll('local.vaulta.connector', name) + open)
  const env = {
    HOME: home,
    CFFIXED_USER_HOME: home,
    TMPDIR: home,
    PATH: '/usr/bin:/bin',
    MOZ_CRASHREPORTER_DISABLE: '1',
  }
  return { profile, extension, env, html, hostname }
}

const ignoreDefaultArgs = [
  '--disable-extensions',
  '--unsafely-disable-devtools-self-xss-warnings',
  '--enable-unsafe-swiftshader',
]
// Run the normal page-level regressions even on browsers that do not load
// development extensions. They are reported independently.
function chromeForms(executablePath, env) {
  const config = env.HOME + '/forms.config.cjs'
  writeFileSync(
    config,
    'module.exports = ' +
      JSON.stringify({
        testDir: app + '/tests',
        testMatch: 'forms.spec.ts',
        workers: 1,
        reporter: 'dot',
        outputDir: env.HOME + '/results',
        use: {
          browserName: 'chromium',
          launchOptions: { executablePath, env, chromiumSandbox: true, ignoreDefaultArgs },
        },
      }),
  )
  execFileSync(
    process.execPath,
    [load.resolve('@playwright/test/cli'), 'test', '--config', config],
    { cwd: app, env, stdio: 'inherit', timeout: 60000 },
  )
  console.log('chrome PASS form functions only')
}

async function chromiumTest({ browser, exe, profile, extension, env, exercise, hostname }) {
  const context = await chromium.launchPersistentContext(profile, {
    executablePath: exe,
    env,
    headless: true,
    chromiumSandbox: true,
    timeout: 30000,
    ignoreDefaultArgs,
    args: browser === 'chrome' ? [] : ['--load-extension=' + extension],
  })
  try {
    if (browser === 'chrome') await installChromeExtension(context, extension, id)
    const page = context.pages()[0]
    const url = 'https://' + hostname + '/login'
    await page.route('**/*', (route) => route.fulfill({ contentType: 'text/html', body: html }))
    await page.goto(url)
    const isVaulta = (w) => w.url() === 'chrome-extension://' + id + '/background.js'
    if (!context.serviceWorkers().some(isVaulta))
      await context.waitForEvent('serviceworker', { predicate: isVaulta, timeout: 8000 })
    await triggerBrowserAction(context, id, url)
    await exercise(() => page.title())
  } finally {
    await context.close()
  }
}

const selected = process.argv.slice(2)
const service = selected[0] === '--service'
if (service) selected.shift()
for (const browser of selected.length ? selected : Object.keys(vendors)) {
  const home = mkdtempSync(service ? '/tmp/vaulta-service-' : tmpdir() + '/vaulta-matrix-')
  try {
    assert.ok(Object.hasOwn(vendors, browser), 'Unknown browser')
    const exe = verify(browser)
    const gecko = browser === 'firefox'
    const options = setup(home, gecko, browser, service)
    if (!service && browser === 'chrome') chromeForms(exe, options.env)

    const launch = gecko ? firefox : browser === 'vivaldi' ? vivaldi : chromiumTest
    const run = (exercise) => launch({ browser, exe, id, ...options, exercise })
    if (service) {
      await withService(root, browser, options.env, run)
      console.log(browser, 'PASS extension + native-host + Swift VaultService')
    } else {
      await run(() => exercise(home))
      console.log(browser, 'PASS extension + native fixture')
    }
  } catch (e) {
    console.error(browser, 'FAIL', e.message.split('\n')[0])
    process.exitCode = 1
  } finally {
    rmSync(home, { recursive: true, force: true, maxRetries: 5 })
  }
}

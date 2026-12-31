import { createServer } from 'node:https'
import { execFileSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { test, expect, chromium } from '@playwright/test'
import { mkdtempSync, rmSync, cpSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'

// Synthetic host registered only inside a throwaway user-data-dir.
test('native messaging handshake', async ({ browserName }, testInfo) => {
  test.skip(browserName !== 'chromium')
  const profile = mkdtempSync(tmpdir() + '/test-vaulta-')
  const extension = testInfo.outputPath('native-extension')
  cpSync(resolve('.output/chrome-mv3'), extension, { recursive: true })
  const manifest = JSON.parse(readFileSync(extension + '/manifest.json', 'utf8'))
  manifest.host_permissions = ['https://127.0.0.1/*']
  manifest.permissions.push(...manifest.optional_permissions)
  delete manifest.optional_permissions
  writeFileSync(extension + '/manifest.json', JSON.stringify(manifest))
  const background = extension + '/background.js'
  writeFileSync(
    background,
    readFileSync(background, 'utf8').replaceAll('local.vaulta.connector', 'local.vaulta.fixture'),
  )
  const host = profile + '/testhost.cjs'
  writeFileSync(
    host,
    `#!${process.execPath}
const chunks=[]
let received=false
process.stdin.on('data',chunk=>{
  if(received)return
  chunks.push(chunk)
  const b=Buffer.concat(chunks)
  if(b.length<4)return
  const end=4+b.readUInt32LE(0)
  if(b.length<end)return
  received=true
  const r=JSON.parse(b.subarray(4,end))
  const reply=r.op==='pair'?{ok:true,token:'test'}:r.token!=='test'?{ok:false}:
    r.op==='fill'?{ok:true,fields:{username:'fixture',password:'sample'}}:r.op==='status'?{ok:true,paired:true,locked:false}:r.op==='search'?{ok:true,entries:[{title:'Native',username:'fixture',id:'1'}]}:{ok:true}
  const data=Buffer.from(JSON.stringify(reply))
  const n=Buffer.alloc(4)
  n.writeUInt32LE(data.length)
  process.stdout.write(Buffer.concat([n,data]),()=>{if(r.lifetime!==true)process.exit()})
})
`,
    { mode: 0o700 },
  )
  mkdirSync(profile + '/NativeMessagingHosts', { recursive: true })
  writeFileSync(
    profile + '/NativeMessagingHosts/local.vaulta.fixture.json',
    JSON.stringify({
      name: 'local.vaulta.fixture',
      description: 'Synthetic',
      path: host,
      type: 'stdio',
      allowed_origins: ['chrome-extension://nogghgfkkepcmjpkgckkhjnofnnknmpg/'],
    }),
  )
  execFileSync(
    'openssl',
    [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-subj',
      '/CN=127.0.0.1',
      '-keyout',
      profile + '/key.pem',
      '-out',
      profile + '/cert.pem',
      '-days',
      '1',
    ],
    { stdio: 'ignore' },
  )
  let protectedPage = false
  const server = createServer(
    { key: readFileSync(profile + '/key.pem'), cert: readFileSync(profile + '/cert.pem') },
    (req, res) => {
      if (
        protectedPage &&
        req.headers.authorization !== 'Basic ' + Buffer.from('fixture:sample').toString('base64')
      ) {
        res.writeHead(401, { 'WWW-Authenticate': 'Basic realm="fixture"' }).end()
      } else
        res
          .writeHead(200, { 'Content-Type': 'text/html' })
          .end(protectedPage ? 'Authorized' : '<input name=username>')
    },
  )
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done))
  const address = server.address()
  if (!address || typeof address === 'string') throw Error()
  const context = await chromium.launchPersistentContext(profile, {
    ignoreHTTPSErrors: true,
    headless: true,
    channel: 'chromium',
    args: ['--disable-extensions-except=' + extension, '--load-extension=' + extension],
  })
  try {
    const popup = context.pages()[0]!
    const page = await context.newPage()
    await page.goto('https://127.0.0.1:' + address.port + '/')
    await popup.goto('chrome-extension://nogghgfkkepcmjpkgckkhjnofnnknmpg/popup.html')
    await popup
      .getByRole('button', { name: 'Pair with Mac app' })
      .evaluate((b) => (b as HTMLButtonElement).click())
    await expect(popup.getByText('Native', { exact: true })).toBeVisible({ timeout: 12000 })
    await popup
      .getByRole('button', { name: 'Use Basic Auth once' })
      .evaluate((b) => (b as HTMLButtonElement).click())
    await expect(popup.getByRole('status')).toContainText('Ready for one')
    protectedPage = true
    await page.reload({ timeout: 8000 })
    await expect(page.locator('body')).toHaveText('Authorized')
  } finally {
    server.close()
    await context.close()
    rmSync(profile, { recursive: true, force: true })
  }
})

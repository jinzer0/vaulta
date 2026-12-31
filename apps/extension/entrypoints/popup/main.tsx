import { useEffect, useState, useRef } from 'react'
import { createRoot } from 'react-dom/client'
import { browser } from 'wxt/browser'
import { oneShotRequest, requestPort, type Request, type View, type Entry } from '../../lib/api'
import { basicPermissions } from '../../lib/basic'
import { permitted, type Rule } from '../../lib/policy'
import './popup.css'

async function send(req: Request): Promise<View> {
  if (oneShotRequest(req.op)) return browser.runtime.sendMessage(req)
  const port = browser.runtime.connect({ name: requestPort })
  const disconnect = () => port.disconnect()
  window.addEventListener('pagehide', disconnect, { once: true })
  try {
    return await new Promise<View>((resolve, reject) => {
      port.onMessage.addListener(resolve)
      port.onDisconnect.addListener(() => {
        void browser.runtime.lastError
        reject(Error('Connector disconnected'))
      })
      port.postMessage(req)
    })
  } finally {
    window.removeEventListener('pagehide', disconnect)
    disconnect()
  }
}
function Mapping({ entry, fill }: { entry: Entry; fill: (mapping: Record<string, string>) => void }) {
  const [mapping, setMapping] = useState<Record<string, string>>({})
  const chosen = Object.fromEntries(Object.entries(mapping).filter(([, v]) => v))
  if (!entry.fieldNames?.length) return null
  return (
    <details>
      <summary>Map fields</summary>
      {entry.fieldNames.map((name) => (
        <label key={name}>
          {name}
          <input
            placeholder="Input name, ID or autocomplete"
            value={mapping[name] ?? ''}
            onChange={(e) => setMapping({ ...mapping, [name]: e.target.value })}
          />
        </label>
      ))}
      <button disabled={!Object.keys(chosen).length} onClick={() => fill(chosen)}>
        Fill mapped fields
      </button>
    </details>
  )
}
function Restriction({ rule, save }: { rule?: Rule; save: (rule?: Rule) => void }) {
  const [mode, setMode] = useState<Rule['mode']>(rule?.mode ?? 'host')
  const [value, setValue] = useState(rule?.value ?? '')
  return (
    <>
      <p>
        Further restrict this site for this session. Enter a public pattern without query, fragment or
        secrets.
      </p>
      <select
        aria-label="Match rule"
        value={mode}
        onChange={(e) => setMode(e.target.value as Rule['mode'])}
      >
        <option value="domain">Registrable domain</option>
        <option value="host">Host with port</option>
        <option value="exact">Exact HTTPS URL</option>
        <option value="regex">RE2 · origin and path</option>
      </select>
      <input
        maxLength={256}
        aria-label="Rule pattern"
        value={value}
        onChange={(e) => setValue(e.target.value)}
      />
      <button disabled={!value || /[?#]/.test(value)} onClick={() => save({ mode, value })}>
        Apply
      </button>
      {rule && <button onClick={() => save()}>Clear restriction</button>}
    </>
  )
}
function Popup() {
  const [view, setView] = useState<View>({ paired: false, ready: false })
  const [query, setQuery] = useState('')
  const [submit, setSubmit] = useState(false)
  const [username, setUsername] = useState('')
  const [busy, setBusy] = useState(true)
  const [notice, setNotice] = useState('')
  const [confirm, setConfirm] = useState<{ id?: string; username: string; nonce: string }>()
  const epoch = useRef(0)
  const { target, origin, paired, ready, site = {}, entries = [], selected } = view
  async function act(req: Request) {
    const version = ++epoch.current
    setBusy(true)
    setConfirm(undefined)
    setNotice('')
    if (req.op === 'unpair') {
      setView({ paired: false, ready: false })
      setQuery('')
      setUsername('')
      setSubmit(false)
    }
    if (req.op === 'save' && req.id)
      req = { ...req, editVersion: entries.find((entry) => entry.id === req.id)?.editVersion }
    const result = await send({ target, ...req }).catch(
      () => ({ paired: false, ready: false, error: 'Connector unavailable.' }) as View,
    )
    if (version !== epoch.current) return
    if (
      result.ready &&
      target &&
      result.target?.url === target.url &&
      result.target?.id === target.id &&
      !['read', 'site', 'pair', 'unpair'].includes(req.op)
    ) {
      result.entries =
        req.op === 'save' && result.editVersion && req.id
          ? entries.map((entry) =>
              entry.id === req.id ? { ...entry, editVersion: result.editVersion } : entry,
            )
          : entries
      result.selected = req.op === 'login' ? req.id : selected
    }
    setView(result)
    if (req.op === 'review' && result.nonce && req.username) {
      setConfirm({ id: req.id, username: req.username, nonce: result.nonce })
    } else setUsername(result.candidate ?? '')
    setBusy(false)
    if (result.actionCompleted && req.op === 'basic')
      setNotice('Ready for one Basic Auth challenge in this tab. Retry within 25 seconds.')
    if (result.actionCompleted && req.op.startsWith('passkey')) setNotice('Passkey request completed.')
    if (result.actionCompleted && ['login', 'otp', 'generate', 'custom', 'save'].includes(req.op))
      setNotice(
        req.op === 'save'
          ? 'Saved in Vaulta.'
          : req.op === 'generate' && !target?.incognito
            ? 'Inserted. Confirm the save before leaving this page.'
            : 'Filled.',
      )
  }
  useEffect(() => {
    void act({ op: 'read' })
  }, [])
  useEffect(() => {
    if (!ready || !target) return
    const timer = setInterval(async () => {
      const version = epoch.current
      const result = await send({ op: 'status', target }).catch(() => undefined)
      if (version !== epoch.current || result?.ready) return
      ++epoch.current
      setView(result ?? { paired: false, ready: false })
      setUsername('')
      setConfirm(undefined)
      setQuery('')
      setNotice('')
      setBusy(false)
    }, 2000)
    return () => clearInterval(timer)
  }, [ready, target])
  const list = entries
    .filter((e) => (e.title + ' ' + e.username).toLowerCase().includes(query.toLowerCase()))
    .sort((a, b) => Number(b.id === selected) - Number(a.id === selected))
  const login = (e: Entry) => !e.kind || e.kind === 'login'
  const allowFill = ready && permitted('fill', site, !!target?.incognito)
  const allowSave = ready && permitted('save', site, !!target?.incognito)
  const permissions = target?.incognito ? (['fill', 'privateMode'] as const) : (['fill', 'save'] as const)
  const matches = entries.filter((e) => login(e) && e.username === username)
  return (
    <>
      <header>
        <strong>Vaulta</strong>
        <span>{busy ? 'Checking…' : ready ? 'Connected' : paired ? 'Unavailable' : 'Disconnected'}</span>
      </header>
      <div className="site">{origin ?? 'Open an HTTPS page to use Vaulta.'}</div>
      {(view.error || notice) && <p role="status">{view.error || notice}</p>}
      {paired && <button onClick={() => act({ op: 'unpair' })}>Disconnect</button>}
      <fieldset disabled={busy}>
        {!paired && target && (!target.incognito || site.privateMode) && (
          <button className="primary" onClick={() => act({ op: 'pair' })}>
            Pair with Mac app
          </button>
        )}
        {paired && !ready && !view.error && (
          <p>Check Vaulta and the active tab. After locking, disconnect and pair again.</p>
        )}
        {allowFill && (
          <>
            <input
              autoFocus
              type="search"
              aria-label="Search logins"
              placeholder="Search this site"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Enter' && list.length === 1 && login(list[0]!))
                  void act({ op: 'login', id: list[0]!.id, submit })
              }}
            />
            {list.some(login) && (
              <button
                onClick={() => {
                  void send({
                    op: 'inline',
                    target,
                    entries: list
                      .filter(login)
                      .map(({ id, title, username }) => ({ id, title, username })),
                    submit,
                  })
                  window.close()
                }}
              >
                Choose on page
              </button>
            )}
            {!list.length && <p>No matching accounts.</p>}
            {list.map((e) => (
              <section key={e.id}>
                <b>{e.title}</b>
                {selected === e.id && <small> · Continue</small>}
                <div>{e.username}</div>
                {login(e) && (
                  <button className="primary" onClick={() => act({ op: 'login', id: e.id, submit })}>
                    Fill login
                  </button>
                )}
                {((login(e) && e.hasOtp !== false) || e.kind === 'otp') && (
                  <button onClick={() => act({ op: 'otp', id: e.id, submit })}>Fill OTP</button>
                )}
                {login(e) && (
                  <button
                    onClick={async () => {
                      try {
                        if (await browser.permissions.request(basicPermissions))
                          return void act({ op: 'basic', id: e.id })
                      } catch {}
                      setNotice('Basic Auth permission unavailable.')
                    }}
                  >
                    Use Basic Auth once
                  </button>
                )}
                <Mapping entry={e} fill={(mapping) => act({ op: 'custom', id: e.id, mapping })} />
              </section>
            ))}
            <label>
              <input type="checkbox" checked={submit} onChange={(e) => setSubmit(e.target.checked)} />
              Submit after login or OTP (POST only)
            </label>
            <button onClick={() => act({ op: 'generate' })}>Generate &amp; insert password</button>
          </>
        )}
        {allowSave && view.candidate !== undefined && (
          <section>
            <b>
              {view.intent === 'change'
                ? 'Password change detected'
                : matches.length
                  ? 'Update matching login'
                  : username && allowFill
                    ? 'New login detected'
                    : 'Save from this form'}
            </b>
            {matches.length > 1 && <p>Several logins match. Choose which one to update.</p>}
            {!username && view.intent === 'change' && (
              <p>Enter the username of the account you changed.</p>
            )}
            <input
              aria-label="Account username"
              value={username}
              placeholder="Username"
              onChange={(e) => {
                setConfirm(undefined)
                setUsername(e.target.value)
              }}
            />
            {confirm ? (
              <>
                <p>
                  Confirm {confirm.id ? 'update' : 'new login'} for {confirm.username} using the password
                  currently in this form?
                </p>
                <button className="primary" onClick={() => act({ op: 'save', ...confirm })}>
                  Confirm save
                </button>
                <button onClick={() => setConfirm(undefined)}>Cancel</button>
              </>
            ) : (
              <>
                {matches.map((e) => (
                  <button key={e.id} onClick={() => act({ op: 'review', id: e.id, username })}>
                    Update {e.title}
                  </button>
                ))}
                {!matches.length && (
                  <button disabled={!username} onClick={() => act({ op: 'review', username })}>
                    Save new login
                  </button>
                )}
              </>
            )}
          </section>
        )}
        {allowFill && <button onClick={() => act({ op: 'cancelBasic' })}>Cancel Basic Auth</button>}
        {(allowFill || allowSave) && (
          <details>
            <summary>Passkeys · experimental</summary>
            <p>Only for pages that support the Vaulta integration.</p>
            {allowSave && <button onClick={() => act({ op: 'passkeyCreate' })}>Register passkey</button>}
            {allowFill && (
              <button onClick={() => act({ op: 'passkeyGet' })}>Sign in with passkey</button>
            )}
          </details>
        )}
        {target && (
          <details open={target.incognito && !site.privateMode}>
            <summary>Site permissions</summary>
            {target.incognito && <p>Use a regular window to save logins or register passkeys.</p>}
            {permissions.map((key) => (
              <label key={key}>
                <input
                  type="checkbox"
                  checked={site[key] ?? key !== 'privateMode'}
                  onChange={(e) => act({ op: 'site', site: { ...site, [key]: e.target.checked } })}
                />
                {
                  {
                    fill: 'Fill credentials',
                    save: 'Save credentials',
                    privateMode: 'Allow in this private window',
                  }[key]
                }
              </label>
            ))}
            <Restriction
              key={origin + JSON.stringify(site.rule)}
              rule={site.rule}
              save={(rule) => act({ op: 'site', site: { ...site, rule } })}
            />
          </details>
        )}
        {!!view.history?.length && (
          <details>
            <summary>Recent requests</summary>
            {view.history.map((r, i) => (
              <div key={i}>
                {new Date(r.time).toLocaleTimeString()} · {r.op} · {r.ok ? 'Done' : 'Stopped'}
              </div>
            ))}
          </details>
        )}
      </fieldset>
    </>
  )
}
createRoot(document.getElementById('root')!).render(<Popup />)

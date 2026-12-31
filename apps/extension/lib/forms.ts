export type FormRequest = {
  url: string
  mode: 'login' | 'generate' | 'otp' | 'inspect' | 'save' | 'custom'
  nonce?: string
  values?: Record<string, string>
  mapping?: Record<string, string>
  deadline?: number
  submit?: boolean
}
export type Plan = {
  intent?: 'login' | 'signup' | 'change'
  nonce: string
  fields: string[]
  values?: Record<string, string>
}

// Serialized by scripting.executeScript. Keep helpers local to the isolated world.
// Bind approval to the actual elements, not just their attributes or location.
export async function formAction(req: FormRequest): Promise<Plan | null> {
  if (
    window.top !== window ||
    location.href !== req.url ||
    location.protocol !== 'https:' ||
    globalThis.origin !== location.origin ||
    !isSecureContext ||
    document.visibilityState !== 'visible'
  )
    return null
  const state = globalThis as typeof globalThis & {
    vaultaPlan?: {
      nonce: string
      nodes: HTMLInputElement[]
      form: HTMLFormElement | null
      destination: string
      fingerprint?: string
      mode: string
      until: number
    }
  }
  const visible = (input: HTMLInputElement) => {
    if (
      !input.isConnected ||
      input.matches(':disabled') ||
      input.readOnly ||
      input.closest('[inert],[hidden],[aria-hidden="true"]')
    )
      return false
    const r = input.getBoundingClientRect()
    if (
      r.width < 12 ||
      r.height < 12 ||
      r.left < 0 ||
      r.top < 0 ||
      r.right > innerWidth ||
      r.bottom > innerHeight
    )
      return false
    for (let p: HTMLElement | null = input; p; p = p.parentElement) {
      const s = getComputedStyle(p)
      if (
        s.visibility !== 'visible' ||
        Number(s.opacity) < 0.9 ||
        s.filter !== 'none' ||
        s.clipPath !== 'none' ||
        (s.maskImage && s.maskImage !== 'none') ||
        s.pointerEvents === 'none'
      )
        return false
    }
    return [0.2, 0.5, 0.8].every(
      (x) => document.elementFromPoint(r.left + r.width * x, r.top + r.height / 2) === input,
    )
  }
  const nodes = Array.from(document.querySelectorAll('input')).filter(visible)
  const token = (n: HTMLInputElement, name: string) =>
    (n.getAttribute('autocomplete') ?? '').toLowerCase().split(/\s+/).includes(name)
  const otp = (n: HTMLInputElement) =>
    token(n, 'one-time-code') || /^(otp|totp|code|verification_code)([-_]?\d+)?$/i.test(n.name)
  const passwords = nodes.filter((n) => n.type === 'password' && !otp(n))
  const user = nodes.filter(
    (n) =>
      !otp(n) &&
      ['text', 'email', 'tel'].includes(n.type) &&
      (n.type === 'email' ||
        /^(username|email|user|login)$/i.test(n.name) ||
        token(n, 'username') ||
        token(n, 'email')),
  )
  const fresh = passwords.filter((n) => token(n, 'new-password'))
  const selected: { node: HTMLInputElement; key: string }[] = []
  const add = (node: HTMLInputElement, key: string) => selected.push({ node, key })
  if (req.mode === 'custom') {
    for (const [key, name] of Object.entries(req.mapping ?? {})) {
      if (!name) return null
      const candidates = nodes.filter(
        (n) =>
          ['text', 'tel', 'email', 'url', 'password', 'month', 'number'].includes(n.type) &&
          (n.name === name || n.id === name || (n.getAttribute('autocomplete') ?? '') === name),
      )
      if (candidates.length !== 1) return null
      add(candidates[0]!, key)
    }
  } else if (req.mode === 'otp') {
    const codes = nodes.filter((n) => ['text', 'tel', 'password', 'number'].includes(n.type) && otp(n))
    if (
      codes.length > 1 &&
      (codes.length < 5 || codes.length > 8 || codes.some((n) => n.maxLength !== 1))
    )
      return null
    for (const node of codes) add(node, 'otp')
  } else {
    if (user.length > 1) return null
    if (user.length && req.mode !== 'generate') add(user[0]!, 'username')
    if (req.mode === 'login') {
      const current = passwords.filter((n) => !fresh.includes(n))
      if (current.length > 1 || (!current.length && document.querySelector('input[type="password"]')))
        return null
      if (current.length) add(current[0]!, 'password')
    } else {
      const targets = fresh.length
        ? fresh
        : passwords.filter(
            (n) => !token(n, 'current-password') || (passwords.length === 1 && req.mode !== 'generate'),
          )
      if (
        !targets.length ||
        targets.length > 2 ||
        (!fresh.length && targets.length > 1 && !targets.some((n) => /confirm|repeat/i.test(n.name)))
      )
        return null
      for (const target of targets) add(target, 'password')
    }
  }
  if (!selected.length || new Set(selected.map((s) => s.node)).size !== selected.length) return null
  const form = selected[0]!.node.form
  function destination() {
    if (
      location.href !== req.url ||
      document.visibilityState !== 'visible' ||
      selected.some(({ node }) => node.form !== form || !visible(node))
    )
      return null
    const controls = selected.map(({ node, key }) => [
      key,
      node.type,
      node.name,
      node.id,
      node.getAttribute('autocomplete'),
    ])
    if (!form) return JSON.stringify(controls)
    const actions = [
      form.getAttribute('action'),
      ...Array.from(
        document.querySelectorAll<HTMLButtonElement | HTMLInputElement>(
          'button[formaction],input[formaction]',
        ),
      )
        .filter((el) => el.form === form)
        .map((el) => el.getAttribute('formaction')),
    ].map((a) => new URL(a || location.href, document.baseURI))
    if (
      actions.some(
        (a) => a.protocol !== 'https:' || a.origin !== location.origin || a.username || a.password,
      )
    )
      return null
    return JSON.stringify([controls, actions, form.getAttribute('method'), form.getAttribute('target')])
  }
  const approved = destination()
  if (!approved) return null
  const fields = [...new Set(selected.map((s) => s.key))]
  const nonce = req.nonce || crypto.randomUUID()
  if (req.mode === 'inspect') {
    // The worker only needs the username and form shape. Do not transmit a
    // password, its length, or any verifier before the user confirms a save.
    const targets = selected.filter(({ key }) => key === 'password')
    const primary = targets[0]?.node
    if (!primary?.value || targets.some(({ node }) => node.value !== primary.value)) return null
    const current = passwords.find((node) => node.form === form && token(node, 'current-password'))
    const changing = current && current !== primary
    if (changing && current.value && current.value === primary.value) return null
    const intent = changing ? 'change' : fresh.length || targets.length > 1 ? 'signup' : 'login'
    return { nonce, fields, intent, values: { username: user[0]?.value ?? '' } }
  }
  // Bind a save confirmation to the visible values without retaining plaintext
  // in the popup, worker or document state while the user reviews the prompt.
  const values: Record<string, string> = {}
  let fingerprint: string | undefined
  if (req.mode === 'save') {
    for (const { node, key } of selected) {
      if (!node.value || (values[key] && node.value !== values[key])) return null
      values[key] = node.value
    }
    const bytes = new TextEncoder().encode(JSON.stringify([nonce, values]))
    fingerprint = String(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
    if (destination() !== approved || selected.some(({ node, key }) => values[key] !== node.value))
      return null
  }
  if (!req.nonce && !req.values) {
    state.vaultaPlan = {
      nonce,
      form,
      destination: approved,
      fingerprint,
      nodes: selected.map((s) => s.node),
      mode: req.mode,
      until: Date.now() + 60000,
    }
    window.setTimeout(() => {
      if (state.vaultaPlan?.nonce === nonce) delete state.vaultaPlan
    }, 60000)
    return { nonce, fields }
  }
  const plan = state.vaultaPlan
  delete state.vaultaPlan
  if (
    !plan ||
    nonce !== plan.nonce ||
    req.mode !== plan.mode ||
    plan.form !== form ||
    plan.destination !== approved ||
    plan.fingerprint !== fingerprint ||
    plan.until <= Date.now() ||
    plan.nodes.length !== selected.length ||
    selected.some(({ node }, i) => node !== plan.nodes[i])
  )
    return null
  if (req.mode === 'save') return { nonce, fields, values }
  if (!req.values) return null
  const split = req.mode === 'otp' && selected.length > 1
  if (split && req.values.otp?.length !== selected.length) return null
  const entries = selected.map(({ node, key }, i) => ({
    node,
    value: split ? req.values!.otp![i]! : req.values![key]!,
  }))
  if (
    entries.some(
      ({ node, value }) =>
        typeof value !== 'string' || !value || (node.maxLength >= 0 && value.length > node.maxLength),
    )
  )
    return null
  const deadline = req.mode === 'otp' ? (req.deadline ?? 0) : undefined
  const otpExpired = () => deadline !== undefined && !(Date.now() < deadline)
  if (otpExpired()) return null
  const previousValues = deadline === undefined ? null : entries.map(({ node }) => node.value)

  // Keep OTP writes provisional until the values and deadline have been checked.
  for (const { node, value } of entries) node.value = value
  if (entries.some(({ node, value }) => node.value !== value) || otpExpired()) {
    if (previousValues) {
      entries.forEach(({ node }, i) => {
        const previous = previousValues[i]!
        if (node.value !== previous) node.value = previous
      })
    }
    return null
  }
  for (const { node } of entries) {
    node.dispatchEvent(new Event('input', { bubbles: true }))
    node.dispatchEvent(new Event('change', { bubbles: true }))
  }
  if (
    req.submit &&
    form &&
    destination() === approved &&
    entries.every(({ node, value }) => node.value === value) &&
    (req.mode === 'login' || req.mode === 'otp') &&
    form.getAttribute('method')?.toLowerCase() === 'post' &&
    !otpExpired()
  ) {
    HTMLFormElement.prototype.requestSubmit.call(form)
  }
  return { nonce, fields }
}

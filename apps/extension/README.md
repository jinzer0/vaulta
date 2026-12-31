# Vaulta browser prototype

Synthetic data only. The unsigned development bundles require local app approval.
Do not use an everyday browser profile or vault.

## Build and test

Use Node 24, npm, Python 3.9 or later, and OpenSSL on macOS or Linux.

```sh
npm ci
npm run typecheck
npm test
npm run build
npx playwright install chromium firefox
npm run e2e
npm audit
```

`npm run build` writes `.output/chrome-mv3` and `.output/firefox-mv3`,
each with `LICENSE` and `Third-Party-Notices.txt`. It verifies the installed
dependency versions and reviewed notices before building. The browser build
requires no Rust toolchain.

The WXT dependency tree pins domutils 4.1.2 for htmlparser2 to avoid older
advisories. Revisit this override on WXT upgrades.

Playwright uses temporary profiles. Most Chromium tests copy the built extension
and grant access to a fixture host. The [action tests](tests/browser-actions.spec.ts)
open the browser popup via CDP and exercise the temporary activeTab grant.
The native test launches a separate synthetic stdio host from a disposable
user-data directory, grants optional webRequest permissions in that copy and
exercises a real loopback HTTPS Basic challenge with a temporary certificate.
Other Chromium tests in `npm run e2e` substitute the native transport. One
restarts Chromium on the same disposable profile to check site preferences,
request history, pairing and POST consent. The private-window test simulates
the tab's private flag and window ID while using the built popup, worker and
browser storage. Browser-level private access still requires manual testing.
The Firefox tests execute form, chooser and passkey functions on fixture pages.
They do not load the Firefox extension or exercise a real Firefox native connector.

The separate [macOS browser matrix](../../docs/browser-matrix.md) exercises
the popup with both a fixture host and the product service in Firefox,
Chrome, Edge, Brave and Vivaldi. Chrome, Edge and Brave use the action popup
with activeTab. Firefox and Vivaldi use a popup tab and a fixture host permission.
On macOS, Brave uses Chrome's host directory.

On macOS, after `scripts/build-app.sh` at the repository root and `npm run build`
here, run `npm run e2e:service`. Each additional Chromium test uses an isolated
profile and a copy of the real Rust native host. A Swift test process starts
the app's UniFFI VaultService with a synthetic KDBX and a private temporary
socket. The test process approves only expected prompts via UniFFI. The tests
cover pairing, login, OTP, mapped fields, passkeys, stale updates and
cancellation after a tab switch, navigation, lock or service restart.
Fresh service processes reopen the same KDBX to verify that the generated
signup and change passwords match what the extension fills.
The [cooperating RP tests](tests/passkeys.md) use SimpleWebAuthn to verify
registration and sign-in with ES256 and EdDSA. They check that deleting a
passkey blocks sign-in and that reopening an encrypted export restores
sign-in with the original key and matching PRF results.
The desktop approval panel and real toolbar gestures still need manual testing.

## Optional browser password prompts

Keep the test profile signed out and disposable. To avoid competing save
prompts, turn off the browser's own offer to save passwords in that profile.

- In [Chrome](https://support.google.com/chrome/answer/95606), open Google Password
  Manager → Settings and turn off **Offer to save passwords and passkeys**.
- In [Firefox](https://support.mozilla.org/en-US/kb/disable-password-saving-firefox),
  search Settings for **Ask to save passwords** and uncheck it.

Repeat login and signup, confirm a save in Vaulta, then check that the browser
does not offer a second save. Re-enable the option to compare or discard the
profile. Vaulta does not request permission to change these preferences.
The macOS service test switches off the Chromium setting in its own temporary
profile and checks it again afterwards. It does not inspect native prompt UI.

## Exercise a development build

1. Follow the app build instructions in the repository. Register
   `local.vaulta.connector` with `scripts/install-native.sh <browser> install`
   in a disposable test account. The manifest is per OS user, beyond one browser profile.
   For Brave, use `scripts/install-native.sh brave install --share-with-chrome`.
   Use the same option for `status` and `remove`. Registration can give both
   browsers access to the connector. Removing a shared manifest affects both.
   A Brave removal keeps an existing Chrome-owned registration. Disconnect in
   the app and remove the extension to revoke access for the test profile.
2. Load `.output/chrome-mv3` as an unpacked Chromium extension or load
   `.output/firefox-mv3/manifest.json` as a temporary Firefox add-on.
   The configured development IDs are `nogghgfkkepcmjpkgckkhjnofnnknmpg`
   and `vaulta@vaulta.local`. Revalidate IDs before any signed distribution.
3. Unlock one synthetic vault. Use an HTTPS fixture and open the toolbar popup
   or press Alt+Shift+L. Pair and approve the search in Vaulta. Choose a login
   in the popup or use **Choose on page**. Tab and Enter work in both lists.
   Each disclosure requires separate approval in the app.
4. For split logins, reopen the popup on the same tab and origin within two
   minutes. The previous selection sorts first. Fill OTP explicitly.
   Form submission is opt-in for POST forms. For signup or changes, enter the
   username, generate or type a password, then save or update **before**
   leaving the form. Open the popup once the visible password fields agree.
   The popup checks the username against the approved suggestions and detects
   current/new-password forms. It never requests a vault password to compare
   an ordinary login. A matching username offers an update, even when the
   password might be unchanged. If fill is blocked, no account lookup runs.
   Review and confirm the account in the popup.
   The visible fields and their values must stay unchanged during confirmation.
   If the vault changed since the last search, reopen the popup and review
   the updated suggestion before trying again.
   The extension does not record page submissions in the background.
5. Map an entry's custom fields to exact input IDs, names or autocomplete
   tokens. This also covers card, identity and address fields. Mapping is
   per action. Unmapped fields are omitted.
6. For HTTP Basic over HTTPS, select **Use Basic Auth once** from an accessible
   page on the same origin, approve the optional permissions and retry in the
   same tab within 25 seconds. Use **Cancel Basic Auth** or deny the app prompt
   to stop. The first matching main-frame non-proxy challenge consumes the grant.
   The browser may cache credentials after successful authentication.
7. For passkeys use the cooperating-page protocol in
   [tests/passkeys-rp.html](tests/passkeys-rp.html). Select the explicit
   register or sign-in button in the popup. The top frame must send WebAuthn
   JSON options on the supplied MessagePort. This experimental path does not
   replace navigator.credentials or install a system passkey provider.
8. Disconnect in the popup, lock the vault and use
   `scripts/install-native.sh <browser> remove` to remove the test manifest.
   Remove the extension to clear persisted site preferences.

## Boundaries

- The app restricts matches to a saved HTTPS origin. A per-origin session
  rule can further restrict suggestions and operations by registrable domain,
  host including a non-default port, exact URL, or full RE2 pattern on origin
  and pathname. Exact rules reject queries and fragments. Enter public patterns
  only. The extension excludes query strings and fragments from native requests.
- Site fill and save settings persist per origin. Private mode defaults off
  and requires a separate grant for each private window and origin. Private
  windows share the app pairing only after this opt-in, omit request history,
  and discard their site preferences when closed. Filling and signing in with
  an existing passkey are available after opt-in. Save logins and register new
  passkeys in a regular window. Disconnect affects all
  windows and invalidates pending native replies. The token, recent operation names and last
  selection use browser session storage. Passwords and OTPs stay out of storage.
  The popup polls status every two seconds. An operation checks pairing and
  page identity again before delivery. A lock after the last check cannot
  retract credentials already sent to a browser or site.
- A page can imitate UI and inspect anything submitted to its own inputs.
  Verify the origin in Vaulta. Hidden, offscreen, ambiguous or changed controls
  and frames are intentionally rejected. Do not rely on the inline chooser
  as an authentication boundary.
- Verify desktop approval UI, real shortcut and context-menu gestures,
  optional permission dialogs, private mode and interaction with browser
  password managers on disposable Firefox, Chrome, Edge, Brave and Vivaldi
  installations before release. Browser settings are left untouched.

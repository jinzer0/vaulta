# macOS UI regression tests

Use a disposable, logged-in macOS 14+ desktop with the screen unlocked, the ABC or U.S. input source selected and UI automation enabled for the test runner. Run the suite alone because it takes keyboard focus. Use full Xcode 16 or newer with `xcresulttool get test-results tests`, XcodeGen 2.49.1 on PATH, Python 3 and the developer build prerequisites. If the create-vault sheet fails to open on the first shortcut, check the active input source before retrying.

Before launching the tests locally, make sure **System Settings → Keyboard → Keyboard navigation** is on for the test account. Both theme cases use Tab to focus native buttons and Space to activate them. The `macos-ui` job enables this setting on its disposable GitHub-hosted runner. The local test script leaves it unchanged.

From the repository root, run

```sh
scripts/build-app.sh
scripts/ui-test.sh
```

The script verifies the signature of `dist/Vaulta.app`, copies the packaged executable, helpers and resources into a temporary Xcode test host, and compares the executable before ad-hoc signing. The host uses its own bundle identifier. Each test creates a private temporary home and a separate IPC directory. XCTest teardown terminates the test app and then removes those directories. The script prints the named test results and discards the project, raw diagnostics, derived data and result bundle when it exits. The test profile contains only synthetic credentials. XCTest can record typed values and screenshots in diagnostic logs.

To exercise a signed candidate directly, use the tests from the candidate's source revision. Quit Vaulta and run `scripts/ui-test.sh --exact-app /path/to/Vaulta.app` on the same disposable desktop. The tests launch the supplied bundle by its URL, use the same isolated synthetic profiles and verify its signature before and after the run.

To check recovery on the signed candidate by itself, run `scripts/ui-test.sh --exact-app /path/to/Vaulta.app --recovery-only`. Confirm ABC or U.S. in the menu bar input source before starting on the unlocked desktop.

The two theme cases sample the empty window background, create a vault, save a login, check masking, lock, restart and reopen. They test keyboard focus from quick search to the matched detail and editor, secure text entry, and locking after revealing a test value. The recovery case tests a write-permission failure, preservation of the unsaved edit, restoration of an earlier encrypted snapshot and reopening both vaults. Actual VoiceOver speech, cross-app keyboard shortcuts, the system clipboard and production signing require separate checks.

The workspace suite also checks private-record masking and persistence, folder moves and sidebar filters, Recent ordering, Trash restore and permanent deletion, generator settings and application to an entry, developer credential fields, and OTP enrollment and countdown. The runner requires a passing result for every selected case.

The hosted workflow opts into the Finder-to-Vaulta shortcut and system clipboard checks on its disposable desktop. Both checks must report an explicit passing result on that workflow.

The hosted workflow runs `scripts/ui-test.sh --workspace-core`, `scripts/ui-test.sh --workspace-details`, and `scripts/ui-test.sh --workspace-recovery-material` on separate runners. Use the same arguments to rerun one group on a disposable desktop. The core group covers workspace and backup recovery. The details group covers records, classification, the generator, Trash, developer credentials, and OTP. The recovery material group checks the recovery key, phrase, and codes through edit, reveal, hide, and reopening.

Run the confirmation selection regression checks from the repository root. They use synthetic control frames and work with the macOS Command Line Tools.

```sh
bash tests/macos-ui/check-confirmation.sh
```

Run the real disk-space failure test on the same disposable desktop after building the app. Select ABC or U.S. input before running it.

```sh
scripts/test-disk-full.sh --apfs --ui
```

The command mounts a private 128 MiB APFS image, fills it until writes return `ENOSPC`, and checks that a GUI save preserves the encrypted file and draft. It frees the space, retries the save, and reopens the vault to check the saved entry. The command detaches the image after the test. To test a notarized candidate directly, quit Vaulta and pass the extracted bundle with `scripts/test-disk-full.sh --apfs --ui --exact-app /path/to/Vaulta.app`. The runner opens that bundle by URL and verifies its signature before and after the test.

## Auto-Type during a macOS screen lock

Use a disposable desktop and a verified signed candidate. Keep the candidate and its bundled CLI from the same extracted app. Give only the candidate Accessibility permission. Create an isolated Vaulta profile and a short private IPC directory, as the exact-app UI runner does. In that profile, open a synthetic test vault containing one Auto-Type login whose username is exactly 1,200 lowercase `x` characters. Use the entry sequence `{USERNAME}`.

Compile the receiver from the repository root. Set `app` and `runtime` to the candidate's absolute bundle path and the IPC directory of the isolated Vaulta session.

```sh
scratch=$(mktemp -d /private/tmp/va-lock.XXXXXXXX)
xcrun swiftc -target arm64-apple-macos14.0 tests/macos-ui/AutoTypeReceiver.swift -o "$scratch/receiver"
codesign --verify --deep --strict "$app"
"$scratch/receiver" "$app/Contents/Helpers/vaulta" "$runtime" "$scratch/baseline.tsv" 1200
```

In the candidate, approve Auto-Type into `Vaulta Auto-Type Target B`. Let the entire username arrive, then click both receiver windows' close buttons. Rerun the receiver with `"$scratch/trial.tsv"` in place of the baseline path. Approve the same action and lock the Mac once after some characters have reached B. Unlock the Mac, wait for a `vault-locked` row after `screen-unlocked`, then open the same synthetic vault file again. Return focus to B and leave it there for the baseline duration plus one second so the first and last samples span the measured interval. Click both receiver windows' close buttons before checking the traces.

```sh
python3 tests/macos-ui/check-autotype.py "$scratch/baseline.tsv" "$scratch/trial.tsv" B 1200
```

The check requires partial input before a real lock and unlock, a locked vault observed by the bundled CLI after screen unlock, a single vault open afterward, and continuous focus with fresh status samples for the baseline duration. The test operator confirms the lock screen and the reopened file path. The trace timestamps the system notification as received by the recorder. Any input after lock, a second target receiving input, or an unexpected edit invalidates the result. The receiver keeps counts and event times and rejects input outside the synthetic sequence. Leave focus on the receiver while measuring. Archive the count-only traces and delete the synthetic vault and profile after the trial.

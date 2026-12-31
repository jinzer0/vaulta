# macOS UI regression tests

Use a disposable, logged-in macOS 14+ desktop with the screen unlocked, the ABC or U.S. input source selected and UI automation enabled for the test runner. Run the suite alone because it takes keyboard focus. Use full Xcode 16 or newer with `xcresulttool get test-results tests`, XcodeGen 2.49.1 on PATH, Python 3 and the developer build prerequisites. If the create-vault sheet fails to open on the first shortcut, check the active input source before retrying.

Before launching the tests locally, make sure **System Settings → Keyboard → Keyboard navigation** is on for the test account. Both theme cases use Tab to focus native buttons and Space to activate them. The `macos-ui` job enables this setting on its disposable GitHub-hosted runner. The local test script leaves it unchanged.

From the repository root, run

```sh
scripts/build-app.sh
scripts/ui-test.sh
```

The script verifies the signature of `dist/Vaulta.app`, copies the packaged executable, helpers and resources into a temporary Xcode test host, and compares the executable before ad-hoc signing. The host uses its own bundle identifier. Each test creates a private temporary home and a separate IPC directory. XCTest teardown terminates the test app and then removes those directories. The script prints the named test results and discards the project, raw diagnostics, derived data and result bundle when it exits. The test profile contains only synthetic credentials. XCTest can record typed values and screenshots in diagnostic logs.

To exercise a signed candidate directly, quit Vaulta and run `scripts/ui-test.sh --exact-app /path/to/Vaulta.app` on the same disposable desktop. The tests launch the supplied bundle by its URL, use the same isolated synthetic profiles and verify its signature before and after the run.

To check recovery on the signed candidate by itself, run `scripts/ui-test.sh --exact-app /path/to/Vaulta.app --recovery-only`. Confirm ABC or U.S. in the menu bar input source before starting on the unlocked desktop.

The two theme cases sample the empty window background, create a vault, save a login, check masking, lock, restart and reopen. They test keyboard focus from quick search to the matched detail and editor, secure text entry, and locking after revealing a test value. The recovery case tests a write-permission failure, preservation of the unsaved edit, restoration of an earlier encrypted snapshot and reopening both vaults. Actual VoiceOver speech, cross-app keyboard shortcuts, the system clipboard and production signing require separate checks.

Run the confirmation selection regression checks from the repository root. They use synthetic control frames and work with the macOS Command Line Tools.

```sh
bash tests/macos-ui/check-confirmation.sh
```

Run the real disk-space failure test on the same disposable desktop after building the app. Select ABC or U.S. input before running it.

```sh
scripts/test-disk-full.sh --apfs --ui
```

The command mounts a private 128 MiB APFS image, fills it until writes return `ENOSPC`, and checks that a GUI save preserves the encrypted file and draft. It frees the space, retries the save, and reopens the vault to check the saved entry. The command detaches the image after the test. To test a notarized candidate directly, quit Vaulta and pass the extracted bundle with `scripts/test-disk-full.sh --apfs --ui --exact-app /path/to/Vaulta.app`. The runner opens that bundle by URL and verifies its signature before and after the test.

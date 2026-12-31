# Vaulta

Vaulta is an experimental local-first password and developer credential manager. It manages logins, one-time codes, recovery documents and developer keys in a KDBX file you control. Core workflows run offline without a server.

**There is no release for real credentials.** Use synthetic data only. Independent security review and release checks are pending.

The first target is a native macOS desktop app built with SwiftUI and AppKit. A shared Rust core connects to Swift through UniFFI. The browser extension uses TypeScript, React and WXT.

The [Milestone 1 implementation plan (한국어)](docs/milestone-1.md) maps the [roadmap](https://github.com/jinzer0/vaulta/issues/1) to implementation steps and release checks. The project owner approved Phases 0–5. Release verification is tracked separately.

## Run the development build

On an Apple Silicon Mac with Swift, Rust and Python 3 installed, run `scripts/build-app.sh` and open `dist/Vaulta.app`. Start with a new synthetic vault. Files created in other clients open read-only. For compatible KDBX 4.x files, use **Create editable copy** to work on a separate file with the same credentials. See the [build and recovery guide](docs/release.md) for toolchain versions, tests and limitations.

- [Compatibility experiments](docs/compatibility.md) and [security design](docs/security-design.md)
- [Browser extension](apps/extension/README.md) and [local CLI](crates/vault-cli/README.md)
- [Local test results](docs/verification-results.md), [validation checklist](docs/validation.md) and [security reporting](SECURITY.md)

To contribute, suggest a use case or a reproducible test on the relevant phase tracker. Keep credentials, vault files, recovery data and vulnerability details out of public issues.

## License

Vaulta's first-party code is licensed under the [Apache License, Version 2.0](LICENSE). Bundled third-party components and data retain their licenses and notices.

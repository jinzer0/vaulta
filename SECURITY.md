# Reporting security issues

Use synthetic data only. Vaulta is an experimental build. Do not entrust it with real credentials.

GitHub private vulnerability reporting will remain disabled for this repository. A dedicated confidential reporting channel has yet to be confirmed.

To ask a maintainer to arrange a channel, open a [public issue](https://github.com/jinzer0/vaulta/issues/new) with only the following request in the title and body. Leave out all details and attachments.

> Could a Vaulta maintainer arrange a private channel for a security report?

Never post a report in public issues, discussions or pull requests. Before sharing details, verify the maintainer’s identity and confirm that only you and authorized maintainers can access the conversation.

Once the channel is confirmed, send a minimal synthetic reproduction privately. Include the affected version, OS, expected result, observed behavior and impact. Exclude passwords, vaults, OTP seeds, keys, recovery documents, unredacted logs and crash dumps.

Maintainers should acknowledge receipt privately, reproduce using disposable data, restrict access to the report, agree on disclosure timing with the reporter, and add a redacted regression test after remediation. Before release, maintainers must confirm a dedicated channel and verify restricted access, receipt and reply with a synthetic report. This check is pending.

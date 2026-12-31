import SwiftUI

struct SSHKey: View {
    @Binding var entry: Entry
    let editing: Bool
    @ObservedObject var model: VaultModel
    var chooseKey: @MainActor () -> URL? = { LocalFile.choose() }
    @FeatureState private var algorithm = "ed25519"
    @FeatureState private var passphrase = ""
    @FeatureState private var certificate = ""
    @FeatureState private var error = ""
    @FeatureState private var operation: Task<Void, Never>?
    private var busy: Bool { operation != nil }

    var body: some View {
        Section("OpenSSH") {
            if editing {
                Picker("Algorithm", selection: $algorithm) {
                    Text("Ed25519").tag("ed25519")
                    Text("RSA").tag("rsa")
                    Text("ECDSA").tag("ecdsa")
                }
                Button(entry.password.isEmpty ? "Generate key" : "Replace with generated key") {
                    submit("sshGenerate", ["algorithm":algorithm])
                }.disabled(busy)
                SecureField("Import passphrase (optional)", text: $passphrase)
                TextField("OpenSSH certificate (optional)", text: $certificate)
                Button("Import private key…") {
                    let draft = model.draftToken
                    guard let url = chooseKey(), model.isEditing(draft) else { return }
                    guard let bytes = try? LocalFile.read(url, limit: 65536),
                          let key = String(data: bytes, encoding: .utf8) else {
                        error = "Choose a local OpenSSH private key."
                        return
                    }
                    submit("sshImport", ["privateKey":key])
                }.disabled(busy)
                if !entry.password.isEmpty && !certificate.isEmpty {
                    Button("Attach certificate") {
                        submit("sshImport", ["privateKey":entry.password])
                    }.disabled(busy)
                }
                Toggle("Offer this key to the SSH agent", isOn: Binding(
                    get: { entry[feature: "agent"] == "true" },
                    set: { entry[feature: "agent"] = String($0) }))
                if busy { ProgressView().controlSize(.small) }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            if !entry[feature: "public"].isEmpty {
                Text(entry[feature: "fingerprint"]).monospaced()
                Button("Copy public key") { model.copy(entry[feature: "public"]) }
                if !entry[feature: "certificate"].isEmpty {
                    Button("Copy certificate") { model.copy(entry[feature: "certificate"]) }
                    if let after = UInt64(entry[feature: "validAfter"]),
                       let before = UInt64(entry[feature: "validBefore"]), after < before {
                        let start = Date(timeIntervalSince1970: Double(after))
                        let end = before == .max ? Date.distantFuture : Date(timeIntervalSince1970: Double(before))
                        LabeledContent("From", value: start.formatted())
                        LabeledContent("Until", value: before == .max ? "Forever" : end.formatted())
                        TimelineView(.explicit([start, end])) { _ in
                            let now = Date.now
                            if now < start {
                                Text("Certificate not yet valid").foregroundStyle(.orange)
                            } else if now >= end {
                                Text("Certificate expired").foregroundStyle(.red)
                            } else {
                                Text("Within validity period")
                            }
                        }
                    } else {
                        Text("Certificate dates unavailable")
                    }
                }
            }
        }.onDisappear { operation?.cancel() }
    }

    private func submit(_ op: String, _ data: Object) {
        let draft = model.draftToken
        guard !busy else { return }
        var body = data
        if op == "sshImport" {
            if !passphrase.isEmpty { body["passphrase"] = passphrase }
            if !certificate.isEmpty { body["certificate"] = certificate }
        }
        passphrase = ""
        operation = Task {
            defer { operation = nil }
            let result = try? await model.requestForDraft(op, body, token: draft)
            guard !Task.isCancelled, model.isEditing(draft), entry.kind == "ssh" else { return }
            guard let reply = result,
                  let key = reply["privateKey"] as? String,
                  let pub = reply["publicKey"] as? String, let hash = reply["fingerprint"] as? String else {
                error = "Key operation failed. Check the key, passphrase and certificate."
                return
            }
            entry.password = key
            entry[feature: "public"] = pub
            entry[feature: "fingerprint"] = hash
            for key in ["certificate", "validAfter", "validBefore"] { entry[feature:key] = reply[key] as? String ?? "" }
            entry[feature: "agent"] = "false"
            certificate = ""
            error = ""
        }
    }
}

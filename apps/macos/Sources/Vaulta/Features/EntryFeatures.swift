import SwiftUI

extension VaultModel {
    func isEditing(_ token: UUID) -> Bool {
        panel == .edit && draft != nil && draftToken == token && !busy
    }

    // A modal file picker or a queued request can outlive its editor. New drafts
    // have no entry ID, and replacing one does not change the vault session.
    func requestForDraft(_ op: String, _ data: Object, token: UUID) async throws -> Object {
        guard !Task.isCancelled, isEditing(token) else { throw Failure.stale }
        let result = try await request(op, data)
        guard !Task.isCancelled, isEditing(token) else { throw Failure.stale }
        return result
    }
}

extension Entry {
    subscript(feature key: String) -> String {
        get { fields.first { $0.name == "Vaulta." + key }?.value ?? "" }
        set {
            let name = "Vaulta." + key
            fields.removeAll { $0.name == name }
            guard !newValue.isEmpty else { return }
            fields.append(EntryField(name: name, value: newValue, kind: "concealed", protected: true))
        }
    }
}

struct EntryFeatures: View {
    @Binding var entry: Entry
    let editing: Bool
    @ObservedObject var model: VaultModel
    @FeatureState private var generating = false

    var body: some View {
        if editing && !["ssh", "otp", "recovery"].contains(entry.kind) {
            Button("Generate credentials…", systemImage: "dice") { generating = true }
                .accessibilityIdentifier("entry.generator.open")
                .sheet(isPresented: $generating) { Generator(entry: $entry, model: model) }
        }
        if ["api", "token", "database"].contains(entry.kind) {
            Section("Credential details") {
                ForEach(["Service", "Scope", "Expiry"], id: \.self) { key in
                    if editing {
                        TextField(key, text: $entry[feature: key],
                                  prompt: Text(key == "Expiry" ? "YYYY-MM-DD" : key))
                            .accessibilityIdentifier("entry.developer." + key.lowercased())
                    } else if !entry[feature: key].isEmpty {
                        LabeledContent(key) {
                            Text(entry[feature: key]).accessibilityIdentifier("entry.developer." + key.lowercased())
                        }
                    }
                }
            }
        }
        if entry.kind == "ssh" {
            SSHKey(entry: $entry, editing: editing, model: model)
        }
        if ["otp", "login"].contains(entry.kind) || !entry.otp.isEmpty {
            Authenticator(entry: $entry, editing: editing, model: model)
        }
        if ["recovery", "otp", "login"].contains(entry.kind) || !entry[feature: "Recovery"].isEmpty {
            RecoveryEditor(raw: $entry[feature: "Recovery"], editing: editing, model: model)
        }
        AttachmentList(files: $entry.attachments, editing: editing, model: model)
        if !entry.trashed {
            Actions(entry: $entry, editing: editing, model: model)
        }
    }
}

private struct Generator: View {
    @Binding var entry: Entry
    @ObservedObject var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    @FeatureState private var options = GeneratorOptions()
    @FeatureState private var nonce = UUID()
    @FeatureState private var value = ""
    @FeatureState private var error = false
    @FeatureState private var entropy = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Generate credentials").font(.title2.bold())
            Picker("Type", selection: $options.kind) {
                ForEach(["password", "passphrase", "username", "pin"], id: \.self) {
                    Text($0 == "pin" ? "PIN" : $0.capitalized).tag($0)
                }
            }.pickerStyle(.segmented).labelsHidden()
                .accessibilityIdentifier("generator.kind")
            Grid(alignment: .leading, verticalSpacing: 10) {
                if options.kind == "passphrase" {
                    Stepper("Words   \(options.words)", value: $options.words, in: 1...32)
                    TextField("Separator", text: $options.separator)
                } else {
                    Stepper("Random characters   \(options.length)", value: $options.length, in: 1...256)
                }
                if options.kind == "password" {
                    HStack {
                        Toggle("a–z", isOn: $options.lower)
                        Toggle("A–Z", isOn: $options.upper)
                        Toggle("0–9", isOn: $options.passwordDigits)
                        Toggle("#?!", isOn: $options.symbols)
                    }
                    Toggle("Require each selected group", isOn: $options.requireEach)
                    TextField("Excluded characters", text: $options.exclude)
                        .accessibilityIdentifier("generator.exclude")
                }
                if options.kind == "username" {
                    Toggle("Include digits", isOn: $options.usernameDigits)
                    TextField("Prefix", text: $options.prefix)
                    TextField("Suffix", text: $options.suffix)
                }
                if ["username", "passphrase"].contains(options.kind) {
                    Picker("Letter case", selection: $options.casing) {
                        ForEach(["lower", "upper", "title"], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
            }
            Divider()
            if error {
                Text("Cannot generate with these settings. Check the length, groups and exclusions.")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("generator.error")
            } else {
                ScrollView {
                    Text(value).font(.title3.monospaced()).frame(maxWidth: .infinity)
                        .accessibilityIdentifier("generator.preview")
                }.frame(height: 55)
                ProgressView(value: min(entropy, 128), total: 128)
                Text("Estimated entropy · \(Int(entropy)) bits").foregroundStyle(.secondary)
                    .accessibilityIdentifier("generator.entropy")
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Regenerate") { nonce = UUID() }
                Button(options.kind == "username" ? "Use username" : "Use password") {
                    if options.kind == "username" { entry.username = value } else { entry.password = value }
                    dismiss()
                }.disabled(value.isEmpty).buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("generator.apply")
            }
        }.frame(width: 395).padding(24)
            .onChange(of: options) { value = ""; nonce = UUID() }
            .task(id: nonce) {
                value = ""
                error = false
                let draft = model.draftToken
                let result = try? await model.requestForDraft("generate", ["options":options.payload], token: draft)
                guard !Task.isCancelled, model.isEditing(draft) else { return }
                guard let generated = result?["value"] as? String,
                      let bits = result?["entropy"] as? NSNumber else { error = true; return }
                value = generated
                entropy = bits.doubleValue
            }
    }
}

private struct Masked: View {
    let id: String
    let label: String
    let name: String
    let value: String
    @ObservedObject var model: VaultModel
    @FeatureState private var visible = false

    var body: some View {
        let identifier = "entry.recovery." + id
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: visible ? value : "••••••••").monospaced().privacySensitive()
                .accessibilityLabel(visible ? Text(verbatim: value) : Text("Hidden"))
                .accessibilityIdentifier(identifier + ".value")
            Button((visible ? "Hide " : "Reveal ") + name, systemImage: visible ? "eye.slash" : "eye") {
                visible.toggle()
            }.labelStyle(.iconOnly).accessibilityIdentifier(identifier + ".reveal")
            Button("Copy " + name, systemImage: "doc.on.doc") { model.copy(value) }
                .labelStyle(.iconOnly).accessibilityIdentifier(identifier + ".copy")
        }.onChange(of: value) { visible = false }
    }
}

private struct RecoveryDisclosureStyle: DisclosureGroupStyle {
    let identifier: String

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    configuration.label
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .accessibilityValue(configuration.isExpanded ? Text("Expanded") : Text("Collapsed"))

            if configuration.isExpanded {
                configuration.content
                    .padding(.leading, 18)
            }
        }
    }
}

private struct RecoveryEditor: View {
    @Binding var raw: String
    let editing: Bool
    @ObservedObject var model: VaultModel
    @FeatureState private var batch = ""
    @FeatureState private var expanded = false
    private var decoded: Recovery? {
        raw.isEmpty ? Recovery() : try? JSONDecoder().decode(Recovery.self, from: Data(raw.utf8))
    }
    private var recovery: Binding<Recovery> {
        Binding(get: { decoded ?? Recovery() }, set: {
            if let data = try? JSONEncoder().encode($0) { raw = String(decoding: data, as: UTF8.self) }
        })
    }

    var body: some View {
        if editing || !raw.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $expanded) {
                    if let record = decoded {
                        Text("Keep a separate backup. If this vault locks, recovery material here may also be unavailable.")
                            .font(.callout).foregroundStyle(.secondary)
                            .accessibilityIdentifier("entry.recovery.backup-warning")
                        if editing {
                            SecureField("Recovery key", text: recovery.key)
                                .accessibilityIdentifier("entry.recovery.input.key")
                            SecureField("Recovery phrase", text: recovery.phrase)
                                .accessibilityIdentifier("entry.recovery.input.phrase")
                            Button("Paste exact phrase") {
                                if let text = NSPasteboard.general.string(forType: .string) {
                                    recovery.wrappedValue.phrase = text
                                }
                            }
                            SecureField("New recovery codes", text: $batch)
                                .accessibilityIdentifier("entry.recovery.input.codes")
                            HStack {
                                Button("Paste lines") {
                                    if let text = NSPasteboard.general.string(forType: .string) { batch = text }
                                }
                                if !batch.isEmpty {
                                    Text("\(batch.split(whereSeparator: \.isNewline).count) lines ready")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            HStack {
                                Button("Import TXT…") {
                                    let session = model.sessionID
                                    guard let file = LocalFile.choose(), session == model.sessionID, let bytes = try? LocalFile.read(file, limit: 65536),
                                          let text = String(data: bytes, encoding: .utf8) else { return }
                                    batch = text
                                }
                                Button(record.codes.isEmpty ? "Add codes" : "Archive and replace codes") {
                                    recovery.wrappedValue.issue(batch)
                                    batch = ""
                                }.disabled(batch.isEmpty)
                            }
                        } else if !record.key.isEmpty {
                            Masked(id: "key", label: "Key", name: "Recovery key", value: record.key, model: model)
                        }
                        ForEach(Array(record.words.enumerated()), id: \.offset) { index, word in
                            let name = "Word \(index + 1)"
                            Masked(id: "word.\(index + 1)", label: name, name: name, value: word, model: model)
                        }
                        if !record.phrase.isEmpty { Button("Copy exact phrase") { model.copy(record.phrase) } }
                        ForEach(Array(record.codes.enumerated()), id: \.offset) { index, code in
                            HStack {
                                if editing {
                                    Toggle("Used", isOn: recovery.codes[index].used)
                                }
                                let name = "Code \(index + 1)"
                                Masked(id: "current.\(index + 1)", label: code.used ? "Used" : name,
                                       name: code.used ? name + ", used" : name, value: code.value, model: model)
                            }
                        }
                        ForEach(Array(record.history.enumerated()), id: \.offset) { batchIndex, batch in
                            DisclosureGroup("Retired \(batch.retired.formatted())") {
                                ForEach(Array(batch.codes.enumerated()), id: \.offset) { codeIndex, code in
                                    let status = code.used ? "Used" : "Unused"
                                    let name = "Retired batch \(batchIndex + 1) code \(codeIndex + 1), \(status.lowercased())"
                                    Masked(id: "retired.\(batchIndex + 1).\(codeIndex + 1)", label: status,
                                           name: name, value: code.value, model: model)
                                }
                            }
                            .disclosureGroupStyle(RecoveryDisclosureStyle(identifier: "entry.recovery.retired.\(batchIndex + 1).section"))
                        }
                    } else {
                        Text("Cannot read recovery data. Original preserved.").foregroundStyle(.red)
                    }
                } label: {
                    Label("Recovery · \(decoded?.unused ?? 0) unused", systemImage: "lifepreserver")
                }
                .disclosureGroupStyle(RecoveryDisclosureStyle(identifier: "entry.recovery.section"))
            }
        }
    }
}

// Use the property wrapper on CLT installations without the SwiftUI State macro plugin.
typealias FeatureState<T> = SwiftUI.State<T>

import SwiftUI
import UniformTypeIdentifiers

@MainActor private func chooseFile(save: Bool = false, key: Bool = false) -> String? {
    let picker: NSSavePanel = save ? NSSavePanel() : NSOpenPanel()
    if !key, let type = UTType(filenameExtension: "kdbx") { picker.allowedContentTypes = [type] }
    if save { picker.nameFieldStringValue = "Vault.kdbx" }
    return picker.runModal() == .OK ? picker.url?.path : nil
}

struct Credentials: View {
    @ObservedObject var model: VaultModel
    let mode: Panel
    @ViewState private var path = ""
    @ViewState private var key = ""
    @ViewState private var password = ""
    @ViewState private var repeated = ""
    @ViewState private var readOnly = false
    @FocusState private var focus: Bool
    @Environment(\.locale) private var locale
    private var L: (String, String) -> String { locale.label }
    private var title: String {
        mode == .open
            ? L("Unlock", "잠금 해제")
            : mode == .create ? L("Create vault", "금고 만들기") : L("Change credentials", "인증 정보 변경")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: "lock.shield").font(.title2.bold())
            if mode != .rotate {
                HStack {
                    TextField("KDBX", text: $path, prompt: Text("Vault.kdbx")).accessibilityIdentifier(
                        "vault.path")
                    Button(L("Choose…", "선택…")) {
                        if let file = chooseFile(save: mode == .create) {
                            path = file
                            focus = true
                        }
                    }
                }
            }
            SecureField(L("Master password", "마스터 암호"), text: $password).accessibilityIdentifier("vault.password")
                .focused($focus)
            if mode != .open {
                SecureField(L("Repeat password", "암호 확인"), text: $repeated).accessibilityIdentifier("vault.repeat")
            }
            HStack {
                TextField(L("Key file (optional)", "키 파일 (선택 사항)"), text: $key)
                Button(L("Choose…", "선택…")) { if let file = chooseFile(key: true) { key = file } }
            }
            if mode == .open {
                Toggle(L("Open read-only", "읽기 전용으로 열기"), isOn: $readOnly)
            } else {
                Text(
                    mode == .create
                        ? "Use a new file. Keep a separate copy of the key file and recovery information."
                        : "Leaving the key file blank removes that factor. Existing backups require the previous credentials."
                )
                .foregroundStyle(.secondary)
            }
            Text(
                "Use synthetic data only. Secrets in the same vault share access. Keep an independent offline backup."
            )
            .font(.callout).foregroundStyle(.secondary)
            MessageStrip(model: model)
            HStack {
                Button(L("Cancel", "취소")) { model.panel = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(title) { submit() }.accessibilityIdentifier("vault.submit").keyboardShortcut(.defaultAction)
                    .disabled(
                        password.isEmpty || (mode != .open && password != repeated)
                            || (mode != .rotate && path.isEmpty))
            }
        }.padding(24).frame(width: 475).disabled(model.busy).interactiveDismissDisabled(model.busy)
            .onAppear {
                model.message = nil
                if mode == .open {
                    path = model.lastPath
                    focus = !path.isEmpty
                }
            }
    }

    private func submit() {
        let secret = password
        let session = model.sessionID
        password = ""
        repeated = ""
        Task {
            guard model.sessionID == session, model.panel == mode else { return }
            if mode == .rotate {
                var body: Object = ["password": secret]
                if !key.isEmpty { body["keyfile"] = key }
                await model.replaceCredentials("rotate", body)
            } else {
                await model.perform {
                    try await model.open(
                        path: path, password: secret, key: key, create: mode == .create, readOnly: readOnly)
                }
            }
        }
    }
}

struct Groups: View {
    @ObservedObject var model: VaultModel
    @ViewState private var source = ""
    @ViewState private var path = ""
    @ViewState private var search: Bool?
    @ViewState private var autoType: Bool?
    private var moving: Bool { !source.isEmpty && path != source }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Folders").font(.title2.bold())
            Picker("Folder", selection: $source) {
                Text("New folder").tag("")
                ForEach(model.groups.filter { !$0.path.isEmpty }) { Text($0.path).tag($0.path) }
            }.accessibilityIdentifier("vault.groups.source").onChange(of: source) {
                let current = model.groups.first { $0.path == source }
                search = current?.search
                autoType = current?.autoType
                path = source
            }
            TextField("Full path", text: $path, prompt: Text("Parent/Child"))
            if moving {
                Text("Moves all children. Inherited settings follow the new parent.")
            } else {
                setting("Search", $search)
                setting("Auto-Type", $autoType)
                if let current = model.groups.first(where: { $0.path == source }) {
                    Text(
                        "Effective search \(current.effectiveSearch ? "on" : "off") · Auto-Type \(current.effectiveAutoType ? "on" : "off")"
                    )
                    .foregroundStyle(.secondary)
                }
            }
            MessageStrip(model: model)
            HStack {
                Button("Cancel") { model.panel = nil }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("vault.groups.cancel")
                Spacer()
                Button(moving ? "Move folder" : "Save folder") {
                    Task {
                        await model.perform {
                            if moving {
                                _ = try await model.request("moveGroup", ["from": source, "to": path])
                            } else {
                                var data: Object = ["path": path]
                                data["search"] = search
                                data["autoType"] = autoType
                                _ = try await model.request("setGroup", data)
                            }
                            model.panel = nil
                            model.filter = .group(path)
                            await model.select(nil)
                            await model.refresh()
                        }
                    }
                }.keyboardShortcut(.defaultAction).disabled(path.isEmpty)
            }
        }.padding(24).frame(width: 450).disabled(model.busy)
    }

    private func setting(_ label: String, _ value: Binding<Bool?>) -> some View {
        Picker(label, selection: value) {
            Text("Inherit").tag(nil as Bool?)
            Text("On").tag(Optional(true))
            Text("Off").tag(Optional(false))
        }.pickerStyle(.segmented)
    }
}

struct Backups: View {
    @ObservedObject var model: VaultModel
    @ViewState private var paths: [String] = []
    @ViewState private var selected: String?
    @ViewState private var confirm = false
    @ViewState private var exported = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Backups & recovery").font(.title2.bold())
            Text(
                "Export encrypted copies to independent offline storage. Open a copy as a vault to inspect it with its original credentials."
            )
            MessageStrip(model: model)
            List(paths, id: \.self, selection: $selected) { file in
                VStack(alignment: .leading, spacing: 4) {
                    Text(URL(fileURLWithPath: file).lastPathComponent)
                    Text(file).font(.caption).foregroundStyle(.secondary)
                }.tag(file)
            }.overlay {
                if paths.isEmpty {
                    ContentUnavailableView("No local versions", systemImage: "clock.arrow.circlepath")
                }
            }
            if exported { Label("Encrypted backup exported", systemImage: "checkmark.circle") }
            HStack {
                Button("Done") { model.panel = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Export encrypted copy…") {
                    let token = model.sessionID
                    if let path = chooseFile(save: true), token == model.sessionID {
                        exported = false
                        Task {
                            await model.perform {
                                _ = try await model.request("export", ["path": path])
                                exported = true
                            }
                        }
                    }
                }
                Button("Restore…") { confirm = true }.disabled(selected == nil || model.readOnly)
            }
        }.padding(24).frame(width: 580, height: 420).disabled(model.busy)
            .task {
                await model.perform {
                    paths = try await model.request("backups")["paths"] as? [String] ?? []
                }
            }
            .alert("Restore the selected version?", isPresented: $confirm) {
                Button("Cancel", role: .cancel) {}
                Button("Restore", role: .destructive) {
                    if let selected { Task { await model.replaceCredentials("restore", ["path": selected]) } }
                }
            } message: {
                Text("Replaces the current vault after verifying this backup with the current credentials.")
            }
    }
}

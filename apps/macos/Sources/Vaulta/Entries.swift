import SwiftUI

extension Entry {
    fileprivate var passwordLabel: String {
        switch kind {
        case "api": "API key"
        case "token": "Token"
        case "database": "Database URL"
        case "ssh": "Private key"
        case "login": "Password"
        default: "Secret"
        }
    }
}

struct ValueLine: View {
    let name: String
    let value: String
    let concealed: Bool
    let field: String
    let copy: () -> Void
    @ViewState private var revealed = false

    private var revealIdentifier: String {
        field.hasPrefix("custom:") ? "entry.reveal." + field : "entry.reveal"
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            HStack {
                if concealed && !revealed {
                    Text("••••••••").accessibilityLabel("Hidden")
                        .accessibilityIdentifier("entry.value." + field)
                } else {
                    Text(verbatim: value).font(concealed ? .body.monospaced() : .body)
                        .accessibilityIdentifier("entry.value." + field)
                }
                Spacer()
                if concealed {
                    Button(revealed ? "Hide" : "Reveal", systemImage: revealed ? "eye.slash" : "eye") {
                        revealed.toggle()
                    }.labelStyle(.iconOnly).accessibilityIdentifier(revealIdentifier)
                }
                Button("Copy " + name, systemImage: "doc.on.doc", action: copy).labelStyle(.iconOnly)
            }
        }
    }
}

struct EntryDetail: View {
    let item: Entry
    @ObservedObject var model: VaultModel
    @ViewState private var confirm = false
    @FocusState private var focused: Bool
    @Environment(\.locale) private var locale
    private var L: (String, String) -> String { locale.label }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                EntryLine(item: item).focusable().focused($focused)
                if !model.readOnly && !item.trashed && item.kind != "passkey" {
                    Button(L("Edit", "편집")) { model.beginEditing(item) }.keyboardShortcut("e")
                        .accessibilityIdentifier("entry.edit")
                }
            }.padding(.horizontal, 18).padding(.vertical, 8)
            Divider()
            Form {
                Section(item.group.isEmpty ? item.kind.capitalized : item.group) {
                    if !item.username.isEmpty { line(L("Username", "사용자 이름"), item.username, "username") }
                    if !item.password.isEmpty { line(item.passwordLabel, item.password, "password") }
                    ForEach(Array(item.urls.enumerated()), id: \.offset) { index, url in
                        ValueLine(name: "URL", value: url, concealed: false, field: "url.\(index)") { model.copy(url) }
                    }
                    if !item.notes.isEmpty { line(L("Notes", "메모"), item.notes, "notes") }
                    if !item.tags.isEmpty { Label(item.tags.joined(separator: " · "), systemImage: "tag") }
                }
                ForEach(Array(item.fields.enumerated()), id: \.offset) { _, field in
                    if !field.name.hasPrefix("Vaulta.") {
                        line(field.name, field.value, "custom:" + field.name)
                    }
                }
                EntryFeatures(entry: .constant(item), editing: false, model: model)
                if !model.readOnly {
                    if item.trashed {
                        Button(L("Restore", "복원")) { Task { await model.change("restoreEntry", id: item.id) } }
                            .accessibilityIdentifier("entry.trash.restore")
                        Button(L("Delete permanently…", "영구 삭제…"), role: .destructive) { confirm = true }
                            .accessibilityIdentifier("entry.trash.delete")
                    } else {
                        Button(L("Move to Trash", "휴지통으로 이동"), role: .destructive) {
                            Task { await model.change("trash", id: item.id) }
                        }.accessibilityIdentifier("entry.trash")
                    }
                }
            }.formStyle(.grouped)
        }
        .onChange(of: model.focusDetail, initial: true) { if model.focusDetail { focused = true } }
        .alert("Permanently delete this entry?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task { await model.change("delete", id: item.id, confirmed: true) }
            }
        } message: {
            Text("This removes the entry and attachments from the current vault. Older backups may retain them.")
        }
    }

    private func line(_ title: String, _ value: String, _ field: String) -> some View {
        ValueLine(name: title, value: value, concealed: item.hidesByDefault(field), field: field) {
            Task { await model.copyField(field, id: item.id) }
        }
    }
}

struct Editor: View {
    @ObservedObject var model: VaultModel
    @ViewState private var discard = false
    @ViewState private var editingNotes = false
    @Environment(\.locale) private var locale
    private var L: (String, String) -> String { locale.label }
    private var entry: Binding<Entry> {
        Binding(get: { model.draft ?? Entry() }, set: { if model.draft != nil { model.draft = $0 } })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(entry.id.wrappedValue.isEmpty ? L("New entry", "새 항목") : L("Edit entry", "항목 편집")).font(
                    .title2.bold())
                Spacer()
                Button(L("Cancel", "취소")) { model.panel = nil }.keyboardShortcut(.cancelAction)
                Button(model.busy ? L("Saving…", "저장 중…") : L("Save", "저장")) {
                    Task { await model.save() }
                }.buttonStyle(.borderedProminent).keyboardShortcut("s").accessibilityIdentifier("entry.save")
                    .disabled(entry.title.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding()
            MessageStrip(model: model)
            if model.message != nil {
                Button("Discard draft and review backups…") { discard = true }.padding(.bottom, 8)
            }
            Form {
                Section {
                    TextField(L("Title", "이름"), text: entry.title).accessibilityIdentifier("entry.title")
                    Picker(L("Type", "유형"), selection: entry.kind) {
                        ForEach(Entry.kinds.filter { $0 != "passkey" }, id: \.self) { Text($0.capitalized) }
                    }.accessibilityIdentifier("entry.kind")
                    TextField(L("Username", "사용자 이름"), text: entry.username).accessibilityIdentifier(
                        "entry.username")
                    if entry.kind.wrappedValue != "ssh" {
                        SecureField(entry.wrappedValue.passwordLabel, text: entry.password)
                            .accessibilityIdentifier("entry.password")
                    }
                    strings(L("URLs", "웹 주소"), entry.urls)
                    if editingNotes || entry.notes.wrappedValue.isEmpty {
                        LabeledContent(L("Notes", "메모")) {
                            TextEditor(text: Binding(
                                get: { entry.notes.wrappedValue },
                                set: {
                                    editingNotes = true
                                    entry.notes.wrappedValue = $0
                                }
                            ))
                            .font(.body)
                            .frame(minHeight: 64, maxHeight: 144)
                            .accessibilityLabel(L("Notes", "메모"))
                            .accessibilityIdentifier("entry.notes")
                        }
                    } else {
                        Button("Reveal and edit notes") { editingNotes = true }
                            .accessibilityIdentifier("entry.notes.reveal")
                    }
                }
                Section(L("Organization", "분류")) {
                    Toggle(L("Favorite", "즐겨찾기"), isOn: entry.favorite)
                        .accessibilityIdentifier("entry.favorite")
                    HStack {
                        TextField(L("Folder", "폴더"), text: entry.group, prompt: Text("Parent/Child"))
                            .accessibilityIdentifier("entry.folder")
                        Menu("Choose") {
                            Button("Root") { entry.group.wrappedValue = "" }
                            ForEach(model.groups) { g in Button(g.path) { entry.group.wrappedValue = g.path } }
                        }.fixedSize()
                    }
                    strings(L("Tags", "태그"), entry.tags)
                }
                Section(L("Custom fields", "사용자 정의 필드")) {
                    ForEach(entry.fields.indices, id: \.self) { i in
                        if !entry.fields[i].name.wrappedValue.hasPrefix("Vaulta.") {
                            CustomField(field: entry.fields[i]) { entry.fields.wrappedValue.remove(at: i) }
                        }
                    }
                    Button("Add field", systemImage: "plus") { entry.fields.wrappedValue.append(EntryField()) }
                        .accessibilityIdentifier("entry.custom.add")
                }
                EntryFeatures(entry: entry, editing: true, model: model)
            }.formStyle(.grouped)
        }.frame(width: 580, height: 610).disabled(model.busy).interactiveDismissDisabled()
            .alert("Discard unsaved changes?", isPresented: $discard) {
                Button("Keep editing", role: .cancel) {}
                Button("Discard", role: .destructive) {
                    model.draft = nil
                    model.message = nil
                    model.panel = .backups
                }
            }
    }

    @ViewBuilder private func strings(_ name: String, _ values: Binding<[String]>) -> some View {
        ForEach(values.indices, id: \.self) { i in
            HStack {
                TextField(name, text: values[i])
                Button("Remove", systemImage: "minus.circle") { values.wrappedValue.remove(at: i) }.labelStyle(
                    .iconOnly)
            }
        }
        Button(name, systemImage: "plus") { values.wrappedValue.append("") }
    }
}

private struct CustomField: View {
    @Binding var field: EntryField
    let remove: () -> Void
    var body: some View {
        VStack {
            HStack {
                TextField(
                    "Name",
                    text: Binding(
                        get: { field.name },
                        set: { value in
                            if !value.hasPrefix("Vaulta.") { field.name = value }
                        })
                ).help("Vaulta. is reserved for built-in fields.")
                    .accessibilityIdentifier("entry.custom.name")
                Picker("Type", selection: $field.kind) {
                    ForEach(["text", "concealed", "boolean", "link"], id: \.self) { Text($0.capitalized) }
                }.fixedSize().accessibilityIdentifier("entry.custom.kind").onChange(of: field.kind) {
                    if field.kind == "boolean" && field.value.isEmpty { field.value = "false" }
                    if field.kind == "concealed" { field.protected = true }
                }
                Button("Remove", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly)
            }
            Toggle("Protected", isOn: $field.protected)
                .accessibilityIdentifier("entry.custom.protected")
            if field.protected || field.kind == "concealed" {
                SecureField("Value", text: $field.value)
                    .accessibilityIdentifier("entry.custom.value")
            } else if field.kind == "boolean" {
                Toggle("Value", isOn: Binding(get: { field.value == "true" }, set: { field.value = String($0) }))
            } else {
                TextField("Value", text: $field.value)
            }
        }
    }
}

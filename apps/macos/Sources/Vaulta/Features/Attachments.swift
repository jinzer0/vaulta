import SwiftUI
import Darwin

extension LocalFile {
    @MainActor static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func read(_ url: URL, limit: Int = maximum) throws -> Data {
        guard url.isFileURL, (url.host ?? "").isEmpty else { throw Failure.invalid }
        let properties = try url.resourceValues(forKeys: [.volumeIsLocalKey, .isRegularFileKey, .isUbiquitousItemKey,
                                                          .isSymbolicLinkKey, .fileSizeKey])
        guard properties.volumeIsLocal == true, properties.isRegularFile == true,
              properties.isUbiquitousItem != true, properties.isSymbolicLink != true,
              let count = properties.fileSize, count <= limit else { throw Failure.invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count == count else { throw Failure.invalid }
        return data
    }

    static func decode(_ attachment: Attachment) throws -> Data {
        guard let bytes = decodedBytes(attachment.data) else { throw Failure.invalid }
        return bytes
    }
}

@MainActor final class AttachmentExport {
    let file: Attachment
    private let session: UUID
    private let selection: UUID
    private let draft: UUID?
    private let entryID: String?
    private var used = false

    init(file: Attachment, model: VaultModel) {
        self.file = file
        session = model.sessionID
        selection = model.selectionToken
        let editing = model.panel == .edit
        draft = editing ? model.draftToken : nil
        entryID = (editing ? model.draft : model.detail)?.id
    }

    func isCurrent(in model: VaultModel) -> Bool {
        guard model.active != nil, session == model.sessionID, selection == model.selectionToken,
              draft == (model.panel == .edit ? model.draftToken : nil) else { return false }
        let source = draft == nil ? model.detail : model.draft
        return source?.id == entryID && source?.attachments.contains(file) == true
    }

    func accepts(_ response: NSApplication.ModalResponse, in model: VaultModel) -> Bool {
        response == .OK && isCurrent(in: model)
    }

    func save(to url: URL, approved: Bool, model: VaultModel) async throws {
        guard approved, !used, !Task.isCancelled, url.isFileURL, (url.host ?? "").isEmpty,
              isCurrent(in: model) else { throw Failure.stale }
        used = true
        let parent = try url.deletingLastPathComponent().resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
        guard parent.volumeIsLocal == true, parent.isUbiquitousItem != true else { throw Failure.invalid }
        let bytes = try LocalFile.decode(file)
        if draft == nil {
            guard let id = entryID else { throw Failure.stale }
            let current = try await model.request("attachment", ["id": id, "name": file.name])
            guard current["data"] as? String == file.data, current["mime"] as? String == file.mime else {
                throw Failure.stale
            }
        }
        _ = try await model.request("status")
        guard !Task.isCancelled, isCurrent(in: model) else { throw Failure.stale }
        // Create a private file in one step, refusing existing targets and symlinks.
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.invalid }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try output.write(contentsOf: bytes)
            try output.close()
        } catch {
            try? output.truncate(atOffset: 0)
            try? output.close()
            throw Failure.invalid
        }
    }
}

struct AttachmentList: View {
    @Binding var files: [Attachment]
    let editing: Bool
    @ObservedObject var model: VaultModel
    @FeatureState private var queue: AttachmentQueue?
    @FeatureState private var highlighted = false
    @FeatureState private var exporting: AttachmentExport?
    @FeatureState private var savePanel: (panel: NSSavePanel, request: AttachmentExport)?
    @FeatureState private var preview: Attachment?
    @FeatureState private var error = ""

    var body: some View {
        if editing || !files.isEmpty {
            Section("Attachments") {
                Text(editing ? "Save this entry to keep files encrypted and available offline. Network downloads are blocked."
                             : "Available offline in this encrypted vault.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                    HStack {
                        Label(file.name, systemImage: "doc").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Preview", systemImage: "eye") { preview = file }.labelsHidden()
                        Button("Export…", systemImage: "square.and.arrow.up") {
                            exporting = AttachmentExport(file: file, model: model)
                        }.labelsHidden().disabled(savePanel != nil)
                        if editing {
                            Button("Remove", systemImage: "minus.circle") { files.remove(at: index) }.labelsHidden()
                        }
                    }
                }
                if editing {
                    Button {
                        let destination = AttachmentDestination(model)
                        let panel = NSOpenPanel()
                        panel.allowsMultipleSelection = true
                        panel.canChooseDirectories = false
                        panel.resolvesAliases = false
                        if panel.runModal() == .OK, (try? destination.validate(model)) != nil {
                            queue = AttachmentQueue(urls: panel.urls, destination: destination)
                        }
                    } label: {
                        Label("Choose or drop local files · 10 MiB each", systemImage: "paperclip")
                            .frame(maxWidth: .infinity).padding(8)
                            .background(.tint.opacity(highlighted ? 0.18 : 0.04), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                        .dropDestination(for: URL.self) { urls, _ in
                            guard !urls.isEmpty else { return false }
                            queue = AttachmentQueue(urls: urls, destination: AttachmentDestination(model))
                            return true
                        } isTargeted: { highlighted = $0 }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }.sheet(item: $queue) { request in
                AttachmentQueueView(model: model, destination: request.destination, urls: request.urls)
            }.sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
                if let preview { Preview(file: preview) }
            }.alert("Export unencrypted file?", isPresented: Binding(
                get: { exporting != nil }, set: { if !$0 { exporting = nil } }), presenting: exporting
            ) { request in
                Button("Cancel", role: .cancel) {}
                Button("Save plaintext…", role: .destructive) { export(request) }
            } message: { request in
                Text("“\(request.file.name)” will be readable outside Vaulta, including by backup and indexing services.")
            }
            .onChange(of: savePanel?.request.isCurrent(in: model)) { _, current in
                if current == false { cancelSavePanel() }
            }
            .onDisappear { cancelSavePanel() }
        }
    }

    private func export(_ request: AttachmentExport) {
        guard savePanel == nil, request.isCurrent(in: model) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (request.file.name as NSString).lastPathComponent
        savePanel = (panel, request)
        panel.begin { [weak panel] response in
            guard let panel, savePanel?.panel === panel else { return }
            savePanel = nil
            guard request.accepts(response, in: model), let target = panel.url else { return }
            Task {
                do {
                    try await request.save(to: target, approved: true, model: model)
                    error = ""
                } catch { self.error = "Export failed. Choose a new file and check attachment integrity." }
            }
        }
    }

    private func cancelSavePanel() {
        guard let panel = savePanel?.panel else { return }
        // Invalidate the completion before asking AppKit to close the panel.
        savePanel = nil
        panel.cancel(nil)
    }
}

private struct Preview: View {
    let file: Attachment
    @FeatureState private var page = 1
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            HStack {
                Text(file.name).font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            switch LocalFile.preview(file.data, page: page) {
            case .pdf(let image, let pages):
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                Stepper("Page \(page) of \(pages)", value: $page, in: 1...pages)
            case .image(let image):
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            case .text(let text):
                ScrollView { Text(verbatim: text).font(.body.monospaced()).frame(maxWidth: .infinity, alignment: .leading) }
            case .unsupported: Text("Unsupported or damaged document.")
            case .damaged: Text("Attachment is damaged or exceeds 10 MiB.")
            }
        }.privacySensitive().padding().frame(width: 550, height: 625)
    }
}

private struct AttachmentQueue: Identifiable {
    let id = UUID()
    let urls: [URL]
    let destination: AttachmentDestination
}

private struct AttachmentQueueView: View {
    @ObservedObject var model: VaultModel
    let destination: AttachmentDestination
    @FeatureState var urls: [URL]
    @FeatureState private var fileLimit = 10
    @FeatureState private var batchLimit = 20
    @FeatureState private var attempt: UUID?
    @FeatureState private var fraction = 0.0
    @FeatureState private var message = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Offline attachment queue").font(.title2.bold())
            Text("Local files only. Network and cloud downloads are blocked. Save the entry to keep these files in the vault.")
                .foregroundStyle(.secondary)
            List(Array(urls.enumerated()), id: \.offset) { index, url in
                HStack {
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Remove from queue", systemImage: "minus.circle") {
                        urls.remove(at: index)
                    }.labelsHidden().disabled(attempt != nil)
                }
            }.frame(height: 140)
            HStack {
                Stepper("Per file · \(fileLimit) MiB", value: $fileLimit, in: 1...10)
                Spacer()
                Stepper("Batch · \(batchLimit) MiB", value: $batchLimit, in: 1...20)
            }.disabled(attempt != nil)
            if attempt != nil {
                ProgressView("Importing · \(fraction.formatted(.percent))", value: fraction)
            } else if !message.isEmpty {
                Text(message).foregroundStyle(.secondary)
            }
            HStack {
                Button(attempt == nil ? "Close" : "Cancel transfer") {
                    if attempt == nil { dismiss() }
                    else {
                        attempt = nil
                        message = "Cancelled. No files added."
                    }
                }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(message.isEmpty ? "Add to draft" : "Retry") {
                    fraction = 0
                    message = ""
                    attempt = UUID()
                }.disabled(urls.isEmpty || attempt != nil).buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 440).privacySensitive()
            .interactiveDismissDisabled(attempt != nil)
            .onChange(of: model.sessionID) { dismiss() }
            .onChange(of: model.selectionToken) { dismiss() }
            .onChange(of: model.draftToken) { dismiss() }
            .task(id: attempt) {
                guard let token = attempt else { return }
                do {
                    try destination.validate(model)
                    let batch = AttachmentTransfer(urls, perFile: fileLimit * 1024 * 1024,
                                                   budget: batchLimit * 1024 * 1024)
                    let names = model.draft?.attachments.map(\.name) ?? []
                    let files = try await batch.read(existing: names) { bytes, total in
                        Task { @MainActor in
                            if attempt == token { fraction = max(fraction, Double(bytes) / Double(total)) }
                        }
                    }
                    guard !Task.isCancelled, attempt == token else { return }
                    try destination.append(files, to: model)
                    dismiss()
                } catch {
                    guard !Task.isCancelled, attempt == token else { return }
                    message = (error as? AttachmentTransfer.Problem ?? .missing).localizedDescription
                    attempt = nil
                }
            }
    }
}

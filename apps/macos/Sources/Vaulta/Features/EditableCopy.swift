import SwiftUI

extension VaultModel {
    func createEditableCopy(at destination: URL, session: UUID, locale: Locale = .current) async {
        guard panel == .editableCopy, session == sessionID, let source = active,
            source.canCreateEditableCopy, !Task.isCancelled else { return }
        await perform {
            let unavailable = locale.label(
                "Choose a new KDBX filename. Existing files cannot be replaced.",
                "새 KDBX 파일 이름을 지정하세요. 기존 파일은 덮어쓸 수 없습니다.")
            // The core also enforces exclusive creation at publication time.
            guard destination.isFileURL, destination.pathExtension.lowercased() == "kdbx",
                destination.standardizedFileURL != URL(fileURLWithPath: source.path).standardizedFileURL,
                !FileManager.default.fileExists(atPath: destination.path)
            else {
                report(unavailable)
                return
            }
            do {
                _ = try await request("createEditableCopy", ["path": destination.path])
                panel = nil
            } catch Failure.core("alreadyExists") {
                report(unavailable)
            } catch Failure.core("verification") {
                report(locale.label("Vaulta couldn’t verify the copy. Keep using the original read-only file.",
                                    "사본을 검증하지 못했습니다. 읽기 전용 원본을 계속 사용하세요."))
            }
        }
    }
}

struct EditableCopy: View {
    @ObservedObject var model: VaultModel
    @Environment(\.locale) private var locale
    @ViewState private var folder: URL?
    @ViewState private var picker: NSOpenPanel?
    @ViewState private var name = "Vaulta Copy"
    private var L: (String, String) -> String { locale.label }

    private var destination: URL? {
        let stem = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty, !stem.contains("/"), !stem.contains("\0") else { return nil }
        return folder?.appendingPathComponent(stem + ".kdbx", isDirectory: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L("Create editable copy", "편집용 사본 만들기"), systemImage: "doc.on.doc").font(.title2.bold())
            Text(model.active?.path ?? "").foregroundStyle(.secondary)
            Text(L("The original stays read-only. Open the independent copy separately with the same password and key file, if used. Changes won’t sync.",
                   "원본은 읽기 전용으로 유지됩니다. 같은 암호와 기존 키 파일(사용한 경우)로 사본을 따로 여세요. 변경 사항은 동기화되지 않습니다."))
            Text(L("Only compatible KDBX 4.x files are supported. Keep the original and check the copy before editing. Some app-specific data may not be preserved.",
                   "호환되는 KDBX 4.x 파일만 지원합니다. 다른 앱의 고유 데이터가 유지되지 않을 수 있으니 원본을 보관하고 편집 전에 사본을 확인하세요."))
            HStack {
                Button(L("Choose folder…", "폴더 선택…")) { chooseFolder() }
                Text(folder?.path ?? L("No folder selected", "폴더를 선택하세요")).lineLimit(2).truncationMode(.middle)
            }
            HStack {
                TextField(L("New filename", "새 파일 이름"), text: $name)
                Text(".kdbx")
            }
            MessageStrip(model: model)
            HStack {
                Button(L("Cancel", "취소")) { model.panel = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("Create copy", "사본 만들기")) {
                    guard let destination else { return }
                    let session = model.sessionID
                    Task { await model.createEditableCopy(at: destination, session: session, locale: locale) }
                }.disabled(destination == nil).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 480)
            .disabled(model.busy || picker != nil).interactiveDismissDisabled(model.busy)
            .onDisappear { picker?.cancel(nil) }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        picker = panel
        panel.begin { response in
            picker = nil
            if response == .OK { folder = panel.url }
        }
    }
}

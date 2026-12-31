import Darwin
import Foundation
import UniformTypeIdentifiers

struct AttachmentTransfer {
    enum Problem: LocalizedError, Equatable {
        case localOnly, duplicate, fileLimit, budget, missing

        var errorDescription: String? {
            switch self {
            case .localOnly: "Choose regular files stored on this Mac. Network, cloud and linked files are blocked."
            case .duplicate: "Each file needs a unique name within the entry and this queue."
            case .fileLimit: "A file exceeds the selected file limit."
            case .budget: "The queue exceeds your batch limit. Remove files or increase the limit."
            case .missing: "A file changed or could not be read. Check the original and retry."
            }
        }
    }

    let urls: [URL]
    let perFile: Int
    let budget: Int

    init(_ urls: [URL], perFile: Int = LocalFile.maximum, budget: Int = 2 * LocalFile.maximum) {
        self.urls = urls
        self.perFile = min(perFile, LocalFile.maximum)
        self.budget = min(budget, 2 * LocalFile.maximum)
    }

    // Check the entire queue before reading any file contents.
    func plan(existing: [String]) throws -> [Int] {
        var names = Set(existing)
        var remaining = budget
        return try urls.map { url in
            try Task.checkCancellation()
            guard url.isFileURL, (url.host ?? "").isEmpty else { throw Problem.localOnly }
            guard names.insert(url.lastPathComponent).inserted else { throw Problem.duplicate }
            let path = url.resolvingSymlinksInPath().pathComponents
            guard !path.contains("CloudStorage"), !path.contains("Mobile Documents") else { throw Problem.localOnly }
            guard let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .isRegularFileKey,
                .isUbiquitousItemKey, .isSymbolicLinkKey, .fileSizeKey])
            else { throw Problem.missing }
            guard values.volumeIsLocal == true, values.isRegularFile == true, values.isUbiquitousItem != true,
                  values.isSymbolicLink != true else { throw Problem.localOnly }
            guard let size = values.fileSize else { throw Problem.missing }
            guard size <= perFile else { throw Problem.fileLimit }
            guard size <= remaining else { throw Problem.budget }
            remaining -= size
            return size
        }
    }

    func read(existing: [String], progress: @Sendable (Int, Int) -> Void) async throws -> [Attachment] {
        try readLocally(existing: existing, progress: progress)
    }

    // Keep the thread policy in a synchronous scope. Opening a placeholder must never hydrate it.
    private func readLocally(existing: [String], progress: (Int, Int) -> Void) throws -> [Attachment] {
        let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
        guard previous >= 0, setiopolicy_np(policy, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0
        else { throw Problem.localOnly }
        defer { setiopolicy_np(policy, IOPOL_SCOPE_THREAD, previous) }
        let sizes = try plan(existing: existing)
        let total = sizes.reduce(0, +)
        var completed = 0
        return try zip(urls, sizes).map { url, size in
            try Task.checkCancellation()
            let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw Problem.missing }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var info = stat()
            var volume = statfs()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_flags & UInt32(SF_DATALESS) == 0, fstatfs(fd, &volume) == 0,
                  volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw Problem.localOnly }
            guard info.st_size == size else { throw Problem.missing }
            let modified = info.st_mtimespec
            let changed = info.st_ctimespec
            var data = Data()
            while data.count < size {
                try Task.checkCancellation()
                guard let chunk = try file.read(upToCount: min(256 * 1024, size - data.count)), !chunk.isEmpty
                else { throw Problem.missing }
                data.append(chunk)
                completed += chunk.count
                progress(completed, total)
            }
            try Task.checkCancellation()
            guard fstat(fd, &info) == 0, info.st_size == size,
                  info.st_mtimespec.tv_sec == modified.tv_sec, info.st_mtimespec.tv_nsec == modified.tv_nsec,
                  info.st_ctimespec.tv_sec == changed.tv_sec, info.st_ctimespec.tv_nsec == changed.tv_nsec
            else { throw Problem.missing }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            return Attachment(name: url.lastPathComponent, mime: mime, data: data.base64EncodedString())
        }
    }
}

@MainActor struct AttachmentDestination {
    let session: UUID
    let selection: UUID
    let draft: UUID
    let entry: String?

    init(_ model: VaultModel) {
        session = model.sessionID
        selection = model.selectionToken
        draft = model.draftToken
        entry = model.draft?.id
    }

    func validate(_ model: VaultModel) throws {
        model.poll()
        guard !model.readOnly, model.panel == .edit, !model.busy, session == model.sessionID,
              selection == model.selectionToken, draft == model.draftToken,
              entry != nil, entry == model.draft?.id else { throw Failure.stale }
    }

    func append(_ files: [Attachment], to model: VaultModel) throws {
        try validate(model)
        var names = Set(model.draft?.attachments.map(\.name) ?? [])
        guard files.allSatisfy({ names.insert($0.name).inserted }) else { throw Failure.invalid }
        model.draft?.attachments.append(contentsOf: files)
    }
}

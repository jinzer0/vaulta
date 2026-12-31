import Foundation
import Testing
@testable import Vaulta

@Test(.enabled(if: ProcessInfo.processInfo.environment["VAULTA_TEST_NETWORK_ATTACHMENT_FIXTURE"] != nil))
func attachmentRejectsRealNetworkVolume() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["VAULTA_TEST_NETWORK_ATTACHMENT_FIXTURE"])
    let isAbsolutePath = path.hasPrefix("/") && !path.utf8.contains(0)
    try #require(isAbsolutePath, "Configure the fixture with an absolute filesystem path.")

    let fixture = URL(fileURLWithPath: path, isDirectory: false)
    let resolvedComponents = fixture.resolvingSymlinksInPath().pathComponents
    let isOrdinaryFilePath = fixture.isFileURL && (fixture.host ?? "").isEmpty
        && !resolvedComponents.contains("CloudStorage") && !resolvedComponents.contains("Mobile Documents")
    try #require(isOrdinaryFilePath, "Use a hostless file URL outside cloud storage.")

    // Query metadata only. Opening the fixture could trigger a download on some mounts.
    let metadata = try? fixture.resourceValues(forKeys: [
        .volumeIsLocalKey, .isRegularFileKey, .isReadableKey, .isSymbolicLinkKey, .isUbiquitousItemKey, .fileSizeKey,
    ])
    try #require(metadata?.volumeIsLocal == false, "The fixture must report a nonlocal volume.")
    let isReadableRegularFile = metadata?.isRegularFile == true && metadata?.isReadable == true
        && metadata?.isSymbolicLink == false && metadata?.isUbiquitousItem != true
    try #require(isReadableRegularFile, "Use a readable regular file without a symlink or cloud placeholder.")
    let size = try #require(metadata?.fileSize, "The fixture must report its file size.")
    let fitsAttachmentLimit = (1...LocalFile.maximum).contains(size)
    try #require(fitsAttachmentLimit, "The fixture must be nonempty and within the attachment size limit.")

    let manager = FileManager.default
    let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    do {
        try manager.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer {
            do { try manager.removeItem(at: scratch) }
            catch { Issue.record("The local control directory could not be removed.") }
        }
        let localName = fixture.lastPathComponent == "local.bin" ? "local-control.bin" : "local.bin"
        let local = scratch.appendingPathComponent(localName)
        let bytes = Data(repeating: 0xA5, count: size)
        try bytes.write(to: local)

        let localTransfer = AttachmentTransfer([local])
        let localPlanMatches = try localTransfer.plan(existing: []) == [size]
        #expect(localPlanMatches, "Preflight must accept the same-size local control.")

        // The local item comes first so a read before full preflight would report progress.
        let mixed = AttachmentTransfer([local, fixture])
        do {
            _ = try mixed.plan(existing: [])
            Issue.record("Mixed preflight accepted the network fixture.")
            return
        } catch AttachmentTransfer.Problem.localOnly {
        } catch {
            Issue.record("Mixed preflight must throw AttachmentTransfer.Problem.localOnly.")
            return
        }

        do {
            _ = try await mixed.read(existing: []) { _, _ in
                Issue.record("Mixed read reported progress before rejecting the network fixture.")
            }
            Issue.record("Mixed read accepted the network fixture.")
        } catch AttachmentTransfer.Problem.localOnly {
        } catch {
            Issue.record("Mixed read must throw AttachmentTransfer.Problem.localOnly.")
        }

        do {
            _ = try LocalFile.read(fixture)
            Issue.record("LocalFile.read accepted the network fixture.")
        } catch Failure.invalid {
        } catch {
            Issue.record("LocalFile.read must throw Failure.invalid for the network fixture.")
        }

        let imported = try await localTransfer.read(existing: []) { _, _ in }
        let importMatches = try imported.map(LocalFile.decode) == [bytes]
        #expect(importMatches, "Async import must return the local control bytes.")
        let readMatches = try LocalFile.read(local) == bytes
        #expect(readMatches, "LocalFile.read must return the local control bytes.")
    } catch {
        Issue.record("The scratch attachment could not be prepared or read.")
    }
}

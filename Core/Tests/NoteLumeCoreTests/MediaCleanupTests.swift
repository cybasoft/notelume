import Foundation
import Testing
@testable import NoteLumeCore

@Suite struct MediaCleanupTests {
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])
    private let week: TimeInterval = 7 * 24 * 3600

    private func addImage(_ sb: Sandbox, owner: UUID = UUID(), name: String? = nil, age: TimeInterval = 0) throws -> String {
        let file = name ?? "\(owner.uuidString.lowercased())_\(UUID().uuidString.prefix(6).lowercased()).png"
        let dir = sb.notes.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(file)
        try png.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return file
    }

    private func inMedia(_ sb: Sandbox, _ file: String) -> Bool {
        FileManager.default.fileExists(atPath: sb.notes.appendingPathComponent("media/\(file)").path)
    }

    private func inQuarantine(_ sb: Sandbox, _ file: String) -> Bool {
        FileManager.default.fileExists(atPath: sb.notes.appendingPathComponent(".trash/media/\(file)").path)
    }

    @Test func onlyNoteLumeNamedImagesAreManaged() {
        #expect(MediaSweeper.isManagedName("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa_0a1b2c.png"))
        #expect(MediaSweeper.isManagedName("AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA_0A1B2C.PNG".lowercased()))
        for name in ["photo.png", "diagram.jpg", "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa.png",
                     "x_aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa_0a1b2c.png.bak"] {
            #expect(!MediaSweeper.isManagedName(name))
        }
    }

    @Test func unusedImagesAreSetAsideAndUsedOrUnmanagedOnesStay() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let noteID = UUID()
        let used = try addImage(sb, owner: noteID, age: week)
        let unused = try addImage(sb, owner: noteID, age: week)
        let own = try addImage(sb, name: "my-diagram.png", age: week)
        try sb.writeRaw("---\nid: \(noteID.uuidString.lowercased())\n---\n![image](media/\(used))\n", id: noteID)

        let report = await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)

        #expect(report.quarantined == [unused])
        #expect(inMedia(sb, used) && inMedia(sb, own))
        #expect(!inMedia(sb, unused) && inQuarantine(sb, unused))
    }

    @Test func imageUsedByAnotherNoteTrashedNoteOrDraftIsKept() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let author = UUID(), reader = UUID(), trashed = UUID(), drafted = UUID()
        let shared = try addImage(sb, owner: author, age: week)
        let inTrash = try addImage(sb, owner: author, age: week)
        let inDraft = try addImage(sb, owner: author, age: week)
        try sb.writeRaw("copied: ![](media/\(shared))", id: reader)
        let trash = sb.notes.appendingPathComponent(".trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try "![](media/\(inTrash))".write(to: trash.appendingPathComponent(NoteFileName.filename(for: trashed)), atomically: true, encoding: .utf8)
        store.recovery.write(.init(noteID: drafted, baseHash: nil, text: "![](media/\(inDraft))", savedAt: Date()))

        let report = await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)

        #expect(report.quarantined.isEmpty)
        #expect(inMedia(sb, shared) && inMedia(sb, inTrash) && inMedia(sb, inDraft))
    }

    @Test func recentImagesAreLeftAloneSoAPasteBeforeSaveIsSafe() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let fresh = try addImage(sb, age: 60)
        let report = await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)
        #expect(report.quarantined.isEmpty && inMedia(sb, fresh))
    }

    @Test func setAsideImageComesBackWhenANoteReferencesItAgain() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let noteID = UUID()
        let image = try addImage(sb, owner: noteID, age: week)
        try sb.writeRaw("no image here", id: noteID)
        await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)
        #expect(inQuarantine(sb, image))

        try sb.writeRaw("restored version ![](media/\(image))", id: noteID)
        let report = await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)

        #expect(report.restored == [image])
        #expect(inMedia(sb, image) && !inQuarantine(sb, image))
    }

    @Test func setAsideImagesAreDeletedOnlyAfterRetention() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let image = try addImage(sb, age: week)
        let start = Date()
        await store.cleanUpUnusedMedia(minimumAge: 24 * 3600, retention: 30 * 24 * 3600, now: start)
        #expect(inQuarantine(sb, image))

        let early = await store.cleanUpUnusedMedia(minimumAge: 24 * 3600, retention: 30 * 24 * 3600, now: start.addingTimeInterval(29 * 24 * 3600))
        #expect(early.purged.isEmpty && inQuarantine(sb, image))

        let late = await store.cleanUpUnusedMedia(minimumAge: 24 * 3600, retention: 30 * 24 * 3600, now: start.addingTimeInterval(31 * 24 * 3600))
        #expect(late.purged == [image] && !inQuarantine(sb, image))
    }

    @Test func nothingChangesWhenANoteCannotBeRead() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let image = try addImage(sb, age: week)
        try Data([0xFF, 0xFE, 0x00]).write(to: sb.url(UUID()))   // not valid UTF-8

        let report = await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)

        #expect(report.skipped && inMedia(sb, image))
    }

    @Test func nothingChangesWhenACloudPlaceholderIsPresent() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let image = try addImage(sb, age: week)
        try Data().write(to: sb.notes.appendingPathComponent(".\(UUID().uuidString.lowercased()).md.icloud"))

        let report = await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)

        #expect(report.skipped && inMedia(sb, image))
    }

    @Test func permanentDeleteKeepsImagesAnotherNoteStillUses() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let doomed = try await store.create(body: "doomed")
        let doomedID = doomed.document.metadata.id
        let shared = try #require(try await store.storeMediaImage(png, for: doomedID))
        let alone = try #require(try await store.storeMediaImage(png, for: doomedID))
        let keeper = try await store.create(body: "uses ![](\(shared))")
        _ = keeper

        try await store.trash(doomedID)
        try await store.deletePermanently(doomedID)

        #expect(FileManager.default.fileExists(atPath: sb.notes.appendingPathComponent(shared).path))
        #expect(!FileManager.default.fileExists(atPath: sb.notes.appendingPathComponent(alone).path))
    }

    private func addAttachment(_ sb: Sandbox, owner: UUID, name: String, age: TimeInterval = 0) throws -> String {
        let path = "attachments/\(owner.uuidString.lowercased())/\(name)"
        let url = sb.notes.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return path
    }

    private func exists(_ sb: Sandbox, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: sb.notes.appendingPathComponent(path).path)
    }

    @Test func permanentDeleteRemovesAttachmentsUnlessAnotherNoteLinksThem() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let doomedID = try await store.create(body: "doomed").document.metadata.id
        let alone = try addAttachment(sb, owner: doomedID, name: "0a1b2c-my report.pdf")
        let shared = try addAttachment(sb, owner: doomedID, name: "1a1b2c-shared.pdf")
        _ = try await store.create(body: "[s](\(shared))")

        try await store.trash(doomedID)
        #expect(exists(sb, alone))
        try await store.emptyTrash()

        #expect(!exists(sb, alone) && exists(sb, shared))
    }

    @Test func unlinkedAttachmentsAreSetAsideAndRestored() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let id = UUID()
        let used = try addAttachment(sb, owner: id, name: "0a1b2c-my report.pdf", age: week)
        let unused = try addAttachment(sb, owner: id, name: "1a1b2c-old.pdf", age: week)
        let own = try addAttachment(sb, owner: id, name: "mine.pdf", age: week)
        let link = "[r](attachments/\(id.uuidString.lowercased())/0a1b2c-my%20report.pdf)"
        try sb.writeRaw(link, id: id)

        await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)
        #expect(exists(sb, used) && exists(sb, own) && !exists(sb, unused) && exists(sb, ".trash/" + unused))

        try sb.writeRaw(link + " [o](\(unused))", id: id)
        await store.cleanUpUnusedMedia(minimumAge: 24 * 3600)
        #expect(exists(sb, unused))
    }

    @Test func onlyLocalAttachmentLinksResolveToFiles() {
        let dir = URL(fileURLWithPath: "/notes", isDirectory: true)
        #expect(MarkdownEditing.localFileURL(fromLinkDestination: "attachments/a/b%20c.pdf", in: dir)?.path == "/notes/attachments/a/b c.pdf")
        for dest in ["https://example.com/a.pdf", "attachments/../../etc/passwd", "attachments/%2E%2E/x", "/etc/passwd", "other/a.pdf"] {
            #expect(MarkdownEditing.localFileURL(fromLinkDestination: dest, in: dir) == nil)
        }
    }
}

import CryptoKit
import Foundation
import Testing
@testable import NoteLumeCore

@Suite struct VaultTests {
    private let fast = 1_000

    @Test func passphraseAndRecoveryCodeBothOpenTheSameKey() throws {
        let created = try Vault.create(passphrase: "correct horse", iterations: fast)
        let byPass = try Vault.unlock(created.file, passphrase: "correct horse")
        let byCode = try Vault.unlock(created.file, recoveryCode: created.recoveryCode)
        let sealed = Vault.seal("secret", key: created.key, noteID: UUID())
        #expect(try Vault.open(sealed, key: byPass) == "secret")
        #expect(try Vault.open(sealed, key: byCode) == "secret")
    }

    @Test func wrongPassphraseAndWrongRecoveryCodeAreRejected() throws {
        let created = try Vault.create(passphrase: "right", iterations: fast)
        #expect(throws: VaultError.wrongPassphrase) { try Vault.unlock(created.file, passphrase: "wrong") }
        #expect(throws: VaultError.invalidRecoveryCode) { try Vault.unlock(created.file, recoveryCode: "0000-0000") }
        #expect(throws: VaultError.invalidRecoveryCode) {
            try Vault.unlock(created.file, recoveryCode: String(repeating: "AB", count: 20))
        }
    }

    @Test func changingPassphraseKeepsExistingNotesReadable() throws {
        let created = try Vault.create(passphrase: "old", iterations: fast)
        let sealed = Vault.seal("body", key: created.key, noteID: UUID())
        let changed = try Vault.changingPassphrase(of: created.file, key: created.key, to: "new", iterations: fast)
        #expect(throws: VaultError.wrongPassphrase) { try Vault.unlock(changed, passphrase: "old") }
        let key = try Vault.unlock(changed, passphrase: "new")
        #expect(try Vault.open(sealed, key: key) == "body")
    }

    @Test func sealingIsDeterministicAndHidesText() throws {
        let key = SymmetricKey(size: .bits256)
        let id = UUID()
        let a = Vault.seal("hello world", key: key, noteID: id)
        #expect(a == Vault.seal("hello world", key: key, noteID: id))
        #expect(a != Vault.seal("hello world!", key: key, noteID: id))
        #expect(!a.contains("hello"))
        #expect(a.hasPrefix(Vault.armorHeader))
    }

    @Test func tamperedOrForeignCiphertextIsRejected() throws {
        let key = SymmetricKey(size: .bits256)
        let sealed = Vault.seal("hello", key: key, noteID: UUID())
        var lines = sealed.split(separator: "\n").map(String.init)
        lines[1] = String(lines[1].dropLast(4)) + "AAAA"
        #expect(throws: VaultError.self) { try Vault.open(lines.joined(separator: "\n"), key: key) }
        #expect(throws: VaultError.self) { try Vault.open(sealed, key: SymmetricKey(size: .bits256)) }
        #expect(throws: VaultError.malformedCiphertext) { try Vault.open("plain text", key: key) }
    }

    @Test func emptyAndMultilineBodiesRoundTrip() throws {
        let key = SymmetricKey(size: .bits256)
        for text in ["", "line one\n\nline two ✓\n"] {
            #expect(try Vault.open(Vault.seal(text, key: key, noteID: UUID()), key: key) == text)
        }
    }
}

@Suite struct LockedDocumentTests {
    private let key = SymmetricKey(size: .bits256)

    private func lockedText(id: UUID, body: String, extra: String = "") -> String {
        var doc = NoteDocument(text: "---\nschema: 1\nid: \"\(id.uuidString.lowercased())\"\n\(extra)---\n\(body)", filenameID: id)
        doc.lock(with: key)
        return doc.serialize()
    }

    @Test func lockedDocumentEncryptsBodyAndKeepsMetadataReadable() {
        let id = UUID()
        var doc = NoteDocument(metadata: NoteMetadata(id: id, title: "Visible title", labels: ["work"]), body: "top secret")
        doc.lock(with: key)
        let text = doc.serialize()
        #expect(!text.contains("top secret"))
        #expect(text.contains("locked: true"))
        #expect(text.contains("title: \"Visible title\""))
        #expect(text.contains("- work"))
    }

    @Test func unlockRestoresBodyAndWrongKeyFails() {
        let id = UUID()
        let text = lockedText(id: id, body: "my secret\nmore")
        var opened = NoteDocument(text: text, filenameID: id)
        #expect(opened.isLocked)
        #expect(!opened.isBodyAvailable)
        #expect(opened.body.isEmpty)
        let wrong = opened.unlock(with: SymmetricKey(size: .bits256))
        #expect(!wrong)
        #expect(!opened.isBodyAvailable)
        let right = opened.unlock(with: key)
        #expect(right)
        #expect(opened.body == "my secret\nmore")
    }

    @Test func untouchedLockedNoteSerializesByteForByte() {
        let id = UUID()
        let text = lockedText(id: id, body: "secret", extra: "custom: keep me\n")
        let locked = NoteDocument(text: text, filenameID: id)
        #expect(locked.serialize() == text)
        var opened = locked
        opened.unlock(with: key)
        #expect(opened.serialize() == text)
    }

    @Test func editingProducesNewCiphertextAndKeepsUnknownKeys() {
        let id = UUID()
        let text = lockedText(id: id, body: "secret", extra: "custom: keep me\n")
        var doc = NoteDocument(text: text, filenameID: id)
        doc.unlock(with: key)
        doc.body = "changed secret"
        let saved = doc.serialize()
        #expect(saved != text)
        #expect(!saved.contains("changed secret"))
        #expect(saved.contains("custom: keep me"))
        var reopened = NoteDocument(text: saved, filenameID: id)
        reopened.unlock(with: key)
        #expect(reopened.body == "changed secret")
    }

    @Test func lockedNoteWithoutKeyNeverLosesItsCiphertextOnMetadataEdit() {
        let id = UUID()
        let text = lockedText(id: id, body: "secret")
        var doc = NoteDocument(text: text, filenameID: id)
        doc.metadata.labels = ["new"]
        let out = doc.serialize()
        var check = NoteDocument(text: out, filenameID: id)
        let ok = check.unlock(with: key)
        #expect(ok)
        #expect(check.body == "secret")
        #expect(check.metadata.labels == ["new"])
    }

    @Test func removeLockWritesReadableText() {
        let id = UUID()
        var doc = NoteDocument(text: lockedText(id: id, body: "secret"), filenameID: id)
        doc.unlock(with: key)
        doc.removeLock()
        let text = doc.serialize()
        #expect(text.contains("secret"))
        #expect(!text.contains("locked:"))
    }

    @Test func lockedDocumentWithoutMetadataGetsAMetadataBlock() {
        let id = UUID()
        var doc = NoteDocument(text: "just text", filenameID: id)
        doc.lock(with: key)
        let text = doc.serialize()
        #expect(text.hasPrefix("---\n"))
        #expect(!text.contains("just text"))
    }

    @Test func placeholderTitleWhileUnreadable() {
        let id = UUID()
        let doc = NoteDocument(text: lockedText(id: id, body: "# Secret heading"), filenameID: id)
        #expect(doc.displayTitle == NoteDocument.lockedPlaceholderTitle)
    }
}

@Suite struct LockedStoreTests {
    private let marker = "zebra-needle-8841"

    private func files(under root: URL) -> [URL] {
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [])
        return (e?.allObjects as? [URL] ?? []).filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
    }

    private func assertNoPlaintext(_ sb: Sandbox, except allowed: [String] = []) throws {
        for url in files(under: sb.root) where !allowed.contains(url.lastPathComponent) {
            let data = try Data(contentsOf: url)
            #expect(String(decoding: data, as: UTF8.self).contains(marker) == false, "\(url.lastPathComponent) contains plaintext")
        }
    }

    @Test func lockingScrubsNoteHistoryIndexAndPreview() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        store.vaultKey.set(SymmetricKey(size: .bits256))
        let created = try await store.create(body: "Title line\n\(marker) body text", title: "Findable")
        let id = created.document.metadata.id
        store.backups.snapshot(id: id, data: Data(created.document.serialize().utf8), reason: .external)
        #expect(!store.backups.versions(for: id).isEmpty)

        try await store.lockNote(id, purgingHistory: true)
        await store.reconcile()

        let hit = try #require(try store.index.search(SearchQuery()).first { $0.id == id })
        #expect(hit.note.isLocked)
        #expect(hit.note.preview.isEmpty)
        #expect(hit.note.title == "Findable")
        #expect(try store.index.search(SearchQuery(text: "zebra")).isEmpty)
        #expect(try store.index.search(SearchQuery(text: "Findable")).map(\.id) == [id])

        // Other copies of the text are gone, including SQLite pages and WAL.
        try assertNoPlaintext(sb)
    }

    @Test func derivedTitleIsKeptLocallyAndSurvivesRebuild() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        store.vaultKey.set(SymmetricKey(size: .bits256))
        let created = try await store.create(body: "# Bank logins\nsecret")
        let id = created.document.metadata.id
        try await store.lockNote(id, purgingHistory: false)

        let session = await NoteEditSession(loaded: try await store.load(id), store: store)
        await #expect(session.isReadable)
        #expect(try store.index.summary(id: id)?.title == "Bank logins")

        try store.index.clearAllDerivedData()
        await store.reconcile()
        #expect(try store.index.summary(id: id)?.title == "Bank logins")
        #expect(try store.index.summary(id: id)?.isLocked == true)
        #expect(try store.index.search(SearchQuery(text: "Bank")).map(\.id) == [id])
    }

    @Test func editingALockedNoteSavesCiphertextAndDraftsAreEncrypted() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        store.vaultKey.set(SymmetricKey(size: .bits256))
        let id = try await store.create(body: "start", title: "T").document.metadata.id
        try await store.lockNote(id, purgingHistory: false)

        let session = await NoteEditSession(loaded: try await store.load(id), store: store, autosaveDelay: .milliseconds(20), draftDelay: .milliseconds(5))
        await session.setBody("edited \(marker)")
        try await Task.sleep(for: .milliseconds(60))
        #expect(store.recovery.draft(for: id).map { !$0.text.contains(marker) } ?? true)
        await session.flush()
        try assertNoPlaintext(sb)

        let reopened = await NoteEditSession(loaded: try await store.load(id), store: store)
        await #expect(reopened.document.body == "edited \(marker)")
    }

    @Test func lockedNoteStaysUnreadableWithoutKey() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let key = SymmetricKey(size: .bits256)
        store.vaultKey.set(key)
        let id = try await store.create(body: "hidden body", title: "T").document.metadata.id
        try await store.lockNote(id, purgingHistory: false)
        store.vaultKey.clear()

        let session = await NoteEditSession(loaded: try await store.load(id), store: store)
        await #expect(!session.isReadable)
        await session.setBody("overwrite attempt")
        await #expect(session.document.body.isEmpty)
        #expect(!sb.notesText(id).contains("overwrite"))
    }

    @Test func removingTheLockRestoresReadableText() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        store.vaultKey.set(SymmetricKey(size: .bits256))
        let id = try await store.create(body: "plain \(marker)", title: "T").document.metadata.id
        try await store.lockNote(id, purgingHistory: false)
        try await store.unlockNotePermanently(id)
        #expect(try sb.readRaw(id).contains(marker))
        #expect(try store.index.summary(id: id)?.isLocked == false)
    }

    @Test func lockingWithoutAnUnlockedVaultFails() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        let id = try await store.create(body: "x").document.metadata.id
        await #expect(throws: VaultError.locked) { try await store.lockNote(id, purgingHistory: false) }
    }

    @Test func imagesOfLockedNotesAreNotSweptAway() async throws {
        let sb = try Sandbox(); let store = try makeStore(sb)
        store.vaultKey.set(SymmetricKey(size: .bits256))
        let id = try await store.create(body: "x", title: "T").document.metadata.id
        let name = "\(id.uuidString.lowercased())_abcdef.png"
        let dir = sb.notes.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0]).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30 * 86_400)], ofItemAtPath: url.path)
        try await store.lockNote(id, purgingHistory: false)

        let report = await store.cleanUpUnusedMedia()
        #expect(report.quarantined.isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}

private extension Sandbox {
    func notesText(_ id: UUID) -> String { (try? readRaw(id)) ?? "" }
}

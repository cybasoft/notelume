import Foundation
import NoteLumeCore
import Testing
@testable import NoteLume

@MainActor
@Suite struct BulkActionTests {
    private let ids = (0..<5).map { _ in UUID() }

    @Test func commandClickTogglesAndKeepsTheHighlightedNote() {
        var selection = NoteSelection()
        selection.toggle(ids[2], seed: ids[0])
        #expect(selection.ids == [ids[0], ids[2]])
        selection.toggle(ids[0], seed: ids[4])
        #expect(selection.ids == [ids[2]])
    }

    @Test func shiftClickSelectsTheRangeAndHiddenNotesAreDropped() {
        var selection = NoteSelection()
        selection.toggle(ids[1])
        selection.extend(to: ids[3], in: ids)
        #expect(selection.ids == Set(ids[1...3]))
        selection.keep(only: [ids[2], ids[4]])
        #expect(selection.ids == [ids[2]])
    }

    @Test func tagsPinsAndTrashApplyToEverySelectedNoteIncludingAnOpenOne() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notes = root.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try NoteStore(notesDirectory: notes, supportDirectory: root.appendingPathComponent("support"))
        try store.index.setSetting("spotlightEnabled", "0")
        let model = AppModel()
        await model.attach(store, notesDirectory: notes)

        let open = try await store.create(body: "one", labels: ["keep"]).document.metadata.id
        let closed = try await store.create(body: "two").document.metadata.id
        let session = try await model.session(for: open)
        session.setBody("typed, not yet saved")

        await model.addLabel("work", to: [open, closed])
        await model.setSticky(true, for: [open, closed])
        var saved = try await store.load(open).document
        #expect(saved.metadata.labels == ["keep", "work"] && saved.metadata.sticky)
        #expect(saved.body == "typed, not yet saved")

        await model.removeLabel("work", from: [open, closed])
        saved = try await store.load(closed).document
        #expect(saved.metadata.labels.isEmpty && saved.metadata.sticky)

        await model.trash([open, closed])
        #expect(try await store.trashedNotes().count == 2)
        #expect(model.lastError == nil)
        await store.stop()
    }
}

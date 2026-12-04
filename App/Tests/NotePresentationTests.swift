import AppKit
import Foundation
import NoteLumeCore
import Testing
@testable import NoteLume

@MainActor
@Suite struct NotePresentationTests {
    private func withFixture(_ body: (URL, NoteIndex) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await {
            let index = try NoteIndex(databaseURL: root.appendingPathComponent("index.sqlite"))
            try await body(root, index)
        }()
    }

    @Test func existingInstallationsKeepSeparateWindows() async throws {
        try await withFixture { _, index in
            #expect(DeviceSettings(index: index).noteOpenMode == .windows)
        }
    }

    @Test func openingModePersistsInDeviceSettings() async throws {
        try await withFixture { _, index in
            let settings = DeviceSettings(index: index)
            settings.noteOpenMode = .library
            #expect(DeviceSettings(index: index).noteOpenMode == .library)
            settings.noteOpenMode = .windows
            #expect(DeviceSettings(index: index).noteOpenMode == .windows)
        }
    }

    @Test func unknownOpeningModeFallsBackToSeparateWindows() async throws {
        try await withFixture { _, index in
            try index.setSetting("noteOpenMode", "unknown")
            #expect(DeviceSettings(index: index).noteOpenMode == .windows)
        }
    }

    @Test func stickyNotesComeFirstWithoutChangingOrderWithinGroups() async throws {
        try await withFixture { root, index in
            let notes = root.appendingPathComponent("notes")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            let repository = FileNoteRepository(directory: notes, backups: BackupStore(root: root.appendingPathComponent("backups")))
            for (title, sticky) in [("Alpha", false), ("Beta", true), ("Gamma", false), ("Omega", true)] {
                _ = try await repository.create(NoteDocument(metadata: NoteMetadata(title: title, sticky: sticky), body: title))
            }
            _ = try await Reconciler(repository: repository, index: index).reconcile()
            let hits = try index.search(SearchQuery(sort: .title))
            #expect(LibraryView.stickyFirst(hits).map(\.note.title) == ["Beta", "Omega", "Alpha", "Gamma"])
            #expect(LibraryView.stickyFirst([]).isEmpty)
            #expect(LibraryView.stickyFirst(hits.filter { !$0.note.sticky }) == hits.filter { !$0.note.sticky })
        }
    }

    @Test func previewHeadingsAlignAndRevealMarkersWhenEdited() throws {
        let text = "# First\n## Second\nBody"
        func editor(mode: EditorMode) -> MarkdownEditor {
            MarkdownEditor(
                text: text, revision: 0, mode: mode, textColor: .black,
                labels: [], notesDirectory: nil, searchQuery: "", searchRequest: 0,
                onChange: { _ in }, onAddTags: { _ in 0 }, onTagsAdded: { _ in },
                onRawModeChange: { _ in }, onCopy: {}, onPasteNotice: { _ in },
                onPasteImage: { _, _ in }, onChooseImage: { _ in }, onImageAdded: {},
                onFind: {})
        }
        let coordinator = editor(mode: .visual).makeCoordinator()
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 500, height: 500))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let textView = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 500), textContainer: container)
        textView.delegate = coordinator
        layout.delegate = coordinator
        textView.coordinator = coordinator
        coordinator.attach(textView)
        coordinator.load(text: text, revision: 0)
        let ns = text as NSString
        let body = ns.range(of: "Body")
        textView.setSelectedRange(NSRange(location: body.location, length: 0))
        coordinator.restyle(force: true)

        func xPosition(of word: String) -> CGFloat {
            layout.ensureLayout(for: container)
            let range = ns.range(of: word)
            let glyph = layout.glyphRange(forCharacterRange: NSRange(location: range.location, length: 1), actualCharacterRange: nil)
            return layout.boundingRect(forGlyphRange: glyph, in: container).minX
        }

        #expect(abs(xPosition(of: "First") - xPosition(of: "Body")) < 0.5)
        #expect(abs(xPosition(of: "Second") - xPosition(of: "Body")) < 0.5)
        #expect(textView.string == text)

        let second = ns.range(of: "Second")
        textView.setSelectedRange(NSRange(location: second.location, length: 0))
        coordinator.textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: textView))
        #expect(xPosition(of: "Second") > xPosition(of: "Body"))
        #expect(storage.attribute(.qnHidden, at: 8, effectiveRange: nil) == nil)

        textView.setSelectedRange(NSRange(location: body.location, length: 0))
        coordinator.textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: textView))
        #expect(abs(xPosition(of: "Second") - xPosition(of: "Body")) < 0.5)

        coordinator.parent = editor(mode: .source)
        coordinator.sync(text: text, revision: 0)
        #expect(xPosition(of: "First") > xPosition(of: "Body"))
        #expect(storage.attribute(.qnHidden, at: 0, effectiveRange: nil) == nil)
    }
}
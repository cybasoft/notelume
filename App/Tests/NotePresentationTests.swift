import AppKit
import Foundation
import NoteLumeCore
import SwiftUI
import Testing
@testable import NoteLume

@MainActor
@Suite struct NotePresentationTests {
    private func withFixture(_ body: @MainActor (URL, NoteIndex) async throws -> Void) async throws {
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
            #expect(DeviceSettings(index: index).layout == .tiled)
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

    @Test func libraryFiltersUseNoteMetadata() async throws {
        try await withFixture { root, index in
            let notes = root.appendingPathComponent("notes")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            let repository = FileNoteRepository(directory: notes, backups: BackupStore(root: root.appendingPathComponent("backups")))
            let documents = [
                NoteDocument(metadata: NoteMetadata(title: "Pinned", sticky: true)),
                NoteDocument(metadata: NoteMetadata(title: "Colored", color: "#FFAA00")),
                NoteDocument(metadata: NoteMetadata(title: "Reminder", reminder: Date().addingTimeInterval(3600))),
                NoteDocument(metadata: NoteMetadata(title: "Plain")),
            ]
            for document in documents { _ = try await repository.create(document) }
            _ = try await Reconciler(repository: repository, index: index).reconcile()
            let hits = try index.search(SearchQuery(sort: .title))
            #expect(LibraryView.filterHits(hits, by: .recent).count == 4)
            #expect(LibraryView.filterHits(hits, by: .pinned).map(\.note.title) == ["Pinned"])
            #expect(LibraryView.filterHits(hits, by: .colored).map(\.note.title) == ["Colored"])
            #expect(LibraryView.filterHits(hits, by: .reminder).map(\.note.title) == ["Reminder"])
        }
    }

    @Test func formattingToolbarEditsSelectedText() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 500, height: 500))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let textView = MarkdownTextView(frame: .zero, textContainer: container)
        let controller = MarkdownEditorController()
        controller.textView = textView
        textView.string = "Hello"
        textView.setSelectedRange(NSRange(location: 0, length: 5))
        controller.perform(.bold)
        #expect(textView.string == "**Hello**")
        #expect(textView.selectedRange() == NSRange(location: 2, length: 5))
        controller.perform(.heading(2))
        #expect(textView.string == "## **Hello**")
        #expect(textView.selectedRange() == NSRange(location: 5, length: 5))
    }

    @Test func previewReloadsEditsWithoutChangingRevision() {
        func editor(preview: Bool) -> MarkdownEditor {
            MarkdownEditor(
                text: "# Old", revision: 0, mode: .visual, textColor: .black,
                labels: [], notesDirectory: nil, searchQuery: "", searchRequest: 0,
                isPreview: preview,
                onChange: { _ in }, onAddTags: { _ in 0 }, onTagsAdded: { _ in },
                onRawModeChange: { _ in }, onCopy: {}, onPasteNotice: { _ in },
                onPasteImage: { _, _ in }, onChooseImage: { _ in }, onImageAdded: {},
                onFind: {})
        }
        let coordinator = editor(preview: true).makeCoordinator()
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 500, height: 500))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let textView = MarkdownTextView(frame: .zero, textContainer: container)
        textView.delegate = coordinator
        layout.delegate = coordinator
        textView.coordinator = coordinator
        coordinator.attach(textView)
        coordinator.load(text: "# Old", revision: 0)
        coordinator.sync(text: "## **New**", revision: 0)
        #expect(textView.string == "## **New**")
        #expect(storage.attribute(.qnHidden, at: 0, effectiveRange: nil) != nil)
        #expect(storage.attribute(.qnHidden, at: 3, effectiveRange: nil) != nil)
        coordinator.parent = editor(preview: false)
        coordinator.sync(text: "## **New**", revision: 0)
        #expect(storage.attribute(.qnHidden, at: 0, effectiveRange: nil) == nil)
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

    // MARK: Note editor and library layout

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    private func eventually(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<40 where !condition() { try await Task.sleep(for: .milliseconds(100)) }
    }

    /// `visible` orders the window front (fully transparent, ignoring the mouse) so lazy content and
    /// preference updates behave as in a real window.
    private func host(_ view: some View, width: CGFloat, height: CGFloat, visible: Bool = false) -> NSView {
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = hosting
        window.setFrame(NSRect(x: 0, y: 0, width: width, height: height), display: false)
        if visible {
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.orderFrontRegardless()
        }
        return hosting
    }

    private func withEditor(
        markdown: Bool, windowed: Bool = false, presentation: NoteEditorView.EditorPresentation? = nil,
        _ body: @MainActor (NSView) async throws -> Void
    ) async throws {
        try await withFixture { root, _ in
            let notes = root.appendingPathComponent("notes"), support = root.appendingPathComponent("support")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let store = try NoteStore(notesDirectory: notes, supportDirectory: support)
            let note = try await store.create(
                body: "# Heading\nBody\n", labels: ["one"], color: "#F5D76E",
                title: "An explicit title", markdown: markdown)
            let session = NoteEditSession(loaded: try await store.load(note.document.metadata.id), store: store)
            let state = windowed ? NoteWindowState(alwaysOnTop: false) : nil
            let hosting = host(
                NoteEditorView(session: session, model: AppModel(), windowState: state, initialPresentation: presentation),
                width: 760, height: 560)
            try await Task.sleep(for: .milliseconds(500))
            hosting.layoutSubtreeIfNeeded()
            try await body(hosting)
        }
    }

    @Test func reminderBadgeShowsTheDistanceToTheReminder() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(MenuBarContent.reminderBadge(for: now.addingTimeInterval(7 * 3600 + 120), now: now) == "in 7h")
        #expect(MenuBarContent.reminderBadge(for: now.addingTimeInterval(15 * 60), now: now) == "in 15m")
        #expect(MenuBarContent.reminderBadge(for: now.addingTimeInterval(10), now: now) == "in 1m")
        #expect(MenuBarContent.reminderBadge(for: now.addingTimeInterval(-20 * 60), now: now) == "20m ago")
        #expect(MenuBarContent.reminderBadge(for: now.addingTimeInterval(3 * 86_400), now: now) == "in 3d")
    }

    @Test func startingANoteFromTheMenuBarKeepsTheTypedText() async throws {
        try await withFixture { root, _ in
            let notes = root.appendingPathComponent("notes"), support = root.appendingPathComponent("support")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let store = try NoteStore(notesDirectory: notes, supportDirectory: support)
            try store.index.setSetting("spotlightEnabled", "0")
            let model = AppModel()
            await model.attach(store, notesDirectory: notes)
            model.createNote(body: "Call the dentist", open: false)
            try await eventually { model.hits.contains { $0.note.title == "Call the dentist" } }
            #expect(model.hits.map(\.note.title) == ["Call the dentist"])
            await store.stop()
        }
    }

    @Test func menuBarListShowsTheRecentNotesInsteadOfCollapsing() async throws {
        try await withFixture { root, _ in
            let notes = root.appendingPathComponent("notes"), support = root.appendingPathComponent("support")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let store = try NoteStore(notesDirectory: notes, supportDirectory: support)
            try store.index.setSetting("spotlightEnabled", "0")
            for index in 1...10 { try await store.create(body: "Body \(index)", title: "Note \(index)") }
            let model = AppModel()
            await model.attach(store, notesDirectory: notes)
            let hosting = host(MenuBarContent(model: model), width: 360, height: 700, visible: true)
            @MainActor func listHeight() -> CGFloat {
                hosting.layoutSubtreeIfNeeded()
                return views(NSScrollView.self, in: hosting).map(\.frame.height).max() ?? 0
            }
            // Six recent notes at roughly 45pt each, capped at 440.
            try await eventually { listHeight() > 250 }
            #expect(listHeight() > 250)
            #expect(listHeight() <= 440)
            await store.stop()
        }
    }

    @Test func newNoteStaysInTheCurrentTagFilter() async throws {
        try await withFixture { root, _ in
            let notes = root.appendingPathComponent("notes"), support = root.appendingPathComponent("support")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let store = try NoteStore(notesDirectory: notes, supportDirectory: support)
            try store.index.setSetting("spotlightEnabled", "0")
            try await store.create(body: "Existing", labels: ["work"], title: "Existing")
            let model = AppModel()
            await model.attach(store, notesDirectory: notes)
            model.settings?.noteOpenMode = .library
            model.selection = .label("work")
            model.createNote()
            try await eventually { model.selectedNoteID != nil }
            #expect(model.selection == .label("work"))
            #expect(model.hits.count == 2)
            model.createNote()
            try await eventually { model.hits.count == 3 }
            #expect(model.selection == .label("work"))
            await store.stop()
        }
    }

    @Test func taskItemsShowACustomBoxInsteadOfTheListDash() async throws {
        let text = "- [ ] open\n- [x] done\n- plain"
        let editor = MarkdownEditor(
            text: text, revision: 0, mode: .visual, textColor: .white,
            labels: [], notesDirectory: nil, searchQuery: "", searchRequest: 0,
            onChange: { _ in }, onAddTags: { _ in 0 }, onTagsAdded: { _ in },
            onRawModeChange: { _ in }, onCopy: {}, onPasteNotice: { _ in },
            onPasteImage: { _, _ in }, onChooseImage: { _ in }, onImageAdded: {},
            onFind: {})
        let hosting = host(editor, width: 400, height: 200, visible: true)
        try await eventually { !views(MarkdownTextView.self, in: hosting).isEmpty }
        let textView = try #require(views(MarkdownTextView.self, in: hosting).first)
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        try await eventually { !views(CheckboxButton.self, in: hosting).isEmpty }
        let storage = try #require(textView.textStorage)
        #expect(storage.attribute(.qnHidden, at: 0, effectiveRange: nil) != nil)   // "-" before "[ ]"
        #expect(storage.attribute(.qnHidden, at: 11, effectiveRange: nil) != nil)  // "-" before "[x]"
        let plain = (text as NSString).range(of: "- plain").location
        #expect(storage.attribute(.qnHidden, at: plain, effectiveRange: nil) == nil)
        let boxes = views(CheckboxButton.self, in: hosting)
        #expect(boxes.count == 2)
        #expect(Set(boxes.map(\.isChecked)) == [true, false])
    }

    @Test func appWindowUsesTheNoteColorAsAccentAndNoteWindowsColorEverything() async throws {
        try await withEditor(markdown: false) { hosting in
            let editor = try #require(views(MarkdownTextView.self, in: hosting).first)
            #expect(editor.coordinator?.parent.accent != nil)
        }
        try await withEditor(markdown: false, windowed: true) { hosting in
            let editor = try #require(views(MarkdownTextView.self, in: hosting).first)
            #expect(editor.coordinator?.parent.accent == nil)
        }
    }

    @Test func colorModesDefaultToAccentInTheAppWindowAndFullInNoteWindows() async throws {
        try await withFixture { _, index in
            let settings = DeviceSettings(index: index)
            #expect(settings.appWindowColorMode == .accent)
            #expect(settings.noteWindowColorMode == .full)
            settings.appWindowColorMode = .off
            settings.noteWindowColorMode = .accent
            let reloaded = DeviceSettings(index: index)
            #expect(reloaded.appWindowColorMode == .off)
            #expect(reloaded.noteWindowColorMode == .accent)
        }
    }

    @Test func everySwatchIsReadableAsAnAccentInLightAndDarkWindows() {
        #expect(NoteAppearance.presets.count == 8)
        #expect(NoteAppearance.presets.contains { $0.name == "Gray" })
        #expect(abs(NSColor.white.contrast(with: .black) - 21) < 0.01)
        for dark in [true, false] {
            let window = NoteAppearance.windowBackground(dark: dark)
            for preset in NoteAppearance.presets {
                let accent = NoteAppearance.accent(hex: preset.hex, dark: dark)
                #expect((accent?.contrast(with: window) ?? 0) >= NoteAppearance.minimumAccentContrast,
                        "\(preset.name) on \(dark ? "dark" : "light")")
            }
        }
        #expect(NoteAppearance.accent(hex: nil, dark: true) == nil)
        // The dark window is the theme's glow color, so a peach accent reads as AAA.
        #expect(NoteAppearance.windowBackground(dark: true) == AppTheme.glow)
        let peach = NoteAppearance.accent(hex: "#F8B878", dark: true)
        #expect(NoteAppearance.grade(forContrast: peach?.contrast(with: AppTheme.glow) ?? 0) == "AAA")
        #expect(NoteAppearance.grade(forContrast: 8.4) == "AAA")
        #expect(NoteAppearance.grade(forContrast: 5) == "AA")
    }

    @Test func accentColorsSyntaxMarksAndRenderedLevelOneHeadings() {
        let accent = NSColor(srgbRed: 0.97, green: 0.72, blue: 0.47, alpha: 1)
        func styled(_ mode: EditorMode) -> NSTextStorage {
            let editor = MarkdownEditor(
                text: "# Title\nBody", revision: 0, mode: mode, textColor: .white,
                labels: [], notesDirectory: nil, searchQuery: "", searchRequest: 0,
                accent: accent,
                onChange: { _ in }, onAddTags: { _ in 0 }, onTagsAdded: { _ in },
                onRawModeChange: { _ in }, onCopy: {}, onPasteNotice: { _ in },
                onPasteImage: { _, _ in }, onChooseImage: { _ in }, onImageAdded: {},
                onFind: {})
            let coordinator = editor.makeCoordinator()
            let storage = NSTextStorage()
            let layout = NSLayoutManager()
            let container = NSTextContainer(size: NSSize(width: 500, height: 500))
            storage.addLayoutManager(layout)
            layout.addTextContainer(container)
            let textView = MarkdownTextView(frame: .zero, textContainer: container)
            textView.delegate = coordinator
            layout.delegate = coordinator
            textView.coordinator = coordinator
            coordinator.attach(textView)
            coordinator.load(text: "# Title\nBody", revision: 0)
            textView.setSelectedRange(NSRange(location: 10, length: 0))
            coordinator.restyle(force: true)
            return storage
        }
        let source = styled(.source)
        #expect(source.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == accent.withAlphaComponent(0.85))
        #expect(source.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor != accent)
        let rendered = styled(.visual)
        #expect(rendered.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor == accent)
    }

    @Test func noteEditorHeaderIsCompactAndOpensInTheModeOfTheNote() async throws {
        for (markdown, mode) in [(true, EditorMode.visual), (false, EditorMode.source)] {
            for windowed in [false, true] {
                try await withEditor(markdown: markdown, windowed: windowed) { hosting in
                    let editor = try #require(views(MarkdownTextView.self, in: hosting).first)
                    #expect(editor.coordinator?.parent.mode == mode)
                    let scroll = try #require(editor.enclosingScrollView)
                    let frame = scroll.convert(scroll.bounds, to: hosting)
                    let distanceFromTop = hosting.isFlipped ? frame.minY : hosting.bounds.height - frame.maxY
                    // A vertical-axis title field once pushed the editor halfway down the window. Note windows
                    // also carry a large title line above the tags.
                    #expect(distanceFromTop < (windowed ? 230 : 160))
                }
            }
        }
    }

    @Test func splitEditsTheSourcePaneAndKeepsThePreviewReadOnly() async throws {
        try await withEditor(markdown: false, presentation: .split) { hosting in
            let panes = views(MarkdownTextView.self, in: hosting)
                .sorted { $0.convert($0.bounds, to: hosting).minX < $1.convert($1.bounds, to: hosting).minX }
            #expect(panes.count == 2)
            #expect(panes.map(\.isEditable) == [true, false])
            #expect(panes.map { $0.coordinator?.parent.mode } == [.source, .visual])
        }
    }

    @Test func appWindowShowsSidebarListAndEditorUntilFocused() async throws {
        try await withFixture { root, _ in
            let notes = root.appendingPathComponent("notes"), support = root.appendingPathComponent("support")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let store = try NoteStore(notesDirectory: notes, supportDirectory: support)
            try store.index.setSetting("spotlightEnabled", "0")
            try await store.create(body: "Body", labels: ["tag"], title: "First")
            try await store.create(body: "Other", title: "Second")
            let model = AppModel()
            await model.attach(store, notesDirectory: notes)
            model.settings?.noteOpenMode = .library
            model.selectNote(model.hits.first?.id)
            let hosting = host(LibraryView(model: model), width: 1200, height: 760)
            @MainActor func editorLeft() -> CGFloat? {
                hosting.layoutSubtreeIfNeeded()
                return views(MarkdownTextView.self, in: hosting).first?.enclosingScrollView
                    .map { $0.convert($0.bounds, to: hosting).minX }
            }
            try await eventually { editorLeft() != nil }
            // Category sidebar (220) and notes list (300) sit before the editor.
            #expect((editorLeft() ?? 0) > 500)
            model.focusMode = true
            try await eventually { (editorLeft() ?? 999) < 50 }
            #expect((editorLeft() ?? 999) < 50)
            model.focusMode = false
            try await eventually { (editorLeft() ?? 0) > 500 }
            #expect((editorLeft() ?? 0) > 500)
            await store.stop()
        }
    }
}
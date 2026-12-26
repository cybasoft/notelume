import NoteLumeCore
import SwiftUI

struct LibraryView: View {
    @Bindable var model: AppModel
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var deleting: String?
    @State private var filter: LibraryFilter = .recent
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @FocusState private var gridFocused: Bool
    @Environment(\.openSettings) private var openSettings

    private var editsInLibrary: Bool { model.settings?.noteOpenMode == .library }

    /// Focus mode hides both sidebars so the note fills the window (only while editing in the app window).
    private var showsFocusedEditor: Bool {
        editsInLibrary && model.focusMode && model.selection != .trash && model.selection != .conflicts
    }

    private var showsCategories: Bool { !showsFocusedEditor }

    enum LibraryFilter: String, CaseIterable {
        case recent = "Recent", pinned = "Pinned", colored = "Colored", reminder = "Has reminder"
    }

    private var filteredHits: [SearchHit] {
        Self.filterHits(model.hits, by: filter)
    }

    static func filterHits(_ hits: [SearchHit], by filter: LibraryFilter) -> [SearchHit] {
        hits.filter { hit in
            switch filter {
            case .recent: true
            case .pinned: hit.note.sticky
            case .colored: hit.note.color != nil
            case .reminder: hit.note.reminder != nil
            }
        }
    }

    /// The app-window list shows every note of the selected category; the grid adds the quick filters.
    private var sidebarHits: [SearchHit] {
        Self.stickyFirst(model.hits)
    }

    static func stickyFirst(_ hits: [SearchHit]) -> [SearchHit] {
        hits.filter { $0.note.sticky } + hits.filter { !$0.note.sticky }
    }

    /// The notes on screen, in order: what bulk selection can reach.
    private var visibleIDs: [UUID] {
        (editsInLibrary ? sidebarHits : filteredHits).map(\.id)
    }

    private var notesNeedingAttention: [NoteEditSession] {
        model.sessions.values.filter { session in
            switch session.state {
            case .conflict, .deletedOnDisk, .failed:
                !model.hits.contains { $0.id == session.noteID }
            default: false
            }
        }.sorted { $0.document.displayTitle.localizedStandardCompare($1.document.displayTitle) == .orderedAscending }
    }

    var body: some View {
        HStack(spacing: 0) {
            if showsCategories {
                sidebar.frame(width: 220)
                Divider()
            }
            VStack(spacing: 0) {
                banners
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(ThemeBackground().ignoresSafeArea())
        .navigationTitle(title)
        .onChange(of: model.searchFocusTick) { _, _ in
            model.focusMode = false
            filter = .recent
            searchFocused = true
        }
        .onChange(of: model.hits.map(\.id), initial: true) { _, _ in
            if editsInLibrary, model.selectedNoteID == nil { model.selectNote(sidebarHits.first?.id) }
        }
        .onChange(of: visibleIDs) { _, ids in model.noteSelection.keep(only: ids) }
        .onChange(of: model.noteSelection) { _, selection in
            // So ⌘A reaches the notes after a ⌘-click.
            guard !selection.isEmpty else { return }
            if editsInLibrary { listFocused = true } else { gridFocused = true }
        }
        .onChange(of: model.selection) { _, _ in selectVisibleNote() }
        .onChange(of: model.searchText) { _, _ in selectVisibleNote() }
        .alert("Rename Tag", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Tag", text: $renameText)
            Button("Rename") { if let old = renaming { model.renameLabel(old, to: renameText) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("This updates every note that uses the tag. Renaming to an existing tag merges them.")
        }
        .confirmationDialog("Remove this tag from all notes?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Remove “\(deleting ?? "")”", role: .destructive) { if let l = deleting { model.deleteLabel(l) }; deleting = nil }
        } message: {
            Text("The notes themselves are kept.")
        }
    }
    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
            Text("NoteLume").font(.headline)
            Spacer()
            if editsInLibrary {
                Button { model.focusMode = true } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Hide sidebars to focus on the note")
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        List(selection: $model.selection) {
            Section {
                sidebarRow("All Notes", color: .purple)
                    .badge(model.allNoteCount)
                    .tag(SidebarItem.all)
                sidebarRow("Sticky", color: .yellow)
                    .badge(model.stickyNoteCount)
                    .tag(SidebarItem.sticky)
                sidebarRow("Reminders", color: .blue)
                    .badge(model.reminderStatus?.upcoming.count ?? 0)
                    .tag(SidebarItem.upcoming)
                sidebarRow("Overdue", color: .red)
                    .badge(model.reminderStatus?.overdue.count ?? 0)
                    .tag(SidebarItem.overdue)
                sidebarRow("Trash", color: .gray)
                    .badge(model.trashNoteCount)
                    .tag(SidebarItem.trash)
            }
            Section("Tags") {
                if model.labelCounts.isEmpty {
                    Text("No tags yet").foregroundStyle(.secondary).font(.callout)
                }
                ForEach(Array(model.labelCounts.enumerated()), id: \.element.id) { index, lc in
                    sidebarRow(lc.label, color: [.green, .orange, .purple, .blue, .pink, .yellow][index % 6])
                        .badge(lc.count)
                        .contextMenu {
                            Button("New Note in “\(lc.label)”") { model.createNote(labels: [lc.label]) }
                            Divider()
                            Button("Rename…") { renameText = lc.label; renaming = lc.label }
                            Button("Remove from All Notes…", role: .destructive) { deleting = lc.label }
                        }
                        .tag(SidebarItem.label(lc.label))
                }
            }
            Section {
                if model.conflictCopyCount > 0 {
                    Label("Conflicts", systemImage: "exclamationmark.triangle")
                        .badge(model.conflictCopyCount)
                        .tag(SidebarItem.conflicts)
                }
            }

        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        Button { openSettings() } label: {
            Label("Settings", systemImage: "gearshape")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(18)
        }
        .background(ThemePanelBackground(depth: 0.3))
    }

    private func sidebarRow(_ title: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(title)
        }
    }

    private var title: String {
        switch model.selection {
        case .all: "All Notes"
        case .sticky: "Sticky Notes"
        case .upcoming: "Reminders"
        case .overdue: "Overdue"
        case .label(let l): l
        case .trash: "Trash"
        case .conflicts: "Sync Conflicts"
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch model.selection {
        case .trash: TrashView(model: model)
        case .conflicts: ConflictsView(model: model)
        default:
            if editsInLibrary {
                HStack(spacing: 0) {
                    if !model.focusMode {
                        noteListColumn
                        Divider()
                    }
                    inlineEditor
                        .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .leading) {
                            if model.focusMode {
                                Button { model.focusMode = false } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .bold))
                                        .frame(width: 14, height: 44)
                                        .background(.regularMaterial, in: UnevenRoundedRectangle(
                                            bottomTrailingRadius: 7, topTrailingRadius: 7))
                                }
                                .buttonStyle(.plain)
                                .help("Show sidebars")
                                .accessibilityLabel("Show sidebars")
                            }
                        }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    libraryHeader
                    filterBar.padding(.horizontal, 20).padding(.bottom, 8)
                    if !model.noteSelection.isEmpty {
                        BulkActionBar(model: model, visible: visibleIDs).padding(.horizontal, 14)
                    }
                    if filteredHits.isEmpty { emptyState.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    else {
                        NoteCollectionView(model: model, hits: filteredHits)
                            .focusable()
                            .focused($gridFocused)
                            .focusEffectDisabled()
                            .onCommand(#selector(NSResponder.selectAll(_:))) { model.noteSelection.selectAll(visibleIDs) }
                    }
                }
            }
        }
    }

    /// Search, filters and the notes of the selected category, beside the editor in the app window.
    private var noteListColumn: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button { model.createNote() } label: {
                    Text("New Note").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .help(newNoteHelp)
                Button { model.setNoteOpenMode(.windows, openSelectedWindow: false) } label: {
                    Image(systemName: "square.grid.2x2")
                }
                .controlSize(.large)
                .help("Back to the library grid")
                .accessibilityLabel("Back to the library grid")
                sortMenu
            }
            searchField
            if !model.noteSelection.isEmpty { BulkActionBar(model: model, visible: visibleIDs) }
            noteList
        }
        .padding(12)
        .frame(width: 300)
        .background(ThemePanelBackground(depth: 0.15))
    }

    /// Cards rather than a `List`: a list's selection highlight draws a box around the colored cards.
    private var noteList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if !notesNeedingAttention.isEmpty {
                        Text("Needs Attention").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(notesNeedingAttention, id: \.noteID) { session in
                            Button { model.selectNote(session.noteID) } label: {
                                Label(session.document.displayTitle, systemImage: "exclamationmark.triangle")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    ForEach(sidebarHits) { hit in
                        NoteCard(model: model, hit: hit, tiled: false,
                                 showPreview: model.settings?.showPreviews ?? true,
                                 inSidebar: true, order: visibleIDs)
                            .id(hit.id)
                            .simultaneousGesture(TapGesture().onEnded { listFocused = true })
                    }
                }
                .padding(.vertical, 2)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onCommand(#selector(NSResponder.selectAll(_:))) { model.noteSelection.selectAll(visibleIDs) }
            .onKeyPress(.downArrow) { moveSelection(by: 1, proxy: proxy) }
            .onKeyPress(.upArrow) { moveSelection(by: -1, proxy: proxy) }
        }
    }

    private func moveSelection(by step: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !sidebarHits.isEmpty else { return .ignored }
        let current = sidebarHits.firstIndex { $0.id == model.selectedNoteID } ?? (step > 0 ? -1 : sidebarHits.count)
        let next = min(max(current + step, 0), sidebarHits.count - 1)
        let id = sidebarHits[next].id
        model.selectNote(id)
        proxy.scrollTo(id)
        return .handled
    }

    @ViewBuilder private var inlineEditor: some View {
        if let id = model.selectedNoteID, let session = model.sessions[id] {
            NoteEditorView(session: session, model: model)
                .id(id)
        } else if model.selectedNoteID != nil {
            ProgressView("Opening note...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.hits.isEmpty {
            emptyState
        } else {
            ContentUnavailableView("Select a Note", systemImage: "note.text")
        }
    }

    private func selectVisibleNote() {
        guard editsInLibrary, model.selection != .trash, model.selection != .conflicts else { return }
        if !sidebarHits.contains(where: { $0.id == model.selectedNoteID }) {
            model.selectNote(sidebarHits.first?.id)
        }
    }

    @ViewBuilder private var emptyState: some View {
        if !model.searchText.isEmpty {
            ContentUnavailableView.search(text: model.searchText)
        } else if !editsInLibrary && filter != .recent {
            ContentUnavailableView("No matching notes", systemImage: "line.3.horizontal.decrease.circle")
        } else {
            ContentUnavailableView {
                Label("No notes here", systemImage: "note.text")
            } description: {
                Text(model.selection == .all ? "Create your first note with ⌘N." : "Nothing matches this view yet.")
            } actions: {
                Button(emptyStateButtonTitle) { model.createNote() }
            }
        }
    }

    private var emptyStateButtonTitle: String {
        switch model.selection {
        case .label(let l): "New Note in “\(l)”"
        case .sticky: "New Sticky Note"
        default: "New Note"
        }
    }

    private var newNoteHelp: String {
        switch model.selection {
        case .label(let l): "New note with tag “\(l)” (⌘N)"
        case .sticky: "New sticky note (⌘N)"
        default: "New note (⌘N)"
        }
    }

    @ViewBuilder private var banners: some View {
        if case .unavailable(let message) = model.availability {
            Banner(icon: "externaldrive.badge.exclamationmark", tint: .orange, text: message) {
                Button("Retry") { Task { await model.reconcileNow() } }
                Button("Choose Folder…") { Task { await model.chooseFolder() } }
            }
        }
        if !model.problems.isEmpty {
            Banner(icon: "doc.badge.ellipsis", tint: .yellow,
                   text: "\(model.problems.count) file(s) couldn't be read and were left untouched: \(model.problems.prefix(2).map { $0.url.lastPathComponent }.joined(separator: ", "))\(model.problems.count > 2 ? "…" : "")") {
                EmptyView()
            }
        }
        if model.reminderStatus?.permission == .denied, model.reminderStatus?.enabledOnThisDevice == true,
           !(model.reminderStatus?.upcoming.isEmpty ?? true) {
            Banner(icon: "bell.slash", tint: .orange, text: "Notifications are turned off for NoteLume, so reminders won't alert you. Reminders still appear in the menubar.") {
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: Binding(
                get: { model.settings?.librarySort ?? .updated },
                set: { model.setLibrarySort($0) })) {
                ForEach(RecentNoteSort.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .controlSize(.large)
        .fixedSize()
        .help("Sort notes")
        .accessibilityLabel("Sort notes")
    }

    private var searchField: some View {
        TextField("Search notes", text: $model.searchText)
            .textFieldStyle(.roundedBorder)
            .focused($searchFocused)
            .overlay(alignment: .trailing) {
                if model.searchText.isEmpty && !searchFocused {
                    Text("⌘K").font(.caption2).foregroundStyle(.tertiary)
                        .padding(.trailing, 8).allowsHitTesting(false)
                }
            }
            .accessibilityLabel("Search notes")
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(LibraryFilter.allCases, id: \.self) { item in
                    Button(item.rawValue) { filter = item }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(filter == item ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.07), in: Capsule())
                }
            }
        }
    }

    private var libraryHeader: some View {
        HStack(spacing: 10) {
            Text(title).font(.title2.bold())
            Text("\(filteredHits.count)").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            searchField.frame(maxWidth: 240)
            if let settings = model.settings {
                Picker("Layout", selection: Binding(get: { settings.layout }, set: { settings.layout = $0 })) {
                    Text("List").tag(CollectionLayout.stacked)
                    Text("Grid").tag(CollectionLayout.tiled)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 100)
                sortMenu
                Button("App Window") { model.setNoteOpenMode(.library) }
            }
            Button("New Note") { filter = .recent; model.createNote() }
                .buttonStyle(.borderedProminent)
                .help(newNoteHelp)
        }
        .padding(20)
    }
}

struct Banner<Actions: View>: View {
    let icon: String
    let tint: Color
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(tint.opacity(0.12))
    }
}

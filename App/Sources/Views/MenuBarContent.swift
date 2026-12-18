import NoteLumeCore
import SwiftUI

/// Menubar interface: quick capture, search, upcoming reminders and recent notes (requirements §9).
struct MenuBarContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var query = ""
    @State private var recentNotes: [NoteSummary] = []
    @FocusState private var searchFocused: Bool

    var body: some View {
        let _ = model.changeTick   // re-query when notes change
        let searchQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchResults = searchQuery.isEmpty ? [] : model.hits(matching: SearchQuery(text: searchQuery, limit: 5)).map(\.note)
        VStack(alignment: .leading, spacing: 0) {
            if model.phase != .ready {
                VStack(spacing: 10) {
                    Text("Choose a notes folder to get started.").foregroundStyle(.secondary)
                    Button("Choose Folder…") { openLibrary(); Task { await model.chooseFolder() } }
                }
                .padding(16)
            } else {
                actions
                searchField
                if !searchQuery.isEmpty {
                    if searchResults.isEmpty {
                        VStack(spacing: 6) {
                            Text("No notes match “\(searchQuery)”")
                                .font(.callout).foregroundStyle(.secondary)
                            Text("Press ↵ to start a note with this text.")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .padding(.horizontal, 10)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            section("Results", searchResults)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                    }
                } else {
                    ScrollView { sectionsList }
                        .frame(height: min(estimatedListHeight, 440))
                }
                Divider()
                footer
            }
        }
        .frame(width: 360)
        .background(ThemeBackground())
        .onAppear {
            refreshRecentNotes()
            DispatchQueue.main.async { searchFocused = true }
        }
        .onChange(of: model.changeTick) { _, _ in refreshRecentNotes() }
        .onChange(of: model.initialIndexLoaded) { _, _ in refreshRecentNotes() }
        .onChange(of: model.settings?.menuBarRecentCount ?? 6) { _, _ in refreshRecentNotes() }
        .onChange(of: model.settings?.menuBarRecentSort ?? .updated) { _, _ in refreshRecentNotes() }
    }

    // MARK: Pieces

    /// Upcoming reminders, then recent notes.
    private var sectionsList: some View {
        VStack(alignment: .leading, spacing: 2) {
            reminders
            header("Recent")
            if !model.initialIndexLoaded {
                Text("Loading recent notes…")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
            } else if recentNotes.isEmpty {
                HStack {
                    Text("No recent notes").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Browse All") { openLibrary() }
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            } else {
                ForEach(recentNotes) { note in
                    MenuNoteRow(model: model, note: note, showReminder: false)
                }
            }
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var newNoteSubtitle: String {
        let opens = model.settings?.noteOpenMode == .library ? "Opens in app window" : "Opens in a window"
        guard let shortcut = model.settings?.newNoteHotKey?.display else { return opens }
        return "\(opens) · \(shortcut)"
    }

    private var browseSubtitle: String {
        model.settings?.searchHotKey.map { "\($0.display) to search" } ?? "Open the library"
    }

    private var actions: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                Button { model.createNote() } label: {
                    VStack(spacing: 2) {
                        Text("New note").font(.callout.weight(.semibold))
                        Text(newNoteSubtitle).font(.caption2).opacity(0.75).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("n")
                Color.white.opacity(0.25).frame(width: 1).padding(.vertical, 8)
                Menu {
                    Button("New Note") { model.createNote() }
                    Button("New Sticky Note") { model.createNote(sticky: true) }
                } label: {
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                        .frame(width: 34, height: 52)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More ways to create a note")
            }
            .foregroundStyle(.white)
            .frame(height: 52)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))

            Button { openLibrary() } label: {
                VStack(spacing: 2) {
                    Text("Browse all").font(.callout.weight(.semibold))
                    Text(browseSubtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: 112, height: 52)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 10)
    }

    /// Return starts a note with whatever was typed, so the field doubles as quick capture.
    private func startNote() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        model.createNote(body: text)
        query = ""
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search or start a note…", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit(startNote)
                .accessibilityLabel("Search or start a note")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
            }
            HStack(spacing: 3) {
                Image(systemName: "return")
                Text("new")
            }
            .font(.caption2).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.4)))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(searchFocused ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: searchFocused ? 1.5 : 1)
        )
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    private var searchResults: [NoteSummary] {
        let searchQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !searchQuery.isEmpty else { return [] }
        return model.hits(matching: SearchQuery(text: searchQuery, limit: 5)).map(\.note)
    }

    private func refreshRecentNotes() {
        let count = model.settings?.menuBarRecentCount ?? 6
        let sort = model.settings?.menuBarRecentSort.searchSort ?? .updated
        recentNotes = model.hits(matching: SearchQuery(limit: count, sort: sort)).map(\.note)
    }

    private var overdueNotes: [NoteSummary] {
        (model.reminderStatus?.overdue ?? []).compactMap { model.summary($0) }
            .sorted { ($0.reminder ?? .distantPast) < ($1.reminder ?? .distantPast) }
    }

    private var upcomingNotes: [NoteSummary] {
        Array((model.reminderStatus?.upcoming ?? []).compactMap { model.summary($0) }
            .sorted { ($0.reminder ?? .distantFuture) < ($1.reminder ?? .distantFuture) }.prefix(6))
    }

    @ViewBuilder private var reminders: some View {
        section("Overdue", overdueNotes, reminderStyle: true, tint: .red)
        section("Upcoming", upcomingNotes, reminderStyle: true)
    }

    /// The menu window gives SwiftUI no height to fill and measuring the content proved unreliable,
    /// so the list is sized from its rows: section headers and two-line rows, capped by the caller.
    private var estimatedListHeight: CGFloat {
        let headers = CGFloat((overdueNotes.isEmpty ? 0 : 1) + (upcomingNotes.isEmpty ? 0 : 1) + 1)
        let rows = CGFloat(overdueNotes.count + upcomingNotes.count + max(recentNotes.count, 1))
        return headers * 28 + rows * 46 + 10
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if case .unavailable = model.availability {
                Label("Notes folder offline", systemImage: "externaldrive.badge.exclamationmark").font(.caption).foregroundStyle(.orange)
            } else {
                Text("\(model.allNoteCount) \(model.allNoteCount == 1 ? "note" : "notes")")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Settings…", action: showSettings).buttonStyle(.plain).font(.callout)
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).font(.callout)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func header(_ title: String, tint: Color = .secondary) -> some View {
        Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(tint)
            .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 4)
    }

    @ViewBuilder private func section(_ title: String, _ notes: [NoteSummary], reminderStyle: Bool = false, tint: Color = .secondary) -> some View {
        if !notes.isEmpty {
            header(title, tint: tint)
            ForEach(notes) { note in
                MenuNoteRow(model: model, note: note, showReminder: reminderStyle)
            }
        }
    }

    private func openLibrary() {
        openWindow(id: "library")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.keyWindow?.makeKeyAndOrderFront(nil)
        }
    }
}

private struct MenuNoteRow: View {
    let model: AppModel
    let note: NoteSummary
    let showReminder: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button { model.openNote(note.id) } label: {
                HStack(spacing: 10) {
                    Circle().fill(Color(nsColor: NSColor(hex: note.color) ?? .tertiaryLabelColor)).frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.title).font(.callout.weight(.semibold)).lineLimit(1)
                        if showReminder, let r = note.reminder {
                            Text("Reminder · \(r.reminderDescription)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        } else if note.isLocked {
                            Label("Locked", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        } else if !note.preview.isEmpty {
                            Text(note.preview).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            trailing
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(hovering ? Color.primary.opacity(0.08) : (showReminder ? Color.primary.opacity(0.05) : .clear), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
        .contextMenu {
            Button(note.sticky ? "Unpin from Sticky" : "Make Sticky") { model.setSticky(note.id, !note.sticky) }
            Menu("Tags") {
                ForEach(model.labelCounts) { lc in
                    Button { model.toggleLabel(lc.label, on: note.id) } label: {
                        if note.labels.contains(lc.label) { Label(lc.label, systemImage: "checkmark") } else { Text(lc.label) }
                    }
                }
            }
            if note.isLocked {
                Button("Remove Lock…") { model.requestRemoveLock(note.id) }
            } else {
                Button("Lock Note…") { model.requestLock(note.id) }
            }
            Button("Move to Trash", role: .destructive) { model.trash(note.id) }
        }
    }

    @ViewBuilder private var trailing: some View {
        if showReminder, let r = note.reminder {
            Text(MenuBarContent.reminderBadge(for: r))
                .font(.caption.weight(.medium))
                .foregroundStyle(r < Date() ? Color.red : Color.accentColor)
        } else if hovering {
            Button { model.setSticky(note.id, !note.sticky) } label: {
                Image(systemName: note.sticky ? "pin.fill" : "pin")
                    .font(.caption)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(note.sticky ? "Unpin from Sticky Notes" : "Pin to Sticky Notes")
            .accessibilityLabel(note.sticky ? "Unpin from Sticky Notes" : "Pin to Sticky Notes")
        } else if note.sticky {
            Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

extension MenuBarContent {
    /// Compact distance to a reminder, e.g. "in 7h" or "20m ago".
    static func reminderBadge(for date: Date, now: Date = Date()) -> String {
        let seconds = date.timeIntervalSince(now)
        let distance = abs(seconds)
        let text: String
        if distance < 3600 { text = "\(max(1, Int(distance / 60)))m" }
        else if distance < 48 * 3600 { text = "\(Int(distance / 3600))h" }
        else { text = "\(Int(distance / 86400))d" }
        return seconds >= 0 ? "in \(text)" : "\(text) ago"
    }
}

extension Date {
    /// "Today, 5:00 PM", "Tomorrow, 9:00 AM" or an abbreviated date.
    var reminderDescription: String {
        let time = formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(self) { return "Today, \(time)" }
        if Calendar.current.isDateInTomorrow(self) { return "Tomorrow, \(time)" }
        return formatted(date: .abbreviated, time: .shortened)
    }
}

# Changelog

All notable changes to NoteLume are listed here. Versions follow
[semantic versioning](https://semver.org/).

## 1.0.9

### Added

- Select several notes with ⌘-click, ⇧-click or ⌘A, then add or remove tags,
  make them sticky or unpin them, lock or unlock them, or move them to the Trash.
  The Trash also lets you restore or permanently delete several notes at once.

### Fixed

- Links to files in `attachments/` now open with ⌘-click, or a click in Preview,
  instead of showing an error.
- Attachments are now cleaned up like pasted images: they are removed when their
  note is permanently deleted, unless another note still links to them.

## 1.0.8

### Added

- Locked notes. Lock a note from its menu to encrypt its text in the notes folder
  with one app-wide passphrase (and Touch ID or your Mac password on that Mac).
  Locked notes stay findable by title, show "Locked" instead of a preview, and are
  kept out of Spotlight, reminder text and the search index. Unlock for 1, 5, 15
  or 60 minutes of inactivity, or until you quit; they also lock on sleep and
  screen lock. Set up under Settings > Locked Notes. Pasted images are not encrypted.

## 1.0.7

- Improved nested list items UI

## 1.0.6

### Fixed

- NoteLume keeps its standard menu bar while app windows are open, even when
  the Dock icon preference is turned off. The icon hides once those windows close.
- Hidden bold, italic, strikethrough and inline-code markers no longer leave
  padding around text in editable Preview. Nested bold/italic markers collapse
  fully, and moving the caret onto the line still reveals the Markdown for editing.

## 1.0.5

### New

- **Link to page.** Type `/link` and pick a note from a search dialog to insert
  a link to it. The link shows the note's title, and you can change it by
  editing the text between the brackets. ⌘-click a link (or click it in the
  Split preview pane) to open the note.
- **Find and replace.** The find bar (⌘F) has a replace row, opened with the
  arrow beside the field or with ⌥⌘F. Replace swaps the selected match and moves
  to the next one; Replace All swaps every match in one undoable step.
- Sorting added to main window

## 1.0.4

### New

- **Edit / Split / Preview.** Every note has tabs for raw Markdown, a rendered
  preview you can still edit, or both side by side. The eye toggle is gone, and
  each note remembers whether it opens in Edit or Preview.
- **Formatting toolbar and outline.** Headings, bold, italic, strikethrough,
  code, link, list, task, table and quote buttons, plus an Outline menu that
  jumps to any heading.
- **Accent color mode.** The app window can use a note's color as an accent on
  the neutral dark theme (title bar, active tab, reminder chip, Markdown marks,
  H1, links and code strings) instead of coloring the whole window. The color
  popover has an Off / Accent / Full switch, eight swatches and a contrast
  readout. The app window defaults to Accent; note windows default to Full.
- **Dark theme.** A deep indigo radial gradient backs the library and the menu
  bar window. Light appearance keeps the system colors.
- **Library redesign.** A tile grid with Recent, Pinned, Colored and Has
  reminder filters, a sidebar with counts, and a search field with a ⌘K hint.
- **App window.** Sidebar, notes list and editor side by side, with up and down
  arrows to move through notes and a focus mode (⌘⌃S) that hides the sidebars.
- **Menu bar window.** A split New note button with a New Sticky Note option, a
  Browse all button, and a search field that starts a note from what you typed
  when you press Return. Upcoming reminders show a countdown such as "in 7h".
  The list shows reminders and recent notes.
- **Checklist shortcut.** Typing `[]` at the start of a line turns it into a
  task item.
- **Image paste.** Paste an image from the clipboard or copy one from Finder
  into a note.

### Changed

- "Labels" are now "Tags" everywhere in the app.
- Task items in the rendered view show a custom checkbox instead of a dash and
  the system checkbox.
- Note windows show the title on its own large bold line above the tags.
- Sidebar "Upcoming Reminders" is now "Reminders".

### Fixed

- Creating a note while viewing a tag no longer jumps back to All Notes.
- Headings in the rendered view no longer leave blank space where the `#`
  marks were.
- The menu bar list no longer collapses to a single row before you search.

## 1.0.2

- Improved table support.
- Updated documentation.

## 1.0.1 and 1.0.0

See the [GitHub releases](https://github.com/cybasoft/notelume/releases).

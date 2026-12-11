import Foundation
import Testing

@testable import NoteLumeCore

@Suite struct BlockFormattingTests {
    /// Applies the format and returns the new text and selection.
    func format(_ f: MarkdownEditing.BlockFormat, _ text: String, _ selection: NSRange? = nil) -> (String, NSRange) {
        let sel = selection ?? NSRange(location: 0, length: (text as NSString).length)
        let edit = MarkdownEditing.setBlockFormat(in: text, selection: sel, format: f)
        return ((text as NSString).replacingCharacters(in: edit.range, with: edit.replacement), edit.selection)
    }

    @Test func listTaskAndNumberedReplaceEachOtherAndToggleOff() {
        var text = "one\ntwo\nthree"
        text = format(.bullet, text).0
        #expect(text == "- one\n- two\n- three")
        text = format(.task, text).0
        #expect(text == "- [ ] one\n- [ ] two\n- [ ] three")
        text = format(.numbered, text).0
        #expect(text == "1. one\n2. two\n3. three")
        text = format(.bullet, text).0
        #expect(text == "- one\n- two\n- three")
        text = format(.bullet, text).0
        #expect(text == "one\ntwo\nthree")
    }

    @Test func taskTogglesOffAndNeverStacks() {
        let once = format(.task, "item").0
        #expect(once == "- [ ] item")
        #expect(format(.task, once).0 == "item")
        #expect(format(.task, "- [x] done").0 == "done")
    }

    @Test func headingReplacesListAndEachOther() {
        #expect(format(.heading(2), "- item").0 == "## item")
        #expect(format(.heading(1), "## item").0 == "# item")
        #expect(format(.heading(1), "# item").0 == "item")
        #expect(format(.bullet, "## item").0 == "- item")
    }

    @Test func quoteIsIndependentOfTheBlock() {
        #expect(format(.quote, "- [ ] item").0 == "> - [ ] item")
        #expect(format(.task, "> - item").0 == "> - [ ] item")
        #expect(format(.heading(2), "> item").0 == "> ## item")
        #expect(format(.quote, "> - [ ] item").0 == "- [ ] item")
        #expect(format(.quote, "> > deep").0 == "> deep")
    }

    @Test func nestedIndentationIsKept() {
        #expect(format(.task, "- a\n  - b\n    - c").0 == "- [ ] a\n  - [ ] b\n    - [ ] c")
        #expect(format(.bullet, "\t- [ ] tabbed").0 == "\t- tabbed")
    }

    @Test func otherBulletStylesAndStrayMarkersAreNormalized() {
        // The pasted "* " bullets and repeated markers from the bug report.
        #expect(format(.task, "* Kirk will recruit\n* Kirk will continue").0 == "- [ ] Kirk will recruit\n- [ ] Kirk will continue")
        #expect(format(.task, "- [ ] - [ ] * Kirk Harris").0 == "Kirk Harris")
        #expect(format(.bullet, "- [ ] - [ ] * Kirk Harris").0 == "- Kirk Harris")
        #expect(format(.bullet, "3. third").0 == "- third")
    }

    @Test func mixedSelectionIsSetNotToggled() {
        #expect(format(.task, "- [ ] a\nb").0 == "- [ ] a\n- [ ] b")
        #expect(format(.quote, "> a\nb").0 == "> a\n> b")
    }

    @Test func blankLinesCodeFencesAndRulesAreLeftAlone() {
        let text = "a\n\nb\n---\n```\ncode\n```\nc"
        #expect(format(.bullet, text).0 == "- a\n\n- b\n---\n```\ncode\n```\n- c")
        #expect(format(.bullet, "").0 == "- ")
    }

    @Test func selectionEndingAtALineStartExcludesThatLine() {
        let text = "a\nb\nc"
        #expect(format(.bullet, text, NSRange(location: 0, length: 4)).0 == "- a\n- b\nc")
        #expect(format(.bullet, text, NSRange(location: 2, length: 0)).0 == "a\n- b\nc")
    }

    @Test func lineEndingsAreKept() {
        #expect(format(.bullet, "a\r\nb\r\n").0 == "- a\r\n- b\r\n")
    }

    @Test func selectionAndCaretFollowTheText() {
        // Re-applying works because the same lines stay selected.
        var (text, selection) = format(.bullet, "one\ntwo", NSRange(location: 1, length: 5))
        #expect(text == "- one\n- two")
        #expect(selection == NSRange(location: 3, length: 7))
        (text, selection) = format(.task, text, selection)
        #expect(text == "- [ ] one\n- [ ] two")
        (text, _) = format(.task, text, selection)
        #expect(text == "one\ntwo")
        // Caret keeps its place in the text.
        #expect(format(.heading(2), "hello", NSRange(location: 3, length: 0)).1 == NSRange(location: 6, length: 0))
    }

    @Test func numberedListCountsOnlyFormattedLines() {
        #expect(format(.numbered, "a\n\nb\nc").0 == "1. a\n\n2. b\n3. c")
    }

    @Test func inlineFormatsApplyPerLineAndKeepPrefixesOutside() {
        let text = "- one\n- two\n\n> three"
        let selection = NSRange(location: 0, length: (text as NSString).length)
        var edit = MarkdownEditing.toggleWrap(in: text, selection: selection, marker: "**")
        let wrapped = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        #expect(wrapped == "- **one**\n- **two**\n\n> **three**")
        edit = MarkdownEditing.toggleWrap(in: wrapped, selection: edit.selection, marker: "**")
        #expect((wrapped as NSString).replacingCharacters(in: edit.range, with: edit.replacement) == text)
    }
}

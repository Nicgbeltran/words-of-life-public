import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The note's words with their formatting showing while they're typed, and nothing else (newcomer
/// walkthrough, idea 44; true WYSIWYG since decision 77): bold reads bold, italic italic, a
/// highlight highlighted, as in Notes or Pages. The `**`, `*` and `==` that keep the formatting
/// in the note take no room and draw nothing, except round the run the cursor is in (or the
/// selection reaches into), where they show faint and small so you can see where it starts and
/// ends. The cursor, Delete, typing, B, I and the highlighter, and Copy act as if the markers
/// weren't there (LiveMarkup); the text itself is the note's portable text, each change the
/// smallest edit that shows what's wanted, so nothing the web app, `wol` or the archive read can
/// come out different. Each drawing's `[✎ drawing N]` is a chip kept whole (a delete selects it
/// first; a second one removes the drawing, as before). "Show markup" brings back the plain
/// editor with the markers as ordinary characters.
struct LiveNoteEditor: View {
    @Binding var text: String
    var workflowAnswer: StudyWorkflowTypingRequest? = nil
    @State private var handle = LiveEditorHandle()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { handle.wrap("**") } label: { Image(systemName: "bold") }
                    .accessibilityLabel("Bold").help("Bold the selected words, or what you type next (⌘B)")
                Button { handle.wrap("*") } label: { Image(systemName: "italic") }
                    .accessibilityLabel("Italic").help("Italicize the selected words, or what you type next (⌘I)")
                Button { handle.wrap("==") } label: { Image(systemName: "highlighter") }
                    .accessibilityLabel("Highlight").help("Highlight the selected words, or what you type next")
                Divider().frame(height: 14)
                // The line the cursor is in, as a question ("?"), a prayer ("Prayer:") or an action
                // ("Action:"): listed under the note with its kind (QuestionViews.swift).
                Button { handle.mark(.question) } label: { Image(systemName: ContentKind.question.symbol) }
                    .accessibilityLabel("Mark as Question")
                    .help("Mark as Question: “?” at the start of the line you're in, so it's listed with the note's questions")
                Button { handle.mark(.prayer) } label: { Image(systemName: ContentKind.prayer.symbol) }
                    .accessibilityLabel("Mark as Prayer")
                    .help("Mark as Prayer: “Prayer:” at the start of the line you're in, so it's listed with the note's prayers")
                Button { handle.mark(.action) } label: { Image(systemName: ContentKind.action.symbol) }
                    .accessibilityLabel("Mark as Action")
                    .help("Mark as Action: “Action:” at the start of the line you're in, so it's listed with the note's actions")
            }
            .buttonStyle(.borderless)
            LiveTextRepresentable(text: $text, handle: handle, workflowAnswer: workflowAnswer)
                .frame(minHeight: 160)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
                .accessibilityLabel("Note text")
        }
    }
}

/// The buttons' way to the text view (its selection and undo).
@MainActor
final class LiveEditorHandle {
    weak var view: LiveTextView?

    /// Bold, italic or highlight on the selected words, or off them, as one undoable change; with
    /// nothing selected, on or off for what's typed next.
    func wrap(_ marker: String) {
        guard let view else { return }
        view.editing.toggle(LiveEditing.kind(marker), view)
    }

    /// Mark as Question, Prayer or Action: "? ", "Prayer: " or "Action: " at the start of the line
    /// the cursor is in (Questions.marking; a line marked as the other has its marker changed), as one
    /// undoable change, the cursor on the same words. Nothing when the line is that already.
    func mark(_ purpose: QuestionPurpose) {
        guard let view, !view.isComposing,
              let change = Questions.marking(view.liveText, selection: view.liveSelection, as: purpose) else { return }
        view.editing.perform(.instead(range: change.range, with: change.replacement, selection: change.selection, typing: nil), view)
    }
}

/// What the editor needs of its text view, the same on the Mac and on iPhone and iPad.
@MainActor
protocol LiveTextHost: AnyObject {
    var liveText: String { get }
    var liveSelection: NSRange { get }
    func setLiveSelection(_ range: NSRange)
    /// A word being composed (accents, other scripts): the editor leaves every change to the text view.
    var isComposing: Bool { get }
    /// Undo or redo is putting text back: as it was, so the editor leaves it be.
    var isUndoingOrRedoing: Bool { get }
    var liveLayoutManager: NSLayoutManager? { get }
    /// One change made through the text view, so undo takes it back and the binding hears of it.
    func makeLiveChange(_ range: NSRange, _ replacement: String)
    /// The markers shown or hidden changed: lay out and draw again.
    func liveLayoutChanged()
}

/// The editor's part in every change and cursor move (LiveMarkup's rules), shared by the two text
/// views, and the layout manager's delegate that hides the markers: their glyphs are null, so
/// they take no room and draw nothing while the characters stay in the text (TextKit 1, which
/// both the Mac's NSTextView and UIKit's UITextView use here, the same way on every device).
@MainActor
final class LiveEditing: NSObject, @preconcurrency NSLayoutManagerDelegate {
    /// What's typed next at the cursor when it isn't the style there (⌘B with nothing selected).
    var typing: LiveMarkup.Typing?
    /// While the editor makes its own change or moves the cursor itself: the text view's
    /// callbacks then leave the selection be.
    private(set) var busy = false
    /// A change the text view is making as asked, until the run loop turns: the cursor it leaves
    /// isn't moved (the iPad's tap snapping waits for it).
    private var changing = false
    /// The fixed end of a selection the arrow keys are growing (iPhone and iPad).
    private var anchor: Int?
    private var cache: LiveMarkup.Layout?
    private var hiddenText = ""
    private(set) var hidden = IndexSet()
    /// The selection now, for the glyphs drawn before the editor hears of a change.
    var selectionNow: () -> NSRange = { NSRange(location: 0, length: 0) }

    static func kind(_ marker: String) -> NoteMarkup.Kind { marker == "**" ? .bold : marker == "==" ? .highlight : .italic }

    func layout(_ text: String) -> LiveMarkup.Layout {
        // Unit for unit: Swift's == calls é and e + U+0301 the same, but their UTF-16 lengths
        // differ, and every place here is a UTF-16 offset.
        if let cache, LiveMarkup.same(cache.text, text) { return cache }
        let made = LiveMarkup.Layout(text)
        cache = made
        return made
    }

    private func quietly(_ body: () -> Void) {
        let was = busy
        busy = true
        body()
        busy = was
    }

    // MARK: Changes

    /// Every change the text view is asked for (typing, Return, a delete, autocorrect, dictation,
    /// a drop): made as asked when that's what it shows, else made here as one change instead.
    func shouldChange(_ host: LiveTextHost, range: NSRange, replacement: String) -> Bool {
        if busy || host.isComposing || host.isUndoingOrRedoing { return true }
        let old = layout(host.liveText)
        guard NSMaxRange(range) <= old.length else { return true }
        // A drawing's placeholder is never cut, whatever the key: typing inside it selects it
        // (a second delete takes it whole, with its drawing), before anything else is decided.
        if let cover = NoteMarkup.protectedEdit(range, in: old.text) {
            perform(.select(cover), host)
            return false
        }
        // Most keys: letters typed with no marker beside the cursor and no typing style. They
        // come out as asked (LiveMarkup.change would say so), so a long sermon note isn't read
        // again for each one.
        let plainKeys = range.length == 0 && typing == nil && old.cluster(range.location).count == 1
            && !replacement.utf16.contains { $0 == 42 || $0 == 61 || LiveMarkup.isLineBreak($0) }
        let outcome = plainKeys ? .asked : LiveMarkup.change(old, selection: host.liveSelection, range: range, with: replacement, typing: typing)
        if case .asked = outcome {
            changing = true
            DispatchQueue.main.async { [weak self] in self?.changing = false }
            return true
        }
        perform(outcome, host)
        return false
    }

    func perform(_ outcome: LiveMarkup.Outcome, _ host: LiveTextHost) {
        switch outcome {
        case .asked, .nothing:
            break
        case .select(let range):
            quietly { host.setLiveSelection(range) }
        case .instead(let range, let replacement, let selection, let next):
            quietly {
                host.makeLiveChange(range, replacement)
                host.setLiveSelection(selection)
            }
            typing = next
            anchor = nil
            refresh(host)
        }
    }

    /// Delete (`forward`) or Backspace with nothing selected, when markers are beside the cursor:
    /// the shown character beyond them goes. False: the text view's own delete is right.
    func delete(forward: Bool, _ host: LiveTextHost) -> Bool {
        let selection = host.liveSelection
        guard !host.isComposing, selection.length == 0 else { return false }
        let old = layout(host.liveText)
        guard LiveMarkup.deleteMeetsMarkers(old, caret: selection.location, forward: forward) else { return false }
        perform(LiveMarkup.delete(old, caret: selection.location, forward: forward, typing: typing), host)
        return true
    }

    /// Cut's delete: the selected words go as if the markers weren't there.
    func deleteSelection(_ host: LiveTextHost) {
        let selection = host.liveSelection
        guard selection.length > 0 else { return }
        let old = layout(host.liveText)
        let outcome = LiveMarkup.change(old, selection: selection, range: selection, with: "", typing: typing)
        if case .asked = outcome { quietly { host.makeLiveChange(selection, "") } } else { perform(outcome, host) }
    }

    /// Note markup pasted in (from a note's Copy, or verses from the reader): every word keeps
    /// the format it had there, plain words plain, so a copy pasted back is exactly what it was.
    func paste(markup: String, _ host: LiveTextHost) {
        let selection = host.liveSelection
        let outcome = LiveMarkup.change(layout(host.liveText), selection: selection, range: selection, with: markup, typing: typing, markup: true)
        perform(outcome, host)
    }

    func toggle(_ kind: NoteMarkup.Kind, _ host: LiveTextHost) {
        guard !host.isComposing else { return }
        switch LiveMarkup.toggle(kind, in: layout(host.liveText), selection: host.liveSelection, typing: typing) {
        case .changed(let range, let replacement, let selection):
            quietly {
                if range.length > 0 || !replacement.isEmpty { host.makeLiveChange(range, replacement) }
                host.setLiveSelection(selection)
            }
            typing = nil
            refresh(host)
        case .typing(let next):
            typing = next
        case .nothing:
            break
        }
    }

    func copied(_ host: LiveTextHost) -> CopiedText? {
        LiveMarkup.copied(layout(host.liveText), host.liveSelection)
    }

    // MARK: The cursor

    /// A cursor move by the keyboard (the Mac's arrow keys and their kin, the text view's own
    /// `step`): taken again while it only crossed hidden markers, so no press seems to stick, and
    /// the cursor left where Notes would rest it.
    func keyMove(_ host: LiveTextHost, _ step: () -> Void) {
        let old = layout(host.liveText)
        let before = host.liveSelection
        let shownBefore = old.shown(before)
        quietly {
            step()
            for _ in 0..<8 {
                let now = host.liveSelection
                guard now != before, old.shown(now) == shownBefore else { break }
                step()
                if host.liveSelection == now { break }
            }
            let now = host.liveSelection
            if now.length == 0 {
                let rest = old.caret(now.location)
                if rest != now.location { host.setLiveSelection(NSRange(location: rest, length: 0)) }
            }
        }
        typing = nil
        anchor = nil
        refresh(host)
    }

    /// The iPad's and iPhone's ← and → (and with ⇧): one shown character, as LiveMarkup.moved.
    func arrow(_ host: LiveTextHost, by step: Int, extending: Bool) {
        let (selection, nextAnchor) = LiveMarkup.moved(layout(host.liveText), selection: host.liveSelection, anchor: anchor, by: step, extending: extending)
        quietly { host.setLiveSelection(selection) }
        anchor = nextAnchor
        typing = nil
        refresh(host)
    }

    /// The selection changed (a click or tap, a move, a change). `rest`: a cursor put down by a
    /// click or tap goes where Notes would rest it among hidden markers.
    func selectionChanged(_ host: LiveTextHost, rest: Bool) {
        if !busy {
            let selection = host.liveSelection
            if let t = typing, selection != NSRange(location: t.location, length: 0) { typing = nil }
            anchor = nil
            if rest, !changing, !host.isComposing, !host.isUndoingOrRedoing, selection.length == 0 {
                let old = layout(host.liveText)
                if selection.location <= old.length {
                    let place = old.caret(selection.location)
                    if place != selection.location { quietly { host.setLiveSelection(NSRange(location: place, length: 0)) } }
                }
            }
        }
        refresh(host)
    }

    // MARK: Hiding the markers

    /// Hides the markers the selection doesn't reach and shows the ones it does; `all` after the
    /// text changed (every glyph is made again).
    func refresh(_ host: LiveTextHost, all: Bool = false) {
        let text = host.liveText
        let old = layout(text)
        let selection = Self.clamped(host.liveSelection, old.length)
        let next = old.hiddenMarkers(selection)
        let changed: IndexSet
        if all || !LiveMarkup.same(text, hiddenText) {
            changed = IndexSet(integersIn: 0..<old.length)
        } else {
            changed = next.symmetricDifference(hidden)
        }
        hiddenText = text
        hidden = next
        guard let first = changed.first, let last = changed.last, let manager = host.liveLayoutManager else { return }
        let range = NSRange(location: first, length: min(last + 1, old.length) - first)
        guard range.length > 0 else { return }
        manager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
        manager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        host.liveLayoutChanged()
    }

    static func clamped(_ r: NSRange, _ length: Int) -> NSRange {
        let a = min(max(r.location, 0), length)
        return NSRange(location: a, length: min(max(r.length, 0), length - a))
    }

    private func hiddenUnits(for text: String) -> IndexSet {
        if !LiveMarkup.same(text, hiddenText) {
            let old = layout(text)
            hiddenText = text
            hidden = old.hiddenMarkers(Self.clamped(selectionNow(), old.length))
        }
        return hidden
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: PlatformFont, forGlyphRange glyphRange: NSRange) -> Int {
        let hidden = hiddenUnits(for: layoutManager.textStorage?.string ?? "")
        guard !hidden.isEmpty, glyphRange.length > 0 else { return 0 }
        var properties = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
        var any = false
        for i in 0..<glyphRange.length where hidden.contains(charIndexes[i]) {
            properties[i] = .null
            any = true
        }
        guard any else { return 0 }
        properties.withUnsafeBufferPointer { buffer in
            layoutManager.setGlyphs(glyphs, properties: buffer.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }
}

/// How the words are drawn: the base font, faint small markers (where they show), formatted
/// words, drawing chips.
@MainActor
enum LiveStyle {
    #if os(macOS)
    typealias PlatformFont = NSFont
    typealias PlatformColor = NSColor
    static var base: NSFont { NSFont.systemFont(ofSize: NSFont.systemFontSize + 1) }
    static func bold(_ f: NSFont) -> NSFont { NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
    static func italic(_ f: NSFont) -> NSFont { NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
    static let text = NSColor.labelColor, faint = NSColor.tertiaryLabelColor, chipText = NSColor.secondaryLabelColor
    static let chip = NSColor.secondaryLabelColor.withAlphaComponent(0.14)
    static let highlight = NSColor.systemYellow.withAlphaComponent(0.35)
    #else
    typealias PlatformFont = UIFont
    typealias PlatformColor = UIColor
    static var base: UIFont { UIFont.preferredFont(forTextStyle: .body) }
    static func bold(_ f: UIFont) -> UIFont { f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitBold)).map { UIFont(descriptor: $0, size: f.pointSize) } ?? f }
    static func italic(_ f: UIFont) -> UIFont { f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitItalic)).map { UIFont(descriptor: $0, size: f.pointSize) } ?? f }
    static let text = UIColor.label, faint = UIColor.tertiaryLabel, chipText = UIColor.secondaryLabel
    static let chip = UIColor.secondaryLabel.withAlphaComponent(0.14)
    static let highlight = UIColor.systemYellow.withAlphaComponent(0.35)
    #endif

    static func baseAttributes(_ font: PlatformFont? = nil) -> [NSAttributedString.Key: Any] { [.font: font ?? base, .foregroundColor: text] }

    /// What the references in the words need to be coloured as links (Logos's typed references):
    /// the Bible's books, and the note's own passage for "v. 5".
    struct Links {
        var books: [(name: String, chapters: Int)]
        var context: PassageRef?
    }
    /// The passage a coloured reference's words stand for (display only, never saved).
    static let passageKey = NSAttributedString.Key("WordsOfLifeTypedPassage")

    /// The references to colour: each found in the words (chapters alone too: they're his own),
    /// except one the cursor is in or just after, still being typed: it turns blue once a space or
    /// a mark follows, or the cursor leaves it.
    static func references(in text: String, links: Links, caret: Int?) -> [(range: NSRange, url: URL)] {
        PassageLinks.found(in: text, books: links.books, context: links.context, options: .lists).compactMap { found in
            if let caret, caret >= found.range.location, caret <= NSMaxRange(found.range) { return nil }
            return (found.range, PassageLinks.url(found.passage, version: found.version))
        }
    }

    /// Restyles the whole text in place (attributes only; the characters stay as they are), its
    /// references blue when `links` is given (`caret`: the cursor, when nothing is selected).
    static func apply(to storage: NSTextStorage, links: Links?, caret: Int?, font: PlatformFont? = nil) {
        apply(to: storage, font: font)
        guard let links else { return }
        let found = references(in: storage.string, links: links, caret: caret)
        guard !found.isEmpty else { return }
        storage.beginEditing()
        for f in found where NSMaxRange(f.range) <= storage.length {
            storage.addAttributes([.foregroundColor: PassageLinkColor.platform, passageKey: f.url], range: f.range)
        }
        storage.endEditing()
    }

    /// Restyles the whole text in place (attributes only; the characters stay as they are).
    static func apply(to storage: NSTextStorage, font: PlatformFont? = nil) {
        let font = font ?? base
        let text = storage.string, all = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes([.font: font, .foregroundColor: Self.text], range: all)
        for span in NoteMarkup.spans(in: text) {
            let small = font.withSize(font.pointSize * 0.75)
            for marker in [span.open, span.close] {
                storage.addAttributes([.font: small, .foregroundColor: faint], range: marker)
            }
            switch span.kind {
            case .bold: storage.addAttribute(.font, value: bold(font), range: span.content)
            case .italic: storage.addAttribute(.font, value: italic(font), range: span.content)
            case .highlight: storage.addAttribute(.backgroundColor, value: highlight, range: span.content)
            }
        }
        for p in NoteMarkup.placeholders(in: text) {
            storage.addAttributes([.backgroundColor: chip, .foregroundColor: chipText, .font: font.withSize(font.pointSize * 0.9)], range: p)
        }
        storage.endEditing()
    }
}

/// The editor as a Study Board card's (lane board-text-boxes): the card's own type at the board's zoom, as tall as its
/// words, the cursor in it as it opens, Escape to end, and "v. 5" read against the board's book.
struct LiveCardSetup {
    var family: String
    var size: CGFloat
    var book: String
    var escape: () -> Void
    /// The cursor's place in the text view, after a key or a click.
    var caret: (CGRect) -> Void = { _ in }

    @MainActor var font: LiveStyle.PlatformFont { LiveStyle.PlatformFont(name: family, size: size) ?? .systemFont(ofSize: size) }
}

/// What a board card's editor holds on its text view; empty in a note.
@MainActor final class LiveCardState {
    var font: LiveStyle.PlatformFont?
    var escape: (() -> Void)?
    var caret: ((CGRect) -> Void)?
}

#if os(macOS)
/// ⌘B and ⌘I format the selection (or what's typed next) while the note's words have the
/// keyboard (⇧⌘H is Hymns…); the arrow keys, Delete and Copy go through the editor's rules.
final class LiveTextView: NSTextView, LiveTextHost {
    var onFormat: ((String) -> Void)?
    lazy var card = LiveCardState()
    var wordsFont: LiveStyle.PlatformFont { card.font ?? LiveStyle.base }
    lazy var workflowFocus = StudyWorkflowEditorFocus()

    /// The words as shown, markers left out, for VoiceOver (LiveMarkup.spoken; W1-38).
    override func accessibilityValue() -> String? {
        LiveMarkup.speaksShownWords() ? LiveMarkup.spoken(string) : super.accessibilityValue()
    }
    /// While the value is the shown words, a value set back would strip every marker and the
    /// handwritten pages' places: it's refused (the data-safety review of lane ni-editor).
    override func setAccessibilityValue(_ value: Any?) {
        if LiveMarkup.speaksShownWords(), value is String, LiveMarkup.spoken(string) != string { return }
        super.setAccessibilityValue(value)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { workflowFocus.didFocus(self) }
        return accepted
    }
    /// Lazy, as every stored value here: `init(usingTextLayoutManager:)` makes the view without
    /// running Swift's property initial values on iOS (ChapterText's QuotingTextView, 2026-10-06).
    lazy var editing = LiveEditing()
    /// The references typed in the words: blue, previewed on hover, ⌘-click to open (LiveNoteLinks.swift).
    lazy var links = LiveLinkState()

    /// Restyles the words (LiveStyle), their references blue but the one being typed.
    func restyle() {
        guard let storage = textStorage else { return }
        links.restyle(storage, selection: selectedRange(), font: wordsFont)
    }

    /// The pointer's tracking area, found again by its key rather than kept in a stored value
    /// (`init(usingTextLayoutManager:)` skips stored values' starts; tests/test_native_source.py).
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.userInfo?["wol.pointer"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: ["wol.pointer": true]))
    }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        pointerMoved(to: convert(event.locationInWindow, from: nil))
    }
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        pointerMoved(to: nil)
    }
    /// ⌘-click on a reference opens it; any other click edits.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command),
           let link = passageLink(at: convert(event.locationInWindow, from: nil)) {
            links.setUp(in: self)
            links.open(link)
            return
        }
        links.popover.close()
        super.mouseDown(with: event)
    }

    /// Verses copied from the reader, or words copied from a note, come in as a note keeps them
    /// (CopiedText.markup); anything else pastes as usual. Copy and Cut put the words there too.
    lazy var pasteboard = NSPasteboard.general
    override func paste(_ sender: Any?) {
        guard let markup = CopiedText.markup(on: pasteboard) else { return super.paste(sender) }
        editing.paste(markup: markup, self)
    }

    override func copy(_ sender: Any?) {
        guard let copied = editing.copied(self) else { return super.copy(sender) }
        copied.write(to: pasteboard)
    }

    override func cut(_ sender: Any?) {
        guard let copied = editing.copied(self) else { return super.cut(sender) }
        copied.write(to: pasteboard)
        editing.deleteSelection(self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch (event.charactersIgnoringModifiers?.lowercased(), mods) {
        case ("b", .command): onFormat?("**"); return true
        case ("i", .command): onFormat?("*"); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    /// The arrow keys, ⌥ and ⌘ with them, ⇧ to select, Home and End: the text view's own moves,
    /// taken again past hidden markers (LiveEditing.keyMove).
    override func doCommand(by selector: Selector) {
        let name = NSStringFromSelector(selector)
        if name == "cancelOperation:", !hasMarkedText(), let escape = card.escape { return escape() }
        guard !hasMarkedText(), name.hasPrefix("move") || name.hasPrefix("page") else { return super.doCommand(by: selector) }
        // ← and → one shown character (the text view's own step lands among null glyphs and can
        // jump to the line's start), except in a line with right-to-left words, where they move
        // by sight as the text view's own do.
        let byHand = !LiveMarkup.hasRightToLeft(string, around: selectedRange())
        switch name {
        case "moveBackward:": return editing.arrow(self, by: -1, extending: false)
        case "moveForward:": return editing.arrow(self, by: 1, extending: false)
        case "moveLeft:" where byHand: return editing.arrow(self, by: -1, extending: false)
        case "moveRight:" where byHand: return editing.arrow(self, by: 1, extending: false)
        default: editing.keyMove(self) { super.doCommand(by: selector) }
        }
    }

    override func deleteBackward(_ sender: Any?) {
        if !editing.delete(forward: false, self) { super.deleteBackward(sender) }
    }

    override func deleteForward(_ sender: Any?) {
        if !editing.delete(forward: true, self) { super.deleteForward(sender) }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        editing.typing = nil
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    // LiveTextHost
    var liveText: String { string }
    var liveSelection: NSRange { selectedRange() }
    func setLiveSelection(_ range: NSRange) { setSelectedRange(LiveEditing.clamped(range, (string as NSString).length)) }
    var isComposing: Bool { hasMarkedText() }
    var isUndoingOrRedoing: Bool { undoManager?.isUndoing == true || undoManager?.isRedoing == true }
    var liveLayoutManager: NSLayoutManager? { layoutManager }
    func makeLiveChange(_ range: NSRange, _ replacement: String) {
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
    }
    func liveLayoutChanged() {
        needsDisplay = true
        invalidateIntrinsicContentSize()
    }

    /// A note's text view as the editor sets one up (the window's, and the logic tests').
    static func make(text: String, delegate: NSTextViewDelegate, handle: LiveEditorHandle?) -> LiveTextView {
        // TextKit 1, as the reader's text views: its layout manager measures the height
        // (sizeThatFits) and hides the markers (LiveEditing).
        let view = LiveTextView(usingTextLayoutManager: false)
        view.delegate = delegate
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.widthTracksTextView = true
        view.layoutManager?.delegate = view.editing
        view.editing.selectionNow = { [weak view] in view?.selectedRange() ?? NSRange(location: 0, length: 0) }
        view.typingAttributes = LiveStyle.baseAttributes()
        view.string = text
        if let storage = view.textStorage { LiveStyle.apply(to: storage) }
        view.editing.refresh(view, all: true)
        view.onFormat = { [weak handle] marker in handle?.wrap(marker) }
        view.setAccessibilityIdentifier("note-text")
        handle?.view = view
        return view
    }
}

struct LiveTextRepresentable: NSViewRepresentable {
    @Binding var text: String
    let handle: LiveEditorHandle
    var workflowAnswer: StudyWorkflowTypingRequest? = nil
    var card: LiveCardSetup? = nil
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.passageLinks) private var passageActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// The books and the note's own passage, for its typed references.
    private func linking(_ view: LiveTextView) {
        view.links.actions = passageActions
        let links = model.map { LiveStyle.Links(books: $0.referenceBooks, context: card.map { PassageRef(book: $0.book, chapter: 1) } ?? $0.editing.flatMap { PassageLinks.context(of: $0.anchor) }) }
        let changed = (view.links.links?.books.count, view.links.links?.context) != (links?.books.count, links?.context)
        view.links.links = links
        if changed { view.restyle() }
    }

    /// A board card's type and Escape on the view; its words restyled only when the size changed (the board zoomed).
    private func setCard(_ view: LiveTextView) {
        guard let card else { return }
        view.card.escape = card.escape
        view.card.caret = card.caret
        // As the iPad's: the words start and wrap where the card draws them, so nothing moves when typing ends.
        if view.textContainer?.lineFragmentPadding != 0 { view.textContainer?.lineFragmentPadding = 0 }
        guard view.card.font?.pointSize != card.size else { return }
        view.card.font = card.font
        view.restyle()
        view.typingAttributes = LiveStyle.baseAttributes(view.wordsFont)
    }

    func makeNSView(context: Context) -> LiveTextView {
        let view = LiveTextView.make(text: text, delegate: context.coordinator, handle: handle)
        view.workflowFocus.update(workflowAnswer, in: view)
        linking(view)
        if card != nil {
            setCard(view)
            view.setAccessibilityIdentifier("studyBoard.cardEditor")
            // In the window by the next turn: the cursor after its words.
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
            }
        }
        return view
    }

    func updateNSView(_ view: LiveTextView, context: Context) {
        context.coordinator.parent = self
        handle.view = view
        defer { view.workflowFocus.update(workflowAnswer, in: view) }
        linking(view)
        setCard(view)
        guard !LiveMarkup.same(view.string, text) else { return }
        // Changed elsewhere (Add to note, a drawing inserted, Discard changes): take it, keeping
        // the cursor where it can stay.
        let selection = view.selectedRange()
        view.string = text
        view.restyle()
        let length = (text as NSString).length
        let place = view.editing.layout(text).caret(min(selection.location, length))
        view.setSelectedRange(NSRange(location: place, length: 0))
        view.editing.refresh(view, all: true)
    }

    /// As tall as its words (the note's page scrolls, not the box), at least the frame's least.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: LiveTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, let container = view.textContainer, let layout = view.layoutManager else { return nil }
        container.containerSize = NSSize(width: width - 2 * view.textContainerInset.width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height + 2 * view.textContainerInset.height
        return CGSize(width: width, height: card == nil ? max(160, ceil(used) + 8) : ceil(used))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LiveTextRepresentable
        init(_ parent: LiveTextRepresentable) { self.parent = parent }

        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard let view = view as? LiveTextView else { return true }
            // An attributes-only change (nil string) isn't one the editor has rules for.
            guard let replacementString else { return true }
            return view.editing.shouldChange(view, range: range, replacement: replacementString)
        }

        /// A cursor put down with the mouse rests where Notes would among hidden markers (the
        /// keyboard's moves are LiveTextView.doCommand's; a change's cursor is the change's).
        func textView(_ view: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
            guard new.length == 0, let view = view as? LiveTextView, !view.editing.busy, !view.hasMarkedText(),
                  let type = NSApplication.shared.currentEvent?.type,
                  [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .otherMouseDown].contains(type) else { return new }
            let layout = view.editing.layout(view.string)
            guard new.location <= layout.length else { return new }
            return NSRange(location: layout.caret(new.location), length: 0)
        }

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? LiveTextView else { return }
            view.workflowFocus.didEdit()
            view.links.popover.close()
            // Not while a word is being composed (accents, other scripts): restyling would end it.
            if !view.hasMarkedText() { view.restyle() }
            view.editing.refresh(view, all: true)
            parent.text = view.string
        }

        func textViewDidChangeSelection(_ note: Notification) {
            guard let view = note.object as? LiveTextView else { return }
            view.editing.selectionChanged(view, rest: false)
            // The cursor left a reference it was typing: it turns blue now.
            if !view.hasMarkedText(), !view.editing.busy, view.links.needsRestyle(view.string, selection: view.selectedRange()) {
                view.restyle()
            }
            view.typingAttributes = LiveStyle.baseAttributes(view.wordsFont)
            if let onCaret = view.card.caret {
                // Once the words are laid out (a change's own turn still has the old lines).
                DispatchQueue.main.async { [weak view] in
                    guard let view, let layout = view.layoutManager, let box = view.textContainer else { return }
                    let at = min(view.selectedRange().location, max(0, (view.string as NSString).length - 1))
                    let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: at, length: 1), actualCharacterRange: nil)
                    let extra = view.selectedRange().location == (view.string as NSString).length && layout.extraLineFragmentTextContainer != nil
                    onCaret(extra ? layout.extraLineFragmentRect : layout.boundingRect(forGlyphRange: glyphs, in: box))
                }
            }
        }
    }
}
#else
/// ⌘B and ⌘I (the keyboard's own Bold and Italic) format the selection, or what's typed next;
/// ← and →, Delete and Copy go through the editor's rules.
final class LiveTextView: UITextView, LiveTextHost {
    var onFormat: ((String) -> Void)?
    lazy var card = LiveCardState()
    var wordsFont: LiveStyle.PlatformFont { card.font ?? LiveStyle.base }
    // Lazy for UIKit's init(usingTextLayoutManager:), like the existing editing state.
    lazy var workflowFocus = StudyWorkflowEditorFocus()

    /// The words as shown, markers left out, for VoiceOver (LiveMarkup.spoken; W1-38). Caret
    /// movement and the kept text are UIKit's and the editor's own, unchanged.
    override var accessibilityValue: String? {
        get { LiveMarkup.speaksShownWords() ? LiveMarkup.spoken(text ?? "") : super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { workflowFocus.didFocus(self) }
        return accepted
    }
    /// Lazy: `init(usingTextLayoutManager:)` makes the view without running Swift's property
    /// initial values (a plain `let` was never set: a crash at first use, 2026-10-09).
    lazy var editing = LiveEditing()
    /// The references typed in the words: blue, previewed on the pointer's hover, ⌘-tap to open
    /// (LiveNoteLinks.swift). Lazy for the same reason.
    lazy var links = LiveLinkState()

    /// Restyles the words (LiveStyle), their references blue but the one being typed.
    func restyle() {
        links.restyle(textStorage, selection: selectedRange, font: wordsFont)
    }
    /// The pasteboard Copy, Cut and Paste use (a test's own, never the device's, in tests).
    lazy var pasteboard = UIPasteboard.general

    /// Verses copied from the reader, or words copied from a note, come in as a note keeps them
    /// (CopiedText.markup); anything else pastes as usual.
    override func paste(_ sender: Any?) {
        guard let markup = CopiedText.markup(on: pasteboard) else { return super.paste(sender) }
        editing.paste(markup: markup, self)
    }

    override func copy(_ sender: Any?) {
        guard let copied = editing.copied(self) else { return super.copy(sender) }
        copied.write(to: pasteboard)
    }

    override func cut(_ sender: Any?) {
        guard let copied = editing.copied(self) else { return super.cut(sender) }
        copied.write(to: pasteboard)
        editing.deleteSelection(self)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(toggleBoldface(_:)) || action == #selector(toggleItalics(_:)) { return isFirstResponder }
        if action == #selector(liveLeft) || action == #selector(liveRight) || action == #selector(liveShiftLeft) || action == #selector(liveShiftRight) {
            // Not while composing, and not in a line with Hebrew (or any right-to-left words),
            // where ← and → move by sight, as the text view's own arrows do.
            return isFirstResponder && markedTextRange == nil && !LiveMarkup.hasRightToLeft(text ?? "", around: selectedRange)
        }
        return super.canPerformAction(action, withSender: sender)
    }
    override func toggleBoldface(_ sender: Any?) { onFormat?("**") }
    override func toggleItalics(_ sender: Any?) { onFormat?("*") }

    /// ← and → (with ⇧ to select) cross one shown character, never a hidden marker; ⌥ and ⌘ with
    /// them, ↑ and ↓ are the text view's own, the cursor then rested where Notes would.
    override var keyCommands: [UIKeyCommand]? {
        var commands = [
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(liveLeft)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(liveRight)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: .shift, action: #selector(liveShiftLeft)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: .shift, action: #selector(liveShiftRight)),
        ]
        if card.escape != nil { commands.append(UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(liveEscape))) }
        for c in commands { c.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + commands
    }
    @objc func liveEscape() { card.escape?() }
    @objc func liveLeft() { editing.arrow(self, by: -1, extending: false) }
    @objc func liveRight() { editing.arrow(self, by: 1, extending: false) }
    @objc func liveShiftLeft() { editing.arrow(self, by: -1, extending: true) }
    @objc func liveShiftRight() { editing.arrow(self, by: 1, extending: true) }

    override func deleteBackward() {
        if !editing.delete(forward: false, self) { super.deleteBackward() }
    }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        editing.typing = nil
        super.setMarkedText(markedText, selectedRange: selectedRange)
    }

    // LiveTextHost
    var liveText: String { text ?? "" }
    var liveSelection: NSRange { selectedRange }
    func setLiveSelection(_ range: NSRange) { selectedRange = LiveEditing.clamped(range, ((text ?? "") as NSString).length) }
    var isComposing: Bool { markedTextRange != nil }
    var isUndoingOrRedoing: Bool { undoManager?.isUndoing == true || undoManager?.isRedoing == true }
    var liveLayoutManager: NSLayoutManager? { layoutManager }
    func makeLiveChange(_ range: NSRange, _ replacement: String) {
        guard let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length),
              let textRange = textRange(from: start, to: end) else { return }
        replace(textRange, withText: replacement)
    }
    func liveLayoutChanged() {
        setNeedsDisplay()
        invalidateIntrinsicContentSize()
    }
}

struct LiveTextRepresentable: UIViewRepresentable {
    @Binding var text: String
    let handle: LiveEditorHandle
    var workflowAnswer: StudyWorkflowTypingRequest? = nil
    var card: LiveCardSetup? = nil
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.passageLinks) private var passageActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// The books and the note's own passage, for its typed references.
    private func linking(_ view: LiveTextView) {
        view.links.actions = passageActions
        let links = model.map { LiveStyle.Links(books: $0.referenceBooks, context: card.map { PassageRef(book: $0.book, chapter: 1) } ?? $0.editing.flatMap { PassageLinks.context(of: $0.anchor) }) }
        let changed = (view.links.links?.books.count, view.links.links?.context) != (links?.books.count, links?.context)
        view.links.links = links
        if changed, view.markedTextRange == nil {
            let selection = view.selectedRange
            view.restyle()
            view.selectedRange = selection
        }
    }

    /// A board card's type and Escape on the view; its words restyled only when the size changed (the board zoomed).
    private func setCard(_ view: LiveTextView) {
        guard let card else { return }
        view.card.escape = card.escape
        view.card.caret = card.caret
        guard view.card.font?.pointSize != card.size else { return }
        view.card.font = card.font
        let selection = view.selectedRange
        view.restyle()
        view.selectedRange = selection
        view.typingAttributes = LiveStyle.baseAttributes(view.wordsFont)
    }

    func makeUIView(context: Context) -> LiveTextView {
        // TextKit 1, as on the Mac: its layout manager hides the markers (LiveEditing).
        let view = LiveTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.allowsEditingTextAttributes = false
        view.isFindInteractionEnabled = true
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.layoutManager.delegate = view.editing
        view.editing.selectionNow = { [weak view] in view?.selectedRange ?? NSRange(location: 0, length: 0) }
        view.text = text
        LiveStyle.apply(to: view.textStorage)
        view.editing.refresh(view, all: true)
        view.typingAttributes = LiveStyle.baseAttributes()
        view.onFormat = { [weak handle] marker in handle?.wrap(marker) }
        view.accessibilityIdentifier = "note-text"
        handle.view = view
        view.workflowFocus.update(workflowAnswer, in: view)
        view.watchPassageLinks()
        linking(view)
        if card != nil {
            setCard(view)
            view.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
            view.accessibilityIdentifier = "studyBoard.cardEditor"
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                view.becomeFirstResponder()
                view.selectedRange = NSRange(location: (view.text as NSString).length, length: 0)
            }
        }
        return view
    }

    func updateUIView(_ view: LiveTextView, context: Context) {
        context.coordinator.parent = self
        handle.view = view
        defer { view.workflowFocus.update(workflowAnswer, in: view) }
        linking(view)
        setCard(view)
        guard !LiveMarkup.same(view.text ?? "", text) else { return }
        let selection = view.selectedRange
        view.text = text
        view.restyle()
        let length = (text as NSString).length
        let place = view.editing.layout(text).caret(min(selection.location, length))
        view.selectedRange = NSRange(location: place, length: 0)
        view.editing.refresh(view, all: true)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: LiveTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: card == nil ? max(160, ceil(fitted.height)) : ceil(fitted.height))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: LiveTextRepresentable
        init(_ parent: LiveTextRepresentable) { self.parent = parent }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText: String) -> Bool {
            guard let view = view as? LiveTextView else { return true }
            return view.editing.shouldChange(view, range: range, replacement: replacementText)
        }

        func textViewDidChange(_ view: UITextView) {
            guard let view = view as? LiveTextView else { return }
            view.workflowFocus.didEdit()
            view.links.popover.close()
            // Not while a word is being composed (accents, other scripts): restyling would end it.
            if view.markedTextRange == nil {
                let selection = view.selectedRange
                view.restyle()
                view.selectedRange = selection
            }
            view.editing.refresh(view, all: true)
            parent.text = view.text ?? ""
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard let view = view as? LiveTextView else { return }
            // A tap's cursor rests where Notes would (the arrow keys' are LiveTextView's own).
            view.editing.selectionChanged(view, rest: true)
            // The cursor left a reference it was typing: it turns blue now.
            if view.markedTextRange == nil, !view.editing.busy, view.links.needsRestyle(view.text ?? "", selection: view.selectedRange) {
                let selection = view.selectedRange
                view.restyle()
                view.selectedRange = selection
            }
            view.typingAttributes = LiveStyle.baseAttributes(view.wordsFont)
            if let onCaret = view.card.caret {
                DispatchQueue.main.async { [weak view] in
                    guard let view, let end = view.selectedTextRange?.end else { return }
                    let rect = view.caretRect(for: end)
                    if rect.minY.isFinite, rect.height.isFinite { onCaret(rect) }
                }
            }
        }
    }
}
#endif

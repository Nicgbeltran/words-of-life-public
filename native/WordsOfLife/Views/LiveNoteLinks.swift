import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: References typed in the note (Logos's typed references)

/// The note editor's references (LiveNoteEditor.swift): coloured as they're typed (display
/// attributes only: the note's text, revisions, markers and offsets never change), previewed on
/// hover (the Mac's mouse, the iPad's pointer) and opened with ⌘-click (⌘-tap with a keyboard).
/// A plain click or tap edits, as in any editor.
@MainActor
final class LiveLinkState: NSObject {
    /// The books and the note's passage; nil leaves the words uncoloured (the logic tests' editor).
    var links: LiveStyle.Links?
    /// Where a reference goes and its preview (the window's, PassageLinkActions).
    var actions = PassageLinkActions()
    let popover = PassagePopover()
    /// The reference held back (being typed) when the words were last styled.
    private(set) var heldBack: NSRange?

    /// Restyles the words, references and all (LiveStyle.apply), the cursor's reference held back.
    func restyle(_ storage: NSTextStorage, selection: NSRange, font: LiveStyle.PlatformFont? = nil) {
        let caret = selection.length == 0 ? selection.location : nil
        LiveStyle.apply(to: storage, links: links, caret: caret, font: font)
        heldBack = Self.held(storage.string, links: links, caret: caret)
    }

    /// Whether moving the cursor to `selection` changes which reference is held back (it then needs
    /// restyling: one turns blue as the cursor leaves it).
    func needsRestyle(_ text: String, selection: NSRange) -> Bool {
        guard links != nil else { return false }
        return Self.held(text, links: links, caret: selection.length == 0 ? selection.location : nil) != heldBack
    }

    static func held(_ text: String, links: LiveStyle.Links?, caret: Int?) -> NSRange? {
        guard let links, let caret else { return nil }
        return PassageLinks.found(in: text, books: links.books, context: links.context, options: .lists)
            .first { caret >= $0.range.location && caret <= NSMaxRange($0.range) }?.range
    }

    /// The reference under a character, with its words' rect (in the text view) on that line.
    func link(at index: Int, in storage: NSTextStorage, rect: (NSRange) -> CGRect) -> PassagePopover.Link? {
        guard index >= 0, index < storage.length else { return nil }
        var range = NSRange()
        guard let url = storage.attribute(LiveStyle.passageKey, at: index, effectiveRange: &range) as? URL,
              let target = PassageLinks.target(of: url) else { return nil }
        return PassagePopover.Link(id: range.location, target: target, rect: rect(range))
    }

    #if os(macOS)
    func setUp(in view: NSView) { prepare(view) }
    #else
    func setUp(in view: UIView) { prepare(view) }
    #endif

    private func prepare(_ view: some AnyObject) {
        #if os(macOS)
        popover.view = view as? NSView
        #else
        popover.view = view as? UIView
        #endif
        popover.content = actions.preview
        popover.go = { [weak self] in self?.actions.go($0) }
        popover.newWindow = actions.newWindow
    }

    /// ⌘-click (⌘-tap): there in this window, Back returning.
    func open(_ link: PassagePopover.Link) {
        popover.close()
        actions.go(link.target)
    }
}

#if os(macOS)
extension LiveTextView {
    /// The reference under a point in the text view, if any.
    func passageLink(at point: NSPoint) -> PassagePopover.Link? {
        guard let manager = layoutManager, let container = textContainer, let storage = textStorage else { return nil }
        let origin = textContainerOrigin
        let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = manager.glyphIndex(for: inContainer, in: container)
        guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -1, dy: -1).contains(inContainer) else { return nil }
        return links.link(at: manager.characterIndexForGlyph(at: glyph), in: storage) { range in
            var line = NSRange()
            manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
            let glyphs = NSIntersectionRange(manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), line)
            return manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
        }
    }

    /// The pointer over the words: a reference's preview after a moment.
    func pointerMoved(to point: NSPoint?) {
        guard links.links != nil else { return }
        links.setUp(in: self)
        links.popover.pointer(over: point.flatMap { passageLink(at: $0) })
    }
}
#else
/// Only a ⌘-tap on a reference reaches the ⌘-tap recognizer: every other tap edits. (Its own
/// delegate: the text view, a scroll view, is its own recognizers' delegate already.)
extension LiveLinkState: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        event.modifierFlags.contains(.command)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = g.view as? LiveTextView else { return false }
        return view.passageLink(at: touch.location(in: view)) != nil
    }
}

extension LiveTextView {
    /// The reference under a point in the text view, if any.
    func passageLink(at point: CGPoint) -> PassagePopover.Link? {
        let inset = textContainerInset
        let inContainer = CGPoint(x: point.x - inset.left, y: point.y - inset.top)
        let manager = layoutManager, container = textContainer
        let glyph = manager.glyphIndex(for: inContainer, in: container)
        guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -1, dy: -2).contains(inContainer) else { return nil }
        return links.link(at: manager.characterIndexForGlyph(at: glyph), in: textStorage) { range in
            var line = NSRange()
            manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
            let glyphs = NSIntersectionRange(manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), line)
            return manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: inset.left, dy: inset.top)
        }
    }

    /// Hover and ⌘-tap on the words' references (added once, with the view).
    func watchPassageLinks() {
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hoveredOverWords(_:))))
        let tap = UITapGestureRecognizer(target: self, action: #selector(commandTapped(_:)))
        tap.name = "passage.commandTap"
        tap.delegate = links
        addGestureRecognizer(tap)
    }

    /// The pointer over the words: a reference's preview after a moment.
    @objc func hoveredOverWords(_ recognizer: UIHoverGestureRecognizer) {
        guard links.links != nil else { return }
        links.setUp(in: self)
        switch recognizer.state {
        case .began, .changed: links.popover.pointer(over: passageLink(at: recognizer.location(in: self)))
        default: links.popover.pointer(over: nil)
        }
    }

    /// ⌘-tap (a keyboard's ⌘ with the pointer's click) on a reference: there in this window.
    @objc func commandTapped(_ recognizer: UITapGestureRecognizer) {
        guard let link = passageLink(at: recognizer.location(in: self)) else { return }
        links.setUp(in: self)
        links.open(link)
    }
}
#endif

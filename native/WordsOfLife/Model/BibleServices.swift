#if os(macOS)
import AppKit

/// The Mac's Services for verses, as Logos offers them (docs/lanes/bible-compare-links.md): select a
/// reference in any app's text (Mail, Notes, Obsidian, a web page) and pick from the app's Services
/// menu (or its right-click menu's Services):
///
/// - **Words of Life: Copy Bible Verses** puts the passage's NASB95 words on the clipboard, set out
///   by the copy-verses template (VerseCopyTemplate, Settings › Copying).
/// - **Words of Life: Replace with Passage** puts them in place of the reference, in that app's text.
/// - **Words of Life: Open Passage** opens the passage in Words of Life.
///
/// The words come from this Mac's own NASB95 library, never from another text or from memory: a verse
/// the source is missing says so, and a reference the library can't read is refused (the selection is
/// left as it was). Declared in the Mac app's Info.plist (`NSServices`, native/project.yml), with this
/// object registered at launch as the app's services provider.
@MainActor
final class BibleServices: NSObject {
    let books: () -> [(name: String, chapters: Int)]
    let chapter: (String, Int) -> Library.Chapter?
    let template: () -> VerseCopyTemplate
    let open: (PassageRef) -> Void
    /// Where Copy Bible Verses puts the words: the clipboard (tests give a pasteboard of their own).
    let clipboard: NSPasteboard

    init(books: @escaping () -> [(name: String, chapters: Int)], chapter: @escaping (String, Int) -> Library.Chapter?,
         template: @escaping () -> VerseCopyTemplate, open: @escaping (PassageRef) -> Void, clipboard: NSPasteboard = .general) {
        self.books = books
        self.chapter = chapter
        self.template = template
        self.open = open
        self.clipboard = clipboard
    }

    /// The provider while the app runs (NSApp keeps only a weak hold of it).
    static var shared: BibleServices?
    /// The most recently active window's model (weak so closed windows release cleanly).
    static weak var activeModel: AppModel?

    /// At launch: the app model's library and books, the template kept on this Mac, and the first
    /// window to open passages in.
    static func register(_ model: AppModel) {
        let provider = BibleServices(
            books: { [weak model] in model?.books.map { (name: $0.name, chapters: $0.chapters) } ?? [] },
            chapter: { [weak model] book, number in model?.library.chapter(book, number) },
            template: { VerseCopyTemplate.load(AppModel.viewDefaults) },
            open: { [weak model] ref in
                NSApp.activate()
                (BibleServices.activeModel ?? model)?.show(ref)
            })
        shared = provider
        NSApp.servicesProvider = provider
        NSUpdateDynamicServices()
    }

    // MARK: The services (NSMessage names in Info.plist)

    @objc func copyBibleVerses(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = Self.text(on: pboard) else { error.pointee = VerseCopyTemplate.Problem.noReference.message as NSString; return }
        switch template().copying(text, books: books(), chapter: chapter) {
        case .success(let words):
            clipboard.clearContents()
            clipboard.setString(words, forType: .string)
        case .failure(let problem):
            error.pointee = problem.message as NSString
        }
    }

    @objc func replaceWithPassage(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = Self.text(on: pboard) else { error.pointee = VerseCopyTemplate.Problem.noReference.message as NSString; return }
        switch template().replacing(in: text, books: books(), chapter: chapter) {
        case .success(let words):
            pboard.clearContents()
            pboard.setString(words, forType: .string)
        case .failure(let problem):
            // Nothing is written back, so the other app keeps its text as it was.
            error.pointee = problem.message as NSString
        }
    }

    @objc func openPassage(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = Self.text(on: pboard),
              let ref = VerseCopyTemplate.references(in: text, books: books()).first else {
            error.pointee = VerseCopyTemplate.Problem.noReference.message as NSString
            return
        }
        open(ref)
    }

    private static func text(on pboard: NSPasteboard) -> String? {
        let text = pboard.string(forType: .string)
        return text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? text : nil
    }
}
#endif

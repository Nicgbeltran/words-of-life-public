import SwiftData
import XCTest

@MainActor
class SchemaWaveTestCase: NoteAttachmentTestCase {
    override func setUp() async throws {
        try await super.setUp()
        for chapter in 2...8 {
            let count = chapter == 7 ? 25 : 5
            let source = """
            ---
            book: "Example"
            chapter: \(chapter)
            testament: OT
            book_order: 1
            verses: \(count)
            translation: NASB95
            type: scripture
            ---
            # Example \(chapter)
            """ + "\n" + (1...count).map { "Example \(chapter):\($0) — Invented chapter \(chapter), line \($0). ^v\($0)" }.joined(separator: "\n") + "\n"
            try library.add(XCTUnwrap(ScriptureParser.parse(Data(source.utf8))))
        }
        model.refreshLibrary()
    }

    func firstPart() throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 7)), start: 24, end: 25)
    }

    func crossChapterRow(end: Int = 2) throws -> [String: Any] {
        var row = StudyExport.anchorRow(try firstPart())
        let tail = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 8)), start: 1, end: end)
        row["end_chapter"] = 8; row["end_verse"] = end; row["end_verse_offset"] = tail.endOffset
        row["tail_quote"] = tail.quote; row["tail_context_after"] = tail.contextAfter
        row["tail_source_hashes"] = [["chapter": 8, "hash": tail.sourceHash]]
        return row
    }

    func crossChapter(end: Int = 2) throws -> Anchor { try XCTUnwrap(WebImport.anchor(crossChapterRow(end: end))) }

    func noPassage(_ uid: String) -> Anchor {
        Anchor(resource: "thought:\(uid)", book: "", chapter: 1, start: 1, end: 1, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
    }

    func freshContainer() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    func rows(_ key: String, in archive: [String: Any]) -> [[String: Any]] { archive[key] as? [[String: Any]] ?? [] }
}

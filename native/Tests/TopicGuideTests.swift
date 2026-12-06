import SQLite3
import SwiftData
import XCTest

/// The Topic Guide (TopicGuide.swift) and topic studies (TopicStudies.swift), against a made-up
/// library and meaning vectors in the web app's layouts, with a stand-in for Ollama whose vectors
/// say which of a few themes a text mentions.
@MainActor
final class TopicGuideTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var library: Library!
    static let themes = ["adopt", "law", "creation"]

    nonisolated static func fake(_ texts: [String]) async throws -> [[Float]] {
        texts.map { text in
            let lower = text.lowercased()
            return VaultData.unit(themes.map { lower.contains($0) ? 1 : 0.02 } + Array(repeating: 0, count: 300), dimensions: 303)
        }
    }

    func exec(_ name: String, _ sql: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: name).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }

    /// A 256-number vector pointing at one theme, as server/meaning.py stores them.
    func vector(_ theme: Int) -> String {
        var v = [Float](repeating: 0.02, count: 256)
        v[theme] = 1
        let data = VaultData.unit(v, dimensions: 256).withUnsafeBufferPointer { Data(buffer: $0) }
        return "X'" + data.map { String(format: "%02X", $0) }.joined() + "'"
    }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-guide-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        exec("library.sqlite3", """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE topics(id INTEGER PRIMARY KEY, source TEXT, name TEXT, refs INTEGER);
            CREATE TABLE topic_refs(topic INTEGER, ord INTEGER, heading TEXT, level INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE TABLE articles(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, text TEXT, refs INTEGER);
            CREATE TABLE article_refs(article INTEGER, book TEXT, start INTEGER, finish INTEGER, main INTEGER DEFAULT 0);
            CREATE TABLE creeds(id TEXT PRIMARY KEY, title TEXT, year TEXT, format TEXT, authors TEXT, items INTEGER);
            CREATE TABLE creed_items(creed TEXT, ord INTEGER, label TEXT, title TEXT, question TEXT, text TEXT, PRIMARY KEY(creed, ord));
            CREATE TABLE creed_proofs(creed TEXT, item INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE TABLE fathers(name TEXT PRIMARY KEY, year INTEGER, category TEXT, wiki TEXT);
            CREATE TABLE father_comments(id INTEGER PRIMARY KEY, father TEXT, book TEXT, start INTEGER, finish INTEGER,
              year INTEGER, text TEXT, title TEXT, url TEXT, note TEXT);
            INSERT INTO sources VALUES('nave','topics','Made-up Nave','Nave','PD',1,0),('tyndale-themes','dictionary','Made-up themes','Tyndale','CC',1,0),
              ('creeds','creeds','Creeds','Confessions','x',1,0),('fathers','fathers','Fathers','Fathers','x',1,0);
            INSERT INTO topics VALUES(1,'nave','Adoption',2),(2,'nave','Law',1);
            INSERT INTO topic_refs VALUES(1,0,'Made-up heading',1,'Example',1002,1002),(1,1,'',1,'Example',1004,1004),(2,0,'',1,'Example',1001,1001);
            INSERT INTO articles VALUES(10,'tyndale-themes','ADOPTION','Adoption','A made-up theme article on adoption.',1);
            INSERT INTO article_refs VALUES(10,'Example',1002,1002,1);
            INSERT INTO creeds VALUES('made_up','The Made-up Confession of Faith','1700','confession','x',1);
            INSERT INTO creed_items VALUES('made_up',3,'12','Of Adoption','','A made-up section on adoption.');
            INSERT INTO creed_proofs VALUES('made_up',3,'Example',1002,1002);
            INSERT INTO father_comments VALUES(1,'Augustine','Example',1002,1002,400,'A made-up comment.','Made-up work','https://example.org','');
            """)
        exec("meaning.sqlite3", """
            CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB, PRIMARY KEY(kind, ident));
            INSERT INTO vectors VALUES('verse','Example|1|2','',\(vector(0))),('verse','Example|1|1','',\(vector(1))),
              ('topic','nave|Adoption','',\(vector(0))),('topic','nave|Law','',\(vector(1))),
              ('article','tyndale-themes|ADOPTION','',\(vector(0))),('creed','made_up|3','',\(vector(0)));
            """)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Lane library-fixes: adding to a study reads its items when it adds, leaves out what it holds and
    /// what isn't in the library, counts the room after that, refuses a batch that doesn't fit, never a
    /// removed study, and never makes a link. Made-up topics and Example's verses.
    func testAddingToAStudyReadsItAtSaveTime() throws {
        let model = makeModel()
        let actions = model.actions
        func topic(_ n: Int) -> StudyItem {
            StudyItem(kind: "topic", locator: ["key": "nave|T\(n)"], snapshot: ["label": "T\(n)", "name": "T\(n)"], addedAt: "")
        }
        let study = try actions.createStudy(title: "Set", query: "set", introduction: "", items: [topic(1), topic(2)], library: library)
        let links = actions.fetch(PassageLink.self).count
        // Meanwhile (another window): T1 taken out, T3 added. The helper reads the study as it is now.
        try actions.updateStudy(study, items: [topic(2), topic(3)], library: library)
        let a = TopicStudies.item(book: "Example", chapter: 1, start: 2, end: 2, reason: "cross reference of Example 1:1")
        let b = TopicStudies.item(book: "Example", chapter: 1, start: 4, end: 4, reason: "cross reference of Example 1:1")
        let missing = TopicStudies.item(book: "Example", chapter: 9, start: 1, end: 1, reason: "cross reference of Example 1:1")
        let result = try actions.addToStudy(study.uid, items: [a, topic(2), b, missing, a], library: library)
        XCTAssertEqual(result, .init(added: 2, alreadyThere: 1, notInLibrary: ["Example 9:1"]))
        XCTAssertEqual(TopicStudies.items(study).map(\.key), [topic(2).key, topic(3).key, a.key, b.key])
        XCTAssertEqual(actions.fetch(PassageLink.self).count, links, "no link made")
        // The room is counted after what it holds: 295 held, 10 chosen of which 6 held, 4 go in.
        let full = try actions.createStudy(title: "Full", query: "full", introduction: "", items: (1...295).map(topic), library: library)
        XCTAssertEqual(try actions.addToStudy(full.uid, items: (290...299).map(topic), library: library).added, 4)
        // 299 held: 5 new don't fit, refused whole, the study unchanged.
        let before = full.itemsJSON
        XCTAssertThrowsError(try actions.addToStudy(full.uid, items: (400...404).map(topic), library: library))
        XCTAssertEqual(full.itemsJSON, before)
        // A removed study takes nothing.
        try actions.removeStudy(study)
        XCTAssertThrowsError(try actions.addToStudy(study.uid, items: [topic(9)], library: library))
        // A reference running on into the next chapter keeps its chapter to the end, and says so.
        let on = TopicStudies.item(book: "Example", chapter: 1, start: 2, end: 2, continues: true, lastVerse: 4, reason: "x")
        XCTAssertEqual(on.reference, "Example 1:2–4")
        XCTAssertEqual(on.snapshot["reasons"] as? [String], ["x", "continues into chapter 2"])
        // Cross refs' Select keeps such a reference whole: its first chapter to the end, then the next to
        // where it ends (Romans 8:39–9:5 as 8:39 and 9:1–5, made-up numbers), and it isn't the plain 8:39.
        let whole = TopicStudies.items(book: "Romans", chapter: 8, start: 39, end: 39, endChapter: 9, endVerse: 5, lastVerse: 39, reason: "x")
        XCTAssertEqual(whole.map(\.reference), ["Romans 8:39", "Romans 9:1–5"])
        XCTAssertEqual(TopicStudies.items(book: "Romans", chapter: 8, start: 28, end: 30, endChapter: nil, endVerse: nil, lastVerse: nil,
                                          reason: "x").map(\.reference), ["Romans 8:28–30"])
        let plain = ReferenceData.CrossRef(book: "Romans", chapter: 8, start: 39, end: 39, votes: 1, fromVerse: 1, continues: false)
        let runsOn = ReferenceData.CrossRef(book: "Romans", chapter: 8, start: 39, end: 39, votes: 1, fromVerse: 1, continues: true,
                                            endChapter: 9, endVerse: 5)
        XCTAssertNotEqual(plain.id, runsOn.id)
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-guide-\(UUID().uuidString)")!,
                             keepsArchive: false, reference: ReferenceData(folder: folder), vault: VaultData(folder: folder),
                             openLibrary: OpenLibrary(folder: folder), sermons: Sermons(folder: folder),
                             meaning: Meaning(folder: folder, store: folder, embed: Self.fake))
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testTheGuideGathersWhatAgrees() async throws {
        let model = makeModel()
        let note = try model.actions.newNote(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2), body: "Adopted as sons, made up.")
        let result = try await XCTUnwrapAsync(await TopicGuide.guide("adoption", model: model))
        XCTAssertTrue(result.meaning)
        XCTAssertEqual(result.topics.map { "\($0.row.name) \($0.why) \($0.key)" }.first, "Adoption name nave|Adoption")
        XCTAssertEqual(result.topics.first?.row.headings, ["Made-up heading"])
        XCTAssertEqual(result.articles.map(\.row.title), ["Adoption"])
        XCTAssertEqual(result.articles.first?.key, "ADOPTION")
        XCTAssertEqual(result.confessions.map(\.item.label), ["12"])
        // Example 1:2: close in meaning, and listed by the topic, Tyndale's theme and the confession.
        let first = try XCTUnwrap(result.passages.first)
        XCTAssertEqual(first.passage.label, "Example 1:2")
        XCTAssertNotNil(first.closeness)
        XCTAssertEqual(Set(first.reasons.map(\.label)), ["Nave's: Adoption", "Tyndale: Adoption", "Made-up Confession 12"])
        XCTAssertEqual(result.notes.map(\.uid), [note.uid])
        XCTAssertEqual(result.fathers.map(\.entry.father), ["Augustine"])
        XCTAssertEqual(result.fathers.first?.passage, "Example 1:2")
        let tooShort = await TopicGuide.guide("a", model: model)
        XCTAssertNil(tooShort)  // too short to be a theme
    }

    func testWithoutMeaningsTheIndexesAgree() {
        let lib = OpenLibrary(folder: folder)
        XCTAssertEqual(TopicGuide.words("the assurance of salvation"), ["assurance", "salvation"])
        XCTAssertEqual(TopicGuide.ftsQuery("God’s adoption"), #""god's" OR "adoption""#)
        XCTAssertEqual(TopicGuide.pickTopics(lib, "adoption", []).map(\.row.name), ["Adoption"])
        XCTAssertEqual(TopicGuide.nearBest([(0.8, "a"), (0.75, "b"), (0.6, "c")]).map(\.ident), ["a", "b"])
        XCTAssertTrue(TopicGuide.nearBest([(0.45, "a")]).isEmpty)  // below fair
    }

    /// A topic study keeps an index's name, not its id: Manser's too (lane content-wiring).
    func testEveryTopicalIndexHasItsName() {
        XCTAssertEqual(TopicGuide.sourceNames["manser"], "Manser’s Dictionary of Bible Themes")
        XCTAssertEqual(TopicGuide.sourceNames["nave"], "Nave’s Topical Bible")
    }

    func testTopicStudiesKeepWhatWasChosen() throws {
        let model = makeModel()
        let actions = model.actions
        let note = try actions.newNote(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1), body: "First")
        let passage = StudyItem(kind: "passage", locator: ["book": "Example", "chapter": 1, "start": 2, "end": 2],
                                snapshot: ["label": "Example 1:2", "reasons": ["close in meaning"]], addedAt: "")
        let topic = StudyItem(kind: "topic", locator: ["key": "nave|Adoption"], snapshot: ["label": "Adoption", "name": "Adoption"], addedAt: "")
        let study = try actions.createStudy(title: "  Adoption  ", query: "adoption", introduction: "Mine.",
                                            items: [passage, TopicStudies.item(note: note, body: "First"), topic, topic], library: library)
        XCTAssertEqual(study.title, "Adoption")
        var items = TopicStudies.items(study)
        XCTAssertEqual(items.map(\.kind), ["passage", "note", "topic"])  // the same topic once
        XCTAssertEqual(items[1].place("revision"), actions.current(note)?.uid)  // the revision chosen
        XCTAssertEqual(items[0].reference, "Example 1:2")
        // A passage not in the library, or a note that's gone, is refused.
        let missing = StudyItem(kind: "passage", locator: ["book": "Example", "chapter": 9, "start": 1, "end": 1], snapshot: [:], addedAt: "")
        XCTAssertThrowsError(try actions.updateStudy(study, items: [missing], library: library))
        // Reordering keeps when each was added; removing tombstones the study.
        let added = items[0].addedAt
        try actions.updateStudy(study, title: "Adopted", items: [items[2], items[0]], library: library)
        items = TopicStudies.items(study)
        XCTAssertEqual(items.map(\.kind), ["topic", "passage"])
        XCTAssertEqual(items[1].addedAt, added)
        XCTAssertTrue(TopicStudies.markdown(study, items, model: model).contains("## Example 1:2\n\n<sup>2</sup>Another phrase of grace."))
        // Printed as the web app prints a study: title, introduction, each item as it reads now.
        let printed = TopicStudies.printable(study, items, model: model)
        XCTAssertTrue(printed.contains("<h1>Adopted</h1>"))
        XCTAssertTrue(printed.contains("<p>Mine.</p>"))
        XCTAssertTrue(printed.contains("<h2>Example 1:2</h2>\n<p><sup>2</sup>Another phrase of grace.</p>"))
        XCTAssertTrue(printed.contains("<h2>Topic: Adoption ()</h2>"))
        XCTAssertEqual(TopicStudies.filename(" Adoption: sons / heirs? "), "Adoption sons heirs.md")  // as server/studies.py names it
        XCTAssertEqual(TopicStudies.filename("..."), "Study.md")
        // Adding from the guide keeps what was there and puts the new after it.
        try actions.updateStudy(study, items: items + [TopicStudies.item(note: note, body: "First")], library: library)
        XCTAssertEqual(TopicStudies.items(study).map(\.kind), ["topic", "passage", "note"])
        try actions.updateStudy(study, items: items, library: library)
        try actions.removeStudy(study)
        XCTAssertThrowsError(try actions.updateStudy(study, title: "Again", library: library))
        try actions.removeStudy(study, restore: true)
        // In the archive as the web app keeps them, and back again by ID.
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((archive["topic_studies"] as? [[String: Any]])?.first?["title"] as? String, "Adopted")
        let rows = try XCTUnwrap(archive["topic_study_items"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["position"] as? Int }, [0, 1])
        XCTAssertEqual(rows[1]["locator"] as? String, #"{"book":"Example","chapter":1,"end":2,"start":2}"#)  // sorted keys
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try WebImport.run(data, context: other.mainContext, library: library).studies, 1)
        let back = try XCTUnwrap(StudyActions(context: other.mainContext).topicStudies().first)
        XCTAssertEqual(TopicStudies.items(back).map(\.key), items.map(\.key))
    }
}

/// XCTUnwrap for an async value.
func XCTUnwrapAsync<T>(_ value: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    let v = try await value()
    return try XCTUnwrap(v, file: file, line: line)
}

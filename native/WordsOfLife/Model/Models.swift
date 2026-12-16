import Foundation
import SwiftData

/// The synced study. CloudKit's rules (docs/native-plan.md, decision 5): records refer to each
/// other by `uid`, never by relationships; no unique constraints; every attribute has a default;
/// typed text is encrypted. IDs are the web app's, so imported records keep theirs.
enum StudySchema {
    static let models: [any PersistentModel.Type] = [
        StudyMethod.self, StudyRun.self, StudyRunAnswer.self,
        ClippingCollection.self, Clipping.self, ClippingCommentRevision.self,
        FeatureUse.self, SourceChapter.self, Note.self, NoteRevision.self, NoteAttachment.self, Mark.self, Notebook.self, Tag.self,
        Filing.self, Bookmark.self, Drawing.self, HistoryEvent.self,
        // Highlights kept when removed: each change a version (MarkVersions.swift, lane N2).
        MarkVersion.self, MeaningVersion.self,
        // Writing kept as pieces, and its removals and restores (WritingPieces.swift, lane N2).
        WritingPiece.self, WritingChange.self,
        // Daily study (Daily.swift), as the web app's schema 8.
        ReviewState.self, ReadingEntry.self, ReadingPlan.self, MemoryVerse.self, PassageLink.self,
        // A plan's days skipped on purpose (PlanSkips.swift, lane Plan reading days).
        ReadingPlanSkip.self,
        // Notes and edits Claude proposes, waiting for review (Drafts.swift).
        Draft.self,
        // What you chose from a Topic Guide, kept as your own study (TopicStudies.swift).
        TopicStudy.self,
        // Spatial cross-reference Study Boards (StudyBoard.swift, Wave 4 Decision 212).
        StudyBoard.self,
        // Visual phrasing & discourse arcing diagrams (DiscourseArc.swift, Wave 6 Decision 214).
        DiscourseArc.self,
        // w1-bookpage: a book's outline, append-only versions (BookPageOutline.swift).
        BookOutlineEntry.self,
        // Named filters of the notes list (NoteFilter.swift).
        SavedFilter.self,
        // Your own highlight styles, and highlight changes to undo (Highlights.swift).
        StylePreset.self, HighlightAction.self,
        // Where you are in each book you read (Reading.swift).
        ReadingPlace.self,
        // Sermons you heard: the sermon, the notes in it, the passages it cited (SermonRecord.swift).
        SermonSession.self, SermonEntry.self, SermonPassage.self,
        SermonRecording.self, ListeningSpan.self,
        // Moving between devices: unfinished work, Bible reading places, and pen sets and study
        // arrangements made to use anywhere (UnfinishedWork.swift, ReadingAcrossDevices.swift, StudySetups.swift).
        WorkInProgress.self, PassageVisit.self, PenSet.self, StudyArrangement.self,
        // Your words for handwriting that recognition read wrong (HandwritingIndex.swift).
        HandwritingCorrection.self, ReferenceChoice.self,
        // Questions flagged on handwriting, and typed ones answered (Questions.swift).
        QuestionFlag.self,
        // Standalone and promoted prayers, their history and the frozen daily hand.
        PrayerDetails.self, PrayerUpdate.self, PrayerEvent.self, PrayerHand.self,
        PrayerRevision.self, PrayerImportItem.self, PrayerSettings.self,
        PrayerMetadataVersion.self, PrayerAnswerEpisode.self, PrayerAnswerRevision.self, PrayerStateChange.self, PrayerEventChange.self, PrayerUpdateAmendment.self, PrayerPersonCard.self, PrayerSessionAddition.self, PrayerSchedule.self, PrayerNamedView.self, PrayerSharingPermission.self, PrayerHandAlias.self, PrayerPassageAttachment.self, PrayerRequestRedirect.self, PrayerWritingDraft.self, PrayerDisclosureBoundary.self, PrayerSharedReading.self, PrayerReminderPolicy.self,
        // Ink drawn on the chapter's words (ScriptureInk.swift).
        ScriptureInk.self,
        // Sermon page templates, the church's outlines kept with a sermon, and each device's visits
        // to sermons for the resume card (SermonTemplates.swift, SermonOutlines.swift, SermonResume.swift).
        SermonTemplate.self, SermonAttachment.self, SermonVisit.self,
        // Photos put on handwritten pages, their bytes once (PagePhotos.swift).
        PagePhoto.self,
        // Commentaries marked read on a verse, in Every work (EveryWork.swift).
        CommentaryRead.self,
        // Your order of works and the works you pick, in Every work (CommentaryOrder.swift).
        CommentaryOrder.self,
        // Writing on the Bible's page: the margin lane's sections and room under verses (PageWriting.swift).
        PageWriting.self, WritingLeaf.self,
        // The Greek and Hebrew words he chose to keep, and their review (MyWords.swift, lane my-words).
        StudiedWord.self,
        // The works he put on Up next, one copy per device per work (UpNext.swift, lane reshelving).
        UpNextEntry.self,
        // w1-inductive: words highlighted through a book (KeyWordsMarking.swift).
        MarkedWord.self,
        // w1-writing: manuscripts and sermon preparations, each save an immutable revision
        // (Manuscripts.swift, SermonPrep.swift).
        Manuscript.self, ManuscriptRevision.self, SermonPrep.self, SermonPrepRevision.self,
        // MARK: w1-doctrine: a topic study's headings (TopicStudies+Outline.swift).
        TopicStudyHeading.self,
        // Lane w1-lesson: group lessons, their questions and their words' versions (Lessons.swift).
        Lesson.self, LessonQuestion.self, LessonWriting.self,
        // Lane own-books: books a person added (Add a Book…) and their files (OwnBook.swift).
        OwnBook.self, OwnBookFile.self,
    ]
}

/// The exact words a note or highlight is attached to: a valid first-chapter range and UTF-16
/// offsets (as the web archive), with an optional continuation for notes.
struct Anchor: Codable, Equatable, Hashable, Sendable {
    var resource = StudyBible.id
    var book: String
    var chapter: Int
    var start: Int
    var end: Int
    var sourceHash: String
    var quote: String
    var startOffset: Int
    var endOffset: Int
    var contextBefore = ""
    var contextAfter = ""
    var endChapter: Int? = nil
    var endVerse: Int? = nil
    var endVerseOffset: Int? = nil
    var tailQuote = ""
    var tailContextAfter = ""
    var tailSourceHashes: [ChapterHash] = []

    /// "Romans 8:28–30"; on a book, its name and place ("Institutes · Chapter 8 ¶3", Reading.describe);
    /// a sermon's own page, "Sermon notes" (its title is the SermonSession's, SermonRecord.swift).
    var reference: String {
        if isNoPassage { return "No passage yet" }
        if isScripture {
            return "\(book) \(chapter):\(start)" + (endChapter.flatMap { c in endVerse.map { "–\(c):\($0)" } } ?? (end != start ? "–\(end)" : ""))
        }
        return isSermonPage ? "Sermon notes" : Reading.describe(self)
    }

    /// "Lam 5:22–23": the book's short name (Logos's, as the passage picker's grid), where a row has no
    /// room for the whole reference (the selection bar's leanest, lane xref-popup). Otherwise `reference`.
    var shortReference: String {
        guard isScripture, !isNoPassage else { return reference }
        return PassagePicking.abbreviation(book) + String(reference.dropFirst(book.count))
    }

    /// A page written in a sermon: on the sermon itself, with no Scripture words (SermonRecord.swift).
    var isSermonPage: Bool { SermonRecord.isPage(resource) }

    /// On the Bible, not on a book (Reading.swift's anchors name their book in `resource`).
    var isScripture: Bool { !resource.contains(":") }

    /// Whether a Bible anchor takes its verses whole, from the first verse's start to the last
    /// verse's end, as the reader's verse selection makes it: StudyActions.anchor gives such an
    /// anchor the last verse's length as `endOffset`, never 0, so the offsets alone can't tell
    /// (the note editor called every whole-verse note "these exact words", 2026-10-06). The last
    /// verse is read from `library`; a verse the library doesn't have reads as exact words.
    func takesWholeVerses(in library: Library) -> Bool {
        guard isScripture, startOffset == 0,
              let last = library.verses(book, chapter, end, end, 1, resource: resource).first, last.verse == end else { return false }
        return endOffset >= last.text.utf16Length
    }

    func sameWords(_ other: Anchor) -> Bool {
        resource == other.resource && book == other.book && chapter == other.chapter && start == other.start
            && end == other.end && sourceHash == other.sourceHash && startOffset == other.startOffset
            && endOffset == other.endOffset && endChapter == other.endChapter && endVerse == other.endVerse
            && endVerseOffset == other.endVerseOffset && tailQuote == other.tailQuote
            && tailContextAfter == other.tailContextAfter && tailSourceHashes == other.tailSourceHashes
    }
}

/// One Bible chapter exactly as imported (original bytes and their SHA-256). Synced, so each
/// device can build its own library without the Obsidian vault (decision 4).
@Model
final class SourceChapter {
    var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var bookOrder: Int = 0
    var testament: String = ""
    var sha256: String = ""
    @Attribute(.externalStorage) var original: Data = Data()
    var importedAt: Date = Date.now

    init(resource: String, book: String, chapter: Int, bookOrder: Int, testament: String, sha256: String, original: Data) {
        self.uid = "\(resource)/\(book)/\(chapter)/\(sha256.prefix(16))"
        self.resource = resource
        self.book = book
        self.chapter = chapter
        self.bookOrder = bookOrder
        self.testament = testament
        self.sha256 = sha256
        self.original = original
    }
}

@Model
final class Note {
    #Index<Note>([\.uid], [\.deletedAt], [\.resource, \.book, \.chapter], [\.book, \.deletedAt], [\.highlightUID])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int = 0
    var end: Int = 0
    var sourceHash: String = ""
    @Attribute(.allowsCloudEncryption) var quote: String = ""
    var startOffset: Int = 0
    var endOffset: Int = 0
    @Attribute(.allowsCloudEncryption) var contextBefore: String = ""
    @Attribute(.allowsCloudEncryption) var contextAfter: String = ""
    var endChapter: Int?
    var endVerse: Int?
    var endVerseOffset: Int?
    @Attribute(.allowsCloudEncryption) var tailQuote: String = ""
    @Attribute(.allowsCloudEncryption) var tailContextAfter: String = ""
    var tailSourceHashesJSON: String = "[]"
    var highlightUID: String?
    var notebookUID: String?
    var createdAt: Date = Date.now
    /// In Trash; restorable.
    var deletedAt: Date?
    /// Ordered Trash/Restore state across duplicate CloudKit records of this uid.
    var stateVersion: Int = 0
    var stateChangedAt: Date?
    var stateChangeUID: String = ""
    /// Removal state at that stamp; nil on records written before it was recorded.
    var stateDeleted: Bool?
    /// The note's name, if it has one ("" for none; idea 6 of docs/newcomer-walkthrough.md). It
    /// names the note as a notebook's name does, so it's changed in place (StudyActions.retitle,
    /// logged in History with the old and new names), not by a revision: the words keep their own
    /// immutable history.
    @Attribute(.allowsCloudEncryption) var title: String = ""

    init(uid: String = UUID().uuidString.lowercased(), anchor: Anchor, createdAt: Date = .now) {
        self.uid = uid
        self.createdAt = createdAt
        self.anchor = anchor
    }

    var effectiveStateVersion: Int { max(stateVersion, deletedAt == nil ? 0 : 1) }

    var hasLegacyStateChange: Bool {
        guard let stateDeleted else { return false }
        return stateDeleted != (deletedAt != nil)
    }

    var anchor: Anchor {
        get {
            Anchor(resource: resource, book: book, chapter: chapter, start: start, end: end, sourceHash: sourceHash,
                   quote: quote, startOffset: startOffset, endOffset: endOffset,
                   contextBefore: contextBefore, contextAfter: contextAfter,
                   endChapter: endChapter, endVerse: endVerse, endVerseOffset: endVerseOffset, tailQuote: tailQuote,
                   tailContextAfter: tailContextAfter, tailSourceHashes: Anchor.hashes(tailSourceHashesJSON))
        }
        set {
            resource = newValue.resource; book = newValue.book; chapter = newValue.chapter
            start = newValue.start; end = newValue.end; sourceHash = newValue.sourceHash
            quote = newValue.quote; startOffset = newValue.startOffset; endOffset = newValue.endOffset
            contextBefore = newValue.contextBefore; contextAfter = newValue.contextAfter
            endChapter = newValue.endChapter; endVerse = newValue.endVerse; endVerseOffset = newValue.endVerseOffset
            tailQuote = newValue.tailQuote; tailContextAfter = newValue.tailContextAfter
            tailSourceHashesJSON = newValue.hashesJSON
        }
    }
}

/// Never changed once written. `parentUID` is the revision it was written from; `merges` lists
/// other heads it replaces, when the note was edited on two devices (decision 6).
@Model
final class NoteRevision {
    #Index<NoteRevision>([\.uid], [\.noteUID])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var noteUID: String = ""
    var parentUID: String?
    @Attribute(.allowsCloudEncryption) var body: String = ""
    var createdAt: Date = Date.now
    var merges: String = ""
    var draftUID: String?
    var device: String = ""
    /// Old builds leave zero. N3 note edits can keep frozen links without being old-device edits.
    var leafVersion: Int = 0

    init(uid: String = UUID().uuidString.lowercased(), noteUID: String, parentUID: String?, body: String,
         createdAt: Date = .now, merges: [String] = [], device: String = "") {
        self.uid = uid
        self.noteUID = noteUID
        self.parentUID = parentUID
        self.body = body
        self.createdAt = createdAt
        self.merges = merges.joined(separator: ",")
        self.device = device
        self.leafVersion = 1
    }

    var mergedUIDs: [String] { merges.split(separator: ",").map(String.init) }
}

/// A highlight on exact words. Removing one deletes it (as on the web; notes keep their anchor).
@Model
final class Mark {
    #Index<Mark>([\.uid], [\.removedAt], [\.resource, \.book, \.chapter])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int = 0
    var end: Int = 0
    var sourceHash: String = ""
    @Attribute(.allowsCloudEncryption) var quote: String = ""
    var startOffset: Int = 0
    var endOffset: Int = 0
    @Attribute(.allowsCloudEncryption) var contextBefore: String = ""
    @Attribute(.allowsCloudEncryption) var contextAfter: String = ""
    var meaningUID: String? = nil
    var color: String = "gold"
    var style: String = "fill"
    @Attribute(.allowsCloudEncryption) var presetName: String = ""
    @Attribute(.allowsCloudEncryption) var presetPalette: String = ""
    /// The saved style it was made with, if any (the name and palette above are its snapshot).
    var presetUID: String?
    var notebookUID: String?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// The note this mark went into: made while that note was open as the layer being written
    /// into (App/WritingInto.swift; docs/written-on-the-page.md step 2). Nil for a plain highlight.
    var noteUID: String?
    /// What the mark does for its note: "title" for the underline under words that became the
    /// note's title, "" for an ordinary highlight.
    var role: String = ""
    /// Removed (lane N2): the highlight is kept, with a `removed` version; Undo clears it. Readers of
    /// the highlights shown go through `StudyActions.liveMarks` (MarkVersions.swift).
    var removedAt: Date?
    /// The hash of the version snapshot this row was last set from; a row whose fields no longer
    /// match it was changed by a build that doesn't know the versions, and is adopted
    /// (`StudyActions.reconcileMarks`). Nil on rows made before N2.
    var builtFrom: String?

    init(uid: String = UUID().uuidString.lowercased(), anchor: Anchor, color: String, style: String = "fill") {
        self.uid = uid
        self.color = color
        self.style = style
        self.anchor = anchor
    }

    var anchor: Anchor {
        get {
            Anchor(resource: resource, book: book, chapter: chapter, start: start, end: end, sourceHash: sourceHash,
                   quote: quote, startOffset: startOffset, endOffset: endOffset,
                   contextBefore: contextBefore, contextAfter: contextAfter)
        }
        set {
            resource = newValue.resource; book = newValue.book; chapter = newValue.chapter
            start = newValue.start; end = newValue.end; sourceHash = newValue.sourceHash
            quote = newValue.quote; startOffset = newValue.startOffset; endOffset = newValue.endOffset
            contextBefore = newValue.contextBefore; contextAfter = newValue.contextAfter
        }
    }
}

/// Removing a notebook only tombstones it; everything filed in it stays (as on the web).
@Model
final class Notebook {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var name: String = ""
    /// Your own introduction to the topic (the web app's `description`).
    @Attribute(.allowsCloudEncryption) var introduction: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), name: String) {
        self.uid = uid
        self.name = name
    }
}

@Model
final class Tag {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var name: String = ""
    /// Your own introduction to the topic (the web app's `description`).
    @Attribute(.allowsCloudEncryption) var introduction: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), name: String) {
        self.uid = uid
        self.name = name
    }
}

/// A tag on a note or highlight. Untagging tombstones the link, so a sync can't bring it back.
@Model
final class Filing {
    #Index<Filing>([\.itemUID], [\.tagUID])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    var itemType: String = "note"
    var itemUID: String = ""
    var tagUID: String = ""
    var assignedAt: Date = Date.now
    var removedAt: Date?

    init(itemType: String, itemUID: String, tagUID: String, assignedAt: Date = .now) {
        self.uid = "\(itemType)/\(itemUID)/\(tagUID)"
        self.itemType = itemType
        self.itemUID = itemUID
        self.tagUID = tagUID
        self.assignedAt = assignedAt
    }
}

@Model
final class Bookmark {
    var uid: String = ""
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int?
    var end: Int?
    @Attribute(.allowsCloudEncryption) var label: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), book: String, chapter: Int, start: Int? = nil, end: Int? = nil, label: String = "") {
        self.uid = uid
        self.book = book
        self.chapter = chapter
        self.start = start
        self.end = end
        self.label = label
    }
}

/// A handwritten drawing in the web app's stroke format (DrawingFormat.swift). Immutable: editing
/// saves a new one and the note's next revision refers to it.
@Model
final class Drawing {
    #Index<Drawing>([\.uid])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    @Attribute(.externalStorage) var data: Data = Data()
    var createdAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), data: Data, createdAt: Date = .now) {
        self.uid = uid
        self.data = data
        self.createdAt = createdAt
    }
}

/// A note or an edit proposed from outside the app (Claude, through `wol` or the MCP tools). It is
/// never part of the study until accepted, and the accepted revision names it (`draftUID`). The
/// web app's `drafts` row, so the archive carries drafts both ways.
@Model
final class Draft {
    var uid: String = ""
    /// "new-note" (on `anchor`) or "note-edit" (of `noteUID`, written from `baseRevision`).
    var kind: String = "new-note"
    /// "pending", "accepted" or "dismissed".
    var status: String = "pending"
    var resource: String = StudyBible.id
    var book: String = ""
    var chapter: Int = 0
    var start: Int = 0
    var end: Int = 0
    var sourceHash: String = ""
    @Attribute(.allowsCloudEncryption) var quote: String = ""
    var startOffset: Int = 0
    var endOffset: Int = 0
    @Attribute(.allowsCloudEncryption) var contextBefore: String = ""
    @Attribute(.allowsCloudEncryption) var contextAfter: String = ""
    var endChapter: Int?
    var endVerse: Int?
    var endVerseOffset: Int?
    @Attribute(.allowsCloudEncryption) var tailQuote: String = ""
    @Attribute(.allowsCloudEncryption) var tailContextAfter: String = ""
    var tailSourceHashesJSON: String = "[]"
    var highlightUID: String?
    var noteUID: String?
    var baseRevision: String?
    @Attribute(.allowsCloudEncryption) var body: String = ""
    /// Suggested filing for a new note: a notebook that existed when it was proposed, and tag names
    /// (a JSON list; new tags are made only on accepting).
    var notebookUID: String?
    @Attribute(.allowsCloudEncryption) var tagsJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var author: String = "Claude"
    var modelName: String = ""
    @Attribute(.allowsCloudEncryption) var request: String = ""
    @Attribute(.allowsCloudEncryption) var sourcesJSON: String = "[]"
    var createdAt: Date = Date.now
    var decidedAt: Date?
    var resultNoteUID: String?
    var resultRevision: String?
    /// Accepted after the author changed its words.
    var edited: Bool = false

    init(uid: String, kind: String) {
        self.uid = uid
        self.kind = kind
    }

    var anchor: Anchor {
        get {
            Anchor(resource: resource, book: book, chapter: chapter, start: start, end: end, sourceHash: sourceHash,
                   quote: quote, startOffset: startOffset, endOffset: endOffset,
                   contextBefore: contextBefore, contextAfter: contextAfter,
                   endChapter: endChapter, endVerse: endVerse, endVerseOffset: endVerseOffset, tailQuote: tailQuote,
                   tailContextAfter: tailContextAfter, tailSourceHashes: Anchor.hashes(tailSourceHashesJSON))
        }
        set {
            resource = newValue.resource; book = newValue.book; chapter = newValue.chapter
            start = newValue.start; end = newValue.end; sourceHash = newValue.sourceHash
            quote = newValue.quote; startOffset = newValue.startOffset; endOffset = newValue.endOffset
            contextBefore = newValue.contextBefore; contextAfter = newValue.contextAfter
            endChapter = newValue.endChapter; endVerse = newValue.endVerse; endVerseOffset = newValue.endVerseOffset
            tailQuote = newValue.tailQuote; tailContextAfter = newValue.tailContextAfter
            tailSourceHashesJSON = newValue.hashesJSON
        }
    }

    var tags: [String] { (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? [] }
    var sources: [String] { (try? JSONDecoder().decode([String].self, from: Data(sourcesJSON.utf8))) ?? [] }
    var isNewNote: Bool { kind == "new-note" }
}

/// A topic study (server/studies.py): what was chosen from a Topic Guide, kept with a title, the
/// theme it began from, an introduction, and its items in order. Each item is a durable locator
/// and a snapshot of what was chosen, as JSON (`[{kind, locator, snapshot, added_at}]`), so the
/// study reads the same if the library changes. Removing one only tombstones it.
@Model
final class TopicStudy {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var title: String = ""
    @Attribute(.allowsCloudEncryption) var query: String = ""
    @Attribute(.allowsCloudEncryption) var introduction: String = ""
    @Attribute(.allowsCloudEncryption) var itemsJSON: String = "[]"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date?
    // MARK: w1-doctrine
    /// What he writes last at the top of the study, above the introduction (TopicStudies+Outline.swift).
    @Attribute(.allowsCloudEncryption) var summary: String = ""
    // MARK: end w1-doctrine

    init(uid: String = UUID().uuidString.lowercased(), title: String, query: String) {
        self.uid = uid
        self.title = title
        self.query = query
    }
}

/// A colour and style saved under your own name, in a palette (the web app's My palettes). Marks
/// keep a snapshot of its name and palette, so editing or removing it changes no mark.
@Model
final class StylePreset {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var name: String = ""
    @Attribute(.allowsCloudEncryption) var palette: String = "My styles"
    var color: String = "gold"
    var style: String = "fill"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), name: String, palette: String, color: String, style: String) {
        self.uid = uid
        self.name = name
        self.palette = palette
        self.color = color
        self.style = style
    }
}

/// One highlight change, kept so it can be undone even after a restart (the web app's
/// highlight_actions): the marks before and after, and which notes pointed at them.
@Model
final class HighlightAction {
    #Index<HighlightAction>([\.undoneAt, \.createdAt])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = UUID().uuidString.lowercased()
    @Attribute(.allowsCloudEncryption) var beforeJSON: String = "[]"
    @Attribute(.allowsCloudEncryption) var afterJSON: String = "[]"
    var linksJSON: String = "[]"
    var createdAt: Date = Date.now
    var undoneAt: Date?

    init(before: String, after: String, links: String) {
        beforeJSON = before
        afterJSON = after
        linksJSON = links
    }
}

/// A saved filter: a named view of the notes list, kept as the web app's filter definition (JSON
/// with sorted keys), so it means the same in both apps. Removing one deletes it (it holds nothing).
@Model
final class SavedFilter {
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var name: String = ""
    @Attribute(.allowsCloudEncryption) var definition: String = "{}"
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now

    init(uid: String = UUID().uuidString.lowercased(), name: String, definition: String) {
        self.uid = uid
        self.name = name
        self.definition = definition
    }

    var filter: NoteFilter {
        NoteFilter(definition: (try? JSONSerialization.jsonObject(with: Data(definition.utf8)) as? [String: Any]) ?? [:])
    }
}

/// Append-only history of changes (as the task tracker's ActivityEvent), with the device that made them.
@Model
final class HistoryEvent {
    #Index<HistoryEvent>([\.kind], [\.itemUID])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = UUID().uuidString.lowercased()
    var kind: String = ""
    var itemUID: String = ""
    @Attribute(.allowsCloudEncryption) var detail: String = ""
    var device: String = ""
    var at: Date = Date.now

    init(kind: String, itemUID: String, detail: String = "", device: String = "") {
        self.kind = kind
        self.itemUID = itemUID
        self.detail = detail
        self.device = device
    }
}

/// Where you are in a book (Reading.swift): the page and paragraph last read, so the book opens
/// there again on every device. One per book, `uid` its resource ("book:institutes"); two made
/// on two devices before they synced are one again at the next read (the newest kept).
@Model
final class ReadingPlace {
    #Index<ReadingPlace>([\.uid])
    @Attribute(hashModifier: "app-2x-speed-indexes") var uid: String = ""
    /// The page (Reading.PageID's key and number) and the paragraph at the top.
    var key: String = ""
    var number: Int = 0
    var paragraph: Int = 1
    /// The page's title, for the lists of books being read.
    @Attribute(.allowsCloudEncryption) var title: String = ""
    var openedAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// When he last marked the book Finished (the Library's Finished, `finishBook`), on any copy.
    /// Never cleared: opening it again sets `reopenedAt` instead, so two devices' copies merge by
    /// the latest of each (`StudyActions.isFinished`), and a scroll saved on one never undoes the
    /// other's Finished.
    var finishedAt: Date? = nil
    /// When he took it back up after marking it Finished (on any copy); nil if he never has.
    var reopenedAt: Date? = nil

    init(uid: String, key: String, number: Int, paragraph: Int, title: String) {
        self.uid = uid
        self.key = key
        self.number = number
        self.paragraph = paragraph
        self.title = title
    }
}

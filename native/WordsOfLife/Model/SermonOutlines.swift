import CryptoKit
import Foundation
import SwiftData

// The church's outline, kept with the sermon (the newcomer walkthrough's idea 32; docs/native-plan.md,
// the sermon extras decision). A newcomer had the bulletin's outline as a PDF or a photo, or as
// words to paste, and nowhere to keep it beside the page he was writing (frictions F35, F45).
//
// - **Its own record** (`SermonAttachment`), synced, one per file or pasted outline, in the
//   sermon's order: a sermon can hold the outline and a handout. A file is kept as it came (a PDF,
//   or a picture: PNG, JPEG, HEIC, GIF, TIFF), its bytes in external storage as drawings' are (the
//   store's hidden `.Study_SUPPORT` folder on a device; a CloudKit asset in iCloud), never in the
//   record itself, and at most 10 MB. A text file, or words pasted, is just text (encrypted, as
//   notes' words are). What a file is, is read from its first bytes, not its name.
// - **Shown beside the text** as the handwriting reader is (lane D, decision 54): the column
//   beside the text holds `outline:<uid>`, so it follows the same room rules on the Mac and the
//   iPad, and while the drawing box is open beside the chapter on the iPad, the outline is in the
//   chapter's column next to the page being written. Closing it brings back the columns that were there.
// - **Never deleted for good**: taking one off tombstones it (`removedAt`), restorable from the
//   sermon's page. The same file attached again is the same record.
// - The archive's `sermon_study` carries them (`outlines`, a file's bytes as base64), so a backup
//   keeps the church's file too; `wol my-sermons` / MCP `my_sermons` list them (pasted words in full).

/// The church's outline (or a handout) kept with a sermon: a file as it came, or words pasted.
@Model
final class SermonAttachment {
    var uid: String = ""
    var sermonUID: String = ""
    /// "file" (a PDF or a picture, its bytes in `data`) or "text" (pasted, or a text file's words, in `text`).
    var kind: String = "text"
    @Attribute(.allowsCloudEncryption) var name: String = ""
    /// What the file is (a UTType identifier: com.adobe.pdf, public.png…); public.plain-text for text.
    var contentType: String = ""
    @Attribute(.externalStorage) var data: Data = Data()
    @Attribute(.allowsCloudEncryption) var text: String = ""
    var byteCount: Int = 0
    var sha256: String = ""
    /// Its place among the sermon's outlines.
    var position: Double = 0
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var removedAt: Date?

    init(uid: String = UUID().uuidString.lowercased(), sermonUID: String, kind: String, name: String, contentType: String) {
        self.uid = uid
        self.sermonUID = sermonUID
        self.kind = kind
        self.name = name
        self.contentType = contentType
    }

    var isFile: Bool { kind == "file" }
    var isPDF: Bool { contentType == SermonOutlines.pdf }
    var isPicture: Bool { isFile && !isPDF }

    /// "PDF · 340 KB", "Picture · 2.1 MB", "Pasted text · 42 lines".
    var about: String {
        if !isFile {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: true).count
            return (name == SermonOutlines.pastedName ? "Pasted" : "Text") + " · \(lines) line\(lines == 1 ? "" : "s")"
        }
        return (isPDF ? "PDF" : "Picture") + " · " + ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
    }
}

enum SermonOutlines {
    static let pdf = "com.adobe.pdf", plainText = "public.plain-text"
    static let mostBytes = 10_000_000, mostCharacters = 100_000, mostPerSermon = 20, nameLimit = 120
    static let pastedName = "Pasted outline"

    /// What a file is, from its first bytes (a name can say anything): a PDF or a picture this app
    /// can show, or nil.
    static func fileType(_ data: Data) -> String? {
        let b = [UInt8](data.prefix(16))
        func starts(_ bytes: [UInt8], at offset: Int = 0) -> Bool { b.count >= offset + bytes.count && Array(b[offset..<offset + bytes.count]) == bytes }
        if starts(Array("%PDF".utf8)) { return pdf }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "public.png" }
        if starts([0xFF, 0xD8, 0xFF]) { return "public.jpeg" }
        if starts(Array("GIF8".utf8)) { return "com.compuserve.gif" }
        if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return "public.tiff" }
        if starts(Array("ftyp".utf8), at: 4), b.count >= 12 {
            let brand = String(decoding: b[8..<12], as: UTF8.self)
            if ["heic", "heix", "hevc", "heim", "heis", "hevm", "hevs"].contains(brand) { return "public.heic" }
            if ["mif1", "msf1"].contains(brand) { return "public.heif" }
        }
        return nil
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// A name as kept: spaces run together, at most 120 characters, else `fallback`.
    static func cleanName(_ name: String, fallback: String) -> String {
        let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return clean.isEmpty ? fallback : String(clean.prefix(nameLimit))
    }

    // MARK: The archive (`sermon_study`'s `outlines`)

    @MainActor
    static func exportRows(_ outlines: [SermonAttachment]) -> [[String: Any]] {
        outlines.sorted { ($0.sermonUID, $0.position, $0.createdAt, $0.uid) < ($1.sermonUID, $1.position, $1.createdAt, $1.uid) }.map {
            ["id": $0.uid, "sermon_id": $0.sermonUID, "kind": $0.kind, "name": $0.name, "content_type": $0.contentType,
             "text": $0.text, "data": $0.isFile ? $0.data.base64EncodedString() : "", "byte_count": $0.byteCount, "sha256": $0.sha256,
             "position": $0.position, "created_at": StudyExport.iso($0.createdAt), "updated_at": StudyExport.iso($0.updatedAt),
             "removed_at": StudyExport.iso($0.removedAt)] as [String: Any]
        }
    }

    /// Outlines by ID that aren't here; a file whose bytes don't match its checksum (or aren't a
    /// PDF or picture) is left out rather than kept damaged.
    @MainActor
    static func importRows(_ section: [String: Any], context: ModelContext) throws -> Int {
        var have = Set(try context.fetch(FetchDescriptor<SermonAttachment>()).map(\.uid))
        var added = 0
        for r in section["outlines"] as? [[String: Any]] ?? [] {
            guard let uid = r["id"] as? String, !uid.isEmpty, !have.contains(uid), let sermon = r["sermon_id"] as? String,
                  let kind = r["kind"] as? String, ["file", "text"].contains(kind) else { continue }
            let a = SermonAttachment(uid: uid, sermonUID: sermon, kind: kind, name: cleanName(r["name"] as? String ?? "", fallback: pastedName),
                                     contentType: r["content_type"] as? String ?? plainText)
            if kind == "file" {
                guard let base64 = r["data"] as? String, let data = Data(base64Encoded: base64), let type = fileType(data),
                      (r["sha256"] as? String).map({ $0 == sha256(data) }) ?? true else { continue }
                a.data = data
                a.contentType = type
                a.byteCount = data.count
                a.sha256 = sha256(data)
            } else {
                a.text = String((r["text"] as? String ?? "").prefix(mostCharacters))
                a.contentType = plainText
                a.byteCount = a.text.utf8.count
                a.sha256 = sha256(Data(a.text.utf8))
            }
            a.position = (r["position"] as? NSNumber)?.doubleValue ?? 0
            a.createdAt = WebImport.date(r["created_at"]) ?? .now
            a.updatedAt = WebImport.date(r["updated_at"]) ?? a.createdAt
            a.removedAt = WebImport.date(r["removed_at"])
            context.insert(a)
            have.insert(uid)
            added += 1
        }
        return added
    }
}

/// The column beside the text showing an outline: `outline:<uid>` (as `handwriting:` for lane D's reader).
enum OutlineColumn {
    static let prefix = "outline:"
    static func id(_ uid: String) -> String { prefix + uid }
    static func parse(_ column: String) -> String? {
        guard column.hasPrefix(prefix) else { return nil }
        let uid = String(column.dropFirst(prefix.count))
        return uid.isEmpty ? nil : uid
    }
    /// A column of his own (an outline or his handwriting) rather than a commentary or a book.
    static func isPersonal(_ column: String) -> Bool { column.hasPrefix(prefix) || column.hasPrefix(HandwritingColumn.prefix) }
}

extension StudyActions {
    // MARK: Outlines kept with a sermon (idea 32)

    func outline(_ uid: String) -> SermonAttachment? { fetch(SermonAttachment.self, #Predicate { $0.uid == uid }).first }

    /// A sermon's outlines in order (or those taken off).
    func outlines(of sermon: SermonSession, removed: Bool = false) -> [SermonAttachment] {
        let uid = sermon.uid
        return fetch(SermonAttachment.self, #Predicate { $0.sermonUID == uid })
            .filter { ($0.removedAt != nil) == removed }
            .sorted { ($0.position, $0.createdAt, $0.uid) < ($1.position, $1.createdAt, $1.uid) }
    }

    private func roomForOutline(in sermon: SermonSession) throws {
        guard sermon.deletedAt == nil else { throw Problem.message("That sermon is in Trash. Restore it first.") }
        guard outlines(of: sermon).count < SermonOutlines.mostPerSermon else {
            throw Problem.message("A sermon keeps up to \(SermonOutlines.mostPerSermon) outlines and handouts")
        }
    }

    /// Keeps a file with the sermon, as it came: a PDF or a picture (≤ 10 MB), or a text file's
    /// words. The same file kept already (or taken off) is that one again.
    @discardableResult
    func attachOutline(to sermon: SermonSession, file data: Data, name: String) throws -> SermonAttachment {
        try requireHistoryNow()

        if SermonOutlines.fileType(data) == nil {
            // A text file: its words, kept as text.
            guard data.count <= SermonOutlines.mostCharacters * 4, let words = String(data: data, encoding: .utf8),
                  !words.contains("\u{0}") else {
                throw Problem.message("Words of Life keeps PDFs, pictures and text. Save the outline as a PDF, or paste its words.")
            }
            let stem = (name as NSString).deletingPathExtension
            return try attachOutline(to: sermon, text: words, name: stem.isEmpty ? name : stem)
        }
        guard data.count <= SermonOutlines.mostBytes else {
            throw Problem.message("That file is \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)); keep outlines to 10 MB")
        }
        let digest = SermonOutlines.sha256(data)
        let mine = fetch(SermonAttachment.self).filter { $0.sermonUID == sermon.uid && $0.sha256 == digest && $0.isFile }
        if let same = mine.first(where: { $0.removedAt == nil }) { return same }
        try roomForOutline(in: sermon)
        if let removed = mine.first {
            removed.removedAt = nil
            removed.position = SermonRecord.place(at: nil, among: outlines(of: sermon), \.position)
            removed.updatedAt = .now
            log("outline-restored", removed.uid, removed.name)
            try context.save()
            return removed
        }
        let a = SermonAttachment(sermonUID: sermon.uid, kind: "file", name: SermonOutlines.cleanName(name, fallback: "Outline"),
                                 contentType: SermonOutlines.fileType(data) ?? SermonOutlines.pdf)
        a.data = data
        a.byteCount = data.count
        a.sha256 = digest
        a.position = SermonRecord.place(at: nil, among: outlines(of: sermon), \.position)
        context.insert(a)
        sermon.updatedAt = .now
        log("outline-attached", a.uid, "\(sermon.displayTitle) · \(a.name)")
        try context.save()
        return a
    }

    /// Keeps pasted (or typed) words with the sermon as its outline: just text.
    @discardableResult
    func attachOutline(to sermon: SermonSession, text: String, name: String = "") throws -> SermonAttachment {
        try requireHistoryNow()

        let words = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw Problem.message("Paste the outline's words first") }
        guard words.count <= SermonOutlines.mostCharacters else { throw Problem.message("Keep a pasted outline to \(SermonOutlines.mostCharacters) characters") }
        let digest = SermonOutlines.sha256(Data(words.utf8))
        if let same = outlines(of: sermon).first(where: { !$0.isFile && $0.sha256 == digest }) { return same }
        try roomForOutline(in: sermon)
        let a = SermonAttachment(sermonUID: sermon.uid, kind: "text", name: SermonOutlines.cleanName(name, fallback: SermonOutlines.pastedName),
                                 contentType: SermonOutlines.plainText)
        a.text = words
        a.byteCount = words.utf8.count
        a.sha256 = digest
        a.position = SermonRecord.place(at: nil, among: outlines(of: sermon), \.position)
        context.insert(a)
        sermon.updatedAt = .now
        log("outline-attached", a.uid, "\(sermon.displayTitle) · \(a.name)")
        try context.save()
        return a
    }

    func rename(_ outline: SermonAttachment, to value: String) throws {
        try requireHistoryNow()

        let name = SermonOutlines.cleanName(value, fallback: "")
        guard !name.isEmpty else { throw Problem.message("Give the outline a name") }
        outline.name = name
        outline.updatedAt = .now
        sermon(outline.sermonUID)?.updatedAt = .now
        log("outline-renamed", outline.uid, name)
        try context.save()
    }

    /// Takes an outline off the sermon (restorable), or puts it back.
    func remove(_ outline: SermonAttachment, restore: Bool = false) throws {
        try requireHistoryNow()

        if restore, let s = sermon(outline.sermonUID) { try roomForOutline(in: s) }
        outline.removedAt = restore ? nil : .now
        outline.updatedAt = .now
        sermon(outline.sermonUID)?.updatedAt = .now
        log(restore ? "outline-restored" : "outline-removed", outline.uid, outline.name)
        try context.save()
    }
}

extension AppModel {
    /// An outline in the column beside the text (on the iPad, beside or below the chapter, next to
    /// the drawing box). The columns that were there come back when it closes.
    func showOutline(_ uid: String) {
        if Self.columnsAreTabs {
            showPersonalTab(OutlineColumn.id(uid), kind: { OutlineColumn.parse($0) != nil })
            return
        }
        if !besideColumns.contains(where: OutlineColumn.isPersonal) {
            defaults.set(besideColumns, forKey: "besideBeforeHandwriting")
            defaults.set(besideOpen, forKey: "besideOpenBeforeHandwriting")
        }
        besideColumns = [OutlineColumn.id(uid)]
        besideOpen = true
    }

    func closeOutline() {
        if Self.columnsAreTabs {
            for id in columnTabIDs where OutlineColumn.parse(id) != nil { closeColumnTab(id) }
            return
        }
        let before = (defaults.stringArray(forKey: "besideBeforeHandwriting") ?? []).filter { !OutlineColumn.isPersonal($0) }
        // Its tab goes; the columns before it come back to the front (the other tabs stay open).
        besideTabs.close(where: { OutlineColumn.parse($0) != nil })
        besideColumns = before.isEmpty ? [defaults.string(forKey: "nativeCommentary") ?? "matthew-henry"] : before
        besideOpen = defaults.object(forKey: "besideOpenBeforeHandwriting") as? Bool ?? false
        defaults.removeObject(forKey: "besideBeforeHandwriting")
        defaults.removeObject(forKey: "besideOpenBeforeHandwriting")
    }

    /// The outline beside the text now, if any.
    var outlineBeside: String? {
        if Self.columnsAreTabs { return columnTabIDs.lazy.compactMap(OutlineColumn.parse).first }
        guard besideOpen else { return nil }
        return besideColumns.lazy.compactMap(OutlineColumn.parse).first
    }

    /// Keeps a file the person chose with the sermon, and shows it beside the text.
    @discardableResult
    func attachOutlineFile(_ url: URL, to sermon: SermonSession) -> SermonAttachment? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= SermonOutlines.mostBytes else {
                problem = "That file is \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)); keep outlines to 10 MB"
                return nil
            }
            let data = try Data(contentsOf: url)
            var made: SermonAttachment?
            if save({ made = try actions.attachOutline(to: sermon, file: data, name: url.deletingPathExtension().lastPathComponent) }), let made {
                message = "Kept “\(made.name)” with “\(sermon.displayTitle)”"
                showOutline(made.uid)
            }
            return made
        } catch {
            report(error)
            return nil
        }
    }

    /// Keeps pasted words with the sermon as its outline, and shows them beside the text.
    @discardableResult
    func attachOutlineText(_ text: String, name: String, to sermon: SermonSession) -> SermonAttachment? {
        var made: SermonAttachment?
        if save({ made = try actions.attachOutline(to: sermon, text: text, name: name) }), let made {
            message = "Kept “\(made.name)” with “\(sermon.displayTitle)”"
            showOutline(made.uid)
        }
        return made
    }
}

/// Claude's op for a sermon's outlines (docs/claude-ops.md): `outline` keeps pasted words
/// (`text`) or a file on this Mac (`file`: a PDF, picture or text file, ≤ 10 MB) with a sermon,
/// `rename`s one, takes it off (`remove`, restorable) or puts it back (`restore`).
extension ClaudeOps {
    func outlineStep(_ op: [String: Any], plan: Plan, step: StepMaker, skip: (String) -> Step,
                     did: @escaping (String, [String: String]) -> Outcome) throws -> Step {
        func text(_ key: String) -> String? {
            guard let value = op[key], !(value is NSNull) else { return nil }
            let t = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let ref = text("outline") {
            let all = actions.fetch(SermonAttachment.self)
            let found = try byID(all, ref, uid: \.uid, what: "outline")
            if op["remove"] as? Bool == true {
                if found.removedAt != nil { return skip("“\(found.name)” is taken off already") }
                return step("Take “\(found.name)” off its sermon") {
                    try actions.remove(found)
                    return did("Took “\(found.name)” off (restorable)", ["outline": found.uid])
                }
            }
            if op["restore"] as? Bool == true {
                if found.removedAt == nil { return skip("“\(found.name)” isn’t taken off") }
                return step("Put “\(found.name)” back") {
                    try actions.remove(found, restore: true)
                    return did("Put “\(found.name)” back with its sermon", ["outline": found.uid])
                }
            }
            guard let rename = text("rename") else { throw Problem.message("“outline” with “rename”, “remove” or “restore”") }
            if rename == found.name { return skip("It’s called “\(rename)” already") }
            return step("Rename “\(found.name)” to “\(rename)”") {
                try actions.rename(found, to: rename)
                return did("Renamed the outline to “\(rename)”", ["outline": found.uid])
            }
        }
        let ref = try requiredSermon(op)
        try checkSermon(ref, plan: plan)
        let name = text("name") ?? ""
        if let path = text("file") {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            guard size >= 0 else { throw Problem.message("No file at “\(path)”") }
            guard size <= SermonOutlines.mostBytes else { throw Problem.message("“\(url.lastPathComponent)” is over 10 MB") }
            let data = try Data(contentsOf: url)
            if SermonOutlines.fileType(data) == nil, String(data: data, encoding: .utf8) == nil {
                throw Problem.message("“\(url.lastPathComponent)” isn’t a PDF, a picture or text")
            }
            if let s = try? sermon(ref, plan: plan), SermonOutlines.fileType(data) != nil,
               actions.outlines(of: s).contains(where: { $0.sha256 == SermonOutlines.sha256(data) }) {
                return skip("“\(url.lastPathComponent)” is kept with “\(s.displayTitle)” already")
            }
            return step("Keep “\(url.lastPathComponent)” with the sermon \(ref)") {
                let s = try sermon(ref, plan: plan)
                let a = try actions.attachOutline(to: s, file: data, name: name.isEmpty ? url.deletingPathExtension().lastPathComponent : name)
                return did("Kept “\(a.name)” with “\(s.displayTitle)” (\(a.about))", ["sermon": s.uid, "outline": a.uid])
            }
        }
        guard let words = op["text"] as? String, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem.message("Give the outline’s words (“text”) or a file on this Mac (“file”)")
        }
        guard words.count <= SermonOutlines.mostCharacters else { throw Problem.message("Keep a pasted outline to \(SermonOutlines.mostCharacters) characters") }
        return step("Keep a pasted outline with the sermon \(ref)") {
            let s = try sermon(ref, plan: plan)
            let a = try actions.attachOutline(to: s, text: words, name: name)
            return did("Kept “\(a.name)” with “\(s.displayTitle)” (\(a.about))", ["sermon": s.uid, "outline": a.uid])
        }
    }

    private func requiredSermon(_ op: [String: Any]) throws -> String {
        guard let value = op["sermon"], !(value is NSNull), case let t = "\(value)".trimmingCharacters(in: .whitespaces), !t.isEmpty else {
            throw Problem.message("Give the sermon (its ID or title: “sermon”)")
        }
        return t
    }
}

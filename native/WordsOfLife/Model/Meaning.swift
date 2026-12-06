import Accelerate
import Foundation

/// Search by meaning over your notes and the Bible (server/meaning.py; the web app's 0.19), with
/// the same local model: Ollama on the Mac, the model in the app on iPhone and iPad (and on the Mac
/// when Ollama isn't running; EmbeddingModel). Nothing leaves the device. The Bible's verse vectors
/// are the web app's, read only from `meaning.sqlite3` (256 leading numbers, built once by
/// `python3 -m server.meaning --verses`; ReferenceSync brings it to iPhone and iPad); this study's
/// notes get their own vectors on each device, made as they change and kept in `NoteMeaning.json`
/// beside the store, since its notes aren't the web app's.
final class Meaning {
    /// Below this a match shares little more than the subject of the Bible with the query (src/Meaning.tsx).
    static let close: Float = 0.3
    static let verseDimensions = 256

    /// Whether search by meaning runs here: on the Mac always (Ollama, else the model in the app; the
    /// results say why not if neither), on iPhone and iPad as soon as the embedding model has arrived
    /// (notes can already be searched on-device; Bible verses, books, and sermons join once
    /// `meaning.sqlite3` arrives through ReferenceSync).
    static var available: Bool {
        #if os(macOS) && !PUBLIC_EDITION
        true
        #else
        EmbeddingModel.isAvailable
        #endif
    }

    /// Whether the precomputed vector index (`meaning.sqlite3`) is present on this device.
    static var hasVectors: Bool {
        FileManager.default.fileExists(atPath: ReferenceData.folder.appending(path: "meaning.sqlite3").path)
    }

    /// Where the results came from, for the note under them.
    static var madeWhere: String {
        #if os(macOS)
        "Found by \(VaultData.model) on this Mac (Ollama, or the same model in the app); nothing leaves it."
        #else
        "Found by \(VaultData.model) on this \(Device.name), the model the Mac uses; nothing leaves it."
        #endif
    }

    struct Found {
        var notes: [(uid: String, score: Float)] = []
        var verses: [(book: String, chapter: Int, verse: Int, score: Float)] = []
        var sections: [(book: String, ord: Int, score: Float)] = []
        var versesIndexed = 0
        var sectionsIndexed = 0
    }

    struct VectorMatrix {
        let stamp: String
        let idents: [String]
        let dims: Int
        let flat: ContiguousArray<Float>
        var count: Int { idents.count }
    }

    private let file: URL
    private let notesFile: URL
    private var verseCache: VectorMatrix?
    private var noteVectors: [String: (revision: String, vector: [Float])]?
    /// Its caches are read and filled from more than one task at once (rank and search run off the
    /// main thread): the Topic Guide's ranking crashed with a corrupted cache (2026-10-20).
    private let cacheLock = NSRecursiveLock()

    func clearCache() {
        cacheLock.withLock {
            verseCache = nil
            libraryCache = [:]
            queryCache = []
            noteVectors = nil
        }
    }

    /// Ollama on the Mac, or a stand-in in tests.
    private let embedder: ([String]) async throws -> [[Float]]

    init(folder: URL = ReferenceData.folder, store: URL = Store.folder,
         embed: @escaping ([String]) async throws -> [[Float]] = Meaning.embed) {
        file = folder.appending(path: "meaning.sqlite3")
        notesFile = store.appending(path: "NoteMeaning.json")
        embedder = embed
    }

    /// What a note's vector is made from (server/meaning.py `note_text`): its words without
    /// drawings or markup, and the words it's on.
    static func noteText(body: String, reference: String, quote: String) -> String {
        var text = body.replacing(#/!\[[^\]]*\]\(drawing:[^)]+\)/#, with: " ")
        text = text.replacing(#/[*=_`>#]+/#, with: "")
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String("\(words)\n(\(reference): \(quote))".prefix(2000))
    }

    /// Unit vectors for the texts, full length: from Ollama on the Mac (or the same model in the app
    /// when Ollama isn't running), and on iPhone and iPad from the model in the app (EmbeddingModel).
    static func embed(_ texts: [String]) async throws -> [[Float]] {
        #if os(macOS) && !PUBLIC_EDITION
        do {
            return try await ollama(texts)
        } catch let error as VaultData.MeaningError {
            guard EmbeddingModel.isAvailable else { throw error }
            return try await EmbeddingModel.embed(texts)
        }
        #else
        return try await EmbeddingModel.embed(texts)
        #endif
    }

    /// Unit vectors for the texts from Ollama on this Mac, full length.
    static func ollama(_ texts: [String]) async throws -> [[Float]] {
        var request = URLRequest(url: VaultData.ollama.appending(path: "api/embed"), timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": VaultData.model, "input": texts, "truncate": true, "keep_alive": "60s"])
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw VaultData.MeaningError.unavailable("Ollama isn’t running on this Mac (open the Ollama app)")
        }
        if (response as? HTTPURLResponse)?.statusCode == 404 {
            throw VaultData.MeaningError.unavailable("The \(VaultData.model) model isn’t installed in Ollama (ollama pull \(VaultData.model))")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vectors = object["embeddings"] as? [[Double]], vectors.count == texts.count else {
            throw VaultData.MeaningError.unavailable("Ollama didn’t answer with vectors")
        }
        return vectors.map { VaultData.unit($0.map(Float.init), dimensions: $0.count) }
    }

    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        var result: Float = 0
        vDSP_dotpr(a, 1, b, 1, &result, vDSP_Length(a.count))
        return result
    }

    /// Matrix-vector dot products via vDSP_mmul on a flat contiguous row-major buffer (`rows × dims`).
    static func scores(matrix: ContiguousArray<Float>, rows: Int, dims: Int, query: [Float]) -> [Float] {
        guard rows > 0, dims > 0, query.count == dims, matrix.count == rows * dims else {
            return Array(repeating: 0, count: rows)
        }
        var out = [Float](repeating: 0, count: rows)
        matrix.withUnsafeBufferPointer { mPtr in
            query.withUnsafeBufferPointer { qPtr in
                out.withUnsafeMutableBufferPointer { oPtr in
                    guard let m = mPtr.baseAddress, let q = qPtr.baseAddress, let o = oPtr.baseAddress else { return }
                    vDSP_mmul(m, 1, q, 1, o, 1, vDSP_Length(rows), 1, vDSP_Length(dims))
                }
            }
        }
        return out
    }

    static func topK(_ idents: [String], scores: [Float], limit: Int) -> [(score: Float, ident: String)] {
        guard limit > 0, !idents.isEmpty else { return [] }
        var top: [(score: Float, ident: String)] = []
        top.reserveCapacity(min(limit, idents.count) + 1)
        for i in 0..<min(idents.count, scores.count) {
            let s = scores[i]
            if top.count < limit || s > top[top.count - 1].score {
                var pos = top.count
                while pos > 0 && s > top[pos - 1].score { pos -= 1 }
                top.insert((score: s, ident: idents[i]), at: pos)
                if top.count > limit { top.removeLast() }
            }
        }
        return top
    }

    /// Notes and (when indexed) verses and classic book sections closest in meaning to the query,
    /// closest first. `notes` are this study's live notes as (uid, revision, text); their vectors
    /// are made for those that changed since last time, and dropped for those gone.
    func search(_ query: String, notes: [(uid: String, revision: String, text: String)], limit: Int = 6, verses: Bool = true,
                sections: Bool = false,
                embed given: (([String]) async throws -> [[Float]])? = nil) async throws -> Found {
        let embed = given ?? embedder
        var known = loadNotes()
        let live = Set(notes.map(\.uid))
        let stale = notes.filter { known[$0.uid]?.revision != $0.revision }
        for start in stride(from: 0, to: stale.count, by: 16) {
            let batch = Array(stale[start..<min(stale.count, start + 16)])
            for (note, vector) in zip(batch, try await embed(batch.map(\.text))) { known[note.uid] = (note.revision, vector) }
        }
        let gone = known.keys.filter { !live.contains($0) }
        for uid in gone { known[uid] = nil }
        if !stale.isEmpty || !gone.isEmpty { saveNotes(known) }
        let q = try await queryVector(query, embed)
        var found = Found()
        found.notes = known.map { (uid: $0.key, score: Self.dot(q, $0.value.vector)) }.sorted { $0.score > $1.score }.prefix(limit).map { $0 }
        let matrix = verseVectors()
        found.versesIndexed = matrix.count
        if verses, matrix.count > 0 {
            let short = VaultData.unit(q, dimensions: Self.verseDimensions)
            let s = Self.scores(matrix: matrix.flat, rows: matrix.count, dims: matrix.dims, query: short)
            let top = Self.topK(matrix.idents, scores: s, limit: limit)
            found.verses = top.compactMap { item in
                let parts = item.ident.split(separator: "|")
                guard parts.count == 3, let c = Int(parts[1]), let v = Int(parts[2]) else { return nil }
                return (book: String(parts[0]), chapter: c, verse: v, score: item.score)
            }
        }
        if sections {
            let sectionMatrix = libraryVectors("section")
            found.sectionsIndexed = sectionMatrix.count
            if sectionMatrix.count > 0 {
                let short = VaultData.unit(q, dimensions: Self.verseDimensions)
                let s = Self.scores(matrix: sectionMatrix.flat, rows: sectionMatrix.count, dims: sectionMatrix.dims, query: short)
                let top = Self.topK(sectionMatrix.idents, scores: s, limit: limit)
                found.sections = top.compactMap { item in
                    let parts = item.ident.split(separator: "|")
                    guard parts.count == 2, let ord = Int(parts[1]) else { return nil }
                    return (book: String(parts[0]), ord: ord, score: item.score)
                }
            }
        }
        return found
    }

    static let queryCacheLimit = 8
    private var queryCache: [(text: String, vector: [Float])] = []

    /// The query's vector (with the instruction the model expects), kept in an 8-entry LRU cache
    /// so switching tabs, refining searches, or running Topic Guide / Search / Sermons reuses it.
    private func queryVector(_ query: String, _ embed: ([String]) async throws -> [[Float]]) async throws -> [Float] {
        let known: [Float]? = cacheLock.withLock {
            guard let idx = queryCache.firstIndex(where: { $0.text == query }) else { return nil }
            let hit = queryCache.remove(at: idx)
            queryCache.append(hit)
            return hit.vector
        }
        if let known { return known }
        let vector = try await embed([VaultData.instruction + query])[0]
        cacheLock.withLock {
            queryCache.removeAll { $0.text == query }
            queryCache.append((query, vector))
            if queryCache.count > Self.queryCacheLimit { queryCache.removeFirst(queryCache.count - Self.queryCacheLimit) }
        }
        return vector
    }

    /// {kind: [(score, ident)]} closest in meaning to the query, closest first (server/meaning.py
    /// `rank`): this study's notes (refreshed first), the Bible's verses, the open library's
    /// topics, articles and confession sections ("topic", "article", "creed") and Spurgeon's sermon
    /// passages ("sermon") where indexed.
    func rank(_ query: String, notes: [(uid: String, revision: String, text: String)], kinds: Set<String>, limit: Int = 200,
              embed given: (([String]) async throws -> [[Float]])? = nil) async throws -> [String: [(score: Float, ident: String)]] {
        let embed = given ?? embedder
        var out: [String: [(score: Float, ident: String)]] = [:]
        if kinds.contains("note") {
            let found = try await search(query, notes: notes, limit: limit, verses: false, embed: embed)
            out["note"] = found.notes.map { (score: $0.score, ident: $0.uid) }
        }
        let q = try await queryVector(query, embed)
        let short = VaultData.unit(q, dimensions: Self.verseDimensions)
        func top(_ matrix: VectorMatrix) -> [(score: Float, ident: String)] {
            let s = Self.scores(matrix: matrix.flat, rows: matrix.count, dims: matrix.dims, query: short)
            return Self.topK(matrix.idents, scores: s, limit: limit)
        }
        if kinds.contains("verse") {
            out["verse"] = top(verseVectors())
        }
        // The library's kinds, Spurgeon's passages, and (decision of the library-topics lane) the
        // classic books' sections and whole sermons.
        for kind in ["topic", "article", "creed", "sermon", "section", "sermondoc"] where kinds.contains(kind) {
            out[kind] = top(libraryVectors(kind))
        }
        return out
    }

    private var libraryCache: [String: VectorMatrix] = [:]

    /// How many things of a kind have vectors ("sermon": Spurgeon's passages, indexed opt-in by
    /// `python3 -m server.meaning --sermons`).
    func indexed(_ kind: String) -> Int {
        var count = 0
        KeptReaders.reader(for: file)?.query("SELECT COUNT(*) FROM vectors WHERE kind=?", [kind]) { count = $0.int(0) }
        return count
    }

    private func loadMatrix(db: SQLiteReader, kind: String, count: Int, stamp: String) -> VectorMatrix {
        var idents: [String] = []
        idents.reserveCapacity(count)
        var dims = 0
        var flat = ContiguousArray<Float>()
        db.query("SELECT ident, vec FROM vectors WHERE kind=?", [kind]) { r in
            let blob = r.blob(1)
            let floatsCount = blob.count / MemoryLayout<Float>.stride
            if dims == 0, floatsCount > 0 {
                dims = floatsCount
                flat.reserveCapacity(count * dims)
            }
            guard dims > 0 else { return }
            idents.append(r.text(0))
            if floatsCount == dims {
                blob.withUnsafeBytes { raw in
                    flat.append(contentsOf: raw.bindMemory(to: Float.self))
                }
            } else {
                flat.append(contentsOf: repeatElement(0, count: dims))
            }
        }
        return VectorMatrix(stamp: stamp, idents: idents, dims: dims, flat: flat)
    }

    /// The open library's vectors of one kind, kept while the file doesn't change.
    private func libraryVectors(_ kind: String) -> VectorMatrix {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let db = KeptReaders.reader(for: file) else { return VectorMatrix(stamp: "", idents: [], dims: 0, flat: []) }
        var count = 0
        db.query("SELECT COUNT(*) FROM vectors WHERE kind=?", [kind]) { count = $0.int(0) }
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let stamp = "\(count)|\(modified.timeIntervalSince1970)"
        if let cached = libraryCache[kind], cached.stamp == stamp { return cached }
        let loaded = loadMatrix(db: db, kind: kind, count: count, stamp: stamp)
        libraryCache[kind] = loaded
        return loaded
    }

    /// The Bible's verse vectors ("Romans|8|28"), kept while the file doesn't change.
    private func verseVectors() -> VectorMatrix {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let db = KeptReaders.reader(for: file) else { return VectorMatrix(stamp: "", idents: [], dims: 0, flat: []) }
        var count = 0
        db.query("SELECT COUNT(*) FROM vectors WHERE kind='verse'") { count = $0.int(0) }
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let stamp = "\(count)|\(modified.timeIntervalSince1970)"
        if let verseCache, verseCache.stamp == stamp { return verseCache }
        let loaded = loadMatrix(db: db, kind: "verse", count: count, stamp: stamp)
        verseCache = loaded
        return loaded
    }

    private func loadNotes() -> [String: (revision: String, vector: [Float])] {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let noteVectors { return noteVectors }
        var found: [String: (String, [Float])] = [:]
        if let data = try? Data(contentsOf: notesFile),
           let rows = try? JSONSerialization.jsonObject(with: data) as? [String: [String: String]] {
            for (uid, row) in rows {
                guard let revision = row["revision"], let packed = row["vector"].flatMap({ Data(base64Encoded: $0) }) else { continue }
                found[uid] = (revision, packed.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) })
            }
        }
        noteVectors = found
        return found
    }

    private func saveNotes(_ notes: [String: (revision: String, vector: [Float])]) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        noteVectors = notes
        let rows = notes.mapValues { n in ["revision": n.revision, "vector": n.vector.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()] }
        try? FileManager.default.createDirectory(at: notesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: rows) { try? data.write(to: notesFile, options: .atomic) }
    }
}

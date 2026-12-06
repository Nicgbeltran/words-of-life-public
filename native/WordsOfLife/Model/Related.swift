import Foundation

/// Related notes, as the web app's src/related.ts: your other notes that share a note's themes,
/// anywhere in the Bible and from any year, by the words they share (TF-IDF with smoothed IDF,
/// cosine similarity). Local; nothing leaves the device.
enum Related {
    static let stop: Set<String> = Set(("a about above after again against all also am an and any are as at be because been before being below "
        + "between both but by can could did do does doing down during each even ever every few for from further had has have having he "
        + "her here hers him his how i if in into is it its itself just let like may me might more most much must my no nor not now of "
        + "off on once one only or other our ours out over own same say says said shall she should so some such than that the their them "
        + "then there these they this those through thus to too under until up upon us very was we were what when where which while who "
        + "whom why will with would yet you your yours ye thee thou thy thine unto hath doth also verse verses passage chapter really "
        + "thing things way something see seems seem think make made get got go goes going come came done well still yes").split(separator: " ").map(String.init))

    /// The words that can carry a theme: lower case, no markup or drawings, light stemming.
    static func terms(_ text: String) -> [String] {
        var clean = text.replacing(#/!\[[^\]]*\]\(drawing:[^)]+\)/#, with: " ")
        clean = clean.replacing(#/[*=_#>`~\[\]()]/#, with: " ").lowercased().replacing(#/[’']s\b/#, with: "")
        return clean.split { !$0.isLetter }.map(String.init).filter { $0.count > 2 && !stop.contains($0) }.map { w in
            if w.count > 4 && w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
            if w.count > 3 && w.hasSuffix("s") && !(w.hasSuffix("ss") || w.hasSuffix("us") || w.hasSuffix("is") || w.hasSuffix("as")) {
                return String(w.dropLast())
            }
            return w
        }
    }

    struct Index {
        var idf: [String: Double] = [:]
        var vectors: [String: [String: Double]] = [:]
        var notes: [(uid: String, resource: String, book: String, chapter: Int, start: Int, end: Int)] = []
    }

    static func counts(body: String, quote: String) -> [String: Double] {
        var tf: [String: Double] = [:]
        for t in terms(body) { tf[t, default: 0] += 1 }
        for t in terms(quote) { tf[t, default: 0] += 0.5 }
        return tf
    }

    static func weigh(_ tf: [String: Double], _ idf: [String: Double]) -> [String: Double] {
        var v: [String: Double] = [:]
        for (t, n) in tf { let w = (1 + log(n)) * (idf[t] ?? 0); if w > 0 { v[t] = w } }
        let norm = sqrt(v.values.reduce(0) { $0 + $1 * $1 })
        return norm > 0 ? v.mapValues { $0 / norm } : v
    }

    typealias Item = (uid: String, resource: String, book: String, chapter: Int, start: Int, end: Int, body: String, quote: String)

    /// The last index and what it was made from. A save that changes no note's words (a highlight,
    /// a bookmark, a stroke) moved the study's revision and had every note tokenized again
    /// (lane speed-audit); the same items give the same index, compared field by field.
    nonisolated(unsafe) private static var kept: (items: [Item], index: Index)?
    private static let lock = NSLock()

    private static func same(_ a: [Item], _ b: [Item]) -> Bool {
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) where x.uid != y.uid || x.resource != y.resource || x.book != y.book || x.chapter != y.chapter
            || x.start != y.start || x.end != y.end || x.body != y.body || x.quote != y.quote { return false }
        return true
    }

    /// `items`: each live note's id, place (its resource too: the Bible, a book's page or a
    /// sermon's own page), current text and quoted words. The index kept from the last call is
    /// given back when the items are the same.
    static func index(_ items: [Item]) -> Index {
        lock.lock()
        if let kept, same(kept.items, items) { lock.unlock(); return kept.index }
        lock.unlock()
        let made = build(items)
        lock.lock(); kept = (items, made); lock.unlock()
        return made
    }

    static func build(_ items: [Item]) -> Index {
        ReaderWork.count("relatedIndexBuilds")
        let tfs = items.map { counts(body: $0.body, quote: $0.quote) }
        var df: [String: Int] = [:]
        for tf in tfs { for t in tf.keys { df[t, default: 0] += 1 } }
        var index = Index()
        index.idf = df.mapValues { log(Double(items.count + 1) / Double($0 + 1)) + 1 }
        for (item, tf) in zip(items, tfs) {
            index.vectors[item.uid] = weigh(tf, index.idf)
            index.notes.append((item.uid, item.resource, item.book, item.chapter, item.start, item.end))
        }
        return index
    }

    /// Notes most like the target, leaving out itself and notes on the same verses (of the same
    /// work: a commentary's John 3 page isn't the Bible's John 3). A sermon's pages all share one
    /// anchor, so for a sermon's page that leaves out the rest of its own sermon (listed beside it
    /// as Also in this sermon), and other sermons' pages are related as any note is (2026-10-06:
    /// every sermon page was left out of every other's).
    static func related(_ index: Index, uid: String?, body: String, quote: String, resource: String = StudyBible.id, book: String,
                        chapter: Int, start: Int, end: Int,
                        limit: Int = 5, threshold: Double = 0.12) -> [(uid: String, score: Double, shared: [String])] {
        let query = weigh(counts(body: body, quote: quote), index.idf)
        guard !query.isEmpty else { return [] }
        return index.notes.compactMap { n -> (String, Double, [String])? in
            if n.uid == uid || (n.resource == resource && n.book == book && n.chapter == chapter && n.start <= end && n.end >= start) { return nil }
            let v = index.vectors[n.uid] ?? [:]
            let shared = query.compactMap { t, w in v[t].map { (t, w * $0) } }
            let score = shared.reduce(0) { $0 + $1.1 }
            return score >= threshold ? (n.uid, score, shared.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)) : nil
        }
        .sorted { $0.1 > $1.1 }.prefix(limit).map { ($0.0, $0.1, $0.2) }
    }
}

import Foundation

/// A piece's elements decoded once each. An element never changes once saved (its id and its
/// body are its identity), yet every read of a leaf's pages JSON-decoded every stroke again:
/// each keystroke in the note editor rebuilt the note's handwriting, 400 strokes and more on a
/// sermon's page (lane speed-audit, 2026-11-05). A read that misses decodes and keeps the value;
/// a hit compares the body, so a changed body (never, for the same id) is never served stale.
enum ElementValues {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (body: String, value: Any)] = [:]
    /// A bound, not an eviction policy: his study has about 11,000 elements.
    static let most = 60_000

    /// Decoded ahead on a worker (`warmWriting`): a card's or a page's first build decoded every stroke of its
    /// leaf on the main thread, a third of All notes' first open (lane speed-audit-15).
    static func warm(_ element: WritingElement) {
        switch element.kind {
        case "stroke": _ = read(element, DrawingData.Stroke.self)
        case "text": _ = read(element, DrawingData.Text.self)
        case "shape": _ = read(element, DrawingData.Shape.self)
        case "tape": _ = read(element, DrawingData.Tape.self)
        default: break
        }
    }

    /// `element`'s value as `type`, decoded the first time it's asked for.
    static func read<T: Decodable>(_ element: WritingElement, _ type: T.Type) -> T? {
        let key = "\(T.self)|\(element.id)"
        lock.lock()
        if let known = cache[key], known.body == element.body, let value = known.value as? T { lock.unlock(); return value }
        lock.unlock()
        ReaderWork.count("elementDecodes")
        guard let value = element.value(T.self) else { return nil }
        lock.lock()
        if cache.count >= most { cache.removeAll() }
        cache[key] = (element.body, value)
        lock.unlock()
        return value
    }
}

/// A legacy `Drawing`'s bytes decoded once: a Drawing never changes once saved (an edit saves a
/// new one), yet each card and each editor redraw decoded its page again (keyed by its uid and
/// its bytes' length, for one still being made as the archive's import sets it after `init`).
enum DecodedDrawings {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: DrawingData] = [:]

    static func read(_ uid: String, _ data: Data) -> DrawingData? {
        let key = uid + "|" + String(data.count)
        lock.lock()
        if let known = cache[key] { lock.unlock(); return known }
        lock.unlock()
        ReaderWork.count("drawingDecodes")
        guard let found = try? DrawingFormat.decode(data) else { return nil }
        lock.lock()
        if cache.count >= 2000 { cache.removeAll() }
        cache[key] = found
        lock.unlock()
        return found
    }
}

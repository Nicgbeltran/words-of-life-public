import Foundation

// Preach (lane w1-writing): the homiletical outline one point per screen, or the manuscript a group
// of paragraphs per screen, in large type with a timer. Pure: the screens, the timer's state and the
// moves. Preach writes nothing to the study.

enum SermonPrepPreach {
    enum Source: String, CaseIterable, Identifiable {
        case outline, manuscript
        var id: String { rawValue }
        var title: String { self == .outline ? "Outline" : "Manuscript" }
    }

    enum TimerState: Equatable { case normal, near, over }

    /// One screen a point: a line that starts at the margin begins a point, and indented lines or
    /// lines starting with "-" or "*" under it stay with it.
    static func screens(outline: String) -> [String] {
        var out: [String] = []
        for raw in outline.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let sub = line.hasPrefix(" ") || trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ")
            if sub, !out.isEmpty { out[out.count - 1] += "\n" + trimmed }
            else { out.append(trimmed) }
        }
        return out
    }

    /// The manuscript in screens: a heading starts a new one, and paragraphs join until a screen
    /// holds about `words` words. Footnote markers are left out (they're for the page, not the pulpit).
    static func screens(manuscript: String, words limit: Int = 110) -> [String] {
        let plain = ManuscriptFootnotes.marker.stringByReplacingMatches(in: manuscript, range: NSRange(location: 0, length: (manuscript as NSString).length), withTemplate: "")
        let paragraphs = plain.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var out: [String] = [], current: [String] = [], count = 0
        func flush() { if !current.isEmpty { out.append(current.joined(separator: "\n\n")); current = []; count = 0 } }
        for p in paragraphs {
            let n = p.split(whereSeparator: \.isWhitespace).count
            if p.hasPrefix("#") { flush() }
            else if count > 0, count + n > limit { flush() }
            current.append(p); count += n
        }
        flush()
        return out
    }

    static func timerState(elapsed: TimeInterval, targetMinutes: Int) -> TimerState {
        guard targetMinutes > 0 else { return .normal }
        let target = TimeInterval(targetMinutes * 60)
        if elapsed >= target { return .over }
        if elapsed >= target - 5 * 60 { return .near }
        return .normal
    }

    static func clock(_ elapsed: TimeInterval) -> String {
        let s = max(0, Int(elapsed))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "Point 3 of 7", or "Part 3 of 12" for the manuscript.
    static func label(_ index: Int, of count: Int, source: Source) -> String {
        guard count > 0 else { return "" }
        return (source == .outline ? "Point" : "Part") + " \(index + 1) of \(count)"
    }

    /// Next or back, stopping at the ends.
    static func step(_ index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, index + delta), count - 1)
    }

    /// A line's Markdown marks taken off for the pulpit: heading hashes and block-quote marks.
    static func pulpit(_ screen: String) -> String {
        screen.components(separatedBy: "\n").map { line -> String in
            var l = line
            while l.hasPrefix("#") { l.removeFirst() }
            if l.hasPrefix(">") { l.removeFirst() }
            return l.trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }
}

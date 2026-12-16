import Foundation

/// A text card's Markdown as lines to draw (lane board-text-boxes): headings, bullets, numbers and checkboxes; bold,
/// italic and highlights stay in each line's words, drawn as a note's are. The stored text is never changed by it.
enum BoardCardText {
    enum Kind: Equatable {
        case heading(Int)
        case bullet, number(String), box(done: Bool)
        case quote, rule, plain, gap
    }
    struct Line: Equatable, Identifiable {
        var id: Int
        var kind: Kind
        /// How far in it sits: one for every two spaces (or a tab) before it, four at most.
        var depth = 0
        var text = ""
    }

    static func lines(_ text: String) -> [Line] {
        var out: [Line] = []
        for (i, raw) in text.components(separatedBy: .newlines).enumerated() {
            let indent = raw.prefix { $0 == " " || $0 == "\t" }
            let depth = min(4, indent.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2)
            let line = raw.trimmingCharacters(in: .whitespaces)
            out.append(Line(id: i, kind: .plain, text: line).read(depth: depth))
        }
        while out.last?.kind == .gap { out.removeLast() }
        return out
    }
}

private extension BoardCardText.Line {
    func read(depth: Int) -> Self {
        var line = self
        func become(_ kind: BoardCardText.Kind, dropping n: Int, depth: Int = 0) -> Self {
            line.kind = kind; line.depth = depth
            line.text = String(text.dropFirst(n)).trimmingCharacters(in: .whitespaces)
            return line
        }
        if text.isEmpty { return become(.gap, dropping: 0) }
        if text == "---" || text == "***" { return become(.rule, dropping: 3) }
        let hashes = text.prefix { $0 == "#" }.count
        if (1...6).contains(hashes), text.dropFirst(hashes).first == " " { return become(.heading(min(3, hashes)), dropping: hashes + 1) }
        for mark in ["- ", "* ", "+ "] where text.hasPrefix(mark) {
            let rest = text.dropFirst(2)
            if rest.hasPrefix("[ ] ") { return become(.box(done: false), dropping: 6, depth: depth) }
            if rest.lowercased().hasPrefix("[x] ") { return become(.box(done: true), dropping: 6, depth: depth) }
            return become(.bullet, dropping: 2, depth: depth)
        }
        let digits = text.prefix { $0.isASCII && $0.isNumber }
        if (1...3).contains(digits.count), [".", ")"].contains(text.dropFirst(digits.count).first), text.dropFirst(digits.count + 1).first == " " {
            return become(.number(String(digits) + "."), dropping: digits.count + 2, depth: depth)
        }
        if text.hasPrefix("> ") { return become(.quote, dropping: 2) }
        return line
    }
}

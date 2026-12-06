import SwiftUI

/// Built from (lane word-parts): a Greek word's parts in plain words, on the word card and the Word
/// study page's Means here. The parts wrap (some words have three or four, and the iPad's card and the
/// iPhone are narrow); each part with an entry opens its study; a checked word's tag sits on its own
/// line, and a tap on it, on every device, shows why (help alone shows nothing on touch).
struct WordPartsRow: View {
    let parts: WordParts
    /// The card's or the page's prefix for the identifiers ("wordCard", "wordStudy").
    let prefix: String
    let open: (WordParts.Part) -> Void
    @State private var why = false

    #if os(iOS)
    private let target: CGFloat = 44
    #else
    private let target: CGFloat = 26
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("BUILT FROM").font(.system(size: 10.5, weight: .bold)).tracking(1).foregroundStyle(ContentKind.original.color)
                .accessibilityHidden(true)
            FlowLayout(spacing: 4) {
                // Each part with the mark before it, so a "+" or "←" never ends a line alone.
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        switch piece.joiner {
                        case .from?: joiner("←", spoken: "from")
                        case .plus?: joiner("+", spoken: "plus")
                        case nil: EmptyView()
                        }
                        partView(piece.part)
                    }
                }
            }
            if let verdict = parts.verdict {
                Button { why.toggle() } label: {
                    Text(verdict.label).font(.caption.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(verdict == .fit ? Theme.accentWash : Theme.card))
                        .overlay(Capsule().stroke(Theme.rule))
                        .frame(minHeight: target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)
                .help(parts.reason)
                .accessibilityHint("Says why")
                .accessibilityIdentifier(prefix + ".partsTag")
                if why {
                    Text(parts.reason + " (" + parts.source + ")").font(.caption).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(prefix + ".partsWhy")
                }
            }
        }
        .help(WordParts.caution)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Built from")
        .accessibilityIdentifier(prefix + ".parts")
    }

    private enum Joiner { case plus, from }
    private struct Piece { var joiner: Joiner?; var part: WordParts.Part }

    /// The steps in reading order: a step's parts joined by "+", the next step after "←" ("from").
    private var pieces: [Piece] {
        var out: [Piece] = []
        for (i, step) in parts.steps.enumerated() {
            for (j, part) in step.enumerated() {
                out.append(Piece(joiner: j > 0 ? .plus : i > 0 ? .from : nil, part: part))
            }
        }
        return out
    }

    private func joiner(_ mark: String, spoken: String) -> some View {
        Text(mark).font(.callout).foregroundStyle(Theme.faint).frame(minHeight: target).accessibilityLabel(spoken)
    }

    @ViewBuilder
    private func partView(_ part: WordParts.Part) -> some View {
        let label = HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(part.text).font(Theme.original(15, hebrew: false)).foregroundStyle(ContentKind.original.color)
            Text(part.gloss).font(.caption).foregroundStyle(Theme.ink)
        }
        .frame(minHeight: target)
        if part.strong != nil {
            Button { open(part) } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("Open the word study of \(part.text)")
                .accessibilityLabel("\(part.text), \(part.gloss)")
                .accessibilityHint("Opens its word study")
                .accessibilityIdentifier(prefix + ".part." + (part.strong ?? part.text))
        } else {
            label
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(prefix + ".part." + part.text)
        }
    }
}

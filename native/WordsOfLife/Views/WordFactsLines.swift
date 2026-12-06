import SwiftUI

/// The word card's and the word study's lines on who does it, what kind of "if" and the Septuagint's
/// word (lane content-wordcard, WordCardFacts): one short line each, only where the data has one,
/// each line's source a tap away, as the link chip shows its reason. The Septuagint's Greek opens
/// its study.
struct WordFactsLines: View {
    let facts: WordCardFacts
    /// "wordCard" or "wordStudy": the lines' accessibility identifiers.
    let prefix: String
    var font: Font = .caption
    /// The Septuagint's word tapped: its study.
    let open: (SyntaxData.Septuagint) -> Void
    /// The line whose source shows.
    @State private var shown: String?

    var body: some View {
        if facts.rolesLine != nil || facts.ifSentence != nil || facts.septuagint != nil {
            VStack(alignment: .leading, spacing: 5) {
                if !facts.roles.isEmpty {
                    line("roles", text: rolesText, source: WordCardFacts.rolesSource)
                }
                if let sentence = facts.ifSentence {
                    line("if", text: Text(sentence).foregroundColor(Theme.ink), source: WordCardFacts.ifSource)
                }
                if let lxx = facts.septuagint { septuagintLine(lxx) }
            }
            .accessibilityElement(children: .contain)
        }
    }

    /// Who does it: “God” · Whom or what: “world”, the labels muted.
    private var rolesText: Text {
        var text = Text("")
        for (i, r) in facts.roles.enumerated() {
            if i > 0 { text = text + Text(" · ").foregroundColor(Theme.muted) }
            text = text + Text("\(r.label): ").foregroundColor(Theme.muted) + Text("“\(r.who)”").foregroundColor(Theme.ink)
        }
        return text
    }

    private func line(_ id: String, text: Text, source: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { toggle(id) } label: {
                text.font(font).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(source)
            .accessibilityHint("Says where this comes from")
            .accessibilityIdentifier("\(prefix).\(id)")
            if shown == id { sourceText(source, id: id) }
        }
    }

    /// The Greek Old Testament (Septuagint) has ἔλεος “mercy” here: the Greek opens its study; ⓘ its source.
    private func septuagintLine(_ lxx: SyntaxData.Septuagint) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Button { open(lxx) } label: {
                    (Text("The Greek Old Testament (Septuagint) has ").foregroundColor(Theme.ink)
                     + Text(lxx.lemma).font(Theme.original(15, hebrew: false)).foregroundColor(ContentKind.original.color)
                     + Text(lxx.gloss.isEmpty ? " here" : " “\(lxx.gloss)” here").foregroundColor(Theme.ink))
                        .font(font).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open the study of \(lxx.lemma)")
                .accessibilityLabel("The Greek Old Testament has \(lxx.lemma), \(lxx.gloss), here. Opens its study.")
                .accessibilityIdentifier("\(prefix).septuagint")
                Button { toggle("septuagint") } label: {
                    Image(systemName: "info.circle").font(.caption2).foregroundStyle(Theme.muted)
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Where this comes from")
                .accessibilityIdentifier("\(prefix).septuagintSource")
            }
            if shown == "septuagint" { sourceText(WordCardFacts.septuagintSource, id: "septuagint") }
        }
    }

    private func sourceText(_ source: String, id: String) -> some View {
        Text(source).font(.caption2).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("\(prefix).\(id).source")
    }

    private func toggle(_ id: String) {
        withAnimation(.easeOut(duration: 0.12)) { shown = shown == id ? nil : id }
    }
}

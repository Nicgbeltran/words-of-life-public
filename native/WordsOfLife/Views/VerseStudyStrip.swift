import SwiftUI

/// The selected verses' ways in, each with how much there is (docs/newcomer-walkthrough.md idea 36):
/// since the redesign (docs/redesign.md › The study column) these are the study column's research
/// tabs, Commentary, Words, Cross refs and Context, with their counts and what they hold
/// (ResearchTabBar), keeping the strip's identifiers. A newcomer had found the commentary, the
/// Greek and the cross-references only by scrolling past the chapter's notes, maps and hymns; now
/// each is a tab that keeps its place.
struct VerseStudyStrip: View {
    @Environment(AppModel.self) private var model
    /// Told the section a tab holds once it's chosen: "study-library", "study-words", "study-crossrefs".
    let jump: (String) -> Void

    /// The sections' ids, which the tabs hold (ResearchTab.holding; DebugScene's `jump=`).
    static let notes = "study-notes", library = "study-library", words = "study-words", crossrefs = "study-crossrefs"
    static let variants = "study-variants"

    var body: some View {
        ResearchTabBar(place: model.columnPlace, jump: jump)
    }
}

/// Above the Greek or Hebrew words: which of them may render the exact words selected in the
/// NASB95, by their English renderings in the data, said plainly as a possibility (idea 40).
struct WordMatchBox: View {
    @Environment(AppModel.self) private var model
    let selected: String
    let found: WordMatch.Found
    let verses: [(verse: Int, words: [ReferenceData.Word])]

    var body: some View {
        let byID = Dictionary(verses.flatMap(\.words).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let shown = selected.count > 90 ? String(selected.prefix(90)) + "…" : selected
        VStack(alignment: .leading, spacing: 6) {
            Text("Your words “\(shown)”").font(.caption.weight(.semibold))
            if found.matches.isEmpty {
                Text(found.words.isEmpty ? "Only small words are selected (the, of, to…): select a word with more to it."
                     : "No word here is rendered with these words in the data. Look through the words below.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("May render them (outlined below):").font(.caption).foregroundStyle(.secondary)
                ForEach(found.matches, id: \.id) { m in
                    if let w = byID[m.id] {
                        Button { model.study(w) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(w.original).font(Theme.original(w.hebrew ? 18 : 15, hebrew: w.hebrew)).foregroundStyle(ContentKind.original.color)
                                    Text(w.translit).font(.caption).foregroundStyle(.secondary)
                                    Text("“" + m.english.joined(separator: "”, “") + "”").font(.caption).foregroundStyle(ContentKind.original.color)
                                }
                                Text(m.via.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open the word study of \(w.original)")
                    }
                }
                if !found.unmatched.isEmpty {
                    Text("Nothing here is rendered “" + found.unmatched.joined(separator: "”, “") + "”.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Text("\(StudyBible.id) isn’t aligned word by word: these match by English wording (STEPBible’s glosses, the BSB’s renderings), not a certain mapping.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(ContentKind.original.wash))
    }
}

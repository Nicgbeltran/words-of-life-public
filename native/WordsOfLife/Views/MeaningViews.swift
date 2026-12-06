import SwiftUI

/// Your notes (and verses, once the Bible is indexed) close in meaning to what was typed, from the
/// local model (Ollama on the Mac, the same model in the app elsewhere: Meaning.swift; the web app's
/// src/Meaning.tsx). The words needn't match.
struct MeaningResults: View {
    @Environment(AppModel.self) private var model
    let query: String
    var verses = false
    var limit = 6
    var origin: AppModel.PassageOrigin? = nil
    /// A result was opened (the search sheet closes).
    var opened: () -> Void = {}
    @State private var found: Meaning.Found?
    @State private var problem: String?
    @State private var busy = false

    private var cleaned: String { query.replacing(#/["*#]/#, with: " ").trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem {
                Label("Search by meaning is off: \(problem)", systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
            } else if busy || found != nil {
                HStack {
                    Label("By meaning", systemImage: "sparkles").font(.caption.weight(.semibold))
                    if busy { Text("looking…").font(.caption2).foregroundStyle(.secondary) }
                }
                if let found {
                    let notes = found.notes.filter { $0.score >= Meaning.close }
                    let close = verses ? found.verses.filter { $0.score >= Meaning.close } : []
                    let closeSections: [(book: String, ord: Int, score: Float, title: String)] = verses
                        ? found.sections.filter { $0.score >= Meaning.close }.compactMap { s in
                            guard let title = model.classicBooks.sectionTitle(book: s.book, ord: s.ord) else { return nil }
                            return (s.book, s.ord, s.score, title)
                        }
                        : []
                    if notes.isEmpty && close.isEmpty && closeSections.isEmpty { Text("Nothing close in meaning.").font(.caption).foregroundStyle(.secondary) }
                    ForEach(notes, id: \.uid) { hit in
                        if let note = model.actions.note(hit.uid) {
                            Button {
                                opened()
                                model.reveal(note)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(model.heading(note.anchor)).font(.caption.bold()).foregroundStyle(Theme.accent)
                                        Closeness(score: Double(hit.score))
                                    }
                                    Text(model.actions.body(note).replacing(#/!\[[^\]]*\]\(drawing:[^)]+\)/#, with: "✎").replacing(#/\*\*|==/#, with: ""))
                                        .font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !close.isEmpty {
                        Text("Verses").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(Array(close.enumerated()), id: \.offset) { _, v in
                            Button {
                                model.show(PassageRef(book: v.book, chapter: v.chapter, verse: v.verse), from: origin)
                                opened()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text("\(v.book) \(v.chapter):\(v.verse)").font(.caption.bold()).foregroundStyle(Theme.accent)
                                        Closeness(score: Double(v.score))
                                    }
                                    Text(model.library.verses(v.book, v.chapter, v.verse, v.verse, 1).first?.text ?? "")
                                        .font(.reading(14)).lineLimit(3).multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !closeSections.isEmpty {
                        Text("Books").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(Array(closeSections.enumerated()), id: \.offset) { _, s in
                            let workTitle = model.catalog.first { $0.id == "book:\(s.book)" || $0.aliases.contains("book:\(s.book)") }?.title ?? s.book
                            Button {
                                opened()
                                model.openClassic(s.book, ord: s.ord, block: nil)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(workTitle).font(.caption.bold()).foregroundStyle(Theme.accent)
                                        Closeness(score: Double(s.score))
                                    }
                                    Text(s.title).font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if verses, found.versesIndexed == 0 {
                        #if os(macOS)
                        Text("Verses join these results once the Bible is indexed (README › Search by meaning).").font(.caption2).foregroundStyle(.secondary)
                        #else
                        Text("Verses and books join these results once the meaning vectors arrive from the Mac.").font(.caption2).foregroundStyle(.secondary)
                        #endif
                    }
                    Text(Meaning.madeWhere).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        // Only the newest search shows anything: an older one the model finishes late never replaces
        // its results or ends its "looking…" (LatestSearch; wol-1015-meaning-search-stale-result).
        .task(id: cleaned) {
            found = nil
            problem = nil
            busy = false
            let query = cleaned
            guard query.count >= 4 else { return }
            await LatestSearch.run(after: .milliseconds(450), { try await model.meaningSearch(query, verses: verses, limit: limit) }) { phase in
                switch phase {
                case .looking: busy = true
                case .found(let results): busy = false; found = results
                case .failed(let message): busy = false; problem = message
                }
            }
        }
    }
}

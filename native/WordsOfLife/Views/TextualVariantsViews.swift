import SwiftUI

/// Textual variants on the selected verses (docs/native-plan.md decision 68), under their Greek or
/// Hebrew in the notes pane, which is the study column on the Mac and the iPad alike (on a narrow
/// iPad window it's the column the reader opens to). Three kinds of evidence, each under its own
/// heading and never mixed: a committee's ratings (HOTTP), printed editions compared (SBLGNT's
/// apparatus, TAGNT), and the early manuscripts (CNTR); NASB95's own notes on manuscripts first.
struct TextualVariantsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let s = model.selection, model.currentBook == nil, model.reference.variants.isAvailable {
            let book = model.location.book, chapter = model.location.chapter
            let found = model.reference.variants.passage(book: book, chapter: chapter, start: s.start, end: s.end)
            let notes = TextualVariantsPanel.nasbNotes(model, start: s.start, end: s.end)
            if !found.isEmpty || !notes.isEmpty {
                Section {
                    TextualVariantsPanel(book: book, chapter: chapter, start: s.start, end: s.end, found: found, nasbNotes: notes)
                } header: {
                    Text("Textual variants")
                }
            }
        }
    }
}

/// The section's rows (drawn alone by DebugScene's `variants` step).
struct TextualVariantsPanel: View {
    @Environment(AppModel.self) private var model
    let book: String
    let chapter: Int
    let start: Int
    let end: Int
    let found: TextualVariants.Passage
    let nasbNotes: [VerseNote]
    @State private var showMinor = false
    @State private var allEditions = false
    @State private var allVerses = false

    struct VerseNote: Hashable, Identifiable {
        var verse: Int
        var note: NasbNote
        var id: String { "\(verse)\(note.letter)\(note.offset)" }
    }

    /// NASB95's notes on these verses that speak of manuscripts or versions, while the chapter's
    /// text is the one they were read against (as the reader shows them).
    @MainActor static func nasbNotes(_ model: AppModel, start: Int, end: Int) -> [VerseNote] {
        guard let chapter = model.chapter, chapter.book == model.location.book, chapter.chapter == model.location.chapter else { return [] }
        let extras = model.reference.nasb(book: chapter.book, chapter: chapter.chapter, hash: chapter.sha256)
        return TextualVariants.textualNotes(extras, start: start, end: end).map { VerseNote(verse: $0.verse, note: $0.note) }
    }

    private var variants: TextualVariants { model.reference.variants }

    var body: some View {
        let editions = found.editions + (showMinor ? found.minor : [])
        let shownEditions = allEditions ? editions : Array(editions.prefix(8))
        let verses = Array(Set(found.manuscripts.map(\.verse))).sorted()
        let shownVerses = allVerses ? verses : Array(verses.prefix(3))
        Group {
            Text("Where the Hebrew or Greek behind the translations differs, as three kinds of evidence kept apart. \(StudyBible.id) stays the text you study.")
                .font(.caption).foregroundStyle(.secondary)
                .id(VerseStudyStrip.variants)
            if !nasbNotes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(nasbNotes.count == 1 ? "\(StudyBible.id)’s own note" : "\(StudyBible.id)’s own notes", systemImage: "note.text")
                        .font(.caption.weight(.semibold))
                    ForEach(nasbNotes) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text("\(n.verse)\(n.note.letter)  ").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                            // Its references previewed and followed as everywhere (PassageText).
                            PassageText(model.linked((try? AttributedString(markdown: n.note.text)) ?? AttributedString(n.note.text)))
                                .font(.study(13))
                        }
                        .textSelection(.enabled)
                    }
                    let meanings = Array(Set(nasbNotes.flatMap { NasbPieces.meanings($0.note.text) })).sorted()
                    if !meanings.isEmpty { Text(meanings.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            if !found.rated.isEmpty {
                KindHeading(title: "Editorial ratings", icon: "checkmark.seal",
                            about: "The UBS Hebrew Old Testament Text Project: a committee of Hebrew scholars rated the reading it preferred A to D, and named the factors that explain the others. Its preliminary report, not the BHS or BHQ apparatus.")
                ForEach(found.rated) { RatedPlaceView(place: $0, book: book, variants: variants) }
            }
            if !editions.isEmpty || !found.minor.isEmpty {
                KindHeading(title: "Printed editions compared", icon: "books.vertical",
                            about: "These compare printed Greek editions (editors’ choices), not manuscripts.")
                ForEach(shownEditions) { EditionPlaceView(place: $0, book: book, chapter: chapter, variants: variants) }
                if editions.count > shownEditions.count || !found.minor.isEmpty {
                    HStack(spacing: 14) {
                        if editions.count > shownEditions.count {
                            Button("All \(editions.count) places") { allEditions = true }
                        }
                        if !found.minor.isEmpty {
                            Button(showMinor ? "Hide minor differences" : "\(found.minor.count) minor (no change to a translation)") { showMinor.toggle() }
                                .help("TAGNT’s lower-case differences: editions that differ in a way too small to change a translation")
                        }
                    }
                    .font(.caption).buttonStyle(.borderless)
                }
                EditionLegend(places: shownEditions, variants: variants)
            }
            if !found.manuscripts.isEmpty {
                KindHeading(title: "Early manuscripts", icon: "scroll",
                            about: "As the earliest Greek manuscripts and quotations have these verses (to about AD 400), transcribed letter by letter by CNTR. A manuscript not listed has nothing left of a verse here: that isn’t an omission.")
                ForEach(shownVerses, id: \.self) { v in
                    ManuscriptVerseView(verse: v, rows: found.manuscripts.filter { $0.verse == v }, chapter: chapter)
                }
                if verses.count > shownVerses.count {
                    Button("All \(verses.count) verses") { allVerses = true }.font(.caption).buttonStyle(.borderless)
                }
                Text("[ ] lost, supplied by the editors · a dot under a letter: damaged · a line over letters: a sacred name or number written short · (ν) a stroke for ν · ⟨ ⟩ a correction and whose · ⋯ a gap. Letters as written: no accents, one sigma.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            let used = Set(found.rated.map { _ in "hottp" } + editions.map(\.source) + (found.manuscripts.isEmpty ? [] : ["cntr"]))
            ForEach(variants.sources.filter { used.contains($0.id) }) { s in
                Attribution("\(s.name): \(s.licence)")
            }
        }
    }
}

/// A kind of evidence's heading, with what it is.
private struct KindHeading: View {
    let title: String
    let icon: String
    let about: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold))
            Text(about).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }
}

/// "7:52", or "7:52–8:11" for a place that reaches further (an edition adding verses).
private func placeLabel(_ chapter: Int, _ verse: Int, _ endChapter: Int, _ endVerse: Int, book: String) -> String {
    let name = book == "Psalms" ? "Psalm" : book
    let first = verse == 0 ? "\(chapter) title" : "\(chapter):\(verse)"
    if (endChapter, endVerse) == (chapter, verse) { return "\(name) \(first)" }
    return "\(name) \(first)–" + (endChapter == chapter ? "\(endVerse)" : "\(endChapter):\(endVerse)")
}

// MARK: - Editorial ratings (HOTTP)

private struct RatedPlaceView: View {
    let place: TextualVariants.RatedPlace
    let book: String
    let variants: TextualVariants

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let label = placeLabel(place.chapter, place.verse, place.endChapter, place.endVerse, book: book)
            let hebrew = "\(place.chapter):\(place.verse)" == place.hebrewRef ? "" : " · Hebrew \(place.hebrewRef)"
            Text(label + hebrew).font(.caption2).foregroundStyle(.secondary)
            ForEach(place.readings) { r in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if r.preferred {
                            RatingBadge(rating: r.rating)
                            Text(TextualVariants.ratingWords(r.rating)).font(.caption).foregroundStyle(.secondary)
                                .help(variants.ratingMeaning(r.rating))
                        } else {
                            Text("Not preferred").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text(r.text).font(.custom("Times New Roman", size: 19))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                    if !r.literal.isEmpty { Text("“\(r.literal)”").font(.study(13)).textSelection(.enabled) }
                    ForEach(r.factors, id: \.code) { f in
                        Text("Factor \(f.code)" + (f.title.isEmpty ? "" : ": \(f.title)")).font(.caption).foregroundStyle(.orange)
                            .help(f.explanation)
                    }
                    if !r.versions.isEmpty {
                        let english = r.versions.filter { ["RSV", "NEB"].contains($0.siglum) }
                        Text("Followed by " + r.versions.map(\.siglum).joined(separator: ", ")
                             + (english.isEmpty ? "" : ": " + english.map { "\($0.siglum) “\($0.rendering)”" }.joined(separator: "; ")))
                            .font(.caption2).foregroundStyle(.secondary)
                            .help(r.versions.map { "\($0.siglum): \($0.rendering)" }.joined(separator: "\n"))
                    }
                }
            }
            if !place.remark.isEmpty { Text(place.remark).font(.study(13)).textSelection(.enabled) }
            if !place.suggestion.isEmpty, place.suggestion != "See Remark" {
                Text("Suggested for translators: \(place.suggestion)").font(.study(12)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct RatingBadge: View {
    let rating: String

    var body: some View {
        let color: Color = switch rating.prefix(1).uppercased() { case "A": .green; case "B": .blue; case "C": .orange; default: .red }
        Text(rating).font(.caption.weight(.bold))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.18)))
            .overlay(Capsule().stroke(color.opacity(0.6)))
            .accessibilityLabel("Rated \(rating)")
    }
}

// MARK: - Printed editions compared (SBLGNT apparatus, TAGNT)

private struct EditionPlaceView: View {
    let place: TextualVariants.EditionPlace
    let book: String
    let chapter: Int
    let variants: TextualVariants
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(placeLabel(place.chapter, place.verse, place.endChapter, place.endVerse, book: book)).font(.caption2).foregroundStyle(.secondary)
                Text(place.source == "sblgnt" ? "SBLGNT apparatus" : "TAGNT").font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                    .help(variants.source(place.source)?.about ?? "")
                if place.minor { Text("minor").font(.caption2).foregroundStyle(.secondary) }
            }
            ForEach(place.readings) { r in
                VStack(alignment: .leading, spacing: 2) {
                    switch r.kind {
                    case .omits:
                        Text("omits").font(.study(13).italic()).foregroundStyle(.secondary)
                    case .adds, .reading:
                        let long = r.text.count > 240
                        (Text(r.kind == .adds ? "adds " : "").font(.study(13).italic()).foregroundStyle(.secondary)
                         + Text(long && !expanded ? String(r.text.prefix(240)) + " …" : r.text).font(.custom("Palatino", size: 15)))
                            .textSelection(.enabled)
                        if long {
                            Button(expanded ? "Less" : "All of it") { expanded.toggle() }.font(.caption).buttonStyle(.borderless)
                        }
                    }
                    if !r.english.isEmpty { Text("“\(r.english)”").font(.study(12)).foregroundStyle(.secondary) }
                    FlowLayout(spacing: 4) {
                        ForEach(r.editions, id: \.self) { e in EditionChip(source: place.source, siglum: e, variants: variants) }
                        if r.conjecture { Text("a conjecture").font(.caption2).foregroundStyle(.orange) }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct EditionChip: View {
    let source: String
    let siglum: String
    let variants: TextualVariants

    var body: some View {
        let own = (source == "sblgnt" && siglum == "SBLGNT")
        let named = variants.siglum(source, siglum)
        Text(siglum)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(own ? Theme.accent.opacity(0.16) : Color.secondary.opacity(0.12)))
            .help(named.map { "\($0.name): \($0.about)" } ?? siglum)
            .accessibilityLabel(named?.name ?? siglum)
    }
}

/// What the sigla on screen stand for, one line per source (no hovering on the iPad).
private struct EditionLegend: View {
    let places: [TextualVariants.EditionPlace]
    let variants: TextualVariants

    var body: some View {
        ForEach(["sblgnt", "tagnt"], id: \.self) { source in
            let used = Set(places.filter { $0.source == source }.flatMap { $0.readings.flatMap(\.editions) })
            if !used.isEmpty {
                let order = ["SBLGNT", "NA28", "NA27", "Tyn", "SBL", "WH", "WHmarg", "WHspur", "WHapp", "Treg", "Tregmarg", "NIV", "RP", "TR",
                             "Byz", "KJV", "NA", "Holmes", "ECM", "Greeven"]
                let sorted = used.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
                Text((source == "sblgnt" ? "SBLGNT apparatus: " : "TAGNT: ")
                     + sorted.map { siglum in
                         let name = variants.siglum(source, siglum)?.name ?? siglum
                         return name.hasPrefix(siglum) ? name : "\(siglum) \(name)"
                     }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Early manuscripts (CNTR)

private struct ManuscriptVerseView: View {
    let verse: Int
    let rows: [TextualVariants.WitnessVerse]
    let chapter: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Verse \(verse)").font(.caption2).foregroundStyle(.secondary)
            ForEach(rows.filter { $0.state == .text }) { m in
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.witness.short).font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                        .help(m.witness.name)
                        .accessibilityLabel(m.witness.name)
                    ManuscriptReading(reading: m.reading)
                        .help("As transcribed: \(m.mes)")
                }
            }
            ForEach([(TextualVariants.WitnessVerse.State.absent, "Not in"), (.absentApparently, "Apparently not in"),
                     (.present, "There in"), (.presentApparently, "Apparently there in")], id: \.1) { state, words in
                let these = rows.filter { $0.state == state }
                if !these.isEmpty {
                    let tail = state == .absent ? ", which survive here without it"
                        : state == .absentApparently ? ": the room left there can’t have held it"
                        : ", no letters of it left"
                    Text("\(words) " + these.map(\.witness.short).joined(separator: ", ") + tail + ".")
                        .font(.caption).foregroundStyle(.secondary)
                        .help(these.map(\.witness.name).joined(separator: "\n"))
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// A manuscript's reading: its letters in Palatino, lost ones [in brackets] in grey, a correction's
/// ⟨note⟩ in small type.
struct ManuscriptReading: View {
    let reading: String

    var body: some View {
        Text(Self.styled(reading)).textSelection(.enabled)
    }

    static func styled(_ reading: String) -> AttributedString {
        var text = AttributedString()
        for run in TextualVariants.runs(reading) {
            var piece = AttributedString(run.text)
            switch run.kind {
            case .text:
                piece.font = .custom("Palatino", size: 15)
            case .lost, .gap:
                piece.font = .custom("Palatino", size: 15)
                piece.foregroundColor = .secondary
            case .note:
                piece.font = .caption
                piece.foregroundColor = .orange
            }
            text += piece
        }
        return text
    }
}

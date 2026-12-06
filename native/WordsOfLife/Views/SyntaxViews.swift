import SwiftUI

// The Greek and Hebrew as clauses (Model/Syntax.swift, docs/native-plan.md decision 72): a word's
// role, clause and referents in its word study, and a clause outline of the selected verses (a
// popover from the selection bar, sized by room: a sheet where a popover can't fit; and a
// Clauses view of the notes column's Greek or Hebrew).

/// The clause outline of verses, to open within the study sheet.
/// The roles' colours, from the content grammar's hues (Theme.swift; light and dark alike): the
/// subject blue, the verb copper, the object green, the predicate gold, other words in ink. Each is
/// named beside its colour in the outline's key, so colour never carries it alone.
enum RoleColors {
    static func color(_ role: String?) -> Color {
        switch role {
        case "s": ContentKind.crossReference.color
        case "v", "vc", "aux": ContentKind.commentary.color
        case "o", "o2", "io": ContentKind.note.color
        case "p": ContentKind.today.color
        default: Theme.ink
        }
    }

    static let key: [(code: String, label: String)] = [("s", "subject"), ("v", "verb"), ("o", "object"), ("p", "predicate")]
}

/// A word of an outline line: a Greek word, or a Hebrew word's morphemes together (its prefix,
/// the word, its suffix), coloured by the role of its main part.
struct SyntaxToken: Identifiable {
    var id: Int
    var units: [SyntaxData.Unit]
    var text: String
    var main: SyntaxData.Unit
    var linked: Bool { main.position != nil }

    static func of(_ units: [SyntaxData.Unit]) -> [SyntaxToken] {
        var groups: [[SyntaxData.Unit]] = []
        for u in units {
            if let last = groups.last?.last, last.hebrew, u.hebrew, last.id / 10 == u.id / 10 {
                groups[groups.count - 1].append(u)
            } else {
                groups.append([u])
            }
        }
        return groups.map { g in
            let main = g.max { $0.text.count < $1.text.count } ?? g[0]
            let text = g.map(\.text).joined() + (g.last?.after ?? "").trimmingCharacters(in: .whitespaces)
            return SyntaxToken(id: g[0].id, units: g, text: text, main: main)
        }
    }
}

extension AppModel {
    /// The word study of a word of an outline (or a referent), at its place.
    func study(_ unit: SyntaxData.Unit, book: String, chapter: Int, text: String) {
        guard let position = unit.position, !unit.strong.isEmpty else { return }
        study(unit.strong, original: text, at: WordAt(book: book, chapter: chapter, verse: unit.verse, position: position))
    }

    /// The person a referent names, when the people data has one named in its verse by its gloss
    /// (λόγος in John 1:1 names nobody; Παῦλος in Romans 1:1 is Paul).
    func person(named gloss: String, book: String, chapter: Int, verse: Int) -> ReferenceData.Item? {
        let name = gloss.trimmingCharacters(in: CharacterSet.letters.inverted).lowercased()
        guard name.count > 1, reference.hasPeople else { return nil }
        return reference.inChapter(book: book, chapter: chapter).people
            .first { $0.verses.contains(verse) && $0.item.name.lowercased().split(separator: " ").first.map(String.init) == name }?.item
    }
}

// MARK: - In the word study: the word in its clause

/// The word where it stands, as clauses: its clause (the word marked), the clause's place, its
/// role and the phrase carrying it, and who it refers to, with BHSA's reading apart for Hebrew; then
/// the ways on (a referent's word, a person it names, the verse's clause outline), as one card.
struct WordSyntaxCard: View {
    @Environment(AppModel.self) private var model
    let here: WordHere

    // In the word study's scroll view each way on is a link of its own (in a list, a row holding
    // several links followed the first wherever it was tapped, so each had a row).
    @ViewBuilder var body: some View {
        let w = here.word
        let syntax = model.syntax.word(book: here.at.book, chapter: here.at.chapter, verse: w.verse, position: w.position, original: w.original)
        if !syntax.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                ZoneHeading("In its clause", detail: here.label, kind: .original)
                if let first = syntax.parts.first {
                    clause(first.clause, marked: Set(syntax.parts.map(\.unit.id)), hebrew: w.hebrew)
                    Text(first.place.prefix(1).uppercased() + first.place.dropFirst()).font(Theme.small).foregroundStyle(Theme.muted)
                }
                ForEach(syntax.parts) { part in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(part.unit.text).font(Theme.original(w.hebrew ? 20 : 17, hebrew: w.hebrew))
                            .foregroundStyle(RoleColors.color(part.unit.role))
                        Text(describe(part)).font(.callout).foregroundStyle(Theme.ink)
                    }
                    .accessibilityElement(children: .combine)
                }
                if !syntax.bhsa.isEmpty { bhsa(syntax.bhsa) }
                ForEach(syntax.referents) { r in
                    ForEach(r.targets) { t in
                        let gloss = model.reference.verseWords(book: t.book, chapter: t.chapter, start: max(1, t.verse), end: max(1, t.verse))
                            .flatMap(\.words).first { $0.verse == t.verse && $0.position == t.position }?.gloss ?? ""
                        if let position = t.position, !t.strong.isEmpty {
                            WordStudyLink(item: .init(kind: .word, id: t.strong, name: t.word),
                                          at: WordAt(book: t.book, chapter: t.chapter, verse: t.verse, position: position)) {
                                referent(r, t, gloss: gloss, linked: true)
                            }
                            .buttonStyle(.plain)
                            .help("The word study of \(t.word) in \(t.label)")
                        } else {
                            referent(r, t, gloss: gloss, linked: false)
                        }
                        if let person = model.person(named: gloss, book: t.book, chapter: t.chapter, verse: t.verse) {
                            PushLink(value: person) {
                                way("\(person.name): who the people data says is named in \(t.label)", symbol: "person", kind: .context)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                PushLink(value: OutlinePlace(book: here.at.book, chapter: here.at.chapter, start: max(1, w.verse), end: max(1, w.verse))) {
                    way("Clause outline of \(here.label)", symbol: "text.alignleft", kind: .original)
                }
                .buttonStyle(.plain)
                Text("From \(model.syntax.attribution(hebrew: w.hebrew).components(separatedBy: ",").first ?? "MACULA"): "
                     + "a scholarly reading of the \(w.hebrew ? "Hebrew" : "Greek"), not of the \(StudyBible.id).")
                    .font(.caption2).foregroundStyle(Theme.faint)
            }
            .studyCard(.original, padding: 12, fill: Theme.card)
            .accessibilityIdentifier("word-syntax")
        }
    }

    /// A way on from the card, as a link: its mark, its words, a chevron.
    private func way(_ title: String, symbol: String, kind: ContentKind) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(kind.color)
            Text(title).font(.callout).foregroundStyle(Theme.ink)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
        }
        .contentShape(Rectangle())
    }

    /// The parsing of a unit of the studied word's verses, for its implied-subject line.
    private func grammar(of unit: SyntaxData.Unit) -> String {
        if unit.verse == here.word.verse, unit.position == here.word.position { return here.word.grammar }
        guard let position = unit.position else { return "" }
        return model.reference.verseWords(book: here.at.book, chapter: here.at.chapter, start: max(1, unit.verse), end: max(1, unit.verse))
            .flatMap(\.words).first { $0.verse == unit.verse && $0.position == position }?.grammar ?? ""
    }

    /// A referent as a row: "“αὐτοῦ” refers to λόγος “Word” · John 1:1".
    private func referent(_ r: SyntaxData.Referent, _ t: SyntaxData.Target, gloss: String, linked: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.implied ? PlainGrammar.impliedLine(r.unit.text, grammar: grammar(of: r.unit), hebrew: t.hebrew) : "“\(r.unit.text)” refers to")
                    .font(Theme.small).foregroundStyle(Theme.muted)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(t.word).font(Theme.original(t.hebrew ? 20 : 17, hebrew: t.hebrew)).foregroundStyle(ContentKind.original.color)
                    if !gloss.isEmpty { Text("“\(gloss)”").font(.callout).foregroundStyle(Theme.ink) }
                    Text(t.label).font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.crossReference.color)
                }
            }
            Spacer(minLength: 4)
            if linked { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "noun, the subject: ὁ λόγος", "conjunction, joining its clause to the one before".
    private func describe(_ part: SyntaxData.Part) -> String {
        guard let role = part.role else {
            return part.kind.isEmpty ? "joins its clause to what comes before" : "\(part.kind), joining its clause to what comes before"
        }
        let phrase = SyntaxData.printed(part.phrase)
        let whole = phrase.isEmpty || phrase.trimmingCharacters(in: .punctuationCharacters) == part.unit.text ? "" : ": \(phrase)"
        // "verb, the verb" says it twice: "the verb of its clause".
        return part.kind == role ? "the \(role) of its clause\(whole)" : "\(part.kind), the \(role)\(whole)"
    }

    private func clause(_ units: [SyntaxData.Unit], marked: Set<Int>, hebrew: Bool) -> some View {
        var text = AttributedString()
        for u in units {
            var piece = AttributedString(u.text)
            if marked.contains(u.id) {
                piece.foregroundColor = ContentKind.original.color
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            text += piece + AttributedString(u.after)
        }
        return Text(text).font(Theme.original(hebrew ? 22 : 19, hebrew: hebrew))
            .frame(maxWidth: .infinity, alignment: hebrew ? .trailing : .leading)
            .multilineTextAlignment(hebrew ? .trailing : .leading)
            .textSelection(.enabled)
    }

    private func bhsa(_ parts: [SyntaxData.BHSAPart]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("ETCBC’s BHSA, its own analysis").font(Theme.small.weight(.semibold)).foregroundStyle(Theme.muted)
            ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(p.text).font(Theme.original(18, hebrew: true)).foregroundStyle(ContentKind.original.color)
                    Text([p.function.isEmpty ? nil : "\(p.function) (\(p.phrase))", p.clause.isEmpty ? nil : "in a \(p.clause)",
                          p.kind.isEmpty ? nil : p.kind, p.textType.isEmpty ? nil : p.textType]
                        .compactMap { $0 }.joined(separator: ", "))
                        .font(Theme.small).foregroundStyle(Theme.ink)
                }
            }
            Text(model.syntax.bhsaAttribution).font(.caption2).foregroundStyle(Theme.faint)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Theme.sheet))
    }
}

// MARK: - The clause outline

/// Verses as clauses, one line each (a clause, or the part of one another interrupts), indented
/// under the clause it belongs to, its words coloured by role and its place named, the BSB's
/// English beneath in the BSB's order; then who the pronouns and implied subjects are. Hebrew can
/// show ETCBC's BHSA clause atoms instead, kept apart as its own analysis. A word opens its study:
/// in the study sheet by pushing it (`inSheet`), elsewhere by opening the sheet.
struct ClauseOutlineView: View {
    @Environment(AppModel.self) private var model
    let place: OutlinePlace
    var inSheet = false
    /// Called before a word study opens from a popover (it closes first).
    var leaving: () -> Void = {}
    /// ETCBC's clause atoms first, for Hebrew (a debug render's choice); after that, as chosen.
    var showsETCBC = false
    @State private var chosen: Bool?
    private var etcbc: Bool { chosen ?? showsETCBC }

    var body: some View {
        let outline = model.syntax.outline(book: place.book, chapter: place.chapter, start: place.start, end: place.end)
        let lines = SyntaxData.english(outline.lines, bsb: model.openLibrary.bsbInterlinear(book: place.book, chapter: place.chapter,
                                                                                                start: place.start, end: place.end))
        VStack(alignment: .leading, spacing: 10) {
            if outline.isEmpty {
                Text(model.syntax.isAvailable ? "No clauses for \(place.label)." : "The clause data isn’t on this device yet.")
                    .font(.callout).foregroundStyle(Theme.muted)
            } else {
                if outline.hebrew && model.syntax.hasBHSA {
                    Picker("Analysis", selection: Binding(get: { etcbc }, set: { chosen = $0 })) {
                        Text("Clauses (MACULA)").tag(false)
                        Text("Clause types (ETCBC)").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .help("MACULA's clauses and roles, or ETCBC's BHSA clause atoms with their types: two analyses, kept apart")
                }
                if etcbc && outline.hebrew {
                    atoms(outline.atoms)
                } else {
                    key
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(lines) { line in
                            row(line, showVerse: line.id == 0 || lines[line.id - 1].verse != line.verse, hebrew: outline.hebrew)
                        }
                    }
                    if !outline.referents.isEmpty { referents(outline.referents) }
                    Text("Each line is a clause, indented under the one it belongs to (a main clause unless it says otherwise); a word opens its study. "
                         + (lines.contains { !$0.english.isEmpty } ? "English: the Berean Standard Bible’s, in its own order (\(StudyBible.id) isn’t aligned word by word)." : ""))
                        .font(.caption2).foregroundStyle(Theme.faint)
                    Text(model.syntax.attribution(hebrew: outline.hebrew)).font(.caption2).foregroundStyle(Theme.faint)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The colours' key, each role named in its colour.
    private var key: some View {
        HStack(spacing: 10) {
            ForEach(RoleColors.key, id: \.code) { k in
                Text(k.label).font(Theme.small.weight(.semibold)).foregroundStyle(RoleColors.color(k.code))
            }
            Text("other words").font(Theme.small).foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Words are coloured by role: subject, verb, object, predicate")
    }

    private func row(_ line: SyntaxData.Line, showVerse: Bool, hebrew: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(showVerse ? (line.verse == 0 ? "T" : "\(line.verse)") : "")
                .font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(ContentKind.crossReference.color)
                .frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                FlowLayout(spacing: 5) {
                    ForEach(SyntaxToken.of(line.units)) { token in word(token, hebrew: hebrew) }
                }
                if !line.english.isEmpty {
                    Text(line.english).font(Theme.display(13.5)).foregroundStyle(Theme.muted)
                        .environment(\.layoutDirection, .leftToRight)
                }
                // A main clause needs no saying; the others say where they stand.
                if line.resumes || (!line.place.isEmpty && line.place != "main clause") {
                    Text(line.place + (line.resumes ? ", continued" : "")).font(.caption2).foregroundStyle(Theme.faint)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .padding(.leading, 6)
            .overlay(alignment: .leading) {
                if line.depth > 0 { Rectangle().fill(ContentKind.original.color.opacity(0.35)).frame(width: 2) }
            }
            .padding(.leading, CGFloat(min(line.depth, 6)) * 18)
            Spacer(minLength: 0)
        }
        .environment(\.layoutDirection, hebrew ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(line.place), verse \(line.verse)")
    }

    @ViewBuilder private func word(_ token: SyntaxToken, hebrew: Bool) -> some View {
        let label = Text(token.text)
            .font(Theme.original(hebrew ? 22 : 18, hebrew: hebrew))
            .foregroundStyle(RoleColors.color(token.main.role))
            .opacity(token.linked ? 1 : 0.55)
        let role = model.syntax.label("role", token.main.role)
        if token.linked {
            if inSheet, let position = token.main.position {
                WordStudyLink(item: .init(kind: .word, id: token.main.strong, name: token.units.map(\.text).joined()),
                              at: WordAt(book: place.book, chapter: place.chapter, verse: token.main.verse, position: position)) { label }
                    .buttonStyle(.plain)
                    .accessibilityLabel(token.text + (role.map { ", \($0)" } ?? ""))
            } else {
                Button {
                    leaving()
                    model.study(token.main, book: place.book, chapter: place.chapter, text: token.units.map(\.text).joined())
                } label: { label }
                .buttonStyle(.plain)
                .help((role.map { "The \($0). " } ?? "") + "Opens its word study")
                .accessibilityLabel(token.text + (role.map { ", \($0)" } ?? ""))
            }
        } else {
            label.help("In the SBL Greek New Testament, not in the Nestle–Aland text the word study follows")
        }
    }

    private func referents(_ found: [SyntaxData.Referent]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Who they are").font(Theme.zoneTitle).foregroundStyle(Theme.ink)
            ForEach(found) { r in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(r.unit.verse == 0 ? "T" : String(r.unit.verse))").font(.caption2.monospacedDigit())
                        .foregroundStyle(ContentKind.crossReference.color)
                        .frame(width: 22, alignment: .trailing)
                    Text(r.unit.text).font(Theme.original(r.unit.hebrew ? 19 : 16, hebrew: r.unit.hebrew)).foregroundStyle(ContentKind.original.color)
                    Text(r.implied ? "MACULA links it to" : "→").font(Theme.small).foregroundStyle(Theme.muted)
                    FlowLayout(spacing: 6) {
                        ForEach(r.targets) { t in target(t) }
                    }
                }
            }
            Text("A pronoun’s referent, and what a verb with no subject word is linked to, as MACULA’s annotators read them.").font(.caption2).foregroundStyle(Theme.faint)
        }
        .padding(.top, 4)
    }

    @ViewBuilder private func target(_ t: SyntaxData.Target) -> some View {
        let chip = HStack(spacing: 4) {
            Text(t.word).font(Theme.original(t.hebrew ? 18 : 15, hebrew: t.hebrew)).foregroundStyle(ContentKind.original.color)
            Text(t.label).font(.caption2.bold()).foregroundStyle(ContentKind.crossReference.color)
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
        .contentShape(Rectangle())
        if let position = t.position, !t.strong.isEmpty {
            let at = WordAt(book: t.book, chapter: t.chapter, verse: t.verse, position: position)
            if inSheet {
                WordStudyLink(item: .init(kind: .word, id: t.strong, name: t.word), at: at) { chip }.buttonStyle(.plain)
            } else {
                Button {
                    leaving()
                    model.study(t.strong, original: t.word, at: at)
                } label: { chip }
                .buttonStyle(.plain)
                .help("The word study of \(t.word) in \(t.label)")
            }
        } else {
            chip
        }
    }

    /// BHSA's clause atoms, indented as BHSA indents them, each with its type and its phrases'
    /// functions.
    private func atoms(_ atoms: [SyntaxData.Atom]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(atoms.enumerated()), id: \.element.id) { i, a in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(i == 0 || atoms[i - 1].verse != a.verse ? "\(a.verse)" : "")
                        .font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(ContentKind.crossReference.color)
                        .frame(width: 22, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.text).font(Theme.original(22, hebrew: true)).foregroundStyle(ContentKind.original.color)
                        Group {
                            Text([a.type, a.kind, a.relation, a.textType].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption2).foregroundStyle(Theme.muted)
                            Text(a.phrases.map { "\($0.function.isEmpty ? $0.type : $0.function): \($0.text)" }.joined(separator: "  |  "))
                                .font(Theme.small).foregroundStyle(Theme.ink)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                    }
                    .padding(.leading, CGFloat(min(a.tab, 8)) * 14)
                    Spacer(minLength: 0)
                }
                .environment(\.layoutDirection, .rightToLeft)
            }
            Text("ETCBC’s clause atoms, indented as BHSA indents them, with each clause’s type and each phrase’s function. "
                 + "Its own analysis, beside MACULA’s, not merged with it.")
                .font(.caption2).foregroundStyle(Theme.faint)
            Text(model.syntax.bhsaAttribution).font(.caption2).foregroundStyle(Theme.faint)
        }
    }
}

/// The selected verses' clause outline, beside the selection bar (a popover on the Mac and a
/// roomy iPad, a sheet where there's no room for one).
struct ClauseOutlinePanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let s = model.selection {
                let place = OutlinePlace(book: model.location.book, chapter: model.location.chapter, start: s.start, end: min(s.end, s.start + 29))
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ZoneHeading("Clauses of \(place.label)", kind: .original)
                        ClauseOutlineView(place: place, leaving: { model.outliningClauses = false })
                    }
                    .padding(16)
                }
            } else {
                Text("Select verses to see their clauses.").foregroundStyle(Theme.muted).padding(16)
            }
        }
        .frame(minWidth: 360, idealWidth: 560, maxWidth: 700, minHeight: 240, idealHeight: 620)
        .accessibilityIdentifier("clause-outline")
    }
}

/// The clause outline as a page of the study sheet (from a word's clause).
struct ClauseOutlinePage: View {
    let place: OutlinePlace
    let close: () -> Void

    var body: some View {
        ScrollView {
            ClauseOutlineView(place: place, inSheet: true).padding(16)
        }
        .background(Theme.desk)
        .navigationTitle("Clauses of \(place.label)")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
    }
}

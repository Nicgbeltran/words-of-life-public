import SwiftUI

/// The library's subjects (Subjects.swift, docs/lanes/library-topics.md) where they show: the
/// Topic Guide's first page (the areas, each with its subjects), the guide's In the library (the
/// books, sections, sermons and documents on a subject), a work's page (its subjects and the Bible
/// books it cites), and the Bible books a subject's sections cite. "Subject" and "area" are the
/// names in the app; "topic" stays a Nave's or Torrey's entry.

/// The areas, each a card with its subjects as chips, the ones the library has most on darker;
/// a filter field narrows them. Picking one opens the Topic Guide on it.
struct SubjectAreasView: View {
    @Environment(AppModel.self) private var model
    let pick: (Subjects.Subject) -> Void
    @State private var filter = ""
    @State private var width: CGFloat = 700

    var body: some View {
        let areas = model.subjects.areas()
        let shown = matching(areas)
        let top = max(1, areas.flatMap(\.subjects).map(\.places).max() ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("What the library is about").font(.reading(16).weight(.semibold))
                Spacer(minLength: 0)
                TextField("Filter the subjects", text: $filter)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                    .accessibilityIdentifier("subjects.filter")
            }
            Text("\(areas.flatMap(\.subjects).count) subjects in \(areas.count) areas, found in the classic books, Spurgeon’s sermons and your vault. Pick one for everything on it.")
                .font(.caption).foregroundStyle(Theme.muted)
            // Columns as wide as the page allows (one in a narrow tile or on the iPhone).
            let columns = max(1, min(3, Int(width / 300)))
            // Not lazy: 19 areas, every subject reachable (VoiceOver, a UI test) without scrolling to it.
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(stride(from: 0, to: shown.count, by: columns)), id: \.self) { start in
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(shown[start..<min(start + columns, shown.count)]) { area in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(area.name).font(.reading(14).weight(.semibold))
                                Text(area.about).font(.caption2).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                                FlowLayout {
                                    ForEach(area.subjects) { s in
                                        Button { pick(s) } label: { SubjectChip(subject: s, weight: Double(s.places) / Double(top)) }
                                            .buttonStyle(.plain)
                                            .help("\(s.about) \(s.places.formatted()) places in \(s.works) works.")
                                            .accessibilityIdentifier("subject." + s.id)
                                    }
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.rule))
                        }
                        ForEach(0..<max(0, start + columns - shown.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
            }
            if shown.isEmpty { Text("No subject goes by those words.").font(.caption).foregroundStyle(Theme.muted) }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain)
            .accessibilityIdentifier("subjects.areas")
    }

    /// The areas with the subjects the filter names (by name, the words they go by, or the area).
    private func matching(_ areas: [Subjects.Area]) -> [Subjects.Area] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.count >= 2 else { return areas }
        let named = Set(model.subjects.named(q, most: 40).map(\.id))
        return areas.compactMap { a in
            if a.name.lowercased().contains(q) { return a }
            let kept = a.subjects.filter { named.contains($0.id) || $0.name.lowercased().contains(q) }
            return kept.isEmpty ? nil : Subjects.Area(id: a.id, name: a.name, about: a.about, subjects: kept)
        }
    }
}

/// A subject's chip, darker the more the library has on it.
struct SubjectChip: View {
    let subject: Subjects.Subject
    /// 0…1: how much the library has on it, against the most.
    var weight: Double = 0.5
    var body: some View {
        let w = min(1, max(0, weight))
        Text(subject.name)
            .font(.callout.weight(w > 0.45 ? .semibold : .regular))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .frame(minHeight: LibraryPage.touch ? 36 : 0)
            .background(ContentKind.book.color.opacity(0.06 + 0.22 * sqrt(w)), in: Capsule())
            .overlay(Capsule().strokeBorder(ContentKind.book.color.opacity(0.15 + 0.35 * sqrt(w))))
            .foregroundStyle(Theme.ink)
            .contentShape(Capsule())
    }
}

/// The Topic Guide's In the library on a subject: the books most about it, the sections, the
/// sermons, his vault's documents, the Bible books they cite, and the subjects near it. On a theme
/// that is no subject, the sections closest in meaning (`near`).
struct InTheLibrary: View {
    @Environment(AppModel.self) private var model
    let subject: Subjects.Subject?
    /// Sections closest in meaning to the theme ("book|ord", score), when meanings are on.
    var near: [(score: Float, ident: String)] = []
    let close: () -> Void
    var pick: (Subjects.Subject) -> Void = { _ in }
    @State private var more: Set<String> = []

    /// The subject's works, places, Bible books and neighbours, read on a worker once per subject
    /// (lane speed-audit, fix 8: six queries ran in the body at every redraw).
    @State private var loaded: Loaded?

    struct Loaded {
        var id: String
        var works: [Subjects.WorkScore]
        var sections: [Subjects.Place]
        var sermons: [Subjects.Place]
        var documents: [Subjects.Place]
        var bible: [(book: String, refs: Int)]
        var near: [Subjects.Subject]

        /// From a reader of its own (the window's keeps a cache of the main actor's).
        static func read(_ id: String, folder: URL) -> Loaded {
            let subjects = Subjects(folder: folder)
            return Loaded(id: id, works: subjects.works(on: id, most: 60),
                          sections: subjects.places(on: id, kinds: ["section"], most: 40),
                          sermons: subjects.places(on: id, kinds: ["sermon"], most: 20),
                          documents: subjects.places(on: id, kinds: ["vault"], most: 20),
                          bible: subjects.bible(of: id), near: subjects.neighbours(of: id))
        }
    }

    var body: some View {
        if let subject {
            let here = loaded?.id == subject.id ? loaded : nil
            // Works the Library lists (a vault folder of notes isn't one).
            let works = (here?.works ?? []).filter { w in model.catalog.contains { $0.id == w.work || $0.aliases.contains(w.work) } }
            let sections = here?.sections ?? []
            let sermons = here?.sermons ?? []
            let documents = here?.documents ?? []
            PageSection(title: "In the library: \(subject.name)", count: subject.places) {
                Text(subject.about).font(.callout).foregroundStyle(Theme.muted)
                // w1-doctrine: the subject's Doctrine page (the confessions side by side, their proof texts), a
                // look-up tab of its own beside the guide; the same subject again brings that tab forward.
                Button { model.libraryOpening = .doctrine(subject.id) } label: {
                    Label("Doctrine page", systemImage: "building.columns")
                }
                .buttonStyle(.borderless).font(.callout)
                .help("What the confessions in your library say on \(subject.name.lowercased()), side by side, with the verses they cite")
                .accessibilityIdentifier("guide.doctrinePage")
                if !works.isEmpty {
                    sub("The books most about it")
                    ForEach(limit(works, "works", 8)) { w in workRow(w) }
                    moreButton("works", works.count, 8)
                }
                if !sections.isEmpty {
                    sub("Sections on it")
                    ForEach(limit(sections, "sections", 10)) { p in placeRow(p) }
                    moreButton("sections", sections.count, 10)
                }
                if !sermons.isEmpty {
                    sub("Spurgeon’s sermons on it")
                    ForEach(limit(sermons, "sermons", 5)) { p in placeRow(p) }
                    moreButton("sermons", sermons.count, 5)
                }
                if !documents.isEmpty {
                    sub("In your vault")
                    ForEach(limit(documents, "documents", 5)) { p in placeRow(p) }
                    moreButton("documents", documents.count, 5)
                }
                let bible = here?.bible ?? []
                if !bible.isEmpty {
                    sub("Where in the Bible they cite")
                    BibleBooksStrip(counts: bible)
                }
                let near = here?.near ?? []
                if !near.isEmpty {
                    sub("Near it")
                    FlowLayout {
                        ForEach(near) { s in Button { pick(s) } label: { SubjectChip(subject: s) }.buttonStyle(.plain) }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("guide.inTheLibrary")
            .task(id: subject.id) {
                let (id, folder) = (subject.id, ReferenceData.folder)
                let read = await LatestSearch.onWorker { Loaded.read(id, folder: folder) }
                guard !Task.isCancelled else { return }
                loaded = read
            }
        } else if !near.isEmpty {
            PageSection(title: "In the books, close in meaning", count: near.count) {
                ForEach(near.prefix(more.contains("near") ? 30 : 8), id: \.ident) { hit in
                    if let row = sectionRow(hit.ident) { row }
                }
                if near.count > 8 && !more.contains("near") { Button("More") { more.insert("near") }.font(.caption).buttonStyle(.borderless) }
            }
        }
    }

    private func sub(_ text: String) -> some View {
        Text(text).font(.callout.weight(.semibold)).padding(.top, 4)
    }

    private func limit<T>(_ all: [T], _ key: String, _ n: Int) -> [T] { more.contains(key) ? all : Array(all.prefix(n)) }

    @ViewBuilder private func moreButton(_ key: String, _ count: Int, _ n: Int) -> some View {
        if count > n && !more.contains(key) {
            Button("All \(count)") { more.insert(key) }.font(.caption).buttonStyle(.borderless)
        }
    }

    private func workRow(_ w: Subjects.WorkScore) -> some View {
        let work = model.catalog.first { $0.id == w.work || $0.aliases.contains(w.work) }
        return Button {
            if let work {
                close()
                model.open(work)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(work?.title ?? w.work).font(.callout).multilineTextAlignment(.leading)
                    Text(work?.author ?? "").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(w.items == 1 ? "1 place" : "\(w.items) places").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(work == nil)
        .accessibilityIdentifier("subject.work")
    }

    private func placeRow(_ p: Subjects.Place) -> some View {
        Button { open(p) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(p.title).font(.callout).multilineTextAlignment(.leading)
                Text(workName(p.work) + " · \(p.words.formatted()) words").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("subject.place")
    }

    /// A section close in meaning ("book|ord"), as a row opening it.
    private func sectionRow(_ ident: String) -> AnyView? {
        let parts = ident.split(separator: "|")
        guard parts.count == 2, let ord = Int(parts[1]), let title = model.classicBooks.sectionTitle(book: String(parts[0]), ord: ord) else { return nil }
        return AnyView(placeRow(Subjects.Place(kind: "section", item: ident, work: "book:\(parts[0])", title: title, words: 0, score: 0)))
    }

    private func workName(_ work: String) -> String {
        model.catalog.first { $0.id == work || $0.aliases.contains(work) }?.title
            ?? (work.hasPrefix("vault:") ? String(work.dropFirst(6)) : work)
    }

    private func open(_ p: Subjects.Place) {
        switch p.kind {
        case "section":
            let parts = p.item.split(separator: "|")
            guard parts.count == 2, let ord = Int(parts[1]) else { return }
            close()
            model.openClassic(String(parts[0]), ord: ord, block: nil)
        case "sermon":
            if let id = Int(p.item) { model.libraryOpening = .sermon(id, at: nil) }
        default:
            if let id = model.vault.documentID(path: p.item) { model.vaultOpening = VaultData.Opening(id: id, at: nil) }
        }
    }
}

/// The 66 books as bars, each its count of references: where in the Bible a subject's sections, or
/// a work, cite. A bar shows its book and count when pressed (no hover on the iPad).
struct BibleBooksStrip: View {
    let counts: [(book: String, refs: Int)]
    @State private var pressed: String?

    var body: some View {
        let by = Dictionary(counts.map { ($0.book, $0.refs) }, uniquingKeysWith: +)
        let top = max(1, by.values.max() ?? 1)
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { g in
                let w = max(2, (g.size.width - 65) / 66)
                HStack(alignment: .bottom, spacing: 1) {
                    ForEach(OriginalSearch.books, id: \.self) { book in
                        let n = by[book] ?? 0
                        Rectangle()
                            .fill(n == 0 ? Theme.rule : (OriginalSearch.bookIndex[book] ?? 0) < 39 ? ContentKind.book.color : Theme.accent)
                            .opacity(n == 0 ? 1 : 0.35 + 0.65 * Double(n) / Double(top))
                            .frame(width: w, height: max(2, 40 * CGFloat(n) / CGFloat(top)))
                            .contentShape(Rectangle())
                            .onTapGesture { pressed = book }
                            .help("\(book): \(n) references")
                            .accessibilityElement()
                            .accessibilityLabel("\(book), \(n) references")
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(height: 42)
            HStack {
                Text("Genesis").font(.system(size: 9)).foregroundStyle(Theme.faint)
                Spacer()
                Text("Matthew").font(.system(size: 9)).foregroundStyle(Theme.faint)
                Spacer()
                Text("Revelation").font(.system(size: 9)).foregroundStyle(Theme.faint)
            }
            let most = counts.sorted { $0.refs > $1.refs }.prefix(5)
            Text(pressed.map { "\($0): \(by[$0] ?? 0) references" }
                 ?? "Most: " + most.map { "\($0.book) (\($0.refs.formatted()))" }.joined(separator: ", "))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// A work's subjects on its page (LibraryWorkPage) and where in the Bible it cites.
struct WorkSubjects: View {
    @Environment(AppModel.self) private var model
    let work: String

    var body: some View {
        let subjects = model.subjects.subjects(ofWork: work)
        let bible = model.subjects.bible(ofWork: work)
        if !subjects.isEmpty || !bible.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !subjects.isEmpty {
                    Text("What it’s about").font(.callout.weight(.semibold))
                    FlowLayout {
                        ForEach(subjects) { s in
                            Button { model.libraryOpening = .guide(s.subject.name) } label: { SubjectChip(subject: s.subject, weight: s.score * 4) }
                                .buttonStyle(.plain)
                                .help("\(s.items) of its places are on \(s.subject.name.lowercased()). Open the Topic Guide on it.")
                        }
                    }
                }
                if !bible.isEmpty {
                    Text("Where in the Bible it cites").font(.callout.weight(.semibold))
                    BibleBooksStrip(counts: bible)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("work.subjects")
        }
    }
}

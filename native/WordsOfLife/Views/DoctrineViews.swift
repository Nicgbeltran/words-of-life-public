import SwiftUI

/// A subject's Doctrine page (lane w1-doctrine; Model/Doctrine.swift): what the confessions say on it,
/// their articles side by side; the proof texts they cite, in NASB95, to tick and keep as a topic study;
/// the books in the library most about it and Strong's contents on it; and his own writing there. With no subject (`id` ""), the
/// subjects to choose from. A look-up tab (TabPage.isLookUp): the next subject opened turns it.
struct DoctrinePage: View {
    @Environment(AppModel.self) private var model
    let id: String
    let close: () -> Void

    var body: some View {
        if id.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(title: "Doctrine", subtitle: "Pick a subject for what the confessions in your library say on it, side by side, with the verses they cite.")
                SubjectAreasView { model.libraryOpening = .doctrine($0.id) }
            }
        } else {
            DoctrineSubjectPage(id: id, close: close)
        }
    }
}

/// One subject as a doctrine.
struct DoctrineSubjectPage: View {
    @Environment(AppModel.self) private var model
    let id: String
    let close: () -> Void
    @State private var loaded: Doctrine.Loaded?
    /// What the page shows of his study and the Bible, worked out once per subject on the main actor
    /// (the body reads nothing).
    @State private var mine: Mine?
    @State private var allProofs = false
    /// Ticked proof texts (their ids) and the new study's title: the Topic Guide's pattern.
    @State private var ticked: Set<String> = []
    @State private var title = ""
    @State private var savedLine = ""
    @State private var savedUID: String?

    struct Mine {
        var id: String
        var passages: [String: OpenLibrary.Passage]
        var notes: [Note]
        var studies: [TopicStudy]
    }

    var body: some View {
        let here = loaded?.id == id ? loaded : nil
        VStack(alignment: .leading, spacing: 16) {
            if let here, let subject = here.subject {
                PageHeader(title: subject.name, subtitle: [here.area, subject.about].filter { !$0.isEmpty }.joined(separator: " · "))
                confessions(here)
                proofs(here)
                works(here)
                writing(here)
            } else if here != nil {
                Text("That subject isn’t in your library’s subjects.").foregroundStyle(.secondary)
            } else {
                ProgressView("Reading the confessions…").frame(maxWidth: .infinity, alignment: .leading)
            }
            Attribution(model.openLibrary.licence(kind: "creeds") + "; matched by their own headings and words, never by a guess. Scripture: NASB95.")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("doctrine.page")
        .task(id: "\(id)|\(allProofs)") {
            let subject = id
            if loaded?.id != subject || mine?.id != subject {
                let folder = ReferenceData.folder
                let read = await LatestSearch.onWorker { Doctrine.Loaded.read(subject, folder: folder) }
                guard !Task.isCancelled else { return }
                loaded = read
                if title.isEmpty { title = read.subject?.name ?? "" }
                // The verse text of the proof texts shown (20 until Show all), not of all of them: a subject's
                // articles can cite 300 passages, each a read of the NASB95 library on the main actor.
                mine = Mine(id: subject, passages: passages(Array(read.proofs.prefix(20))),
                            notes: model.notes(on: Doctrine.places(read.proofs)),
                            studies: model.topicStudies().filter { s in
                                s.deletedAt == nil && [s.title, s.query].contains { model.subjects.exactly($0)?.id == subject }
                            })
            }
            // Show all: the rest's verse text, twenty to a MainSteps turn, each run shown as it comes.
            guard allProofs, let read = loaded, read.id == subject else { return }
            let rest = read.proofs.dropFirst(20).filter { mine?.passages[$0.id] == nil }
            for batch in TopicStudies.batches(Array(rest), of: 20) {
                await MainSteps.step {
                    guard mine?.id == subject else { return }
                    for (key, value) in passages(batch) where mine?.passages[key] == nil { mine?.passages[key] = value }
                }
                if Task.isCancelled { return }
            }
        }
    }

    /// The NASB95 text of these proof texts (six verses at most each), by proof id.
    private func passages(_ proofs: [Doctrine.Proof]) -> [String: OpenLibrary.Passage] {
        let library = model.library
        return Dictionary(proofs.map { proof in
            let ref = Doctrine.toChapterEnd(proof.ref) { library.chapter($0, $1)?.verses.last?.number }
            return (proof.id, model.passage(ref, most: 6))
        }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: What the confessions say

    private func confessions(_ here: Doctrine.Loaded) -> AnyView {
        AnyView(PageSection(title: "What the confessions say", count: here.articles) {
            if here.columns.isEmpty {
                Text(Doctrine.noneLine(here.confessionCount)).font(.callout).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("doctrine.none")
            } else {
                Text(Doctrine.countLine(here) + ", side by side. Tap an article to read it in its confession.")
                    .font(.caption).foregroundStyle(Theme.muted)
                DoctrineColumns(spacing: 10) {
                    ForEach(here.columns) { column in DoctrineColumnCard(column: column) }
                }
            }
        })
    }

    // MARK: Proof texts

    private func proofs(_ here: Doctrine.Loaded) -> AnyView {
        let shown = allProofs ? here.proofs : Array(here.proofs.prefix(20))
        return AnyView(PageSection(title: here.proofsFromSubject ? "Verses the library cites on it" : "Proof texts", count: here.proofs.count) {
            if here.proofs.isEmpty {
                Text("No verses to show.").font(.callout).foregroundStyle(Theme.muted)
            } else {
                Text(here.proofsFromSubject ? "No confession matched, so these are the verses the library’s books cite most on it."
                     : "The verses the matched articles cite, those cited by most confessions first. Tick any to keep them as a topic study.")
                    .font(.caption).foregroundStyle(Theme.muted)
                ForEach(shown) { proof in proofRow(proof) }
                if here.proofs.count > 20 && !allProofs {
                    // The rest's verse text is read by the page's task, paced, once they're asked for.
                    Button("Show all \(here.proofs.count)") { allProofs = true }
                    .font(.caption).buttonStyle(.borderless)
                }
                saveBar(here)
            }
        })
    }

    private func proofRow(_ proof: Doctrine.Proof) -> some View {
        let on = ticked.contains(proof.id)
        return HStack(alignment: .top, spacing: 8) {
            Button {
                if on { ticked.remove(proof.id) } else { ticked.insert(proof.id) }
                savedLine = ""
            } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Theme.accent : Theme.muted)
                    .frame(minWidth: LibraryPage.touch ? 36 : 20, minHeight: LibraryPage.touch ? 36 : 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Keep \((mine?.id == id ? mine?.passages[proof.id]?.label : nil) ?? proof.ref.label)")
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("doctrine.tick.\(proof.id)")
            VStack(alignment: .leading, spacing: 2) {
                if let passage = mine?.id == id ? mine?.passages[proof.id] : nil {
                    PassageButton(passage: passage, lines: 4, leaving: close)
                } else {
                    Text(proof.ref.label).font(.callout)
                }
                if proof.confessions > 1 {
                    Text("Cited by \(proof.confessions) confessions").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Save N as a topic study / Add N to a topic study…, then Saved “…” with Open study (the Topic
    /// Guide's words).
    @ViewBuilder private func saveBar(_ here: Doctrine.Loaded) -> some View {
        if !ticked.isEmpty {
            let n = ticked.count
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    TextField("Title", text: $title).textFieldStyle(.roundedBorder).frame(width: 220)
                    saveButtons(here, n)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Title", text: $title).textFieldStyle(.roundedBorder)
                    HStack(spacing: 8) { saveButtons(here, n); Spacer(minLength: 0) }
                }
            }
            .padding(10)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
            // Its own identifier without taking its buttons' (an identifier on a container replaces theirs).
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("doctrine.saveBar")
        } else if !savedLine.isEmpty, let uid = savedUID {
            HStack(spacing: 8) {
                Label(savedLine, systemImage: "checkmark.circle").font(.callout).lineLimit(2)
                PushLink(value: OpenLibrary.Page.study(uid)) { Text("Open study") }.buttonStyle(.borderless)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("doctrine.saved")
        }
    }

    @ViewBuilder private func saveButtons(_ here: Doctrine.Loaded, _ n: Int) -> some View {
        Button("Save \(n) as a topic study") { save(here, into: nil) }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("doctrine.save")
        let studies = model.topicStudies().filter { $0.deletedAt == nil }
        if !studies.isEmpty {
            Menu("Add \(n) to a topic study…") {
                ForEach(studies, id: \.uid) { study in Button(study.title) { save(here, into: study.uid) } }
            }
            .menuStyle(.button).buttonStyle(.borderless).fixedSize()
        }
        Button("Clear") { ticked = [] }.buttonStyle(.borderless)
    }

    private func save(_ here: Doctrine.Loaded, into uid: String?) {
        let name = here.subject?.name ?? "this subject"
        let reason = here.proofsFromSubject ? "cited in the library on \(name.lowercased())" : "proof text in the confessions on \(name.lowercased())"
        let items = here.proofs.filter { ticked.contains($0.id) }.flatMap { Doctrine.studyItems($0.ref, reason: reason, library: model.library) }
        guard !items.isEmpty else { return }
        do {
            if let uid, let study = model.topicStudy(uid) {
                let result = try model.actions.addToStudy(uid, items: items, library: model.library)
                (savedLine, savedUID) = (TopicStudies.addedLine(result, to: study.title), uid)
            } else {
                let study = try model.actions.createStudy(title: title.isEmpty ? name : title, query: name, introduction: "", items: items,
                                                          library: model.library)
                (savedLine, savedUID) = ("Saved “\(study.title)”", study.uid)
            }
            model.message = savedLine
            ticked = []
            model.changed()
        } catch { model.report(error) }
    }

    // MARK: In the library: the books most about it, and Strong's contents

    private func works(_ here: Doctrine.Loaded) -> AnyView {
        let listed = here.works.compactMap { w in model.catalog.first { $0.id == w.work || $0.aliases.contains(w.work) }.map { (w, $0) } }
        guard !listed.isEmpty || !here.strong.isEmpty else { return AnyView(EmptyView()) }
        // Every kind of work the subjects place on it (the Topic Guide's In the library list, by its name).
        return AnyView(PageSection(title: "In the library", count: listed.count + here.strong.count) {
            if !listed.isEmpty {
                Text("The books most about it").font(.callout.weight(.semibold)).accessibilityIdentifier("doctrine.books")
            }
            ForEach(Array(listed.prefix(10)), id: \.0.id) { score, work in
                Button { close(); model.open(work) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(work.title).font(.callout).multilineTextAlignment(.leading)
                            Text(work.author).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(score.items == 1 ? "1 place" : "\(score.items) places").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !here.strong.isEmpty {
                Text("Strong’s Systematic Theology, by its contents").font(.callout.weight(.semibold)).padding(.top, 4)
                ForEach(here.strong) { place in
                    Button {
                        close()
                        model.facsimileOpening = FacsimileTarget(facsimile: place.facsimile, page: place.page)
                    } label: {
                        Text(Doctrine.strongLabel(place)).font(.callout).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("doctrine.strong")
                }
            }
        })
    }

    // MARK: His writing

    private func writing(_ here: Doctrine.Loaded) -> AnyView {
        let mine = self.mine?.id == id ? self.mine : nil
        let notes = mine?.notes ?? [], studies = mine?.studies ?? []
        return AnyView(PageSection(title: "Your writing on it", count: notes.count + studies.count + here.documents.count) {
            if notes.isEmpty && studies.isEmpty && here.documents.isEmpty {
                Text("Nothing of yours on it yet: tick proof texts above to begin a topic study.").font(.callout).foregroundStyle(Theme.muted)
            }
            ForEach(studies, id: \.uid) { s in
                PushLink(value: OpenLibrary.Page.study(s.uid)) {
                    Label("\(s.title) · \(TopicStudies.items(s).count) items", systemImage: "list.bullet.rectangle").font(.callout)
                }
                .buttonStyle(.borderless)
            }
            ForEach(Array(notes.prefix(12)), id: \.uid) { note in
                Button { close(); model.reveal(note) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Your note on \(model.heading(note.anchor))").font(.caption.bold()).foregroundStyle(Theme.accent)
                        Text(model.actions.body(note)).font(.caption).lineLimit(2).foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if notes.count > 12 { Text("and \(notes.count - 12) more notes on these verses").font(.caption2).foregroundStyle(.secondary) }
            ForEach(here.documents) { doc in
                Button {
                    if let docID = model.vault.documentID(path: doc.item) { model.vaultOpening = VaultData.Opening(id: docID, at: nil) }
                } label: {
                    Label(doc.title, systemImage: "books.vertical").font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        })
    }
}

/// One confession's matched articles: its name, then each article (its heading once where several
/// sections share it), its words folded to six lines; a tap opens it in its confession.
struct DoctrineColumnCard: View {
    let column: Doctrine.Column

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(column.document).font(.reading(14).weight(.semibold))
                Text(column.year + (column.byWords ? " · found by its words" : "")).font(.caption2).foregroundStyle(Theme.muted)
            }
            ForEach(Array(column.articles.enumerated()), id: \.element.id) { i, a in
                let newHeading = i == 0 || column.articles[i - 1].heading != a.heading
                VStack(alignment: .leading, spacing: 2) {
                    PushLink(value: OpenLibrary.Page.creed(a.creed, item: a.ord)) {
                        Text(newHeading && !a.heading.isEmpty ? "\(a.label) \(a.heading)" : a.label)
                            .font(.callout.weight(newHeading ? .semibold : .regular)).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.borderless)
                    LongText(text: a.text, lines: 6, size: 13)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.rule))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("doctrine.column.\(column.creed)")
    }
}

/// Cards in columns chosen from the width offered (never measured): three on a wide page, two at an
/// iPad's portrait width, one on an iPhone. Rows as tall as their tallest card.
struct DoctrineColumns: Layout {
    var spacing: CGFloat = 10

    private func width(_ proposal: ProposedViewSize) -> CGFloat {
        guard let w = proposal.width, w.isFinite, w > 0 else { return 700 }
        return w
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> (column: CGFloat, heights: [CGFloat], n: Int) {
        let n = Doctrine.columnCount(for: width)
        let column = max(1, (width - spacing * CGFloat(n - 1)) / CGFloat(n))
        var heights: [CGFloat] = []
        for start in stride(from: 0, to: subviews.count, by: n) {
            let row = subviews[start..<min(start + n, subviews.count)]
            heights.append(row.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0)
        }
        return (column, heights, n)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = width(proposal)
        let r = rows(subviews, width: w)
        return CGSize(width: w, height: r.heights.reduce(0, +) + spacing * CGFloat(max(0, r.heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = rows(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, height) in r.heights.enumerated() {
            for i in 0..<r.n {
                let index = row * r.n + i
                guard index < subviews.count else { break }
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(i) * (r.column + spacing), y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: r.column, height: nil))
            }
            y += height + spacing
        }
    }
}

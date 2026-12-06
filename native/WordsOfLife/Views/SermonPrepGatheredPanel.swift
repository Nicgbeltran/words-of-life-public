import SwiftUI

// Gathered (lane w1-writing): beside a sermon preparation's steps, what he already has on its
// passage, each item with Add to Manuscript (into the preparation's manuscript at its cursor, the
// source as a footnote) and Open; Search Sermons and Every work open on the passage. Read after the
// page draws (paced through MainSteps), never in the first frame.

struct SermonPrepGatheredPanel: View {
    @Environment(AppModel.self) private var model
    let prep: SermonPrep
    let script: ManuscriptSession?
    @State private var items: [SermonPrepGatheredItem] = []
    @State private var loaded = false
    @State private var shown: Set<SermonPrepGatheredItem.Kind> = [.note, .highlight, .clipping, .sermonHeard, .spurgeon]

    private var key: String { (prep.passage?.formatted ?? "") + "|\(model.revision)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Gathered").font(Theme.zoneTitle)
            if let passage = prep.passage {
                Text("What you already have on \(passage.formatted)").font(Theme.small).foregroundStyle(Theme.muted)
                HStack(spacing: 8) {
                    Button("Search Sermons") { model.sermonSearch = .init(query: passage.formatted) }
                    Button("Every Source") { openEveryWork(passage) }
                }
                .buttonStyle(.bordered).controlSize(.small)
                .accessibilityIdentifier("sermonPrep.gathered.links")
                if !loaded { ProgressView().controlSize(.small) }
                ForEach(SermonPrepGatheredItem.Kind.allCases, id: \.self) { kind in
                    let group = items.filter { $0.kind == kind }
                    if !group.isEmpty { AnyView(section(kind, group)) }
                }
                if loaded, items.allSatisfy({ $0.kind == .verse }) {
                    Text("No notes, highlights, clippings or sermons on this passage yet.").font(Theme.small).foregroundStyle(Theme.faint)
                }
            } else {
                Text("Set the passage in Text to see what you already have on it.").font(Theme.small).foregroundStyle(Theme.muted)
            }
        }
        .task(id: key) { await gather() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sermonPrep.gathered")
    }

    private func section(_ kind: SermonPrepGatheredItem.Kind, _ group: [SermonPrepGatheredItem]) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { shown.contains(kind) }, set: { if $0 { shown.insert(kind) } else { shown.remove(kind) } })) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(group) { item in row(item) }
            }
        } label: {
            Text(kind.heading + " (\(group.count))").font(Theme.label)
        }
    }

    private func row(_ item: SermonPrepGatheredItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.title).font(Theme.small.weight(.semibold)).lineLimit(2)
            if !item.words.isEmpty { Text(item.words).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(item.kind == .verse ? 3 : 4) }
            HStack(spacing: 12) {
                if let insert = item.insert, let script {
                    Button("Add to Manuscript") { model.addToManuscript(script.uid, insert) }
                        .accessibilityIdentifier("sermonPrep.add." + item.id)
                }
                Button("Open") { open(item.open) }
            }
            .buttonStyle(.borderless).font(Theme.small)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.card))
    }

    private func gather() async {
        guard let passage = prep.passage else { items = []; loaded = true; return }
        // A burst of study changes gathers once, after it settles (the first gathering at once).
        if loaded {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
        }
        var found: [SermonPrepGatheredItem] = []
        await MainSteps.step {
            found += SermonPrepGathered.verses(passage) { model.library.chapter($0, $1) }
        }
        var words: [String: String] = [:]
        await MainSteps.step { words = model.actions.currentWords().mapValues(\.body) }
        guard !Task.isCancelled else { return }
        await MainSteps.step {
            let actions = model.actions, bible = StudyBible.id
            found += SermonPrepGathered.notes(actions.fetch(Note.self, #Predicate { $0.resource == bible }), words: words, passage: passage, actions: actions)
            found += SermonPrepGathered.highlights(actions.liveMarks(#Predicate { $0.resource == bible }), passage: passage)
        }
        await MainSteps.step {
            let actions = model.actions
            let cards = ((try? actions.clippingCollections()) ?? []).filter { $0.deletedAt == nil }.flatMap { (try? actions.clippings($0.uid)) ?? [] }
            found += SermonPrepGathered.clippings(cards, passage: passage)
            // The sermons he heard (`sermons()`: live ones, never a journal day; lane journal).
            found += SermonPrepGathered.sermonsHeard(actions.sermons(), passages: actions.fetch(SermonPassage.self), passage: passage)
        }
        await MainSteps.step {
            let first = SermonPrepGathered.bounds(passage)
            found += SermonPrepGathered.spurgeon(model.sermons.forPassage(book: passage.book, chapter: passage.chapter,
                                                                         start: first.start.1, end: passage.endChapter == nil ? first.end.1 : 999, quotingLimit: 0))
        }
        guard !Task.isCancelled else { return }
        items = found
        loaded = true
    }

    private func open(_ target: SermonPrepGatheredItem.Open) {
        switch target {
        case .note(let uid): if let note = model.actions.note(uid) { model.open(note) }
        case .passage(let ref): model.show(ref)
        case .clipping(let uid):
            if let card = try? model.actions.clipping(uid), let source = card.source { model.openClippingSource(source, excerpt: card.excerpt) }
        case .sermonHeard(let uid): model.openSermon(uid)
        case .spurgeon(let id, let at): model.libraryOpening = .sermon(id, at: at)
        }
    }

    private func openEveryWork(_ passage: PassageRef) {
        model.show(PassageRef(book: passage.book, chapter: passage.chapter, verse: passage.verse ?? 1))
        model.openBesideTab(EveryWork.columnID)
    }
}

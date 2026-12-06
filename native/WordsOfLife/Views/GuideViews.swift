import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The Topic Guide and topic studies in the native app (TopicGuide.swift, TopicStudies.swift; the
/// web app's src/Guide.tsx), as pages of the library's sheet: the guide for a theme, with a tick
/// beside everything that can be kept; your topic studies; and one study to read and edit.

/// A tick that adds or removes one thing from what will be saved. Adding to a study, what it
/// already holds shows ticked and can't be chosen again.
private struct Pick: View {
    let item: StudyItem
    @Binding var picked: [String: StudyItem]
    var have: Set<String> = []

    /// One tap, a button the library's size (lane library-fixes, W1-90): a switch needed a held tap in a
    /// scroll view.
    var body: some View {
        let held = have.contains(item.key), on = held || picked[item.key] != nil
        Button { picked[item.key] = picked[item.key] == nil ? item : nil } label: {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(on ? Theme.accent : Theme.muted)
                .frame(width: LibraryPage.touch ? 40 : 24, height: LibraryPage.touch ? 40 : 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(held)
        .help(held ? "Already in this study" : "Keep this in a topic study")
        .accessibilityLabel(item.reference.isEmpty ? "Keep this" : "Keep \(item.reference)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("guide.pick." + item.key)
    }
}

/// What's ticked in the Topic Guide, and its title: shared with the bar pinned at the page's foot
/// (LibraryPageView), the one place to save (W1-90). Its Save and Clear are asked through counters the
/// guide answers, so the guide's own save runs with what it found.
extension EnvironmentValues {
    @Entry var guideSelection: GuideSelection? = nil
}

/// The Topic Guide's foot while anything is ticked: the title, Save N as a topic study (or Add N to this
/// study) and Clear, above the keyboard.
struct GuideSaveBar: View {
    @Bindable var selection: GuideSelection

    var body: some View {
        if !selection.picked.isEmpty && (selection.canSave || selection.looking) {
            // The title on its own row where the row is narrow (an iPhone), beside the buttons where it fits.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { title.frame(width: 240); buttons; Spacer(minLength: 0) }
                VStack(alignment: .leading, spacing: 6) { title; HStack(spacing: 8) { buttons; Spacer(minLength: 0) } }
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.bar)
        } else if !selection.savedLine.isEmpty, let uid = selection.savedUID {
            HStack(spacing: 8) {
                Label(selection.savedLine, systemImage: "checkmark.circle").font(.callout).lineLimit(2)
                Spacer(minLength: 4)
                PushLink(value: OpenLibrary.Page.study(uid)) { Text("Open study") }.buttonStyle(.borderless)
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.bar)
            .accessibilityIdentifier("guide.saved")
        }
    }

    @ViewBuilder private var title: some View {
        if selection.into == nil {
            TextField("Title", text: $selection.title).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("guide.title")
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(selection.into == nil ? "Save \(selection.picked.count) as a topic study" : "Add \(selection.picked.count) to this study") {
            selection.saveAsked += 1
        }
        .buttonStyle(.borderedProminent)
        .disabled(!selection.canSave)
        .accessibilityIdentifier("guide.save")
        Button("Clear") { selection.picked = [:] }.buttonStyle(.borderless)
    }
}

struct GuidePage: View {
    @Environment(AppModel.self) private var model
    let start: String
    /// A study to add the ticked things to, instead of saving a new one.
    var into: String? = nil
    let close: () -> Void
    @State private var text = ""
    @State private var query = ""
    @State private var result: TopicGuide.Result?
    /// The ticks and title: the page's foot bar's (LibraryPageView), or this page's own.
    @Environment(\.guideSelection) private var shared
    @State private var own = GuideSelection()
    private var selection: GuideSelection { shared ?? own }
    private var picked: [String: StudyItem] {
        get { selection.picked }
        nonmutating set { selection.picked = newValue }
    }
    private var pickedBinding: Binding<[String: StudyItem]> { Binding(get: { selection.picked }, set: { selection.picked = $0 }) }
    private var title: String {
        get { selection.title }
        nonmutating set { selection.title = newValue }
    }
    @State private var order: [String] = []
    @State private var introduction = ""
    @State private var saved: TopicStudy?
    /// "Added 3 to “Prayer”", "Saved “Prayer”": the one confirmation (with Cross refs' Add).
    @State private var savedLine = ""
    /// This window's draft of a study not saved yet (StudyDrafts), put back once the guide is found.
    @State private var pendingDraft: StudyDrafts.Guide?

    @Environment(\.pageTab) private var host
    private var draftURL: URL { StudyDrafts.guide(Store.folder, slot: model.slot, host: host, into: into) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let study = into.flatMap({ model.topicStudy($0) }) {
                PageHeader(title: "Add from the guide on “\(study.query)”", subtitle: "Tick what to add to “\(study.title)”. What it holds already is ticked.")
            } else {
                PageHeader(title: "Topic Guide", subtitle: "One page for a theme: your notes, the key passages and why each is there, and what the library says. Tick what you want to keep and save it as a topic study.")
            }
            if into == nil { HStack {
                TextField("A theme: assurance, forgiving others, prayer…", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { query = text }
                    .accessibilityIdentifier("guide.query")
                Button("Look") { query = text }.disabled(TopicGuide.clean(text) == nil)
            } }
            if query.isEmpty && into == nil {
                PushLink(value: OpenLibrary.Page.studies) { Label("Your topic studies", systemImage: "folder") }
                    .buttonStyle(.borderless).font(.callout)
                // The library's subjects, area by area (Subjects.swift), where the six examples were.
                if model.subjects.isAvailable {
                    SubjectAreasView { s in text = s.name; query = s.name }
                }
            }
            if selection.looking { ProgressView("Looking…").font(.caption) }
            // No identifier on the results: `sections` is several views, so one would be set on each and
            // replace theirs (`guide.inTheLibrary`, which SubjectsUITests looks for; batch 10's gate).
            if let r = result { sections(r) }
        }
        .onAppear {
            // A study begun here in this window and not saved (its tab closed, a layout applied): back.
            if text.isEmpty, let draft = StudyDrafts.read(StudyDrafts.Guide.self, draftURL), !draft.query.isEmpty {
                pendingDraft = draft
                text = draft.query
                query = draft.query
            }
            // Adding to a study, the guide is on its theme.
            let first = into.flatMap { model.topicStudy($0)?.query } ?? start
            if text.isEmpty && !first.isEmpty { text = first; query = first }
        }
        .task(id: query) {
            guard !Task.isCancelled else { return }
            let requested = query
            let request = selection.beginQuery(requested)
            result = nil
            saved = nil
            savedLine = ""
            guard !requested.isEmpty else {
                pendingDraft = nil
                return
            }
            let found = await TopicGuide.guide(requested, model: model)
            guard !Task.isCancelled, query == requested,
                  selection.receive(found.map { shownItems($0) } ?? [], for: request) else { return }
            result = found
            if let draft = pendingDraft, draft.query == query, let r = result {
                picked = Dictionary(shownItems(r).filter { draft.keys.contains($0.key) }.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
                if !draft.title.isEmpty { title = draft.title }
                introduction = draft.introduction
                pendingDraft = nil
            }
        }
        .onChange(of: Set(picked.keys)) { keepDraft() }
        .onChange(of: selection.looking) { if !selection.looking { keepDraft() } }
        .onChange(of: selection.title) { keepDraft() }
        // The foot bar's Save (or Add).
        .onChange(of: selection.saveAsked) {
            guard let r = result else { return }
            if let into, let study = model.topicStudy(into) { add(r, to: study) } else { save(r) }
        }
        .onAppear { selection.into = into.flatMap { model.topicStudy($0)?.title } }
        .onChange(of: introduction) { keepDraft() }
    }

    /// What the study being added to holds already.
    private var have: Set<String> {
        guard let into, let study = model.topicStudy(into) else { return [] }
        return Set(TopicStudies.items(study).map(\.key))
    }

    @ViewBuilder
    private func sections(_ r: TopicGuide.Result) -> some View {
        let have = have
        if !r.installed {
            Text("The open library isn’t on this device yet (README › Open library).").font(.callout).foregroundStyle(.secondary)
        }
        if !r.meaning {
            Label("By names and words only: \(r.reason ?? "meanings are off").", systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
        } else if !r.versesIndexed || !r.libraryIndexed {
            Text(!r.versesIndexed ? "Verses join by meaning once the Bible is indexed (README › Search by meaning)."
                 : "Topics and articles join by meaning once the library is indexed (python3 -m server.meaning --library).")
                .font(.caption).foregroundStyle(.secondary)
        }
        saveBar(r)
        if !r.notes.isEmpty {
            PageSection(title: "Your notes", count: r.notes.count) {
                ForEach(r.notes) { hit in
                    if let note = model.actions.note(hit.uid) {
                        HStack(alignment: .top) {
                            Pick(item: TopicStudies.item(note: note, body: model.actions.body(note)), picked: pickedBinding, have: have)
                            Button {
                                close()
                                model.reveal(note)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.heading(note.anchor) + (hit.why == "passage" ? " · on a key passage" : hit.why == "words" ? " · uses its words" : ""))
                                        .font(.caption.bold()).foregroundStyle(Theme.accent)
                                    NoteBody(text: model.actions.body(note), compact: true).font(.callout).lineLimit(3)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        // What the library has on it: the subject the theme names (Subjects.swift), or the books'
        // sections closest in meaning.
        InTheLibrary(subject: r.subject, near: r.sections, close: close) { s in text = s.name; query = s.name }
        if !r.passages.isEmpty {
            PageSection(title: "Key passages", count: r.passages.count) {
                ForEach(r.passages) { p in
                    HStack(alignment: .top) {
                        Pick(item: TopicStudies.item(p), picked: pickedBinding, have: have)
                        VStack(alignment: .leading, spacing: 4) {
                            PassageButton(passage: p.passage, lines: 6, leaving: close)
                            FlowLayout {
                                if p.closeness != nil { Chip(text: "close in meaning", icon: "sparkles") }
                                ForEach(p.reasons, id: \.label) { reason in
                                    PushLink(value: Self.page(reason)) { Chip(text: reason.label) }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
        if !r.topics.isEmpty {
            PageSection(title: "Topics", count: r.topics.count) {
                ForEach(r.topics) { t in
                    HStack(alignment: .top) {
                        Pick(item: TopicStudies.item(t), picked: pickedBinding, have: have)
                        PushLink(value: OpenLibrary.Page.topic(t.row.id)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(t.row.name) (\(t.row.index))").font(.callout.weight(.semibold))
                                if !t.row.headings.isEmpty { Text(t.row.headings.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        if !r.articles.isEmpty {
            PageSection(title: "Articles", count: r.articles.count) {
                ForEach(r.articles) { a in
                    HStack(alignment: .top) {
                        Pick(item: TopicStudies.item(a), picked: pickedBinding, have: have)
                        PushLink(value: OpenLibrary.Page.article(a.row.id)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.row.title).font(.callout.weight(.semibold))
                                Text(TopicGuide.sourceNames[a.row.source] ?? a.row.source).font(.caption2).foregroundStyle(.secondary)
                                Text(a.row.snippet).font(.caption).lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        if !r.confessions.isEmpty {
            PageSection(title: "Confessions", count: r.confessions.count) {
                ForEach(r.confessions) { c in
                    HStack(alignment: .top) {
                        Pick(item: TopicStudies.item(c), picked: pickedBinding, have: have)
                        PushLink(value: OpenLibrary.Page.creed(c.item.creed, item: c.item.ord)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(c.item.document) \(c.item.label)").font(.callout.weight(.semibold))
                                if !c.item.question.isEmpty { Text(c.item.question).font(.caption.weight(.semibold)) }
                                Text(c.item.text).font(.caption).lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        if !r.fathers.isEmpty {
            PageSection(title: "Church fathers", count: r.fathers.count) {
                ForEach(r.fathers) { f in
                    HStack(alignment: .top) {
                        Pick(item: TopicStudies.item(f), picked: pickedBinding, have: have)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(f.entry.father)\(f.entry.year.map { " (\($0))" } ?? "") on \(f.passage)").font(.callout.weight(.semibold))
                            Text(f.entry.title).font(.caption2).foregroundStyle(.secondary)
                            LongText(text: f.entry.text, lines: 4, size: 13)
                        }
                    }
                }
            }
        }
        let vault = (r.hub.map { [$0] } ?? []) + r.documents
        if !vault.isEmpty {
            PageSection(title: "From your Obsidian vault", count: vault.count) {
                ForEach(vault) { d in
                    HStack(alignment: .top) {
                        if !d.path.isEmpty { Pick(item: TopicStudies.item(d), picked: pickedBinding, have: have) }
                        Button {
                            close()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.vaultOpening = .init(id: d.id, at: d.at) }
                        } label: { VaultRow(card: d) }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        if r.notes.isEmpty && r.passages.isEmpty && r.topics.isEmpty && r.articles.isEmpty && r.confessions.isEmpty && vault.isEmpty {
            Text("Nothing found for “\(r.query)”. Try other words for it.").foregroundStyle(.secondary)
        }
    }

    /// Ticked items, in the order the guide shows them, saved as a new study.
    @ViewBuilder
    private func saveBar(_ r: TopicGuide.Result) -> some View {
        // Saving, and what was saved, are the foot bar's (GuideSaveBar, W1-90).
        if shared == nil, let saved, !selection.canSave {
            PushLink(value: OpenLibrary.Page.study(saved.uid)) { Label("“\(saved.title)”: open it", systemImage: "checkmark.circle") }
                .buttonStyle(.borderless)
        } else if shared == nil, !picked.isEmpty {
            // Without the foot bar (a page drawn on its own), its Save here.
            Button("Save \(picked.count) as a topic study") { save(r) }.buttonStyle(.borderedProminent)
        }
    }

    /// Everything the guide shows, in its order.
    private func shownItems(_ r: TopicGuide.Result) -> [StudyItem] {
        var shown: [StudyItem] = []
        for hit in r.notes { if let n = model.actions.note(hit.uid) { shown.append(TopicStudies.item(note: n, body: model.actions.body(n))) } }
        shown += r.passages.map { TopicStudies.item($0) }
        shown += r.topics.map { TopicStudies.item($0) }
        shown += r.articles.map { TopicStudies.item($0) }
        shown += r.confessions.map { TopicStudies.item($0) }
        shown += r.fathers.map { TopicStudies.item($0) }
        shown += ((r.hub.map { [$0] } ?? []) + r.documents).map { TopicStudies.item($0) }
        return shown
    }

    /// The ticked items, in the order the guide shows them.
    private func chosen(_ r: TopicGuide.Result) -> [StudyItem] {
        shownItems(r).compactMap { picked[$0.key] }
    }

    /// What's ticked and typed, kept in this window's draft until it's saved.
    private func keepDraft() {
        guard pendingDraft == nil, !query.isEmpty, !selection.looking else { return }
        if selection.savedUID != nil, !selection.canSave { StudyDrafts.remove(draftURL); return }
        if picked.isEmpty && introduction.isEmpty {
            StudyDrafts.remove(draftURL)
        } else {
            if !StudyDrafts.write(StudyDrafts.Guide(query: query, keys: Array(picked.keys).sorted(), title: title, introduction: introduction), draftURL) {
                model.message = "Your new study couldn’t be kept in case the page closes: save it before closing it."
            }
        }
    }

    /// Adds the ticked things after what the study holds.
    /// Adds the ticked things after what the study holds, read now (`addToStudy`, lane library-fixes).
    private func add(_ r: TopicGuide.Result, to study: TopicStudy) {
        let added = chosen(r)
        guard !added.isEmpty else { return }
        do {
            let result = try model.actions.addToStudy(study.uid, items: added, library: model.library)
            saved = study
            selection.didSave()
            StudyDrafts.remove(draftURL)
            savedLine = TopicStudies.addedLine(result, to: study.title)
            (selection.savedLine, selection.savedUID) = (savedLine, study.uid)
            model.message = savedLine
            model.changed()
        } catch { model.report(error) }
    }

    private func save(_ r: TopicGuide.Result) {
        let chosen = chosen(r)
        // A repeated Save leaves the ticks and cannot create a duplicate study.
        guard !chosen.isEmpty, selection.canSave else { return }
        do {
            let study = try model.actions.createStudy(title: title, query: r.query, introduction: introduction, items: chosen, library: model.library)
            saved = study
            selection.didSave()
            introduction = ""
            StudyDrafts.remove(draftURL)
            savedLine = "Saved “\(study.title)”"
            (selection.savedLine, selection.savedUID) = (savedLine, study.uid)
            model.message = savedLine
            model.changed()
        } catch { model.report(error) }
    }

    static func page(_ reason: TopicGuide.Reason) -> OpenLibrary.Page {
        switch reason.kind {
        case "topic": .topic(Int(reason.id) ?? 0)
        case "article": .article(Int(reason.id) ?? 0)
        default: .creed(reason.id, item: reason.item)
        }
    }
}

/// Your topic studies, newest first, and those removed (recoverable).
struct TopicStudiesPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let all = model.topicStudies()
        let live = all.filter { $0.deletedAt == nil }, removed = all.filter { $0.deletedAt != nil }
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: "Topic studies", subtitle: "What you chose from a Topic Guide, kept as your own study.")
            PushLink(value: OpenLibrary.Page.guide("")) { Label("A new one from the Topic Guide", systemImage: "safari") }
                .buttonStyle(.borderless)
            // w1-frontdoor: its button is the Topic Guide link above.
            if live.isEmpty { EmptyPageHint(.topicStudies) }
            ForEach(live, id: \.uid) { s in
                PushLink(value: OpenLibrary.Page.study(s.uid)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title).font(.callout.weight(.semibold))
                        Text("on “\(s.query)” · \(TopicStudies.items(s).count) items · \(s.updatedAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !removed.isEmpty {
                PageSection(title: "Removed", count: removed.count) {
                    ForEach(removed, id: \.uid) { s in
                        HStack {
                            Text(s.title).foregroundStyle(.secondary)
                            Spacer()
                            Button("Restore") { model.save { try model.actions.removeStudy(s, restore: true) } }.buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }
}

/// One topic study: its title and introduction to edit, and its items, each as it reads now where it
/// can be found (passages in your NASB95, notes as they are) and as chosen where it can't.
struct TopicStudyPage: View {
    @Environment(AppModel.self) private var model
    let uid: String
    let close: () -> Void
    @State private var title = ""
    @State private var introduction = ""
    @State private var loaded = false
    @State private var saving: MarkdownFile?
    /// Each field's saved text as this editor shows it, or as it was when his unsaved words began
    /// (StudyDrafts): a save over a field that changed since is refused. Taken when the field is
    /// shown, never at the first keystroke, so a save made elsewhere before he types still counts
    /// (Codex, branch round 2). Per field: an item moved or the other field saved never counts.
    @State private var titleBase = ""
    @State private var introductionBase = ""
    // w1-doctrine: the summary he writes last, kept and refused as the introduction is; shown as a
    // one-line Write a summary until it holds words (lane w1-doctrine).
    @State private var summary = ""
    @State private var summaryBase = ""
    @State private var writingSummary = false
    /// The tab this editor is in (a study's own tab, or pushed in the topic studies' tab): its
    /// recovery files are its own, so two editors of one study never take each other's words.
    @Environment(\.pageTab) private var host
    /// A field whose save was refused because the study changed meanwhile: his words or that version.
    @State private var stale: String?
    /// Words not saved before, put back from this window's draft.
    @State private var restored = false

    var body: some View {
        if let study = model.topicStudy(uid) {
            let items = TopicStudies.items(study)
            VStack(alignment: .leading, spacing: 12) {
                if study.deletedAt != nil {
                    HStack {
                        Label("This study is removed.", systemImage: "trash").foregroundStyle(.secondary)
                        Button("Restore") { model.save { try model.actions.removeStudy(study, restore: true) } }
                    }
                }
                if restored {
                    Label("Your words not saved before are back.", systemImage: "arrow.uturn.backward.circle")
                        .font(.caption).foregroundStyle(Theme.accent)
                }
                if let field = stale {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("This study changed in another window or on another device since you began typing its \(field).")
                            .font(.callout)
                        HStack {
                            Button("Keep yours") { saveField(study, field, over: true) }.buttonStyle(.borderedProminent)
                            Button("Take that one") { takeTheirs(study, field) }.buttonStyle(.bordered)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.08)))
                    .accessibilityIdentifier("study.changedElsewhere")
                }
                TextField("Title", text: $title)
                    .font(.reading(24))
                    .textFieldStyle(.plain)
                    .onSubmit { if title != study.title { saveField(study, "title") } }
                    .onChange(of: title) { keepDraft(study, "title", title, saved: study.title) }
                    // Saved elsewhere while nothing's typed here: shown as it is now.
                    .onChange(of: study.title) { if title == titleBase { titleBase = study.title; title = study.title } }
                HStack {
                    Text("A topic study on “\(study.query)” · \(items.count) \(items.count == 1 ? "item" : "items")").font(.caption).foregroundStyle(.secondary)
                    if study.deletedAt == nil {
                        PushLink(value: OpenLibrary.Page.addTo(study.uid)) { Label("Add from the guide", systemImage: "plus") }
                            .font(.caption).buttonStyle(.borderless)
                    }
                }
                summaryField(study)
                TextField("Your introduction", text: $introduction, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...12)
                    .onChange(of: introduction) { keepDraft(study, "introduction", introduction, saved: study.introduction) }
                    .onChange(of: study.introduction) {
                        if introduction == introductionBase { introductionBase = study.introduction; introduction = study.introduction }
                    }
                if introduction != study.introduction {
                    Button("Save introduction") { saveField(study, "introduction") }
                        .buttonStyle(.borderedProminent)
                }
                if items.isEmpty { Text("Nothing in this study yet: add from the guide.").font(.callout).foregroundStyle(.secondary) }
                // w1-doctrine: Study order under his headings, or Bible order along the covenants.
                TopicStudyItems(study: study, items: items, close: close)
                HStack {
                    Button { saving = MarkdownFile(text: TopicStudies.markdown(study, items, model: model)) } label: { Label("Markdown…", systemImage: "square.and.arrow.down") }
                    Button { copy(TopicStudies.markdown(study, items, model: model)) } label: { Label("Copy as Markdown", systemImage: "doc.on.doc") }
                    Button {
                        StudyDocumentSheet.print(TopicStudies.printable(study, items, model: model, drawing: { StudyDocumentSheet.png($0, model) }), title: study.title)
                    } label: { Label("Print or save as PDF", systemImage: "printer") }
                    Spacer()
                    if study.deletedAt == nil {
                        Button("Remove this study", role: .destructive) { change(study) { try model.actions.removeStudy(study) } }
                    }
                }
                .buttonStyle(.borderless).font(.caption)
                Attribution("Scripture: \(StudyBible.id). Library excerpts as they read when chosen; their sources are named with each.")
            }
            .onAppear {
                if !loaded {
                    title = study.title
                    introduction = study.introduction
                    titleBase = study.title
                    introductionBase = study.introduction
                    summary = study.summary
                    summaryBase = study.summary
                    // Words typed in this tab and not saved (the tab closed, a layout applied, the iPad's
                    // drawing box over the window): back, with what they were typed over. Changed since
                    // there, he chooses (Keep yours / Take that one).
                    for field in ["title", "introduction", "summary"] {
                        guard let draft = StudyDrafts.read(StudyDrafts.Field.self, draftURL(field)) else { continue }
                        let saved = savedText(study, field)
                        guard draft.text != saved else { StudyDrafts.remove(draftURL(field)); continue }
                        set(field, text: draft.text, base: draft.from)
                        if draft.from != saved { stale = field }
                        restored = true
                    }
                    loaded = true
                }
            }
            .fileExporter(isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), document: saving,
                          contentType: UTType(filenameExtension: "md") ?? .plainText, defaultFilename: TopicStudies.filename(study.title)) { result in
                if case .failure(let error) = result { model.report(error) } else { model.message = "Study saved as Markdown" }
            }
        } else {
            Text("That study isn’t here.").foregroundStyle(.secondary)
        }
    }

    /// The items changed (moved, taken out, the study removed): the fields' unsaved words stay as they
    /// are, still typed over what they were (Codex, branch round 1: rebasing them let a save through
    /// over another window's).
    private func change(_ study: TopicStudy, _ work: () throws -> Void) {
        _ = model.save(work)
    }

    private func draftURL(_ field: String) -> URL { StudyDrafts.field(Store.folder, slot: model.slot, host: host, study: uid, field) }

    /// Kept as typed, until saved, with the saved text it was typed over (the field's base).
    private func keepDraft(_ study: TopicStudy, _ field: String, _ text: String, saved: String) {
        guard loaded else { return }
        let base = self.base(field)
        if text == saved {
            // Nothing unsaved: the words as saved now (then that's its base).
            set(field, base: saved)
            StudyDrafts.remove(draftURL(field))
            return
        }
        // Anything else is kept, even his words typed back to the base while another window saved
        // other words (Codex, round 3): they come back, and the save offers the choice.
        if !StudyDrafts.write(StudyDrafts.Field(text: text, from: base), draftURL(field)) {
            model.message = "Your words couldn’t be kept in case the page closes: save them before closing it."
        }
    }

    /// Saves one field, if it's still as it was when he began typing (`over`: his words over what's
    /// there now, chosen). The other field's unsaved words stay as they are.
    private func saveField(_ study: TopicStudy, _ field: String, over: Bool = false) {
        do {
            switch field {
            case "title":
                try model.actions.updateStudy(study, title: title, expectedTitle: over ? nil : titleBase, library: model.library)
            case "summary":
                try model.actions.updateStudy(study, expectedSummary: over ? nil : summaryBase, summary: summary, library: model.library)
            default:
                try model.actions.updateStudy(study, introduction: introduction, expectedIntroduction: over ? nil : introductionBase,
                                              library: model.library)
            }
            set(field, text: savedText(study, field), base: savedText(study, field))
            StudyDrafts.remove(draftURL(field))
            if stale == field { stale = nil }
            restored = false
            model.changed()
        } catch is TopicStudies.ChangedElsewhere {
            stale = field
        } catch { model.report(error) }
    }

    /// The version saved elsewhere, in place of his words for this field.
    private func takeTheirs(_ study: TopicStudy, _ field: String) {
        set(field, text: savedText(study, field), base: savedText(study, field))
        StudyDrafts.remove(draftURL(field))
        stale = nil
    }

    // MARK: w1-doctrine: the three fields (title, introduction, summary)

    private func savedText(_ study: TopicStudy, _ field: String) -> String {
        switch field {
        case "title": study.title
        case "summary": study.summary
        default: study.introduction
        }
    }

    private func base(_ field: String) -> String {
        switch field {
        case "title": titleBase
        case "summary": summaryBase
        default: introductionBase
        }
    }

    /// Sets a field's words and/or the saved words they were typed over.
    private func set(_ field: String, text: String? = nil, base: String? = nil) {
        switch field {
        case "title":
            if let text { title = text }
            if let base { titleBase = base }
        case "summary":
            if let text { summary = text }
            if let base { summaryBase = base }
        default:
            if let text { introduction = text }
            if let base { introductionBase = base }
        }
    }

    /// The summary he writes last: a one-line Write a summary until it holds words (or he opens it),
    /// then the field at the top, above the introduction.
    @ViewBuilder private func summaryField(_ study: TopicStudy) -> some View {
        if !summary.isEmpty || !study.summary.isEmpty || writingSummary {
            VStack(alignment: .leading, spacing: 4) {
                Text("Summary").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TextField("Your summary: written last, once the passages are read and grouped", text: $summary, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...10)
                    .onChange(of: summary) { keepDraft(study, "summary", summary, saved: study.summary) }
                    .onChange(of: study.summary) { if summary == summaryBase { summaryBase = study.summary; summary = study.summary } }
                    .accessibilityIdentifier("study.summary")
                if summary != study.summary {
                    Button("Save summary") { saveField(study, "summary") }.buttonStyle(.borderedProminent)
                }
            }
        } else if study.deletedAt == nil {
            Button { writingSummary = true } label: { Label("Write a summary", systemImage: "text.alignleft") }
                .buttonStyle(.borderless).font(.caption)
                .help("What the study comes to, written last, once the passages are read and grouped")
                .accessibilityIdentifier("study.writeSummary")
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        model.message = "Copied as Markdown"
    }
}

/// One item of a study, current where it can be found again.
struct StudyItemView: View {
    @Environment(AppModel.self) private var model
    let item: StudyItem
    let close: () -> Void

    var body: some View {
        switch item.kind {
        case "passage":
            let ref = OpenLibrary.Ref(book: item.place("book"), start: OpenLibrary.position(item.number("chapter"), item.number("start")),
                                      finish: OpenLibrary.position(item.number("chapter"), item.number("end")))
            PassageButton(passage: model.passage(ref, most: 40), lines: 30, leaving: close)
            if let reasons = item.snapshot["reasons"] as? [String], !reasons.isEmpty {
                Text(reasons.joined(separator: "; ")).font(.caption).italic().foregroundStyle(.secondary)
            }
        case "note":
            if let note = model.actions.note(item.place("note_id")), note.deletedAt == nil {
                Button {
                    close()
                    model.reveal(note)
                } label: {
                    Text("Your note on \(model.heading(note.anchor))").font(.caption.bold()).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.borderless)
                NoteBody(text: model.actions.body(note))
                if model.actions.current(note)?.uid != item.place("revision") {
                    Text("Changed since you added it; this is how it reads now.").font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("Your note on \(item.text("label")) (no longer in your study; as it read)").font(.caption.bold()).foregroundStyle(.secondary)
                NoteBody(text: item.text("body"))
            }
        case "topic":
            let id = model.openLibrary.topicKeys().first { $0.value == item.place("key") }?.key
            label("Topic: \(item.text("name")) (\(item.text("source_name")))", page: id.map { .topic($0) })
            let headings = item.snapshot["headings"] as? [String] ?? []
            if !headings.isEmpty { Text(headings.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
        case "article":
            label("\(item.text("title")) (\(item.text("source_name")))", page: model.openLibrary.articleID(source: item.place("source"), key: item.place("key")).map { .article($0) })
            Text(item.text("snippet")).font(.caption)
        case "confession":
            label("\(item.text("document")) \(item.text("label"))", page: .creed(item.place("creed"), item: item.number("ord")))
            if !item.text("question").isEmpty { Text(item.text("question")).font(.caption.weight(.semibold)) }
            LongText(text: item.text("text"), lines: 6, size: 13)
        case "father":
            Text("\(item.text("father")) on \(item.text("on"))").font(.callout.weight(.semibold))
            Text(item.text("title")).font(.caption2).foregroundStyle(.secondary)
            LongText(text: item.text("text"), lines: 6, size: 13)
        case "vault":
            let place = [item.text("collection"), item.text("date")].filter { !$0.isEmpty }.joined(separator: ", ")
            if let id = model.vault.documentID(path: item.place("path")) {
                Button("\(item.text("title"))" + (place.isEmpty ? "" : " (\(place))")) {
                    close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { model.vaultOpening = .init(id: id, at: nil) }
                }
                .font(.callout.weight(.semibold)).buttonStyle(.borderless)
            } else {
                Text("\(item.text("title"))" + (place.isEmpty ? "" : " (\(place))")).font(.callout.weight(.semibold))
            }
            Text(item.text("excerpt")).font(.caption).lineLimit(4)
        default:
            Text(item.reference)
        }
    }

    @ViewBuilder
    private func label(_ text: String, page: OpenLibrary.Page?) -> some View {
        if let page {
            PushLink(value: page) { Text(text).font(.callout.weight(.semibold)) }.buttonStyle(.borderless)
        } else {
            Text(text).font(.callout.weight(.semibold))
        }
    }
}

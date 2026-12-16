import SwiftUI

/// Your works, verse by verse (Model/VerseByVerse.swift, docs/lanes/verse-by-verse.md): a column tab
/// that reads the works he picked down the chapter, each verse's comments together in his order,
/// each drawn as a commentary tab's entry is (BesideEntry, named with its work). Linked, the verse
/// being read stays at the top, as in a commentary tab. The works are Your works, ticked and ordered
/// in the sheet Every work uses (Templates…, CommentaryOrderSheet), in the template showing on this device;
/// while he has none, his recent commentaries stand in (as in Every work, decision 137), so the tab
/// never opens a sheet by itself (the iPad mid-sermon).
struct VerseByVerseColumn: View {
    @Environment(AppModel.self) private var model
    /// The verse to keep at the top: the verse being read (linked), else the selection's.
    let focus: Int?
    /// Back to one work at a time (the last commentary chosen).
    let oneWork: () -> Void
    /// Everything on the verse being read, in a tab alongside (Every Source's third mode, lane
    /// Everything beside); nil where there's no such tab to open.
    var everything: (() -> Void)? = nil
    /// At the head's end: a column tab's + (lane Every tab, E3).
    var accessory: AnyView? = nil
    @AppStorage("studyColumnRecentCommentaries") private var recent = ""
    @State private var choosing = false
    @State private var memo = VerseByVerseMemo()

    var body: some View {
        let book = model.location.book, chapter = model.location.chapter
        let chosen = model.commentaryOrder.works
        let standIn = chosen.isEmpty
        let ids = standIn ? standIns : chosen
        let works = memo.works(ids, book: book, chapter: chapter, model: model)
        let groups = memo.groups
        let current = VerseByVerse.current(groups, verse: focus)
        VStack(spacing: 0) {
            head(ids: ids, works: works, standIn: standIn)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    entries(ids: ids, works: works, groups: groups, current: current, book: book, chapter: chapter)
                        .padding(.horizontal, 12).padding(.bottom, 24)
                }
                .onAppear { pin(proxy, current, animated: false) }
                .onChange(of: "\(ids.joined(separator: ","))|\(book)|\(chapter)") { pin(proxy, current, animated: false) }
                .onChange(of: current) { pin(proxy, current, animated: true) }
            }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.sheet)
        .sheet(isPresented: $choosing) { CommentaryOrderSheet {} }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("verse-by-verse")
    }

    /// While he has no works: the commentary chosen last and his recent picks, three at most.
    private var standIns: [String] {
        let known = Set(model.commentaryWorks.map(\.id))
        var out: [String] = []
        for id in [AppModel.usualCommentary] + recent.split(separator: ",").map(String.init) where known.contains(id) && !out.contains(id) {
            out.append(id)
        }
        return Array(out.prefix(3))
    }

    /// "Verse by verse", the template, One work; the works as one row of chips that scrolls
    /// (greyed with nothing on this chapter), so the head stays two lines beside the drawing box.
    private func head(ids: [String], works: [OpenLibrary.ChapterCommentary], standIn: Bool) -> some View {
        let found = Dictionary(works.map { ($0.source.id, $0) }, uniquingKeysWith: { a, _ in a })
        let names = Dictionary(model.commentaryWorks.map { ($0.id, $0.short) }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                // Chosen from the width offered (a narrow tile is 280 points): the title and named
                // buttons, else the buttons as icons (Codex, round 1).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Label("Verse by verse", systemImage: "list.bullet.indent")
                            .font(Theme.cardTitle).foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .fixedSize()
                        Spacer(minLength: 0)
                        headButtons(named: true)
                    }
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        headButtons(named: false)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                if let accessory { accessory }
            }
            if !ids.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if standIn {
                            Text("Recent, until you choose:").font(.caption).foregroundStyle(Theme.muted).fixedSize()
                        }
                        ForEach(ids.filter { names[$0] != nil }, id: \.self) { id in
                            let count = found[id].map(VerseByVerse.count) ?? 0
                            Button { choosing = true } label: { Chip(text: names[id] ?? id, count: count) }
                                .buttonStyle(.plain)
                                .fixedSize()
                                .opacity(count == 0 ? 0.45 : 1)
                                .help(count == 0 ? "Nothing on this chapter" : "\(count) comments on this chapter")
                                .accessibilityIdentifier("verse-by-verse-work-\(id)")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    /// The template (its name: a menu of the templates and Templates…), One work and Everything,
    /// named or as icons (lane Commentary templates: Verse by verse mixes the template's works).
    private func headButtons(named: Bool) -> some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Template", selection: Binding(get: { model.commentaryTemplateShowing }, set: { model.showCommentaryTemplate($0) })) {
                    ForEach(model.commentaryTemplates, id: \.uid) { Text($0.name).tag($0.uid) }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Templates…", systemImage: "list.number") { choosing = true }
                    .accessibilityIdentifier("verse-by-verse-templates")
            } label: {
                if named { Chip(text: model.commentaryTemplateName, icon: "list.number") } else { Chip(text: "", icon: "list.number") }
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .help("\(model.commentaryTemplateName): the template whose ticked works mix here (tick them and drag them into order in Templates…; which template shows is this device's choice)")
            .accessibilityLabel("Template: \(model.commentaryTemplateName)")
            .accessibilityIdentifier("verse-by-verse-works")
            if let everything {
                Button(action: everything) {
                    if named { Chip(text: "Everything", icon: "square.stack.3d.up") } else { Chip(text: "", icon: "square.stack.3d.up") }
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Everything: every book, sermon, father, confession and note of yours that cites the verse, in a tab beside this one")
                .accessibilityLabel("Everything")
                .accessibilityIdentifier("verse-by-verse-everything")
            }
            Button(action: oneWork) {
                if named { Chip(text: "One work", icon: "text.book.closed") } else { Chip(text: "", icon: "text.book.closed") }
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Back to one commentary at a time")
            .accessibilityLabel("One work")
            .accessibilityIdentifier("verse-by-verse-one-work")
        }
    }

    @ViewBuilder
    private func entries(ids: [String], works: [OpenLibrary.ChapterCommentary], groups: [VerseByVerse.Group], current: VerseByVerse.Group.ID?,
                         book: String, chapter: Int) -> some View {
        let place = book == "Psalms" ? "Psalm \(chapter)" : "\(book) \(chapter)"
        let lastVerse = model.chapter?.verses.last?.number ?? 999
        LazyVStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: 1).id("top")
            if !model.openLibrary.isAvailable {
                Text("The commentaries aren’t on this device yet (README › Open library).").font(.caption).foregroundStyle(.secondary)
            } else if ids.isEmpty {
                Text("Tick the commentaries to read together, verse by verse.").font(.callout).foregroundStyle(Theme.muted)
                Button("Templates…") { choosing = true }
                    .accessibilityIdentifier("verse-by-verse-choose")
            } else if groups.isEmpty {
                Text("None of these works has anything on \(place).").font(.callout).foregroundStyle(Theme.muted)
                Button("Templates…") { choosing = true }
            } else {
                // A comment's Greek links to the word study when its verses have the word.
                let greek = works.contains { $0.source.kind != "vault" && $0.entries.contains { CommentGreek.hasGreek($0.text) } }
                    ? model.reference.chapterGreek(book: book, chapter: chapter) : []
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.whole ? "On \(place) as a whole" : "Verse \(group.verse)")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.top, 6)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.items) { item in
                            BesideEntry(entry: item.entry, source: item.source.id, sourceName: item.source.name, greek: greek,
                                        current: group.id == current && item.id == group.items.first?.id, lastVerse: lastVerse,
                                        work: item.source.short)
                        }
                    }
                    .id(group.id)
                }
                ForEach(works.filter { $0.source.kind != "vault" }, id: \.source.id) { work in
                    Attribution(OpenLibrary.credit(work.source))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The verse being read at the top, or the top when every group starts later.
    private func pin(_ proxy: ScrollViewProxy, _ current: VerseByVerse.Group.ID?, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(current ?? "top", anchor: .top) }
            } else {
                proxy.scrollTo(current ?? "top", anchor: .top)
            }
        }
    }
}

/// Each work's chapter read once per chapter and works, not on every redraw (the column redraws as
/// the reading moves).
final class VerseByVerseMemo {
    private var key = ""
    private var read: [OpenLibrary.ChapterCommentary] = []
    private(set) var groups: [VerseByVerse.Group] = []

    @MainActor
    func works(_ ids: [String], book: String, chapter: Int, model: AppModel) -> [OpenLibrary.ChapterCommentary] {
        let now = "\(book)|\(chapter)|\(ids.joined(separator: ","))|\(model.openLibrary.isAvailable)"
        if now != key {
            key = now
            read = VerseByVerse.works(ids) { model.columnCommentary($0, book: book, chapter: chapter) }
            groups = VerseByVerse.groups(read)
        }
        return read
    }
}

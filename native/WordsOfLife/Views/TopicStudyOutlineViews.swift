import SwiftUI

/// A topic study's items (lane w1-doctrine; Model/TopicStudies+Outline.swift): in Study order under his
/// headings (+ Heading, Put under, rename, move, remove and restore a heading; ↑ ↓ within a heading), or
/// in Bible order, a view only, with bands where each covenant begins. Each passage shows the verse before
/// and after it.
struct TopicStudyItems: View {
    @Environment(AppModel.self) private var model
    let study: TopicStudy
    let items: [StudyItem]
    let close: () -> Void
    /// Bible order: a view, never kept (a study opens in Study order).
    @State private var bible = false
    /// A new heading being named, and the item to put under it once made (Put under › New heading…).
    @State private var newHeading: String?
    @State private var newHeadingFor: String?
    /// The heading being renamed, its words, and its name when renaming began.
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var renameBase = ""
    @State private var showRemoved = false
    /// Each passage's verse before and after, kept by its item key: read once per passage, paced through
    /// MainSteps, never again for ↑ ↓, Put under or a removal (only a passage new to the study is read).
    @State private var context: [String: (before: TopicStudies.ContextVerse?, after: TopicStudies.ContextVerse?)] = [:]

    var body: some View {
        // A heading made, renamed or regrouped (here, in another window, by Claude or by sync) bumps the revision.
        let _ = model.revision
        let records = model.actions.studyHeadings(study.uid)
        let headings = records.map(TopicStudies.heading)
        let live = study.deletedAt == nil
        VStack(alignment: .leading, spacing: 12) {
            if !items.isEmpty {
                head(live: live)
            }
            if let name = newHeading { newHeadingRow(name) }
            if bible {
                Text("Bible order is a view: your study’s own order stays as it is, and headings, moving and Put under wait for Study order. Books stand where the Bible puts them, not by date.")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("study.bibleCaption")
                bibleOrder()
            } else {
                studyOrder(headings, records: records, live: live)
            }
            let removed = records.filter { $0.removedAt != nil }
            if !removed.isEmpty && !bible {
                DisclosureGroup(isExpanded: $showRemoved) {
                    ForEach(removed, id: \.uid) { h in
                        HStack {
                            Text(h.title).foregroundStyle(.secondary)
                            Text("\(TopicStudies.keys(h.itemKeysJSON).count) items").font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            if live {
                                Button("Restore") { _ = model.save { try model.actions.removeHeading(h, restore: true) } }.buttonStyle(.borderless)
                            }
                        }
                    }
                } label: { Text("Removed headings").font(.caption) }
                .accessibilityIdentifier("study.removedHeadings")
            }
        }
        .task(id: study.itemsJSON) { await readContext() }
    }

    private func head(live: Bool) -> AnyView {
        AnyView(ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { picker; Spacer(minLength: 0); if live && !bible { addHeadingButton } }
            VStack(alignment: .leading, spacing: 6) { picker; if live && !bible { addHeadingButton } }
        })
    }

    private var picker: some View {
        Picker("Order", selection: $bible) {
            Text("Study order").tag(false)
            Text("Bible order").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityIdentifier("study.order")
    }

    private var addHeadingButton: some View {
        Button { newHeading = ""; newHeadingFor = nil } label: { Label("Heading", systemImage: "plus") }
            .buttonStyle(.borderless).font(.caption)
            .help("Add a heading to group the study's items under")
            .accessibilityIdentifier("study.addHeading")
    }

    private func newHeadingRow(_ name: String) -> some View {
        HStack(spacing: 8) {
            TextField("Heading", text: Binding(get: { newHeading ?? "" }, set: { newHeading = $0 }))
                .textFieldStyle(.roundedBorder)
                .onSubmit { addHeading() }
                .accessibilityIdentifier("study.headingName")
            Button(newHeadingFor == nil ? "Add" : "Add and put it under") { addHeading() }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel") { newHeading = nil; newHeadingFor = nil }.buttonStyle(.borderless)
        }
    }

    private func addHeading() {
        guard let name = newHeading, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let key = newHeadingFor
        if model.save({
            let h = try model.actions.addHeading(to: study, title: name)
            if let key { try model.actions.group(study, keys: [key], under: h) }
        }) {
            newHeading = nil
            newHeadingFor = nil
        }
    }

    // MARK: Study order

    private func studyOrder(_ headings: [TopicStudies.Heading], records: [TopicStudyHeading], live: Bool) -> AnyView {
        let sections = TopicStudies.outline(items, headings: headings)
        let liveHeadings = TopicStudies.ordered(headings)
        let byUID = Dictionary(records.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        return AnyView(VStack(alignment: .leading, spacing: 12) {
            ForEach(sections) { section in
                if let h = section.heading, let record = byUID[h.uid] {
                    headingRow(record, first: liveHeadings.first?.uid == h.uid, last: liveHeadings.last?.uid == h.uid, live: live)
                    if section.items.isEmpty {
                        Text("Nothing under it yet: choose Put under on an item.").font(.caption).foregroundStyle(.secondary).padding(.leading, 12)
                    }
                }
                ForEach(section.items, id: \.index) { entry in
                    card(entry.item, index: entry.index, section: section, liveHeadings: liveHeadings, live: live)
                        .padding(.leading, section.heading == nil ? 0 : 12)
                }
            }
        })
    }

    private func headingRow(_ h: TopicStudyHeading, first: Bool, last: Bool, live: Bool) -> some View {
        HStack(spacing: 8) {
            if renaming == h.uid {
                TextField("Heading", text: $renameText).textFieldStyle(.roundedBorder)
                    .onSubmit { rename(h) }
                Button("Rename") { rename(h) }.buttonStyle(.borderedProminent)
                Button("Cancel") { renaming = nil }.buttonStyle(.borderless)
            } else {
                Text(h.title).font(.reading(17).weight(.semibold))
                Spacer(minLength: 4)
                if live {
                    Group {
                        Button { _ = model.save { try model.actions.moveHeading(h, by: -1) } } label: { Image(systemName: "arrow.up") }
                            .disabled(first).help("Move the heading up")
                        Button { _ = model.save { try model.actions.moveHeading(h, by: 1) } } label: { Image(systemName: "arrow.down") }
                            .disabled(last).help("Move the heading down")
                        Button { renaming = h.uid; renameText = h.title; renameBase = h.title } label: { Image(systemName: "pencil") }
                            .help("Rename the heading")
                        Button(role: .destructive) { _ = model.save { try model.actions.removeHeading(h) } } label: { Image(systemName: "minus.circle") }
                            .help("Remove the heading: its items stay in the study, and Removed headings keeps it to restore")
                    }
                    .buttonStyle(.borderless).font(.caption)
                }
            }
        }
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("study.heading")
    }

    private func rename(_ h: TopicStudyHeading) {
        do {
            try model.actions.renameHeading(h, title: renameText, expectedTitle: renameBase)
            renaming = nil
            model.changed()
        } catch is TopicStudies.ChangedElsewhere {
            model.message = "That heading was renamed in another window or on another device: it’s “\(h.title)” now."
            renameBase = h.title
        } catch { model.report(error) }
    }

    private func card(_ item: StudyItem, index: Int, section: TopicStudies.Section, liveHeadings: [TopicStudies.Heading], live: Bool) -> some View {
        let at = section.items.firstIndex { $0.index == index } ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            contextLine(item, before: true)
            StudyItemView(item: item, close: close)
            contextLine(item, before: false)
            if live {
                HStack(spacing: 10) {
                    Button { move(index, by: -1) } label: { Image(systemName: "arrow.up") }.disabled(at == 0)
                    Button { move(index, by: 1) } label: { Image(systemName: "arrow.down") }.disabled(at == section.items.count - 1)
                    Menu {
                        ForEach(liveHeadings) { h in
                            Button(h.title) { group(item, under: h.uid) }.disabled(section.heading?.uid == h.uid)
                        }
                        if !liveHeadings.isEmpty { Divider() }
                        Button("No heading") { group(item, under: nil) }.disabled(section.heading == nil)
                        Button("New heading…") { newHeading = ""; newHeadingFor = item.key }
                    } label: { Label("Put under", systemImage: "folder") }
                    .menuStyle(.button).fixedSize()
                    .accessibilityIdentifier("study.putUnder")
                    Button(role: .destructive) {
                        var rest = items
                        rest.remove(at: index)
                        _ = model.save { try model.actions.updateStudy(study, items: rest, library: model.library) }
                    } label: { Image(systemName: "minus.circle") }
                    .help("Take it out of the study")
                }
                .buttonStyle(.borderless).font(.caption)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
    }

    @ViewBuilder private func contextLine(_ item: StudyItem, before: Bool) -> some View {
        if item.kind == "passage", let c = context[item.key], let verse = before ? c.before : c.after {
            Text("\(verse.reference) \(verse.text)")
                .font(.caption).foregroundStyle(Theme.faint).lineLimit(3)
                .accessibilityLabel((before ? "The verse before, " : "The verse after, ") + verse.reference)
        }
    }

    /// The passages not read yet, twelve to a MainSteps turn (a study can hold 300 items, each two or more
    /// NASB95 reads and a whole chapter at a chapter's edge).
    private func readContext() async {
        let library = model.library
        for batch in TopicStudies.batches(TopicStudies.contextToRead(items, have: Set(context.keys)), of: 12) {
            await MainSteps.step {
                for item in batch {
                    context[item.key] = TopicStudies.context(book: item.place("book"), chapter: item.number("chapter"), start: item.number("start"),
                                                             end: item.number("end"), verse: { library.verseText($0, $1, $2) },
                                                             lastVerse: { library.chapter($0, $1)?.verses.last?.number })
                }
            }
            if Task.isCancelled { return }
        }
    }

    private func move(_ index: Int, by step: Int) {
        let headings = model.actions.studyHeadings(study.uid).map(TopicStudies.heading)
        guard let next = TopicStudies.moving(items, at: index, by: step, headings: headings) else { return }
        _ = model.save { try model.actions.updateStudy(study, items: next, library: model.library) }
    }

    private func group(_ item: StudyItem, under uid: String?) {
        _ = model.save {
            let heading = try uid.map { u -> TopicStudyHeading in
                guard let h = model.actions.studyHeading(u) else { throw StudyActions.Problem.message("That heading isn't here") }
                return h
            }
            try model.actions.group(study, keys: [item.key], under: heading)
        }
    }

    // MARK: Bible order

    private func bibleOrder() -> AnyView {
        let order = TopicStudies.bibleOrder(items) { uid in
            guard let n = model.actions.note(uid), n.deletedAt == nil, n.resource == StudyBible.id else { return nil }
            return (n.book, n.chapter, n.start)
        }
        return AnyView(VStack(alignment: .leading, spacing: 12) {
            ForEach(order.bands, id: \.band.id) { band in
                Text(band.band.title).font(.reading(17).weight(.semibold)).foregroundStyle(Theme.accent).padding(.top, 6)
                    .accessibilityIdentifier("study.band.\(band.band.id)")
                ForEach(band.items, id: \.index) { entry in plainCard(entry.item) }
            }
            if !order.other.isEmpty {
                Text("Not on one passage").font(.reading(17).weight(.semibold)).padding(.top, 6)
                ForEach(order.other, id: \.index) { entry in plainCard(entry.item) }
            }
        })
    }

    private func plainCard(_ item: StudyItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            contextLine(item, before: true)
            StudyItemView(item: item, close: close)
            contextLine(item, before: false)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
    }
}

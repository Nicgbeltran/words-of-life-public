import SwiftUI

/// Interactive Offline Biblical Timeline synced to the Bible chapter the author is currently reading
/// (Wave 3, Decision 211; powered by Theographic Bible Metadata in `people.sqlite3`, CC BY-SA 4.0).
struct BiblicalTimelinePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let close: () -> Void

    enum LayoutMode: String, CaseIterable, Identifiable {
        case track = "Timeline Track"
        case list = "Chronological"
        var id: String { rawValue }
    }

    @State private var allEvents: [BiblicalTimeline.Event] = []
    @State private var attribution = ""
    @State private var loading = true
    @State private var selectedEra: BiblicalTimeline.Era? = nil
    @State private var query = ""
    @State private var mode: LayoutMode = .track
    @State private var selectedEventID: String? = nil

    private var currentChapterEvents: [BiblicalTimeline.Event] {
        BiblicalTimeline.events(inBook: model.location.book, chapter: model.location.chapter, among: allEvents)
    }

    private var visibleEvents: [BiblicalTimeline.Event] {
        BiblicalTimeline.filter(allEvents, era: selectedEra, query: query)
    }

    private var selectedEvent: BiblicalTimeline.Event? {
        let shown = visibleEvents
        if let id = selectedEventID, let found = shown.first(where: { $0.id == id }) {
            return found
        }
        return shown.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Biblical Timeline",
                subtitle: "Offline chronology synced to \(model.location.book) \(model.location.chapter) — filter by era, explore the horizontal track, or tap any event to open its Scripture passages."
            )

            if loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading timeline events…").font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            } else if allEvents.isEmpty {
                Text("Theographic event data (`people.sqlite3`) isn’t installed on this device yet.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                chapterSyncBanner
                controlsRow
                eraRibbon

                if visibleEvents.isEmpty {
                    Text("No events match “\(query)” in the selected era.")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    if mode == .track {
                        horizontalTrack
                    } else {
                        chronologicalList
                    }
                    if let event = selectedEvent {
                        eventInspector(event)
                    }
                }

                if !attribution.isEmpty {
                    Attribution(attribution)
                }
            }
        }
        .task {
            loading = true
            let ref = model.reference
            let result = await Task.detached(priority: .userInitiated) {
                BiblicalTimeline.loadAll(reference: ref)
            }.value
            guard !Task.isCancelled else { return }
            allEvents = result.events
            attribution = result.attribution
            if selectedEventID == nil {
                selectedEventID = BiblicalTimeline.events(
                    inBook: model.location.book,
                    chapter: model.location.chapter,
                    among: result.events
                ).first?.id ?? result.events.first?.id
            }
            loading = false
        }
        .onChange(of: model.location) { _, loc in
            if let first = BiblicalTimeline.events(inBook: loc.book, chapter: loc.chapter, among: allEvents).first {
                selectedEventID = first.id
            }
        }
        .onChange(of: selectedEra) { _, _ in reconcileSelection() }
        .onChange(of: query) { _, _ in reconcileSelection() }
    }

    private func reconcileSelection() {
        let shown = visibleEvents
        if let id = selectedEventID, shown.contains(where: { $0.id == id }) { return }
        selectedEventID = shown.first?.id
    }

    // MARK: - Current Chapter Sync Banner

    private var chapterSyncBanner: some View {
        let chapterHits = currentChapterEvents
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "book.pages")
                    .foregroundStyle(Theme.accent)
                Text("Reading \(model.location.book) \(model.location.chapter)")
                    .font(.callout.weight(.semibold))
                Spacer()
                if let first = chapterHits.first {
                    Button("Jump to chapter") {
                        selectedEra = nil
                        query = ""
                        selectedEventID = first.id
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("timeline.jumpChapter")
                }
            }
            if chapterHits.isEmpty {
                Text("No dated narrative events are directly tagged on this chapter; browse any era below.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chapterHits.prefix(8)) { ev in
                            let chosen = ev.id == selectedEvent?.id
                            Button {
                                selectedEventID = ev.id
                            } label: {
                                HStack(spacing: 5) {
                                    Text(ev.dateLabel).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                    Text(ev.title).font(.caption.weight(chosen ? .semibold : .regular)).lineLimit(1)
                                }
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(chosen ? Theme.accent.opacity(0.18) : Color.secondary.opacity(0.09), in: Capsule())
                                .overlay(Capsule().strokeBorder(chosen ? Theme.accent : .clear, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.22), lineWidth: 0.75))
        .accessibilityIdentifier("timeline.chapterSync")
    }

    // MARK: - Search & Mode Controls

    private var controlsRow: some View {
        HStack(spacing: 10) {
            TextField("Find an event, person, place, date, or book…", text: $query)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .accessibilityIdentifier("timeline.search")
            Picker("Layout", selection: $mode) {
                ForEach(LayoutMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 240)
            .accessibilityIdentifier("timeline.mode")
        }
    }

    // MARK: - Era Ribbon

    private var eraRibbon: some View {
        let counts = Dictionary(grouping: allEvents, by: \.era).mapValues(\.count)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                eraChip(title: "All Eras", span: "\(allEvents.count)", color: Theme.accent, selected: selectedEra == nil, id: "timeline.era.all") {
                    selectedEra = nil
                }
                ForEach(BiblicalTimeline.Era.allCases) { era in
                    let count = counts[era] ?? 0
                    if count > 0 {
                        eraChip(
                            title: era.shortTitle,
                            span: "\(era.spanLabel) · \(count)",
                            color: eraColor(era),
                            selected: selectedEra == era,
                            id: "timeline.era.\(era.rawValue)"
                        ) {
                            selectedEra = (selectedEra == era) ? nil : era
                        }
                    }
                }
            }
        }
    }

    private func eraChip(title: String, span: String, color: Color, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(title).font(.caption.weight(selected ? .semibold : .medium))
                }
                Text(span).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(selected ? color.opacity(0.18) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? color : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: - Horizontal Interactive Track

    private var horizontalTrack: some View {
        let currentIDs = Set(currentChapterEvents.map(\.id))
        let shown = visibleEvents
        let chosenID = selectedEvent?.id
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(shown) { ev in
                        let chosen = ev.id == chosenID
                        let inChapter = currentIDs.contains(ev.id)
                        let color = eraColor(ev.era)
                        Button {
                            selectedEventID = ev.id
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(inChapter ? Theme.accent : color)
                                        .frame(width: inChapter ? 9 : 7, height: inChapter ? 9 : 7)
                                    Text(ev.dateLabel)
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(inChapter ? Theme.accent : .secondary)
                                    Spacer(minLength: 0)
                                    if inChapter {
                                        Text("Here").font(.caption2.bold()).foregroundStyle(Theme.accent)
                                    }
                                }
                                Text(ev.title)
                                    .font(.callout.weight(chosen ? .semibold : .regular))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                if let firstRef = ev.verses.first {
                                    Text(firstRef.label)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(10)
                            .frame(width: 196, alignment: .leading)
                            .background(chosen ? color.opacity(0.16) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? color : (inChapter ? Theme.accent.opacity(0.5) : Theme.rule), lineWidth: chosen ? 1.5 : 0.6))
                        }
                        .buttonStyle(.plain)
                        .id(ev.id)
                    }
                }
                .padding(.vertical, 6)
            }
            .onChange(of: selectedEventID) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
            .onAppear {
                if let id = selectedEvent?.id { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    // MARK: - Chronological Vertical List

    private var chronologicalList: some View {
        let currentIDs = Set(currentChapterEvents.map(\.id))
        let shown = visibleEvents
        let chosenID = selectedEvent?.id
        return LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(shown) { ev in
                let chosen = ev.id == chosenID
                let inChapter = currentIDs.contains(ev.id)
                let color = eraColor(ev.era)
                Button {
                    selectedEventID = ev.id
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(ev.dateLabel)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(inChapter ? Theme.accent : .secondary)
                            .frame(width: 92, alignment: .trailing)
                        Circle().fill(inChapter ? Theme.accent : color).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ev.title).font(.callout.weight(chosen ? .semibold : .regular)).multilineTextAlignment(.leading)
                            HStack(spacing: 8) {
                                Text(ev.era.shortTitle).font(.caption2).foregroundStyle(color)
                                if let first = ev.verses.first {
                                    Text(first.label).font(.caption2).foregroundStyle(.secondary)
                                }
                                if inChapter {
                                    Text("· Current chapter").font(.caption2.bold()).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(chosen ? color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Selected Event Inspector

    private func eventInspector(_ ev: BiblicalTimeline.Event) -> some View {
        let color = eraColor(ev.era)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ev.title).font(.headline)
                    HStack(spacing: 8) {
                        Text(ev.dateLabel).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(color)
                        Text("· \(ev.era.title)").font(.caption).foregroundStyle(.secondary)
                        if !ev.duration.isEmpty {
                            Text("· Duration: \(ev.duration)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }

            if !ev.verses.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SCRIPTURE").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ev.verses) { v in
                                Button {
                                    close()
                                    model.show(PassageRef(book: v.book, chapter: v.chapter, verse: v.verse))
                                } label: {
                                    Text(v.label)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(Theme.accent.opacity(0.12), in: Capsule())
                                        .foregroundStyle(Theme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            if !ev.participants.isEmpty {
                entityRow(label: "PEOPLE", items: ev.participants)
            }
            if !ev.locations.isEmpty {
                entityRow(label: "PLACES", items: ev.locations)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(color.opacity(0.35), lineWidth: 0.9))
        .accessibilityIdentifier("timeline.inspector")
    }

    private func entityRow(label: String, items: [BiblicalTimeline.NamedEntity]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items.prefix(12)) { item in
                        Button {
                            model.studying = ReferenceData.Item(kind: item.kind, id: item.id, name: item.name)
                        } label: {
                            Text(item.name)
                                .font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.1), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func eraColor(_ era: BiblicalTimeline.Era) -> Color {
        let pair = ChapterLayout.inkColors[era.colorName] ?? ChapterLayout.inkColors["blue"]!
        return Color(hex: scheme == .dark ? pair.dark : pair.light)
    }
}

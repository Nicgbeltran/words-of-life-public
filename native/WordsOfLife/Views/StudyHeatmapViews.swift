import SwiftData
import SwiftUI

/// Interactive 66-Book / 1,189-Chapter Study Density Heatmap (Wave 5, Decision 213).
/// Shows notes, highlights, handwriting ink, and chapters read across the entire Bible; tap any book
/// to expand its chapters and tap any chapter cell to open it directly in the reader.
struct StudyHeatmapPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let close: () -> Void

    @State private var metric: StudyHeatmap.Metric = .all
    @State private var expandedBook: String? = nil
    @State private var report: StudyHeatmap.Report? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "66-Book Study Heatmap",
                subtitle: "Your study density across all 1,189 chapters — tap any book to inspect its chapters and jump straight into Scripture."
            )

            Picker("Metric", selection: $metric) {
                ForEach(StudyHeatmap.Metric.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("heatmap.metric")

            if let report {
                summaryStrip(report)
                testamentGrid(title: "OLD TESTAMENT", books: report.books.filter { $0.testament == "OT" })
                testamentGrid(title: "NEW TESTAMENT", books: report.books.filter { $0.testament == "NT" })
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Computing study density…").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: model.revision) {
            let input = captureSnapshot()
            let built = await Task.detached(priority: .userInitiated) {
                StudyHeatmap.build(from: input)
            }.value
            guard !Task.isCancelled else { return }
            report = built
            if expandedBook == nil {
                expandedBook = model.location.book
            }
        }
    }

    private func captureSnapshot() -> StudyHeatmap.InputSnapshot {
        let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
        var noteChapters: [String: Int] = [:]
        var highlightChapters: [String: Int] = [:]
        var inkChapters: [String: Int] = [:]
        var readChapters = Set<String>()

        let notes = (try? model.context.fetch(FetchDescriptor<Note>())) ?? []
        for n in notes where n.deletedAt == nil && n.anchor.resource == StudyBible.id && !n.anchor.book.isEmpty {
            noteChapters["\(n.anchor.book)|\(n.anchor.chapter)", default: 0] += 1
        }
        for m in model.actions.liveMarks() where m.anchor.resource == StudyBible.id && !m.anchor.book.isEmpty {
            highlightChapters["\(m.anchor.book)|\(m.anchor.chapter)", default: 0] += 1
        }
        let inks = (try? model.context.fetch(FetchDescriptor<ScriptureInk>())) ?? []
        let brace = UInt8(ascii: "{")
        for i in inks where i.removedAt == nil && i.resource == StudyBible.id && !i.book.isEmpty && i.strokes.contains(brace) {
            inkChapters["\(i.book)|\(i.chapter)", default: 0] += 1
        }
        let entries = (try? model.context.fetch(FetchDescriptor<ReadingEntry>())) ?? []
        for r in entries where r.resource == StudyBible.id && !r.book.isEmpty {
            readChapters.insert("\(r.book)|\(r.chapter)")
        }

        return StudyHeatmap.InputSnapshot(
            books: books,
            noteChapters: noteChapters,
            highlightChapters: highlightChapters,
            inkChapters: inkChapters,
            readChapters: readChapters
        )
    }

    private func summaryStrip(_ report: StudyHeatmap.Report) -> some View {
        let covered = report.coveredChapters(for: metric)
        let pct = report.totalChapters > 0 ? Int((Double(covered) / Double(report.totalChapters) * 100).rounded()) : 0
        return HStack(spacing: 16) {
            stat("Covered", "\(covered) / \(report.totalChapters) ch (\(pct)%)")
            stat("Notes", "\(report.totalNotes)")
            stat("Highlights", "\(report.totalHighlights)")
            stat("Read", "\(report.totalReadChapters) ch")
            Spacer()
        }
        .padding(12)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("heatmap.summary")
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.monospacedDigit().weight(.semibold))
        }
    }

    private func testamentGrid(title: String, books: [StudyHeatmap.BookSummary]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 6)], spacing: 6) {
                ForEach(books) { book in
                    let isExpanded = expandedBook == book.name
                    let level = book.intensityLevel(for: metric)
                    let covered = book.coveredChapters(for: metric)
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            expandedBook = isExpanded ? nil : book.name
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(book.name)
                                .font(.caption.weight(isExpanded ? .bold : .semibold))
                                .lineLimit(1)
                            Text("\(covered)/\(book.totalChapters)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cellColor(level: level), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isExpanded ? Theme.accent : Theme.rule, lineWidth: isExpanded ? 1.5 : 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let name = expandedBook, let book = books.first(where: { $0.name == name }) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(book.name) — Chapters 1–\(book.totalChapters)")
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Text("\(book.coveredChapters(for: metric)) active").font(.caption).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 4)], spacing: 4) {
                        ForEach(book.chapters) { cell in
                            let lvl = cell.level(for: metric)
                            Button {
                                close()
                                model.show(PassageRef(book: cell.book, chapter: cell.chapter))
                            } label: {
                                Text("\(cell.chapter)")
                                    .font(.caption2.monospacedDigit().weight(lvl > 0 ? .semibold : .regular))
                                    .frame(maxWidth: .infinity, minHeight: 28)
                                    .background(cellColor(level: lvl), in: RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.rule, lineWidth: 0.4))
                            }
                            .buttonStyle(.plain)
                            .help("\(cell.book) \(cell.chapter): \(cell.notes) notes, \(cell.highlights) highlights" + (cell.read ? ", read" : ""))
                        }
                    }
                }
                .padding(12)
                .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.35), lineWidth: 0.8))
            }
        }
    }

    private func cellColor(level: Int) -> Color {
        switch level {
        case 0: return Color.secondary.opacity(scheme == .dark ? 0.12 : 0.07)
        case 1: return Theme.accent.opacity(scheme == .dark ? 0.22 : 0.16)
        case 2: return Theme.accent.opacity(scheme == .dark ? 0.38 : 0.30)
        case 3: return Theme.accent.opacity(scheme == .dark ? 0.56 : 0.48)
        default: return Theme.accent.opacity(scheme == .dark ? 0.78 : 0.68)
        }
    }
}

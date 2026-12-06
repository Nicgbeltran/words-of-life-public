import SwiftUI

// MARK: - On Today: the devotional

/// This morning's or evening's devotional: Spurgeon's reading with its verse in your NASB95, or
/// Daily Light's chain of verses, or Spurgeon's Faith's Checkbook (one reading a day, so the same
/// morning and evening), and any devotional added to the library later, the choice remembered.
/// As the redesign draws it (docs/redesign.md › "Today"; moved here from LibraryViews.swift with
/// it): Today's first card, a band with its tile, name and Morning / Evening; the verse as a
/// quotation card; the reading with a raised initial; the devotionals as chips at its foot.
struct DevotionalCard: View {
    @Environment(AppModel.self) private var model
    @AppStorage("nativeDevotional", store: AppModel.viewDefaults) private var chosen = "spurgeon"
    @State private var time = Calendar.current.component(.hour, from: .now) < 16 ? "morning" : "evening"
    @State private var reading = false

    var body: some View {
        if let day = model.openLibrary.devotional(day: String(model.today.suffix(5))) {
            let light = day.dailyLight.first { $0.time == time }
            // The devotionals with something for this day, in the library's order.
            let books = day.sources.filter { s in s.id == "daily-light" ? light != nil : day.readings.contains { $0.source == s.id } }
            let book = books.first { $0.id == chosen } ?? books.first
            let entry = book.flatMap { b in
                day.readings.first(where: { $0.source == b.id && $0.time == time }) ?? day.readings.first(where: { $0.source == b.id })
            }
            VStack(alignment: .leading, spacing: 0) {
                band(book: book, entry: book?.id == "daily-light" ? nil : entry)
                VStack(alignment: .leading, spacing: 14) {
                    if let book, book.id == "daily-light", let light {
                        chain(light, book: book)
                    } else if let book, let entry {
                        if let ref = entry.ref {
                            if Self.asPrinted.contains(book.id), !entry.quote.isEmpty {
                                quotation(model.passage(ref, most: 4), printed: entry.quote)
                            } else {
                                quotation(model.passage(ref, most: 4))
                            }
                        }
                        text(entry)
                        Attribution("\(book.name) (\(entry.title)): \(book.licence)."
                                    + (["spurgeon", "faiths-checkbook"].contains(book.id) ? " Spurgeon quotes the KJV; the verse above is your \(StudyBible.id)." : "")
                                    + (Self.asPrinted.contains(book.id) ? " The passage is as Piper printed it: the ESV, or the NASB where his book says so." : ""))
                    }
                    foot(books, book: book, entry: book?.id == "daily-light" ? nil : entry)
                }
                .padding(16)
            }
            .studyCard(.today, padding: 0)
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
    }

    /// The card's head, on a band of Today's wash: the tile, the devotional's name and the
    /// reading's, and Morning / Evening. The names go under each other where the card is narrow.
    private func band(book: OpenLibrary.Source?, entry: OpenLibrary.Reading?) -> some View {
        let name = book?.name ?? "Devotional"
        let detail = entry?.title ?? (time == "morning" ? "Morning" : "Evening")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                KindTile(kind: .today)
                Text(name).font(Theme.zoneTitle).foregroundStyle(ContentKind.today.color).lineLimit(1).fixedSize()
                Text(detail).font(.callout).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                Spacer(minLength: 12)
                timePicker
            }
            HStack(spacing: 10) {
                KindTile(kind: .today)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(Theme.zoneTitle).foregroundStyle(ContentKind.today.color).lineLimit(1)
                    Text(detail).font(.callout).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                timePicker
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ContentKind.today.wash.opacity(0.7))
    }

    private var timePicker: some View {
        Picker("Time", selection: $time) {
            Text("Morning").tag("morning")
            Text("Evening").tag("evening")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    /// Devotionals whose passage the card shows as the book prints it, not in your NASB95 (Piper's
    /// Advent readings; the author, 2026-11-29: "both cards and book use the og trans").
    static let asPrinted: Set<String> = ["piper-good-news", "piper-dawning"]

    /// The verse the reading is on, in your NASB95 (or as the book prints it), as a quotation; it
    /// opens in the reader.
    private func quotation(_ passage: OpenLibrary.Passage, printed: String? = nil) -> some View {
        Button {
            model.showingToday = false
            model.show(passage.opening)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                if let printed {
                    Text(printed)
                        .font(Theme.display(20))
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                        .lineLimit(8)
                } else if !passage.verses.isEmpty {
                    Text("“\(passage.text)\(passage.continues ? " …" : "")”")
                        .font(Theme.display(20))
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                        .lineLimit(5)
                }
                Text(passage.label.uppercased() + (printed == nil ? " · \(StudyBible.id)" : ""))
                    .font(Theme.small.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.page))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The reading: its first paragraph (all of it after Read on), the first letter raised in gold.
    private func text(_ entry: OpenLibrary.Reading) -> some View {
        let paragraphs = entry.text.components(separatedBy: "\n\n")
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(paragraphs.prefix(reading ? paragraphs.count : 1).enumerated()), id: \.offset) { i, p in
                // Its references previewed and followed as everywhere ("v. 5": the day's verse).
                PassageText(model.linked(i == 0 ? Self.initialled(p) : AttributedString(p), context: entry.ref?.opening))
                    .font(.reading(15))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(4)
                    .lineLimit(reading ? nil : 6)
            }
        }
        .textSelection(.enabled)
    }

    /// A paragraph with its first letter set large in Today's gold, as a printed devotional's.
    @MainActor static func initialled(_ paragraph: String) -> AttributedString {
        guard let first = paragraph.first, first.isLetter else { return AttributedString(paragraph) }
        var initial = AttributedString(String(first))
        initial.font = Theme.display(34)
        initial.foregroundColor = ContentKind.today.color
        return initial + AttributedString(String(paragraph.dropFirst()))
    }

    /// Daily Light's chain of verses for the morning or evening, in your NASB95, the first larger.
    private func chain(_ light: OpenLibrary.DailyLight, book: OpenLibrary.Source) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(light.refs.enumerated()), id: \.offset) { n, ref in
                let p = model.passage(ref, most: 3)
                Button {
                    model.showingToday = false
                    model.show(p.opening)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.text).font(.reading(n == 0 ? 17 : 15)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                        Text(p.label).font(Theme.small.weight(.semibold)).foregroundStyle(ContentKind.crossReference.color)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Attribution("\(book.name) (\(book.licence)): its chain of verses for the \(time), in your \(StudyBible.id).")
        }
    }

    /// The devotionals to choose between, as chips, and Read on.
    private func foot(_ books: [OpenLibrary.Source], book: OpenLibrary.Source?, entry: OpenLibrary.Reading?) -> some View {
        FlowLayout(spacing: 8) {
            if books.count > 1 {
                ForEach(books) { b in
                    Button(b.short) { chosen = b.id }
                        .buttonStyle(PillButtonStyle(look: b.id == book?.id ? .tinted(.today) : .quiet, compact: true))
                }
            }
            if entry != nil {
                Button { reading.toggle() } label: {
                    Label(reading ? "Show less" : "Read on", systemImage: reading ? "chevron.up" : "chevron.right")
                }
                .buttonStyle(.pill)
            }
        }
    }
}

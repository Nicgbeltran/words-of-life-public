import SwiftUI

struct PrayerGuidanceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var fingers = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Optional starting places. Read the passage in your Bible; nothing here adds a request, category or prayer record.").font(.callout).foregroundStyle(Theme.muted)
                    ForEach(starters, id: \.0) { title, reference in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(title).font(Theme.zoneTitle)
                            Button("Read " + reference.formatted) { model.show(reference); dismiss() }
                            Button("Listen to this chapter") {
                                model.show(reference); dismiss()
                                model.listenToChapter(reference.book, reference.chapter, from: reference.verse)
                            }.disabled(!model.canListen)
                            if !AudioPlayer.shared.canReadAloud {
                                Text("The audio reads the World English Bible; your study text stays \(StudyBible.id).").font(.caption).foregroundStyle(Theme.muted)
                            }
                        }.studyCard(.prayer)
                    }
                    Toggle("Show an optional five-finger guide", isOn: $fingers)
                    if fingers {
                        ForEach(["Thumb: people close to you", "Index: people who teach and guide", "Middle: people in authority", "Ring: people in weakness or need", "Little: your own needs"], id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                        Text("A memory aid, not required categories or a score.").font(.caption).foregroundStyle(Theme.muted)
                    }
                }.padding(20)
            }.navigationTitle("Guided prayer starters")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 440, minHeight: 540)
    }
    private var starters: [(String, PassageRef)] {
        [("The Lord’s prayer", PassageRef(book: "Matthew", chapter: 6, verse: 9, endVerse: 13)),
         ("Love, knowledge and discernment", PassageRef(book: "Philippians", chapter: 1, verse: 9, endVerse: 11)),
         ("Strength and Christ’s love", PassageRef(book: "Ephesians", chapter: 3, verse: 14, endVerse: 21)),
         ("Prayer for all people", PassageRef(book: "1 Timothy", chapter: 2, verse: 1, endVerse: 4)),
         ("Confession and renewal", PassageRef(book: "Psalms", chapter: 51, verse: 1, endVerse: 12))]
    }
}

struct PrayerRetentionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var data = PrayerUI.Data()
    @State private var problem: String?
    @State private var sheet: PrayerSheetTarget?
    @State private var months = 12
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Optional review of older writing. No automatic deletion. Prayer Trash is recoverable; archives, daily backups and deliberate exports may still retain copies. Removing a request does not erase those copies or its source note.").font(.callout).foregroundStyle(Theme.muted)
                    Stepper("Older than \(months) months", value: $months, in: 1...120)
                    ForEach(older) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(PrayerUI.heading(item)).font(Theme.label)
                            Text(PrayerUI.retentionAge(item, zone: zone).label).font(.caption)
                            FlowLayout(spacing: 8) {
                                Button("Keep — no change") { kept.insert(item.id) }
                                Button("Review / remove recoverably") { sheet = .detail(item) }
                                Button("Export selected copy") { sheet = .export([item]) }
                            }
                            if kept.contains(item.id) { Text("Kept unchanged for this review.").font(.caption) }
                        }.studyCard(.prayer)
                    }
                    if older.isEmpty { Text("No live requests in this age range.") }
                    Text("Permanent retention cleanup is a separate explicit backup review. This screen never purges writing.").font(.caption)
                    if let problem { Text(problem); Button("Retry", action: load) }
                }.padding(20)
            }.navigationTitle("Sensitive-writing retention review")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.sheetSize(minWidth: 440, minHeight: 540).task { load() }.sheet(item: $sheet) { PrayerSheet(target: $0) }
    }
    @State private var kept = Set<String>()
    private var zone: String { model.pulse.prayerPresentation.snapshot?.settings.timeZoneID ?? TimeZone.current.identifier }
    private var older: [PrayerItem] {
        return (model.pulse.prayerPresentation.snapshot?.items ?? []).filter { PrayerUI.isOlder(PrayerUI.retentionAge($0, zone: zone), thanMonths: months, now: model.prayerClockDate(.now), zone: zone) }
    }
    private func load() { do { data = try PrayerUI.load(model.actions); problem = nil } catch { problem = error.localizedDescription } }
}

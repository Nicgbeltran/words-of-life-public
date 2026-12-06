import SwiftUI

struct PrayerRequestRow: View {
    @Environment(AppModel.self) private var model
    var item: PrayerItem
    var latest: Prayers.Update?
    var conflicted = false
    var present: (PrayerSheetTarget) -> Void
    @State private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(PrayerUI.heading(item)) { present(.detail(item)) }.buttonStyle(.plain).font(Theme.cardTitle).foregroundStyle(Theme.ink)
            PrayerReadableWords(words: item.details?.body ?? item.title, title: "Read full request").font(.study(15)).foregroundStyle(Theme.ink)
            if item.kind == .ink, let flag = item.flag { MarkWordsControl(flag: flag, showsWords: item.details != nil) }
            Text(PrayerUI.metadata(item)).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if conflicted { Button { present(.edit(item)) } label: { Label("Compare request versions", systemImage: "exclamationmark.bubble") } }
            if item.isRemoved {
                Text("Removed to Prayer Trash. Saved selections and history are retained.").font(.caption)
                Button("Restore request") { do { try model.actions.removePrayer(item, restore: true); model.changed() } catch { problem = error.localizedDescription } }.buttonStyle(.pill)
            } else {
                // The person and linking choices, boundaries and Selected words… are in the request's
                // detail (lane prayer-plain, W1-19).
                PrayerJoinControls(item: item, showsDaily: false, showsPeopleAndPrivacy: false)
                PrayerUpdateTaskButton(item: item)
                if let latest { PrayerReadableWords(words: latest.on + " · " + latest.text, title: "Read full development").font(.study(13)).foregroundStyle(Theme.muted) }
                if item.isResting { Text("Resting from the next selection; today stays the same.").font(.caption) }
                FlowLayout(spacing: 7) {
                    Button("Detail / timeline") { present(.detail(item)) }
                    Button("Edit request") { present(.edit(item)) }.disabled(item.details == nil)
                    Button("Add development…") { present(.update(item)) }.accessibilityLabel("Add development for " + Prayers.subject(item))
                    Button(item.isAnswered ? "Edit answer and day…" : "Answered…") { present(.answer(item)) }.accessibilityLabel("Answer " + Prayers.subject(item))
                    if let note = item.note { Button("Open note") { model.reveal(note) } }
                }.buttonStyle(.pill)
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(Theme.muted) }
        }.studyCard(.prayer).accessibilityElement(children: .contain).accessibilityIdentifier("prayer-request-" + item.id)
    }
}
/// The round check beside a request on the Prayer page: Prayed for this prayer day, and checked
/// again to take that back (StudyActions.setPrayed). It starts empty each new prayer day. Daily
/// rotation is separate, on the request's own page (PrayerDailyToggle).
struct PrayedTodayCheck: View {
    @Environment(AppModel.self) private var model
    let item: PrayerItem
    let day: String
    let prayed: Bool
    var body: some View {
        Button {
            if model.save({ try model.actions.setPrayed(!prayed, prayerUID: item.id, on: day) }) {
                Theme.announce((prayed ? "Prayed record taken back for " : "Prayed for ") + Prayers.subject(item))
            }
        } label: {
            Image(systemName: prayed ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundStyle(prayed ? ContentKind.prayer.color : Theme.muted)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .minimumTouchTarget()
        .help(prayed ? "Prayed today. Click to take it back." : "Mark prayed today")
        .accessibilityLabel("Prayed today for " + Prayers.subject(item))
        .accessibilityValue(prayed ? "Prayed" : "Not marked prayed")
        .accessibilityIdentifier("prayer-check-" + item.id)
    }
}

struct PrayerWall: View {
    @Environment(AppModel.self) private var model
    var snapshot: Prayers.Presentation?
    var present: (PrayerSheetTarget) -> Void
    var body: some View {
        let sections = PrayerUI.answeredSections(snapshot?.items ?? [], on: snapshot?.day ?? "")
        LazyVStack(alignment: .leading, spacing: 12) {
            ZoneHeading("Answered", kind: .prayer)
            if sections.isEmpty { Text("Answers stay here with their stories.").foregroundStyle(Theme.muted) }
            if !sections.anniversaries.isEmpty {
                ZoneHeading("On this day", kind: .prayer)
                ForEach(sections.anniversaries) { row($0) }
            }
            if !sections.dated.isEmpty {
                ZoneHeading("Other dated answers", kind: .prayer)
                ForEach(sections.dated) { row($0) }
            }
            if !sections.undated.isEmpty {
                ZoneHeading("Unknown answer day", kind: .prayer)
                ForEach(sections.undated) { row($0) }
            }
        }
    }
    private func row(_ item: PrayerItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PrayerUI.heading(item)).font(Theme.cardTitle).fixedSize(horizontal: false, vertical: true)
            PrayerReadableWords(words: item.details?.body ?? item.title, title: "Read full request")
            if item.kind == .ink, let flag = item.flag { MarkWordsControl(flag: flag, showsWords: item.details != nil) }
            if !item.answer.isEmpty { PrayerReadableWords(words: item.answer, title: "Read full answer") }
            Text(item.prayerAnsweredOn.map { "Answered \($0)" } ?? "Answered · Unknown answer day").font(.caption)
            PrayerPersonLink(personUID: item.details?.personUID)
            Button("Reopen") { model.save { try model.actions.reopen(item) } }.buttonStyle(.pill).accessibilityLabel("Reopen " + Prayers.subject(item))
            FlowLayout(spacing: 8) { Button("Detail / timeline") { present(.detail(item)) }; Button("Edit answer and day") { present(.answer(item)) } }.buttonStyle(.pill)
        }.studyCard(.prayer)
    }
}

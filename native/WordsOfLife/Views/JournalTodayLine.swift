import SwiftUI

/// The journal's one line on Today, under the calendar heading (lane journal, docs/lanes/journal.md;
/// the drawing Today.dc.html): "Write in today's journal ›" until today's page has writing, then
/// "Journal · Psalms 27:13–14 · keep writing ›" with the passage cited first, or "Journal · keep
/// writing ›" with none. A line, not a card in Today's columns. It opens today's journal day in the
/// drawing box.
///
/// What it says is read after the launch hold and after the first frame (a `frontTask`), and again
/// when the study changes or the journal's day turns (3 a.m.); until it is known the line says
/// "Write…". It reads the day's record and its first passage, never its ink.
struct JournalTodayLine: View {
    @Environment(AppModel.self) private var model
    @State private var written = false
    @State private var passage: String?

    var body: some View {
        let words = JournalWords.todayLine(written: written, passage: passage)
        Button { model.openJournalDay() } label: {
            HStack(spacing: 8) {
                Image(systemName: TabPage.journalSymbol)
                    .accessibilityHidden(true)
                Text(words)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(words)
        .accessibilityIdentifier("today.journal")
        .frontTask(id: "\(model.revision)/\(model.journalToday)") {
            await model.afterLaunchHold()
            guard !Task.isCancelled else { return }
            let state = model.journalTodayState()
            if written != state.written { written = state.written }
            if passage != state.passage { passage = state.passage }
        }
    }
}

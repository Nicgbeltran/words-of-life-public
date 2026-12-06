import SwiftUI

/// My words (lane my-words, W2-07): the Greek and Hebrew words he kept from word studies, each with
/// its plain meaning (read live from the reference data, never copied into the study), where he kept
/// it and when; opening one opens its word study at that verse. A tab on the Mac and iPad, a sheet on
/// the iPhone. Removed words fold under Removed with Restore. No counts: it's a keep-list, not a score.
struct MyWordsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.inTab) private var inTab
    @State private var showingRemoved = false

    var body: some View {
        let words = model.studiedWords
        let live = words.filter { !$0.removed }, removed = words.filter(\.removed)
        NavigationStack {
            List {
                Section {
                    if live.isEmpty {
                        // w1-frontdoor: why, and the Bible to find a word in.
                        EmptyPageHint(.myWords) { if !inTab { dismiss() }; model.frontDoorShowBible() }
                            .accessibilityIdentifier("mywords.empty")
                    }
                    ForEach(live) { word in MyWordRow(word: word, open: { open(word) }) }
                } footer: {
                    Text("Review in Memory is off for each word until you turn it on. Meanings come from STEPBible’s open data.")
                }
                if !removed.isEmpty {
                    Section {
                        DisclosureGroup("Removed (\(removed.count))", isExpanded: $showingRemoved) {
                            ForEach(removed) { word in
                                HStack {
                                    Text(word.lemma).font(.study(17))
                                    Text(word.strong).font(Theme.small).foregroundStyle(Theme.muted)
                                    Spacer()
                                    Button("Restore") { model.save { try model.actions.restoreWord(word.strong) } }
                                        .buttonStyle(.pill(.memory, compact: true))
                                        .accessibilityIdentifier("mywords.restore." + word.strong)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("My words")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { if !inTab { ToolbarItem(placement: .confirmationAction) { SheetDone { dismiss() } } } }
        }
        .accessibilityIdentifier("mywords.page")
    }

    private func open(_ word: MyWords.Word) {
        if !inTab { dismiss() }
        model.study(word.strong, original: word.lemma, at: word.at)
    }
}

private struct MyWordRow: View {
    @Environment(AppModel.self) private var model
    let word: MyWords.Word
    let open: () -> Void

    var body: some View {
        let meaning = MyWordMeaning.of(word.strong, model: model)
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(word.lemma).font(.study(20)).foregroundStyle(Theme.ink)
                        Text(word.strong).font(Theme.small).foregroundStyle(Theme.muted)
                    }
                    if !meaning.isEmpty { Text(meaning).font(Theme.small).foregroundStyle(Theme.ink).lineLimit(2) }
                    Text("Kept from \(word.at.book) \(word.at.chapter):\(word.at.verse) · \(Day.describe(Day.string(word.createdAt), from: model.today))")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens its word study at that verse")
            HStack(spacing: 10) {
                Toggle("Review in Memory", isOn: Binding(get: { word.reviewing }, set: { on in
                    model.save { try model.actions.reviewWord(word.strong, on: on, today: model.today) }
                }))
                .toggleStyle(.switch).font(.caption).fixedSize()
                .accessibilityIdentifier("mywords.review." + word.strong)
                if word.reviewing { Text(MyWordMeaning.next(word, today: model.today)).font(.caption).foregroundStyle(Theme.muted) }
                Spacer(minLength: 4)
                Button("Remove from My words") { model.save { try model.actions.removeWord(word.strong) } }
                    .buttonStyle(PillButtonStyle(look: .quiet, compact: true))
                    .accessibilityIdentifier("mywords.remove." + word.strong)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mywords.word." + word.strong)
    }
}

enum MyWordMeaning {
    /// The word's plain meaning from the reference data (its gloss), never stored in the study.
    @MainActor static func of(_ strong: String, model: AppModel) -> String {
        model.reference.wordStudy(strong, order: model.bookOrder)?.entry?.gloss ?? ""
    }

    static func next(_ word: MyWords.Word, today: String) -> String {
        MyWords.isDue(word, today: today) ? "Due now" : word.dueOn.isEmpty ? "" : "Next review " + Day.describe(word.dueOn, from: today)
    }
}

/// A due word in Memory's practice (lane my-words): the word first, Show for its meaning and the
/// verse he kept it from, then Again / Hard / Good / Easy on the verses' SM-2 rule.
struct MyWordPracticeCard: View {
    @Environment(AppModel.self) private var model
    let word: MyWords.Word
    let remaining: Int
    let skipped: () -> Void
    let graded: () -> Void
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A word from My words · \(remaining) left").font(Theme.small).foregroundStyle(Theme.muted)
            Text(word.lemma).font(.study(30)).foregroundStyle(Theme.ink).accessibilityIdentifier("memory.word.lemma")
            if shown {
                let meaning = MyWordMeaning.of(word.strong, model: model)
                if !meaning.isEmpty { Text(meaning).font(.study(17)).foregroundStyle(Theme.ink).accessibilityIdentifier("memory.word.meaning") }
                Text("Kept from \(word.at.book) \(word.at.chapter):\(word.at.verse) · \(word.strong)").font(Theme.small).foregroundStyle(Theme.muted)
                FlowLayout(spacing: 8) {
                    ForEach(["again", "hard", "good", "easy"], id: \.self) { grade in
                        Button(grade.capitalized) {
                            if model.save({ try model.actions.gradeWord(word.strong, grade, today: model.today) }) { graded() }
                        }
                        .buttonStyle(.pill(.memory))
                        .accessibilityIdentifier("memory.word.grade." + grade)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Button("Show") { shown = true }.buttonStyle(.prominentPill).accessibilityIdentifier("memory.word.show")
                    Button("Skip") { skipped() }.buttonStyle(.pill)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Keep in My words, in the word study's own head (every form it takes: popup, sheet, tab); once kept,
/// In My words with Remove from My words in its menu (lane my-words).
struct KeepWordButton: View {
    @Environment(AppModel.self) private var model
    let strong: String
    let lemma: String
    let at: WordAt?

    var body: some View {
        if model.keeps(strong) {
            Menu {
                Button("Remove from My words") { model.save { try model.actions.removeWord(strong) } }
            } label: {
                Label("In My words", systemImage: "star.fill").font(Theme.small)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(ContentKind.memory.color)
            .accessibilityIdentifier("wordStudy.inMyWords")
        } else if let at, !lemma.isEmpty {
            Button {
                if model.save({ try model.actions.keepWord(strong: strong, lemma: lemma, at: at) }) { Theme.announce("Kept in My words") }
            } label: {
                Label("Keep in My words", systemImage: "star").font(Theme.small)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(ContentKind.memory.color)
            .accessibilityIdentifier("wordStudy.keep")
        }
    }
}

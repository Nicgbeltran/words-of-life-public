import SwiftUI

/// The end card (lane w1-launch-sermon, S12): what End sermon shows once the page is saved and the sermon ended. A
/// small card over the bottom of the window, never modal: "Kept under Sermons I heard", the main point in one sentence
/// (optional; the answer to After the sermon's first step on that sermon, so no new field exists), its passage, and
/// Done. It holds the sermon's uid, so words typed after another sermon began still land on this one.
struct SermonEndCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Never for a journal day (lane journal): it has no End sermon, and isn't kept under Sermons I heard.
        if let card = model.sermonSession.endCard, JournalBox(sermonUID: card.sermonUID) == nil {
            SermonEndCardFace(card: card).id(card.sermonUID)
        }
    }
}

private struct SermonEndCardFace: View {
    @Environment(AppModel.self) private var model
    let card: SermonReview.EndCard
    @State private var mainPoint = ""
    @State private var kept: String?
    /// The main point as the card loaded it (its revision): the base it keeps on, so a newer one kept meanwhile
    /// elsewhere is refused as a stale edit, never written over.
    @State private var loaded = AppModel.LoadedMainPoint(body: "", revision: nil)
    /// A newer main point found when keeping: shown, his words kept beside it as a page, and made the main point only by
    /// "Use mine as the main point", never by a field losing focus or the card going away.
    @State private var newer: AppModel.LoadedMainPoint?
    @State private var problem: String?
    @FocusState private var typing: Bool

    var body: some View {
        let sermon = model.actions.sermon(card.sermonUID)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(ContentKind.sermon.color)
                Text("Kept under Sermons I heard · \(sermon?.displayTitle ?? card.title)")
                    .font(Theme.label.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityIdentifier("sermonEndCard.kept")
                Spacer(minLength: 0)
            }
            TextField("Main point", text: $mainPoint, prompt: Text("Main point in one sentence (optional)"))
                .textFieldStyle(.roundedBorder)
                .focused($typing)
                .submitLabel(.done)
                .onSubmit { keep() }
                .onChange(of: typing) { _, now in if !now { keep() } }
                // Kept on this device as typed, so a crash or a quit before Done doesn't lose them (recoverEndCard).
                .onChange(of: mainPoint) { _, words in noteUnkept(words) }
                .accessibilityIdentifier("sermonEndCard.mainPoint")
            if let sermon {
                if let main = sermon.mainPassage {
                    HStack(spacing: 6) {
                        Text("Passage").font(Theme.small).foregroundStyle(Theme.muted)
                        Button(main.formatted) { model.show(main) }
                            .buttonStyle(.pill(.sermon, compact: true))
                            .accessibilityIdentifier("sermonEndCard.passage")
                    }
                } else {
                    SermonPassagesField(sermon: sermon, prefilled: false)
                }
            }
            if let compared = card.compared {
                Text(compared + ".").font(Theme.small).foregroundStyle(Theme.muted)
            }
            if let problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(problem).font(.caption).foregroundStyle(.red)
                    if newer != nil {
                        Button("Use mine as the main point") { keepMine() }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                            .accessibilityIdentifier("sermonEndCard.keepMine")
                    }
                }
            }
            HStack {
                Spacer()
                // No default-button shortcut: the card isn't modal, and on the Mac a window's default button takes
                // Return pressed in other fields too (Search, Go to). The field's Return keeps the main point.
                Button("Done") { done() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("sermonEndCard.done")
            }
        }
        .padding(14)
        .frame(maxWidth: 440)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.rule, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
        .onAppear {
            loaded = model.loadedSermonMainPoint(card.sermonUID) ?? AppModel.LoadedMainPoint(body: "", revision: nil)
            kept = loaded.body
            // Words typed before a crash or a quit, on the revision they were typed on (a newer one is still refused).
            if let unkept = model.unkeptMainPoint(card.sermonUID) {
                loaded.revision = unkept.base
                mainPoint = unkept.words
            } else {
                mainPoint = loaded.body
            }
        }
        // Closed any way with words in it (the window gone, another sermon): they're kept.
        .onDisappear { keep() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sermonEndCard")
    }

    /// The main point kept as After the sermon's answer on this sermon, once for each change of words, on the revision
    /// the card loaded. Only a keep that worked moves that base on.
    private func keep() {
        let words = mainPoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words != kept?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        if model.keepSermonMainPoint(card.sermonUID, words, loaded: loaded) {
            kept = words
            problem = nil
            newer = nil
            loaded = model.loadedSermonMainPoint(card.sermonUID) ?? loaded
            model.noteEndCardWords(for: card.sermonUID, nil)
        } else {
            problem = model.problem ?? "The main point couldn't be kept"
            newer = model.loadedSermonMainPoint(card.sermonUID).flatMap { $0.revision != loaded.revision ? $0 : nil }
            // Refused as stale: his words go in the study at once, beside the newer one, so nothing waits on this
            // device alone; "Use mine as the main point" can still make them the answer.
            if let newer, model.keepMainPointBeside(card.sermonUID, words) {
                kept = words
                problem = AppModel.keptBesideProblem(newer.body)
                model.noteEndCardWords(for: card.sermonUID, nil)
            }
        }
    }

    /// His answer to a newer main point: his words kept after it, which it stays before in the history.
    private func keepMine() {
        guard let newer else { return }
        let words = mainPoint.trimmingCharacters(in: .whitespacesAndNewlines)
        loaded = newer
        if model.keepSermonMainPoint(card.sermonUID, words, loaded: loaded) {
            kept = words
            problem = nil
            self.newer = nil
            loaded = model.loadedSermonMainPoint(card.sermonUID) ?? loaded
            model.noteEndCardWords(for: card.sermonUID, nil)
        } else {
            problem = model.problem ?? "The main point couldn't be kept"
        }
    }

    private func noteUnkept(_ words: String) {
        let typed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let same = typed == (kept ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        model.noteEndCardWords(for: card.sermonUID, same ? nil : AppModel.UnkeptMainPoint(sermonUID: card.sermonUID, title: card.title,
                                                                                          words: words, base: loaded.revision))
    }

    private func done() {
        keep()
        // Closed once nothing is unkept: kept, or kept beside a newer one (his words are in the study either way).
        guard problem == nil || (newer != nil && kept == mainPoint.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        // Nothing of this card is unkept now (kept, as kept, or emptied): its entry goes, so closing can't bring it back.
        model.noteEndCardWords(for: card.sermonUID, nil)
        model.closeSermonEndCard()
    }
}

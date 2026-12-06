import SwiftUI

// The drawing box's side of verse cards and maps (Model/VerseCards.swift): what DrawingSheet calls
// through two one-line hooks, so its own layout stays as it is (docs/ipad-reliability.md: the
// box's toolbar branches are AnyView, its layout from the width it's offered).

/// More › Turn Pasted Verses into Cards (and back into text). Only the boxes' flags change, as
/// one step to undo; no stroke or box moves.
struct VerseCardMenuItems: View {
    let controller: DrawingController

    var body: some View { items }

    /// Erased, as the toolbar's other branches are (0.66.3, 0.71.1: one deep generic type ran the
    /// iPad's 1 MB main stack out).
    private var items: AnyView {
        _ = controller.changes  // counted again as the page changes
        let counts = VerseCards.counts(controller.surface?.texts() ?? [])
        return AnyView(Group {
            Button { controller.surface?.perform(.verseCards(true)) } label: {
                Label(counts.quotes == 1 ? "Turn Pasted Verse into a Card" : "Turn Pasted Verses into Cards", systemImage: "rectangle.stack")
            }
            .disabled(counts.quotes == counts.cards)
            .accessibilityIdentifier("drawing.verseCards")
            if counts.cards > 0 {
                Button { controller.surface?.perform(.verseCards(false)) } label: {
                    Label(counts.cards == 1 ? "Turn Card Back into Text" : "Turn Cards Back into Text", systemImage: "text.alignleft")
                }
                .accessibilityIdentifier("drawing.verseCardsOff")
            }
        })
    }
}

/// The same items as a small menu of their own, for the wide toolbar's one row (which has no ⋯
/// menu): shown only while the page has a verse quote on it.
struct VerseCardToolbarMenu: View {
    let controller: DrawingController

    var body: some View { menu }

    private var menu: AnyView {
        _ = controller.changes
        guard VerseCards.counts(controller.surface?.texts() ?? []).quotes > 0 else { return AnyView(EmptyView()) }
        return AnyView(Menu {
            VerseCardMenuItems(controller: controller)
        } label: {
            Image(systemName: "rectangle.stack").frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .fixedSize()
        .accessibilityLabel("Verse cards")
        .accessibilityIdentifier("drawing.verseCardsMenu"))
    }
}

/// A passage a card's reference opened.
struct CardPeek: Identifiable, Equatable {
    var passage: Daily.Passage
    var id: String { passage.label }
}

/// The drawing box's hooks for cards and maps: a card's reference opens its passage (the peek);
/// the cards read the library (VerseCards.provider); and when a verse from a third book lands on
/// the page, "This is becoming a map. Give it a title?" is asked once, without stopping the writing.
struct VerseCardHooks: ViewModifier {
    @Environment(AppModel.self) private var model
    let controller: DrawingController
    @State private var peek: CardPeek?
    @State private var lastTexts: [DrawingData.Text]?
    @State private var asked = false
    @State private var offering = false
    @State private var naming = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { mapOffer }
            .sheet(item: $peek) { p in
                PassagePeek(passage: p.passage)
                    #if os(iOS)
                    .presentationDetents([.medium, .large])
                    #endif
            }
            .sheet(isPresented: $naming) {
                MapTitlePrompt(start: model.editingTitle) { title in
                    model.editingTitle = title
                    model.message = "Named the map “\(title)”. Saving keeps it."
                }
            }
            .onAppear {
                model.installVerseCards()
                controller.openPassage = { passage in peek = CardPeek(passage: passage) }
            }
            .onChange(of: controller.changes) { watchForMap() }
            #if DEBUG
            .task { await debugAdd() }
            #endif
    }

    #if DEBUG
    /// `WOL_VERSE_CARDS_ADD="Titus 3:12|Acts 17:26"` (debug builds): Add to note for each passage, in
    /// turn, once the page has loaded, as the reader's bar does it (VerseCardsUITests).
    private func debugAdd() async {
        // Once a launch: not again when the box opens on the saved page.
        guard let list = ProcessInfo.processInfo.environment["WOL_VERSE_CARDS_ADD"], !VerseCardDebug.added else { return }
        VerseCardDebug.added = true
        for _ in 0..<200 where !(controller.loaded && controller.visible.width > 0) { try? await Task.sleep(for: .milliseconds(50)) }
        let books = model.books.map { (name: $0.name, chapters: $0.chapters) }
        for text in list.split(separator: "|").map(String.init) {
            guard case .passage(let ref)? = References.parse(text, books: books), let verse = ref.verse,
                  let words = model.passageQuote(Daily.Passage(book: ref.book, chapter: ref.chapter, start: verse, end: ref.endVerse ?? verse)) else {
                model.problem = "WOL_VERSE_CARDS_ADD: no verse “\(text)”"
                continue
            }
            model.addToHandwrittenPage(words)
            try? await Task.sleep(for: .milliseconds(600))
        }
    }
    #endif

    /// The note's own verses, when it's on the Bible (they count among a map's books).
    private var own: Daily.Passage? {
        guard let a = model.editing?.anchor, a.isScripture, !a.isSermonPage else { return nil }
        return Daily.Passage(book: a.book, chapter: a.chapter, start: a.start, end: a.end)
    }

    /// Compares the page's boxes with the last seen (only when their number changed: a paste, Add
    /// to note, a delete), and offers a title the first time the page becomes a map.
    private func watchForMap() {
        guard controller.loaded, let now = controller.surface?.texts() else { return }
        // Before any change seen here: the page as the box opened it.
        let before = lastTexts ?? controller.baselineTexts ?? now
        guard before.count != now.count else { lastTexts = before; return }
        lastTexts = now
        guard !asked, (model.editing?.titleText ?? "").trimmingCharacters(in: .whitespaces).isEmpty,
              VerseMaps.becameMap(before: before, after: now, own: own) else { return }
        asked = true
        withAnimation { offering = true }
    }

    @ViewBuilder private var mapOffer: some View {
        if offering {
            HStack(spacing: 10) {
                Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(.tint)
                Text("This is becoming a map. Give it a title?").font(.callout)
                Button("Title…") {
                    naming = true
                    withAnimation { offering = false }
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .accessibilityIdentifier("map.title")
                Button { withAnimation { offering = false } } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Not now")
                    .accessibilityIdentifier("map.notNow")
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.secondary.opacity(0.2)))
            .padding(.bottom, 64)
            .padding(.horizontal, 16)
            .transition(.opacity)
            .task {
                // It goes by itself: nothing waits on it.
                try? await Task.sleep(for: .seconds(30))
                withAnimation { offering = false }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("map.offer")
        }
    }
}

#if DEBUG
@MainActor enum VerseCardDebug { static var added = false }
#endif

/// The map's title, asked in a small sheet (an alert's text field shows its words only once on
/// the Mac; docs/CLAUDE notes on NamePrompt).
struct MapTitlePrompt: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @FocusState private var focused: Bool
    let set: (String) -> Void

    init(start: String, set: @escaping (String) -> Void) {
        _title = State(initialValue: start)
        self.set = set
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Title this map").font(.headline)
            Text("The question the verses gather round, as “Why does God bring certain people…”.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Title", text: $title, prompt: Text("Title"))
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(save)
                .accessibilityIdentifier("map.titleField")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Set Title", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("map.setTitle")
            }
        }
        .padding(20)
        .frame(minWidth: 0, maxWidth: 460)
        .onAppear { focused = true }
        #if os(iOS)
        .presentationDetents([.height(220)])
        #endif
    }

    private func save() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        set(t)
        dismiss()
    }
}

import SwiftUI

/// The passage beside (lane w1-launch-sermon, S11): while a sermon's drawing box is open on the Mac or the iPad, the
/// Notes tab beside it shows the sermon's main passage, or the last passage gone to from the box, where it said "The
/// column comes back when it's closed".
///
/// Plain `Text` only: no `ChapterTextView`, no selection, no text field and no focus. Live beside the box, the
/// sermon's page and the chapter's column made an AttributeGraph cycle that hung the iPad (lane S1,
/// docs/reliability/a-selection-set-inside-the-text-views-update-lane-s1-2026-10-24.md); this reads its verses once
/// per passage, follows a value set from a tap or a Return (`SermonSessionState.beside`), and holds nothing UIKit.
/// `test_native_source` keeps it so.
struct SermonCaptureBeside: View {
    @Environment(AppModel.self) private var model
    let sermonUID: String
    @State private var verses: [Library.Verse] = []
    @State private var read: String?

    var body: some View {
        let shown = model.sermonBesidePassage(sermonUID)
        VStack(alignment: .leading, spacing: 10) {
            if let shown {
                head(shown.passage, fromBox: shown.fromBox)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(verses) { verse in
                            (Text("\(verse.number) ").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                             + Text(verse.text))
                                .font(.reading(15))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if verses.isEmpty, read == shown.passage.formatted {
                            Text("\(shown.passage.book) \(shown.passage.chapter) isn't on this device yet.")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    .padding(.bottom, 12)
                }
            } else {
                Text("Type the passage in the box's head and it shows here.")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("sermonBeside.empty")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 14)
        .task(id: shown?.passage.formatted) {
            guard let ref = shown?.passage else { verses = []; read = nil; return }
            verses = Self.verses(of: ref, in: model.library.chapter(ref.book, ref.chapter))
            read = ref.formatted
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sermonBeside")
    }

    private func head(_ ref: PassageRef, fromBox: Bool) -> some View {
        HStack(spacing: 8) {
            Text(fromBox ? "\(ref.formatted) · from the box" : "Main passage · \(ref.formatted)")
                .font(Theme.label.weight(.semibold))
                .foregroundStyle(ContentKind.sermon.color)
                .lineLimit(1)
                .accessibilityIdentifier("sermonBeside.head")
            Spacer(minLength: 0)
            if fromBox, let main = model.actions.sermon(sermonUID)?.mainPassage {
                Button(main.formatted) { model.sermonBesideBackToMain() }
                    .buttonStyle(.pill(.sermon, compact: true))
                    .help("Back to the main passage")
                    .accessibilityLabel("Back to the main passage, \(main.formatted)")
                    .accessibilityIdentifier("sermonBeside.main")
            }
            Button("Open in the Bible") { model.show(ref) }
                .buttonStyle(.borderless)
                .font(Theme.small)
                .accessibilityIdentifier("sermonBeside.open")
        }
    }

    /// The passage's verses in its first chapter (a passage running on shows its first chapter from its verse on).
    static func verses(of ref: PassageRef, in chapter: Library.Chapter?) -> [Library.Verse] {
        guard let chapter else { return [] }
        let start = ref.verse ?? 1
        let end = ref.endChapter != nil || ref.verse == nil ? Int.max : (ref.endVerse ?? start)
        return chapter.verses.filter { $0.number >= start && $0.number <= end && !$0.missing }
    }
}

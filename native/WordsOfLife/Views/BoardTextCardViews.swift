import SwiftUI

// Lane board-text-boxes: how a Study Board's text card draws its Markdown, is typed in, and is sized. What it keeps is
// Model/BoardTextCard.swift; the board's page (StudyBoardViews.swift) places it and owns the clicks.

/// A text card's type, in board units at 100%: one set on every device, as `CardType`.
enum BoardTextType {
    static let body: CGFloat = 13
    static func heading(_ level: Int) -> CGFloat { [1: 20, 2: 17][level] ?? 14.5 }
    /// Room at the right for the card's ×, typed in or not, so the words wrap the same both ways.
    static let insets = EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 24)
    /// A card's `y` is the middle of a usual card: it's drawn down from 60 above, so typing never moves it.
    static let top: CGFloat = 60

    @MainActor static var family: String { ReadingLook.shared.style.face.family }
}

/// The words as read: headings, bullets, numbers and checkboxes, with bold, italic, highlights and references as a note's.
struct BoardCardWords: View {
    @Environment(AppModel.self) private var model
    let text: String
    let book: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(BoardCardText.lines(text)) { line in
                row(line).padding(.leading, CGFloat(line.depth) * 14)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ line: BoardCardText.Line) -> some View {
        switch line.kind {
        case .heading(let level):
            words(line.text, size: BoardTextType.heading(level)).fontWeight(.semibold).padding(.top, line.id == 0 ? 0 : 3)
                .accessibilityAddTraits(.isHeader)
        case .bullet: marked("•", line.text)
        case .number(let n): marked(n, line.text)
        case .box(let done):
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: done ? "checkmark.square" : "square").font(.system(size: BoardTextType.body - 1))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(done ? "Done" : "Not done")
                words(line.text).strikethrough(done, color: .secondary)
            }
        case .quote:
            words(line.text).italic().padding(.leading, 8)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.rule).frame(width: 2) }
        case .rule: Divider().padding(.vertical, 2)
        case .gap: Color.clear.frame(height: 6)
        case .plain: words(line.text)
        }
    }

    private func marked(_ mark: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(mark).font(.custom(BoardTextType.family, fixedSize: BoardTextType.body)).foregroundStyle(.secondary)
            words(text)
        }
    }

    private func words(_ text: String, size: CGFloat = BoardTextType.body) -> some View {
        PassageText(model.linked(NoteBody.formatted(text), context: book.isEmpty ? nil : PassageRef(book: book, chapter: 1), options: .lists))
            .font(.custom(BoardTextType.family, fixedSize: size))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The card while he types in it: the note's live editor on the card's paper. Laid out at the board's zoom, never scaled
/// (a text view inside a scale puts its cursor in the wrong place), so the words wrap as the card's do.
struct BoardCardEditor: View {
    let typing: BoardCardTyping
    let cardID: String
    let width: CGFloat
    let least: CGFloat
    let zoom: CGFloat
    let tint: Color
    let book: String
    let end: () -> Void
    let caret: (CGRect) -> Void
    @State private var handle = LiveEditorHandle()

    /// This card's words only: an editor going away (a last autocorrection) never writes in the card opened after it.
    private var words: Binding<String> {
        Binding(get: { typing.cardID == cardID ? typing.text : "" }, set: { if typing.cardID == cardID { typing.text = $0 } })
    }

    var body: some View {
        LiveTextRepresentable(text: words, handle: handle,
                              card: LiveCardSetup(family: BoardTextType.family, size: max(6, BoardTextType.body * zoom), book: book, escape: end, caret: caret))
            .padding(EdgeInsets(top: BoardTextType.insets.top * zoom, leading: BoardTextType.insets.leading * zoom,
                                bottom: BoardTextType.insets.bottom * zoom, trailing: BoardTextType.insets.trailing * zoom))
            .frame(width: width * zoom, alignment: .topLeading)
            .frame(minHeight: max(40, least) * zoom, alignment: .topLeading)
            .background(.background, in: RoundedRectangle(cornerRadius: 10 * zoom))
            .overlay(RoundedRectangle(cornerRadius: 10 * zoom).strokeBorder(tint, lineWidth: 2))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("studyBoard.typing")
    }
}

/// What a selected text card offers, over its top edge: Edit, its colour, Remove.
struct BoardCardBar: View {
    let color: String
    let accent: (String) -> Color
    let edit: () -> Void
    let recolor: (String) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button(action: edit) { Image(systemName: "pencil").frame(width: 30, height: 28).contentShape(Rectangle()) }
                .help("Edit the words (or double-click the card)")
                .accessibilityLabel("Edit")
                .accessibilityIdentifier("studyBoard.cardBar.edit")
            Menu {
                Picker("Colour", selection: Binding(get: { color }, set: recolor)) {
                    ForEach(["gold", "blue", "green", "rose", "purple", "orange"], id: \.self) { Text($0.capitalized).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Circle().fill(accent(color)).frame(width: 14, height: 14).frame(width: 30, height: 28).contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Colour")
            Button(action: remove) { Image(systemName: "trash").frame(width: 30, height: 28).contentShape(Rectangle()) }
                .help("Remove the card (Delete)")
                .accessibilityLabel("Remove")
                .accessibilityIdentifier("studyBoard.cardBar.remove")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .padding(.horizontal, 4)
        .background(Theme.window, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.rule, lineWidth: 0.7))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
    }
}

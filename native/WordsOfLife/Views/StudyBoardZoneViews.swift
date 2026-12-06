import SwiftUI

// Lane study-board-zones: a book's board's zones on the Study Board page (StudyBoardViews.swift). Set
// Up Zones (a mode with Done) makes, moves, sizes, renames, re-chapters and removes them; outside the
// mode they show as blank paper with their ink. Writing on them is the drawing box's canvas, one per
// zone (the spike's result, docs/lanes/study-board-zones.md › Rabbit holes).

/// What the zone sheet is for: a new zone over a dragged frame, or a zone to rename or re-chapter.
struct ZoneSheetRequest: Identifiable {
    enum Purpose { case new(CGRect), edit(String) }
    var id = UUID()
    var purpose: Purpose
}

/// Name and chapters for a zone: "5–7", "5, 7, 9", "13, 15, 18" (the author, 2026-11-30: any chapters he picks).
struct ZoneSheet: View {
    let book: String
    let start: (title: String, chapters: String)
    let save: (String, [Int]) throws -> Void
    let cancel: () -> Void
    @State private var title = ""
    @State private var chapters = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. Sermon on the Mount)", text: $title)
                    .accessibilityIdentifier("studyBoard.zone.name")
                TextField("Chapters of \(book) (5, 5–7, or 5, 7, 9)", text: $chapters)
                    .accessibilityIdentifier("studyBoard.zone.chapters")
                if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            }
            .navigationTitle("Zone")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do { try save(title, try StudyBoards.parseChapters(chapters, book: book)) } catch { problem = error.localizedDescription }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chapters.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("studyBoard.zone.save")
                }
            }
        }
        .onAppear { title = start.title; chapters = start.chapters }
        #if os(macOS)
        .frame(width: 420, height: 220)
        #endif
    }
}

/// Board › Name and Book…: the board's title, and its book (a book's board has zones). A book once given is
/// changed, never taken away (the merge keeps the newest non-empty one, data-safety item 3).
struct BoardNameSheet: View {
    let title: String
    let book: String
    let save: (String, String) throws -> Void
    let cancel: () -> Void
    @State private var name = ""
    @State private var chosen = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $name).accessibilityIdentifier("studyBoard.board.title")
                Picker("Book", selection: $chosen) {
                    if book.isEmpty { Text("None").tag("") }
                    ForEach(LinksOut.books, id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier("studyBoard.board.book")
                if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            }
            .navigationTitle("Name and Book")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { do { try save(name, chosen) } catch { problem = error.localizedDescription } }
                        .accessibilityIdentifier("studyBoard.board.save")
                }
            }
        }
        .onAppear { name = title; chosen = book }
        #if os(macOS)
        .frame(width: 420, height: 220)
        #endif
    }
}

/// The board's ink as pictures: each zone's pages at the zone's place and the open area's, never
/// clipped to a zone's frame (ink past an edge shows where it went). Drawn under the zones' edges and
/// the cards; it takes no touches.
struct BoardInkPicture: View {
    struct Placed: Equatable {
        var origin: CGPoint
        var drawing: DrawingData
    }
    let pages: [Placed]
    let zoom: CGFloat
    let pan: CGSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, _ in
            for page in pages {
                var c = context
                c.translateBy(x: page.origin.x * zoom + pan.width, y: page.origin.y * zoom + pan.height)
                DrawingPicture.paint(page.drawing, in: &c, size: CGSize(width: CGFloat(page.drawing.width) * zoom, height: CGFloat(page.drawing.height) * zoom),
                                     dark: scheme == .dark, paper: false)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A zone's frame on the board: blank paper with a thin edge, its name and chapters above its top left.
/// A zone whose leaf hasn't arrived yet (sync order) is a dashed outline with no name, taking nothing.
struct ZoneFrame: View {
    let title: String
    let chapters: String
    let arrived: Bool
    let settingUp: Bool
    let size: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(arrived ? AnyShapeStyle(.background) : AnyShapeStyle(Color.clear))
                .overlay(Rectangle().strokeBorder(settingUp ? Color.orange.opacity(0.8) : Theme.rule,
                                                  style: StrokeStyle(lineWidth: settingUp ? 1.5 : 0.8, dash: arrived ? [] : [6, 4])))
                .frame(width: size.width, height: size.height)
            if arrived {
                Text(chapters.isEmpty ? title : "\(title) · \(chapters)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .offset(y: -18)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(arrived ? "Zone \(title), chapters \(chapters)" : "Zone arriving")
    }
}

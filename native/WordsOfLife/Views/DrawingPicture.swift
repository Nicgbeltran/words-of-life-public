import SwiftUI

/// A handwritten drawing drawn from its strokes and pasted words, on paper that suits light or dark appearance.
/// Its tape is down; a tap on a strip reveals what's under it and a second tap hides it again, as
/// GoodNotes lets tape be revealed while only reading (DrawingTape); nothing is kept.
struct DrawingPicture: View, Equatable {
    let data: DrawingData
    /// What a tap off the tape does (open the drawing, read it beside the text). With it, a tap on
    /// tape only lifts it; without it, the tap also reaches what's round the picture.
    var tapped: (() -> Void)? = nil
    /// What a tap on a verse card's reference does (VerseCards.swift): open the passage. Without
    /// it, a card's reference is only words.
    var openPassage: ((Daily.Passage) -> Void)? = nil
    /// The same page is the same picture (`.equatable()` at the note editor): its closures can't be
    /// compared, so each keystroke in the editor painted every stroke again (lane speed-audit).
    static func == (a: DrawingPicture, b: DrawingPicture) -> Bool {
        a.data == b.data && (a.tapped == nil) == (b.tapped == nil) && (a.openPassage == nil) == (b.openPassage == nil)
    }
    @Environment(\.colorScheme) private var scheme
    /// White paper unless dark paper was asked for in the drawing box (as GoodNotes keeps pages white).
    @AppStorage(DrawingTools.darkPaperKey) private var darkPaper = false
    @State private var revealed: Set<DrawingData.Tape> = []

    /// The part of the page a picture shows: all of a page of the usual width; of a wider one, its writing,
    /// never narrower than the usual page (the export's rule, `HandwritingExport.region`), so room added to
    /// the side doesn't shrink what's written (a new sermon's page is 1900 wide, 2026-11-09).
    static func area(_ d: DrawingData) -> CGRect {
        guard Double(d.width) > DrawingFormat.width else { return CGRect(x: 0, y: 0, width: Double(max(d.width, 1)), height: Double(max(d.height, 1))) }
        return HandwritingExport.region(d, trim: true)
    }

    var body: some View {
        let area = Self.area(data)
        Canvas { context, size in
            let scale = size.width / max(area.width, 1)
            context.translateBy(x: -area.minX * scale, y: -area.minY * scale)
            Self.paint(data, in: &context, size: CGSize(width: CGFloat(data.width) * scale, height: CGFloat(data.height) * scale),
                       dark: darkPaper && scheme == .dark, revealed: revealed)
        }
        .aspectRatio(area.width / max(area.height, 1), contentMode: .fit)
        .accessibilityLabel("Handwritten note")
        .overlay {
            if !data.tapes.isEmpty || tapped != nil || (openPassage != nil && data.texts.contains(where: \.card)) {
                GeometryReader { geo in
                    let tap = SpatialTapGesture().onEnded { tap in
                        let scale = area.width / max(geo.size.width, 1)
                        let p = DrawingTape.V(area.minX + tap.location.x * scale, area.minY + tap.location.y * scale)
                        if let i = DrawingTape.hit(data.tapes, at: p, slop: 4 * scale) {
                            revealed.formSymmetricDifference([data.tapes[i]])
                        } else if let openPassage, let card = VerseCards.tap(data.texts, at: CGPoint(x: p.x, y: p.y)),
                                  case .open(let passage) = card.tap {
                            openPassage(passage)
                        } else {
                            tapped?()
                        }
                    }
                    Group {
                        if tapped != nil {
                            Color.clear.contentShape(Rectangle()).gesture(tap)
                        } else {
                            Color.clear.contentShape(Rectangle()).simultaneousGesture(tap)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(data.tapes.isEmpty ? "Handwritten note" : "Tape over the writing")
                    .accessibilityHint(data.tapes.isEmpty ? "" : "Tap a strip of tape to see what's under it, and again to hide it")
                    .accessibilityAddTraits(tapped != nil ? .isButton : [])
                    .accessibilityAction { tapped?() }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
    }

    /// `hiding`: a text box being typed in, drawn without its words (the typing box shows them).
    /// `revealed`: tapes tapped up (DrawingTape), or every tape with `revealAll` (an export's choice).
    static func paint(_ data: DrawingData, in context: inout GraphicsContext, size: CGSize, dark: Bool, paper: Bool = true, hiding: Int? = nil,
                      revealed: Set<DrawingData.Tape> = [], revealAll: Bool = false) {
        let scale = size.width / CGFloat(max(data.width, 1))
        let colors = dark ? DrawingFormat.nativePaper.dark : DrawingFormat.nativePaper.light
        if paper {
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: colors.fill)))
            let gap = CGFloat(DrawingFormat.lineGap) * scale
            if DrawingFormat.ruling(data.paper) == "dotted", gap >= 1 {
                // A dot where the grid's lines would cross.
                var dots = Path()
                let r = max(0.6, DrawingFormat.dotRadius * scale)
                for p in DrawingFormat.paperDots(width: size.width / scale, height: size.height / scale) {
                    dots.addEllipse(in: CGRect(x: p.x * scale - r, y: p.y * scale - r, width: 2 * r, height: 2 * r))
                }
                context.fill(dots, with: .color(Color(hex: colors.rule)))
            }
            // At zero width the gap is zero and the loops below would never end (a frozen window).
            if DrawingFormat.ruling(data.paper) != "plain", DrawingFormat.ruling(data.paper) != "dotted", gap >= 1 {
                var lines = Path()
                var y = gap
                while y < size.height { lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: size.width, y: y)); y += gap }
                if DrawingFormat.ruling(data.paper) == "grid" {
                    var x = gap
                    while x < size.width { lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: size.height)); x += gap }
                }
                context.stroke(lines, with: .color(Color(hex: colors.rule)), lineWidth: max(0.5, scale))

            }
        }
        // Shapes lie on the paper under everything; text boxes under the ink, unless brought to the
        // front, as on the canvas; tape over everything.
        if !data.shapes.isEmpty {
            context.withCGContext { cg in
                cg.scaleBy(x: scale, y: scale)
                for s in data.shapes { DrawingShapes.draw(s, in: cg, dark: dark) }
            }
        }
        paintTexts(data.texts, front: false, in: &context, scale: scale, dark: dark, hiding: hiding)
        if !data.strokes.isEmpty {
            context.withCGContext { cg in
                cg.scaleBy(x: scale, y: scale)
                for stroke in data.strokes { StrokeArt.draw(stroke, in: cg, dark: dark) }
            }
        }
        paintTexts(data.texts, front: true, in: &context, scale: scale, dark: dark, hiding: hiding)
        if !data.tapes.isEmpty {
            context.withCGContext { cg in
                cg.scaleBy(x: scale, y: scale)
                for t in data.tapes { DrawingTape.draw(t, in: cg, dark: dark, revealed: revealAll || revealed.contains(t)) }
            }
        }
    }

    static func paintTexts(_ texts: [DrawingData.Text], front: Bool, in context: inout GraphicsContext, scale: CGFloat, dark: Bool, hiding: Int?) {
        guard texts.contains(where: { $0.front == front }) else { return }
        context.withCGContext { cg in
            cg.scaleBy(x: scale, y: scale)
            for (i, t) in texts.enumerated() where t.front == front { DrawingTexts.draw(t, in: cg, dark: dark, words: i != hiding) }
        }
    }

    /// One stroke, in its pen's look (StrokeArt: the brush, the pencil's grain, dashes and dots).
    static func paintStroke(_ stroke: DrawingData.Stroke, in context: inout GraphicsContext, scale: CGFloat, dark: Bool) {
        context.withCGContext { cg in
            cg.scaleBy(x: scale, y: scale)
            StrokeArt.draw(stroke, in: cg, dark: dark)
        }
    }
}

/// A drawing on a note card: the top of what's written, at a size you can read (DrawingPreview),
/// with a fade at the foot when the writing goes on below.
struct DrawingCard: View, Equatable {
    /// The card's id (the note, the drawing and the history mode, as DrawingPreview.of keys the preview).
    let id: String
    let preview: DrawingPreview
    static func == (a: DrawingCard, b: DrawingCard) -> Bool { a.id == b.id && a.preview == b.preview }
    @Environment(\.colorScheme) private var scheme
    @AppStorage(DrawingTools.darkPaperKey) private var darkPaper = false
    @State private var picture: CGImage?

    var body: some View {
        let region = preview.region
        let dark = darkPaper && scheme == .dark
        let key = PreviewPictures.Key(id: id, version: preview.version, dark: dark)
        let paper = Color(hex: dark ? DrawingFormat.nativePaper.dark.fill : DrawingFormat.nativePaper.light.fill)
        // Painted once on a worker and kept (PreviewPictures): a Canvas here painted every stroke on
        // the main thread at every draw of the list (lane speed-audit-3). The paper until it's painted.
        Group {
            if let picture = picture ?? PreviewPictures.kept(key) {
                Image(decorative: picture, scale: 1).resizable()
            } else {
                paper
            }
        }
        .aspectRatio(region.width / max(region.height, 1), contentMode: .fit)
        .frame(maxWidth: 560, alignment: .leading)
        .overlay(alignment: .bottom) {
            if preview.more {
                LinearGradient(colors: [paper.opacity(0), paper], startPoint: .top, endPoint: .bottom)
                    .frame(height: 22)
                    .overlay(alignment: .bottomTrailing) {
                        Text("continues").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.bottom, 2)
                    }
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
        .accessibilityElement()
        .accessibilityLabel(preview.more ? "Handwritten note, the top of the page" : "Handwritten note")
        .task(id: key) {
            picture = PreviewPictures.kept(key)  // never the old page's picture while the new one is painted
            picture = await PreviewPictures.picture(key, of: preview)
        }
    }
}

/// A note's words and drawings in order (the web app's NoteText): bold, italic and highlight
/// markers are shown as formatting; drawings as pictures. The references in the words are links,
/// previewed and followed as everywhere (PassageText), chapters alone among them ("Romans 8": the
/// words are the author's own), "v. 5" read against `context`, the note's own passage. Display only:
/// the note's text is never changed. A compact card (a button that opens the note) keeps them plain.
/// A card's first drawing (NoteBody, compact): the preview kept for it at once, whatever the writing's
/// stamp, and a newer one read in a task a moment later; with none kept yet, its room until the page is
/// read. Read in the card's body, every card of All notes or a column built its leaf's pages in one block
/// on the main thread at its first open after a launch (lane speed-audit-10); now each card reads its own,
/// a card at a time, the window answering between them.
struct CardDrawingPreview: View {
    @Environment(AppModel.self) private var model
    let key: String
    let uid: String
    let noteUID: String?
    /// The drawing and stamp a read found nothing at (still coming through iCloud, or missing).
    @State private var missing: String?
    /// Moved when a read kept a preview, so the body shows it (the kept previews aren't observed).
    @State private var read = 0

    var body: some View {
        let stamp = model.notePictureStamp, reading = key + "|" + stamp
        let _ = read
        Group {
            if missing == reading {
                // Still coming through iCloud, or missing: said as the editor says it (lane E).
                DrawingArriving(uid: uid)
            } else if let preview = DrawingPreview.anyKept(key) {
                DrawingCard(id: key, preview: preview).equatable()
            } else {
                Color.clear.frame(height: 96)  // its room while the page is read
            }
        }
        // Keyed on the drawing too: a row given another note keeps its stamp (the study document's rows).
        .task(id: reading) {
            guard DrawingPreview.keptNow(key, stamp: stamp) == nil else { return }
            await model.actions.prepareLeafShown(noteUID: noteUID)  // what shows, worked out on a worker
            await MainSteps.step {
                if DrawingPreview.of(key, stamp: stamp, load: { model.noteDrawing(uid, noteUID: noteUID) }) == nil { missing = reading }
                else { missing = nil }
                read += 1
            }
        }
    }
}

struct NoteBody: View {
    @Environment(AppModel.self) private var model
    let text: String
    var compact = false
    var context: PassageRef? = nil
    var options: References.ScanOptions = .lists
    var noteUID: String? = nil

    var body: some View {
        let parts = DrawingFormat.parts(of: text)
        // A card shows its first drawing (the top of what's written, DrawingCard) and counts the rest.
        let firstDrawing = parts.firstIndex { if case .drawing = $0 { return true } else { return false } }
        let drawings = parts.filter { if case .drawing = $0 { return true } else { return false } }.count
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                switch part {
                case .text(let words):
                    let trimmed = words.trimmingCharacters(in: .newlines)
                    if !trimmed.trimmingCharacters(in: .whitespaces).isEmpty {
                        if compact {
                            Text(Self.formatted(trimmed)).lineLimit(4)
                        } else {
                            PassageText(model.linked(Self.formatted(trimmed), context: context, options: options))
                        }
                    }
                case .drawing(let uid):
                    if compact {
                        if index == firstDrawing {
                            let key = (noteUID ?? uid) + "/" + uid + "/" + model.historyMode.key
                            CardDrawingPreview(key: key, uid: uid, noteUID: noteUID)
                            if drawings > 1 {
                                Text(drawings == 2 ? "and 1 more drawing" : "and \(drawings - 1) more drawings")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    } else if let data = model.noteDrawing(uid, noteUID: noteUID) {
                        DrawingPicture(data: data, openPassage: { p in model.goTo("\(p.book) \(p.chapter):\(p.start)-\(p.end)") })
                            .equatable()
                            .onAppear { model.installVerseCards() }  // its verse cards read the library (VerseCards.swift)
                    } else {
                        DrawingArriving(uid: uid)
                    }
                }
            }
        }
    }

    /// Compiled once: every card and every keystroke's redraw compiled it again (lane speed-audit).
    private static let markup = try! NSRegularExpression(pattern: #"(==[^=]+==|\*\*[^*]+\*\*|\*[^*]+\*)"#)

    static func formatted(_ text: String) -> AttributedString {
        var result = AttributedString()
        let pattern = markup
        let ns = text as NSString
        var last = 0
        for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += AttributedString(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            let token = ns.substring(with: m.range)
            if token.hasPrefix("==") {
                var piece = AttributedString(String(token.dropFirst(2).dropLast(2)))
                piece.backgroundColor = Color(hex: "#f5e8aa")
                result += piece
            } else if token.hasPrefix("**") {
                var piece = AttributedString(String(token.dropFirst(2).dropLast(2)))
                piece.inlinePresentationIntent = .stronglyEmphasized
                result += piece
            } else {
                var piece = AttributedString(String(token.dropFirst().dropLast()))
                piece.inlinePresentationIntent = .emphasized
                result += piece
            }
            last = m.range.location + m.range.length
        }
        result += AttributedString(ns.substring(from: last))
        return result
    }
}

/// A drawing a note names that isn't here: "still arriving from iCloud" (and from which device)
/// while sync is on, never an empty or broken picture (SyncLedger.swift, DrawingArrival).
struct DrawingArriving: View {
    @Environment(AppModel.self) private var model
    let uid: String
    @State private var showing = false

    var body: some View {
        let arrival = DrawingArrival.of(syncEnabled: Store.syncShown, writtenOn: model.actions.deviceWriting(drawing: uid))
        Button { showing = true } label: {
            Label(arrival.title, systemImage: arrival == .missing ? "scribble" : "icloud.and.arrow.down")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 10).padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(arrival.detail)
        .popover(isPresented: $showing) {
            Text(arrival.detail).font(.callout).padding().frame(idealWidth: 320).fixedSize(horizontal: false, vertical: true)
        }
    }
}

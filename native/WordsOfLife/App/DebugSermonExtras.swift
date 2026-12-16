import CoreGraphics
import CoreText
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

#if DEBUG
/// Debug builds only: `WOL_DEMO` steps for lane H's sermon extras (docs/native-plan.md, the sermon
/// extras decision), on a scratch store, so the screens can be seen without a second device:
///   h-template=ID|NAME   the template this run's Sermon button starts with (kept in memory only)
///   h-capture            the Sermon button: a sermon dated today on its template's page
///   h-page               Write by hand on the sermon you're in, from its template's page
///   h-outline-text       a made-up pasted outline kept with the sermon you're in, shown beside the text
///   h-outline-pdf        a made-up one-page PDF outline, the same
///   h-outline-picture    a made-up picture of an outline, the same
///   h-resume             the first sermon "written in on the other device" just now, beside Romans 8:28
///   h-resume-work        unfinished words on a page of the first sermon "on the other device"
///   h-continue           Continue on the resume card showing
///   h-templates          on the Mac, the templates list drawn to templates.png
///   h-editor             on the Mac, the template editor drawn to template-editor.png
/// And the redesign's sermon page (docs/redesign.md › "The iPad in church", SermonNotebook.swift):
///   h-points             two typed main points (and a prayer line) in the sermon you're in, written
///                        a few minutes into it, so the Points tab has times and counts
///   h-sermonpage         on the Mac, the sermon you're in drawn tab by tab, its header above:
///                        sermon-page-text.png, -points, -questions, -prayer (and -dark)
/// The drawing box's tabs open with WOL_DRAWING_OPEN's tab-text, tab-points, tab-questions,
/// tab-prayer (DrawingSheet.swift); a WOL_WINDOW 1220 or more wide (the box beside the chapter at
/// half its width) shows the iPad's sermon dock.
@MainActor
extension DebugScene {
    static func hStep(_ step: String, _ model: AppModel) async {
        let value = step.split(separator: "=", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        guard Store.isScratch else {
            model.problem = "Lane H's steps run on a scratch store (sync off) only"
            return
        }
        switch step {
        case let s where s.hasPrefix("h-template="):
            model.defaultSermonTemplateID = model.actions.pageTemplate(value)?.id ?? SermonTemplates.blankID
        case "h-capture":
            model.drawing = nil
            model.editing = nil
            model.startSermonCapture()
        case "h-page":
            model.addSermonPage(handwritten: true, template: model.defaultSermonTemplateID)
        case "h-outline-text":
            guard let sermon = model.currentSermon else { return }
            model.attachOutlineText(madeUpOutlineWords, name: "Bulletin outline (made up)", to: sermon)
        case "h-outline-pdf":
            guard let sermon = model.currentSermon, let data = madeUpOutlinePDF() else { return }
            if model.save({ _ = try model.actions.attachOutline(to: sermon, file: data, name: "Order of service (made up)") }),
               let kept = model.actions.outlines(of: sermon).last {
                model.showOutline(kept.uid)
            }
        case "h-outline-picture":
            guard let sermon = model.currentSermon, let data = madeUpOutlinePicture() else { return }
            if model.save({ _ = try model.actions.attachOutline(to: sermon, file: data, name: "Photo of the bulletin (made up)") }),
               let kept = model.actions.outlines(of: sermon).last {
                model.showOutline(kept.uid)
            }
        case "h-resume":
            guard let sermon = model.actions.sermons().first(where: { $0.title == "Held by God" }) ?? model.actions.sermons().first else { return }
            let other = StudyActions(context: model.context, device: otherName)
            // Stamped five minutes ahead: this device's own place is kept after 15 s on a chapter (`ReadingAcross.dwell`),
            // and a newer place of its own rightly takes the offer away, which on a slow launch was before the test had
            // looked (2026-12-06). That rule is SermonExtrasTests', not this scene's.
            _ = try? other.visit(book: "Romans", chapter: 8, verse: 28, deviceID: otherDevice, at: Date().addingTimeInterval(299))
            _ = try? other.sermonVisit(sermon.uid, book: "Romans", chapter: 8, verse: 28, writing: "capture", deviceID: otherDevice,
                                       at: Date().addingTimeInterval(300))
            model.closeSermon()
            model.continuity.keepsPlaces = true
            model.continuity.activeSince = .now
            model.changed()
        case "h-resume-work":
            guard let sermon = model.actions.sermons().first(where: { $0.title == "Held by God" }) ?? model.actions.sermons().first else { return }
            let e = AppModel.Editing(anchor: SermonRecord.anchor(sermon.uid), body: "Third point: nothing can separate us — v. 38–39",
                                     original: "", sermonPart: "capture")
            let payload = WorkPayload(editing: e, typed: true, ink: Data(), inkReplacing: nil, strokes: 0,
                                      hash: Unfinished.fingerprint(editing: e, ink: Data()))
            _ = try? StudyActions(context: model.context, device: otherName)
                .keepWork(payload, uid: UUID().uuidString.lowercased(), deviceID: otherDevice, slot: 0, at: Date().addingTimeInterval(-600))
            model.changed()
        case "h-listen-scroll", "h-listen-mark":
            // Decision 175's UI tests: a made-up recording and one stretch written five minutes in,
            // then the scroll (its ▶︎ above the stretch) or Romans 8:28 (the ▶︎ beside its sermon mark).
            guard let sermon = model.currentSermon ?? model.actions.sermons().first(where: { $0.title == "Held by God" }),
                  let chapter = model.library.chapter("Romans", 8),
                  let anchor = try? StudyActions.anchor(in: chapter, start: 28, end: 28) else { return }
            let a = model.actions, began = Date().addingTimeInterval(-600)
            let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[80, 40, 0.5], [200, 90, 0.7]])
            guard model.save({
                try a.startSermonScroll(sermon, at: began)
                let drop = try a.dropInSermon(sermon, passage: PassageRef(book: "Romans", chapter: 8, verse: 28), anchor: anchor)
                drop.createdAt = began.addingTimeInterval(240)
                let leaf = try a.writeSermonLeaf(sermon, drop: drop.uid, anchor: anchor, stroke: stroke)
                for piece in a.writingPieces(place: leaf.uid) { piece.createdAt = began.addingTimeInterval(300) }
                _ = try a.setRecording(sermon, choice: .init(kind: "audio", link: "file:///tmp/listening-moment-synthetic.mp3"))
            }) else { return }
            if step == "h-listen-mark" { model.closeSermon(); model.show(PassageRef(book: "Romans", chapter: 8, verse: 28)) } else { model.openSermonScroll(sermon) }
        case "h-continue":
            if let offer = model.sermonResumeOffer(ignoringWindow: true) { model.answerResume(offer, go: true) }
        case "h-points":
            guard let sermon = model.currentSermon else { return }
            // Typed as if 4 and 11 minutes in (the notes' clock counts from the sermon's start).
            let a = model.actions
            if let first = try? a.addPage(to: sermon, body: "God works — not all things are good", kind: "point") {
                first.createdAt = sermon.createdAt.addingTimeInterval(252)
            }
            if let second = try? a.addPage(to: sermon, body: "If God is for us, who can be against us? (v. 31)", kind: "point") {
                second.createdAt = sermon.createdAt.addingTimeInterval(700)
            }
            _ = try? a.addPage(to: sermon, body: "? Comfort now, or only in the end?\nPrayer: that I'd trust His purpose this week")
            model.changed()
        case "h-sermonpage":
            #if os(macOS)
            if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"], let sermon = model.currentSermon {
                for tab in SermonTab.allCases {
                    await render(HeardSermonPage(sermon: sermon, tab: tab).environment(model), size: CGSize(width: 420, height: 980),
                                 name: "sermon-page-\(tab.rawValue)", into: URL(fileURLWithPath: dir))
                }
            }
            #endif
        case "h-templates", "h-editor":
            #if os(macOS)
            if let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"] {
                if step == "h-templates" {
                    await render(SermonTemplatesSheet().environment(model), size: CGSize(width: 560, height: 640), name: "templates",
                                 into: URL(fileURLWithPath: dir))
                } else {
                    let t = model.actions.pageTemplate("builtin:points-questions-application")
                    let draft = TemplateDraft(templateID: t?.id, name: t?.name ?? "", paper: t?.paper ?? "lined",
                                              headings: (t?.headings ?? []).joined(separator: "\n"))
                    await render(SermonTemplateEditor(draft: draft).environment(model), size: CGSize(width: 560, height: 440),
                                 name: "template-editor", into: URL(fileURLWithPath: dir))
                }
            }
            #endif
        // w1-launch-sermon: the start line, the passage beside, the end card and Today's offer, on a scratch store.
        //   h-w1-speaker=NAME   a sermon last week by NAME, so the start line suggests it
        //   h-w1-main=REF       the start line's passage typed and Return pressed
        //   h-w1-go=REF         a passage typed in Go to & cite (the passage beside turns to it)
        //   h-w1-skip           the start line's Skip
        //   h-w1-end            the page closed and End sermon: the end card
        //   h-w1-restore        the tab of the sermon with a main passage put in front during the launch's hold
        //   h-w1-yesterday      a sermon held yesterday with a main point in it: Today offers "After …'s sermon"
        case let s where s.hasPrefix("h-w1-speaker="):
            _ = try? model.actions.startSermon(title: "Last week (made up)", speaker: value, heldOn: Day.adding(-7, to: model.today))
            model.changed()
        case let s where s.hasPrefix("h-w1-main="):
            if let uid = model.drawing?.sermonUID, let problem = model.keepStartPassage(uid, typed: value) { model.problem = problem }
        case let s where s.hasPrefix("h-w1-go="):
            _ = model.goWhileWriting(value)
        case "h-w1-skip":
            if let uid = model.drawing?.sermonUID { model.skipStartLine(uid) }
        case "h-w1-end":
            model.drawing = nil
            model.endSermon()
        case "h-w1-restore":
            // A debug copy keeps no tabs (`keepsViewSettings`), so a launch can't restore a sermon's tab: this puts the
            // tab of the sermon with a main passage in front during the launch's hold, as restoreTabs would, and the
            // waiting page, "Opening the page…", and the box after the reading's steps follow by the real path.
            if let sermon = model.actions.sermons().first(where: { $0.mainPassage != nil && $0.deletedAt == nil }) {
                model.openPage(.sermonScroll(sermon.uid))
            }
        case "h-w1-yesterday":
            if let sermon = try? model.actions.startSermon(title: "Held by God (made up)", speaker: "Pastor Ann Lee", heldOn: Day.adding(-1, to: model.today)) {
                _ = try? model.actions.addPage(to: sermon, body: "Grace comes first", kind: "point")
                model.changed()
            }
        default: break
        }
    }

    static let madeUpOutlineWords = """
    Held by God — Romans 8:28–39
    (a made-up outline, for checking the app)

    I. God works all things together for good (v. 28)
    II. The golden chain: foreknown, predestined, called, justified, glorified (vv. 29–30)
    III. If God is for us, who is against us? (vv. 31–34)
    IV. Nothing can separate us from His love (vv. 35–39)

    Questions for small group
    1. What does "all things" include?
    2. Where have you seen this held true?
    """

    /// A made-up one-page PDF outline: a title and four lines, drawn with Core Text.
    static func madeUpOutlinePDF() -> Data? {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        draw(lines: madeUpOutlineWords.components(separatedBy: "\n"), in: context, height: 792, top: 72)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// A made-up picture of an outline (a PNG), as a photo of the bulletin would be.
    static func madeUpOutlinePicture() -> Data? {
        let (w, h) = (900, 1100)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.97, green: 0.95, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        draw(lines: madeUpOutlineWords.components(separatedBy: "\n"), in: context, height: CGFloat(h), top: 80, size: 26)
        guard let image = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    private static func draw(lines: [String], in context: CGContext, height: CGFloat, top: CGFloat, size: CGFloat = 16) {
        var y = height - top
        for (i, line) in lines.enumerated() {
            let font = CTFontCreateWithName((i == 0 ? "Helvetica-Bold" : "Helvetica") as CFString, i == 0 ? size * 1.2 : size, nil)
            let attributed = NSAttributedString(string: line, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                           kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0.1, alpha: 1)])
            context.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            y -= size * (line.isEmpty ? 0.9 : 1.7)
        }
    }

    /// What lane H's screens show, for summary.txt.
    static func hSummary(_ model: AppModel) -> [String] {
        var lines = ["sermon template on this device: \(model.defaultSermonTemplate.name)"]
        if let request = model.drawing { lines.append("drawing box open, page: " + (request.initial.map { "\($0.paper), headings \($0.texts.map(\.text))" } ?? "the device's own")) }
        if let s = model.currentSermon {
            lines.append("outlines of “\(s.displayTitle)”: " + model.actions.outlines(of: s).map { "\($0.name) [\($0.about)]" }.joined(separator: "; "))
            // The redesign's tabs (SermonNotebook.swift) and the main points' times in the sermon.
            let counts = model.actions.sermonTabCounts(s)
            let spans = model.actions.listeningMomentEdges()
            let times = model.actions.items(in: s).filter { $0.kind == "point" }
                .map { ListeningMoments.moment(at: $0.note.createdAt, recording: SermonRecordings.momentRecording(model.actions.recording(of: s)), spans: spans, sermonStart: nil, lastWritten: model.actions.items(in: s).map { $0.note.createdAt }.max()).map(ListeningMoments.time) ?? "-" }
            lines.append("sermon tabs: points \(counts.points) at \(times.joined(separator: ", ")), questions \(counts.questions), prayers \(counts.prayers)"
                         + "; today's \(model.todaysSermon?.uid == s.uid)")
        }
        lines.append("beside the text: \(model.besideOpen ? model.besideColumns.joined(separator: ", ") : "closed")")
        if let offer = model.sermonResumeOffer(ignoringWindow: true) { lines.append("resume card: \(model.resumeTitle(offer)) — \(model.resumeDetail(offer))") }
        if let work = model.workOffers().first { lines.append("work card: \(model.workOfferTitle(work)) — \(work.reference)") }
        return lines
    }
}
#endif

import CoreGraphics
import Foundation

/// Where the iPad's Zoom Window box goes as you write (CanvasTools; the newcomer walkthrough's idea
/// 18). It already moved on along the line by itself (decision 52); what was missing: the strip
/// shows the edge past which writing moves it on, the page shows where Next line will put it, it
/// goes to the next line by itself at the end of a line (as GoodNotes' does), and moving on by
/// itself can be turned off (the strip's button, this device's) for drawing or a diagram.
enum WritingStrip {
    /// Writing that reaches past this much of the box moves it on.
    static let edge = 0.72
    /// Where a line starts, in units from the page's left.
    static let lineStart = 40.0
    /// This device's choice: moving on by itself (on unless turned off).
    static let advanceKey = "zoomWindowAdvance"

    static var advances: Bool { UserDefaults.standard.object(forKey: advanceKey) as? Bool ?? true }

    /// Where the box goes after a stroke reaching `reach` (in units): nil to stay; on along the
    /// line, so the writing ends up just before the edge; and at the line's end, the next line.
    static func after(reach: CGFloat, box: CGRect, page: CGSize, gap: CGFloat = CGFloat(DrawingFormat.lineGap)) -> CGRect? {
        guard box.width > 0, reach > box.minX + box.width * edge else { return nil }
        let end = max(0, page.width - box.width)
        if box.minX >= end - 1 { return nextLine(box, gap: gap) }
        var moved = box
        moved.origin.x = min(end, reach - box.width * (1 - edge))
        return moved
    }

    /// The start of the next line: back to the left, down by the box's height in whole lines.
    static func nextLine(_ box: CGRect, gap: CGFloat = CGFloat(DrawingFormat.lineGap)) -> CGRect {
        var next = box
        next.origin.x = lineStart
        next.origin.y += max(gap, (box.height / gap).rounded() * gap)
        return next
    }
}

import Foundation

/// One-time explanations in the drawing box (the newcomer walkthrough's ideas 11, 15, 17, 26 and
/// 69): what Apple Pencil and fingers do and which pen is which, that the page grows, how the Zoom
/// Window moves on, and that the divider beside the chapter drags. Each shows once on a device
/// (a flag in its preferences; the study isn't touched), goes by itself after a few seconds or with
/// its ×, and never takes a touch meant for the page. Written for a sermon: of the tips that come
/// unasked while writing (`unasked`), at most one shows each time the box opens; the others answer
/// something the person just did (opened the Zoom Window, opened the box beside the chapter).
/// Writing Tips (the box's menu) lists them all, any time.
enum WritingTip: String, CaseIterable, Identifiable {
    case pencil, pageGrows, zoomWindow, divider, penGestures

    var id: String { rawValue }
    /// The preference that says it was shown on this device.
    var key: String { "writingTip." + rawValue }
    /// Comes while writing, unasked.
    var unasked: Bool { self == .pencil || self == .pageGrows }

    var symbol: String {
        switch self {
        case .pencil: "pencil.tip"
        case .pageGrows: "arrow.down.to.line"
        case .zoomWindow: "rectangle.and.text.magnifyingglass"
        case .divider: "arrow.left.and.right"
        case .penGestures: "scribble"
        }
    }

    var title: String {
        switch self {
        case .pencil: "Apple Pencil, fingers and the two pens"
        case .pageGrows: "The page grows"
        case .zoomWindow: "Zoom Window"
        case .divider: "The divider and the Bible"
        case .penGestures: "Scribble out, circle to choose"
        }
    }

    /// What it says. `pencil`: Apple Pencil has touched the page (fingers then scroll).
    func words(pencil: Bool = true) -> String {
        switch self {
        case .pencil:
            (pencil ? "Apple Pencil writes; fingers scroll, and pinch to zoom." : "A finger writes until Apple Pencil touches the page; then only the Pencil writes and fingers scroll.")
                + " The pen keeps an even line however you press. Two fingers double-tapped undo."
        case .pageGrows:
            "Keep writing: the page grows as you reach its foot. Add room (↑ ↓ ← →, at the bottom) gives the page space on any side; it doesn’t move what you see."
        case .zoomWindow:
            "Write large in the strip below: it fills the blue box on the page, which moves on along the line as you write. The bent arrow above the strip starts the next line; drag the box to put it anywhere."
        case .divider:
            "Drag the divider to give the page or the chapter more room; double-tap it to share evenly. In a narrow window, Show Bible slides the chapter over the page."
        case .penGestures:
            "Scribble back and forth over writing with a pen to erase it; Undo brings it back. Draw a loop round some writing, lift, then hold on the loop: the lasso takes what it holds, and letting it go gives you the pen again."
                + Self.swipes
                + " Both gestures can be turned off under Pen Gestures in the paper menu."
        }
    }
}

extension WritingTip {
    /// The iPad's three-finger swipes (the Mac's trackpad keeps its own).
    #if os(iOS)
    static let swipes = " Three fingers swiped left undo, swiped right redo."
    #else
    static let swipes = ""
    #endif
}

/// Whether a tip shows, and remembering that it did.
struct WritingTips {
    let defaults: UserDefaults
    /// Remembers that a tip was shown (not in a debug copy on a scratch store, which shares the real
    /// app's preferences: AppModel.keepsViewSettings).
    let keeps: Bool
    /// Tips show at all (a debug copy on a scratch store shows them only with WOL_TIPS, for screenshots).
    let enabled: Bool

    func seen(_ tip: WritingTip) -> Bool { defaults.bool(forKey: tip.key) }

    /// Not shown on this device yet, and for one that comes unasked, none other unasked has come
    /// since the box opened.
    func shouldShow(_ tip: WritingTip, unaskedShown: Bool) -> Bool {
        enabled && !seen(tip) && !(tip.unasked && unaskedShown)
    }

    func markSeen(_ tip: WritingTip) {
        if keeps { defaults.set(true, forKey: tip.key) }
    }

    @MainActor static var standard: WritingTips {
        #if DEBUG
        let debugCopy = !AppModel.keepsViewSettings
        return WritingTips(defaults: .standard, keeps: !debugCopy,
                           enabled: !debugCopy || ProcessInfo.processInfo.environment["WOL_TIPS"] != nil)
        #else
        return WritingTips(defaults: .standard, keeps: true, enabled: true)
        #endif
    }
}

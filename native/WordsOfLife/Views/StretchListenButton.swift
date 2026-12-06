import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The ▶︎ "12:34" beside a stretch of sermon writing (the scroll, a sermon mark on the Bible): a
/// tap plays the recording from there; on the Mac its right-click says Listen from 12:34 too.
#if os(macOS)
final class StretchListenButton: NSButton {
    private var play: (() -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame); target = self; action = #selector(go); isBordered = false; alignment = .left
        font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); contentTintColor = .secondaryLabelColor
        image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil); imagePosition = .imageLeading
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ seconds: Double, id: String, play: @escaping () -> Void) {
        title = ListeningMoments.time(seconds); self.play = play
        setAccessibilityIdentifier(id); setAccessibilityLabel(ListeningMoments.listenTitle(seconds))
        menu = StretchListenButton.menu(seconds, play: play)
    }
    var fittingWidth: CGFloat { ceil(intrinsicContentSize.width) + 4 }
    static func menu(_ seconds: Double, play: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionMenuItem(WordMenuItem(title: ListeningMoments.listenTitle(seconds), action: play)))
        return menu
    }
    @objc private func go() { play?() }
}
#else
final class StretchListenButton: UIButton {
    private var play: (() -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame); addTarget(self, action: #selector(go), for: .touchUpInside); contentHorizontalAlignment = .left
        titleLabel?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); setTitleColor(.secondaryLabel, for: .normal)
        tintColor = .secondaryLabel
        setImage(UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10)), for: .normal)
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ seconds: Double, id: String, play: @escaping () -> Void) {
        setTitle(" " + ListeningMoments.time(seconds), for: .normal); self.play = play
        accessibilityIdentifier = id; accessibilityLabel = ListeningMoments.listenTitle(seconds)
    }
    var fittingWidth: CGFloat { ceil(intrinsicContentSize.width) + 8 }
    @objc private func go() { play?() }
}
#endif

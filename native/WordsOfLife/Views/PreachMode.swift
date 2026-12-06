import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Preach (lane w1-writing), a mode: entered from Preach in a sermon preparation's head; full screen
// on the iPad and iPhone (a full-screen cover), a large sheet over the window on the Mac. The timer
// and "Point 3 of 7" at the top; Done always top-left, outside the tap zones; Escape leaves too, back
// to the same step of the page, which stays built underneath. Next and back by tapping the right or
// left half, the arrow keys and Space. The screen stays awake while it shows. Preach writes nothing.

/// The one owner of keeping the screen awake: on when Preach shows, off when it goes, the app goes
/// to the background or the view goes away (a source guard holds each `on` to an `off`).
@MainActor final class PreachAwake {
    static let shared = PreachAwake()
    private(set) var isOn = false
    #if os(macOS)
    private var activity: NSObjectProtocol?
    #endif

    func on() {
        guard !isOn else { return }
        isOn = true
        #if os(macOS)
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Preaching")
        #else
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
    }

    func off() {
        guard isOn else { return }
        isOn = false
        #if os(macOS)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        #else
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }
}

/// Presents Preach over the page: a full-screen cover on iOS, a sheet on the Mac.
struct PreachPresenter: ViewModifier {
    @Binding var preaching: SermonPrepPreach.Source?
    let prepUID: String
    let script: ManuscriptSession?

    func body(content: Content) -> some View {
        #if os(macOS)
        content.sheet(item: $preaching) { source in
            PreachMode(prepUID: prepUID, source: source, script: script)
                .frame(minWidth: 900, idealWidth: 1200, minHeight: 640, idealHeight: 820)
        }
        #else
        content.fullScreenCover(item: $preaching) { source in
            PreachMode(prepUID: prepUID, source: source, script: script)
        }
        #endif
    }
}

struct PreachMode: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let prepUID: String
    let source: SermonPrepPreach.Source
    let script: ManuscriptSession?
    @AppStorage("preachTypeSize", store: AppModel.viewDefaults) private var typeSize: Double = 34
    @State private var index = 0
    @State private var started = Date.now
    @State private var screens: [String] = []
    @FocusState private var focused: Bool

    var body: some View {
        let target = model.actions.sermonPrep(prepUID)?.targetMinutes ?? 0
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar(target: target)
                // The tap zones (left half back, right half next) are the screen below the top bar, so
                // Done is never in one. A tap, not an overlay: a long screen still scrolls by finger.
                GeometryReader { geo in
                    ScrollView {
                        Text(screens.isEmpty ? emptyText : SermonPrepPreach.pulpit(screens[index]))
                            .font(.study(CGFloat(typeSize)))
                            .foregroundStyle(.white)
                            .lineSpacing(CGFloat(typeSize) * 0.3)
                            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                            .padding(.horizontal, 40).padding(.vertical, 24)
                            .contentShape(Rectangle())
                            .accessibilityIdentifier("preach.screen")
                    }
                    .onTapGesture(coordinateSpace: .local) { point in move(point.x < geo.size.width / 2 ? -1 : 1) }
                    .accessibilityAction(named: "Next") { move(1) }
                    .accessibilityAction(named: "Back") { move(-1) }
                }
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.space) { move(1); return .handled }
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.escape) { leave(); return .handled }
        .onAppear {
            screens = build()
            started = .now
            focused = true
            PreachAwake.shared.on()
        }
        .onDisappear { PreachAwake.shared.off() }
        .onChange(of: scenePhase) {
            if scenePhase == .active { PreachAwake.shared.on() } else { PreachAwake.shared.off() }
        }
        #if os(iOS)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preach.mode")
    }

    private var emptyText: String {
        source == .outline ? "Write the homiletical outline first: one point per line." : "Write the manuscript first."
    }

    private func build() -> [String] {
        switch source {
        case .outline:
            return SermonPrepPreach.screens(outline: model.actions.sermonPrepTexts(prepUID)[.homiletical]?.text ?? "")
        case .manuscript:
            let text = script?.text ?? model.actions.currentManuscript(SermonPreps.manuscriptUID(prepUID))?.body ?? ""
            return SermonPrepPreach.screens(manuscript: text)
        }
    }

    private func topBar(target: Int) -> some View {
        HStack(spacing: 16) {
            // Bordered like the bar's other buttons: prominent under the bar's white tint drew white on white.
            Button { leave() } label: { Text("Done").font(.system(size: 18, weight: .semibold)) }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("preach.done")
            TimelineView(.periodic(from: started, by: 1)) { context in
                let elapsed = context.date.timeIntervalSince(started)
                let state = SermonPrepPreach.timerState(elapsed: elapsed, targetMinutes: target)
                Text(SermonPrepPreach.clock(elapsed) + (target > 0 ? " of \(target):00" : ""))
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(state == .over ? Color.red : state == .near ? Color.orange : Color.white)
                    .accessibilityIdentifier("preach.timer")
            }
            Spacer()
            Text(SermonPrepPreach.label(index, of: screens.count, source: source))
                .font(.system(size: 18, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                .accessibilityIdentifier("preach.place")
            Button { typeSize = max(18, typeSize - 4) } label: { Image(systemName: "textformat.size.smaller") }
                .accessibilityLabel("Smaller type")
            Button { typeSize = min(80, typeSize + 4) } label: { Image(systemName: "textformat.size.larger") }
                .accessibilityLabel("Larger type")
        }
        .buttonStyle(.bordered)
        .tint(.white)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Color.white.opacity(0.08))
    }

    private func move(_ delta: Int) { index = SermonPrepPreach.step(index, by: delta, count: screens.count) }

    private func leave() {
        PreachAwake.shared.off()
        dismiss()
    }
}


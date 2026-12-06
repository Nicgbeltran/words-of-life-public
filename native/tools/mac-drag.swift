// A real mouse drag (HID events, the pointer moves) onto a debug copy's window, for what posted
// events can't show: in the title bar's height the window server decides between a click and a
// move of the window (lane Tiles, 2026-10-19). Run the copy with WOL_DEMO=…,macwait=<seconds>
// (DebugScene+TabDrag.swift), which writes faces.txt, then:
//   swiftc -O native/tools/mac-drag.swift -o <scratch>/mac-drag
//   <scratch>/mac-drag <faces.txt> <from> <to>
// <from>: tab.<id> (its face's middle) or x,y in screen points; <to>: fx,fy (fractions of the tiles'
// room) or +dx,+dy (points from <from>). It refuses unless both ends are on the copy's own window,
// and puts the pointer back after. It needs the shell's Accessibility access (Claude's has it).
// MAC_DRAG_ESCAPE=1 presses Escape before letting go (a cancelled drag); MAC_DRAG_OUTSIDE=1 lets the
// end lie off every window (a tab dragged out to a window of its own; lane Tab drag).
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count == 4 else { print("mac-drag <faces.txt> <from> <to>"); exit(64) }
var text = ""
for _ in 0..<60 {
    if let t = try? String(contentsOfFile: args[1], encoding: .utf8), t.contains("tiles ") { text = t; break }
    usleep(500_000)
}
guard !text.isEmpty else { print("no faces.txt"); exit(1) }
var rects: [String: CGRect] = [:]
var pid: Int32 = 0
for line in text.split(separator: "\n") {
    let p = line.split(separator: " ")
    if p.first == "pid", p.count == 2 { pid = Int32(p[1]) ?? 0; continue }
    if p.count == 5, let x = Double(p[1]), let y = Double(p[2]), let w = Double(p[3]), let h = Double(p[4]) {
        rects[String(p[0])] = CGRect(x: x, y: y, width: w, height: h)
    }
}
func pair(_ s: String) -> (Double, Double)? {
    let p = s.split(separator: ",").compactMap { Double($0) }
    return p.count == 2 ? (p[0], p[1]) : nil
}
guard let room = rects["tiles"] else { print("no tiles"); exit(1) }
let start: CGPoint
if let face = rects[args[2]] { start = CGPoint(x: face.midX, y: face.midY) }
else if let (x, y) = pair(args[2]) { start = CGPoint(x: x, y: y) }
else { print("no \(args[2]) in faces.txt"); exit(1) }
guard let (a, b) = pair(args[3]) else { print("bad <to>"); exit(64) }
let end = args[3].hasPrefix("+") || args[3].hasPrefix("-")
    ? CGPoint(x: start.x + a, y: start.y + b) : CGPoint(x: room.minX + room.width * a, y: room.minY + room.height * b)
func owner(at point: CGPoint) -> Int32? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
        if let r = w[kCGWindowBounds as String] as? [String: Double],
           CGRect(x: r["X"] ?? 0, y: r["Y"] ?? 0, width: r["Width"] ?? 0, height: r["Height"] ?? 0).contains(point) {
            return w[kCGWindowOwnerPID as String] as? Int32
        }
    }
    return nil
}
// The window may still be coming forward: give it three seconds.
let outside = ProcessInfo.processInfo.environment["MAC_DRAG_OUTSIDE"] == "1"
func endOK() -> Bool { outside ? owner(at: end) == nil : owner(at: end) == pid }
for _ in 0..<12 where !(owner(at: start) == pid && endOK()) { usleep(250_000) }
guard pid != 0, owner(at: start) == pid, endOK() else {
    let mine = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
        .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }.map { "\($0[kCGWindowBounds as String] ?? "") layer \($0[kCGWindowLayer as String] ?? "")" }
    print("refused: the copy's window (pid \(pid)) isn't under both ends (\(String(describing: owner(at: start))), \(String(describing: owner(at: end)))); its windows: \(mine)")
    exit(2)
}
let back = CGEvent(source: nil)?.location ?? start
func post(_ type: CGEventType, _ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
}
post(.mouseMoved, start); usleep(200_000)
post(.leftMouseDown, start); usleep(120_000)
// MAC_DRAG_STEPS and MAC_DRAG_MS (30 of 16 ms by default): a slower drag, as a hand moves.
let steps = Int(ProcessInfo.processInfo.environment["MAC_DRAG_STEPS"] ?? "") ?? 30
let pause = UInt32(ProcessInfo.processInfo.environment["MAC_DRAG_MS"] ?? "") ?? 16
for i in 1...max(1, steps) {
    let t = Double(i) / Double(max(1, steps))
    post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
    usleep(pause * 1000)
}
usleep(200_000)
if ProcessInfo.processInfo.environment["MAC_DRAG_ESCAPE"] == "1" {
    // Escape while the button is still down: the drag session ends, cancelled.
    CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap); usleep(50_000)
    CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap); usleep(200_000)
}
post(.leftMouseUp, end); usleep(100_000)
post(.mouseMoved, back)
print("dragged from \(start) to \(end)")

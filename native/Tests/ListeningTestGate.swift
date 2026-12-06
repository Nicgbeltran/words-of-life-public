/// A deterministic suspension point: tests release it after retiring the original study.
actor ListeningTestGate {
    private var opened = false
    private var waiting: CheckedContinuation<Void, Never>?
    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func release() { opened = true; waiting?.resume(); waiting = nil }
}

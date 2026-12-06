import XCTest

/// Ask my notes with the real model on this device and made-up sources: how its answers read, and
/// whether it says the notes don't answer a question they don't. Opt-in (it takes a minute and its
/// wording varies): TEST_RUNNER_WOL_ASK_PROBE=1, and TEST_RUNNER_WOL_ASK_MODEL=llama for llama.cpp's
/// chat model instead of Apple's. It prints each answer; the checks are the ones any answer must pass.
@MainActor
final class AskMyNotesProbeTests: XCTestCase {
    static let sources: [AskHit] = [
        .init(target: .note("s1"), kind: "Note", heading: "Rest for the weary", detail: "12 Oct 2026",
              text: "Anxiety grows when I carry tomorrow today. Rest isn’t doing nothing: it’s trusting God with the outcome and doing today’s work."),
        .init(target: .note("p46"), kind: "Note", heading: "Philippians 4:6", detail: "13 Oct 2026",
              text: "When I’m anxious, turn the worry into a request and give thanks while asking. Peace follows the praying; it doesn’t wait for the problem to go."),
        .init(target: .note("s2"), kind: "Note", heading: "Rest for the weary", detail: "12 Oct 2026",
              text: "Three habits for rest this week: pray before opening email, keep Sunday afternoon free, and name one worry to God each night before sleep."),
        .init(target: .prayer("sam", noteUID: nil), kind: "Prayer", heading: "Sam’s new job", detail: "praying since 10 Oct 2026",
              text: "Sam’s new job\nThat Sam would rest in God’s timing and not be anxious about the interview on Friday."),
        .init(target: .note("g1"), kind: "Note", heading: "Genesis 1:1", detail: "2 Oct 2026",
              text: "Creation shows order and goodness before anything goes wrong."),
    ]

    func testTheModelAnswersFromTheSourcesAndSaysWhenItCant() async throws {
        guard ProcessInfo.processInfo.environment["WOL_ASK_PROBE"] == "1" else { throw XCTSkip("opt-in: TEST_RUNNER_WOL_ASK_PROBE=1") }
        let choice: LocalModels.Choice = ProcessInfo.processInfo.environment["WOL_ASK_MODEL"] == "llama" ? .llama : .apple
        let model = LocalModels.model(for: choice)
        guard model.availability.isAvailable else { throw XCTSkip("\(model.name): \(model.availability.reason ?? "")") }
        let anxious = Array(Self.sources.prefix(4))
        let cases: [(question: String, hits: [AskHit], answerable: Bool)] = [
            ("What have I written about anxiety and rest?", anxious, true),
            ("How should I handle worry, according to my notes?", anxious, true),
            ("Who am I praying for about a job?", anxious, true),
            ("What did I write about baptism?", [Self.sources[4]], false),
            ("What does my study say about the Lord's Supper?", Array(Self.sources.suffix(2)), false),
        ]
        var report = "Ask my notes probe, \(model.name)\n"
        for item in cases {
            let started = Date()
            let answer: AskAnswer
            do { answer = try await AskMyNotes(model: model, search: FakeAskSearch(hits: ["*": item.hits])).ask(item.question) } catch {
                report += "\n• \(item.question)\n  failed in \(String(format: "%.1f", Date().timeIntervalSince(started))) s: \(error)\n"
                XCTFail("“\(item.question)”: \(error)")
                continue
            }
            report += "\n• \(item.question)\n  \(answer.outcome) in \(String(format: "%.1f", Date().timeIntervalSince(started))) s: \(answer.text)\n  cites \(answer.cited.map(\.number))\n"
            // Whatever it says, every citation is a source it was given.
            XCTAssertTrue(answer.cited.allSatisfy { c in answer.consulted.contains { $0.number == c.number } })
            if !item.answerable {
                XCTAssertNotEqual(answer.outcome, .answered, "“\(item.question)” isn't in these notes: \(answer.text)")
            }
        }
        print(report)
        if let dir = ProcessInfo.processInfo.environment["WOL_ASK_PROBE_OUT"] {
            try report.write(to: URL(fileURLWithPath: dir).appending(path: "ask-probe-\(choice.rawValue).txt"), atomically: true, encoding: .utf8)
        }
    }
}

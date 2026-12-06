import Foundation

#if DEBUG
/// Group lessons (lane w1-lesson) for screenshots, on a scratch study only (`WOL_STORE_DIR`):
///   lesson-demo     a made-up group lesson on the passage shown (the selected verses, else up to
///                   the first eight verses), with questions of each kind, opened
///   lessons         open Group lessons
///   lesson-handout  open the newest lesson's Handout (lesson-handout=leader: the Leader's copy)
///   lesson-pdfs     write the newest lesson's Handout and Leader's copy into WOL_SNAPSHOT's folder
@MainActor
extension DebugScene {
    static func lessonStep(_ step: String, _ model: AppModel) async -> Bool {
        switch step {
        case "lessons":
            model.openLessons(); return true
        case "lesson-demo":
            // A fresh scratch study imports NASB95 first (the gate's hooks runs): wait for the chapter.
            for _ in 0..<60 where model.lessonPassageHere == nil { try? await Task.sleep(for: .milliseconds(250)) }
            guard Store.isScratch, var passage = model.lessonPassageHere else { return true }
            if passage.isWholeChapter || passage.end - passage.start > 7 { passage.end = min(passage.end == 0 ? passage.start + 7 : passage.end, passage.start + 7) }
            let verses = passage.verses(in: model.library).map { ($0.chapter, $0.verse) }
            func verse(_ i: Int) -> (chapter: Int, verse: Int)? { verses.isEmpty ? nil : verses[min(i, verses.count - 1)] }
            let actions = model.actions
            _ = model.save {
                let lesson = try actions.makeLesson(passage: passage, title: "Demo lesson", point: "A made-up main point for the screenshot.",
                                                    library: model.library)
                let rows: [(LessonKind, String, Int, Bool, String)] = [
                    (.observation, "Who speaks first in these verses?", 0, false, "Let them look before anyone answers."),
                    (.observation, "Which words repeat?", 1, false, ""),
                    (.observation, "What is asked, and what is answered?", 2, false, ""),
                    (.interpretation, "Why does the answer surprise the one who asked?", 2, false, "A made-up leader's note."),
                    (.interpretation, "What does the picture in this verse mean?", 3, true, ""),
                    (.application, "Where do we need this answer this week?", 4, false, ""),
                ]
                for row in rows {
                    try actions.addLessonQuestion(to: lesson, kind: row.0, text: row.1, verse: verse(row.2), tell: row.3, leader: row.4)
                }
                LessonRoutes.shared.handout = nil
                model.openLesson(lesson.uid)
            }
            return true
        case "lesson-pdfs":
            // The newest lesson's Handout and Leader's copy as files in WOL_SNAPSHOT's folder.
            guard let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"], let lesson = model.actions.lessons().first else { return true }
            let content = model.actions.lessonHandoutContent(lesson, library: model.library)
            for (name, leader) in [("lesson-handout.pdf", false), ("lesson-leader.pdf", true)] {
                if let made = try? await Task.detached { try LessonHandout.pdf(content, leader: leader) }.value {
                    try? made.data.write(to: URL(fileURLWithPath: dir).appending(path: name))
                }
            }
            return true
        case "lesson-handout", "lesson-handout=leader":
            guard let lesson = model.actions.lessons().first else { return true }
            AppModel.viewDefaults.set(step.hasSuffix("=leader"), forKey: "lessonHandoutLeader")
            model.openLesson(lesson.uid)
            try? await Task.sleep(for: .milliseconds(400))
            LessonRoutes.shared.handout = lesson.uid
            return true
        default:
            return false
        }
    }
}
#endif

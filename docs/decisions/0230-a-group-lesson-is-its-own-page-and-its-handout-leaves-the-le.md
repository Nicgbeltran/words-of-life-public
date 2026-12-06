# 230. A group lesson is its own page, and its handout leaves the leader's notes out (2026-11-28)

Status: In force. Area: Notes, ink and writing. Amends nothing.
Lane w1-lesson (docs/lanes/w1-lesson.md). Wave 1 of the newcomer audit (docs/newcomer-audit-2026-11.md), built as eleven lanes at once and merged on branch claude/w1-wave (.local/w1/CROSS-LANE.md settled the overlaps).
Tests: LessonTests, LessonSeedTests, LessonHandoutTests, LessonArchiveTests, ClaudeOpsLessonsTests, ModelTests (GroupLessonSchemaTests), LessonUITests; `test_lessons.py`.

Answers the newcomer audit's § 5.9.

A group lesson (`Lesson`, `LessonQuestion`, `LessonWriting`; uid links, never relationships, every attribute defaulted; words are immutable versions, as clipping comments are, and "Two versions: keep this one" settles a sync's two heads with a new version) holds one passage and one main point, and questions in three kinds: observation, interpretation and application, with a hint at about two observation questions per application one that never blocks. Each question may be tied to a verse (tap a verse with the question focused, or the verse chip), is Let them find or Tell them, and has a leader's note. A group lesson's questions are not Questions: they never appear in Questions or Pray for and are never answered.

It opens from Study › Group Lessons… (the Mac menu and an iPad keyboard), Study tools › Group lessons… (the iPad's and iPhone's way in), the sidebar's Group lessons row (Write group) and the front door's Prepare a sermon or lesson. "Start from a sermon I heard…" seeds the passage, the main point and the typed open questions from one of his last eight sermons, without changing it; its questions stay open there.

The Handout is one US Letter page when it can be (writing room shrinks, then type to 10 pt, then it runs on and says so), without leader's notes, Tell/Find marks or, by default, the main point; the Leader's copy has them all. PDF, Save and Print on the Mac, iPad and iPhone, built with CoreText from a snapshot off the main actor.

The guided study `builtin:group-lesson` is how to study the passage; its hook opens or makes a Group lesson on the run's passage, never a second handout. Study document, Prepare for Sunday and the vault's Lesson kind stay as they are. Nothing is deleted for good; Claude's ops are `lesson` and `lessonQuestion`, and the read is `lessons`.

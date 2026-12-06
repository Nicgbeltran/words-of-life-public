# 228. Manuscripts and sermon preparation: long writing with footnotes, a preacher's page, and Preach (2026-11-28)

Status: In force. Area: Notes, ink and writing. Amends nothing.
Lane w1-writing (docs/lanes/w1-writing.md). Wave 1 of the newcomer audit (docs/newcomer-audit-2026-11.md), built as eleven lanes at once and merged on branch claude/w1-wave (.local/w1/CROSS-LANE.md settled the overlaps).
Tests: ManuscriptTests, ManuscriptExportTests, SermonPrepTests, ClaudeOpsWritingTests; `test_writing.py`.

Answers the newcomer audit's § 5.8 (sermon preparation and preaching) and § 5.10 (the writer's long writing).

- A manuscript is his long typed writing in a tab of its own (Markdown headings, outline, block quotes), each save an immutable revision from the revision it was typed on, two devices' versions kept as heads to choose between (as notes, decision 6). Named "manuscript" because a draft is a Draft from Claude.
- Words put in from a clipping, a verse, a commentary or book quote, a note, Gathered or the research tray keep their source as a footnote stored with the words in the same revision; markers are numbered in reading order on every Add and on export. `ManuscriptFootnotes` is the one footnote owner and `ManuscriptExport` the one long-writing export (Markdown, Word .docx written in the app, Print or Save as PDF); other lanes use them.
- A sermon preparation is a preacher's page for one text: Text, Exegesis notes, Big idea (Subject and Complement), Fallen-condition focus, Exegetical outline, Homiletical outline, Illustrations, Manuscript, Cut, each typed step its own revision chain; its Manuscript step is a manuscript linked to it (one editor). Gathered shows what he already has on the passage (NASB95 only) with Add to Manuscript. Write by Hand makes an ordinary note on the whole passage.
- Preach is a mode: outline or manuscript full screen with a timer, the screen kept awake; writes nothing.
- Prepare for Sunday stays the listener's page. The guided study builtin:sermon-prep stores no answers; its steps open this page (`StudyRoleHooks`, registered at the merge). The Study document stays the notes list's export.
- Ways in: the Study menu (Prepare a Sermon…, Sermon Preparations, New Manuscript, Manuscripts), Study tools › Prepare a sermon…, the sidebar's Sermon preparation and Manuscripts rows (Write group, `SidebarPlan`), and the front door's Prepare a sermon or lesson.
- Claude's ops `manuscript` and `sermonPrep` edit only from the current head and never delete; `wol manuscripts`, `wol preps`, MCP `manuscripts`, `sermon_preps` read them. Archive sections `manuscripts` and `sermon_prep`; four CloudKit-safe models.

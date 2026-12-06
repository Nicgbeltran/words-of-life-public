# 155. My words: Greek and Hebrew words he keeps, with review in Memory if he wants it (2026-10-29)

Status: In force. Area: Memory. Lane: docs/lanes/my-words.md (pitched by the data worker, approved
by the author 2026-10-29 with every pick, DECISIONS.md entry 8; built by the daily worker). Takes up
decision 124's "My words (words studied, seen-before marks, review in Memory)". Tests: MyWordsTests,
StudyExportTests, MyWordsUITests (iPad and iPhone), tests/test_my_words.py.

The author, 2026-10-29: "your picks on all the wave 2 questions" — the name "My words", review off for
each word until he turns it on, the list as a sidebar row after Memory.

- **Keep in My words** is in the word study's own head (every form it takes: the popup, the sheet,
  a tab), with the verse he kept it from; once kept it reads **In My words**, whose menu has
  **Remove from My words**. Only this keeps a word: opening a study never does. The word card shows a
  ★ ("In My words") beside a kept word; it means kept, never seen or known.
- **My words**, a sidebar row after Memory with no count, opens as a tab on the Mac and iPad and a
  sheet on the iPhone: each word, its plain meaning read live from the reference data (never copied
  into the study), where he kept it and when; a word opens its study at that verse. Removed words fold
  under Removed with **Restore**.
- **Review in Memory**, off per word until he turns it on: due words come after due verses in Practise
  due, in the same count (Memory's badge, Today's waiting number), with Show and Again / Hard / Good /
  Easy on the verses' SM-2 rule; the Memory page lists them with Retire and Restore. No Review all,
  no scores.
- **One model, `StudiedWord`** (uid `word/<strong>`, CloudKit-safe: every attribute defaulted or
  optional, no `.unique`, no relationships). Two devices' copies of one word read as one: review state
  from the newest grade, removal and the switch from the newest change, the place from the earliest
  copy; every write goes to every copy. Only ids, the public lemma and his choices are stored.
- **The archive** has `studied_words`, one merged row per word; the import takes each group of fields
  that is newer, never "already here, skip"; the web app's restore leaves it alone. `wol my-words` and
  the MCP `my_words` tool read it. Claude's ops `keepWord`, `removeWord`, `restoreWord`, `reviewWord`
  (and `open` › `mywords`); no grading op. Nothing is deleted for good.

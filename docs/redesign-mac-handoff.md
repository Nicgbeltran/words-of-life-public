# Finishing the redesign on the Mac (decision 80): the handoff

For the session that builds the redesign on the author's Mac (Codex, gpt-6.1-sol, xhigh). Written
2026-10-09 by the cloud session that wrote it.

## Where it stands

The author chose "The Annotated Study" on the redesign board (docs/redesign.md has the spec, his
notes and what each lane built). It was written in a Linux cloud container, on the branch
`claude/charming-knuth-7jm09i`, in six lanes merged into that branch. **None of the Swift has been
compiled**: Linux has no Xcode, SwiftUI, SwiftData, AppKit or UIKit. Every file passes
`swiftc -parse` (syntax only; `native/tools/parse-check.sh`), the Python suite passes (but for
`test_launch`, which needs `lsof`, and `test_sword`'s hymn text, both failing before the
redesign), and some pure logic was compiled and run on Linux against stand-ins. Expect compile
errors, wrong API guesses and layouts that need tuning by eye. Your job is to make it build, pass,
look like the board, and install, without losing anything the app does.

Before starting, check that `docs/redesign.md` on `origin/claude/charming-knuth-7jm09i` has the
sections "## Lane 2: what was built" (the reader page) and "## Lane 3: what was built" (the study
column). If it doesn't, the cloud session is still merging them: start on the build anyway and
`git pull --no-rebase origin claude/charming-knuth-7jm09i` again before step 4.

## Keep going until it's done

This is long work (many builds, test runs and renders). Don't stop at "it builds" or at the first
green test run, and don't hand back with steps left unless you're blocked on the author (step 5).
Keep a progress file, `.local/redesign-progress.md` in the worktree (ignored by Git): the
checklist below, ticked as you go, with what you changed and what's left. If the session ends or
runs out of room, a new one reads this handoff and that file and carries on from the first
unticked line. Don't stop to ask him anything: his answers are in step 5.

**Done means every box is ticked:**

- [ ] Worktree, llama.xcframework, board pictures, preferences exported (step 0)
- [ ] The Mac app builds, no new warnings
- [ ] The iPad app builds (iPad Air 13-inch simulator)
- [ ] The unit-test target builds and every unit test passes
- [ ] `tests/fixtures/native-export.json` and `tests.test_native_export` agree
- [ ] `npm test` passes (or each failure explained as not the redesign's)
- [ ] The UI tests named in step 2 pass on the iPad simulator (and the Mac's, if any)
- [ ] Mac reader rendered light and dark, compared with the board, fixed: page card, strip, thread (and its switch), glosses, selection bar, sidebar
- [ ] Study column rendered and fixed: Your writing, Commentary (Barnes in full), Words (word study inside), Cross refs, Context
- [ ] Today rendered wide and narrow, light and dark, and fixed
- [ ] Word study rendered (sheet and Words tab), light and dark, and fixed
- [ ] Sermon page rendered on the Mac and the iPad, light and dark, and fixed (header, tabs, notebook, dock)
- [ ] iPad simulator: reader landscape and portrait, Today, word study, sermon page
- [ ] the author's four notes each checked working (step 4)
- [ ] the author's answers (step 5) built: white paper, no sermon clock, his review buttons
- [ ] Decision 80, BACKLOG.md, docs/redesign.md updated (step 6)
- [ ] Released as 0.64.0, committed and pushed to `claude/charming-knuth-7jm09i`
- [ ] Installed in `~/Applications` with `native/tools/run-mac.sh` from a clean worktree, and opened once
- [ ] On the author's iPad too, if it's connected and trusted (`xcrun devicectl list devices`): the iOS app built for it and installed (`xcrun devicectl device install app`), opened once; if it isn't reachable, say so in the last message so he can plug it in and run the loop again
- [ ] The web service restarted if `server/` changes need it
- [ ] Preferences put back; scratch worktrees removed
- [ ] Merged into `main` and pushed (step 5), installed from `main`
- [ ] the author told what changed, what to try first, and what's left (the round's last message)

## 0. Set up safely (AGENTS.md)

- Work in a clean worktree of the branch, never in a checkout other sessions are editing:
  ```
  git fetch origin claude/charming-knuth-7jm09i
  git worktree add ../wol-redesign -B claude/charming-knuth-7jm09i origin/claude/charming-knuth-7jm09i
  cp -R native/Packages/Llama/llama.xcframework ../wol-redesign/native/Packages/Llama/
  ```
- The board's pictures: the author has `redesign-board.zip`; unzip it so they're at
  `../wol-redesign/.local/redesign-board/` (`.local/` is ignored; keep them out of Git). The chosen
  design is `shots/annotated/{reader,today,word,sermon}-{light,dark}.jpg`; `picks.json` has his
  notes; `index.html` opens the board.
- Before any debug run: `defaults export com.example.WordsOfLife ~/wol-prefs-before-redesign.plist`.
  Afterwards put back the keys it changed and `defaults delete` the ones it added (`defaults
  import` merges and leaves added keys).
- Debug runs use a scratch store (`WOL_STORE_DIR` under `.local/qa/`), never the real study, and
  never create QA notes in it.

## 1. Build

`cd native && xcodegen generate`, then build the Mac app, the iPad app (an iPad Air 13-inch
simulator) and the unit-test target. Fix every error and warning the redesign introduced. Start
with each lane's "check these first" list in docs/redesign.md › "Lane N: what was built": those are
the APIs each lane wasn't sure of. Fix toward the design: never delete a feature or a view to make
it compile; if a lane's approach can't work, build the nearest thing that does and note it.

Known cross-lane seams to check early:
- `SermonPrayers(sermonUID:)` and `NoteQuestionsAndPrayers(note:)` (lane 5, QuestionViews.swift)
  are called by lanes 6 and 5.
- `ReferencePage(item:at:close:)` and `.referenceDestinations(close:)` (lane 4) are hosted in the
  study column's Words tab (lane 3).
- The unit-test target compiles some view files directly (native/project.yml); `Views/Theme.swift`
  was added to it. Any other view type those files now use must be added too.

## 2. Tests

- `xcodebuild test -project WordsOfLife.xcodeproj -scheme WordsOfLifeTests -destination 'platform=macOS,arch=arm64'`:
  all pass, the new ones too (Questions, ClaudeOps' prayers, SermonNotebook, TodayHeading,
  WordConcordance, ReferenceData, ChapterMap/MarginGlosses if lane 2 added them).
- `tests/fixtures/native-export.json` was edited by hand in lane 5 (prayers' `purpose`); the native
  suite rewrites it. After the run, its diff must be only what you expect, and
  `python3 -m unittest tests.test_native_export` must pass.
- `npm test` (Python, then Node). On the Mac `test_launch` should pass; look at `test_sword`'s
  hymn failure ("sweet ac cord") and fix it if it fails here too.
- The UI tests of every file the branch changed (`git diff --stat b929774 -- native/UITests`) and
  those the lane notes name (SermonPage, SermonCapture, SermonExtras, Questions, StudyAids,
  WordStudy, FirstUse, the reader keys); the whole UI suite if time allows. Mind AGENTS.md's iPad
  simulator notes (uninstall and reinstall before `WOL_DEMO=note`/`drawing` runs, the NASB95 folder
  in `Documents/Import`).

## 3. See it, and make it look like the board

Render each screen in light and dark and compare it, side by side, with the board's picture; fix
layout, hierarchy, spacing, type and colour until it reads the same. Colours and type change in
`Views/Theme.swift` (and `ReadingPalette`), not in views. Use the off-screen window render so
nothing comes forward on the author's screen: `WOL_SNAPSHOT=<dir> WOL_MAC_WINDOW=1440x900` with
`WOL_APPEARANCE=white` and `dark`, plus the steps and settings in the lane notes.

- **Mac reader**, Romans 8 with 8:28 selected: the page as a card, the chapter strip on top and the
  thread down the side (both, and the switch when the window narrows), the glosses beside the
  verses, the selection bar, the sidebar, and the study column (Your writing, the four research
  tabs, Barnes in full).
- **Today**, wide and narrow.
- **The word study** for G4267 opened from Romans 8:29, in the sheet and in the Words tab.
- **The sermon page** on the Mac and the iPad: header, Text/Points/Questions/Prayer, the
  notebook, the dock.
- **iPad** (simulator): the reader in landscape and portrait, Today, the word study, a sermon page
  with a question and a prayer marked by hand.

## 4. The author's four notes: check each one works

1. **Barnes in full**: the study column reads a commentary in full under a serif heading of the
   verse, with Compare and the steps to the verse before and after.
2. **The chapter on top or down the side**: he can choose the thread in place of the strip when the
   page has room; it falls back to the strip when it doesn't and comes back when it does; kept per
   device.
3. **Questions and prayers on any note**: every opened note lists its questions and prayers under
   its words, typed and by hand.
4. **Marked by hand**: in a note's drawing box, lasso handwriting, then Question or Prayer: its
   words are read from the ink and it shows in the note's list, the sermon's tabs and Today.
   Mark as Question / Mark as Prayer work on a typed line.

## 5. The author's answers (2026-10-09): build these, don't ask again

- **Drawing paper: white everywhere, as before the redesign.** Undo lane 6's cream paper and red
  margin line for every drawing, sermon pages included (`Model/DrawingFormat.swift`'s paper colours,
  `nativeMargin`/`marginX`, `DrawingPicture.swift`, `iOS/PencilCanvas.swift`, and its tests): the
  paper looks as it did at b929774, light and dark/Dim. The sermon page keeps its new header, tabs
  and dock.
- **No sermon clock.** The app doesn't record audio, so hide lane 6's time capsule in the sermon
  header and the times beside points (`SermonClock`, `SermonNotebook.swift`); keep the rest of the
  header (title, passage chip, saved state, End sermon).
- **Daily review keeps his buttons** (Keep, Sooner, Much later, Not again), restyled.
- **Greek stays in Palatino** (no font bundled).
- **Merge into `main` when everything is done**: every box ticked, the app installed from the
  branch and working. Merge with a merge commit (no rebase, no force-push), push `main`, and
  install once more from `main` if the merge brought anything new.

Anything else that truly needs him: write it under "Blocked on the author" at the top of
`.local/redesign-progress.md`, carry on with everything that doesn't depend on it, and finish the
round.

## 6. Write it down, release, install

- docs/native-plan.md decision 80 (draft it from docs/redesign.md if the cloud session hasn't):
  what was built, what the Mac found and fixed, what was checked where (Mac, iPad simulator,
  tests), what wasn't. BACKLOG.md: each lane's "Not done", and anything you leave. docs/redesign.md
  › "Left for a Mac": what's done.
- Release as the repo does (see `git show --stat b929774`, "Release 0.63.0"): 0.64.0.
- Lane 5 changed `server/` (`wol prayers`, the MCP `prayers` tool, the archive's `question_study`).
  If the web service on 127.0.0.1:4317 uses what changed, release it as AGENTS.md says (back up the
  store, then `python3 scripts/launch.py --restart`).
- Commit to `claude/charming-knuth-7jm09i` (`git pull --no-rebase` first: the cloud session may
  push too; never force-push), push, then install the Mac app from a clean worktree of that commit
  with `native/tools/run-mac.sh` (AGENTS.md's steps). Put the preferences back (step 0).
- Tell the author what changed, what he should try first, and what's left.

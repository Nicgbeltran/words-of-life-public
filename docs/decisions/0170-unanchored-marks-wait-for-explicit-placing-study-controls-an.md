# 170. Unanchored marks wait for explicit placing; study controls and citation times (2026-10-30)

Status: In force. Shipped in 0.124.0 (157), landed 2026-11-01 in 0c6de3ab (was "Built; branch-review fixes awaiting verification and commit"). Area: Notes, ink and writing.
Lane: [ni-parked](../lanes/ni-parked.md). Amends 148, 156 and N2's deferred unanchored-marks work.
Number retained from Claude's committed lane through the origin/main merge in d6dff0fe.

- Only Now on NASB95's own page classifies NASB95 highlights and ink groups. Equal hash is anchored;
  after a hash change, the quote and both contexts must agree at valid stored UTF-16 boundaries.
  A boundary splitting a surrogate pair is unanchored, never an error on a read. Legacy ink
  with empty contexts cannot be checked. Unanchored marks stay as saved, hidden and listed. No display
  writes or automatic placing. The same classifier protects erasing, selection/restyling and Add to note.
- The chapter-end list opens beside the chapter on Mac/iPad, in an interactive half-height sheet on
  iPhone. Where tiles are compact or folded, the list comes forward; the Bible keeps activation only
  when both pages are visible beside each other. Quote, kind and date; existing restorable Remove for all;
  Place on Selected Words for unlinked
  highlights only (one new version, existing Undo); linked highlights say Linked to a note and Open Note.
  Both note/mark association directions count. Ink has no Place action. Claude has placeMark; CLI/MCP
  reads use the same rule. The native mark/ink archive format and plain archive restore validation
  are unchanged. The disposable CLI SQL copy excludes foreign-text highlights and retains their
  original rows, filing and note links separately; reads classify them against this device's library.
  Library/WAL changes invalidate the copy. Ops submit directly to the app without a read-copy
  dependency, so a stale highlight cannot block its own listing or explicit placing. A drawn,
  changed-hash/context-agreeing highlight is restyled as its existing identity, keeping its anchor.
- Topic Guide results prune invisible ticks, follow the query's suggested title until it is edited,
  ignore cancelled results, and keep ticks after Save. Clearing a query resets results, ticks and loading;
  each request has its own identity so a late completion cannot end a newer search, even for the same words.
  Workflow finger labels have a 44-point minimum
  and grow with wrapped words; no fixed vertical size inside the measured workflow row. Both sizing
  tests pass in Claude's 2,448-test Mac run. Claude then reproduced the narrow-portrait missing-editor
  UI failure twice on origin/main too: it predates this lane and is outside its scope. Neither the
  label constraint nor the presenter move is claimed as its repair. The iPhone-only unanchored sheet
  presenter lives in PhoneRoot, checked by a source guard; the iPad/Mac route remains a tile.
  Moving a note to Trash offers Undo through the existing message line for six seconds; only its button
  takes taps, and the line is hidden while the drawing box is open. Undo restores the captured note uid.
- The floating Object Menu uses measured bounds and actual badge hit frames to choose a clear position
  above or below the selection. With no safe full rectangle it yields to the drawing toolbar.
- SermonPassage.citedAt is optional and CloudKit-safe, set on first citation and each repeat, archived as
  cited_at. It is never inferred from createdAt; old rows say nothing. On the sermon day show cited HH:mm,
  otherwise the date. The Claude cite op refreshes the same row too.
- **W1-18: closed as NOT REPRODUCED.** Claude checked real ink on the iPad Air 13-inch (M4), iOS 26.5
  simulator, Release with DEBUG hooks: a long finger stroke turned landscape → portrait; a long stroke
  far right then turned; the Bible tile narrowed to about 440 points; and a live Pen stroke across
  the divider into Notes. Every stroke clipped cleanly at the tile edge (`TilesView`'s SwiftUI clip).
  Drawing/clipping is unchanged. The non-rendering `ink-arrow` debug seed, its hook and its source
  test were removed; it is not evidence for either the closure or a general addInk drawing defect.

Tests: UnanchoredMarksTests, ParkedWorkflowTests, ObjectMenuPlacementTests, SermonRecordTests,
ClaudeOpsTests, ModelTests' native export fixture; test_unanchored_marks.py, test_native_export.py,
test_ni_parked_source.py. TopicGuideQueryUITests drives the actual query/save UI with scratch-only synthetic notes.
Existing StudyWorkflowUITests cover narrow Type and expand targets.
ParkedWorkflowTests also measure minimum targets under short offers and growth of wrapped labels;
TopicGuideQueryUITests waits for each tapped query/title field's keyboard focus before typing.
See ../verification/ni-parked-build.md for actual validation, limitations and W1-18's source analysis.

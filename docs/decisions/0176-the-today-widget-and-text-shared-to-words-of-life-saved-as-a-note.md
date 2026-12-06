# 176. The Today widget, and text shared to Words of Life saved as a note (2026-11-01)

Status: In force. Area: Outside the app. Lane: docs/lanes/system-extensions.md (items W1-56 and W1-55 of the
next-wave list; the half of D14 that decision 157 left until signing worked; the task tracker
wol-1029-widget-share-after-signing). Amends 157. Number taken on the branch; the merger renumbers it as
needed.

The author, 2026-10-31 (DECISIONS.md entry 16): "build the widget and share extension". Reviewed before code
by Claude's ux-integrator and data-safety-reviewer (both go with changes, all taken). Built on Claude
while Codex was at its limit. No model or archive change.

- **Signing.** The iPhone and iPad app embeds the widgets and the share extension, the Mac app the share
  extension and a Mac widget extension; both apps join `group.com.example.WordsOfLife.system`.
  Signed Mac and iOS builds make their profiles from the shell once Xcode has his account.
- **The Today widget** ("Today", small and medium, on the iPhone, iPad and Mac): today's first unread plan
  reading ("Romans 8", then the plan's name), else the chapter read last ("Where you left off"). The whole
  widget opens `wordsoflife://today`; the medium one adds Listen (`wordsoflife://listen/<chapter>`).
  Passage and plan names only, so it isn't behind Privacy Destinations' widget-preview switch (which
  covers Prayer's private preview). The app writes the snapshot (`TodayWidgetSnapshot`) when it comes
  forward, each minute while it runs (only when it changed: a reading marked read, a chapter turned,
  midnight) and when it goes to the background; the widget only reads it, and one not dated today shows "Open Words of Life". The Mac's widget
  extension holds Today only (Prayer's need ActivityKit).
- **Share › Words of Life.** One share target (it replaces "Review in Words of Life") asks **Note** or
  **Prayer Request**, and nothing is written until he picks. Prayer Request is the draft to review, as
  before. Note hands the words (and the page's link) to the app.
- **A shared note is saved when the app next comes forward (amends 157).** Decision 157's doorways end in
  the editor with nothing saved before Save; this one saves first, as a note with No Passage Yet
  (decision 165) through `StudyActions.newNote`, because the text must reach the study, never wait in a
  side file. The newest opens in the editor only when nothing is open (no editor, no drawing box);
  otherwise a message ("2 notes saved from Share · No passage yet"). A shared note never becomes the note
  written into. The author can turn it back to Prayer's way (the editor prefilled, kept until Save).
- **Safe hand-off.** The note's uid is the hand-off's id (lowercased); its file goes only after the save,
  and a file read again finds the same note done (even in Trash, which is never recreated or restored).
  Another note under the id keeps the file; one bad file is set aside without holding the others; what can
  never be saved moves to `NoteCapture/Refused/`, never deleted, and the extension refuses it first.
  Problems are said once per launch. On the Mac, coming back to the app (its windows stay active when he
  switches apps) is what takes shared notes. A study that fell back to memory takes none; the files wait. Debug and test runs read their scratch store's own `NoteCapture/`,
  never the real group container, and never write the widget's snapshot.
- **Known limit.** The app's own Share… (SwiftUI's ShareLink) still lists its share target; choosing Note
  from inside the app makes the same note. Way 70b in docs/objects.md; counted as `note.way.70b`.

Tests: SystemExtensionsTests; `test_native_source.py`'s SystemExtensionsSourceTests (the extensions link no
study models, the widget writes nothing, only the real app reads the real container).

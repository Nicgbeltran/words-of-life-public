# 157. Doorways from outside the app: Today, a note and a chapter read aloud by link, Shortcuts and Siri; Close stops the audio, and a sleep timer (2026-10-29)

Status: In force. Area: Reader and the text. Lane: docs/lanes/system-doorways.md (items W1-70,
W1-55, W1-56, W1-21 of the next-wave list; the author marked them Build on 2026-10-29, with the
orchestrator's picks for his open questions: D7 "Close pauses, then a sleep timer", D14 "in-app
and Shortcuts first; the widget and share extension after signing"). Amends 69 (the World English
Bible read aloud) and 100 (passage links).

- **Three Words of Life links** (`Model/StudyRoutes.swift`), tried before passage links and the
  prayer routes, each ending in a screen the app already has:
  - `wordsoflife://today` opens Today in the window in front. It is the link a Bible study block
    in the task tracker carries; scheduling and planned-against-done stay in the task tracker, and the
    app writes nothing there.
  - `wordsoflife://note/John.3.16` shows the passage with its verses selected and a new note on
    them in the editor, as Add note does (a chapter alone: a note on the chapter). It needs a
    passage: a note with none is W2-08's. The open note saves itself first, as with Add note; a
    Claude draft, versions to choose between or the drawing box open stop it with the usual
    message and leave the page. The note goes on the NASB95 verses the link names even when words
    are selected in a book beside them (`surface` cleared). Once saved it becomes the note being
    written into, as Add note's does.
  - `wordsoflife://listen/Psalms.23` shows the chapter, opens the player and plays it (fetching it
    first on the iPhone and iPad). The recording is by chapter, so a verse narrows nothing; a
    chapter it hasn't is said.
  A passage is written as in a passage link; `?bible=` and `?window=new` belong to passage links
  only. A link that names nothing, or something that isn't a passage, says so with an example of
  its own kind.
- **Shortcuts and Siri**: Open Today, Add Note ("Which passage?") and Listen to a Chapter ("Which
  chapter?", described as the World English Bible, not NASB95) beside Prayer's three, in the app's
  one provider (`WordsOfLifeShortcuts`). Each opens the app and follows its link, so Siri, the
  Shortcuts app, the Action button and a task tracker block reach the same code. The passage is
  plain text (dictation's "John 3 16" reads as John 3:16); no note entities and no note text pass
  through an intent, so nothing is saved without the editor.
- **Close stops the audio** (W1-21): turning the player off (its ✕, Listen, Close the Player)
  pauses the chapter and ends a sleep timer. Left as they were on purpose: playing with the bar out
  of view or the screen off, the lock screen's and Control Center's controls, on into the next
  chapter, and a Mac window closed with the bar open (Now Playing and the media keys still show and
  stop it).
- **Sleep timer** in the player's ⋯ menu: Off, 5, 15, 30, 45 or 60 Minutes, or End of Chapter. Its
  own line under the controls says "Stops in 14:32" (counting down) or "Stops when Psalm 23 ends",
  with Cancel. Playback state only: not saved, not synced, gone on quit.
- **Not done, by the author's choice** (D14: "y2 a", 2026-10-29, leave them for later): the share
  extension and the widgets in native/SystemExtensions/ stay unembedded until signed profiles and
  an app group exist (open in the task tracker as wol-1029-widget-share-after-signing).

Tests: StudyRoutesTests, StudyRouteOpeningTests, ListeningCloseTests, SleepTimerTests
(`native/Tests/SystemDoorwaysTests.swift`), and ReaderFixesTests'
testANoteLinkTakesTheBiblesVersesNotACommentarysSelection. What would change it: signing set up
(the widget and share extension); W2-08 giving a note with no passage a home; the author wanting
playback to stop when a window closes.

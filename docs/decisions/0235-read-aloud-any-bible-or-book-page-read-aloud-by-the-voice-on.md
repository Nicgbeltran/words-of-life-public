# 235. Read aloud: any Bible or book page read aloud by the voice on the device; the page decides what's heard; one Listen (2026-11-29)

Status: In force. Area: Reader and the text. Lane: docs/lanes/read-aloud.md. Amends 69 (Listen meant the
World English Bible recording) and 157 (the link and Listen to a Chapter described as the WEB). Leaves 168
(listening spans) untouched: a text read aloud writes none.

Testers: none (the public edition has no Read aloud: docs/lanes/read-aloud.md).

The author, 2026-11-28: "Add the ability for ANY book/bible to have really good audio listening for it."
He chose the voice by ear in a blind bake-off of seven (2026-11-29: "Build with A"), then "Page decides"
and "Play right away".

- **Read aloud** is the app's own voice: Phonon 31m's Easton (Gradium, Apache-2.0), run on each device
  through Phonon's Swift package (native/Packages/Phonon; its core and Core ML model fetched by SHA-256 by
  tools/fetch-phonon.sh, bundled in the app as PhononModels). No internet, account or cost. About 40×
  real time on his Mac (Neural Engine), the CPU when the Neural Engine is refused.
- **The page decides what's heard.** Listen reads the Bible on the page (NASB95, or the switcher's Bible)
  or a book page (books, commentaries, Spurgeon's and the vault's sermons, other books) from the paragraph
  at its top. The World English Bible recording, read by David Williams, is offered in the bar's Source
  menu only while the page shows the WEB; a sermon recording once heard is offered there too. Where the
  voice isn't in the build (the public editions) Listen plays the WEB recording as before.
- **One Listen**: it plays at once everywhere (the Bible's head, the Mac's ⋯, the chapter actions, a book's
  options menu, Prayer guidance, `wordsoflife://listen/`, Listen to a Chapter); each head's Listen is lit
  only while its own chapter or page is read. "Listen (World English Bible)" is gone.
- **A speech script** (Model/SpeechScript.swift) makes the text speakable and never changes a word of
  Scripture: the chapter announced, a psalm's title read and editors' headings not, references spoken,
  common abbreviations and Roman numbers spelled out, LORD as Lord, Greek and Hebrew from a
  transliteration, parentheses as asides; cut into sentences that keep their verses or paragraph.
- Sentences are rendered ahead into Caches/ReadAloud (AAC, named by a hash of text, pause, voice, engine
  and script version; trimmed oldest first past 2 GB on the Mac, 1 GB elsewhere), each checked by its
  length (a take outside 0.78–1.15 of what its letters predict is rendered again with another seed and
  the nearer kept), and played as an AVQueuePlayer: speed, the lock screen and the screen off as before.
- **Following along** brings the verse (or paragraph) being read into view, not under the ink bar; a scroll
  by hand, a Pencil touch on the page, or his opening another chapter or page pauses it until Go there
  (it turns the page only for a new text), and it never moves the Bible from a book. The Bible's bar sits under
  the chapter, a book page's or sermon recording's at the window's foot. A book page shows The page before
  / The next page and no Repeat or A–B; Sleep Timer's End of Page.
- The project's macOS target is 15 (Phonon needs it); the public Mac edition stays on 14.

Tests: SpeechScriptTests, ReadAloudTimelineTests, ReadAloudVoiceTests (Easton renders a sentence on the
Mac; the player reads a text and seeks by sentence), ReadAloudFollowTests (the Pencil pauses following;
following never undoes his navigation), ReadAloudUITests (the gate's hooks queue).
What would change it: the author wanting another voice (Phonon has 38), a cloud voice for the NASB95, the
recording offered on every page, or a place-in-audio synced across devices.

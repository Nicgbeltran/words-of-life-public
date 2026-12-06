# 139. A Greek or Hebrew word's study opens as a popup over the window (2026-10-27)

Status: In force; amended by 245 (2026-12-05: the popup lies over a leaf's tile as it does over a sermon's, not kept to the app's side of a pane). Area: Look, layout and first use. Lane: docs/lanes/word-study-popup.md (built by
Codex gpt-6.1-sol at xhigh). Shipped in 0.109.0. Amends 119 (a word study is no longer a tab by
default) and the redesign's study column (its own word-study pane retires); 94 and 108 (the word
card, still a popover) and 117 (the iPhone's sheet) stand.

The author, 2026-10-27: "when I click into a greek word, I do not like that it shows up in a new window,
I just want a popup over the existing window … really make sure that for all window sizes on all my
devices it works super well."

- **The popup.** On the Mac and the iPad at regular width, a word's study opens over the window,
  the Bible dimmed and in place behind it, sized from the window's space (a reading width up to 800
  points, the height less a margin that shrinks with small windows). At compact width (the iPhone,
  a narrow iPad Split View or Slide Over) it is the sheet the iPhone already had, and the study and
  its Back stack carry across a resize between the two. Each window has its own.
- **Every way in.** The word card's Study, the edit and right-click menus, Greek Words…, the study
  column's Words tab, Search the Greek and Hebrew, Every work, Greek links in commentaries, the
  Library and the vault, the clause outline and a clipping's source all reach it (routed at
  `studying` for `.word` items).
- **Inside it.** A word, person or place chosen in it turns the popup, with Back; nothing opens a
  tab hidden behind it. Anything that goes elsewhere (a passage, Search every use…, a scanned
  lexicon, a Library page, Every work) closes it first. People and places opened from outside keep
  their tabs: a deliberate exception, confirmed by the author on 2026-10-28.
- **Out.** The close button, a click or tap on the dimmed Bible, Escape; **Open in New Tab** keeps
  the study as the tab it used to be (a reused tab is reset to the word shown). Beside the iPad's
  drawing box it covers only the app's side, with no dimming over the box.
- **Retired.** A word study opening by itself as a tab, and the study column's own word-study pane
  (`wordTrail`, its breadcrumb and ↗, `takesWordStudies`); the Words tab keeps its list.

Tests: TilesModelTests (the routes, the Back stack, handover, Open in New Tab, windows),
WordStudyUITests (close, the dimmed Bible, Open in New Tab, Back, passages, Search every use, the
compact sheet, one title), WholeAppBesideBoxUITests, WordCardUITests, source guards in
tests/test_native_source.py. Escape on the iPad couldn't be driven by XCUITest (lane › Escape on the
iPad) and is checked by hand, as is Escape on the Mac.

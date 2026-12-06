# 151. The Library's filters, the Topic Guide's one save, Cross refs into a topic study, clippings in words (lane library-fixes) (2026-10-29)

Status: In force. Area: Library and reference data. Lane: docs/lanes/library-fixes.md (items W1-27,
W1-90, W1-73, W1-43 of the next-wave list; W1-11 parked). Amends 115 (the Library page) and the Topic
Guide's and clippings' decisions. Number taken on the branch; the merger renumbers it as needed.

The author marked all 91 remaining next-wave items Build on 2026-10-29; 7a: keep the topic study, the Study
document and clippings, linked by adding to a study. Reviewed before code by Claude's ux-integrator and
data-safety-reviewer. No model change; topic studies grow only by appending.

- **The Library's filters (W1-27).** The heading says "All works · N" and "Sort: …" apart; with filters on,
  a line names them, with Clear filters (the words too). Covers is one choice: Any, Whole Bible, Old
  Testament, New Testament, Has <book>, Has <chapter>, the sources with notes there found on a worker.
- **The Topic Guide's one save (W1-90).** Each tick is a one-tap button; while anything is ticked, the
  page's foot holds the title, Save N as a topic study (or Add N to this study) and Clear, then "Added N to
  “X”" (or "Saved “X”") with Open study. The top box is
  gone; the introduction is written on the study's page. A double tap makes one study.
- **A chosen reference set (W1-73).** Cross refs' Select (out by Done selecting, or a new selection) ticks
  references in one flat list, strongest first (the Treasury's aren't listed); Add N to a topic study…
  goes to a live study or a New topic study (made at once), as passages ("cross reference of
  …"), then "Added N to “X”" with Open study. No personal link is made. Every add goes through
  `StudyActions.addToStudy`: it reads the study when it adds, leaves out what it holds and what isn't in
  the library (named), counts the room after that and refuses a batch that doesn't fit, never a removed
  study. A reference running into the next chapter goes in whole: its first chapter to the end, then the next to
  where it ends.
  Known limit: a study changed on two devices before they sync keeps the copy saved last (CloudKit).
- **Clippings (W1-43).** A card's Markdown drawn (references still links), its source in words, Copy with
  its source (it says so), Put in note… saying why when it's off, the collection's title on one line.
- **W1-11 parked**: research's return chain (dead references in a dictionary article, Back past Search's
  results) needs a live reproduction; on 2026-10-29 the simulators took no touches under the Mac's load.

Tests: TopicGuideTests (adding to a study), LibraryTabTests (Covers, the summary), ClippingSourceTests,
`test_clippings_ui_source.py`. What would change it: the author wanting the introduction back on the Guide,
or a model change (wave 2) that lets a study merge two devices' additions.

# 177. Share quote… sends a plain quote (2026-11-01)

Status: In force. Area: Reader and the text. Lane: docs/lanes/plain-quote.md (W1-12's parked Copy as
Plain Quote). Amends 152; decision 65 unchanged. Number taken on the branch; the merger renumbers it as
needed.

The author, 2026-11-01 (DECISIONS.md entry 17): "your pick" on the plain copy that lane reader-phone parked.
Reviewed before code by Claude's ux-integrator (go with changes, all taken). Built on Claude while Codex
was at its limit. No study data, model, setting or archive change.

- **Share quote…** (the selection's More, every device; was "Share…", `selection-share` kept) sends a
  plain quote: the words selected, then their reference and edition ("…\nRomans 8:28 (NASB95)"), the
  form Add to note already types into a note (`NoteMentions.quoted`). Decision 152 had it send what
  Copy copies, decision 65's study copy with verse numbers, footnote letters, footnotes and headings,
  which suits a note, not a message to a friend. Another Bible's page sends its own words with its
  name (`otherQuoted`, as before); a book's words with their place (as before).
- **No third copy item.** On the iPhone and iPad the share sheet's own Copy is the plain copy. That
  sheet is now iOS's own (`QuoteShare`, a `UIActivityViewController` given the text): SwiftUI's
  `ShareLink` handed a String over as a file, so its sheet had Save to Files and no Copy (seen on an
  iPhone 17 Pro simulator, iOS 26.5, 2026-11-01). The Mac keeps `ShareLink`. macOS's share menu has
  no Copy (checked: Mail, Messages, Notes, Freeform, Journal, Reminders), so on the Mac the plain
  quote goes to Messages, Mail or Notes, and Services › Copy Bible Verses (the copy template) stays the Mac's copy by reference.
- **Three copy forms, named** (docs/glossary.md › Copy forms): Copy with reference (the row, ⌘C, the
  edit menu, drag: the study copy, decision 65), the plain quote (Add to note's typed form; Share
  quote… and its sheet's Copy), and the copy template (Services, Settings › Copying, the Mac).
- **Retired:** Share sending the study copy into other apps; `AppModel.selectionQuote()`, whose only
  caller was Share (its tests now read `selectionCopy()?.plain`); the parked "Copy as Plain Quote" item,
  never built.

Tests: `NoteMentionsTests.testShareSendsAPlainQuote` (fails on the old Share text: its verse numbers),
`BibleSwitcherTests.testWordsSelectedThereAreMarkedOnNASB95sWholeVerses`,
`ReaderPhoneUITests.testThePhonesSelectionRow` (Share quote… in More by its id, its sheet's Copy),
`PlainQuoteUITests` (the same on the iPad).

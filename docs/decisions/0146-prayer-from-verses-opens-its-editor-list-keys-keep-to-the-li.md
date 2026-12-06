# 146. Prayer from verses opens its editor, list keys keep to the list, a plain Prayer page, Read Together in Prayer (2026-10-29)

Status: In force. Area: Look, layout and first use. Lane: docs/lanes/prayer-plain.md. Amends 113
(the Prayer page) and 118 (the reader's head). Tests: PrayerLaneUITests (iPad and iPhone),
PrayerPlainTests.

The author, 2026-10-29, marking all 91 remaining next-wave items Build: "I want this done asap,
organize all parallel needed for it". Items W1-07, W1-08, W1-19 and W1-54; lane
docs/lanes/prayer-plain.md, reviewed before code and on its branch by Claude reviewers
(ux-integrator, data-safety-reviewer). Both bugs were reproduced fresh on main e8332aa first.

- **Prayer from these verses opens the editor (W1-07).** The selection bar's More › Prayer from
  these verses… froze its passage in one `@State` and showed the sheet from a separate Boolean, so
  the sheet was built from the stale nil: a blank white sheet with no Close (iPad and iPhone). The
  passage now goes into one optional on the window (`AppModel.prayerFromPassage`), presented with
  `sheet(item:)` at the root (RootView), or by the iPhone drawing box's cover while it covers the
  root. It stays up when the selection bar goes. An untouched sheet leaves no draft; typed words come
  back from Unfinished drafts.
- **Letters reach the editors (W1-08).** The Prayer list's ↓ ↑ Return E P / keys returned `.handled`
  whatever had focus, so with a hardware keyboard every e and p typed into an editor opened from a
  row was eaten ("keep praying" became "K raying"). They now act only while the list itself has focus
  (`@FocusState`), and E, P and Return only on a selected request (`PrayerUI.listKey`). A row click
  gives the list focus.
- **A plain Prayer page (W1-19).** The head is Add a request and one ⋯ (More prayer tools) holding
  History, Person prayer cards, Add to today’s session, Week preview, Unfinished drafts, Paste
  requests, Guided starters, Retention review and Continue reading together…. The 10-chip row went,
  with its Prayer settings (the card's gear stays) and Short session (the card's Start a short
  session). The Pray for card is the one place to review today's requests and tick Prayed; its day
  line says "Stays the same all day" and names a saved time zone only when it differs. Today's
  selection keeps its rule (D6): a request added from the Prayer or Today page shows a note in the
  card, “Title” is saved; today's Pray for stays the same all day, with Add to today’s session (the
  existing addition, written only to the prayer day the card shows) and OK. A request's row keeps
  what it is, its source, who it's for and its passages; person choices, boundaries and Selected
  words… are in its detail. Plain words in the introduction and the save line.
- **Read Together leaves the reader (W1-54, D13).** Its four reader entrances (the Mac's head and
  condensed ⋯, the iPad and iPhone ⋯, the selection's More) asked for People's opaque agreement IDs.
  It is in Prayer's ⋯ under its existing name, and People's link still opens it. A new link's
  passage is typed.

No model, op or schema change; no names changed. Deliberate exception kept: the prayer session
mode's "Start prayer session" stays beside the card's "Start a short session" (renaming is
the author's call).


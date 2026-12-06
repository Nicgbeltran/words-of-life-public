# 117. The iPhone is tabs, its page is the screen (2026-10-19)

Status: In force. Area: Look, layout and first use. Lane: docs/lanes/iphone-shell.md. Shipped in 0.90.0.

The author, 2026-10-18: "why does iphone app SUCK so hard? … the library the text is illegible for
buttons and weirdly formatted, the white space unused above but for a sermon button". The iPhone
was the iPad's three columns folded into a stack: the sidebar list as home, ‹ Back between columns,
a navigation bar holding only Sermon and three icons, the Bible's text starting below the middle of
the screen, the Library's search row wrapping one letter per line, Notes opening on 450 points of
filters, Today wider than the screen.

**The iPhone has tabs** (`Views/PhoneRoot.swift`): Today, Bible, Notes, Library and Browse, in the
system's tab bar, which shrinks while reading down a page (iOS 26). It is chosen by the device
(`Device.isPhone`, `userInterfaceIdiom == .phone`), never by the window's width, so an iPad in Slide
Over or a narrow split keeps its columns. Each tab is a state the app model already keeps
(`AppModel.phoneTab` reads and sets `column`, `showingToday`, `showingLibrary`, `showingPrayer`,
`showingMemory`), so every existing jump lands on its tab with no new navigation: a note opened is
Notes, a work picked in the Library is the Bible tab with the work in front, Pray from Today is
Browse with Prayer pushed. **Browse** is the sidebar less the rows the tabs are (Today, Bible, Notes,
Library); "More" stays the name of the selection bar's and the head's menus.

**The Bible's page is the screen**: no navigation bar; the page head is the top line, its ‹ ›, the
Bible chip and ⋯ the 44 points a finger needs; ⋯ holds the toolbar's actions (Sermon Notes,
Sermons I Heard, the Pen; Mark Read, Bookmark, Listen, Reader Options, Commentary; then Clippings,
Read Together, Ask My Notes, Labs). The page has no card inset or frame. The reader's tabs are one row
(the work in front as a menu of the open tabs, ×, the count for the overview); the Library is a tab of
the app on the iPhone, never a reader tab. A book's head has Contents and one ⋯. The offer to continue
work from another device is one line at the top of each tab (Continue, ✕). The Library's search has
its own line with Options beside it (Covers or List, Sort by, Search Inside the Books). Notes' filters
past the view and the search fold under Filters, which shows how many are on.

Everywhere: `FlowLayout` never reports more width than it was offered (a pill wider than its row
once pushed Today past both edges of the iPhone), and `TodayPage` lays out at exactly the width
inside its margins (16 points on the iPhone, 28 elsewhere).

Proved by the source guard `test_iphone_is_tabs_not_folded_columns` (tests/test_native_source.py),
screenshots before and after on an iPhone 17 Pro simulator with a copy of the study, the iPad
simulator and a Mac render showing their layouts unchanged, and the Mac logic suite (1,771 passed).
Would change if the author wants a different set of tabs (Prayer is the likeliest fifth).

**Amended 2026-12-05: the second tab is named Reader, not Bible.** the author: "I would rename bible for iPhone since in
there I can move between other tabs which are not bibles", then "rename it reader". The tab pages through every open reading
tab (Bibles, commentaries, books, sermons; lane iphone-tabs-dock), so Bible named one of four kinds. Reader is the glossary's
own word for where they open. The bar reads Today, Reader, Tabs, Notes, Library, Browse; a Bible tab stays one Bible's tab in
a strip on the Mac and the iPad. Source guard: `test_iphone_is_tabs_not_folded_columns` (failed on the old label first).

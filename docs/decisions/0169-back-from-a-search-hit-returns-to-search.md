# 169. Back from a Search hit returns to Search (2026-10-30)

Status: Built on branch; iOS/UI and Python passed externally; corrected Mac test and landing pending. Area: Reader and the text.
Lane: docs/lanes/research-return.md (W1-11). Amends 144 (Back and Forward) and 119 (pages as tabs).
Number taken on the branch; the merger renumbers it as needed.

Only a verse explicitly opened from Search's results (`show(_, from: .search)`) adds a Search
return entry: the Bible's verse rows and context-menu Open, verses by meaning, and the Greek and
Hebrew hits, including those opened from a word study's search. Other `show()` callers keep their
chapter-only Back. No history is persisted or written to the study; each window keeps its own.

The entry holds the chapter, selection and reading spot left, Search's tab and tile, and its query,
Where and scope (the Greek and Hebrew filters included). Back to Search uses up that entry and
brings the open Search tab forward as it is on Mac and iPad, without rewinding a search changed
since. On iPhone it opens the dismissed sheet with the kept search and runs it afresh; its scroll
position is not kept. The Bible stays at the hit, and no Forward entry is made. The next Back from
the reader goes to the chapter before the search. Several hits replace the top Search entry,
keeping that original chapter. A Search in another tile that stays on screen leaves Back the
reader's. Closing Search invalidates its return entry even if another Search is opened later;
Back falls back to the chapter and its label. Moving an open Search tab keeps its return usable.
An open Search page stays built after visits to other tabs, preserving results and scroll. Folded
and compact tiles use the displayed layout: only Search that stays visible needs no return.

The face and Go › Back say **Back to Search**; Back's list says **Search: “<query>”**. The condensed
head keeps decision 144's order of dropping words and its full accessibility label. No new control.
The Library's look-ups, Topic Guide and passage previews keep their own navigation.

Proof: `ResearchReturnTests` covers the entry and words, the next chapter Back, closed Search and
closed-then-reopened Search, Search beside the Bible (even when the Bible is hidden), replacing
several hits, the open tab as it is now, the iPhone's Bible and original-language state, a same-chapter
hit, ordinary `show()` and skipping Search in Back's list without adding it to Forward. The folded
and compact tile test covers Search hiding and coming back when two tiles share one strip;
`test_an_open_search_keeps_its_live_results_for_back` guards retention of the open Search page.
`ResearchReturnUITests.testBackFromAVerseOpenedFromSearchReturnsToTheResults` is the touch proof
on iPhone and iPad; `testAReferenceInADictionaryArticlePreviews` stays as a guard. Both UI tests
were reproduced on 0be52829 by the pitch's author (Search failed; dictionary preview passed).
The new Mac tests failed to compile against the unchanged app for the missing explicit origin,
kept search and Search entry fields. Runtime suites and a real Mac Go-menu check are delegated to
Claude; no simulator or `xcodebuild test` was run in this lane's Codex session.


External verification (the author, 2026-10-30): the iOS build, both UI tests on the 402-point iPhone and
iPad, and full Python suite pass. Mac suite: 2458 tests with one failure from comparing Tiles' focus
bookkeeping as well as its layout. Its root was unchanged; selecting the hit activates the Bible
and updates lastReading, as decision 118 requires. The test now asserts unchanged root and Hide
Other Tiles state immediately after the hit and after Back, and checks that existing focus hand-off.
No app behavior changed; the corrected Mac expectation awaits runtime rerun.

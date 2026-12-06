# 239. Listen links on BibleProject episodes (2026-12-02)

Status: In force. Area: Library and reference data. Shipped in 0.169.0 (237). Lane listen-links (docs/lanes/listen-links.md). Tests: ListenLinksTests; tests/test_bibleproject.py.

Every BibleProject podcast episode in the books reader opens with "BibleProject · date · **Listen on
bibleproject.com**": a link to the episode's own page on bibleproject.com, where BibleProject's player is,
opened in the browser. Where the episode's own page couldn't be matched for certain (about a third of the
Open Access episodes), the link says **The series on bibleproject.com** and opens the series' page, so no
link is wrong. The 4 Advent episodes open their visual-podcast pages.

Why: the author asked for the audio beside the transcripts (2026-11-30). BibleProject answered that their
content must not be stored in an app, only embedded or linked from their website, and asked for their
credit line (decided the same day; the credit is on every episode since a596abe). He chose the link
(2026-12-02: "Yes, add it"). The label names the site so it can't be taken for Aa › Listen, the app's own
voice reading the page (ux-integrator review).

How: a web-link span in book text (`{'w': words, 'u': address}`, the shape `LanguageTools.Span.web`
already reads), made only from `<a data-out="https://…">`, which only server/bibleproject.py writes;
`Sermons.Span.web` (http and https only, anything else stays plain words), `Reading.Paragraph.webs`,
`ChapterLayout.Target.web`, drawn in the link colour and opened by the book reader with `openURL`. The
pages are in `server/bibleproject_library.json` (`listen` per episode, `page` per series), matched from
bibleproject.com's sitemap by the words of each title. It retires the Open Access address that was
printed, untappable, in each episode's first line.

Lane listen-links (docs/lanes/listen-links.md). Tests: ListenLinksTests; tests/test_bibleproject.py
(`test_the_listen_line_is_a_web_link_span`, `test_only_data_out_anchors_become_web_links`,
`test_every_episode_listens_on_bibleprojects_own_site`).

What would change it: BibleProject allowing their audio in the app (then a player beside the transcript),
or a page of their own for the episodes that open their series today.

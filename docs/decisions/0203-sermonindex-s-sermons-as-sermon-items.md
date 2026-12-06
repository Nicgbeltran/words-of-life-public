# 203. SermonIndex's sermons as sermon items (2026-11-21)

Status: In force. Area: Library and books. Extends 195 (every sermon its own item, grouped by where it's from) and 180 (sermon search).
Lane content-sermonindex (docs/lanes/content-sermonindex.md). Tests: test_sermonindex.py, SermonIndexTests (every open path).

The author, 2026-11-21: "download ALL the suggested things into word of life for content". The research report's top sermon source is
SermonIndex's bulk file ("freely available for personal edification"; not to be "packaged, sold, or used in commercial products"; its
API page asks for a bulk download instead of many requests). Chosen speakers only, not its 60,000: William MacDonald (474), Robert Murray
M‘Cheyne (47) and H. A. Ironside (26), 547 sermons with 3,411 references, in `sermonindex.sqlite3` (server/sermonindex.py), which
ReferenceSync sends to the iPad and iPhone.

Each is a sermon item from SermonIndex with its preacher as author (decision 195), opens in its own sermon tab, shows with the verses it
cites and in Search › Sermons (its own From; By meaning not for these yet). A sermon's id is fixed from SermonIndex's own id, so notes
and ink on it survive a rebuild, and a rebuild that would drop one is refused. Only each text's content is kept: SermonIndex's
machine-written summaries and topics are left out, and a transcript says "Transcribed from the recording by SermonIndex." One function
(`Sermons.book(of:)`) picks the file on every open path.

Left out: anything already held (Spurgeon's 3,541, the STEM writers, M‘Cheyne pieces of Bonar's *Memoir*), printed pieces that aren't
sermons, and Lloyd-Jones (the MLJ Trust says publishers own his transcripts).

# 180. Search sermons by topic: closest words first, opening at the words (2026-11-02)

Status: In force. Area: Look, layout and first use.

The author asked for "an easy fast method" to search sermons by topic, "like ceremonial jars". The
words were in four separate places, and matching them anywhere in a long sermon buries the one
that means it: Keller's *The Feast* sat among Spurgeon sermons with the two words thousands of
words apart, and opened at its top.

So one search over his vault's transcribed sermons and Spurgeon's climbs a ladder (the exact
phrase, within 12 words, within 60, anywhere), and each sermon is shown and opened at the paragraph
where the words are closest. It is Search's third scope (Sermons; Study › Search Sermons…, ⌥⇧⌘F),
with Sermons I heard and his handwriting above and By meaning below, and Search's own group Inside
the sermons leads to it. Spurgeon's own search and the vault browser's Show › Sermons take the same
order, rather than a second one. No new index: the FTS tables and vectors were already there.
`wol` and the MCP tools keep Python's order for now.

A topic search reads "faith or works" as words to find, unlike the Bible's search, where OR is an
operator. Found vault sermons share one tab, as look-ups do, so trying five leaves one.

Lane sermon-search, 0.131.0. Tests: SermonSearchTests, TilesModelTests
(`testSermonsFoundShareATabUntilOneIsKept`), SermonSearchUITests (iPad, turned), SermonSearchPhoneUITests (the sheet, not in the gate).

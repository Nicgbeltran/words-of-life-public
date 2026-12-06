# 188. Smaller type: text down to 8 points, the typeface in a book's Aa (2026-11-05)

Status: In force. Area: Look, layout and first use.

The author, 2026-11-05, writing in a book in the reader: "The smallest font available is also wayy to large, make smaller ones, make it easy to change fonts too." Asked which text, he chose books and the Bible both.

**Decision.** Amends decision 172 (the Dynamic Type ratio still multiplies the Bible's size on the iPad).

- The Bible's size and books' size step along one ladder, `ReaderType`: 8 to 20 by one point, 22 to 34 by two. The floors were 14 (Bible, in steps of 2) and 13 (books). Usual sizes stay 20 and 18.
- Reader options (the Bible's Aa) shows Text first: the size row and the typefaces, above Read Fresh and the colours.
- A book's Aa menu (and the iPhone's ⋯) shows its size ("Text · 12 point") and the typeface the Bible and books share, one click.
- View › Larger Text ⌘= and Smaller Text ⌘− step the text being read: a book's when a book is the reading tile's front, else the Bible's; disabled at the ends.
- A label's floor (section, stanza and book headings, verse numbers, Greek rows and chips, a book's labels, the Study lane's size) is never larger than the text: `ReaderType.least`. Unchanged from 14 points up.
- Settings › Typeface (Mac) and View › Typeface stay: the same one setting, where a Mac user looks for it.

Ink and margin writing are kept in ems of the text, so they shrink with it, as they already did between 14 and 34. Line length is in ems too: smaller text makes a narrower column in a wide window (Line length › Wide or Full).

See docs/lanes/smaller-type.md. Tests: ReaderTypeTests (the ladder, the Study lane's size, ⌘−), ReaderTypeUITests (a book's Aa to 8 points and its typeface, ⌘=; Reader options text first and to 8 points); `test_text_sizes_step_along_one_ladder`.

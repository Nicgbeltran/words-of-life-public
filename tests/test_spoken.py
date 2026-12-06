import re
import unittest

from server import spoken
from server.library import BOOKS

# Made-up "verses" (no Scripture): what a preacher reads aloud, for the caption check.
VERSES = {('Hebrews', 10): {12: 'The lamplighter carried seven brass lanterns across the harbour.',
                            13: 'Pebbles gathered beneath the old mill wheel.',
                            14: 'Copper kettles sang upon the stove at dawn.'},
          ('Psalms', 10): {12: 'A quiet orchard keeps its pears until winter.',
                           14: 'Owls counted the barley sheaves by moonlight.'},
          ('Hebrews', 9): {1: 'Bakers knead the rye before the market opens.'}}
verses = lambda book, chapter: VERSES.get((book, chapter))


class SpokenTests(unittest.TestCase):
    """The detector shared by the Example Chapel transcription and the vault's YouTube captions, on made-up words."""

    def test_captions_take_a_bare_verse_only_where_it_is_read(self):
        segments = [(0, 0, 'Turn with me to Hebrews 9 and we will read on.'),
                    (60, 0, 'As Psalm 10 puts it somewhere. Now chapter 10 verse 12, the lamplighter carried seven brass lanterns over the harbour.'),
                    (120, 0, 'Look at verse 13, where nothing of it is read at all.'),
                    (180, 0, 'And verse 14: copper kettles sang on the stove.')]
        # Whisper's words (the Example Chapel notes): the chapter just named takes them, read or not.
        self.assertEqual(spoken.references(segments, {}), [('Psalms', 10, 12, 60, None), ('Psalms', 10, 13, 120, None),
                                                           ('Psalms', 10, 14, 180, None)])
        # Captions: the book in play whose verse is read, and a number nothing is read around is left out.
        self.assertEqual(spoken.references(segments, {}, verses=verses), [('Hebrews', 10, 12, 60, None), ('Hebrews', 10, 14, 180, None)])
        # Three telling words, or two together; one shared word, or two apart, aren't enough.
        around = spoken.stems('so verse 14 says the kettles were copper, and at dawn')
        self.assertEqual(spoken.quoted(around, VERSES['Hebrews', 10], 14), 3)
        self.assertEqual(spoken.quoted(spoken.stems('verse 14, copper kettles here'), VERSES['Hebrews', 10], 14), 3)
        self.assertEqual(spoken.quoted(spoken.stems('verse 14, kettles and much else, then copper'), VERSES['Hebrews', 10], 14), 2)
        self.assertEqual(spoken.quoted(around, None, 14), 0)

    def test_the_verse_first_and_what_is_not_a_verse(self):
        counts = {('Hebrews', 13): 25, ('Genesis', 1): 31, ('Genesis', 2): 25, ('Ezekiel', 2): 10, ('Ezekiel', 3): 27,
                  ('James', 1): 27, ('James', 4): 17, ('Philippians', 3): 21, ('Romans', 8): 39, ('1 Corinthians', 1): 31}
        said = [(0, 0, 'Obey your leaders, verse 17 of Hebrews 13, and verses 4 to 6 of Philippians chapter 3. '
                       'Genesis 1, 2, and 3 tell the story. Ezekiel 2:1 to 3:11 is the call. Romans 8, 28.'),
                (60, 0, 'Back in First Corinthians 1 now; verse 13 of chapter 1 asks whether Christ is divided.')]
        found = spoken.references(said, counts)
        self.assertEqual(found, [('Hebrews', 13, 17, 0, None), ('Philippians', 3, 4, 0, 6), ('Ezekiel', 2, 1, 0, None),
                                 ('Romans', 8, 28, 0, None), ('1 Corinthians', 1, 13, 60, None)])
        # Unpunctuated captions running numbers together: which go together is a guess, so none is taken,
        # but "one who…" after a reference isn't another number.
        run_on = [(0, 0, 'if the lord wills james 1 15 4 15 we will live, and romans 8 28 1 of my favourites')]
        self.assertEqual(spoken.references(run_on, counts), [('James', 1, 15, 0, None), ('Romans', 8, 28, 0, None)])
        self.assertEqual(spoken.references(run_on, counts, verses=verses), [('Romans', 8, 28, 0, None)])

    def test_book_names_match_as_a_plain_alternation_would(self):
        plain = re.compile(r'\b(' + '|'.join(re.escape(re.sub(r'^[123] ', '', n)) for n in spoken.NAMES) + r')\b', re.I)
        tree = re.compile(r'\b(' + spoken.BOOK_WORDS + r')\b', re.I)
        text = ' '.join(re.sub(r'^[123] ', '', b) for b in BOOKS) + ' Jude Judges Psalm Psalms Song of Songs Johnny Marked Acts'
        self.assertEqual([m.span() for m in tree.finditer(text)], [m.span() for m in plain.finditer(text)])
        self.assertEqual(spoken.digits('Luke chapter nine, verses thirty-seven to fifty, a hundred and nineteen, fourteen'),
                         'Luke chapter 9, verses 37 to 50, 119, 14')


if __name__ == '__main__':
    unittest.main()

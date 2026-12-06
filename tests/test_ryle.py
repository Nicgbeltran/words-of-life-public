import tempfile
import unittest
from pathlib import Path

from server import ryle

# Made-up OCR in the shapes of the scans: a heading (one misread), the Gospel's text in narrow
# columns, the exposition at full width, running heads and page numbers, a word broken at a line's
# end, and (in John) notes on single verses. None of it is Ryle's text or Scripture.
MARK = '''
MARK  I.  1—3.


1  Made  up  first  verse  of  the
gospel  text  in  a  column.

2  Made  up  second  verse  words
in  the  narrow  column.

3  Made  up  third  verse  words.


THE  first  made-up  exposition  paragraph  runs  across  the  full
width  of  the  printed  page  and  has  a  word  hyphen-
ated  at  the  end  of  a  line,  and  then  it  goes  on  a  little  further


2  EXPOSITORY  THOUGHTS.

over  the  page,  where  it  continues  after  the  running  head  and
ends  with  a  full  stop  on  this  line  of  the  made-up  exposition.

MARK,    CHAP.    I.  3

MAEK  I.  4—8.


4  And  the  made  up  fourth  verse
in  its  column.

5  And  the  fifth.


Let  us  learn  from  the  second  made-up  section  something  that  is
long  enough  to  be  printed  across  the  whole  width  of  the  page.
'''
JOHN = '''
JOHN  I.  1—2.


1  In  the  made-up  beginning  words.

2  The  same  made-up  words  again.


We  have  in  these  made-up  verses  an  exposition  long  enough  to
count  as  the  full  width  of  the  printed  page  of  the  volume  here.

Notes.    John  I.  1 — 2.

1. — [In the made-up beginning.]  A  note  on  the  first  verse  with
its  own  words  running  on  for  a  while  in  the  small  type  of  the  notes.

It  goes  on  in  a  second  paragraph  of  the  same  note  on  the  first  verse.

2. — [The same.]  A  note  on  the  second  verse  of  the  made-up  section.
'''
MATTHEW = '''<ThML><ThML.body><div1 title="Matthew 1" id="ii">
<div2 title="Matthew 1:1-17" id="ii.i"><scripCom type="Commentary" passage="Matthew 1:1-17" osisRef="Bible:Matt.1.1-Matt.1.17" />
<h2><scripRef osisRef="Bible:Matt.1.1-Matt.1.17">Matthew 1:1-17</scripRef></h2>
<p class="First">First made-up paragraph.</p><p>Second, citing <scripRef osisRef="Bible:Rom.8.1">Romans 8:1</scripRef>.<note>A note left out.</note></p>
</div2></div1></ThML.body></ThML>'''
KJV = {('Mark', 1, 1): 'Made up first verse of the gospel text in a column', ('Mark', 1, 4): 'And the made up fourth verse in its column',
       ('John', 1, 1): 'In the made-up beginning words', ('John', 1, 2): 'The same made-up words again'}
COUNTS = {'Mark': [8, 10], 'John': [2, 25], 'Matthew': [25]}


class RyleTests(unittest.TestCase):
    def test_chapter_numerals_as_the_scans_read_them(self):
        self.assertEqual([ryle.roman(n) for n in ['I', 'IL', 'm', 'lY', 'TV', 'YI', 'XXL', 'n', 'HI', 'XIV']],
                         [1, 2, 3, 4, 4, 6, 21, 2, 3, 14])

    def test_lines_joined_into_words(self):
        self.assertEqual(ryle.join_lines(['a word hyphen-', 'ated here'], set()), 'a word hyphenated here')
        # Without a hyphen: joined when the halves make a word and one alone isn't.
        self.assertEqual(ryle.join_lines(['his say', 'ings were'], {'say', 'sayings', 'his', 'were'}), 'his sayings were')
        self.assertEqual(ryle.join_lines(['a running 38 EXPOSITORY THOUGHTS. head'], set()), 'a running head')

    def test_sections_from_the_scan(self):
        found = ryle.sections(MARK, 'Mark', COUNTS, set(), KJV)
        self.assertEqual([(c, f, l) for c, f, l, _, _ in found], [(1, 1, 3), (1, 4, 8)])
        first = found[0][3]
        self.assertTrue(first.startswith('THE first made-up exposition paragraph'))
        self.assertIn('a word hyphenated at the end', first)
        # The paragraph the page broke is one again, without the running head.
        self.assertIn('goes on a little further over the page', first)
        self.assertNotIn('EXPOSITORY', first)
        self.assertNotIn('CHAP', found[1][3])
        self.assertTrue(found[1][3].startswith('Let us learn from the second'))

    def test_notes_verse_by_verse(self):
        (chapter, first, last, expo, notes), = ryle.sections(JOHN, 'John', COUNTS, set(), KJV)
        self.assertEqual((chapter, first, last), (1, 1, 2))
        self.assertTrue(expo.startswith('We have in these made-up verses'))
        self.assertEqual([(v, l) for v, l, _ in notes], [(1, 1), (2, 2)])
        self.assertTrue(notes[0][2].startswith('[In the made-up beginning.] A note on the first verse'))
        self.assertIn('\n\nIt goes on in a second paragraph', notes[0][2])

    def test_rows_for_the_library(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            (folder / 'Ryle').mkdir()
            (folder / 'Ryle' / 'matthew.xml').write_text(MATTHEW)
            (folder / 'Ryle' / 'john1.txt').write_text(JOHN)
            rows = ryle.read(folder, COUNTS)
        self.assertEqual(rows[0], ('ryle', 'Matthew', 1, 1, 17, 'First made-up paragraph.\n\nSecond, citing Romans 8:1.'))
        self.assertEqual([(r[0], r[1], r[2], r[3], r[4]) for r in rows[1:]],
                         [('ryle', 'John', 1, 1, 2), ('ryle-notes', 'John', 1, 1, 1), ('ryle-notes', 'John', 1, 2, 2)])


if __name__ == '__main__':
    unittest.main()

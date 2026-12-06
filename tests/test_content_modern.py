"""Lane content-modern's readers (TGC's commentary and essays, Garland's Revelation, MacDonald's
Old Testament Digest), each on made-up pages shaped like the sites' own: no text of the works."""
import sqlite3
import tempfile
import unittest
from pathlib import Path

from unittest import mock

from server import garland, library, pbdigest, tgc, tgcessays, thirdmill

CHAPTERS = {'Jude': 1, 'Genesis': 50, 'Psalms': 150, 'Revelation': 22}


def tgc_page(sections, authors=('Ann Writer',), scripture='<p>Scripture column words.</p>'):
    byline = ''.join(f"<a href='https://example.org/{a}/' class='fn'>{a} </a>" for a in authors)
    body = ''.join(f'<section class="general_text_section" id="section-{i}"><h4 class="section_heading ">{h}</h4>'
                   f'<div class="general_text_wrap">{t}</div></section>' for i, (h, t) in enumerate(sections, 1))
    return (f'<html><span class="article_meta_author vcard author">{byline}</span>'
            f'<div class="col commentary_column">{body}<a href="javascript:void(0);" id="icon_download_pdf">'
            f'<span>Download Commentary</span></a></div><div class="col scripture_column">{scripture}</div></html>')


class TGCCommentaryTests(unittest.TestCase):
    def test_sections_on_their_verses_and_the_rest_the_introduction(self):
        page = tgc_page([
            ('Invitation to Jude', '<p>Opening words.</p>'),
            ('Outline', '<p>An outline.</p>'),
            ('Greeting (1–2)', '<p>On the greeting.<sup><a href="#notes">1</a></sup></p>'
                               '<figure><img src="x.jpg"><figcaption>A photo</figcaption></figure>'),
            ('Judgment (5–16)', '<p>On the judgment.</p>'),
            ('Woe Oracle (11–13)', '<p>On the woe.</p>'),
            ('Bibliography', '<p>A book.</p>'),
            ('Endnotes &amp; Permissions', '<p>1. A note.</p><p>The text is © 2023 by The Gospel Coalition.</p>'),
        ])
        rows, intro, authors = tgc.read_book([page], 'Jude', CHAPTERS)
        self.assertEqual(authors, ['Ann Writer'])
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 2), (1, 5, 16), (1, 11, 13)])
        self.assertEqual(rows[0][5], 'Greeting (1–2)\n\nOn the greeting.[1]')  # no picture, no caption
        self.assertTrue(intro.startswith('A Commentary By Ann Writer\n\nInvitation to Jude\n\nOpening words.'))
        self.assertTrue(intro.endswith('The text is © 2023 by The Gospel Coalition.'))
        self.assertNotIn('Scripture column', intro + ''.join(r[5] for r in rows))
        self.assertNotIn('Download Commentary', intro)

    def test_verse_leads_cut_a_section_and_parts_open_the_next(self):
        page = tgc_page([
            ('Invitation to Genesis', '<p>Words.</p>'),
            ('Beginnings', ''),
            ('The Flood (6:9–8:12)', '<p>Before the leads.</p><p><strong>6:9–12 </strong>Noah.</p>'
                                     '<p>More on Noah.</p><p><strong>7:1–5 </strong>Into the ark.</p>'),
            ('A Question Without Verses', '<p>An aside.</p>'),
            ('Bibliography', '<p>A book.</p>'),
        ])
        rows, intro, _ = tgc.read_book([page], 'Genesis', CHAPTERS)
        on = [(r[2], r[3], r[4], r[5].split('\n\n')[0]) for r in rows]
        self.assertEqual(on[:3], [(6, 9, 999, 'Beginnings'), (7, 1, 999, 'Beginnings'), (8, 1, 12, 'Beginnings')])
        self.assertIn((6, 9, 12, '6:9–12 Noah.'), on)
        self.assertIn((7, 1, 5, '7:1–5 Into the ark.'), on)
        self.assertIn((6, 9, 999, 'A Question Without Verses'), on)  # on the passage before it
        self.assertIn('More on Noah.', next(r[5] for r in rows if r[5].startswith('6:9–12')))

    def test_psalm_headings_and_relative_verses(self):
        page = tgc_page([
            ('Psalm 90', '<p>On the psalm.</p>'),
            ('Superscript', '<p>On the title.</p>'),
            ('I. Doxology: 1–2', '<p>Praise.</p>'),
            ('Proclamation: 1aα', '<p>A half verse.</p>'),
            ('Postscript: Psalm 91: superscript', '<p>Next title.</p><p>Endnotes &amp; Permissions</p><p>1. A note.</p>'),
        ])
        rows, intro, _ = tgc.read_book([page], 'Psalms', CHAPTERS)
        self.assertEqual([r[2:5] for r in rows], [(90, 1, 999), (90, 1, 999), (90, 1, 2), (90, 1, 1), (91, 1, 1)])
        self.assertIn('1. A note.', intro)

    def test_load(self):
        with tempfile.TemporaryDirectory() as folder:
            pages = Path(folder) / tgc.FOLDER
            pages.mkdir(parents=True)
            (pages / 'jude.html').write_text(tgc_page([('Invitation', '<p>Hi.</p>'), ('Greeting (1–2)', '<p>On it.</p>')]))
            db = sqlite3.connect(':memory:')
            db.executescript(library.SCHEMA)
            self.assertEqual(tgc.load(db, folder, lambda line: None), 1)
            self.assertEqual(db.execute('SELECT id, kind FROM sources').fetchall(), [('tgc', 'commentary')])
            self.assertEqual(db.execute('SELECT book, chapter, verse, last FROM comments').fetchall(), [('Jude', 1, 1, 2)])
            self.assertIn('gives you permission to reproduce this work in its entirety', tgc.LICENCE)


GARLAND_CHAPTER = '''<html><form name="nav1"></form><hr></center><a name="3.2"></a><h3 class="h1">3.2 - Revelation 2</h3>
<center><table class="table"><tr><td>CONTENTS</td></tr></table></center>
<a name="3.2.1"></a><h4>3.2.1 - Revelation <span verse="Revelation 2:1">2:1</span> <cite title="x"><img src="bible.gif"></cite></h4>
Words on the verse (Rev. <span verse="Rev. 1:19">1:19</span><a href="../chapters/01.html#3.1.19">‣</a>).<a name="9" href="#9E"><span class="endnoteref"><sup>1</sup></span></a><p></p>
<div class="nobreak"><p class="caption">A caption</p><img src="x.jpg"></div>
<h5>3.2.1.1 - A Sub-topic</h5>More words.<p></p>
<a name="3.2.2"></a><h4>3.2.2 - Revelation 2:2</h4>The next verse.<p></p>
<hr><form name="nav2"></form><hr><p class="h2">Notes</p><p class="endnote"><a name="9E" href="#9"><span class="endnoteref"><sup>1</sup></span></a>A source, 12.</p>
</html>'''


class GarlandTests(unittest.TestCase):
    def test_verses_with_their_notes_and_sub_sections(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder) / 'Garland' / 'html' / 'htm'
            (base / 'chapters').mkdir(parents=True)
            (base / 'chapters' / '02.html').write_text(GARLAND_CHAPTER)
            (base / 'preface').mkdir()
            (base / 'preface' / 'copyright.html').write_text('<form></form><h3>1.1 - Copyright</h3>Anyone may reproduce.<p></p>')
            (base / 'topics').mkdir()
            (base / 'topics' / 'crowns.html').write_text('<form></form><h3>4.6 - Crowns</h3>On crowns (Rev. 2:10).<p></p>')
            rows, intro, overviews = garland.commentary(folder)
            self.assertEqual([r[2:5] for r in rows], [(2, 1, 1), (2, 2, 2)])
            first = rows[0][5]
            self.assertIn('Words on the verse (Rev. 1:19).[1]', first)
            self.assertIn('A caption', first)
            self.assertIn('3.2.1.1 - A Sub-topic\n\nMore words.', first)
            self.assertTrue(first.endswith('Notes\n\n[1] A source, 12.'))
            self.assertNotIn('‣', first)
            self.assertEqual(intro, '1.1 - Copyright\n\nAnyone may reproduce.')
            self.assertEqual(garland.topics(folder), [('topics/crowns.html', 'Crowns', 'On crowns (Rev. 2:10).')])


def pb(title, body):
    return (f'<html><title>{title} | Plymouth Brethren</title><div class="field--name-body">{body}'
            f'<h2>Book navigation</h2></div>This work is licensed under a Creative Commons licence</html>')


class DigestTests(unittest.TestCase):
    def test_a_comment_a_chapter(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder) / 'PlymouthBrethren'
            base.mkdir()
            for n, book in pbdigest.PAGES:
                body = ('<p>Volume opening.</p>' if not book else
                        f'<h2>Outline Of {book}</h2><p>I. Part (1).</p><h2>Chapter 1</h2><p>On one.</p>'
                        '<h2>Chapter 28, 29</h2><p>On a pair.</p>')
                (base / f'article-{n}.html').write_text(pb(book or 'Introduction', body))
            rows, intros = pbdigest.commentary(folder)
            genesis = [r[2:6] for r in rows if r[1] == 'Genesis']
            self.assertEqual(genesis, [(1, 1, 999, 'Chapter 1\n\nOn one.'), (28, 1, 999, 'Chapter 28, 29\n\nOn a pair.'),
                                       (29, 1, 999, 'Chapter 28, 29\n\nOn a pair.')])
            self.assertTrue(intros['Genesis'].startswith('Introduction\n\nVolume opening.'))
            self.assertNotIn('Volume opening', intros['Exodus'])


def essay_page(title, author, body, licensed=True):
    line = '<p class="license-text">This work is licensed under CC BY-SA 4.0</p>' if licensed else ''
    return (f'<h1 class="entry-title">{title}</h1><span class="authored_by">An Essay By</span>'
            f"<a href='https://example.org/p/' class='fn'>{author} </a>"
            f'<div class="content_container" id="essay_content"><h4 class="definition_heading">Definition</h4>{body}{line}</div>'
            '<div class="essay_print"><button>Download Essay</button></div>')


class EssayTests(unittest.TestCase):
    def test_grouped_by_the_index_and_only_the_licensed(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / 'TGC' / 'essays'
            (root / 'pages').mkdir(parents=True)
            (root / 'index.html').write_text('<h4>God</h4><a href="https://www.thegospelcoalition.org/essay/one/">One</a>'
                                             '<a href="https://www.thegospelcoalition.org/essay/two/">Two</a>')
            (root / 'pages' / 'one.html').write_text(essay_page('One', 'Ann Writer', '<p>Words.<sup>1</sup></p>'))
            (root / 'pages' / 'two.html').write_text(essay_page('Two', 'Bo Writer', '<p>Kept out.</p>', licensed=False))
            (root / 'pages' / 'three.html').write_text(essay_page('Three', 'Cy Writer', '<p>Not in the index.</p>'))
            nodes = tgcessays.read_essays([root / 'index.html', root / 'pages' / 'one.html', root / 'pages' / 'two.html',
                                           root / 'pages' / 'three.html'])
            self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'God'), (1, 'One'), (0, tgcessays.OTHER), (1, 'Three')])
            markup = nodes[1][2]
            self.assertTrue(markup.startswith('<p><i>An Essay By Ann Writer</i></p><h4>Definition</h4>'))
            self.assertIn('Words.[1]', markup)
            self.assertIn('CC BY-SA 4.0', markup)
            self.assertNotIn('Download Essay', markup)


FOOT = 'For videos, lesson guides and other resources, visit Thirdmill at thirdmill.org.'


class ThirdmillTests(unittest.TestCase):
    def test_a_lesson_by_its_contents(self):
        pages = [('front', ['A Course', 'Lesson 1', '© 2020 by Third Millennium Ministries']),
                 ('front', ['Contents', 'INTRODUCTION ........ 1', 'THE MAIN PART ........ 1', 'A Smaller Point ....... 2']),
                 (1, ['A Course', 'Lesson One', 'The Title', '', 'INTRODUCTION',
                      'An opening line of the lesson that runs on to the right margin of the',
                      'page and ends here.', 'A short new paragraph.', '', 'THE MAIN', 'PART',
                      'Words in the main part of the lesson that go on to the right margin of',
                      'the page and on over']),
                 (2, ['A Course', 'Lesson 1: The Title', 'and finish here.', '', 'A Smaller Point', 'Its words.']),
                 (3, ['A Course', 'Lesson 1: The Title', 'More words.']),
                 (4, ['A Course', 'Lesson 1: The Title', 'The end.'])]
        with mock.patch.object(thirdmill, 'pdf_lines', return_value=pages):
            title, nodes = thirdmill.read_manuscript(Path('ACourse.Lesson1.Manuscript.English_v1.0.pdf'))
        self.assertEqual(title, 'Lesson 1: The Title')
        self.assertEqual([t for _, t, _ in nodes], ['Introduction', 'The Main Part'])
        self.assertEqual(nodes[0][2], '<p>An opening line of the lesson that runs on to the right margin of the page and ends '
                                      'here.</p><p>A short new paragraph.</p>')
        self.assertIn('the page and on over and finish here.</p><h4>A Smaller Point</h4>', nodes[1][2])
        self.assertNotIn('A Course', nodes[1][2])  # the running head

    def test_a_forum_by_its_questions_without_contents(self):
        pages = [('front', ['A Course', 'Faculty Forum']),
                 (1, ['A Course', 'Lesson 2: Topic', '', 'Question 1:', 'Why is this so?',
                      'Student: A question here?', 'Dr. Smith: An answer here.']),
                 (2, ['A Course', 'Lesson 2: Topic', '', 'Question 2: And this?', 'Dr. Jones: Yes.']),
                 (3, ['A Course', 'Lesson 2: Topic', 'Dr. Jones: Done.'])]
        with mock.patch.object(thirdmill, 'pdf_lines', return_value=pages):
            title, nodes = thirdmill.read_manuscript(Path('ACourse.Forum2.Manuscript.English_v1.0.pdf'))
        self.assertEqual(title, 'Lesson 2 Faculty Forum: Topic')
        self.assertEqual([t for _, t, _ in nodes], ['Question 1: Why is this so?', 'Question 2: And this?'])
        self.assertEqual(nodes[0][2], '<p>Student: A question here?</p><p>Dr. Smith: An answer here.</p>')
        self.assertEqual(nodes[1][2], '<p>Dr. Jones: Yes.</p><p>Dr. Jones: Done.</p>')

    def test_the_courses_listed(self):
        ids = [b[0] for b in thirdmill.books()]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertIn('thirdmill-church-history-sebts', ids)
        self.assertTrue(all('for profit' in b[6] for b in thirdmill.books()))


if __name__ == '__main__':
    unittest.main()

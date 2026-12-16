"""The open study library: other translations to compare, commentaries and study notes, the
church fathers on each verse, topical indexes, the historic confessions and catechisms with their
proof texts, a daily devotional, parallel passages, and the UBS semantic dictionaries of Greek and
Hebrew. Every part is public domain or openly licensed for this use (see `server.opendata`).

Reference data, not study content: it lives in `library.sqlite3` beside the study, is never
exported, and is loaded (again) from the folder `server.opendata` downloads to:

    python3 -m server.opendata "$HOME/Downloads/Words of Life data"
    python3 -m server.library "$HOME/Downloads/Words of Life data"

Each part loads when its files are in that folder and is skipped otherwise. Your NASB95 stays
the text you study: the other translations are shown beside it, never in place of it, and every
passage these resources point to is shown in your own library's words.
"""
import argparse
import difflib
import functools
import html
import json
import os
import re
import shutil
import sqlite3
import sys
import tempfile
import unicodedata
import zipfile
from pathlib import Path

from server import (aquifer, atlas, bibles, bsb, devotionals, harmony, ivp, jfb, language, laparola, lasb, macarthur, manser,
                    media, quest, rhb, ryle, septuagint, stem, sword, ubsffr, unfoldingword, utley, variants, verse_words)
from server import garland, pbdigest, tgc  # noqa: E402  (lane content-modern: TGC, Garland, MacDonald's OT Digest)
from server import keller_romans  # noqa: E402  (Keller's Romans For You, his own copies)
from server import nt_use_of_ot  # noqa: E402  (Beale and Carson on the NT's use of the OT, his copy)
from server import bbc  # noqa: E402  (MacDonald's Believer's Bible Commentary, his copy)
from server import nkjv  # noqa: E402  (the NKJV Study Bible's notes and helps, his copy)
from server.crossrefs import OSIS
from server.opendata import TRANSLATIONS
from server import classic_commentaries
from server import sermonindex_commentaries, tcp_commentaries  # noqa: E402  (lane content-free-classics)
from server import fiveday, joshua  # noqa: E402  (lane content-plans: the Five Day schedule, Joshua Project)
from server.references import parse_reference
from server.wordstudy import BOOKS, STEP

USFM = ('GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG ISA JER LAM '
        'EZK DAN HOS JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL MAT MRK LUK JHN ACT ROM 1CO 2CO GAL EPH PHP '
        'COL 1TH 2TH 1TI 2TI TIT PHM HEB JAS 1PE 2PE 1JN 2JN 3JN JUD REV').split()
BY_USFM = dict(zip(USFM, BOOKS))
# Tyndale's notes list a few books' introductions under other ids.
BY_USFM.update({'Ezek': 'Ezekiel', 'Nah': 'Nahum', 'Phil': 'Philippians', 'Phlm': 'Philemon'})
BY_KEY = {re.sub(r'\W', '', b.lower()): b for b in BOOKS}
ORDER = {b: i for i, b in enumerate(BOOKS)}

# Commentaries written section by section (an entry covers the verses up to the next one); the
# others comment verse by verse, so an earlier entry is only the nearest note before.
UTN_COMMIT = 'b32b60cbd105fbe8bc55a6e7f79066f7de4e5a9f'
UTN_LICENCE = ('CC BY-SA 4.0. Adapted (notes joined by verse, markup and links removed) from the original work by '
               'unfoldingWord, available from unfoldingword.org/utn')
SECTIONED = {'matthew-henry', 'keil-delitzsch', 'john-calvin', 'catena-aurea'}
COMMENTARIES = {
    'tyndale': ('Tyndale Open Study Notes', 'Tyndale', 'Tyndale House Publishers, CC BY-SA 4.0'),
    'treasury-of-david': ("Spurgeon's Treasury of David (Psalms)", 'Treasury', 'Public domain (1869–1885); CrossWire module'),
    'matthew-henry': ("Matthew Henry's Commentary", 'Henry', 'Public domain (1706)'),
    'jamieson-fausset-brown': ('Jamieson, Fausset & Brown', 'JFB', 'Public domain (1871)'),
    'barnes': ("Barnes' Notes on the Bible", 'Barnes',
               'Public domain (1832–1885). New Testament from CrossWire’s module; Old Testament from SermonIndex.net’s '
               '(Barnes on Job, Psalms, Isaiah and Daniel; the other books by the later edition’s contributors)'),
    # Greek word studies on the New Testament, a note on each word or phrase discussed.
    'robertson': ("Robertson's Word Pictures in the New Testament", 'Robertson',
                  'Volumes 1–4 public domain; volumes 5–6 (John, Hebrews, James to Revelation) © 1932–1933 Broadman '
                  'Press, renewed 1960, included by permission for free non-commercial use; CrossWire module'),
    'vincent': ("Vincent's Word Studies in the New Testament", 'Vincent',
                'Public domain (1887–1900); LaParola edition (laparola.net)'),
    'john-gill': ("John Gill's Exposition", 'Gill', 'Public domain (1763)'),
    'adam-clarke': ("Adam Clarke's Commentary", 'Clarke', 'Public domain (1831)'),
    'wesley': ("John Wesley's Explanatory Notes", 'Wesley', 'Public domain (1754–1765); CrossWire module'),
    'keil-delitzsch': ('Keil & Delitzsch (Old Testament)', 'K&D', 'Public domain (1866)'),
    'john-calvin': ("Calvin's Commentaries", 'Calvin', 'Public domain (1550s; CCEL translations)'),
    'luther': ("Luther's commentaries, sermons and prefaces (selected)", 'Luther',
               'Public domain (Luther, 1520s–1540s; translations 1892–1909); CrossWire module'),
    'catena-aurea': ('Catena Aurea: the fathers on the Gospels (Thomas Aquinas)', 'Catena',
                     'Public domain (Aquinas, 1260s; Oxford translation, 1841–1845); CrossWire module'),
    # Ryle on the Gospels, section by section (server.ryle), and his notes on single verses of Luke and John.
    'ryle': ("Ryle's Expository Thoughts on the Gospels", 'Ryle', ryle.LICENCE),
    'ryle-notes': ("Ryle's notes on Luke and John (verse by verse)", 'Ryle (notes)', ryle.LICENCE),
    # Added 2026-10-05, the public-domain works Logos gives free and their peers. SermonIndex.net's
    # SWORD modules: "every public-domain commentary on SermonIndex … free to copy and pass on",
    # each "Public Domain" in its .conf. Whole-Bible classics first.
    'poole': ("Matthew Poole's Annotations on the Holy Bible", 'Poole', 'Public domain (1683–1685); SermonIndex.net module'),
    'ellicott': ("Ellicott's Commentary for English Readers", 'Ellicott', 'Public domain (1878–1884); SermonIndex.net module'),
    'cambridge': ('The Cambridge Bible for Schools and Colleges', 'Cambridge', 'Public domain (from 1882); SermonIndex.net module'),
    'pulpit': ('The Pulpit Commentary', 'Pulpit', 'Public domain (1880–1919); SermonIndex.net module'),
    'expositors-bible': ("The Expositor's Bible", "Expositor's", 'Public domain (1887–1896); SermonIndex.net module'),
    'lange': ("Lange's Commentary on the Holy Scriptures", 'Lange', 'Public domain (Schaff’s American edition, 1865–1880); SermonIndex.net module'),
    'benson': ("Benson's Commentary", 'Benson', 'Public domain (1811–1818); SermonIndex.net module'),
    'trapp': ("Trapp's Complete Commentary", 'Trapp', 'Public domain (1647–1656); SermonIndex.net module'),
    'biblical-illustrator': ('The Biblical Illustrator', 'Illustrator', 'Public domain (Exell, 1887–1910); SermonIndex.net module'),
    'maclaren': ("Maclaren's Expositions of Holy Scripture", 'Maclaren', 'Public domain (1904–1910); SermonIndex.net module'),
    'simeon': ("Simeon's Horae Homileticae", 'Simeon', 'Public domain (1832–1833); SermonIndex.net module'),
    'morgan': ("G. Campbell Morgan's Exposition of the Whole Bible", 'Morgan',
               'Public domain in Canada (Morgan died in 1945); SermonIndex.net module'),
    # On the Greek New Testament.
    'expositors-greek': ("The Expositor's Greek Testament", 'Exp. Greek', 'Public domain (1897–1910); SermonIndex.net module'),
    'cambridge-greek': ('The Cambridge Greek Testament for Schools and Colleges', 'Cambridge Greek', 'Public domain; SermonIndex.net module'),
    'alford': ("Alford's Greek Testament", 'Alford', 'Public domain (1849–1861); SermonIndex.net module'),
    'meyer': ("Meyer's Critical and Exegetical Commentary", 'Meyer', 'Public domain (English translation, 1873–1895); SermonIndex.net module'),
    'bengel': ("Bengel's Gnomon of the New Testament", 'Bengel', 'Public domain (1742; English translation, 1857–1858); SermonIndex.net module'),
    # Classics on single books.
    'hodge': ('Hodge on Romans, 1 Corinthians and Ephesians', 'Hodge', 'Public domain (1835–1857); SermonIndex.net module'),
    'owen-hebrews': ("Owen's Exposition of Hebrews", 'Owen', 'Public domain (1668–1684; a modernized spelling); SermonIndex.net module'),
    'lightfoot-paul': ("Lightfoot on Galatians, Philippians, Colossians and Philemon", 'J. B. Lightfoot',
                       'Public domain (1865–1875); SermonIndex.net module'),
    'godet': ("Godet on Luke, John, Romans and 1 Corinthians", 'Godet', 'Public domain (English translations, 1875–1887); SermonIndex.net module'),
    'eadie': ("Eadie on the Greek text of Paul's letters", 'Eadie', 'Public domain (1854–1869); SermonIndex.net module'),
    'pink': ("A. W. Pink's expositions", 'Pink', 'Public domain in Canada (Pink died in 1952); SermonIndex.net module'),
    # Brethren expositors (Example Bible Chapel's tradition).
    # The whole Synopsis: the New Testament from SermonIndex.net's module, the Old Testament and the
    # introductions from STEM Publishing's pages (server.stem).
    'darby': ("Darby's Synopsis of the Books of the Bible", 'Darby', stem.DARBY_LICENCE),
    'kelly': ("William Kelly's commentaries and lectures", 'Kelly', 'Public domain (Kelly died in 1906); SermonIndex.net module'),
    'mackintosh': ("C. H. Mackintosh's Notes on the Pentateuch", 'C. H. M.', 'Public domain (Mackintosh died in 1896); SermonIndex.net module'),
    'numerical-bible': ("F. W. Grant's Numerical Bible", 'F. W. Grant', 'Public domain (Grant died in 1902); SermonIndex.net module'),
    'hamilton-smith': ("Hamilton Smith's expositions", 'H. Smith', 'Public domain (Smith died in 1943); SermonIndex.net module'),
    'gaebelein': ("Gaebelein's Annotated Bible", 'Gaebelein', 'Public domain (1913–1922); SermonIndex.net module'),
    'ironside': ("Ironside's expository notes", 'Ironside', 'Public domain in Canada (Ironside died in 1951); SermonIndex.net module'),
    'hole': ("F. B. Hole's commentary", 'Hole', 'Public domain in Canada (Hole died in 1964); SermonIndex.net module'),
    # Added 2026-11-21 from STEM's pages (server.stem): Rossier on the history books, Habakkuk and
    # Zechariah; Dennett on Ezra, Nehemiah, the Songs of Degrees, Daniel, the post-exilic prophets,
    # 2 Timothy, Jude and Revelation.
    'rossier': ("H. L. Rossier's meditations", 'Rossier', stem.ROSSIER_LICENCE),
    'dennett': ("Edward Dennett's expositions", 'Dennett', stem.DENNETT_LICENCE),
    'kingcomments': ('KingComments on the whole Bible', 'KingComments',
                     '© Ger de Koning (kingcomments.com), free non-commercial distribution; CrossWire module'),
    'scofield': ('Scofield Reference Notes (1917)', 'Scofield', 'Public domain (1917); CrossWire module'),
    # More from CrossWire and Xiphos.
    'burkitt': ("Burkitt's Expository Notes on the New Testament", 'Burkitt', 'Public domain (1700–1703); CrossWire module'),
    'lightfoot-talmud': ("John Lightfoot's New Testament from the Talmud and Hebraica", 'Lightfoot (Talmud)',
                         'Public domain (1658–1674); CrossWire module'),
    'peoples-nt': ("B. W. Johnson's People's New Testament", 'Johnson', 'Public domain (1891); CrossWire module'),
    'fourfold-gospel': ('McGarvey and Pendleton: The Fourfold Gospel and Acts', 'McGarvey', 'Public domain (1872–1914); CrossWire module'),
    'family-notes': ('Family Bible Notes (New Testament)', 'Family Notes', 'Public domain (American Tract Society, 1851); CrossWire module'),
    'geneva-notes': ('Geneva Bible notes (1599)', 'Geneva', 'Public domain (1599); CrossWire module'),
    'abbott': ("Abbott's Illustrated New Testament", 'Abbott', 'Public domain (1878); CrossWire module'),
    'kretzmann': ("Kretzmann's Popular Commentary", 'Kretzmann',
                  'Public domain (1921–1924); the Kretzmann Project’s edition, free to copy unaltered; Xiphos module'),
    'augustine': ('Augustine’s commentaries, lectures and homilies', 'Augustine',
                  'Public domain (Nicene and Post-Nicene Fathers translations, 1886–1888); Xiphos module'),
    # unfoldingWord's notes for Bible translators (CC BY-SA 4.0), verse by verse; adapted here, so
    # named without its trademark, as its licence asks of a changed copy.
    'translation-notes': ('Translation Notes for Bible translators', 'Translator notes', UTN_LICENCE),
    # Its questions on each passage, with their answers (server.unfoldingword).
    'translation-questions': ('Translation Questions on each passage', 'Translator questions', unfoldingword.TQ_LICENCE),
    'chrysostom': ('Chrysostom’s homilies', 'Chrysostom',
                   'Public domain (Nicene and Post-Nicene Fathers translations, 1888–1889); Xiphos module'),
    # A modern commentary free to use (server.utley): its Revelation is the 2024 edition (partial
    # preterist/idealist); the 1996 edition (futurist/idealist) is its own source, so the two stay apart.
    'utley': ("Bob Utley's You Can Understand the Bible", 'Utley', utley.LICENCE),
    'utley-revelation-1996': ('Bob Utley on Revelation, 1996 edition (futurist/idealist)', 'Utley (Rev. 1996)', utley.LICENCE),
}
# The commentaries in groups, for the apps' menus (the source_groups table), in this order.
COMMENTARY_GROUPS = [
    ('Study notes', ['tyndale', 'translation-notes', 'translation-questions', 'scofield', 'geneva-notes', 'family-notes', 'peoples-nt', 'abbott']),
    ('Whole Bible', ['matthew-henry', 'jamieson-fausset-brown', 'barnes', 'john-gill', 'adam-clarke', 'wesley', 'poole',
                     'trapp', 'benson', 'ellicott', 'cambridge', 'keil-delitzsch', 'lange', 'kretzmann', 'burkitt', 'utley']),
    ('Preaching and exposition', ['treasury-of-david', 'pulpit', 'expositors-bible', 'biblical-illustrator', 'maclaren',
                                  'simeon', 'morgan']),
    ('Greek New Testament', ['robertson', 'vincent', 'expositors-greek', 'cambridge-greek', 'alford', 'meyer', 'bengel']),
    ('On single books', ['ryle', 'ryle-notes', 'hodge', 'lightfoot-paul', 'godet', 'eadie', 'pink', 'owen-hebrews',
                         'fourfold-gospel', 'utley-revelation-1996']),
    ('Fathers and Reformers', ['catena-aurea', 'augustine', 'chrysostom', 'luther', 'john-calvin', 'lightfoot-talmud']),
    ('Brethren and dispensational', ['darby', 'kelly', 'mackintosh', 'numerical-bible', 'hamilton-smith', 'hole',
                                     'ironside', 'gaebelein', 'kingcomments', 'rossier', 'dennett']),
]
# Commentaries read from CrossWire's SWORD modules when downloaded: complete where the helloao
# feeds have gaps (Henry's Song of Solomon, ten of Clarke's books), and the only source of
# Treasury of David and Barnes. (module zip, path inside it, 12-byte index entries)
SWORD_COMMENTARIES = {
    'treasury-of-david': ('TDavid', 'modules/comments/zcom/tdavid', True),
    'matthew-henry': ('MHC', 'modules/comments/zcom4/mhc', True),
    'barnes': ('Barnes', 'modules/comments/zcom/barnes', False),
    'adam-clarke': ('Clarke', 'modules/comments/zcom/clarke', False),
    'wesley': ('Wesley', 'modules/comments/zcom/wesley', False),
    'luther': ('Luther', 'modules/comments/zcom/luther', False),
    'catena-aurea': ('Catena', 'modules/comments/zcom/catena', False),
    'robertson': ('RWP', 'modules/comments/zcom/rwp', False),
    'burkitt': ('Burkitt', 'modules/comments/zcom/burkitt', False),
    'lightfoot-talmud': ('Lightfoot', 'modules/comments/zcom/lightfoot', False),
    'peoples-nt': ('PNT', 'modules/comments/zcom/pnt', False),
    'fourfold-gospel': ('TFG', 'modules/comments/rawcom/tfg', False),
    'family-notes': ('Family', 'modules/comments/zcom/family', False),
    'geneva-notes': ('Geneva', 'modules/comments/zcom/geneva', False),
    'abbott': ('Abbott', 'modules/comments/zcom/abbott', False),
    'kingcomments': ('KingComments', 'modules/comments/zcom/kingcomments', False),
    'scofield': ('Scofield', 'modules/comments/zcom/scofield', False),
    'kretzmann': ('Xiphos/Kretzmann', 'modules/comments/zcom/kretzmann', False),
    'augustine': ('Xiphos/Augustin', 'modules/comments/rawcom/augustin', False),
    'chrysostom': ('Xiphos/Chrysostom', 'modules/comments/rawcom/chrysostom', False),
}
# SermonIndex.net's modules, under SWORD/SermonIndex: the commentary and its module's name.
SERMONINDEX = {
    'poole': 'sipoole', 'ellicott': 'siellicott', 'cambridge': 'sicambridge', 'pulpit': 'sipulpit',
    'expositors-bible': 'sieb', 'lange': 'silange', 'benson': 'sibenson', 'trapp': 'sitrapp',
    'biblical-illustrator': 'sibi', 'maclaren': 'simaclaren', 'simeon': 'sihomileticae', 'morgan': 'simorgan',
    'expositors-greek': 'siexpgr', 'cambridge-greek': 'sicamgreek', 'alford': 'sialford', 'meyer': 'sihmeyer',
    'bengel': 'signomon', 'hodge': 'sihodge', 'owen-hebrews': 'siowenhebrews', 'lightfoot-paul': 'sijblightfoot',
    'godet': 'sigodet', 'eadie': 'sieadie', 'pink': 'sipink', 'darby': 'sidarbysyn',
    'kelly': 'siwkelly', 'mackintosh': 'sichmnp', 'numerical-bible': 'sinumbible', 'hamilton-smith': 'sihsmith',
    'gaebelein': 'siannbible', 'ironside': 'siiron', 'hole': 'sifbhole',
}
# Modules not read as UTF-8 (server/sword.py's `decode`), each checked against its download: Smith's,
# the ATS's and Lightfoot's .conf name no encoding and their data is cp1252 (0x92 for ’, 0xA0 for a
# no-break space); Barnes's says UTF-8 but holds stray cp1252 bytes. Wesley's and McCheyne's name no
# encoding either but are valid UTF-8, so they stay as they are.
# Lane content-puritans: classic expositions from public-domain scans (server/classic_commentaries.py).
COMMENTARIES.update(classic_commentaries.COMMENTARIES)
# Lane content-free-classics: SermonIndex's commentary pages and the TCP's keyed early printed books.
COMMENTARIES.update(sermonindex_commentaries.COMMENTARIES)
COMMENTARIES.update(tcp_commentaries.COMMENTARIES)
SWORD_ENCODING = {'smith': 'cp1252', 'ats': 'cp1252', 'lightfoot-talmud': 'cp1252', 'barnes': 'utf-8+cp1252'}
for _cid, _module in SERMONINDEX.items():
    SWORD_COMMENTARIES[_cid] = (f'SermonIndex/{_module}', f'modules/comments/zcom/{_module}', False)
# Barnes's Old Testament, from SermonIndex's module (its New Testament is a modernized text, "Every
# person's" for Barnes's "Every man's", so CrossWire's stays for that).
SWORD_OLD_TESTAMENT = {'barnes': ('SermonIndex/sibarnes', 'modules/comments/zcom/sibarnes', False)}
# Modules whose index points later verses back at an earlier chapter's text: Wesley's notes spill
# over a chapter heading onto the next chapter's first verses, and Luther's module repeats a
# placeholder and each book's preface on every chapter. Each text is kept where it first appears.
SWORD_FIRST_ONLY = {'wesley', 'luther', 'catena-aurea'}
# Modules whose book headings hold real introductions (Luther's prefaces, "Preface to Romans";
# Robertson's "By way of introduction").
SWORD_BOOK_INTROS = {'luther', 'robertson'}
# Books a commentary's source holds nothing for, checked at the source (README › gaps): the Free Use
# Bible API's Keil & Delitzsch has empty Song of Solomon chapters and no other source here has it;
# CrossWire's Family Bible Notes and People's New Testament (2001) hold nothing for Philemon.
KNOWN_GAPS = {'keil-delitzsch': ['Song of Solomon'], 'family-notes': ['Philemon'], 'peoples-nt': ['Philemon']}
# The same feed cuts long book introductions at exactly 32,767 characters (one fewer once trailing
# space goes); longer ones from other sources (Darby's, Utley's) are whole.
FEED_CUT = 32766
LUTHER_PLACEHOLDER = 'No Commentary on these verses is yet included'
# Modules whose index marks only where each section starts (the Catena's "Ver. 3-6."); Henry's
# module already points every verse of a section at it.
SWORD_SECTIONS = {'catena-aurea',
                  # SermonIndex's works written in sections, with a few entries a chapter and no ranges marked.
                  'pulpit', 'expositors-bible', 'lange', 'maclaren', 'simeon', 'morgan', 'pink', 'darby',
                  'kelly', 'mackintosh', 'numerical-bible', 'hamilton-smith', 'gaebelein', 'ironside', 'hole'}
# Commentaries read from LaParola's own pages (server.laparola), which have no SWORD module: the
# folder under LaParola/ and the books its pages cover.
LAPAROLA_COMMENTARIES = {'vincent': ('vincentsws', BOOKS[39:])}
FATHERS_ATTRIBUTION = ('Church fathers by verse from the Historical Christian Faith Commentaries Database '
                       '(public-domain dedication); only excerpts from public-domain sources are loaded')
# Sources whose texts are public domain; the database's other excerpts (unlinked, or from modern
# anthologies) are fair-use quotations of copyrighted translations and are left out.
FATHER_SOURCES = ('historicalchristian.faith/', 'newadvent.org/', 'ccel.org/', 'archive.org/', 'gutenberg.ca/',
                  'earlychristianwritings.com/', 'tertullian.org/', 'sacred-texts.com/', 'roger-pearse.com/')
TOPICS = {'nave': ("Nave's Topical Bible", 'Public domain (1896); CCEL edition'),
          'torrey': ("Torrey's New Topical Textbook", 'Public domain (1897); CCEL edition')}
CREEDS_ATTRIBUTION = 'Creeds, confessions and catechisms from Creeds.json (Unlicense; public-domain texts)'
# Creeds.json's documents that are still under copyright (its README) are left out.
CREEDS_LEFT_OUT = {'chicago_statement_on_biblical_inerrancy', 'christ_hymn_of_colossians', 'christ_hymn_of_philippians',
                   'christian_shema', 'confession_of_peter', 'helvetic_consensus', 'savoy_declaration', 'shema_yisrael'}
DEVOTIONAL = ('spurgeon', "Spurgeon's Morning and Evening", 'Public domain (1865); CCEL edition')
PARALLELS_ATTRIBUTION = 'Parallel passages from the UBS Paratext Parallel Passages Database, © United Bible Societies, CC BY-SA 4.0'
SENSES_ATTRIBUTION = {'G': 'UBS Dictionary of the Greek New Testament (Louw–Nida semantic domains), © United Bible Societies, CC BY-SA 4.0',
                      'H': 'UBS Dictionary of Biblical Hebrew (SDBH), © United Bible Societies, CC BY-SA 4.0'}

SCHEMA = '''
CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
-- What a commentary's source as loaded lacks, so the app says it (lane Data honest): "book", nothing
-- for the book at all; "introduction", the book's introduction cut short by its source.
CREATE TABLE gaps(source TEXT, book TEXT, kind TEXT);
CREATE TABLE source_groups(source TEXT PRIMARY KEY, grp TEXT, grp_ord INTEGER);
CREATE TABLE article_strongs(article INTEGER, strong TEXT);
CREATE TABLE lexicon(source TEXT, strong TEXT, headword TEXT, text TEXT);
CREATE INDEX lexicon_by_strong ON lexicon(strong);
CREATE INDEX article_strongs_by_strong ON article_strongs(strong);
CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT,
  PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
CREATE TABLE intros(source TEXT, book TEXT, text TEXT, PRIMARY KEY(source, book));
CREATE TABLE chapter_intros(source TEXT, book TEXT, chapter INTEGER, text TEXT, PRIMARY KEY(source, book, chapter));
CREATE TABLE articles(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, text TEXT, refs INTEGER);
CREATE TABLE article_refs(article INTEGER, book TEXT, start INTEGER, finish INTEGER, main INTEGER DEFAULT 0);
CREATE TABLE daily_light(day TEXT, time TEXT, refs TEXT, PRIMARY KEY(day, time));
CREATE TABLE reading_calendar(plan TEXT, day TEXT, readings TEXT, PRIMARY KEY(plan, day));
CREATE TABLE fathers(name TEXT PRIMARY KEY, year INTEGER, category TEXT, wiki TEXT);
CREATE TABLE father_comments(id INTEGER PRIMARY KEY, father TEXT, book TEXT, start INTEGER, finish INTEGER,
  year INTEGER, text TEXT, title TEXT, url TEXT, note TEXT);
-- about: a topic's short definition, where its index gives one (Manser's).
CREATE TABLE topics(id INTEGER PRIMARY KEY, source TEXT, name TEXT, refs INTEGER, about TEXT);
CREATE TABLE topic_refs(topic INTEGER, ord INTEGER, heading TEXT, level INTEGER, book TEXT, start INTEGER, finish INTEGER);
CREATE TABLE creeds(id TEXT PRIMARY KEY, title TEXT, year TEXT, format TEXT, authors TEXT, items INTEGER);
CREATE TABLE creed_items(creed TEXT, ord INTEGER, label TEXT, title TEXT, question TEXT, text TEXT, PRIMARY KEY(creed, ord));
CREATE TABLE creed_proofs(creed TEXT, item INTEGER, book TEXT, start INTEGER, finish INTEGER);
CREATE TABLE devotional(source TEXT, day TEXT, time TEXT, title TEXT, quote TEXT, book TEXT, start INTEGER,
  finish INTEGER, text TEXT, PRIMARY KEY(source, day, time));
CREATE TABLE parallels(grp INTEGER, book TEXT, start INTEGER, finish INTEGER);
-- Where the New Testament uses the Old (lane used-in-the-nt): Beale and Carson's pairs and UBS's OT/NT sets;
-- `section` is the book's section (books.sqlite3 sections.ord) discussing it, -1 for UBS's.
CREATE TABLE nt_uses(nt_book TEXT, nt_start INTEGER, nt_finish INTEGER, ot_book TEXT, ot_start INTEGER, ot_finish INTEGER,
  source TEXT, section INTEGER);
CREATE TABLE senses(strong TEXT, language TEXT, lemma TEXT, ord INTEGER, code TEXT, domains TEXT, definition TEXT,
  glosses TEXT, comments TEXT, refs TEXT, machine INTEGER);
CREATE TABLE domains(language TEXT, code TEXT, label TEXT, description TEXT, PRIMARY KEY(language, code));
CREATE TABLE domain_words(language TEXT, code TEXT, strong TEXT, lemma TEXT, gloss TEXT);
'''
INDEXES = '''
CREATE INDEX comments_at ON comments(book, chapter, verse);
CREATE INDEX comments_by_source ON comments(source, book, chapter, verse, last);
CREATE INDEX article_refs_at ON article_refs(book, start);
CREATE INDEX article_refs_article ON article_refs(article);
CREATE INDEX articles_title ON articles(title COLLATE NOCASE);
CREATE VIRTUAL TABLE articles_fts USING fts5(title, text, content='articles', content_rowid='id', tokenize='porter unicode61');
INSERT INTO articles_fts(articles_fts) VALUES('rebuild');
INSERT INTO articles_fts(articles_fts) VALUES('optimize');
CREATE VIRTUAL TABLE creeds_fts USING fts5(creed UNINDEXED, ord UNINDEXED, question, text, tokenize='porter unicode61');
INSERT INTO creeds_fts SELECT creed, ord, question, text FROM creed_items;
INSERT INTO creeds_fts(creeds_fts) VALUES('optimize');
CREATE INDEX father_comments_at ON father_comments(book, start);
CREATE INDEX topic_refs_at ON topic_refs(book, start);
CREATE INDEX topic_refs_topic ON topic_refs(topic, ord);
CREATE INDEX topics_name ON topics(name COLLATE NOCASE);
CREATE INDEX creed_proofs_at ON creed_proofs(book, start);
CREATE INDEX creed_proofs_creed ON creed_proofs(creed);
CREATE INDEX parallels_at ON parallels(book, start);
CREATE INDEX parallels_grp ON parallels(grp);
CREATE INDEX nt_uses_nt ON nt_uses(nt_book, nt_start);
CREATE INDEX nt_uses_ot ON nt_uses(ot_book, ot_start);
CREATE INDEX senses_strong ON senses(strong);
CREATE INDEX domain_words_code ON domain_words(language, code);
'''


def database(home):
    return Path(home) / 'library.sqlite3'


def installed(home):
    return database(home).exists()


def position(chapter, verse):
    """A verse as one sortable number (Romans 8:28 -> 8028), so ranges compare in one step."""
    return int(chapter) * 1000 + int(verse)


def unposition(value):
    return divmod(int(value), 1000)


def plain(text):
    """ThML or HTML fragments as plain text."""
    text = re.sub(r'<br\s*/?>', '\n', text or '', flags=re.I)
    text = re.sub(r'<[^>]+>', '', text)
    text = html.unescape(text)
    return re.sub(r'[ \t\r\f\v]+', ' ', text).strip()


def osis_range(ref):
    """`Bible:Exod.6.16-Exod.6.20`, `Rom.8.28`, `Gen.15` -> (book, start, finish), or None.
    A whole chapter runs to verse 999; a span into another book stops at its first chapter's end."""
    ref = ref.replace('Bible:', '').strip()
    first, _, last = ref.partition('-')

    def one(part, default_verse):
        bits = part.split('.')
        if not bits or bits[0] not in OSIS or not all(b.isdigit() for b in bits[1:]) or len(bits) < 2:
            return None
        verse = int(bits[2]) if len(bits) > 2 else default_verse
        return OSIS[bits[0]], int(bits[1]), verse

    a = one(first, 1)
    if not a:
        return None
    b = one(last, 999) if last else (a if len(first.split('.')) > 2 else (a[0], a[1], 999))
    if not b or b[0] != a[0]:
        b = (a[0], a[1], 999)
    start, finish = position(a[1], a[2]), position(b[1], b[2])
    return (a[0], start, finish) if finish >= start else None


# ---------------------------------------------------------------- loading


def flatten(content, notes=None):
    """A HelloAO verse's content (strings, poem lines, footnote markers) as plain text."""
    parts = []
    for item in content:
        if isinstance(item, str):
            parts.append(item)
        elif isinstance(item, dict):
            if 'text' in item:
                parts.append(item['text'])
            elif 'noteId' in item and notes is not None:
                notes.append(item['noteId'])
    return re.sub(r'\s+', ' ', ' '.join(parts)).strip()


def load_translations(db, folder, log):
    count = 0
    for order, (tid, (name, short, licence)) in enumerate(TRANSLATIONS.items()):
        path = folder / 'HelloAO' / 'translations' / f'{tid}.json'
        if not path.exists():
            continue
        data = json.loads(path.read_text(encoding='utf-8'))
        rows = {}
        for book in data['books']:
            title = BY_USFM.get(book['id'])
            if not title:
                continue
            for wrapper in book['chapters']:
                chapter = wrapper['chapter']
                number = chapter['number']
                footnotes = {f['noteId']: f['text'] for f in chapter.get('footnotes', [])}
                heading = []
                for item in chapter['content']:
                    kind = item.get('type')
                    if kind in ('heading', 'hebrew_subtitle'):
                        heading.append(flatten(item.get('content', [])))
                    elif kind == 'verse':
                        ids = []
                        text = flatten(item.get('content', []), ids)
                        key = (title, number, item['number'])
                        if key in rows:  # a verse continued after a heading
                            old = rows[key]
                            rows[key] = (old[0] + ' ' + text, old[1], old[2] + [footnotes[i] for i in ids if i in footnotes])
                        else:
                            rows[key] = (text, '\n'.join(h for h in heading if h) or None,
                                         [footnotes[i] for i in ids if i in footnotes])
                        heading = []
        db.executemany('INSERT INTO bible VALUES(?,?,?,?,?,?,?)',
                       [(short, *k, t, h, json.dumps(n) if n else None) for k, (t, h, n) in rows.items()])
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (short, 'translation', name, short, licence, len(rows), order))
        log(f'{name}: {len(rows):,} verses')
        count += 1
    return count


def kjv_counts(folder):
    """{book: [verses in chapter 1, 2, …]} from the KJV downloaded with the translations, checked
    against the standard 31,102 verses; None when it isn't there."""
    path = Path(folder) / 'HelloAO' / 'translations' / 'eng_kjv.json'
    if not path.exists():
        return None
    counts = {}
    for book in json.loads(path.read_text(encoding='utf-8'))['books']:
        title = BY_USFM.get(book['id'])
        if title:
            counts[title] = [max(i['number'] for i in c['chapter']['content'] if i['type'] == 'verse') for c in book['chapters']]
    if len(counts) != 66 or sum(map(sum, counts.values())) != 31102:
        return None
    return counts


def kjv_layouts(folder):
    """SWORD's verse positions (KJV versification), from the KJV's chapter and verse counts."""
    counts = kjv_counts(folder)
    if not counts:
        return None
    return (sword.verse_layout([(b, counts[b]) for b in BOOKS[:39]]),
            sword.verse_layout([(b, counts[b]) for b in BOOKS[39:]]))


TD_MARKER = re.compile(r'<hi type="bold">\s*(?:Verses?|Ver\.)\s*(\d+)(?:\s*(?:[-–,]|and|to)\s*(\d+))*\.?\s*</hi>')
TD_PARTS = [('exposition', 'Exposition'), ('notes', 'Explanatory notes and quaint sayings'), ('hints', 'Hints to the village preacher')]


def split_treasury(markup):
    """One psalm of the Treasury of David as (overview, {(first, last): text}): its overview and
    whole-psalm notes, then for each verse its exposition, notes and quaint sayings, and hints."""
    sections = {'overview': [], 'exposition': [], 'notes': [], 'hints': []}
    current = 'overview'
    for piece in re.split(r'(<title[^>]*>.*?</title>)', markup, flags=re.S):
        m = re.match(r'<title[^>]*>(.*?)</title>', piece, re.S)
        if not m:
            sections[current].append(piece)
            continue
        name = sword.plain(m[1]).upper()
        current = ('exposition' if name.startswith('EXPOSITION') else 'notes' if name.startswith('EXPLANATORY')
                   else 'hints' if name.startswith('HINTS') else 'overview' if current == 'overview' else current)
        rest = re.sub(r'^\s*(?:HINTS TO (?:THE VILLAGE )?PREACHERS?\.?)', '', m[1])
        if current == 'overview' and name and not name.endswith('OVERVIEW'):
            sections[current].append(f'\n\n{name.title().rstrip(".")}\n\n')
        elif rest.strip() and current == 'hints':
            sections[current].append(rest)
    overview = [sword.plain(''.join(sections['overview']))]
    verses = {}
    for key, title in TD_PARTS:
        pieces = TD_MARKER.split(''.join(sections[key]))
        # re.split with two groups: [before, first, last, body, first, last, body, …]
        whole = sword.plain(pieces[0])
        if whole:
            overview.append(f'{title} (whole psalm)\n\n{whole}')
        for i in range(1, len(pieces) - 2, 3):
            first = int(pieces[i])
            last = int(pieces[i + 1]) if pieces[i + 1] else first
            body = sword.plain(pieces[i + 2])
            if body:
                verses.setdefault((first, max(first, last)), {}).setdefault(title, []).append(body)
    out = {}
    for span, parts in verses.items():
        out[span] = '\n\n'.join(f'{title}\n\n' + '\n\n'.join(bodies) for title, bodies in
                                 sorted(parts.items(), key=lambda p: [t for _, t in TD_PARTS].index(p[0])))
    return '\n\n'.join(x for x in overview if x), out


def sword_commentary(folder, cid, layouts):
    """(rows, chapter introductions, book introductions) from a SWORD commentary module, or None
    if not downloaded."""
    zip_name, inner, wide = SWORD_COMMENTARIES[cid]
    path = folder / 'SWORD' / f'{zip_name}.zip'
    if not path.exists() or not layouts:
        return None
    # (zip, path inside it, wide index, testaments, SermonIndex's text): the module, and for
    # Barnes the Old Testament from a second one.
    modules = [(path, inner, wide, ('ot', 'nt'), cid in SERMONINDEX)]
    if cid in SWORD_OLD_TESTAMENT:
        other, other_inner, other_wide = SWORD_OLD_TESTAMENT[cid]
        if (folder / 'SWORD' / f'{other}.zip').exists():
            modules.append((folder / 'SWORD' / f'{other}.zip', other_inner, other_wide, ('ot',), True))
    kjv = kjv_texts(folder) if any(m[4] for m in modules) else {}
    rows, chapters, books, seen = [], {}, {}, set()
    for path, inner, wide, testaments, sermonindex in modules:
        rows_, chapters_, books_ = sword_module(path, inner, wide, testaments, sermonindex, cid, layouts, kjv, seen)
        rows += rows_
        chapters.update(chapters_)
        for b, t in books_.items():
            books.setdefault(b, t)
    if cid in SWORD_SECTIONS:
        rows = run_to_next(rows)
    return rows, chapters, books


def utn_text(note, titles=None):
    """A translation note's markdown as plain text: its escaped line breaks as breaks, headings,
    bold and links as their words, and a bare link to Translation Academy or Translation Words
    (`[[rc://*/ta/man/translate/figs-metaphor]]`) as the title of the article it points to
    ("Metaphor"; `titles` from server.unfoldingword, else the article's id)."""
    text = note.replace('\\n', '\n').replace('<br>', '\n')
    text = re.sub(r'\[\[(rc://[^\]]+)\]\]', lambda m: unfoldingword.link_title(m[1], titles or {}) or m[0], text)
    text = re.sub(r'\[([^\]]*)\]\((?:rc://|\.\./|\./|https?://)[^)]*\)', r'\1', text)
    text = re.sub(r'^#+\s*', '', text, flags=re.M)
    text = text.replace('**', '').replace('__', '')
    return re.sub(r'\n{3,}', '\n\n', text).strip()


def translation_notes(folder):
    """(rows, chapter introductions, book introductions) from unfoldingWord's Translation Notes,
    one TSV a book: each verse's notes joined, each opening with the Greek or Hebrew it explains."""
    rows, chapters, books = [], {}, {}
    titles = unfoldingword.titles(folder)
    for code in USFM:
        path = folder / 'unfoldingWord' / f'tn_{code}.tsv'
        book = BY_USFM.get(code)
        if not path.exists() or not book:
            continue
        notes = {}
        for line in path.read_text(encoding='utf-8').splitlines()[1:]:
            cells = line.split('\t')
            if len(cells) < 7:
                continue
            ref, quote, note = cells[0], cells[4].strip(), utn_text(cells[6], titles)
            if not note:
                continue
            where, _, what = ref.partition(':')
            if what == 'intro':
                if where == 'front':
                    books[book] = note
                elif where.isdigit():
                    chapters[(book, int(where))] = note
                continue
            m = re.fullmatch(r'(\d+)[-–]?(\d+)?', what)
            if not where.isdigit() or not m:
                continue
            key = (int(where), int(m[1]), int(m[2] or m[1]))
            notes.setdefault(key, []).append(f'{quote}: {note}' if quote and quote != 'General Information:' else note)
        rows += [('translation-notes', book, c, v, last, '\n\n'.join(n)) for (c, v, last), n in sorted(notes.items())]
    return rows, chapters, books


def sermonindex_text(markup, book, chapter, verse, kjv):
    """SermonIndex's module text as plain paragraphs: its <br/> separate paragraphs, a space its
    conversion left after an apostrophe ("world’ s") is closed up, and an opening copy of the KJV
    verse ("Genesis 1:1 In the beginning God created…", Trapp's and the Illustrator's) is left out."""
    text = sword.plain(re.sub(r'<br\s*/?>', '\n\n', markup))
    text = re.sub(r"(\w)’ (s|t|ll|re|ve|d|m)\b", r'\1’\2', text)
    first, _, rest = text.partition('\n\n')
    # Simeon's discourses open with their number (": 1610").
    text = re.sub(r'^: (\d+)\n\n', r'Discourse \1\n\n', text)
    # "Genesis 1:1 In the beginning…", or "16 For God so loved…" (Trapp's New Testament).
    head = re.match(r'^(?:(?:[1-3] )?[A-Z][A-Za-z]+(?: of [A-Z][a-z]+)? (\d+):)?(\d+)\b[.:]?\s*', first)
    if head and rest and int(head[1] or chapter) == chapter and int(head[2]) == verse and (book, chapter, verse) in kjv:
        said, written = re.findall(r'[a-z]+', first[head.end():].lower()), re.findall(r'[a-z]+', kjv[(book, chapter, verse)].lower())
        if said and difflib.SequenceMatcher(None, said, written, autojunk=False).ratio() >= 0.75 and len(said) <= 1.5 * len(written):
            text = rest
    return text


@functools.cache
def _kjv_texts(path):
    out = {}
    for book in json.loads(Path(path).read_text(encoding='utf-8'))['books']:
        title = BY_USFM.get(book['id'])
        for chapter in book['chapters'] if title else []:
            for item in chapter['chapter']['content']:
                if item.get('type') == 'verse':
                    words = ' '.join(p if isinstance(p, str) else p.get('text', '') for p in item.get('content', []) if isinstance(p, (str, dict)))
                    out[(title, chapter['chapter']['number'], item['number'])] = words
    return out


def kjv_texts(folder):
    """{(book, chapter, verse): KJV text}, from the KJV downloaded with the translations."""
    path = Path(folder) / 'HelloAO' / 'translations' / 'eng_kjv.json'
    return _kjv_texts(str(path)) if path.exists() else {}


def only_replaced(old, new):
    """Whether `new` is `old` with only its U+FFFD put right: the same length, every other letter the
    same (the app's ReplacementMatch), so every offset into it holds."""
    return len(old) == len(new) and all(o == n or o == '\ufffd' for o, n in zip(old, new))


def redecoded(folder, testament, layout, wide, cid, finish=sword.plain):
    """A commentary module's entries in its own encoding (SWORD_ENCODING). An entry keeps its old
    reading unless its words as kept (`finish`: the text the library stores from the markup) differ
    only where the old reading had U+FFFD, so a page's offsets (his notes, marks and ink on it) hold."""
    encoding = SWORD_ENCODING.get(cid, 'utf-8')
    entries = sword.read_commentary(folder, testament, layout, wide, encoding)
    if encoding == 'utf-8':
        return entries
    before = sword.read_commentary(folder, testament, layout, wide)
    return [new if only_replaced(finish(old[:4], old[4]), finish(new[:4], new[4])) else old for new, old in zip(entries, before)]


def sword_module(path, inner, wide, testaments, sermonindex, cid, layouts, kjv, seen):
    rows, chapters, books = [], {}, {}
    with tempfile.TemporaryDirectory() as temp:
        with zipfile.ZipFile(path) as archive:
            archive.extractall(temp)
        for testament, layout in zip(('ot', 'nt'), layouts):
            if testament not in testaments:
                continue
            def stored(where, markup):
                book, chapter, verse, _ = where
                return sermonindex_text(markup, book, chapter, verse, kjv) if sermonindex else sword.plain(markup)
            for book, chapter, verse, last, markup in redecoded(Path(temp) / inner, testament, layout, wide, cid, stored):
                if cid in SWORD_FIRST_ONLY:
                    if markup in seen:
                        continue
                    seen.add(markup)
                if cid == 'luther':
                    if LUTHER_PLACEHOLDER in markup:
                        continue
                    # The module's own notes on how it split a sermon between verses ("[[The electronic version…]]").
                    markup = re.sub(r'\[\[.*?\]\]', '', markup, flags=re.S)
                if cid == 'robertson':
                    markup = robertson_greek(markup)
                if chapter == 0:
                    text = sword.plain(markup) if cid in SWORD_BOOK_INTROS else ''
                    if text:
                        books.setdefault(book, text)
                    continue
                if cid == 'treasury-of-david':
                    overview, verses = split_treasury(markup)
                    if overview:
                        chapters[(book, chapter)] = overview
                    rows.extend((cid, book, chapter, a, b, t) for (a, b), t in sorted(verses.items()))
                    continue
                text = sermonindex_text(markup, book, chapter, verse, kjv) if sermonindex else sword.plain(markup)
                if cid == 'fourfold-gospel':
                    text = re.sub(r'#(?:[1-3] ?)?[A-Z][a-z]+ \d+:\d+(?:[-–]\d+)?\|\s*', '', text).strip()
                # Augustine's and Chrysostom's modules fill what they don't cover with a placeholder.
                if not text or re.match(r'This (?:module only contains|verse does not contain)', text):
                    continue
                if verse == 0:
                    chapters[(book, chapter)] = text
                else:
                    rows.append((cid, book, chapter, verse, last, text))
    return rows, chapters, books


def robertson_greek(markup):
    """Robertson's Greek as the module's electronic text has it (no accents), with two of its
    encoding marks read: a Latin H before a vowel is a capital with a rough breathing ("Hηρωιδου",
    Ἡρωιδου), and a stray "Â" inside a word is dropped. Letters the text lost stay lost."""
    def greek(m):
        text = m[2].replace('\u00c2', '')
        text = re.sub(r'(?<![\u0370-\u03ff\u1f00-\u1fff])H([αεηιουωΑΕΗΙΟΥΩ])',
                      lambda v: unicodedata.normalize('NFC', v[1].upper() + '\u0314'), text)
        return m[1] + text + m[3]
    return re.sub(r'(<foreign xml:lang="grc">)(.*?)(</foreign>)', greek, markup, flags=re.S)


def laparola_commentary(folder, cid):
    """Rows for the comments table from LaParola's pages, or None if not downloaded."""
    name, books = LAPAROLA_COMMENTARIES[cid]
    path = folder / 'LaParola' / name
    if not (path / 'info.json').exists():
        return None
    return [(cid, *row) for row in laparola.read_commentary(path, books)]


def run_to_next(rows):
    """A sectioned commentary's entries each run to the verse before the next one (the last to the
    chapter's end), where the module's index marks only where each section starts."""
    out = []
    for i, (cid, book, chapter, verse, last, text) in enumerate(rows):
        after = rows[i + 1] if i + 1 < len(rows) else None
        if after and after[1] == book and after[2] == chapter:
            last = max(last, after[3] - 1)
        elif last == verse:
            last = 999
        out.append((cid, book, chapter, verse, last, text))
    return out


TYNDALE_BOOKS = {**OSIS, 'Pr': 'Proverbs', 'Jon': 'Jonah', 'Hagg': 'Haggai', '1Thes': '1 Thessalonians',
                 '2Thes': '2 Thessalonians', '1Jn': '1 John', '2Jn': '2 John', '3Jn': '3 John'}
TYNDALE_REF = re.compile(r'^(I{1,3}(?=[A-Z])|[1-3])?([A-Za-z]+)\.(\d+)(?:\.(\d+))?(?:-(\d+)(?:\.(\d+))?)?$')
TYNDALE_NOTES = 'Tyndale Open Study Notes'


def tyndale_range(ref):
    """Tyndale's references (`Gen.1.1-2.3`, `Rom.8.28-30`, `ISam.3.1`, `Pr.8.22`) as (book, start, finish)."""
    m = TYNDALE_REF.match((ref or '').strip())
    if not m:
        return None
    number = {'I': '1', 'II': '2', 'III': '3'}.get(m[1], m[1] or '')
    book = TYNDALE_BOOKS.get(number + m[2])
    if not book:
        return None
    c1 = int(m[3])
    v1 = int(m[4]) if m[4] else 1
    if m[5] and m[6]:
        c2, v2 = int(m[5]), int(m[6])
    elif m[5]:
        c2, v2 = (c1, int(m[5])) if m[4] else (int(m[5]), 999)
    else:
        c2, v2 = c1, (v1 if m[4] else 999)
    start, finish = position(c1, v1), position(c2, v2)
    return book, start, max(start, finish)


def tyndale_items(text):
    """(name, title, refs, body markup) for each <item> of a Tyndale XML file."""
    for m in re.finditer(r'<item\b([^>]*)>(.*?)</item>', text, re.S):
        name = re.search(r'\bname="([^"]*)"', m[1])
        kind = re.search(r'\btypename="([^"]*)"', m[1])
        title = re.search(r'<title>(.*?)</title>', m[2], re.S)
        refs = re.search(r'<refs>(.*?)</refs>', m[2], re.S)
        body = re.search(r'<body>(.*?)</body>', m[2], re.S)
        yield (name[1] if name else '', kind[1] if kind else '', plain(title[1]) if title else '',
               refs[1].strip() if refs else '', body[1] if body else '')


def tyndale_text(markup):
    """A Tyndale body as plain paragraphs, its title paragraph left out (the card shows it)."""
    markup = re.sub(r'<p class="(?:[^"]*-title|h1)"[^>]*>.*?</p>', '', markup, flags=re.S)
    return sword.plain(markup)


def tyndale_notes(folder):
    """Tyndale's official study notes, when downloaded: (comment rows, book introductions). A
    note on a passage running over chapters is kept on each chapter it covers."""
    path = folder / 'Tyndale' / 'tyndale_open-studynotes.zip'
    if not path.exists():
        return None
    with zipfile.ZipFile(path) as archive:
        read = lambda name: archive.read(f'Tyndale Open Study Notes/{name}.xml').decode('utf-8')
        notes, intros = read('StudyNotes'), read('BookIntros')
    rows = []
    for name, kind, _, refs, body in tyndale_items(notes):
        found = tyndale_range(refs or name)
        text = tyndale_text(body)
        if not found or not text:
            continue
        book, start, finish = found
        (c1, v1), (c2, v2) = unposition(start), unposition(finish)
        for c in range(c1, min(c2, c1 + 30) + 1):
            rows.append(('tyndale', book, c, v1 if c == c1 else 1, v2 if c == c2 else 999, text))
    books = {}
    for name, kind, title, refs, body in tyndale_items(intros):
        found = tyndale_range(refs) or tyndale_range(f'{name}.1')
        if found and found[0] not in books:
            books[found[0]] = tyndale_text(body)
    return rows, books


def load_tyndale_articles(db, folder, log):
    """Tyndale's profiles and theme articles (from the study notes) and the Tyndale Open Bible
    Dictionary, as articles beside the ISBE and Smith's. A profile's or theme's own passage is kept
    as its primary reference, so it can show beside that passage's study notes."""
    count = 0
    parts = []
    notes = folder / 'Tyndale' / 'tyndale_open-studynotes.zip'
    if notes.exists():
        with zipfile.ZipFile(notes) as archive:
            for name, sid, label in [('Profiles', 'tyndale-profiles', 'Tyndale profiles'),
                                     ('ThemeNotes', 'tyndale-themes', 'Tyndale theme articles')]:
                parts.append((sid, label, archive.read(f'Tyndale Open Study Notes/{name}.xml').decode('utf-8')))
    dictionary = folder / 'Tyndale' / 'TyndaleOpenBibleDictionary.zip'
    if dictionary.exists():
        with zipfile.ZipFile(dictionary) as archive:
            text = ''.join(archive.read(n).decode('utf-8') for n in sorted(archive.namelist()) if n.startswith('Articles/'))
        parts.append(('tyndale-dictionary', 'Tyndale Open Bible Dictionary', text))
    for order, (sid, label, text) in enumerate(parts):
        articles = refs = 0
        for name, kind, title, primary, body in tyndale_items(text):
            if kind not in ('Profile', 'ThemeNote', 'Article') or not title:
                continue
            content = tyndale_text(body)
            if not content:
                continue
            spans = [tyndale_range(r) for r in primary.split(';')] if primary else []
            spans = [s for s in spans if s]
            cited = [tyndale_range(r) for r in re.findall(r'\?bref=([^"&]+)', body)]
            cited = [c for c in dict.fromkeys(cited) if c and c not in spans]
            cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                             (sid, name, ' '.join(title.replace('*', '').split()).replace(' ,', ','), content, len(spans) + len(cited)))
            db.executemany('INSERT INTO article_refs VALUES(?,?,?,?,?)',
                           [(cur.lastrowid, *s, 1) for s in spans] + [(cur.lastrowid, *c, 0) for c in cited])
            articles += 1
            refs += len(spans) + len(cited)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'dictionary', label, 'Tyndale',
                                                                 'Tyndale House Publishers, CC BY-SA 4.0', articles, -3 + order))
        log(f'{label}: {articles:,} articles, {refs:,} references')
        count += 1
    return count


# Calvin's CCEL text gives its few Greek quotations in the Symbol-font transliteration of the
# printed edition: Latin letters for Greek (v the final sigma, inside a word the στ ligature),
# then marks after the letter: > acute, < grave, + = circumflex, ` diaeresis, | iota subscript,
# j smooth and J rough breathing, ] [ smooth and rough with acute, } smooth with grave, { rough
# with acute, % rough with acute on the capital after it; a lone j is an elided vowel.
SYMBOL_LETTERS = dict(zip('abcdefghiklmnopqrstuwxyzABCDEFGHIKLMNOPQRSTUWXYZ',
                          'αβχδεφγηικλμνοπθρστυωξψζΑΒΧΔΕΦΓΗΙΚΛΜΝΟΠΘΡΣΤΥΩΞΨΖ'))
SYMBOL_MARKS = {'>': '\u0301', '<': '\u0300', '+': '\u0342', '=': '\u0342', '|': '\u0345', '`': '\u0308',
                'j': '\u0313', 'J': '\u0314', ']': '\u0313\u0301', '[': '\u0314\u0301', '}': '\u0313\u0300',
                '{': '\u0314\u0301'}
# The quotations as they appear in Calvin (four in all); only these exact passages are converted,
# so ordinary English around them is never touched.
CALVIN_GREEK = [
    "%Os tiv de< pro<v tu>rannon ejmporeu>etai, Kei>nou ojti< dou>lov, ka}n ejleu>qerov mo>lh",
    "Pa>ntwn me<n mh< funai ejpicqoni>oisin a]riston, Mhd j ejsidein aujgav ojxe>ov hjeli>v. Fu>nta d j o[pwv w]kiva "
    "pu>lav aji`>daw perhsai Kai< kei+sqai pollh<n ghn ejpamhsa>menon.",
    "Tlw>sshv peri>pato>v ejstin ajdolesci>a.",
    "Ti>v su< pe>leiv kai< Cristo<v ajni>acen, o{tti par uJmin Ex ajrchv ajo>rizon e]cwn nh>riqma dika>zein Kai< lale>ein",
]


def symbol_greek(text):
    """Greek in Unicode from the Symbol-font transliteration above; the marks as printed, nothing added."""
    out, pending = [], ''
    for i, ch in enumerate(text):
        after = text[i + 1] if i + 1 < len(text) else ' '
        if ch == '%':
            pending = '\u0314\u0301'
        elif ch == 'j' and (i == 0 or text[i - 1] == ' ') and after == ' ':
            out.append('’')
        elif ch in SYMBOL_MARKS and out and unicodedata.category(out[-1][0])[0] == 'L':
            out[-1] += SYMBOL_MARKS[ch]
        elif ch == 'v':
            out.append('στ' if after.isalpha() or after in SYMBOL_MARKS else 'ς')
        elif ch in SYMBOL_LETTERS:
            out.append(SYMBOL_LETTERS[ch] + pending)
            pending = ''
        else:
            out.append(ch)
    greek = unicodedata.normalize('NFC', ''.join(out)).replace(' ’', '’')
    return re.sub(r'σ\b', 'ς', greek)


def load_commentaries(db, folder, log):
    count = 0
    layouts = kjv_layouts(folder)
    from_ryle = {}
    for row in ryle.read(folder, kjv_counts(folder)):
        from_ryle.setdefault(row[0], []).append(row)
    numbers = {b: len(c) for b, c in (kjv_counts(folder) or {}).items()}
    counts = [(b, numbers.get(b, 150)) for b in BOOKS]
    for order, (cid, (name, short, licence)) in enumerate(COMMENTARIES.items()):
        path = folder / 'HelloAO' / 'commentaries' / f'{cid}.json'
        rows, intros, chapters = [], {}, {}
        data = json.loads(path.read_text(encoding='utf-8')) if path.exists() else None
        if data:
            for book in data['books']:
                title = BY_USFM.get(book['id'])
                if title and book.get('introduction') and title not in intros:
                    intros[title] = book['introduction'].strip()
        from_sword = sword_commentary(folder, cid, layouts) if cid in SWORD_COMMENTARIES else None
        official = tyndale_notes(folder) if cid == 'tyndale' else None
        from_laparola = laparola_commentary(folder, cid) if cid in LAPAROLA_COMMENTARIES else None
        from_utn = translation_notes(folder) if cid == 'translation-notes' else None
        from_tq = unfoldingword.questions(folder, counts) if cid == 'translation-questions' else None
        from_utley = utley.commentary(folder, counts, cid == 'utley-revelation-1996') if cid.startswith('utley') else None
        from_classic = classic_commentaries.read(folder, cid, kjv_counts(folder)) if cid in classic_commentaries.SOURCES else None
        from_pages = (sermonindex_commentaries.read(folder, cid, kjv_counts(folder)) if cid in sermonindex_commentaries.WORKS
                      else tcp_commentaries.read(folder, cid, kjv_counts(folder)) if cid in tcp_commentaries.WORKS else None)
        from_stem = stem.exposition(folder, cid, numbers) if cid in stem.EXPOSITIONS else None
        if official:
            rows, books = official
            intros.update(books)
            licence = 'Tyndale House Publishers, CC BY-SA 4.0 (tyndaleopenresources.com)'
        elif from_sword:
            rows, chapters, books = from_sword
            for b, t in books.items():
                intros.setdefault(b, t)
            licence = licence if re.search('CrossWire|SermonIndex|Xiphos', licence) else licence + '; CrossWire module'
        elif from_laparola:
            rows = from_laparola
        elif from_utn and from_utn[0]:
            rows, chapters, books = from_utn
            intros.update(books)
        elif from_tq:
            rows = from_tq
        elif from_utley and from_utley[0]:
            rows, books, chapters = from_utley
            intros.update(books)
        elif from_stem and from_stem[0]:
            rows, books = from_stem
        elif from_classic and from_classic[0]:
            rows, books, chapters = from_classic
            intros.update(books)
        elif from_pages and from_pages[0]:
            rows, books, chapters = from_pages
            intros.update(books)
        elif cid in from_ryle:
            rows = from_ryle[cid]
        elif data:
            for book in data['books']:
                title = BY_USFM.get(book['id'])
                if not title:
                    continue
                for chapter in book.get('chapters', []):
                    entries = []
                    for item in chapter.get('content', []):
                        if item.get('type') != 'verse':
                            continue
                        text = '\n\n'.join(p.strip() for p in item.get('content', []) if isinstance(p, str) and p.strip())
                        # Calvin's CCEL text keeps footnote numbers ("I[[415] would have fed them") without the notes.
                        text = re.sub(r'\[\[\d+\]', '', text)
                        if cid == 'john-calvin':
                            for quotation in CALVIN_GREEK:
                                if quotation in text:
                                    text = text.replace(quotation, symbol_greek(quotation))
                        if text:
                            entries.append((item['number'], text))
                    for i, (verse, text) in enumerate(entries):
                        # A sectioned commentary's entry runs to the next one; others are on one verse.
                        last = verse
                        if cid in SECTIONED:
                            last = max(verse, entries[i + 1][0] - 1) if i + 1 < len(entries) else 999
                        rows.append((cid, title, chapter['number'], verse, last, text))
            if cid == jfb.SOURCE:
                # The feed's Song of Solomon has its introduction and no comments: CCEL's edition fills it.
                rows, added = jfb.fill(rows, folder)
                if added:
                    licence = f'{licence}; {jfb.LICENCE_NOTE}'
        if cid == 'darby':
            rows, intros, chapters = darby_whole(folder, rows, intros, chapters, numbers)
        if not rows:
            continue
        db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
        db.executemany('INSERT INTO intros VALUES(?,?,?)', [(cid, b, t) for b, t in intros.items()])
        db.executemany('INSERT INTO gaps VALUES(?,?,?)', [(cid, b, 'book') for b in KNOWN_GAPS.get(cid, [])
                                                          if not any(r[1] == b for r in rows)])
        db.executemany('INSERT INTO gaps VALUES(?,?,?)', [(cid, b, 'introduction') for b, t in intros.items() if FEED_CUT <= len(t) <= FEED_CUT + 1])
        db.executemany('INSERT INTO chapter_intros VALUES(?,?,?,?)', [(cid, b, c, t) for (b, c), t in chapters.items()])
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (cid, 'commentary', name, short, licence, len(rows), order))
        group = next((g for g in COMMENTARY_GROUPS if cid in g[1]), None)
        if group:
            db.execute('INSERT INTO source_groups VALUES(?,?,?)', (cid, group[0], COMMENTARY_GROUPS.index(group)))
        log(f'{name}: {len(rows):,} comments' + (f', {len(intros)} book introductions' if intros else '')
            + (f', {len(chapters):,} chapter introductions' if chapters else '') + (' (SWORD)' if from_sword else '') + (' (LaParola)' if from_laparola else '')
            + (' (Tyndale’s own files)' if official else ''))
        count += 1
    return count


def darby_whole(folder, rows, intros, chapters, numbers):
    """Darby's Synopsis whole: the New Testament the library reads from SermonIndex.net's module,
    and from STEM's pages (server.stem) the books the module hasn't (the Old Testament), the books'
    introductions and his general introductions. A New Testament book's introduction is left out
    where the module's first chapter already opens with it."""
    first = {}
    for r in rows:
        if r[2] == 1 and r[1] not in first:
            first[r[1]] = r[5]
    found = stem.darby(folder, numbers, first)
    if not found:
        return rows, intros, chapters
    more, introductions, overviews = found
    have = {r[1] for r in rows}
    rows = rows + [r for r in more if r[1] not in have]
    for book, text in introductions.items():
        intros.setdefault(book, text)
    for (book, chapter), text in overviews.items():
        if book not in have:
            chapters.setdefault((book, chapter), text)
    return rows, intros, chapters


def load_fathers(db, folder, log):
    path = folder / 'ChurchFathers' / 'commentaries.sqlite'
    if not path.exists():
        return 0
    source = sqlite3.connect(path)
    source.row_factory = sqlite3.Row
    try:
        meta = {r['name']: r for r in source.execute('SELECT * FROM father_meta')}
        rows, used = [], set()
        for r in source.execute('SELECT * FROM commentary'):
            url = r['source_url'] or ''
            year = r['ts'] if r['ts'] is not None else 9999
            if not any(s in url for s in FATHER_SOURCES) or year >= 1930:
                continue
            book = BY_KEY.get(re.sub(r'\W', '', (r['book'] or '').lower()))
            if not book or not r['location_start']:
                continue
            start = position(*divmod(int(r['location_start']), 1000000))
            finish = position(*divmod(int(r['location_end'] or r['location_start']), 1000000))
            text = html.unescape(r['txt'] or '').strip()
            if not text or finish < start:
                continue
            rows.append((r['father_name'], book, start, finish, year, text, r['source_title'] or '', url,
                         (r['append_to_author_name'] or '').strip()))
            used.add(r['father_name'])
    finally:
        source.close()
    db.executemany('INSERT INTO father_comments(father,book,start,finish,year,text,title,url,note) VALUES(?,?,?,?,?,?,?,?,?)', rows)
    for name in used:
        m = meta.get(name)
        year = None
        if m is not None:
            try:
                year = int(m['default_year'])
            except (TypeError, ValueError):
                pass
        db.execute('INSERT INTO fathers VALUES(?,?,?,?)', (name, year, m['father_category'] if m is not None else '',
                                                           m['wiki_url'] if m is not None else ''))
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('fathers', 'fathers', 'Church fathers', 'Fathers',
                                                             FATHERS_ATTRIBUTION, len(rows), 0))
    log(f'Church fathers: {len(rows):,} excerpts from {len(used)} writers')
    return 1


def title_case(name):
    """NAVE'S CAPITALS as Nave's capitals: ADONI-ZEDEK -> Adoni-Zedek, JOSEPH’S SONS -> Joseph’s Sons."""
    if name != name.upper():
        return name
    return re.sub(r"(^|[\s\-(/])([a-z])", lambda m: m[1] + m[2].upper(), name.lower())


REF = re.compile(r'<scripRef\b[^>]*?osisRef="([^"]+)"[^>]*>.*?</scripRef>', re.S)


def load_topics(db, folder, log):
    count = 0
    for sid, (name, licence) in TOPICS.items():
        path = folder / 'CCEL' / f'{sid}.xml'
        if not path.exists():
            continue
        text = path.read_text(encoding='utf-8')
        topics = refs = 0
        for m in re.finditer(r'<term\b[^>]*>(.*?)</term>\s*<def\b[^>]*>(.*?)</def>', text, re.S):
            title = title_case(plain(m[1]).strip(' .,'))
            if not title:
                continue
            body = m[2]
            paragraphs = re.findall(r'<p\b[^>]*?class="index(\d)"[^>]*>(.*?)</p>', body, re.S) or [('2', body)]
            rows, order = [], 0
            for level, para in paragraphs:
                heading = plain(REF.sub(' ', para))
                heading = re.sub(r'^[–\-.\s]+', '', heading)
                heading = re.sub(r'(?:[\s,;:.—–-]|\b\d+\b)+$', '', heading).strip()
                if heading.isupper():
                    heading = re.sub(r'(^|[.!?]\s+)([a-z])', lambda m: m[1] + m[2].upper(), heading.lower())
                for osis in REF.findall(para):
                    for part in osis.split():
                        found = osis_range(part)
                        if found:
                            rows.append((order, heading, max(0, int(level) - 2), *found))
                            order += 1
            if not rows:
                continue
            cur = db.execute('INSERT INTO topics(source,name,refs) VALUES(?,?,?)', (sid, title, len(rows)))
            db.executemany('INSERT INTO topic_refs VALUES(?,?,?,?,?,?,?)', [(cur.lastrowid, *r) for r in rows])
            topics += 1
            refs += len(rows)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'topics', name, name.split("'")[0], licence, topics, count))
        log(f'{name}: {topics:,} topics, {refs:,} references')
        count += 1
    return count


def load_thompson(db, folder, books, log):
    """The topics of the Thompson Chain-Reference Bible (1908), from CrossWire's module: each
    topic's passages (written in the text, "Lu 10:19; Ro 14:4"). Its "--SEE" pointers to other
    topics are left out: a topic's headings sit over its passages, and these have none."""
    path = folder / 'SWORD' / 'TCR.zip'
    if not path.exists():
        return 0
    with tempfile.TemporaryDirectory() as temp:
        with zipfile.ZipFile(path) as archive:
            archive.extractall(temp)
        entries = sword.read_rawld(Path(temp) / 'modules/lexdict/rawld/tcr/tcr')
    topics = refs = 0
    for key, markup in entries.items():
        title = title_case(key.strip(' .,'))
        rows, order = [], 0
        for passage in re.findall(r'<scripRef\b[^>]*>(.*?)</scripRef>', markup, re.S):
            for found in passage_list(sword.plain(passage), books):
                rows.append((order, '', 0, *found))
                order += 1
        if not title or not rows:
            continue
        cur = db.execute('INSERT INTO topics(source,name,refs) VALUES(?,?,?)', ('thompson', title, len(rows)))
        db.executemany('INSERT INTO topic_refs VALUES(?,?,?,?,?,?,?)', [(cur.lastrowid, *r) for r in rows])
        topics += 1
        refs += len(rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('thompson', 'topics', 'Thompson Chain-Reference topics (1908)', 'Thompson',
                                                            'Public domain (1908); CrossWire module', topics, len(TOPICS)))
    log(f'Thompson Chain-Reference topics: {topics:,} topics, {refs:,} references')
    return 1


OPENBIBLE_LICENCE = ('CC BY 4.0, OpenBible.info’s Topical Bible (www.openbible.info/topics): the topics people search for, '
                     'the most helpful passages first, by readers’ votes')
# Words a topic's name (people's own searches, all in lower case) capitalizes. Books whose names
# are also everyday words (job, mark, acts, numbers…) are left out.
CAPITALIZED = {w.lower(): w for w in (
    'God Jesus Christ Lord Messiah Trinity Yahweh Jehovah Immanuel Emmanuel Satan Lucifer Beelzebub Michael Gabriel '
    'Bible Scripture Scriptures Christian Christians Christianity Christmas Easter Sabbath Pentecost Passover Jew Jews Jewish '
    'Gentile Gentiles Israelites Pharisees Sadducees Levites Catholic Catholics Protestant Baptist Islam Muslim Muslims '
    'Buddha Hindu America American Americans Adam Eve Cain Abel Noah Enoch Methuselah Abraham Sarah Isaac Rebekah Jacob '
    'Esau Rachel Leah Joseph Moses Aaron Miriam Pharaoh Joshua Caleb Gideon Deborah Samson Delilah Naomi Boaz Saul David '
    'Goliath Bathsheba Absalom Solomon Elijah Elisha Jezebel Ahab Nebuchadnezzar Mordecai Melchizedek Mary Martha Lazarus '
    'Peter Paul Andrew Thomas Judas Barnabas Stephen Nicodemus Zacchaeus Pilate Herod Israel Jerusalem Egypt Babylon '
    'Bethlehem Nazareth Galilee Jordan Eden Zion Sodom Gomorrah Canaan Rome Sinai Calvary Golgotha Gethsemane Nineveh '
    'Jericho I').split()}
CAPITALIZED.update({b.lower(): b for b in BOOKS if ' ' not in b and b.lower() not in
                    {'job', 'mark', 'acts', 'numbers', 'judges', 'kings', 'chronicles', 'lamentations', 'revelation'}})


def openbible_name(text):
    """A searched-for topic as a name: "gods love for us" stays as typed but begins with a
    capital, and God, Jesus, the Holy Spirit and Bible names and books get theirs."""
    words = text.split()
    for i, w in enumerate(words):
        stem, tail = re.match(r"^(.*?)((?:'s|’s|'|’)?)$", w).groups()
        if stem.lower() in CAPITALIZED:
            words[i] = CAPITALIZED[stem.lower()] + tail
        elif stem.lower() in ('spirit', 'ghost') and i and words[i - 1].lower() == 'holy':
            words[i - 1], words[i] = 'Holy', stem.capitalize() + tail
    name = ' '.join(words)
    return name[:1].upper() + name[1:]


def load_openbible(db, folder, log):
    """OpenBible.info's Topical Bible: the topics people search for (6,000 and more, from "anxiety"
    to "taking care of elderly parents"), each with the passages readers voted most helpful, in
    that order. A topic needs three passages. Since people search a few passages for almost
    anything (John 3:16), these topics aren't listed by passage, only found by name."""
    path = folder / 'OpenBible' / 'topic-scores.zip'
    if not path.exists():
        return 0
    with zipfile.ZipFile(path) as archive:
        lines = archive.read(next(n for n in archive.namelist() if n.endswith('.txt'))).decode('utf-8').splitlines()
    found, names = {}, {}
    for line in lines[1:]:
        parts = line.split('\t')
        if len(parts) != 3 or not parts[2].strip().isdigit():
            continue
        name, ref = ' '.join(parts[0].split()), osis_range(parts[1].strip())
        if not name or not ref:
            continue
        key = name.lower()
        names.setdefault(key, name)
        passages = found.setdefault(key, {})
        passages[ref] = max(passages.get(ref, 0), int(parts[2]))
    topics = refs = 0
    for key, passages in found.items():
        if len(passages) < 3:
            continue
        ranked = sorted(passages, key=lambda r: -passages[r])  # stable: the file's order among equals
        cur = db.execute('INSERT INTO topics(source,name,refs) VALUES(?,?,?)', ('openbible', openbible_name(names[key]), len(ranked)))
        db.executemany('INSERT INTO topic_refs VALUES(?,?,?,?,?,?,?)', [(cur.lastrowid, i, '', 0, *r) for i, r in enumerate(ranked)])
        topics += 1
        refs += len(ranked)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('openbible', 'topics', 'OpenBible.info Topical Bible', 'OpenBible',
                                                             OPENBIBLE_LICENCE, topics, len(TOPICS) + 1))
    log(f'OpenBible.info topics: {topics:,} topics, {refs:,} passages')
    return 1


INLINE = re.compile(r'\b((?:[1-3]|I{1,3})\s*)?([A-Z][a-z]+)\.?\s+(\d{1,3}):(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?')


def inline_references(text, books):
    """References written into a confession's text, such as (Rom. 3:19)."""
    found = []
    for m in INLINE.finditer(text):
        ordinal = (m[1] or '').strip().replace('III', '3').replace('II', '2').replace('I', '1')
        ref = f'{ordinal} {m[2]} {m[3]}:{m[4]}' + (f'-{m[5]}' if m[5] else '')
        parsed = parse_reference(ref, books)
        if parsed and 'ref' in parsed and 'verse' in parsed['ref']:
            r = parsed['ref']
            start = position(r['chapter'], r['verse'])
            found.append((r['book'], start, position(r['chapter'], r.get('endVerse', r['verse']))))
    return found


def load_creeds(db, folder, log, books):
    path = folder / 'Creeds' / 'creeds.zip'
    if not path.exists():
        return 0
    documents = proofs = 0
    with zipfile.ZipFile(path) as archive:
        names = sorted(n for n in archive.namelist() if '/creeds/' in n and n.endswith('.json'))
        for name in names:
            cid = Path(name).stem
            if cid in CREEDS_LEFT_OUT:
                continue
            doc = json.loads(archive.read(name))
            meta, data = doc['Metadata'], doc['Data']
            fmt = meta.get('CreedFormat', '')
            items = []  # (label, title, question, text, refs)

            def refs_of(entry, text):
                out = []
                for proof in entry.get('Proofs') or []:
                    for ref in proof.get('References') or []:
                        r = osis_range(ref)
                        if r:
                            out.append(r)
                return out or inline_references(text, books)

            if fmt == 'Creed':
                content = data.get('Content', '') if isinstance(data, dict) else ''
                items.append(('', '', '', content, refs_of(data if isinstance(data, dict) else {}, content)))
            elif fmt in ('Catechism', 'HenrysCatechism'):
                for q in data:
                    answer = q.get('Answer', '')
                    if fmt == 'HenrysCatechism' and q.get('SubQuestions'):
                        answer += '\n\n' + '\n\n'.join(f"{s.get('Question', '')} {s.get('Answer', '')}".strip()
                                                       for s in q['SubQuestions'])
                    items.append((f"Q. {q.get('Number', '')}", '', q.get('Question', ''), answer.strip(), refs_of(q, answer)))
            elif fmt == 'Canon':
                for a in data:
                    items.append((f"Art. {a.get('Article', '')}", a.get('Title', ''), '', a.get('Content', ''),
                                  refs_of(a, a.get('Content', ''))))
            elif fmt == 'Confession':
                for ch in data:
                    for s in ch.get('Sections', []):
                        items.append((f"{ch.get('Chapter', '')}.{s.get('Section', '')}", ch.get('Title', ''), '',
                                      s.get('Content', ''), refs_of(s, s.get('Content', ''))))
            if not items:
                continue
            db.execute('INSERT INTO creeds VALUES(?,?,?,?,?,?)', (cid, meta.get('Title', cid), str(meta.get('Year', '')), fmt,
                                                                 ', '.join(meta.get('Authors') or []), len(items)))
            for order, (label, title, question, text, refs) in enumerate(items):
                db.execute('INSERT INTO creed_items VALUES(?,?,?,?,?,?)', (cid, order, label, title, question, text))
                db.executemany('INSERT INTO creed_proofs VALUES(?,?,?,?,?)', [(cid, order, *r) for r in refs])
                proofs += len(refs)
            documents += 1
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('creeds', 'creeds', 'Creeds, confessions and catechisms',
                                                             'Confessions', CREEDS_ATTRIBUTION, documents, 0))
    log(f'Confessions and catechisms: {documents} documents, {proofs:,} proof texts')
    return 1


def load_devotional(db, folder, log):
    path = folder / 'CCEL' / 'morneve.xml'
    if not path.exists():
        return 0
    sid, name, licence = DEVOTIONAL
    text = path.read_text(encoding='utf-8')
    rows = []
    for m in re.finditer(r'<div2\b[^>]*\bid="d(\d\d)(\d\d)(am|pm)"[^>]*>(.*?)</div2>', text, re.S):
        body = m[4]
        title = plain((re.search(r'<h2\b[^>]*>(.*?)</h2>', body, re.S) or [None, ''])[1])
        quote = plain((re.search(r'<p class="passage"[^>]*>(.*?)</p>', body, re.S) or [None, ''])[1])
        ref = re.search(r'osisRef="([^"]+)"', body)
        found = osis_range(ref[1].split()[0]) if ref else None
        paragraphs = [plain(p) for p in re.findall(r'<p class="normal"[^>]*>(.*?)</p>', body, re.S)]
        reading = '\n\n'.join(' '.join(p.split()) for p in paragraphs if p)
        if not reading:
            continue
        rows.append((sid, f'{m[1]}-{m[2]}', 'morning' if m[3] == 'am' else 'evening', title, quote,
                     *(found or (None, None, None)), reading))
    db.executemany('INSERT OR REPLACE INTO devotional VALUES(?,?,?,?,?,?,?,?,?)', rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'devotional', name, 'Spurgeon', licence, len(rows), 0))
    log(f'{name}: {len(rows)} readings')
    return 1


LIST_REF = re.compile(r'(?:\b([1-3]?\s?[A-Za-z]{2,}\.?)\s*)?(\d{1,3}):(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?((?:\s*,\s*\d{1,3}(?:\s*[-–]\s*\d{1,3})?)*)')


def passage_list(text, books):
    """References as older books write them, `ro 8:15,23; ga 4:5` or `Ex 34:29 Mt 5:14,15`, as
    (book, start, finish) ranges. A reference without a book takes the one before it."""
    out, previous = [], None
    for m in LIST_REF.finditer(text or ''):
        name = (m[1] or '').strip().rstrip('.')
        book = None
        if name:
            parsed = parse_reference(f'{name} {m[2]}:{m[3]}', books)
            book = parsed['ref']['book'] if parsed and 'ref' in parsed else None
        book = book or (previous if not name else None)
        if not book:
            continue
        previous = book
        chapter, verse = int(m[2]), int(m[3])
        spans = [(verse, int(m[4]) if m[4] else verse)]
        for extra in re.findall(r'(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?', m[5] or ''):
            spans.append((int(extra[0]), int(extra[1]) if extra[1] else int(extra[0])))
        for a, b in spans:
            if b >= a:
                out.append((book, position(chapter, a), position(chapter, b)))
    return out


DICTIONARIES = {
    'isbe': ('ISBE', 'zLD', 'modules/lexdict/zld/isbe/isbe', 'International Standard Bible Encyclopedia (1915)',
             'Public domain (1915); CrossWire module'),
    'smith': ('Smith', 'RawLD', 'modules/lexdict/rawld/smith/smith', "Smith's Bible Dictionary (1863)",
              'Public domain (1863); CrossWire module'),
    # Added 2026-10-05.
    'easton': ('Easton', 'zLD', 'modules/lexdict/zld/easton/easton', "Easton's Bible Dictionary (1897)",
               'Public domain (1897); CrossWire module'),
    'vine': ('Xiphos/Vines', 'RawLD4', 'modules/lexdict/rawld4/vines/vines', "Vine's Expository Dictionary of New Testament Words",
             'Public domain (1940, published without copyright); Xiphos module'),
    'ats': ('AmTract', 'RawLD', 'modules/lexdict/rawld/amtract/amtract', 'American Tract Society Bible Dictionary (1859)',
            'Public domain (1859); CrossWire module'),
    'hitchcock': ('Hitchcock', 'zLD', 'modules/lexdict/zld/hitchcock/dict', "Hitchcock's Bible Names (1869)",
                  'Public domain (1869); CrossWire module'),
}
# Short names where the module's isn't one, and dictionaries whose references are only written in
# the text ("Ge 17:4,5"), not marked up.
DICTIONARY_SHORT = {'vine': 'Vine', 'ats': 'ATS'}
DICTIONARY_TEXT_REFS = {'ats'}


def load_dictionaries(db, folder, log, books):
    count = 0
    for sid, (zip_name, kind, inner, name, licence) in DICTIONARIES.items():
        path = folder / 'SWORD' / f'{zip_name}.zip'
        if not path.exists():
            continue
        with tempfile.TemporaryDirectory() as temp:
            with zipfile.ZipFile(path) as archive:
                archive.extractall(temp)
            encoding = SWORD_ENCODING.get(sid, 'utf-8')
            entries = sword.read_zld(Path(temp) / inner, encoding) if kind == 'zLD' \
                else sword.read_rawld(Path(temp) / inner, wide=kind == 'RawLD4', encoding=encoding)
        articles = refs = 0
        for key, markup in entries.items():
            text = sword.plain(markup)
            if not key or not text:
                continue
            # Easton's repeats the title as its first line.
            first, _, rest = text.partition('\n\n')
            if rest and first.strip(' .').lower() == key.strip(' .').lower():
                text = rest
            found = []
            for ref in sword.references(markup):
                for part in ref.split():
                    r = osis_range(part)
                    if r:
                        found.append(r)
            for passage_attr in re.findall(r'<scripRef\b[^>]*passage="([^"]+)"', markup):
                found.extend(passage_list(passage_attr, books))
            if sid in DICTIONARY_TEXT_REFS:
                found.extend(passage_list(text, books))
            found = list(dict.fromkeys(found))
            cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                             (sid, key, title_case(key), text, len(found)))
            db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in found])
            # The Greek words an article explains (Vine's links each to its Strong's number), for word studies.
            strongs = dict.fromkeys(f'G{int(n):04d}' for n in re.findall(r'sword://StrongsRealGreek/0*(\d+)', markup))
            db.executemany('INSERT INTO article_strongs VALUES(?,?)', [(cur.lastrowid, g) for g in strongs])
            articles += 1
            refs += len(found)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'dictionary', name, DICTIONARY_SHORT.get(sid, zip_name), licence, articles, count))
        log(f'{name}: {articles:,} articles, {refs:,} references')
        count += 1
    return count


# Greek lexicons for word studies, keyed to Strong's numbers: (module zip, path inside it, name,
# short, licence).
LEXICONS = {
    'middle-liddell': ('MLStrong', 'modules/lexdict/zld/mlstrong/dict', 'Liddell and Scott, An Intermediate Greek–English Lexicon',
                       'Middle Liddell', 'CC BY-SA 4.0 (Perseus Digital Library’s edition, abridged to the New Testament’s '
                       'words); CrossWire module'),
    'dodson': ('Dodson', 'modules/lexdict/zld/dodson/dodson', 'Dodson’s Greek–English Lexicon', 'Dodson',
               'Public domain (compiled from Abbott-Smith, Berry and others); CrossWire module'),
}


def load_lexicons(db, folder, log):
    count = 0
    for sid, (zip_name, inner, name, short, licence) in LEXICONS.items():
        path = folder / 'SWORD' / f'{zip_name}.zip'
        if not path.exists():
            continue
        with tempfile.TemporaryDirectory() as temp:
            with zipfile.ZipFile(path) as archive:
                archive.extractall(temp)
            entries = sword.read_zld(Path(temp) / inner)
        rows = []
        for key, markup in entries.items():
            m = re.fullmatch(r'G?0*(\d{1,5})', key.strip())
            text = sword.plain(re.sub(r'<(?:sense|lb)\b[^>]*/?>', '\n', markup))
            if not m or not text:
                continue
            head = re.search(r'<(?:orth|foreign)\b[^>]*>(.*?)</(?:orth|foreign)>', markup, re.S)
            headword = sword.plain(head[1]).strip() if head else ''
            if headword and text.startswith(headword):
                text = text[len(headword):].lstrip(' ,.;\n')
            rows.append((sid, f'G{int(m[1]):04d}', headword, text))
        db.executemany('INSERT INTO lexicon VALUES(?,?,?,?)', rows)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'lexicon', name, short, licence, len(rows), count))
        log(f'{name}: {len(rows):,} entries')
        count += 1
    return count


def load_daily_light(db, folder, log, books):
    """Daily Light on the Daily Path: each morning and evening a chain of verses, kept as their
    references so they read in NASB95."""
    path = folder / 'SWORD' / 'Daily.zip'
    if not path.exists():
        return 0
    with tempfile.TemporaryDirectory() as temp:
        with zipfile.ZipFile(path) as archive:
            archive.extractall(temp)
        entries = sword.read_rawld(Path(temp) / 'modules/lexdict/rawld/devotionals/daily/daily')
    rows = []
    for key, markup in entries.items():
        m = re.match(r'^(\d\d)\.(\d\d)$', key)
        if not m:
            continue
        halves = re.split(r'<i>\s*Evening\s*</i>', markup, maxsplit=1)
        for time, half in zip(('morning', 'evening'), halves):
            refs = []
            for passage_attr in re.findall(r'<scripRef\b[^>]*passage="([^"]+)"', half):
                refs.extend(passage_list(passage_attr, books))
            if refs:
                rows.append((f'{m[1]}-{m[2]}', time, json.dumps(refs)))
    db.executemany('INSERT OR REPLACE INTO daily_light VALUES(?,?,?)', rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('daily-light', 'devotional', 'Daily Light on the Daily Path',
                                                             'Daily Light', 'Public domain (Bagster, 1875); CrossWire module',
                                                             len(rows), 1))
    log(f'Daily Light on the Daily Path: {len(rows)} readings')
    return 1


ONE_CHAPTER = {'Obadiah', 'Philemon', '2 John', '3 John', 'Jude'}


def mcheyne_day(markup):
    """A day of M'Cheyne's calendar as its readings ("Genesis 1", "Exodus 12:1-21"), the family
    readings first, then the secret. Each is read from the reference's own words: a few of the
    module's osisRef attributes are mistyped ("Hos.", "Deut..8.19") while the words are right."""
    readings = []
    for osis, words in re.findall(r'<reference osisRef="([^"]*)">(.*?)</reference>', markup, re.S):
        book = OSIS.get(osis.split('.')[0])
        words = sword.plain(words).strip()
        m = re.fullmatch(r'(?:.*?\s)?(\d+)(?::(\d+)(?:-(\d+))?)?', words)
        if not book or not (m or words == book and book in ONE_CHAPTER):
            raise ValueError(f"M'Cheyne's calendar: can't read {words!r}")
        readings.append(f'{book} {m[1]}' + (f':{m[2]}' + (f'-{m[3]}' if m[3] else '') if m[2] else '') if m else f'{book} 1')
    return readings


def load_calendars(db, folder, log):
    """M'Cheyne's Bible reading calendar (1842): four readings a day through the year, the Old
    Testament once and the New Testament and Psalms twice. A reading plan in the Mac app copies
    it in when it starts."""
    path = folder / 'SWORD' / 'Xiphos' / 'mcheyne.zip'
    if not path.exists():
        return 0
    with tempfile.TemporaryDirectory() as temp:
        with zipfile.ZipFile(path) as archive:
            archive.extractall(temp)
        entries = sword.read_rawld(Path(temp) / 'modules/lexdict/rawld/devotionals/mcheyne/mcheyne')
    rows = []
    for key, markup in entries.items():
        m = re.match(r'^(\d\d)\.(\d\d)$', key)
        if m and m[2] != '00':  # "MM.00" is a month's title; 29 February has no readings
            rows.append(('mcheyne', f'{m[1]}-{m[2]}', json.dumps(mcheyne_day(markup))))
    db.executemany('INSERT INTO reading_calendar VALUES(?,?,?)', rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('mcheyne', 'calendar', "M\u2018Cheyne\u2019s Bible reading calendar",
                                                             "M\u2018Cheyne", 'Public domain (1842); Xiphos module', len(rows), 0))
    log(f"M'Cheyne's calendar: {len(rows)} days")
    return 1


USFM_REF = re.compile(r'^([1-3]?[A-Z]{2,3})\s+(\d+):(\d+)(?:-(?:(\d+):)?(\d+))?$')


def load_parallels(db, folder, log, hebrew):
    """Old Testament passages are numbered as in the Hebrew (`HEB`), so Psalm 18:2–3 there is
    18:1–2 in NASB95; they are renumbered with STEPBible's table."""
    path = folder / 'UBS' / 'ParallelPassages.xml'
    if not path.exists():
        return 0
    text = path.read_text(encoding='utf-8-sig')
    rows, groups = [], 0
    for group, m in enumerate(re.finditer(r'<Passage>(.*?)</Passage>', text, re.S)):
        refs = []
        for attrs, v in re.findall(r'<Verse([^>]*)>([^<]+)</Verse>', m[1]):
            r = USFM_REF.match(v.strip())
            if not r or r[1] not in BY_USFM:
                continue
            book = BY_USFM[r[1]]
            chapter, verse = int(r[2]), int(r[3])
            end_chapter = int(r[4]) if r[4] else chapter
            end_verse = int(r[5]) if r[5] else verse
            if 'HEB=' in attrs:
                _, chapter, verse = hebrew.get((book, chapter, verse), (book, chapter, verse))
                _, end_chapter, end_verse = hebrew.get((book, end_chapter, end_verse), (book, end_chapter, end_verse))
                # A Hebrew verse a psalm's title shares maps to English verse 0 (`Psa.110.0(110.1)`);
                # NASB95 has no verse 0, so it opens verse 1 (Psalm 110:1's sets were lost).
                verse, end_verse = max(verse, 1), max(end_verse, 1)
                if (end_chapter, end_verse) < (chapter, verse):
                    end_chapter, end_verse = chapter, verse
            refs.append((group, book, position(chapter, verse), position(end_chapter, end_verse)))
        if len({(b, s) for _, b, s, _ in refs}) > 1:
            rows.extend(refs)
            groups += 1
    db.executemany('INSERT INTO parallels VALUES(?,?,?,?)', rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('parallels', 'parallels', 'UBS Parallel Passages',
                                                             'Parallels', PARALLELS_ATTRIBUTION, groups, 0))
    log(f'Parallel passages: {groups:,} sets')
    return 1


def hebrew_numbering(folder):
    """Hebrew verse numbers -> English ones, from STEPBible's TAHOT lines (`Psa.51.1(51.3)`), so
    the Hebrew dictionary's references open the verse NASB95 numbers that way."""
    mapping = {}
    step = folder / 'STEPBible'
    if not step.exists():
        return mapping
    line = re.compile(r'^([1-3]?[A-Z][a-z]{1,2})\.(\d+)\.(\d+)\((\d+)\.(\d+)\)')
    book = dict(zip(STEP, BOOKS))
    for path in step.glob('TAHOT*.txt'):
        with path.open(encoding='utf-8') as f:
            for raw in f:
                m = line.match(raw)
                if m and m[1] in book:
                    mapping[(book[m[1]], int(m[4]), int(m[5]))] = (book[m[1]], int(m[2]), int(m[3]))
    return mapping


def ubs_reference(code, language, hebrew):
    """`04200103700006` (book 42, chapter 1, verse 37, word 3) -> 'Luke 1:37' parts, or None."""
    if not code or len(code) < 9 or not code[:9].isdigit():
        return None
    number, chapter, verse = int(code[0:3]), int(code[3:6]), int(code[6:9])
    if not 1 <= number <= 66:
        return None
    ref = (BOOKS[number - 1], chapter, verse)
    if language == 'H':
        ref = hebrew.get(ref, ref)
    return ref


UBS_MARKUP = re.compile(r'\{([A-Z]+):([^{}]*)\}')
# One the data leaves unclosed: 'σπυρίς ({D:6.149).'
UBS_UNCLOSED = re.compile(r'\{([A-Z]+):([^{}\s)]*)')


def ubs_verses(codes, language='G', hebrew=None):
    """UBS verse codes (book, chapter, verse and word: `04302101500046` is John 21:15's 23rd word),
    spaces between them and a hyphen for a range, as references: 'John 21:15, 16, 17',
    'Deuteronomy 25:5–10'. '' when none can be read. Native's OpenLibrary.ubsVerses does the same."""
    groups = []  # [chapter label ('' for a range across chapters), [verses]]
    for token in codes.split():
        ends = token.split('-')
        start = ubs_reference(ends[0], language, hebrew or {})
        if not start:
            continue
        end = ubs_reference(ends[1], language, hebrew or {}) if len(ends) > 1 else None
        name = f'{start[0]} {start[1]}'
        if end and end[0] == start[0] and end[1] != start[1]:
            groups.append(['', [f'{name}:{start[2]}–{end[1]}:{end[2]}' if start[2] and end[2] else f'{name}–{end[1]}']])
            continue
        verses = '' if start[2] == 0 else str(start[2])
        if end and end[0] == start[0] and end[2] > start[2] > 0:
            verses += f'–{end[2]}'
        if groups and groups[-1][0] == name:
            if verses and groups[-1][1][-1:] != [verses]:
                groups[-1][1].append(verses)
        else:
            groups.append([name, [verses] if verses else []])
    return '; '.join(v[0] if not c else c + ':' + ', '.join(v) if v else c for c, v in groups)


def ubs_text(text, language='G', hebrew=None):
    """The UBS dictionaries' markup as words to read: `{L:ἀγάπη<SDBG:ἀγάπη:000000>}` the word,
    `{S:04800402400038 04800402500006}` its verses ('Galatians 4:24, 25'), `{D:25.33}` the domain's
    number, `{A:BCE}` the abbreviation; `{N:001}`, a note the data doesn't carry, goes. Plain text
    comes back as it was, so it's safe on text already done. Native's OpenLibrary.ubsText matches."""
    if not text or '{' not in text:
        return text or ''

    def one(m):
        kind, body = m[1], m[2]
        word = body.split('<', 1)[0]
        if kind == 'S':
            return ubs_verses(body, language, hebrew)
        if kind == 'L':
            return ubs_verses(word, language, hebrew) if word.isdigit() else word
        return '' if kind == 'N' else word
    return UBS_UNCLOSED.sub(one, UBS_MARKUP.sub(one, text))


def load_senses(db, folder, log, hebrew):
    count = 0
    files = {'G': ('UBSGreekNTDic-v1.1-en.JSON', 'UBSGreekNTDicLexicalDomains-v1.1-en.JSON'),
             'H': ('UBSHebrewDic-v0.9.4-en.JSON', 'UBSHebrewDicLexicalDomains-v0.9.4-en.JSON')}
    for language, (entries_file, domains_file) in files.items():
        path = folder / 'UBS' / entries_file
        if not path.exists():
            continue
        domains = folder / 'UBS' / domains_file
        if domains.exists():
            for d in json.loads(domains.read_text(encoding='utf-8-sig')):
                loc = next((x for x in d.get('SemanticDomainLocalizations') or [] if x.get('LanguageCode') == 'en'), None)
                if loc:
                    db.execute('INSERT OR REPLACE INTO domains VALUES(?,?,?,?)',
                               (language, d['Code'], loc.get('Label', ''), loc.get('Description') or loc.get('Comment') or ''))
        rows, words = [], []

        for entry in json.loads(path.read_text(encoding='utf-8-sig')):
            strongs = [s for s in entry.get('StrongCodes') or [] if re.match(r'^[GH]\d{1,4}$', s)]
            if not strongs:
                continue
            order = 0
            for base in entry.get('BaseForms') or []:
                for meaning in base.get('LEXMeanings') or []:
                    sense = next((s for s in meaning.get('LEXSenses') or [] if s.get('LanguageCode') == 'en'), None)
                    if not sense:
                        continue
                    domain_list = []
                    for d in (meaning.get('LEXDomains') or []) + (meaning.get('LEXSubDomains') or []):
                        item = {'code': d.get('DomainCode', ''), 'label': d.get('Domain', '')}
                        if item['label'] and item not in domain_list:
                            domain_list.append(item)
                    refs, seen = [], set()
                    for code in meaning.get('LEXReferences') or []:
                        r = ubs_reference(code, language, hebrew)
                        if r and r not in seen:
                            seen.add(r)
                            refs.append(r)
                    glosses = [ubs_text(g, language, hebrew) for g in sense.get('Glosses') or [] if g]
                    definition = ubs_text(sense.get('DefinitionLong') or sense.get('DefinitionShort') or '', language, hebrew).strip()
                    for strong in strongs:
                        strong = f'{strong[0]}{int(strong[1:]):04d}'
                        rows.append((strong, language, entry.get('Lemma', ''), order, meaning.get('LEXEntryCode') or '',
                                     json.dumps(domain_list), definition, json.dumps(glosses),
                                     ubs_text(sense.get('Comments'), language, hebrew).strip(), json.dumps(refs),
                                     1 if sense.get('AIGenerated') else 0))
                        for d in domain_list:
                            if d['code']:
                                words.append((language, d['code'], strong, entry.get('Lemma', ''), ', '.join(glosses[:3])))
                    order += 1
        db.executemany('INSERT INTO senses VALUES(?,?,?,?,?,?,?,?,?,?,?)', rows)
        db.executemany('INSERT INTO domain_words VALUES(?,?,?,?,?)', words)
        name = 'UBS Greek New Testament dictionary' if language == 'G' else 'UBS Biblical Hebrew dictionary'
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (f'ubs-{language}', 'senses', name, 'UBS',
                                                                 SENSES_ATTRIBUTION[language], len(rows), count))
        log(f'{name}: {len(rows):,} meanings')
        count += 1
    return count


def chapter_counts(db):
    """(book, chapters) for the reference parser, from the translations just loaded."""
    counts = dict(db.execute('SELECT book, MAX(chapter) FROM bible GROUP BY book').fetchall())
    return [(b, counts.get(b, 150)) for b in BOOKS]


def load(home, folder, log=print):
    """Builds library.sqlite3 from what the folder holds, replacing the old one only when done."""
    folder = Path(folder).expanduser()
    target = database(home)
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    done = False
    try:
        db.execute('PRAGMA page_size = 16384')
        db.executescript(SCHEMA)
        parts = load_translations(db, folder, log)
        parts += load_commentaries(db, folder, log)
        parts += load_fathers(db, folder, log)
        parts += load_topics(db, folder, log)
        parts += load_thompson(db, folder, chapter_counts(db), log)
        parts += load_openbible(db, folder, log)
        parts += manser.load(db, folder, log, chapter_counts(db))  # Manser's Dictionary of Bible Themes, flat topics
        parts += load_creeds(db, folder, log, chapter_counts(db))
        parts += load_devotional(db, folder, log)
        parts += load_daily_light(db, folder, log, chapter_counts(db))
        parts += load_calendars(db, folder, log)
        parts += fiveday.load(db, folder, log, chapter_counts(db))  # the Five Day Bible Reading Schedule (server/fiveday.py)
        parts += joshua.load(db, folder, log)  # Joshua Project's unreached people groups (server/joshua.py)
        # Koechlin's Day by Day (a five-year plan) and Faith's Checkbook (server/devotionals.py).
        parts += devotionals.load(db, folder, log, chapter_counts(db), osis_range, kjv_counts(folder))
        parts += load_dictionaries(db, folder, log, chapter_counts(db))
        parts += load_lexicons(db, folder, log)
        parts += load_tyndale_articles(db, folder, log)
        parts += atlas.load(db, folder, log)
        parts += media.load(db, folder, log, kjv_layouts(folder), osis_range)
        parts += macarthur.load(db, folder, log, chapter_counts(db))
        parts += ivp.load(db, folder, log, chapter_counts(db))
        parts += lasb.load(db, folder, log, chapter_counts(db))  # the Life Application Study Bible and its NIV
        parts += quest.load(db, folder, log, chapter_counts(db))  # the Quest Study Bible's notes
        parts += rhb.load(db, folder, log, chapter_counts(db))  # the Reformation Heritage KJV Study Bible's notes
        parts += nkjv.load(db, folder, log, chapter_counts(db))  # the NKJV Study Bible's notes and helps
        parts += tgc.load(db, folder, log, order=len(COMMENTARIES))  # TGC's Bible Commentary (server/tgc.py)
        parts += garland.load(db, folder, log, order=len(COMMENTARIES) + 1)  # Garland on Revelation (server/garland.py)
        parts += pbdigest.load(db, folder, log, order=len(COMMENTARIES) + 3)  # MacDonald's OT Digest (server/pbdigest.py)
        parts += keller_romans.load(db, folder, log, order=len(COMMENTARIES) + 5)  # Keller's Romans For You (server/keller_romans.py)
        parts += nt_use_of_ot.load(db, folder, log, order=len(COMMENTARIES) + 6)  # Beale and Carson (server/nt_use_of_ot.py)
        parts += bbc.load(db, folder, log, order=len(COMMENTARIES) + 7)  # MacDonald's Believer's Bible Commentary (server/bbc.py)
        parts += aquifer.load(db, folder, log, chapter_counts(db))  # Biblica's study notes, SIL's translator's notes
        parts += septuagint.load(db, folder, log, BY_USFM)
        parts += bibles.load(db, folder, log, scratch=target.parent)
        parts += bsb.load(db, folder, log, BOOKS)
        parts += variants.load_bible(db, folder, log)  # SBLGNT's Greek, to compare (server/variants.py)
        hebrew = hebrew_numbering(folder)
        parts += load_parallels(db, folder, log, hebrew)
        parts += nt_use_of_ot.load_uses(db, folder, log)  # the NT's uses of the OT, after the parallels (lane used-in-the-nt)
        # Robertson's Harmony of the Gospels: its sections in order (server/harmony.py).
        parts += harmony.load(db, folder, log)
        parts += load_senses(db, folder, log, hebrew)
        # BDB, the full LSJ and the Hebrew, Aramaic and Greek grammars (server/language.py).
        parts += language.load(db, folder, log, hebrew)
        # Dictionaries added 2026-10-07 (docs/content-plan.md 4, 11, 12, 19).
        parts += stem.load_morrish(db, folder, log, order=10)
        parts += ubsffr.load(db, folder, log, hebrew)
        parts += utley.load_topics(db, folder, log)
        parts += unfoldingword.load(db, folder, log, chapter_counts(db))
        if not parts:
            raise ValueError('Nothing to load in that folder: run `python3 -m server.opendata` first')
        # The word each verse turns on, from the BSB tables, commentaries and dictionaries just
        # loaded (server/verse_words.py). Derived, not a source, so it isn't counted as a part.
        verse_words.build(db, log)
        db.executescript(INDEXES)
        db.execute('ANALYZE')
        db.commit()
        # Compacting needs room for two more copies, and other work shares the disk; on a nearly
        # full disk the library is left as built.
        if shutil.disk_usage(temp.parent).free > 3 * temp.stat().st_size + 2e9:
            db.execute('VACUUM')
        else:
            log('Not enough free disk space to compact the library; it is left as built.')
        done = True
    finally:
        db.close()
        if not done:
            temp.unlink(missing_ok=True)
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    return parts


# ---------------------------------------------------------------- reading


def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


def selection(data, most=50):
    """book, chapter, start, end from a request, checked."""
    book, chapter = data.get('book'), int(data.get('chapter'))
    start = int(data.get('start') or 1)
    end = int(data.get('end') or start)
    if book not in ORDER or not 1 <= start <= end or end - start >= most:
        raise ValueError(f'Choose up to {most} verses')
    return book, chapter, start, end


def label(book, start, finish):
    """Romans 8:1, Romans 8:1–4, Genesis 1:1–2:3, Psalm 23 (a whole chapter)."""
    (c1, v1), (c2, v2) = unposition(start), unposition(finish)
    name = 'Psalm' if book == 'Psalms' and c1 == c2 else book
    if v1 <= 1 and v2 >= 999 and c1 == c2:
        return f'{name} {c1}'
    v1 = max(v1, 1)
    if c1 == c2:
        v2 = max(v2, v1)  # never "Psalm 110:1–0"
        return f'{name} {c1}:{v1}' + (f'–{v2}' if v2 != v1 else '')
    return f'{name} {c1}:{v1}–{c2}:{v2}' if v2 < 999 else f'{name} {c1}:{v1}–{c2}'


def passage(study, book, start, finish, most=6):
    """A passage with your library's words, within its first chapter and at most `most` verses."""
    (chapter, first), (last_chapter, last) = unposition(start), unposition(finish)
    first = max(1, first)
    if last_chapter != chapter:
        last = 999
    verses = [dict(v) for v in study.execute("""SELECT verse,text FROM verses WHERE resource='NASB95' AND book=?
        AND chapter=? AND verse BETWEEN ? AND ? AND missing=0 ORDER BY verse LIMIT ?""", (book, chapter, first, last, most + 1))]
    more = len(verses) > most
    shown = verses[:most]
    return {'book': book, 'chapter': chapter, 'start': first, 'end': shown[-1]['verse'] if shown else first,
            'label': label(book, start, finish), 'continues': more or last_chapter != chapter, 'verses': shown}


def sources(home):
    if not installed(home):
        return {'installed': False, 'sources': []}
    db = connect(home)
    try:
        return {'installed': True, 'sources': [dict(r) for r in db.execute('SELECT * FROM sources ORDER BY kind, ord')]}
    finally:
        db.close()


def compare(study, home, data):
    """The chosen verses in each translation, beside your NASB95."""
    book, chapter, start, end = selection(data, 30)
    nasb = [dict(v) for v in study.execute("""SELECT verse,text FROM verses WHERE resource='NASB95' AND book=? AND chapter=?
        AND verse BETWEEN ? AND ? AND missing=0 ORDER BY verse""", (book, chapter, start, end))]
    if not installed(home):
        return {'installed': False, 'nasb': nasb, 'translations': []}
    wanted = [s for s in (data.get('sources') or '').split(',') if s]
    db = connect(home)
    try:
        out = []
        for s in db.execute("SELECT id,name,short,licence FROM sources WHERE kind='translation' ORDER BY ord").fetchall():
            if wanted and s['id'] not in wanted:
                continue
            rows = db.execute('SELECT verse,text,notes FROM bible WHERE source=? AND book=? AND chapter=? AND verse BETWEEN ? AND ? ORDER BY verse',
                              (s['id'], book, chapter, start, end)).fetchall()
            # A text numbered otherwise (the Vulgate's Psalm 22) gives its own number with the verse.
            own = bibles.numbers(db, s['id'], book, chapter) if rows else {}
            out.append({**dict(s), 'verses': [{'verse': r['verse'], 'text': r['text'],
                                               'notes': json.loads(r['notes']) if r['notes'] else [],
                                               **({'native': own[r['verse']]} if r['verse'] in own else {})} for r in rows]})
        lxx = septuagint.for_verses(db, BY_USFM, book, chapter, start, end) \
            if ORDER[book] < 39 and septuagint.installed(db) and (not wanted or 'LXX' in wanted) else []
        return {'installed': True, 'nasb': nasb, 'translations': out, 'septuagint': lxx,
                'septuagint_attribution': septuagint.ATTRIBUTION if lxx else None}
    finally:
        db.close()


def chapter_text(home, data):
    """A whole chapter of one translation, for reading it beside NASB95 verse by verse."""
    if not installed(home):
        return {'installed': False, 'verses': []}
    book, chapter, source = data.get('book'), int(data.get('chapter')), data.get('source')
    db = connect(home)
    try:
        if source in septuagint.COLUMNS:
            # The Septuagint (Brenton's English, the updated English or the Greek), put at the NASB95 verse
            # each Septuagint verse is mapped to.
            if not septuagint.installed(db):
                raise ValueError('The Septuagint isn’t loaded')
            s = db.execute('SELECT id,name,short,licence FROM sources WHERE id=?', (source,)).fetchone()
            if not s:
                raise ValueError('That form of the Septuagint isn’t loaded')
            verses = {}
            for v in septuagint.for_verses(db, BY_USFM, book, chapter, 1, 999):
                words = v[septuagint.COLUMNS[source]]
                if words:
                    text = verses.get(v['verse'], {}).get('text')
                    if not text or words not in text:
                        verses[v['verse']] = {'verse': v['verse'], 'heading': None, 'lxx': v['lxx'] if v['renumbered'] else None,
                                              'text': ((text + ' ') if text else '') + words, 'loose': v['loose']}
            return {'installed': True, **dict(s), 'verses': list(verses.values())}
        s = db.execute("SELECT id,name,short,licence FROM sources WHERE kind='translation' AND id=?", (source,)).fetchone()
        if not s:
            raise ValueError('That translation isn’t loaded')
        rows = db.execute('SELECT verse,text,heading FROM bible WHERE source=? AND book=? AND chapter=? ORDER BY verse',
                          (source, book, chapter)).fetchall()
        own = bibles.numbers(db, source, book, chapter)
        return {'installed': True, **dict(s), 'verses': [{**dict(r), **({'native': own[r['verse']]} if r['verse'] in own else {})}
                                                          for r in rows]}
    finally:
        db.close()


def commentary(home, data):
    """What each commentary says on the chosen verses: every comment whose verses overlap them (a
    section of Matthew Henry's takes in the verses it covers). A verse-by-verse commentary with
    nothing on them gives its nearest earlier note, marked as such. A chapter's or psalm's
    overview comes with its commentary."""
    book, chapter, start, end = selection(data)
    if not installed(home):
        return {'installed': False, 'commentaries': []}
    wanted = data.get('source')
    db = connect(home)
    try:
        out = []
        for s in db.execute("SELECT id,name,short,licence FROM sources WHERE kind='commentary' ORDER BY ord").fetchall():
            if wanted and s['id'] != wanted:
                continue
            rows = [dict(r) for r in db.execute("""SELECT verse,last,text FROM comments WHERE source=? AND book=? AND chapter=?
                AND verse<=? AND last>=? ORDER BY verse,last,rowid""", (s['id'], book, chapter, end, start))]
            # Comments starting on these verses first, then those on a longer passage taking them in.
            rows.sort(key=lambda r: (r['verse'] < start, r['verse'], r['last']))
            if not rows:
                before = db.execute("""SELECT verse,last,text FROM comments WHERE source=? AND book=? AND chapter=? AND verse<?
                    ORDER BY verse DESC,rowid DESC LIMIT 1""", (s['id'], book, chapter, start)).fetchone()
                if before:
                    rows.insert(0, {**dict(before), 'earlier': True})
            intro = db.execute('SELECT 1 FROM intros WHERE source=? AND book=?', (s['id'], book)).fetchone()
            overview = db.execute('SELECT text FROM chapter_intros WHERE source=? AND book=? AND chapter=?',
                                  (s['id'], book, chapter)).fetchone()
            beside = []
            if s['id'] == 'tyndale':
                first, last_pos = position(chapter, start), position(chapter, end)
                beside = [dict(r) for r in db.execute("""SELECT DISTINCT a.id,a.source,a.title FROM article_refs r
                    JOIN articles a ON a.id=r.article WHERE r.main=1 AND r.book=? AND r.start<=? AND r.finish>=?
                    AND a.source IN ('tyndale-profiles','tyndale-themes') ORDER BY a.source DESC,a.title""",
                                                      (book, last_pos, first))]
            out.append({**dict(s), 'entries': rows, 'introduction': bool(intro), 'sections': s['id'] in SECTIONED,
                        'overview': overview[0] if overview else None, 'articles': beside})
        return {'installed': True, 'commentaries': out}
    finally:
        db.close()


def chapter_commentary(home, data):
    """A commentary on a whole chapter, for reading beside the text: every comment in verse order
    (a section that started in the chapter before comes first), the chapter's overview, whether the
    commentary introduces the book, Tyndale's profiles and themes on the chapter; and how much each
    commentary has on this chapter, so the reader can choose."""
    book, chapter = data.get('book'), int(data.get('chapter') or 0)
    if book not in ORDER or not 1 <= chapter <= 150:
        raise ValueError('Choose a book and chapter')
    if not installed(home):
        return {'installed': False, 'sources': [], 'commentary': None}
    db = connect(home)
    try:
        counts = dict(db.execute('SELECT source,COUNT(*) FROM comments WHERE book=? AND chapter=? GROUP BY source',
                                 (book, chapter)).fetchall())
        overviews = {r[0] for r in db.execute('SELECT source FROM chapter_intros WHERE book=? AND chapter=?', (book, chapter))}
        sources = [{**dict(s), 'count': counts.get(s['id'], 0), 'overview': s['id'] in overviews} for s in db.execute(
            "SELECT id,name,short,licence FROM sources WHERE kind='commentary' ORDER BY ord")]
        chosen = next((s for s in sources if s['id'] == data.get('source')), None)
        if not chosen:
            return {'installed': True, 'book': book, 'chapter': chapter, 'sources': sources, 'commentary': None}
        entries = [dict(r) for r in db.execute("""SELECT verse,last,text FROM comments WHERE source=? AND book=? AND chapter=?
            ORDER BY verse,last,rowid""", (chosen['id'], book, chapter))]
        overview = db.execute('SELECT text FROM chapter_intros WHERE source=? AND book=? AND chapter=?',
                              (chosen['id'], book, chapter)).fetchone()
        intro = db.execute('SELECT 1 FROM intros WHERE source=? AND book=?', (chosen['id'], book)).fetchone()
        articles = []
        if chosen['id'] == 'tyndale':
            for r in db.execute("""SELECT DISTINCT a.id,a.source,a.title,r.start,r.finish FROM article_refs r JOIN articles a
                    ON a.id=r.article WHERE r.main=1 AND r.book=? AND r.start<=? AND r.finish>=?
                    AND a.source IN ('tyndale-profiles','tyndale-themes') ORDER BY r.start,a.title""",
                                (book, position(chapter, 999), position(chapter, 0))):
                if r['id'] not in {a['id'] for a in articles}:
                    (c1, v1) = unposition(r['start'])
                    articles.append({'id': r['id'], 'source': r['source'], 'title': r['title'],
                                     'verse': v1 if c1 == chapter else 1})
        return {'installed': True, 'book': book, 'chapter': chapter, 'sources': sources,
                'commentary': {**chosen, 'entries': entries, 'overview': overview[0] if overview else None,
                               'introduction': bool(intro), 'sections': chosen['id'] in SECTIONED, 'articles': articles}}
    finally:
        db.close()


SMALL_WORDS = {'the', 'and', 'for', 'with', 'from', 'that', 'this', 'his', 'her', 'its', 'new', 'old', 'testament', 'book'}


def words_in(study, book, chapter, start, end):
    """The selected verses' words (NASB95), lower case, crudely singular, for ranking by name."""
    text = ' '.join(r[0] for r in study.execute("""SELECT text FROM verses WHERE resource='NASB95' AND book=? AND chapter=?
        AND verse BETWEEN ? AND ? AND missing=0""", (book, chapter, start, end)))
    return {w.rstrip('s') for w in re.findall(r"[a-z]+", text.lower()) if len(w) > 2}


def named_here(title, words):
    """True when a title's own words are in the verses (Rod, Shadow of Death, Shepherd)."""
    wanted = [w.rstrip('s') for w in re.findall(r"[a-z]+", title.lower()) if len(w) > 2 and w not in SMALL_WORDS]
    return bool(wanted) and any(w in words for w in wanted)


def articles_for(study, home, data):
    """Dictionary articles (ISBE, Smith's) that cite the chosen verses: those named by the verses'
    own words first, then the most specific (citing fewest passages)."""
    book, chapter, start, end = selection(data)
    if not installed(home):
        return {'installed': False, 'articles': []}
    first, last = position(chapter, start), position(chapter, end)
    db = connect(home)
    try:
        rows = db.execute("""SELECT a.id,a.source,a.title,a.refs FROM articles a WHERE a.id IN (SELECT article FROM article_refs
            WHERE book=? AND start<=? AND finish>=?) ORDER BY a.refs,a.title""", (book, last, first)).fetchall()
        words = words_in(study, book, chapter, start, end)
        rank = {'tyndale-themes': 0, 'tyndale-profiles': 0, 'tyndale-dictionary': 1, 'isbe': 2, 'smith': 3}
        rows = sorted(rows, key=lambda r: (not named_here(r['title'], words), rank.get(r['source'], 4)))[:60]
        return {'installed': True, 'articles': [{**dict(r), 'snippet': snippet(db, r['id'])} for r in rows]}
    finally:
        db.close()


def snippet(db, ident, size=160):
    text = db.execute('SELECT text FROM articles WHERE id=?', (ident,)).fetchone()[0]
    first = ' '.join(text.split())[:size]
    return first + ('…' if len(text) > size else '')


def find_articles(home, text, limit=20, exact=False):
    """Dictionary articles by title."""
    text = (text or '').strip()
    if not installed(home) or not text:
        return []
    db = connect(home)
    try:
        if exact:
            rows = db.execute("""SELECT id,source,title,refs FROM articles WHERE title=? COLLATE NOCASE ORDER BY
                CASE source WHEN 'tyndale-dictionary' THEN 0 WHEN 'tyndale-profiles' THEN 1 WHEN 'tyndale-themes' THEN 2
                WHEN 'isbe' THEN 3 ELSE 4 END, LENGTH(text) DESC""", (text,))
        else:
            rows = db.execute("""SELECT id,source,title,refs FROM articles WHERE title LIKE ?
                ORDER BY title=? COLLATE NOCASE DESC, title LIKE ? DESC, LENGTH(text) DESC LIMIT ?""",
                              (f'%{text}%', text, f'{text}%', limit))
        return [dict(r) for r in rows]
    finally:
        db.close()


def article(study, home, data):
    """One dictionary article: its text and the passages it cites (your library's words for the first few)."""
    if not installed(home):
        return {'installed': False}
    db = connect(home)
    try:
        a = db.execute('SELECT * FROM articles WHERE id=?', (int(data.get('id')),)).fetchone()
        if not a:
            raise ValueError('That article isn’t in the library')
        refs = db.execute('SELECT book,start,finish FROM article_refs WHERE article=? ORDER BY rowid', (a['id'],)).fetchall()
        source = db.execute('SELECT name,licence FROM sources WHERE id=?', (a['source'],)).fetchone()
        others = [dict(r) for r in db.execute('SELECT id,source,title FROM articles WHERE title=? COLLATE NOCASE AND id<>?',
                                              (a['title'], a['id']))]
    finally:
        db.close()
    passages = []
    for n, r in enumerate(refs[:300]):
        if n < 40:
            passages.append(passage(study, r['book'], r['start'], r['finish'], most=2))
        else:
            c, v = unposition(r['start'])
            passages.append({'book': r['book'], 'chapter': c, 'start': max(v, 1), 'end': max(v, 1),
                             'label': label(r['book'], r['start'], r['finish']), 'verses': []})
    return {'installed': True, 'id': a['id'], 'source': a['source'], 'title': a['title'], 'text': a['text'],
            'source_name': source['name'] if source else '', 'attribution': source['licence'] if source else '',
            'refs': len(refs), 'passages': passages, 'also': others}


def introduction(home, data):
    """A commentary's introduction to a book (Tyndale's unless another is asked for)."""
    if not installed(home):
        return {'installed': False}
    book, source = data.get('book'), data.get('source') or 'tyndale'
    db = connect(home)
    try:
        others = [dict(r) for r in db.execute("""SELECT s.id,s.short,s.name FROM intros i JOIN sources s ON s.id=i.source
            WHERE i.book=? ORDER BY s.ord""", (book,))]
        row = db.execute("""SELECT i.text,s.name,s.licence FROM intros i JOIN sources s ON s.id=i.source
            WHERE i.source=? AND i.book=?""", (source, book)).fetchone()
        if not row and others:
            source = others[0]['id']
            row = db.execute("""SELECT i.text,s.name,s.licence FROM intros i JOIN sources s ON s.id=i.source
                WHERE i.source=? AND i.book=?""", (source, book)).fetchone()
        if not row:
            raise ValueError(f'No introduction to {book} in the library')
        return {'installed': True, 'book': book, 'source': source, 'name': row['name'], 'licence': row['licence'],
                'text': row['text'], 'others': others}
    finally:
        db.close()


def fathers(home, data):
    """The church fathers on the chosen verses, oldest first, a page at a time. Comments on a
    long passage (more than a chapter) come after those on these verses."""
    book, chapter, start, end = selection(data)
    if not installed(home):
        return {'installed': False, 'entries': []}
    first, last = position(chapter, start), position(chapter, end)
    offset = max(0, int(data.get('offset') or 0))
    limit = min(50, int(data.get('limit') or 10))
    who = data.get('father')
    db = connect(home)
    try:
        where = 'c.book=? AND c.start<=? AND c.finish>=?'
        params = [book, last, first]
        writers = [dict(r) for r in db.execute(f"""SELECT c.father AS name,COUNT(*) AS n,MIN(c.year) AS year FROM father_comments c
            WHERE {where} GROUP BY c.father ORDER BY year,name""", params)]
        if who:
            where += ' AND c.father=?'
            params.append(who)
        total = db.execute(f'SELECT COUNT(*) FROM father_comments c WHERE {where}', params).fetchone()[0]
        rows = db.execute(f"""SELECT c.*,f.category,f.wiki FROM father_comments c LEFT JOIN fathers f ON f.name=c.father
            WHERE {where} ORDER BY (c.finish-c.start) > 1000, c.year, c.father, c.start LIMIT ? OFFSET ?""",
                          [*params, limit, offset]).fetchall()
        entries = [{'id': r['id'], 'father': r['father'], 'year': r['year'] if r['year'] < 9999 else None,
                    'category': r['category'], 'title': r['title'], 'url': r['url'], 'note': r['note'],
                    'on': label(book, r['start'], r['finish']), 'text': r['text']} for r in rows]
        return {'installed': True, 'total': total, 'offset': offset, 'writers': writers, 'entries': entries,
                'attribution': FATHERS_ATTRIBUTION}
    finally:
        db.close()


def topics_for(home, data, study=None):
    """Topics (Nave's, Torrey's) that list the chosen verses: those named by the verses' own words
    first (with your library's text to hand), then the most specific."""
    book, chapter, start, end = selection(data)
    if not installed(home):
        return {'installed': False, 'topics': []}
    first, last = position(chapter, start), position(chapter, end)
    db = connect(home)
    try:
        rows = db.execute("""SELECT t.id,t.source,t.name,t.refs,GROUP_CONCAT(DISTINCT r.heading) AS headings
            FROM topic_refs r JOIN topics t ON t.id=r.topic WHERE r.book=? AND r.start<=? AND r.finish>=?
            AND r.finish-r.start < 3000 AND t.source<>'openbible' GROUP BY t.id ORDER BY t.refs""", (book, last, first)).fetchall()
        if study is not None:
            words = words_in(study, book, chapter, start, end)
            rows = sorted(rows, key=lambda r: not named_here(r['name'], words))
        return {'installed': True, 'topics': [{**dict(r), 'headings': [h for h in (r['headings'] or '').split(',') if h][:3]}
                                              for r in rows[:60]]}
    finally:
        db.close()


def topic_keys(db):
    """{topic id: durable key}: its index and name (`nave|Adoption`), with a count for the few
    names an index uses twice, so references survive rebuilding the library."""
    keys, seen = {}, {}
    for r in db.execute('SELECT id,source,name FROM topics ORDER BY id'):
        base = f"{r['source']}|{r['name']}"
        seen[base] = seen.get(base, 0) + 1
        keys[r['id']] = base if seen[base] == 1 else f'{base}|{seen[base]}'
    return keys


def find_topics(home, text, limit=20):
    """Topics by name: exact, then starting with, then containing."""
    text = (text or '').strip()
    if not installed(home) or not text:
        return []
    db = connect(home)
    try:
        return [dict(r) for r in db.execute("""SELECT id,source,name,refs FROM topics WHERE name LIKE ?
            ORDER BY name=? COLLATE NOCASE DESC, name LIKE ? DESC, refs DESC LIMIT ?""",
                                            (f'%{text}%', text, f'{text}%', limit))]
    finally:
        db.close()


def topic(study, home, data):
    """One topic: its headings with every passage under them (your library's words for the first
    `with_text`), and your notes on any of them."""
    if not installed(home):
        return {'installed': False}
    db = connect(home)
    try:
        t = db.execute('SELECT * FROM topics WHERE id=?', (int(data.get('id')),)).fetchone()
        if not t:
            raise ValueError('That topic isn’t in the library')
        refs = db.execute('SELECT * FROM topic_refs WHERE topic=? ORDER BY ord', (t['id'],)).fetchall()
        source = db.execute('SELECT name,licence FROM sources WHERE id=?', (t['source'],)).fetchone()
        others = [dict(r) for r in db.execute('SELECT id,source,name,refs FROM topics WHERE name=? COLLATE NOCASE AND id<>?',
                                              (t['name'], t['id']))]
    finally:
        db.close()
    with_text = min(400, int(data.get('with_text') or 150))
    sections, places = [], []
    for n, r in enumerate(refs):
        if not sections or sections[-1]['heading'] != r['heading']:
            sections.append({'heading': r['heading'], 'level': r['level'], 'passages': []})
        if n < with_text:
            item = passage(study, r['book'], r['start'], r['finish'], most=3)
        else:
            c, v = unposition(r['start'])
            item = {'book': r['book'], 'chapter': c, 'start': max(v, 1), 'end': max(v, 1),
                    'label': label(r['book'], r['start'], r['finish']), 'verses': []}
        sections[-1]['passages'].append(item)
        (c1, v1), (c2, v2) = unposition(r['start']), unposition(r['finish'])
        if c1 == c2 and v2 - v1 < 60:
            places.extend((r['book'], c1, v) for v in range(max(v1, 1), v2 + 1))
    from server.people import your_notes
    return {'installed': True, 'id': t['id'], 'name': t['name'], 'source': t['source'], 'refs': t['refs'],
            **({'about': t['about']} if 'about' in t.keys() and t['about'] else {}),
            'source_name': source['name'] if source else '', 'attribution': source['licence'] if source else '',
            'sections': sections, 'also': others, 'notes': your_notes(study, places)}


CREED_ORDER = ['westminster_confession_of_faith', 'westminster_shorter_catechism', 'westminster_larger_catechism',
               'heidelberg_catechism', 'london_baptist_1689', 'belgic_confession_of_faith', 'canons_of_dort',
               'nicene_creed', 'apostles_creed', 'athanasian_creed', 'chalcedonian_definition']


def creed_rank(cid):
    return CREED_ORDER.index(cid) if cid in CREED_ORDER else len(CREED_ORDER)


def confessions_for(home, data):
    """Confession sections and catechism answers that cite the chosen verses as proof."""
    book, chapter, start, end = selection(data)
    if not installed(home):
        return {'installed': False, 'items': []}
    first, last = position(chapter, start), position(chapter, end)
    db = connect(home)
    try:
        rows = db.execute("""SELECT DISTINCT c.id AS creed,c.title AS document,c.year,i.ord,i.label,i.title,i.question,i.text
            FROM creed_proofs p JOIN creed_items i ON i.creed=p.creed AND i.ord=p.item JOIN creeds c ON c.id=p.creed
            WHERE p.book=? AND p.start<=? AND p.finish>=?""", (book, last, first)).fetchall()
    finally:
        db.close()
    items = sorted((dict(r) for r in rows), key=lambda r: (creed_rank(r['creed']), r['year'], r['ord']))
    for item in items:
        item['text'] = item['text'][:400] + ('…' if len(item['text']) > 400 else '')
    return {'installed': True, 'items': items, 'attribution': CREEDS_ATTRIBUTION}


def creeds_list(home):
    if not installed(home):
        return {'installed': False, 'creeds': []}
    db = connect(home)
    try:
        found = sorted((dict(r) for r in db.execute('SELECT * FROM creeds')), key=lambda r: (creed_rank(r['id']), r['year']))
    finally:
        db.close()
    return {'installed': True, 'creeds': found, 'attribution': CREEDS_ATTRIBUTION}


def creed(study, home, data):
    """A whole confession or catechism; the item asked for comes with its proof texts in your
    library's words, the others with their references."""
    if not installed(home):
        return {'installed': False}
    db = connect(home)
    try:
        c = db.execute('SELECT * FROM creeds WHERE id=?', (data.get('id'),)).fetchone()
        if not c:
            raise ValueError('That document isn’t in the library')
        chosen = int(data['item']) if str(data.get('item', '')).isdigit() else None
        items = [dict(r) for r in db.execute('SELECT ord,label,title,question,text FROM creed_items WHERE creed=? ORDER BY ord', (c['id'],))]
        proofs = {}
        for r in db.execute('SELECT item,book,start,finish FROM creed_proofs WHERE creed=? ORDER BY rowid', (c['id'],)).fetchall():
            proofs.setdefault(r['item'], []).append(r)
    finally:
        db.close()
    for item in items:
        found = proofs.get(item['ord'], [])
        if item['ord'] == chosen:
            item['proofs'] = [passage(study, r['book'], r['start'], r['finish'], most=4) for r in found]
        else:
            item['proofs'] = []
            for r in found:
                (c1, v1), (c2, v2) = unposition(r['start']), unposition(r['finish'])
                item['proofs'].append({'label': label(r['book'], r['start'], r['finish']), 'book': r['book'], 'chapter': c1,
                                       'start': max(1, v1), 'end': v2 if c2 == c1 and v2 < 999 else max(1, v1)})
    return {'installed': True, **dict(c), 'items': items, 'chosen': chosen, 'attribution': CREEDS_ATTRIBUTION}


def devotional(study, home, data):
    """Spurgeon's Morning and Evening for a day (MM-DD), each with its verse in your library's words."""
    if not installed(home):
        return {'installed': False, 'readings': []}
    day = data.get('day') or ''
    if not re.match(r'^\d\d-\d\d$', day):
        raise ValueError('Give a day as MM-DD')
    db = connect(home)
    try:
        # Spurgeon's own readings: the table also holds Faith's Checkbook and Koechlin's Day by Day.
        rows = db.execute('SELECT * FROM devotional WHERE source=? AND day=? ORDER BY time DESC', (DEVOTIONAL[0], day)).fetchall()
        source = db.execute("SELECT name,licence FROM sources WHERE id=?", (DEVOTIONAL[0],)).fetchone()
        checkbook = db.execute('SELECT d.*, s.name, s.licence FROM devotional d JOIN sources s ON s.id=d.source '
                               'WHERE d.source=? AND d.day=?', (devotionals.CHECKBOOK[0], day)).fetchone()
    finally:
        db.close()
    readings = []
    for r in rows:
        item = {k: r[k] for k in ['day', 'time', 'title', 'quote', 'text']}
        item['passage'] = passage(study, r['book'], r['start'], r['finish'], most=4) if r['book'] else None
        readings.append(item)
    extra = {}
    if checkbook:
        extra['checkbook'] = {**{k: checkbook[k] for k in ['day', 'title', 'quote', 'text', 'name', 'licence']},
                              'passage': passage(study, checkbook['book'], checkbook['start'], checkbook['finish'], most=4)
                              if checkbook['book'] else None}
    db = connect(home)
    try:
        chains = db.execute('SELECT time,refs FROM daily_light WHERE day=? ORDER BY time DESC', (day,)).fetchall()
    finally:
        db.close()
    light = [{'time': c['time'], 'passages': [passage(study, b, a, f, most=3) for b, a, f in json.loads(c['refs'])]}
             for c in chains]
    return {'installed': True, 'readings': readings, 'name': source['name'] if source else '',
            'attribution': source['licence'] if source else '', 'daily_light': light, **extra}


def parallels_for(study, home, data):
    """Parallel passages: the same events or words elsewhere, and Old Testament words quoted in the New."""
    book, chapter, start, end = selection(data)
    if not installed(home):
        return {'installed': False, 'sets': []}
    first, last = position(chapter, start), position(chapter, end)
    db = connect(home)
    try:
        groups = [r[0] for r in db.execute('SELECT DISTINCT grp FROM parallels WHERE book=? AND start<=? AND finish>=? ORDER BY grp',
                                           (book, last, first))]
        members = {g: db.execute('SELECT book,start,finish FROM parallels WHERE grp=? ORDER BY rowid', (g,)).fetchall()
                   for g in groups[:20]}
    finally:
        db.close()
    sets, seen = [], set()
    for g, rows in members.items():
        here = [m for m in rows if m['book'] == book and m['start'] <= last and m['finish'] >= first]
        others = [m for m in rows if m not in here]
        key = tuple((m['book'], m['start'], m['finish']) for m in others)
        if not others or key in seen:
            continue
        seen.add(key)
        sets.append({'here': label(book, here[0]['start'], here[0]['finish']) if here else '',
                     'passages': [passage(study, m['book'], m['start'], m['finish'], most=4) for m in others]})
    # Where the New Testament quotes the Old, the Septuagint is often the wording it follows.
    db = connect(home)
    try:
        if septuagint.installed(db):
            for s in sets:
                for p in s['passages']:
                    if ORDER[p['book']] < 39:
                        found = septuagint.for_verses(db, BY_USFM, p['book'], p['chapter'], p['start'], p['end'])
                        if found:
                            p['septuagint'] = {'label': ', '.join(dict.fromkeys(f['lxx'] for f in found)),
                                               'english': ' '.join(dict.fromkeys(f['english'] for f in found if f['english']))}
    finally:
        db.close()
    return {'installed': True, 'sets': sets, 'attribution': PARALLELS_ATTRIBUTION, 'uses': nt_uses(home, book, first, last)}


def nt_uses(home, book, first, last):
    """Where the New Testament uses these verses, or which Old Testament texts these New Testament
    verses use (lane used-in-the-nt; the `nt_uses` table, from Beale and Carson's commentary and
    UBS's sets): {'heading', 'passages': [{'reference', 'source', 'section'}]}, or None. `section` is
    the Beale and Carson book's section discussing the use (books.sqlite3 `sections.ord`), or None."""
    old = ORDER.get(book, 99) < 39
    near, far = ('ot', 'nt') if old else ('nt', 'ot')
    db = connect(home)
    try:
        rows = db.execute(f'SELECT {far}_book, {far}_start, {far}_finish, source, section FROM nt_uses '
                          f'WHERE {near}_book=? AND {near}_start<=? AND {near}_finish>=? ORDER BY {far}_book, {far}_start',
                          (book, last, first)).fetchall()
    except sqlite3.OperationalError:
        return None  # a library built before the table
    finally:
        db.close()
    # In canonical order, the wider of two passages starting together first; a passage inside one
    # already listed (the same, or 1 Peter 2:22 within 2:22–25) gives it its section if it has none,
    # and one passage two sections discuss keeps the first (never a chance one).
    kept = []
    for b, start, finish, source, section in sorted(rows, key=lambda r: (ORDER.get(r[0], 99), r[1], -r[2],
                                                                          r[4] if r[4] is not None and r[4] >= 0 else 1 << 30)):
        section = section if section is not None and section >= 0 else None
        inside = next((k for k in kept if k[0] == b and k[1] <= start and finish <= k[2]), None)
        if inside:
            if inside[4] is None and section is not None:
                inside[3], inside[4] = source, section
            continue
        kept.append([b, start, finish, source, section])
    if not kept:
        return None
    return {'heading': 'Used in the New Testament' if old else 'From the Old Testament',
            'passages': [{'reference': label(b, s, f), 'source': source, 'section': section} for b, s, f, source, section in kept]}


def senses(home, data):
    """A Hebrew or Greek word's meanings from the UBS dictionaries: each with its semantic domain,
    definition, glosses and the verses it has that meaning in."""
    strong = str(data.get('strong') or '').strip().upper()
    m = re.match(r'^([HG])(\d{1,4})[A-Z]?$', strong)
    if not m:
        raise ValueError('Give a Strong’s number such as H7225 or G0025')
    if not installed(home):
        return {'installed': False, 'senses': []}
    bare = f'{m[1]}{int(m[2]):04d}'
    db = connect(home)
    try:
        rows = db.execute('SELECT * FROM senses WHERE strong=? ORDER BY lemma,ord', (bare,)).fetchall()
    finally:
        db.close()
    out = []
    for r in rows:
        refs = json.loads(r['refs'])
        # ubs_text again: a library built before it still holds the dictionaries' markup.
        out.append({'lemma': r['lemma'], 'code': r['code'], 'domains': json.loads(r['domains']), 'definition': ubs_text(r['definition']),
                    'glosses': [ubs_text(g) for g in json.loads(r['glosses'])], 'comments': ubs_text(r['comments']), 'machine': bool(r['machine']),
                    'count': len(refs), 'refs': [{'book': b, 'chapter': c, 'verse': v} for b, c, v in refs[:200]]})
    return {'installed': True, 'strong': bare, 'language': m[1], 'senses': out, 'attribution': SENSES_ATTRIBUTION[m[1]]}


def domain(home, data):
    """Every word given a meaning in one semantic domain (Louw–Nida for Greek, SDBH for Hebrew)."""
    language = data.get('language')
    code = data.get('code') or ''
    if language not in ('G', 'H') or not re.match(r'^\d+$', code):
        raise ValueError('Choose a domain')
    if not installed(home):
        return {'installed': False, 'words': []}
    db = connect(home)
    try:
        d = db.execute('SELECT label,description FROM domains WHERE language=? AND code=?', (language, code)).fetchone()
        words = [dict(r) for r in db.execute("""SELECT strong,lemma,MIN(gloss) AS gloss FROM domain_words
            WHERE language=? AND code=? GROUP BY strong,lemma ORDER BY lemma LIMIT 300""", (language, code))]
        parents = [dict(r) for r in db.execute("""SELECT code,label FROM domains WHERE language=? AND ? LIKE code || '%'
            AND code<>? ORDER BY LENGTH(code)""", (language, code, code))]
    finally:
        db.close()
    for w in words:
        w['gloss'] = ubs_text(w['gloss'])
    return {'installed': True, 'language': language, 'code': code, 'label': d['label'] if d else '',
            'description': ubs_text(d['description']) if d else '', 'parents': parents,
            'words': words, 'attribution': SENSES_ATTRIBUTION[language]}


def has_atlas(db):
    return bool(db.execute("SELECT 1 FROM sqlite_master WHERE name='geo'").fetchone()) and \
        bool(db.execute('SELECT 1 FROM geo LIMIT 1').fetchone())


def atlas_view(home, data):
    """Coastlines, lakes and rivers for one map (see server.atlas)."""
    if not installed(home):
        return {'installed': False}
    db = connect(home)
    try:
        return atlas.view(db, data) if has_atlas(db) else {'installed': False}
    finally:
        db.close()


def journeys(home, data):
    """The UBS Bible routes: all of them, or one (id) with its lines."""
    if not installed(home):
        return {'installed': False, 'routes': []}
    db = connect(home)
    try:
        if not db.execute("SELECT 1 FROM sqlite_master WHERE name='routes'").fetchone():
            return {'installed': False, 'routes': []}
        if data.get('id'):
            return {'installed': True, **atlas.route(db, data['id'])}
        if data.get('book'):
            return {'installed': True, 'here': atlas.told_in(db, data['book'], int(data.get('chapter') or 0))}
        return {'installed': True, 'routes': atlas.route_list(db), 'attribution': atlas.ROUTES_ATTRIBUTION}
    finally:
        db.close()


def interlinear(home, data):
    """The chosen verses word by word in the BSB's English order (the BSB translation tables)."""
    book, chapter, start, end = selection(data, 10)
    if not installed(home):
        return {'installed': False, 'verses': []}
    db = connect(home)
    try:
        if not bsb.installed(db):
            return {'installed': False, 'verses': []}
        return {'installed': True, 'verses': bsb.interlinear(db, book, chapter, start, end), 'attribution': bsb.ATTRIBUTION}
    finally:
        db.close()


def renderings(home, data):
    """How the BSB translates a Strong's number across the Bible."""
    if not installed(home):
        return {'installed': False, 'renderings': []}
    db = connect(home)
    try:
        if not bsb.installed(db):
            return {'installed': False, 'renderings': []}
        return {'installed': True, **bsb.renderings(db, str(data.get('strong') or '').upper()), 'attribution': bsb.ATTRIBUTION}
    finally:
        db.close()


def counts(home, data):
    """How much each resource has on the chosen verses, for the study tabs."""
    book, chapter, start, end = selection(data)
    if not installed(home):
        return {'installed': False}
    first, last = position(chapter, start), position(chapter, end)
    db = connect(home)
    try:
        one = lambda sql, *p: db.execute(sql, p).fetchone()[0]
        return {'installed': True,
                'translations': one("SELECT COUNT(*) FROM sources WHERE kind='translation'"),
                'commentary': one('SELECT COUNT(DISTINCT source) FROM comments WHERE book=? AND chapter=? AND verse<=?', book, chapter, end),
                'fathers': one('SELECT COUNT(*) FROM father_comments WHERE book=? AND start<=? AND finish>=?', book, last, first),
                'topics': one("""SELECT COUNT(DISTINCT topic) FROM topic_refs WHERE book=? AND start<=? AND finish>=?
                    AND finish-start<3000 AND topic NOT IN (SELECT id FROM topics WHERE source='openbible')""", book, last, first),
                'confessions': one("""SELECT COUNT(*) FROM (SELECT DISTINCT creed,item FROM creed_proofs
                    WHERE book=? AND start<=? AND finish>=?)""", book, last, first),
                'parallels': one('SELECT COUNT(DISTINCT grp) FROM parallels WHERE book=? AND start<=? AND finish>=?', book, last, first),
                'dictionary': one('SELECT COUNT(DISTINCT article) FROM article_refs WHERE book=? AND start<=? AND finish>=?',
                                  book, last, first),
                'commentary': one('SELECT COUNT(DISTINCT source) FROM comments WHERE book=? AND chapter=? AND verse<=?',
                                  book, chapter, end)}
    finally:
        db.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description='Load the open study library into Words of Life.')
    parser.add_argument('folder', type=Path, help='the folder server.opendata downloaded to')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    parts = load(home, args.folder, lambda line: print(line, flush=True))
    print(f'Loaded {parts} parts into {database(home)}.')
    # Spurgeon's sermons have their own database, built again only when its downloads have changed.
    from server import sermons
    if not sermons.refresh(home, args.folder, lambda line: print(line, flush=True)) and sermons.installed(home):
        print(f'{sermons.database(home)} is up to date.')
    # The classic books likewise (server.books).
    from server import books
    if not books.refresh(home, args.folder, lambda line: print(line, flush=True)) and books.installed(home):
        print(f'{books.database(home)} is up to date.')
    # SermonIndex's chosen preachers' sermons (server.sermonindex), after the books: a printed piece the
    # books already hold is left out.
    from server import sermonindex
    if not sermonindex.refresh(home, args.folder, lambda line: print(line, flush=True)) and sermonindex.installed(home):
        print(f'{sermonindex.database(home)} is up to date.')
    # What the books, sermons and vault are about (server.subjects), after the books: new sections'
    # meanings, then the subjects placed again when anything they're made from has changed.
    from server import subjects
    if not subjects.refresh(home, lambda line: print(line, flush=True)) and subjects.installed(home):
        print(f'{subjects.database(home)} is up to date.')
    # And the atlas's places, photographs and relief (server.geo).
    from server import geo
    if not geo.refresh(home, args.folder, lambda line: print(line, flush=True)) and geo.installed(home):
        print(f'{geo.database(home)} is up to date.')
    return 0


if __name__ == '__main__':
    sys.exit(main())

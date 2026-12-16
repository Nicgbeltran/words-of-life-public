"""The Library's catalog (lane Lib, docs/lanes/library.md): what each work in the library is and
when and who wrote it, for the Mac app's Library page (Model/Catalog.swift) and `wol library`.

Two jobs:

- **Traditions**, curated by hand here and written to shared/library-traditions.json, which the app
  bundles: six eras or movements (Church fathers, Reformation, Puritans, 18th–19th century, Brethren
  and dispensational, 20th century and today), an author → tradition table, and each work's
  tradition and date ("when"). A work is placed by its author's era or movement; one that can't be
  placed honestly (Philo, Josephus, Aquinas's Summa, Pascal, a medieval confession, a book whose
  writer is unknown) is left out rather than guessed. `python3 -m server.catalog` writes the file
  from the reference files in the data home (read only); `--check` lists the works and authors it
  doesn't place.
- **The list** (`works`): every work, in eleven kinds, with its tradition and, for a work read in
  the reader, whether the author is reading it or has finished it (the archive's book_study.places).
  Kinds, authors' full names and editions come from shared/library-kinds.json (lane reshelving),
  which the app reads too, so `wol library` and the Library agree.

Work keys: a reader work by its resource (`book:<books.id>`, `commentary:<sources.id>`,
`vault:<collection>`, `sermons:spurgeon`); a confession `creed:<creeds.id>`; a scanned book
`facsimile:<facsimiles.id>`; his own writing in the vault `mine:<documents.id>`; every other
library source `source:<sources.id>`. Never reads or
prints a book's text (some of it is copyrighted)."""
import argparse
import json
import os
import re
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'shared/library-traditions.json'
KINDS_FILE = ROOT / 'shared/library-kinds.json'

TRADITIONS = [
    {'id': 'fathers', 'name': 'Church fathers'},
    {'id': 'reformation', 'name': 'Reformation'},
    {'id': 'puritans', 'name': 'Puritans'},
    {'id': 'c18-19', 'name': '18th–19th century'},
    {'id': 'brethren', 'name': 'Brethren and dispensational'},
    {'id': 'modern', 'name': '20th century and today'},
]
TRADITION_IDS = {t['id'] for t in TRADITIONS}
PREFIXES = ('book:', 'commentary:', 'vault:', 'sermons:', 'creed:', 'facsimile:', 'source:')

# The eleven kinds, in the Library's order (the Mac app's Catalog.Kind names; lane reshelving).
KINDS = ['Bibles', 'Study Bibles', 'Commentaries', 'Reference', 'Books', 'Lives and letters', 'Sermons', 'Devotionals',
         'Confessions', 'Hymns', 'Mine']
# shared/library-kinds.json's names for them (Catalog.Kind's raw values).
KIND_KEYS = dict(zip(['bibles', 'studyBibles', 'commentaries', 'reference', 'books', 'lives', 'sermons', 'devotionals',
                      'confessions', 'hymns', 'mine'], KINDS))
SOURCE_KINDS = {
    **dict.fromkeys(('translation', 'septuagint', 'apocrypha', 'harmony', 'alignment'), 'Bibles'),
    **dict.fromkeys(('dictionary', 'lexicon', 'grammar', 'topics', 'senses', 'parallels', 'pictures', 'maps', 'atlas'), 'Reference'),
    'fathers': 'Commentaries',
    **dict.fromkeys(('devotional', 'calendar'), 'Devotionals'),
    'hymns': 'Hymns',
}
STUDY_NOTES = 'Study notes'

# Writers by era or movement: every author of a classic book, a vault book or a commentary that can
# be placed. The app falls back on this for a work with no entry of its own (a new vault book).
AUTHORS = {
    # Church fathers (to about 600)
    'Augustine': 'fathers', 'John Chrysostom': 'fathers', 'Ignatius of Antioch': 'fathers', 'Irenaeus': 'fathers',
    'Tertullian': 'fathers', 'Gregory Thaumaturgus': 'fathers', 'Ante-Nicene and Nicene and Post-Nicene Fathers': 'fathers',
    # Reformation (the 1500s)
    'John Calvin': 'reformation', 'Martin Luther': 'reformation', 'John Foxe': 'reformation', 'Ulrich Zwingli': 'reformation',
    'Heinrich Bullinger': 'reformation', 'Zacharias Ursinus': 'reformation', 'Guido de Bres': 'reformation',
    'Martin Bucer': 'reformation', 'The Geneva translators': 'reformation',
    # Puritans (English and Scottish Puritans and nonconformists of the 1600s)
    'John Owen': 'puritans', 'John Flavel': 'puritans', 'Thomas Watson': 'puritans', 'Richard Baxter': 'puritans',
    'William Bridge': 'puritans', 'William Gurnall': 'puritans', 'Matthew Poole': 'puritans', 'Matthew Henry': 'puritans',
    'John Bunyan': 'puritans', 'Jeremiah Burroughs': 'puritans', 'Richard Sibbes': 'puritans', 'William Ames': 'puritans',
    'John Trapp': 'puritans', 'John Lightfoot': 'puritans', 'William Burkitt': 'puritans', 'Westminster Assembly': 'puritans',
    'Benjamin Keach': 'puritans',
    'Thomas Manton': 'puritans', 'Thomas Boston': 'puritans', 'Henry Scougal': 'puritans', 'William Guthrie': 'puritans',
    'Samuel Rutherford': 'puritans',
    # The 18th and 19th centuries
    'Jonathan Edwards': 'c18-19', 'John Gill': 'c18-19', 'John Wesley': 'c18-19', 'George Whitefield': 'c18-19',
    'Isaac Watts': 'c18-19', 'William Law': 'c18-19', 'John Newton': 'c18-19', 'John Newton and William Cowper': 'c18-19',
    'Adam Clarke': 'c18-19', 'Albert Barnes': 'c18-19', 'Charles Hodge': 'c18-19', 'C. H. Spurgeon': 'c18-19',
    'Spurgeon': 'c18-19', 'J. C. Ryle': 'c18-19', 'Alfred Edersheim': 'c18-19', 'Alexander Maclaren': 'c18-19',
    'A. B. Bruce': 'c18-19', 'Richard Chenevix Trench': 'c18-19', 'F. B. Meyer': 'c18-19', 'Philip Schaff': 'c18-19',
    'Horatius Bonar': 'c18-19', 'Andrew Murray': 'c18-19', 'R. A. Torrey': 'c18-19', 'E. M. Bounds': 'c18-19',
    'E. S. Elliott': 'c18-19',
    'Archibald G. Brown': 'c18-19', 'Arthur T. Pierson': 'c18-19', 'D. L. Moody': 'c18-19', 'Robert Shaw': 'c18-19',
    'C. F. W. Walther': 'c18-19', 'Abraham Kuyper': 'c18-19', 'Charles Simeon': 'c18-19', 'Joseph Benson': 'c18-19',
    'Johann Albrecht Bengel': 'c18-19', 'Henry Alford': 'c18-19', 'J. B. Lightfoot': 'c18-19', 'Frédéric Godet': 'c18-19',
    'John Eadie': 'c18-19', 'Marvin R. Vincent': 'c18-19', 'Augustus Hopkins Strong': 'c18-19',
    'Wilhelm Gesenius, Emil Kautzsch, A. E. Cowley': 'c18-19', 'B. W. Johnson': 'c18-19', 'Robert Murray M‘Cheyne': 'c18-19',
    'C. F. Keil and Franz Delitzsch': 'c18-19', 'Robert Jamieson, A. R. Fausset and David Brown': 'c18-19',
    'Charles John Ellicott (ed.)': 'c18-19', 'J. J. S. Perowne (ed.)': 'c18-19', 'H. D. M. Spence and Joseph S. Exell (eds.)': 'c18-19',
    'Joseph S. Exell (ed.)': 'c18-19', 'W. Robertson Nicoll (ed.)': 'c18-19', 'John Peter Lange': 'c18-19',
    'Heinrich August Wilhelm Meyer': 'c18-19', 'J. W. McGarvey and Philip Y. Pendleton': 'c18-19',
    'John S. C. Abbott and Jacob Abbott': 'c18-19',
    'J. Hudson Taylor': 'c18-19', 'George Smith': 'c18-19', 'William Garden Blaikie': 'c18-19', 'Andrew A. Bonar': 'c18-19',
    'Jesse Lyman Hurlbut': 'c18-19', 'John G. Paton': 'c18-19', 'James W. Alexander': 'c18-19', 'William Jay': 'c18-19',
    # Brethren and dispensational
    'J. N. Darby': 'brethren', 'William Kelly': 'brethren', 'J. G. Bellett': 'brethren', 'C. H. Mackintosh': 'brethren',
    'W. T. P. Wolston': 'brethren', 'Andrew Miller': 'brethren', 'F. B. Hole': 'brethren', 'Samuel Ridout': 'brethren',
    'F. W. Grant': 'brethren', 'Hamilton Smith': 'brethren', 'A. C. Gaebelein': 'brethren', 'H. A. Ironside': 'brethren',
    'C. I. Scofield': 'brethren', 'W. E. Vine': 'brethren', 'Ger de Koning': 'brethren', 'George Morrish': 'brethren',
    'Jean Koechlin': 'brethren', 'William MacDonald': 'brethren', 'George Müller': 'brethren', 'Muller': 'brethren',
    'Robert Cleaver Chapman': 'brethren',
    'Anthony Norris Groves': 'brethren', 'Harriet Groves': 'brethren', 'E. H. Broadbent': 'brethren', 'W. H. Bennet': 'brethren',
    'W. Blair Neatby': 'brethren', 'Henry Pickering (ed.)': 'brethren',
    'E. W. Bullinger': 'brethren',  # an Anglican, but the dispensationalist of Things to Come and The Companion Bible
    # The 20th century and today
    'A. W. Pink': 'modern', 'A. T. Robertson': 'modern', 'G. Campbell Morgan': 'modern', 'A. W. Tozer': 'modern',
    'Louis Berkhof': 'modern', 'J. Gresham Machen': 'modern', 'G. K. Chesterton': 'modern', 'C. S. Lewis': 'modern',
    'J. R. R. Tolkien': 'modern', 'Tolkien': 'modern', 'Lewis': 'modern', 'John MacArthur': 'modern',
    'Timothy Keller': 'modern', 'Keller': 'modern', 'Lane & Tripp': 'modern', 'unfoldingWord': 'modern',
    'Tyndale House Publishers': 'modern', 'Craig S. Keener; John H. Walton, Victor H. Matthews and Mark W. Chavalas': 'modern',
    'Timothy Keller & Kathy Keller': 'modern', 'John Piper': 'modern', 'Piper': 'modern', 'R. C. Sproul': 'modern',
    'Timothy S. Lane & Paul David Tripp': 'modern', 'Paul David Tripp': 'modern', 'Milton Vincent': 'modern', 'Paul E. Kretzmann': 'modern',
    'Bob Utley': 'modern', 'James Hope Moulton and George Milligan': 'modern',
    'W. P. Livingstone': 'modern',
}
# Surnames shared by two writers of different eras (Milton and Marvin Vincent, William and George
# MacDonald): their vault books are placed by name below, never by the surname.
AMBIGUOUS = {'Vincent', 'MacDonald'}

# Commentaries and study notes (library.sqlite3 sources of kind commentary): (author, tradition,
# when). A date only where the work's own dates are certain; the app sorts the rest by title.
COMMENTARIES = {
    'macarthur': ('John MacArthur', 'modern', '2010'),
    'ivp': ('Craig S. Keener; John H. Walton, Victor H. Matthews and Mark W. Chavalas', 'modern', ''),
    'lasb': ('Tyndale House Publishers', 'modern', '2019'),
    'quest': ('Zondervan', 'modern', '2011'),
    'rhb': ('Joel R. Beeke (ed.)', 'modern', '2014'),
    'tyndale': ('Tyndale House Publishers', 'modern', ''),
    'treasury-of-david': ('C. H. Spurgeon', 'c18-19', '1869–1885'),
    'matthew-henry': ('Matthew Henry', 'puritans', ''),
    'jamieson-fausset-brown': ('Robert Jamieson, A. R. Fausset and David Brown', 'c18-19', '1871'),
    'barnes': ('Albert Barnes', 'c18-19', ''),
    'robertson': ('A. T. Robertson', 'modern', '1930–1933'),
    'vincent': ('Marvin R. Vincent', 'c18-19', ''),
    'john-gill': ('John Gill', 'c18-19', '1746–1763'),
    'adam-clarke': ('Adam Clarke', 'c18-19', '1810–1826'),
    'wesley': ('John Wesley', 'c18-19', ''),
    'keil-delitzsch': ('C. F. Keil and Franz Delitzsch', 'c18-19', ''),
    'john-calvin': ('John Calvin', 'reformation', '1540–1564'),
    'luther': ('Martin Luther', 'reformation', '1517–1546'),
    # The fathers on the Gospels, gathered by Aquinas: placed with the fathers it quotes.
    'catena-aurea': ('Thomas Aquinas (compiler)', 'fathers', ''),
    'ryle': ('J. C. Ryle', 'c18-19', ''),
    'ryle-notes': ('J. C. Ryle', 'c18-19', ''),
    'poole': ('Matthew Poole', 'puritans', '1683–1685'),
    'ellicott': ('Charles John Ellicott (ed.)', 'c18-19', ''),
    'cambridge': ('J. J. S. Perowne (ed.)', 'c18-19', ''),
    'pulpit': ('H. D. M. Spence and Joseph S. Exell (eds.)', 'c18-19', ''),
    'expositors-bible': ('W. Robertson Nicoll (ed.)', 'c18-19', ''),
    'lange': ('John Peter Lange', 'c18-19', ''),
    'benson': ('Joseph Benson', 'c18-19', ''),
    'trapp': ('John Trapp', 'puritans', ''),
    'biblical-illustrator': ('Joseph S. Exell (ed.)', 'c18-19', ''),
    'maclaren': ('Alexander Maclaren', 'c18-19', ''),
    'simeon': ('Charles Simeon', 'c18-19', ''),
    'morgan': ('G. Campbell Morgan', 'modern', ''),
    'expositors-greek': ('W. Robertson Nicoll (ed.)', 'c18-19', ''),
    'cambridge-greek': ('J. J. S. Perowne (ed.)', 'c18-19', ''),
    'alford': ('Henry Alford', 'c18-19', ''),
    'meyer': ('Heinrich August Wilhelm Meyer', 'c18-19', ''),
    'bengel': ('Johann Albrecht Bengel', 'c18-19', '1742'),
    'hodge': ('Charles Hodge', 'c18-19', '1835–1857'),
    'owen-hebrews': ('John Owen', 'puritans', '1668–1684'),
    'lightfoot-paul': ('J. B. Lightfoot', 'c18-19', '1865–1875'),
    'godet': ('Frédéric Godet', 'c18-19', ''),
    'eadie': ('John Eadie', 'c18-19', ''),
    'pink': ('A. W. Pink', 'modern', ''),
    'darby': ('J. N. Darby', 'brethren', '1857–1867'),
    'kelly': ('William Kelly', 'brethren', ''),
    'mackintosh': ('C. H. Mackintosh', 'brethren', ''),
    'numerical-bible': ('F. W. Grant', 'brethren', ''),
    'hamilton-smith': ('Hamilton Smith', 'brethren', ''),
    'gaebelein': ('A. C. Gaebelein', 'brethren', ''),
    'ironside': ('H. A. Ironside', 'brethren', ''),
    'hole': ('F. B. Hole', 'brethren', ''),
    'kingcomments': ('Ger de Koning', 'brethren', ''),
    'scofield': ('C. I. Scofield', 'brethren', '1917'),
    'burkitt': ('William Burkitt', 'puritans', ''),
    'lightfoot-talmud': ('John Lightfoot', 'puritans', ''),
    'peoples-nt': ('B. W. Johnson', 'c18-19', ''),
    'fourfold-gospel': ('J. W. McGarvey and Philip Y. Pendleton', 'c18-19', ''),
    # Family Bible Notes: the writer isn't named, so it's left out.
    'family-notes': ('', None, ''),
    'geneva-notes': ('The Geneva translators', 'reformation', '1599'),
    'abbott': ('John S. C. Abbott and Jacob Abbott', 'c18-19', ''),
    'kretzmann': ('Paul E. Kretzmann', 'modern', ''),
    'augustine': ('Augustine', 'fathers', ''),
    'translation-notes': ('unfoldingWord', 'modern', ''),
    'translation-questions': ('unfoldingWord', 'modern', ''),
    'chrysostom': ('John Chrysostom', 'fathers', 'c. 390'),
    'utley': ('Bob Utley', 'modern', ''),
    'utley-revelation-1996': ('Bob Utley', 'modern', '1996'),
}

# The library's other sources: (author, tradition, when). Left out (None): the King James Version
# and its Apocrypha (neither a Reformation nor a Puritan work), the Douay–Rheims, the Targum, the
# Greek Septuagint and its updated English, the Open Hymnal (a gathering from every era), and the
# map and alignment data.
SOURCES = {
    'ESV': ('', 'modern', '2007'), 'BSB': ('', 'modern', ''), 'ASV': ('', 'modern', '1901'), 'WEB': ('', 'modern', ''),
    'YLT': ('Robert Young', 'c18-19', '1862'), 'LSV': ('', 'modern', ''), 'Darby': ('J. N. Darby', 'brethren', ''),
    'Geneva': ('', 'reformation', '1599'), 'JPS': ('', 'modern', '1917'), 'OEB': ('', 'modern', '2025'),
    'LT': ('unfoldingWord', 'modern', ''), 'ST': ('unfoldingWord', 'modern', ''),
    'Rotherham': ('Joseph Bryant Rotherham', 'c18-19', '1902'), 'Vulgate': ('Jerome', 'fathers', ''),
    'SR': ('CNTR', 'modern', '2022'), 'SBLGNT': ('', 'modern', '2010'), 'LXX': ('Lancelot Brenton', 'c18-19', '1844'),
    'robertson-harmony': ('A. T. Robertson', 'modern', '1922'),
    'macarthur-articles': ('John MacArthur', 'modern', ''), 'macarthur-charts': ('John MacArthur', 'modern', ''),
    'macarthur-doctrines': ('John MacArthur', 'modern', ''),
    'tyndale-profiles': ('', 'modern', ''), 'tyndale-themes': ('', 'modern', ''), 'tyndale-dictionary': ('', 'modern', ''),
    'ivp-articles': ('', 'modern', ''), 'ivp-glossary': ('', 'modern', ''), 'ivp-maps': ('', 'modern', ''),
    'NIV': ('', 'modern', '2011'), 'lasb-profiles': ('', 'modern', ''), 'lasb-charts': ('', 'modern', ''),
    'lasb-articles': ('', 'modern', ''), 'lasb-maps': ('', 'modern', ''), 'quest-articles': ('', 'modern', ''),
    'quest-maps': ('', 'modern', ''), 'rhb-articles': ('', 'modern', ''), 'rhb-helps': ('', 'modern', ''),
    'isbe': ('James Orr (ed.)', 'modern', '1915'), 'smith': ('William Smith', 'c18-19', '1863'),
    'easton': ('M. G. Easton', 'c18-19', '1897'), 'vine': ('W. E. Vine', 'brethren', ''),
    'ats': ('American Tract Society', 'c18-19', '1859'), 'hitchcock': ('Roswell D. Hitchcock', 'c18-19', '1869'),
    'morrish': ('George Morrish', 'brethren', '1889'),
    'ubs-fauna': ('', 'modern', ''), 'ubs-flora': ('', 'modern', ''), 'ubs-realia': ('', 'modern', ''),
    'translation-words': ('unfoldingWord', 'modern', ''), 'translation-academy': ('unfoldingWord', 'modern', ''),
    'utley-topics': ('Bob Utley', 'modern', ''),
    'middle-liddell': ('H. G. Liddell and Robert Scott', 'c18-19', '1889'),
    'bdb': ('Francis Brown, S. R. Driver and Charles A. Briggs', 'modern', '1906'), 'dodson': ('John Jeffrey Dodson', 'modern', ''),
    'lsj': ('Liddell, Scott and Jones', 'modern', ''),
    'uhg': ('unfoldingWord', 'modern', ''), 'uag': ('unfoldingWord', 'modern', ''), 'ugg': ('unfoldingWord', 'modern', ''),
    'ubs-G': ('', 'modern', ''), 'ubs-H': ('', 'modern', ''), 'parallels': ('', 'modern', ''),
    'fathers': ('', 'fathers', ''),
    'nave': ('Orville J. Nave', 'c18-19', '1896'), 'torrey': ('R. A. Torrey', 'c18-19', ''), 'thompson': ('Frank Charles Thompson', 'modern', '1908'),
    'openbible': ('OpenBible.info', 'modern', ''),
    'spurgeon': ('C. H. Spurgeon', 'c18-19', ''), 'daily-light': ('', 'c18-19', ''),
    'faiths-checkbook': ('C. H. Spurgeon', 'c18-19', '1888'),
    'mcheyne': ('Robert Murray M‘Cheyne', 'c18-19', '1842'), 'koechlin': ('Jean Koechlin', 'brethren', ''),
    'little-flock-1881': ('', 'brethren', '1881'), 'scottish-psalter': ('', 'puritans', '1650'),
    'scottish-paraphrases': ('', 'c18-19', '1781'),
    'dore': ('Gustave Doré', 'c18-19', '1866'), 'blake-job': ('William Blake', 'c18-19', '1826'),
    'ubs-images': ('', 'modern', ''), 'abs-maps': ('American Bible Society', 'c18-19', '1888'),
    'smith-atlas': ('', 'modern', '1915'), 'macarthur-maps': ('John MacArthur', 'modern', ''), 'ubs-routes': ('', 'modern', ''),
    'KJV': ('', None, ''), 'KJVA': ('', None, ''), 'DRA': ('', None, ''), 'Onkelos': ('', None, ''), 'LXXG': ('', None, ''),
    'LXXU': ('', None, ''), 'open-hymnal': ('', None, ''), 'natural-earth': ('', None, ''), 'bsb-tables': ('', None, ''),
}

# Added 2026-11-21 (docs/lanes/content-add-all.md: "download ALL the suggested things"): the writers,
# commentaries and sources the content lanes brought in, placed in one commit for the batch.
AUTHORS.update({
    # Brethren (lanes content-stem, content-lives)
    'H. L. Rossier': 'brethren', 'Edward Dennett': 'brethren', 'Alfred E. Knight': 'brethren',
    # Puritans and the 18th–19th centuries (lane content-puritans)
    'Samuel Rutherford': 'puritans', 'Stephen Charnock': 'puritans', 'Thomas Brooks': 'puritans', 'Walter Marshall': 'puritans',
    'Joseph Alleine': 'puritans', 'Thomas Goodwin': 'puritans', 'Robert Murray M’Cheyne': 'c18-19', 'Octavius Winslow': 'c18-19', 'B. B. Warfield': 'c18-19', 'J. H. Merle d’Aubigné': 'c18-19',
    # Modern (lanes content-modern, content-datasets)
    'The Gospel Coalition': 'modern', 'The Gospel Coalition (various authors)': 'modern', 'Tony Garland': 'modern',
    'Vern S. Poythress': 'modern', 'Third Millennium Ministries': 'modern',
    'Biblica': 'modern', 'SIL International': 'modern', 'Martin H. Manser': 'modern',
})
AUTHORS.update({  # lane content-free-classics (2026-12-07): the writers of its commentaries and books
    'B. F. Westcott': 'c18-19', 'T. V. Moore': 'c18-19',
    'George Lawson': 'c18-19', 'John Lillie': 'c18-19', 'Patrick Fairbairn': 'c18-19', 'Robert Baker Girdlestone': 'c18-19',
    'E. W. Hengstenberg': 'c18-19',
    'A. E. Brooke': 'modern', 'Walter Lock': 'modern', 'James Everett Frame': 'modern', 'David Baron': 'modern', 'J. B. Mayor': 'modern',
    'George Hutcheson': 'puritans', 'James Durham': 'puritans', 'William Jenkyn': 'puritans',
    'Jean Daillé': 'reformation',
})
COMMENTARIES.update({
    'rossier': ('H. L. Rossier', 'brethren', '1880s–1920s'), 'dennett': ('Edward Dennett', 'brethren', '1883–1919'),
    'macdonald-ot-digest': ('William MacDonald', 'brethren', '1981'),
    'tgc': ('The Gospel Coalition', 'modern', '2019–2023'), 'garland': ('Tony Garland', 'modern', '2004–2026'),
    'biblica': ('Biblica', 'modern', '2023'), 'sil-translators-notes': ('SIL International', 'modern', '2024'),
    'hodge-2-corinthians': ('Charles Hodge', 'c18-19', '1859'), 'bridges-proverbs': ('Charles Bridges', 'c18-19', '1846'),
    'bridges-ecclesiastes': ('Charles Bridges', 'c18-19', '1860'), 'bridges-psalm-119': ('Charles Bridges', 'c18-19', '1827'),
    'leighton-1-peter': ('Robert Leighton', 'puritans', '1693'), 'bonar-leviticus': ('Andrew A. Bonar', 'c18-19', '1846'),
    'bonar-psalms': ('Andrew A. Bonar', 'c18-19', '1859'), 'plumer-psalms': ('William S. Plumer', 'c18-19', '1867'),
    'fairbairn-ezekiel': ('Patrick Fairbairn', 'c18-19', '1851'), 'alexander-acts': ('Joseph Addison Alexander', 'c18-19', '1857'),
    # Lane content-free-classics: SermonIndex's commentary pages and the TCP's Hutcheson.
    'westcott-epistles-of-john': ('B. F. Westcott', 'c18-19', '1883'), 'fairbairn-pastorals': ('Patrick Fairbairn', 'c18-19', '1874'),
    'fairbairn-jonah': ('Patrick Fairbairn', 'c18-19', '1849'), 'icc-brooke-johannine': ('A. E. Brooke', 'modern', '1912'),
    'icc-lock-pastorals': ('Walter Lock', 'modern', '1924'), 'icc-frame-thessalonians': ('James Everett Frame', 'modern', '1912'),
    'icc-vincent-philippians': ('Marvin R. Vincent', 'c18-19', '1897'),
    'hutcheson-minor-prophets': ('George Hutcheson', 'puritans', '1654–1655'),
    'eadie-thessalonians': ('John Eadie', 'c18-19', '1877'), 'lightfoot-notes': ('J. B. Lightfoot', 'c18-19', '1895'),
    'moore-restoration': ('T. V. Moore', 'c18-19', '1856'), 'baron-zechariah': ('David Baron', 'modern', '1918'),
    'burroughs-hosea': ('Jeremiah Burroughs', 'puritans', '1643–1652'), 'lawson-ruth-esther': ('George Lawson', 'c18-19', '1804–1805'),
    'durham-song': ('James Durham', 'puritans', '1668'), 'jenkyn-jude': ('William Jenkyn', 'puritans', '1652–1654'),
    'daille-philippians-colossians': ('Jean Daillé', 'reformation', '1639–1662'),
    'lillie-peter': ('John Lillie', 'c18-19', '1869'), 'mayor-jude-2-peter': ('J. B. Mayor', 'modern', '1907'),
})
SOURCES.update({'garland-topics': ('Tony Garland', 'modern', ''), 'manser': ('Martin H. Manser', 'modern', '1999')})
# His own copies added 2026-11-27 to 12-07 (each private: scripts/public_library.py NEVER).
AUTHORS.update({'G. K. Beale and D. A. Carson (eds.)': 'modern', 'Earl D. Radmacher (ed.)': 'modern'})
COMMENTARIES.update({
    'keller-romans': ('Timothy Keller', 'modern', '2014–2015'),
    'beale-carson': ('G. K. Beale and D. A. Carson (eds.)', 'modern', '2007'),
    'macdonald-bbc': ('William MacDonald', 'brethren', '1989–1995'),
    'nkjv-notes': ('Earl D. Radmacher (ed.)', 'modern', '1997–2014'),
})
SOURCES.update({
    'keller-romans-appendices': ('Timothy Keller', 'modern', '2014–2015'),
    'macdonald-bbc-articles': ('William MacDonald', 'brethren', '1989–1995'),
    'nkjv-articles': ('', 'modern', '1997–2014'), 'nkjv-culture': ('', 'modern', '1997–2014'),
    'nkjv-words': ('', 'modern', '1997–2014'),
})

# Confessions by their era (creeds.year in library.sqlite3 gives "when"). Left out: the Waldensian
# Confession (medieval, its date disputed).
CREEDS = {
    'ignatius_creed': 'fathers', 'irenaeus_rule_of_faith': 'fathers', 'tertullians_rule_of_faith': 'fathers',
    'gregorys_declaration_of_faith': 'fathers', 'nicene_creed': 'fathers', 'chalcedonian_definition': 'fathers',
    'council_of_orange': 'fathers', 'apostles_creed': 'fathers', 'athanasian_creed': 'fathers',
    'zwinglis_67_articles': 'reformation', 'ten_theses_of_berne': 'reformation', 'tetrapolitan_confession': 'reformation',
    'zwinglis_fidei_ratio': 'reformation', 'first_confession_of_basel': 'reformation', 'first_helvetic_confession': 'reformation',
    'consensus_tigurinus': 'reformation', 'french_confession_of_faith': 'reformation', 'scots_confession': 'reformation',
    'belgic_confession_of_faith': 'reformation', 'second_helvetic_confession': 'reformation', 'heidelberg_catechism': 'reformation',
    # The third of the Three Forms of Unity, with the Belgic Confession and the Heidelberg Catechism.
    'canons_of_dort': 'reformation',
    'westminster_confession_of_faith': 'puritans', 'westminster_larger_catechism': 'puritans',
    'westminster_shorter_catechism': 'puritans', 'london_baptist_1689': 'puritans', 'exposition_of_the_assemblies_catechism': 'puritans',
    '1695_baptist_catechism': 'puritans', 'keachs_catechism': 'puritans', 'matthew_henrys_scripture_catechism': 'puritans',
    'shorter_catechism_explained': 'c18-19', 'catechism_for_young_children': 'c18-19', 'puritan_catechism': 'c18-19',
    'abstract_of_principles': 'c18-19',
}
# Keach's Catechism's year in the table (1794) is an edition's: no date given.
CREED_WHEN_LEFT_OUT = {'keachs_catechism'}

# Classic books whose writer isn't placed (or is placed differently for this book). None leaves it
# out: Philo and Josephus (Jewish writers of the first century), Aquinas's Summa (medieval), Pascal
# and Brother Lawrence (Roman Catholic), Gerhard (Lutheran, after the Reformation), and the ancient
# Babylonian texts in their 20th-century translations (as Charles's Pseudepigrapha).
BOOK_TRADITIONS = {'philo': None, 'josephus': None, 'summa': None, 'pensees': None, 'practice-of-the-presence': None,
                   'sacred-meditations': None, 'code-of-hammurabi': None, 'babylonian-legends-of-the-creation': None,
                   'old-babylonian-gilgamesh': None}
# Classic books whose `written` is an edition's date, not when it was written: no date given.
BOOK_WHEN_LEFT_OUT = {'early-church-fathers', 'edwards-works'}

# His vault's books and sermon collections (vault.sqlite3 `collection`): their writers, as the
# collection names give them ("Title (Surname)"), placed by hand.
VAULT = {
    'A Gospel Primer (Vincent)': 'modern', 'Answers to Prayer (Muller)': 'brethren',
    'Christ Loved the Church (MacDonald)': 'brethren', 'True Discipleship (MacDonald)': 'brethren',
    'Desiring God (Piper)': 'modern', 'Every Good Endeavour (Keller)': 'modern', "God's Wisdom for Navigating Life (Keller)": 'modern',
    'How People Change (Lane & Tripp)': 'modern', 'Leaf by Niggle (Tolkien)': 'modern', 'Mere Christianity (Lewis)': 'modern',
    'Prayer (Keller)': 'modern', 'The Four Loves (Lewis)': 'modern', 'The Meaning of Marriage (Keller)': 'modern',
    'The Songs of Jesus (Keller)': 'modern',
    # Sermon collections: preached in his lifetime (the app places any other one there too, and
    # a single speaker's collection isn't named here).
    'Desiring God': 'modern', 'Gospel in Life': 'modern', 'Example Bible Chapel': 'modern',
}

# The scanned books: (tradition, when). Left out: Charles's Pseudepigrapha (ancient texts, edited).
FACSIMILES = {
    'moulton-milligan': ('modern', '1914–1929'), 'trench-synonyms': ('c18-19', '1857'),
    'gesenius-kautzsch-cowley': ('c18-19', '1910'), 'strong-theology-1': ('c18-19', '1907'),
    'strong-theology-2': ('c18-19', '1907'), 'strong-theology-3': ('c18-19', '1909'),
    'charles-pseudepigrapha': (None, ''),
}

SPURGEON = 'sermons:spurgeon'
SPURGEON_WHEN = '1855–1917'
# One sermon's id, and Spurgeon's in the From list (lane sermon-items; the app's SermonItems.swift).
SERMON_PREFIX = 'preached:'
SPURGEON_SOURCE = 'Spurgeon’s sermons'
SERMONINDEX = 'sermons:sermonindex'
SERMONINDEX_SOURCE = 'SermonIndex'


def tidy_sermon_title(title):
    """A feed's title without the tail it adds (SermonItems.tidy): "A World of Idols – Timothy Keller
    [Sermon]" → ("A World of Idols", "Timothy Keller"); a name after a dash only from a title that
    carries a feed's [tag], or after " by "."""
    t = (title or '').strip()
    tagged = False
    while True:
        m = re.search(r'\s*\[[^\]]*\]$', t)
        if not m:
            break
        t, tagged = t[:m.start()], True

    def is_name(name):
        words = name.split()
        return 2 <= len(words) <= 4 and all(w[:1].isupper() for w in words)
    at = t.rfind(' by ')
    if at > 0 and is_name(t[at + 4:]):
        return ' '.join(t[:at].split()), ' '.join(t[at + 4:].split())
    m = re.search(r'\s*[–—-]\s*(?=[^–—-]+$)', t)
    if tagged and m and m.start() > 0 and is_name(' '.join(t[m.end():].split())):
        return ' '.join(t[:m.start()].split()), ' '.join(t[m.end():].split())
    return ' '.join(t.split()), None


def clean_name(name):
    """A preacher's name as a feed wrote it, a passage typed after it and underscores left out."""
    return ' '.join((name or '').split(';', 1)[0].replace('_', ' ').split())



# ---------------------------------------------------------------- reading the reference files

def _rows(path, sql, args=()):
    """Rows from a reference file opened read only ([] when it or the table isn't there)."""
    if not Path(path).exists():
        return []
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    try:
        return [dict(r) for r in db.execute(sql, args)]
    except sqlite3.OperationalError:
        return []
    finally:
        db.close()


def split_author(collection, fallback=''):
    """"Desiring God (Piper)" → ("Desiring God", "Piper"), as the app reads a vault collection."""
    if collection.endswith(')') and ' (' in collection:
        title, _, author = collection.rpartition(' (')
        return title, author[:-1]
    return collection, fallback or ''


def short_when(written):
    """books.written as a short date: "1559 (Beveridge’s translation, 1845)" → "1559"."""
    return re.sub(r'\s*\(.*\)\s*$', '', written or '').strip()


def first_year(when):
    found = re.search(r'\d{3,4}', when or '')
    return int(found.group()) if found else None


def reference(home):
    """What the reference files hold, metadata only: library sources and their groups, the creeds,
    the classic books, the vault's collections, Spurgeon's sermons and the scanned books."""
    home = Path(home)
    return dict(
        sources=_rows(home / 'library.sqlite3', 'SELECT s.id, s.kind, s.name, s.short, s.licence, s.rows, g.grp '
                                                'FROM sources s LEFT JOIN source_groups g ON g.source = s.id ORDER BY s.kind, s.ord'),
        creeds=_rows(home / 'library.sqlite3', 'SELECT id, title, year, authors, items FROM creeds ORDER BY year, title'),
        books=_rows(home / 'books.sqlite3', 'SELECT id, title, author, written, grp, sections FROM books ORDER BY ord'),
        vault=_rows(home / 'vault.sqlite3', "SELECT collection, MIN(kind) AS kind, COUNT(*) AS documents, "
                                            "MAX(COALESCE(author, '')) AS author, MIN(date) AS first, MAX(date) AS last "
                                            "FROM documents WHERE kind IN ('book', 'sermon') GROUP BY collection ORDER BY MIN(kind), collection"),
        sermons=_rows(home / 'sermons.sqlite3', 'SELECT COUNT(*) AS count FROM sermons'),
        # Every sermon its own work (lane sermon-items): his vault's and Spurgeon's.
        vault_sermons=_rows(home / 'vault.sqlite3', "SELECT path, collection, title, COALESCE(author, '') AS author, "
                                                    "COALESCE(date, '') AS date FROM documents WHERE kind = 'sermon' "
                                                    "ORDER BY collection, date DESC, ord"),
        spurgeon=_rows(home / 'sermons.sqlite3', "SELECT id, number, suffix, title, COALESCE(preached, published, '') AS year "
                                                 "FROM sermons ORDER BY id"),
        # SermonIndex's chosen preachers (lane content-sermonindex), each sermon its own work.
        sermonindex=_rows(home / 'sermonindex.sqlite3', 'SELECT id, title, preacher FROM sermons ORDER BY preacher, title, id'),
        mine=_rows(home / 'vault.sqlite3', "SELECT id, title, kind, date FROM documents WHERE grp = 'mine' ORDER BY kind, title"),
        facsimiles=_rows(home / 'facsimiles.sqlite3', 'SELECT id, title, author, edition, pages FROM facsimiles ORDER BY ord'),
    )


# ---------------------------------------------------------------- traditions

def placements(ref):
    """(key, title, author, tradition or None, when) for every work in the reference files."""
    out = []
    for s in ref['sources']:
        if s['kind'] == 'commentary':
            author, tradition, when = COMMENTARIES.get(s['id'], ('', None, ''))
            out.append(('commentary:' + s['id'], s['name'], author, tradition, when))
        elif s['kind'] != 'creeds':
            author, tradition, when = SOURCES.get(s['id'], ('', None, ''))
            out.append(('source:' + s['id'], s['name'], author, tradition, when))
    for c in ref['creeds']:
        out.append(('creed:' + c['id'], c['title'], c['authors'] or '', CREEDS.get(c['id']),
                    '' if c['id'] in CREED_WHEN_LEFT_OUT else (c['year'] or '')))
    for b in ref['books']:
        tradition = BOOK_TRADITIONS[b['id']] if b['id'] in BOOK_TRADITIONS else AUTHORS.get(b['author'])
        out.append(('book:' + b['id'], b['title'], b['author'], tradition,
                    '' if b['id'] in BOOK_WHEN_LEFT_OUT else short_when(b['written'])))
    for v in ref['vault']:
        title, author = split_author(v['collection'], v['author'])
        when = ''
        if v['kind'] == 'sermon' and v['first'] and v['last']:
            first, last = v['first'][:4], v['last'][:4]
            when = first if first == last else f'{first}–{last}'
        out.append(('vault:' + v['collection'], title, author, VAULT.get(v['collection']), when))
    if ref['sermons'] and ref['sermons'][0]['count']:
        out.append((SPURGEON, 'Spurgeon’s sermons', 'C. H. Spurgeon', 'c18-19', SPURGEON_WHEN))
    for f in ref['facsimiles']:
        tradition, when = FACSIMILES.get(f['id'], (None, ''))
        out.append(('facsimile:' + f['id'], f['title'], f['author'], tradition, when))
    return out


def build(home):
    """The traditions file's contents, from the reference files in the data home."""
    works = {}
    for key, _title, _author, tradition, when in placements(reference(home)):
        if tradition:
            works[key] = {'tradition': tradition, **({'when': when} if when else {})}
    return {'version': 1, 'traditions': TRADITIONS, 'authors': dict(sorted(AUTHORS.items())), 'works': dict(sorted(works.items()))}


def write(home, path=OUT):
    data = build(home)
    Path(path).write_text(json.dumps(data, ensure_ascii=False, indent=1) + '\n')
    return data


def check(home):
    """The works left without a tradition, and the writers the author table doesn't know."""
    rows = placements(reference(home))
    unplaced = [dict(key=k, title=t, author=a) for k, t, a, tradition, _ in rows if not tradition]
    known = set(AUTHORS) | AMBIGUOUS
    writers = sorted({a for k, _, a, tradition, _ in rows
                      # A vault collection's writer is in its name ("Prayer (Keller)"); a sermon
                      # collection's is only one of its speakers.
                      if a and a not in known and (k.startswith(('book:', 'commentary:')) or k.startswith('vault:') and k.endswith(')'))})
    return dict(works=len(rows), placed=len(rows) - len(unplaced), unplaced=unplaced, unknown_authors=writers)


def load_kinds(path=KINDS_FILE):
    """shared/library-kinds.json: kinds by work, authors by work, full names, editions."""
    try:
        data = json.loads(Path(path).read_text())
    except (OSError, ValueError):
        data = {}
    return dict(kinds={k: KIND_KEYS[v] for k, v in (data.get('kinds') or {}).items() if v in KIND_KEYS},
                authors=data.get('authors') or {}, names=data.get('names') or {},
                editions=[g for g in (data.get('editions') or []) if len(g) > 1])


def full_author(key, author, kinds):
    """The author as the Library shows it (Catalog.Kinds.author): the work's own, else the full form."""
    if key in kinds['authors']:
        return kinds['authors'][key]
    return kinds['names'].get((author or '').strip(), author)


def load(path=OUT):
    """The traditions file as the app reads it."""
    try:
        return json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return {'version': 1, 'traditions': TRADITIONS, 'authors': {}, 'works': {}}


# ---------------------------------------------------------------- the list (`wol library`)

def kind_of(key, source_kind=None, group=None, vault_kind=None):
    if key.startswith('commentary:'):
        return 'Study Bibles' if group == STUDY_NOTES else 'Commentaries'
    if key.startswith(('book:', 'facsimile:')):
        return 'Books'
    if key.startswith('vault:'):
        return 'Sermons' if vault_kind == 'sermon' else 'Books'
    if key.startswith('sermons:'):
        return 'Sermons'
    if key.startswith('mine:'):
        return 'Mine'
    if key.startswith('creed:'):
        return 'Confessions'
    return SOURCE_KINDS.get(source_kind)


def by_author(author, authors):
    """An author's tradition from the table, as the app finds it: by the whole name, else by the
    longest name in the table that the author's contains ("C. S. Lewis" by "Lewis")."""
    if not author:
        return None
    if author in authors:
        return authors[author]
    inside = [k for k in authors if len(k) > 3 and k.casefold() in author.casefold()]
    return authors[max(inside, key=len)] if inside else None


def creed_tradition(year):
    """A confession not in the table by its year, as the app places it."""
    y = first_year(year)
    if y is None:
        return None
    if y < 700:
        return 'fathers'
    if 1500 <= y < 1600:
        return 'reformation'
    if 1600 <= y < 1700:
        return 'puritans'
    if 1700 <= y < 1900:
        return 'c18-19'
    return 'modern' if y >= 1900 else None


def short_authors(text):
    """A confession's long list of signers, shortened."""
    names = [n.strip() for n in (text or '').split(',') if n.strip()]
    return ', '.join(names[:2]) + ' and others' if len(names) > 3 else (text or '')


def works(home, places=None, kinds_path=KINDS_FILE):
    """Every work in eleven kinds, each with its tradition and date and, for a work read in the
    reader, Reading or Finished from the study's reading places (booknotes.places). A work that
    exists twice is one row, its other copies in `editions`."""
    ref, traditions, kinds = reference(home), load(), load_kinds(kinds_path)
    names = {t['id']: t['name'] for t in traditions.get('traditions', [])}
    placed = traditions.get('works', {})
    status = {}
    for p in places or []:
        status[p['resource']] = dict(status='Finished' if p.get('finished') else 'Reading', page=p.get('page') or '')
    found = []

    def add(key, kind, title, author, when=''):
        entry = placed.get(key) or {}
        tradition = entry.get('tradition') or by_author(author, traditions.get('authors', {}))
        author = full_author(key, author, kinds)
        if not tradition and kind == 'Sermons':
            tradition = 'modern' if key.startswith('vault:') else None
        if not tradition and key.startswith('creed:'):
            tradition = creed_tradition(when)
        row = dict(id=key, kind=kind, title=title, author=author, when=entry.get('when') or when,
                   tradition=tradition, tradition_name=names.get(tradition) if tradition else None)
        if key.split(':')[0] in ('book', 'commentary', 'vault', 'sermons'):
            row.update(status.get(key) or dict(status=None))
        found.append(row)
        return row

    for s in ref['sources']:
        if s['kind'] == 'commentary':
            add('commentary:' + s['id'], kind_of('commentary:', group=s['grp']), s['name'], COMMENTARIES.get(s['id'], ('',))[0])
        elif s['kind'] != 'creeds' and kind_of('source:', s['kind']):
            add('source:' + s['id'], kind_of('source:', s['kind']), s['name'], SOURCES.get(s['id'], ('',))[0])
    classics = {}
    for b in ref['books']:
        classics[(b['title'].casefold(), (b['author'].split() or [''])[-1].casefold())] = add(
            'book:' + b['id'], 'Books', b['title'], b['author'], short_when(b['written']))
    # Books the person added in the app (lane own-books; server/native.py's own_books.json): in Books,
    # added_by_me; a copy of a classic book already listed is one of its editions.
    try:
        own = json.loads((Path(home) / 'own_books.json').read_text())
    except (OSError, ValueError):
        own = []
    for b in own:
        if b.get('deleted_at') or not str(b.get('id', '')).startswith('own-'):
            continue
        same = classics.get(((b.get('title') or '').casefold(), ((b.get('author') or '').split() or [''])[-1].casefold()))
        if same is not None and b.get('author'):
            same.setdefault('editions', []).append('book:' + b['id'])
            same['added_by_me'] = True
            continue
        add('book:' + b['id'], 'Books', b.get('title') or 'Untitled book', b.get('author') or '')['added_by_me'] = True
    for v in ref['vault']:
        title, author = split_author(v['collection'], v['author'])
        same = classics.get((title.casefold(), (author.split() or [''])[-1].casefold())) if v['kind'] == 'book' else None
        if same is not None:
            # Mere Christianity is a classic book and in his vault too: listed once.
            same['also_in_vault'] = 'vault:' + v['collection']
            if same.get('status') is None and status.get('vault:' + v['collection']):
                same.update(status['vault:' + v['collection']])
            continue
        if v['kind'] == 'sermon':
            continue  # each of its sermons is a work (below)
        add('vault:' + v['collection'], kind_of('vault:', vault_kind=v['kind']), title, author)
    # Every sermon its own work (lane sermon-items): Finished its own, Reading where its source's place is.
    def add_sermon(key, title, preacher, when, source, tradition):
        row = add(key, 'Sermons', title, preacher, when)
        row['from'] = source
        if not row.get('tradition'):
            row['tradition'], row['tradition_name'] = tradition, names.get(tradition)
        return row

    here = {p['resource']: (p.get('key', ''), p.get('number', 1)) for p in places or [] if not p.get('finished')}
    names_seen = {}
    for d in ref.get('vault_sermons') or []:
        title, named = tidy_sermon_title(d['title'])
        preacher = full_author(None, clean_name(d['author'] or named or ''), kinds)
        names_seen.setdefault(preacher.casefold(), {}).setdefault(preacher, 0)
        names_seen[preacher.casefold()][preacher] += 1
        source = 'vault:' + d['collection']
        key = SERMON_PREFIX + source + '#' + d['path']
        row = add_sermon(key, title, preacher, d['date'], split_author(d['collection'])[0], 'modern')
        row['status'] = 'Finished' if status.get(key, {}).get('status') == 'Finished' else (
            'Reading' if here.get(source, ('', 0))[0] == d['path'] else None)
    # A source whose named sermons all have one preacher: its unnamed ones are theirs too.
    by_source = {}
    for w in found:
        if w['id'].startswith(SERMON_PREFIX + 'vault:') and w['author']:
            by_source.setdefault(w['from'], set()).add(w['author'])
    for w in found:
        if w['id'].startswith(SERMON_PREFIX + 'vault:') and not w['author'] and len(by_source.get(w['from'], ())) == 1:
            w['author'] = next(iter(by_source[w['from']]))
    usual = {k: max(v.items(), key=lambda kv: (kv[1], kv[0]))[0] for k, v in names_seen.items()}
    for w in found:
        if w['id'].startswith(SERMON_PREFIX + 'vault:') and w['author']:
            w['author'] = usual.get(w['author'].casefold(), w['author'])
    for s in ref.get('spurgeon') or []:
        key = SERMON_PREFIX + SPURGEON + '#%d' % s['id']
        label = 'No. %d%s' % (s['number'], s['suffix']) if s['number'] else ''
        row = add_sermon(key, f"{s['title']} ({label})" if label else s['title'], 'C. H. Spurgeon', (s['year'] or '')[:4],
                         SPURGEON_SOURCE, 'c18-19')
        row['status'] = 'Finished' if status.get(key, {}).get('status') == 'Finished' else (
            'Reading' if here.get(SPURGEON, ('', 0))[1] == s['id'] else None)
    for s in ref.get('sermonindex') or []:
        key = SERMON_PREFIX + SERMONINDEX + '#%d' % s['id']
        row = add_sermon(key, s['title'], full_author(None, s['preacher'], kinds), '', SERMONINDEX_SOURCE, 'modern')
        row['status'] = 'Finished' if status.get(key, {}).get('status') == 'Finished' else (
            'Reading' if here.get(SERMONINDEX, ('', 0))[1] == s['id'] else None)
    for c in ref['creeds']:
        add('creed:' + c['id'], 'Confessions', c['title'], short_authors(c['authors']), c['year'] or '')
    for f in ref['facsimiles']:
        add('facsimile:' + f['id'], 'Books', f['title'], f['author'])
    for m in ref.get('mine') or []:
        row = add('mine:%d' % m['id'], 'Mine', m['title'], '', m['date'] or '')
        row['tradition'] = row['tradition_name'] = None
    # Each work in its own kind where its source has it in the wrong one.
    for w in found:
        w['kind'] = kinds['kinds'].get(w['id'], w['kind'])
    # A work that exists twice (Faith's Checkbook as a devotional and a book): one row.
    by_id = {w['id']: w for w in found}
    for group in kinds['editions']:
        own = by_id.get(group[0])
        if own is None:
            continue
        for key in group[1:]:
            copy = by_id.pop(key, None)
            if copy is not None:
                found.remove(copy)
                own.setdefault('editions', []).append(key)
                if own.get('status') is None and copy.get('status'):
                    own.update(status=copy['status'], page=copy.get('page', ''))
    found.sort(key=lambda w: KINDS.index(w['kind']))
    return found


# ---------------------------------------------------------------- command line

def main(argv=None):
    parser = argparse.ArgumentParser(description='Write shared/library-traditions.json from the reference files '
                                                 '(read only), or list what it leaves unplaced.')
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--check', action='store_true', help='list the works and writers not placed in a tradition')
    parser.add_argument('--out', type=Path, default=OUT)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    if args.check:
        found = check(home)
        print(f"{found['placed']} of {found['works']} works placed in a tradition.")
        if found['unplaced']:
            print('\nNot placed:')
            for w in found['unplaced']:
                print(f"  {w['key']}: {w['title']}" + (f" ({w['author']})" if w['author'] else ''))
        if found['unknown_authors']:
            print('\nWriters not in the author table:')
            for a in found['unknown_authors']:
                print(f'  {a}')
        return 0
    data = write(home, args.out)
    print(f"Wrote {args.out}: {len(data['works'])} works, {len(data['authors'])} writers.")
    return 0


if __name__ == '__main__':
    sys.exit(main())

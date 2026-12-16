"""Classic books from free SWORD general-book modules (Calvin's Institutes, Hodge's Systematic
Theology, Edersheim, Josephus, Owen, Edwards, Bunyan, Ryle, the Early Church Fathers…) in
books.sqlite3 beside the study: each section's paragraphs in the sermons' block format, every
Scripture reference with the paragraph it's in, and a full-text index, so the apps can list the
books citing a passage and read them. Reference data, like the library: never exported, built
again from the downloads at any time (`python3 -m server.books FOLDER`; server.library also builds
it when the downloads change), replacing the old database only when done."""
import argparse
import gzip
import html
import json
import os
import re
import shutil
import sqlite3
import sys
import tempfile
import time
import zipfile
import zlib
from pathlib import Path

from server import classic_books, classic_commentaries, harmony, htmlbooks, library, sword
from server import sermonindex_commentaries, tcp_commentaries  # lane content-free-classics
from server import nt_use_of_ot  # noqa: E402  (Beale and Carson, his copy)
from server import sized_pdf  # noqa: E402  (e-books calibre printed in one face)
from server import scanned_pdf  # noqa: E402  (printed books scanned and read by OCR)
from server import piper_advent  # noqa: E402  (Piper's two Advent books, his copies)
from server import thirdmill, tgcessays  # lane content-modern
from server import bibleproject  # lane content-bibleproject
from server.references import ALIAS_INDEX, find_book, parse_reference
from server.references import key as ref_key
from server.wordstudy import BOOKS as BIBLE

# Bumped when the reading changes, so a database built by an older version is built again.
PARSER = 7
# (id, module zip under SWORD/, title, author, written, group, licence). Each module's .conf says
# "Public Domain" unless noted; the Training of the Twelve and the Fathers say "GPL", their texts
# being public domain (1871; the 1885–1900 American edition).
BOOKS = [
    ('institutes', 'Books/Institutes', 'Institutes of the Christian Religion', 'John Calvin', '1559 (Beveridge’s translation, 1845)',
     'Theology', 'Public domain; CCEL’s text, CrossWire module'),
    ('hodge-systematic-theology', 'Books/Xiphos/HodgeSysTheo', 'Systematic Theology', 'Charles Hodge', '1871–1873',
     'Theology', 'Public domain; CCEL’s text, Xiphos module'),
    ('shaw-reformed-faith', 'Books/Xiphos/Shaw', 'The Reformed Faith: An Exposition of the Westminster Confession', 'Robert Shaw',
     '1845', 'Theology', 'Public domain; Xiphos module'),
    ('bondage-of-the-will', 'Books/Xiphos/LutherBondageOfTheWill', 'The Bondage of the Will', 'Martin Luther',
     '1525 (Cole’s translation, 1823)', 'Theology', 'Public domain; Xiphos module'),
    ('religious-affections', 'Books/JEAffections', 'Religious Affections', 'Jonathan Edwards', '1746',
     'Theology', 'Public domain; CrossWire module'),
    ('orthodoxy', 'Books/Orthodoxy', 'Orthodoxy', 'G. K. Chesterton', '1908', 'Theology', 'Public domain; CCEL’s text, CrossWire module'),
    ('life-and-times', 'Books/Xiphos/LifeTimes', 'The Life and Times of Jesus the Messiah', 'Alfred Edersheim', '1883',
     'Christ and the Gospels', 'Public domain; CCEL’s text, Xiphos module'),
    ('training-of-the-twelve', 'Books/Xiphos/TrainTwelve', 'The Training of the Twelve', 'A. B. Bruce', '1871',
     'Christ and the Gospels', 'Public domain (1871); Xiphos module ("GPL"), without a 1970s reprint’s forewords'),
    ('christologia', 'Books/JOChrist', 'Christologia', 'John Owen', '1679', 'Christ and the Gospels',
     'Public domain; CrossWire module, its modernized words put back'),
    ('glory-of-christ', 'Books/JOGlory', 'The Glory of Christ', 'John Owen', '1684', 'Christ and the Gospels',
     'Public domain; CrossWire module, its modernized words put back'),
    ('mortification-of-sin', 'Books/JOMortSin', 'The Mortification of Sin', 'John Owen', '1656', 'The Christian life',
     'Public domain; CrossWire module, its modernized words put back'),
    ('communion-with-god', 'Books/JOCommGod', 'Communion with God', 'John Owen', '1657', 'The Christian life',
     'Public domain; CrossWire module, its modernized words put back'),
    ('holiness', 'Books/JCRHoliness', 'Holiness', 'J. C. Ryle', '1877–1879', 'The Christian life', 'Public domain; CrossWire module'),
    ('pilgrims-progress', 'Books/Pilgrim', 'The Pilgrim’s Progress', 'John Bunyan', '1678–1684', 'The Christian life',
     'Public domain; CCEL’s text, CrossWire module'),
    ('reformed-pastor', 'Books/Xiphos/BaxterPastor', 'The Reformed Pastor', 'Richard Baxter', '1656', 'The Christian life',
     'Public domain; Xiphos module'),
    ('edwards-sermons', 'Books/JESermons', 'Select Sermons', 'Jonathan Edwards', '1730s–1750s', 'The Christian life',
     'Public domain; CrossWire module'),
    ('reality-of-prayer', 'Books/EMBReality', 'The Reality of Prayer', 'E. M. Bounds', '1924', 'The Christian life',
     'Public domain; CrossWire module'),
    ('practice-of-the-presence', 'Books/Practice', 'The Practice of the Presence of God', 'Brother Lawrence', '1692',
     'The Christian life', 'Public domain; CCEL’s text, CrossWire module'),
    ('josephus', 'Books/Josephus', 'The Works of Josephus', 'Flavius Josephus', 'c. 75–100 (Whiston’s translation, 1737)',
     'History and the fathers', 'Public domain; CrossWire module'),
    ('early-church-fathers', 'Books/Xiphos/EarlyFathers', 'The Early Church Fathers', 'Ante-Nicene and Nicene and Post-Nicene Fathers',
     '1885–1900 (the American edition)', 'History and the fathers', 'Public domain (1885–1900); CCEL’s text, Xiphos module ("GPL")'),
]
# Added 2026-10-05 (the author: "find me more useful books"): more SWORD modules, each "Public Domain"
# in its .conf, and CCEL's own ThML editions (ccel.org/ccel/AUTHOR/WORK.xml) of public-domain works,
# chosen for marking up their Scripture, so each is found by verse. CCEL's markup is free for
# personal and non-profit use, as for Nave's, Torrey's and Spurgeon. Left out: Rutherford's letters
# (CCEL has a modern selection), Gurnall and Foxe (no ThML), books with no Scripture marked.
BOOKS += [
    ('summa', 'Books/Summa', 'Summa Theologica', 'Thomas Aquinas', '1265–1274 (the English Dominicans’ translation, 1911–1925)',
     'Theology', 'Public domain; CrossWire module'),
    ('law-and-gospel', 'Books/LawGospel', 'The Proper Distinction Between Law and Gospel', 'C. F. W. Walther',
     '1884–1885 (Dau’s translation, 1929)', 'Theology', 'Public domain; CrossWire module'),
    ('luthers-works', 'Books/Xiphos/LuthersWorks', 'Works (commentaries, sermons, treatises, letters, Table Talk)', 'Martin Luther',
     '1517–1546 (public-domain translations)', 'Theology', 'Public domain; Xiphos module'),
    ('sacred-meditations', 'Books/Xiphos/SacredMeditations', 'Sacred Meditations', 'Johann Gerhard', '1606 (Heisler’s translation, 1896)',
     'The Christian life', 'Public domain; Xiphos module'),
]
CCEL = 'https://ccel.org/ccel/'
CCEL_LICENCE = 'Public domain; CCEL’s edition'
# (id, CCEL works (author/work; a set of volumes is several), title, author, written, group)
CCEL_BOOKS = [
    ('berkhof-systematic-theology', ['berkhof/systematictheology'], 'Systematic Theology', 'Louis Berkhof', '1938 (revised 1941)', 'Theology'),
    ('berkhof-summary', ['berkhof/summary'], 'Summary of Christian Doctrine', 'Louis Berkhof', '1938', 'Theology'),
    ('body-of-divinity', ['watson/divinity'], 'A Body of Divinity', 'Thomas Watson', '1692', 'Theology'),
    ('pneumatologia', ['owen/pneum'], 'Pneumatologia: A Discourse Concerning the Holy Spirit', 'John Owen', '1674', 'Theology'),
    ('death-of-death', ['owen/deathofdeath'], 'The Death of Death in the Death of Christ', 'John Owen', '1647', 'Theology'),
    ('perseverance', ['owen/perseverance'], 'The Doctrine of the Saints’ Perseverance', 'John Owen', '1654', 'Theology'),
    ('work-of-the-holy-spirit', ['kuyper/holy_spirit'], 'The Work of the Holy Spirit', 'Abraham Kuyper',
     '1888 (De Vries’s translation, 1900)', 'Theology'),
    ('person-and-work-of-the-holy-spirit', ['torrey/work_holy_spirit'], 'The Person and Work of the Holy Spirit', 'R. A. Torrey', '1910',
     'Theology'),
    ('freedom-of-the-will', ['edwards/will'], 'Freedom of the Will', 'Jonathan Edwards', '1754', 'Theology'),
    ('sovereignty-of-god', ['pink/sovereignty'], 'The Sovereignty of God', 'A. W. Pink', '1918', 'Theology'),
    ('method-of-grace', ['flavel/grace'], 'The Method of Grace', 'John Flavel', '1681', 'Theology'),
    ('fountain-of-life', ['flavel/fountain'], 'The Fountain of Life Opened Up', 'John Flavel', '1671', 'Christ and the Gospels'),
    ('the-temple', ['edersheim/temple'], 'The Temple: Its Ministry and Services', 'Alfred Edersheim', '1874', 'Christ and the Gospels'),
    ('jewish-social-life', ['edersheim/sketches'], 'Sketches of Jewish Social Life', 'Alfred Edersheim', '1876', 'Christ and the Gospels'),
    ('why-four-gospels', ['pink/gospels'], 'Why Four Gospels?', 'A. W. Pink', '1921', 'Christ and the Gospels'),
    ('messiah', ['newton/messiah1', 'newton/messiah2'], 'Messiah: Fifty Expository Discourses', 'John Newton', '1786',
     'Christ and the Gospels'),
    ('seven-churches', ['trench/7churches'], 'Epistles to the Seven Churches in Asia', 'Richard Chenevix Trench', '1861',
     'Christ and the Gospels'),
    ('way-into-the-holiest', ['meyer/into_holiest'], 'The Way into the Holiest: Expositions of Hebrews', 'F. B. Meyer', '1893',
     'Christ and the Gospels'),
    ('faiths-checkbook', ['spurgeon/checkbook'], 'Faith’s Checkbook', 'C. H. Spurgeon', '1888', 'The Christian life'),
    ('all-of-grace', ['spurgeon/grace'], 'All of Grace', 'C. H. Spurgeon', '1886', 'The Christian life'),
    ('till-he-come', ['spurgeon/till_he_come'], 'Till He Come', 'C. H. Spurgeon', '1896', 'The Christian life'),
    ('indwelling-sin', ['owen/indwellingsin'], 'Indwelling Sin in Believers', 'John Owen', '1667', 'The Christian life'),
    ('of-temptation', ['owen/temptation'], 'Of Temptation', 'John Owen', '1658', 'The Christian life'),
    ('spiritually-minded', ['owen/spirituallyminded'], 'The Grace and Duty of Being Spiritually Minded', 'John Owen', '1681',
     'The Christian life'),
    ('apostasy', ['owen/apostasy'], 'The Nature and Causes of Apostasy from the Gospel', 'John Owen', '1676', 'The Christian life'),
    ('psalm-130', ['owen/psalm130'], 'A Practical Exposition upon Psalm 130', 'John Owen', '1668', 'The Christian life'),
    ('saint-indeed', ['flavel/saintindeed'], 'A Saint Indeed (Keeping the Heart)', 'John Flavel', '1668', 'The Christian life'),
    ('grace-abounding', ['bunyan/grace'], 'Grace Abounding to the Chief of Sinners', 'John Bunyan', '1666', 'The Christian life'),
    ('call-to-the-unconverted', ['baxter/unconverted'], 'A Call to the Unconverted', 'Richard Baxter', '1658', 'The Christian life'),
    ('gods-way-of-peace', ['bonar/peace'], 'God’s Way of Peace', 'Horatius Bonar', '1862', 'The Christian life'),
    ('serious-call', ['law/serious_call'], 'A Serious Call to a Devout and Holy Life', 'William Law', '1729', 'The Christian life'),
    ('school-of-prayer', ['murray/prayer'], 'With Christ in the School of Prayer', 'Andrew Murray', '1885', 'The Christian life'),
    ('waiting-on-god', ['murray/waiting'], 'Waiting on God', 'Andrew Murray', '1896', 'The Christian life'),
    ('absolute-surrender', ['murray/surrender'], 'Absolute Surrender', 'Andrew Murray', '1895', 'The Christian life'),
    ('the-true-vine', ['murray/true_vine'], 'The True Vine', 'Andrew Murray', '1897', 'The Christian life'),
    ('two-covenants', ['murray/covenants'], 'The Two Covenants', 'Andrew Murray', '1898', 'The Christian life'),
    ('how-to-pray', ['torrey/pray'], 'How to Pray', 'R. A. Torrey', '1900', 'The Christian life'),
    ('pensees', ['pascal/pensees'], 'Pensées', 'Blaise Pascal', '1670 (Trotter’s translation)', 'The Christian life'),
    ('olney-hymns', ['newton/olneyhymns'], 'Olney Hymns', 'John Newton and William Cowper', '1779', 'The Christian life'),
    ('psalms-and-hymns', ['watts/psalmshymns'], 'The Psalms and Hymns', 'Isaac Watts', '1707–1719', 'The Christian life'),
    ('wesley-sermons', ['wesley/sermons'], 'Sermons on Several Occasions', 'John Wesley', '1746–1760', 'The Christian life'),
    ('whitefield-sermons', ['whitefield/sermons'], 'Selected Sermons', 'George Whitefield', '1737–1770', 'The Christian life'),
    ('schaff-history', [f'schaff/hcc{n}' for n in range(1, 9)], 'History of the Christian Church', 'Philip Schaff',
     '1858–1910 (volume 5 by David Schaff)', 'History and the fathers'),
    # Added 2026-10-05 (the author: "add all of those"): the Hickman edition, overlapping the Edwards above.
    ('edwards-works', ['edwards/works1', 'edwards/works2'], 'The Works of Jonathan Edwards', 'Jonathan Edwards', '1834 (Hickman’s edition)',
     'Theology'),
    # Added 2026-11-01 (the author: "add all Jonathan Edwards's works"): CCEL's two Edwards works that
    # Hickman's edition, printed before they were found, doesn't hold.
    ('treatise-on-grace', ['edwards/treatiseongrace'], 'Treatise on Grace', 'Jonathan Edwards', '1865 (Grosart’s edition)',
     'Theology'),
    ('essay-on-the-trinity', ['edwards/trinity'], 'An Unpublished Essay on the Trinity', 'Jonathan Edwards',
     '1903 (Fisher’s edition)', 'Theology'),
]
BOOKS += [(bid, tuple(f'CCEL/books/{w.replace("/", "-")}' for w in works), title, author, written, group, CCEL_LICENCE)
          for bid, works, title, author, written, group in CCEL_BOOKS]
# Added 2026-10-05 too: books read from ebooks and web pages (server/htmlbooks.py). Gurnall and Foxe
# from CCEL's HTML pages (CCEL has no ThML of them); the Brethren writers from STEM Publishing's
# EPUBs and Miller's Church History from its pages (stempublishing.com: "freely access and use …
# for personal study … do not republish without permission", which a private app keeps to). Each
# author is long dead, so the works are public domain. Their Scripture is written out.
CCEL_HTML = {'gurnall-armour': ('https://ccel.org/ccel/gurnall/armour/files/', ['index.html'] + htmlbooks.GURNALL_PAGES),
             'foxe-martyrs': ('https://ccel.org/ccel/foxe/martyrs/files/', ['index.html', 'begin.htm'] + [f'fox{n}.htm' for n in range(101, 123)])}
BOOKS += [
    ('christian-in-complete-armour', 'CCEL/html/gurnall-armour', 'The Christian in Complete Armour', 'William Gurnall', '1655–1662',
     'The Christian life', 'Public domain; CCEL’s pages'),
    ('book-of-martyrs', 'CCEL/html/foxe-martyrs', 'Foxe’s Book of Martyrs', 'John Foxe', '1563 (Forbush’s edition, 1926)',
     'History and the fathers', 'Public domain; CCEL’s pages'),
]
STEM = 'https://www.stempublishing.com/'
STEM_LICENCE = 'Public domain (the author died in {died}); STEM Publishing’s edition (stempublishing.com), free for personal study, not to be republished'
# (file under STEM/, title, author, the year the author died, its path under STEM's ebooks/), from
# STEM's catalogue (ebooks/_catalog), each author's books in a reading order.
STEM_EBOOKS = [
    # J. N. Darby (died 1882)
    ('jnd-apologetic', 'Collected Writings: Apologetic', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Apologetic%20%28169%29/JND%20-%20Apologetic%20-%20J.%20N.%20Darby.epub'),
    ('jnd-critical', 'Collected Writings: Critical', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Critical%20%28168%29/JND%20-%20Critical%20-%20J.%20N.%20Darby.epub'),
    ('jnd-doctrinal', 'Collected Writings: Doctrinal', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Doctrinal%20%28167%29/JND%20-%20Doctrinal%20-%20J.%20N.%20Darby.epub'),
    ('jnd-ecclesiastical', 'Collected Writings: Ecclesiastical', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Ecclesiastical%20%28166%29/JND%20-%20Ecclesiastical%20-%20J.%20N.%20Darby.epub'),
    ('jnd-evangelic', 'Collected Writings: Evangelic', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Evangelic%20%28165%29/JND%20-%20Evangelic%20-%20J.%20N.%20Darby.epub'),
    ('jnd-expository', 'Collected Writings: Expository', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Expository%20%28164%29/JND%20-%20Expository%20-%20J.%20N.%20Darby.epub'),
    ('jnd-practical', 'Collected Writings: Practical', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Practical%20%28159%29/JND%20-%20Practical%20-%20J.%20N.%20Darby.epub'),
    ('jnd-prophetic', 'Collected Writings: Prophetic', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Prophetic%20%28158%29/JND%20-%20Prophetic%20-%20J.%20N.%20Darby.epub'),
    ('jnd-miscellaneous', 'Miscellaneous Writings', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Miscellaneous%20%28163%29/JND%20-%20Miscellaneous%20-%20J.%20N.%20Darby.epub'),
    ('jnd-notes-and-comments', 'Notes and Comments', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Notes%20and%20Comments%20%28162%29/JND%20-%20Notes%20and%20Comments%20-%20J.%20N.%20Darby.epub'),
    ('jnd-notes-and-jottings', 'Notes and Jottings', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Notes%20and%20Jottings%20%28161%29/JND%20-%20Notes%20and%20Jottings%20-%20J.%20N.%20Darby.epub'),
    ('jnd-other', 'Other Writings', 'J. N. Darby', 1882, 'J.%20N.%20Darby/JND%20-%20Other%20%28160%29/JND%20-%20Other%20-%20J.%20N.%20Darby.epub'),
    # William Kelly (died 1906)
    ('wkelly-pentateuch', 'The Pentateuch', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Pentateuch%20%28207%29/WKELLY%20-%20Pentateuch%20-%20William%20Kelly.epub'),
    ('wkelly-earlier-historical-books', 'The Earlier Historical Books', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Earlier%20Historical%20Books%20%28218%29/WKELLY%20-%20Earlier%20Historical%20Books%20-%20William%20Kelly.epub'),
    ('wkelly-major-old-testament-works', 'Major Old Testament Works', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Major%20Old%20Testament%20works%20%28211%29/WKELLY%20-%20Major%20Old%20Testament%20works%20-%20William%20Kelly.epub'),
    ('wkelly-minor-prophets', 'The Minor Prophets', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Minor%20Prophets%20%28210%29/WKELLY%20-%20Minor%20Prophets%20-%20William%20Kelly.epub'),
    ('wkelly-gospels', 'The Gospels', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Gospels%20%28214%29/WKELLY%20-%20Gospels%20-%20William%20Kelly.epub'),
    ('wkelly-major-new-testament-works', 'Major New Testament Works', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Major%20New%20Testament%20works%20%28212%29/WKELLY%20-%20Major%20New%20Testament%20works%20-%20William%20Kelly.epub'),
    ('wkelly-epistles-of-paul', 'The Epistles of Paul', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Epistles%20of%20Paul%20%28217%29/WKELLY%20-%20Epistles%20of%20Paul%20-%20William%20Kelly.epub'),
    ('wkelly-acts-catholic-epistles-and-revelation', 'Acts, the Catholic Epistles and Revelation', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Acts%2C%20Catholic%20Epistles%2C%20and%20Re%20%28222%29/WKELLY%20-%20Acts%2C%20Catholic%20Epistles%2C%20and%20Re%20-%20William%20Kelly.epub'),
    ('wkelly-the-new-testament-doctrine-of-the-holy-spirit', 'The New Testament Doctrine of the Holy Spirit', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20The%20New%20Testament%20Doctrine%20of%20t%20%28205%29/WKELLY%20-%20The%20New%20Testament%20Doctrine%20of%20t%20-%20William%20Kelly.epub'),
    ('wkelly-god-s-inspiration-of-the-scriptures', 'God’s Inspiration of the Scriptures', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20God%27s%20Inspiration%20of%20the%20Script%20%28216%29/WKELLY%20-%20God%27s%20Inspiration%20of%20the%20Script%20-%20William%20Kelly.epub'),
    ('wkelly-the-second-coming-and-kingdom-of-the-lord-and-saviour-jesus-christ', 'The Second Coming and Kingdom of the Lord', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20The%20Second%20Coming%20and%20Kingdom%20o%20%28204%29/WKELLY%20-%20The%20Second%20Coming%20and%20Kingdom%20o%20-%20William%20Kelly.epub'),
    ('wkelly-gospel-words', 'Gospel Words', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Gospel%20Words_%20%28215%29/WKELLY%20-%20Gospel%20Words_%20-%20William%20Kelly.epub'),
    ('wkelly-articles-from-the-bible-treasury', 'Articles from the Bible Treasury', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Articles%20from%20the%20Bible%20Treasur%20%28220%29/WKELLY%20-%20Articles%20from%20the%20Bible%20Treasur%20-%20William%20Kelly.epub'),
    ('wkelly-answers-to-questions-from-the-bible-treasury', 'Answers to Questions from the Bible Treasury', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Answers%20to%20Questions%20from%20the%20B%20%28221%29/WKELLY%20-%20Answers%20to%20Questions%20from%20the%20B%20-%20William%20Kelly.epub'),
    ('wkelly-the-christian-annotator', 'The Christian Annotator', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20The%20Christian%20Annotator_%20%28206%29/WKELLY%20-%20The%20Christian%20Annotator_%20-%20William%20Kelly.epub'),
    ('wkelly-miscellaneous-writings', 'Miscellaneous Writings', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Miscellaneous%20Writings%20%28209%29/WKELLY%20-%20Miscellaneous%20Writings%20-%20William%20Kelly.epub'),
    ('wkelly-biographical', 'Biographical Writings', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Biographical%20%28219%29/WKELLY%20-%20Biographical%20-%20William%20Kelly.epub'),
    ('wkelly-hymns-and-poems', 'Hymns and Poems', 'William Kelly', 1906, 'William%20Kelly/WKELLY%20-%20Hymns%20and%20poems%20%28213%29/WKELLY%20-%20Hymns%20and%20poems%20-%20William%20Kelly.epub'),
    # J. G. Bellett (died 1864)
    ('jgb-the-evangelists', 'The Evangelists', 'J. G. Bellett', 1864, 'J.%20G.%20Bellett/JGB%20-%20The%20Evangelists%20%28174%29/JGB%20-%20The%20Evangelists%20-%20J.%20G.%20Bellett.epub'),
    ('jgb-the-patriarchs', 'The Patriarchs', 'J. G. Bellett', 1864, 'J.%20G.%20Bellett/JGB%20-%20The%20Patriarchs%20%28173%29/JGB%20-%20The%20Patriarchs%20-%20J.%20G.%20Bellett.epub'),
    ('jgb-the-minor-prophets', 'The Minor Prophets', 'J. G. Bellett', 1864, 'J.%20G.%20Bellett/JGB%20-%20The%20Minor%20Prophets%20%28172%29/JGB%20-%20The%20Minor%20Prophets%20-%20J.%20G.%20Bellett.epub'),
    ('jgb-other-books', 'Other Books', 'J. G. Bellett', 1864, 'J.%20G.%20Bellett/JGB%20-%20Other%20Books%20%28176%29/JGB%20-%20Other%20Books%20-%20J.%20G.%20Bellett.epub'),
    ('jgb-booklets-and-articles', 'Booklets and Articles', 'J. G. Bellett', 1864, 'J.%20G.%20Bellett/JGB%20-%20Booklets%20and%20Articles%20%28177%29/JGB%20-%20Booklets%20and%20Articles%20-%20J.%20G.%20Bellett.epub'),
    ('jgb-short-meditations', 'Short Meditations', 'J. G. Bellett', 1864, 'J.%20G.%20Bellett/JGB%20-%20Short%20meditations%20%28175%29/JGB%20-%20Short%20meditations%20-%20J.%20G.%20Bellett.epub'),
    # C. H. Mackintosh (died 1896)
    ('chm-short-papers', 'Short Papers', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Short%20papers%20%28184%29/CHM%20-%20Short%20papers%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-occasional-papers', 'Occasional Papers', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Occasional%20Papers%20%28185%29/CHM%20-%20Occasional%20Papers%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-articles', 'Articles', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Articles%20%28193%29/CHM%20-%20Articles%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-answers-to-correspondents', 'Answers to Correspondents', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Answers%20to%20Correspondents%20%28195%29/CHM%20-%20Answers%20to%20Correspondents%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-miscellaneous-writings-book-1', 'Miscellaneous Writings, Book 1', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Miscellaneous%20writings%20%28Book%201%29%20%28194%29/CHM%20-%20Miscellaneous%20writings%20%28Book%201%29%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-miscellaneous-writings-book-2', 'Miscellaneous Writings, Book 2', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Miscellaneous%20writings%20%28Book%202%29%20%28192%29/CHM%20-%20Miscellaneous%20writings%20%28Book%202%29%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-miscellaneous-writings-book-3', 'Miscellaneous Writings, Book 3', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Miscellaneous%20writings%20%28Book%203%29%20%28191%29/CHM%20-%20Miscellaneous%20writings%20%28Book%203%29%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-miscellaneous-writings-book-4', 'Miscellaneous Writings, Book 4', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Miscellaneous%20writings%20%28Book%204%29%20%28190%29/CHM%20-%20Miscellaneous%20writings%20%28Book%204%29%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-miscellaneous-writings-book-5', 'Miscellaneous Writings, Book 5', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Miscellaneous%20writings%20%28Book%205%29%20%28189%29/CHM%20-%20Miscellaneous%20writings%20%28Book%205%29%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-miscellaneous-writings-book-6', 'Miscellaneous Writings, Book 6', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Miscellaneous%20writings%20%28Book%206%29%20%28187%29/CHM%20-%20Miscellaneous%20writings%20%28Book%206%29%20-%20C.%20H.%20Mackintosh.epub'),
    ('chm-miscellaneous-writings-book-7', 'Miscellaneous Writings, Book 7', 'C. H. Mackintosh', 1896, 'C.%20H.%20Mackintosh/CHM%20-%20Miscellaneous%20writings%20%28Book%207%29%20%28188%29/CHM%20-%20Miscellaneous%20writings%20%28Book%207%29%20-%20C.%20H.%20Mackintosh.epub'),
    # W. T. P. Wolston (died 1917)
    ('w-t-p-wolston-another-comforter', '“Another Comforter”', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20_Another%20Comforter_%20%2825%29/W.%20T.%20P.%20Wolston%20-%20_Another%20Comforter_%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-simon-peter-his-life-and-letters', 'Simon Peter: His Life and Letters', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20Simon%20Peter%20-%20His%20Lif%20%2828%29/W.%20T.%20P.%20Wolston%20-%20Simon%20Peter%20-%20His%20Lif%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-the-forty-days-of-scripture', 'The “Forty Days” of Scripture', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20The%20_Forty%20Days_%20of%20S%20%2827%29/W.%20T.%20P.%20Wolston%20-%20The%20_Forty%20Days_%20of%20S%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-night-scenes-of-scripture', 'Night Scenes of Scripture', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20Night%20Scenes%20of%20Scrip%20%2831%29/W.%20T.%20P.%20Wolston%20-%20Night%20Scenes%20of%20Scrip%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-young-men-of-scripture', 'Young Men of Scripture', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20Young%20Men%20of%20Scriptur%20%2826%29/W.%20T.%20P.%20Wolston%20-%20Young%20Men%20of%20Scriptur%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-seekers-for-light', 'Seekers for Light', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20Seekers%20for%20Light%20%2830%29/W.%20T.%20P.%20Wolston%20-%20Seekers%20for%20Light%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-behold-the-bridegroom', 'Behold the Bridegroom!', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20Behold%20the%20Bridegroom%20%2823%29/W.%20T.%20P.%20Wolston%20-%20Behold%20the%20Bridegroom%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-the-church-what-is-it', 'The Church: What Is It?', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20The%20Church_%20What%20is%20i%20%2829%29/W.%20T.%20P.%20Wolston%20-%20The%20Church_%20What%20is%20i%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-handfuls-of-purpose', '“Handfuls of Purpose”', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20_Handfuls%20of%20Purpose_%20%2822%29/W.%20T.%20P.%20Wolston%20-%20_Handfuls%20of%20Purpose_%20-%20W.%20T.%20P.%20Wolston.epub'),
    ('w-t-p-wolston-articles', 'Articles', 'W. T. P. Wolston', 1917, 'W.%20T.%20P.%20Wolston/W.%20T.%20P.%20Wolston%20-%20Articles%20%2824%29/W.%20T.%20P.%20Wolston%20-%20Articles%20-%20W.%20T.%20P.%20Wolston.epub'),
    # Andrew Miller (died 1883)
    ('andrew-miller-writings', 'Writings', 'Andrew Miller', 1883, 'Andrew%20Miller/Andrew%20Miller%20-%20Writings%20%28108%29/Andrew%20Miller%20-%20Writings%20-%20Andrew%20Miller.epub'),
]
BRETHREN = 'Brethren writers'
BOOKS += [(f'stem-{file}', f'STEM/{file}.epub', title, author, f'died {died}', BRETHREN, STEM_LICENCE.format(died=died))
          for file, title, author, died, _ in STEM_EBOOKS]
BOOKS.append(('short-papers-on-church-history', 'STEM/miller-church-history', 'Short Papers on Church History', 'Andrew Miller',
              '1873–1878', BRETHREN, STEM_LICENCE.format(died=1883)))
# Added 2026-10-07 (the content plan, docs/content-plan.md items 5, 6, 20–23, 25, 32, 33 and 40;
# decision 63): more books by their own editions' pages, EPUBs and texts, each read with its
# footnotes kept as notes after the paragraph citing them (NOTED, below).
# STEM's pages of three Brethren writers' books, each a contents page and a page a chapter:
# (id, title, author, written (the author's death, as STEM's other books have it: the pages don't
# date the books), the year the author died, folder under STEM's authors/, pages, the contents page
# first). Hole died in 1964: public domain in Canada, not everywhere.
STEM_PAGES = [
    ('hole-foundations-of-the-faith', 'Foundations of the Faith', 'F. B. Hole', 'died 1964', 1964, 'hole/Faith',
     ['Foundations', 'Inspiration', 'Deity_Humanity', 'Creatfal', 'Atonement', 'Propitiation', 'Resurrection', 'Future_Punishment',
      'WorkIndwellingSpirit', 'Last_Adam', 'Fatherhood_and_Sonship', 'PresentPosition', '2Advent', 'Conclusion']),
    ('hole-the-great-salvation', 'The Great Salvation', 'F. B. Hole', 'died 1964', 1964, 'hole/Salv',
     ['Great_Salvation', 'Forgiveness', 'Justification', 'Redemption', 'Reconciliation', 'Salvation', 'Sanctification', 'New_Birth',
      'Quickening', 'Gift_HS', 'NEW_CREATION']),
    ('hole-outlines-of-truth', 'Outlines of Truth', 'F. B. Hole', 'died 1964', 1964, 'hole/Truth',
     ['Truth', 'FaithWrk', 'PeaceDel', 'Safety', 'LawGrace', 'Sin', 'New_Nature', 'Bloodwat', 'GraceDis', 'Election', 'Israel_Church',
      'WorshipService', 'RaptureAppearing']),
    ('ridout-how-to-study-the-bible', 'How to Study the Bible', 'Samuel Ridout', 'died 1930', 1930, 'S_Ridout',
     ['SR_How_to_study_Bible'] + [f'SR_How_to_study_Bible{n:02}' for n in range(24)]),
    ('ridout-lectures-on-the-tabernacle', 'Lectures on the Tabernacle', 'Samuel Ridout', 'died 1930', 1930, 'S_Ridout',
     [f'SR_Tabernacle{n:02}' for n in range(21)]),
    ('ridout-the-church-and-its-order', 'The Church and Its Order According to Scripture', 'Samuel Ridout', 'died 1930', 1930, 'S_Ridout',
     [f'SR_Church{n}' for n in range(9)]),
    ('ridout-the-person-and-work-of-the-holy-spirit', 'The Person and Work of the Holy Spirit', 'Samuel Ridout', 'died 1930', 1930,
     'S_Ridout', [f'SR_Holy_Spirit{n}' for n in range(8)]),
    ('ridout-from-genesis-to-revelation', 'From Genesis to Revelation', 'Samuel Ridout', 'died 1930', 1930, 'S_Ridout',
     ['SR_Gen_Rev00', 'SR_Gen_Rev00b'] + [f'SR_Gen_Rev{n:02}' for n in range(1, 13)]),
    ('grant-christian-holiness', 'Christian Holiness', 'F. W. Grant', 'died 1902', 1902, 'FW_Grant',
     ['FWG_Christian_Holiness'] + [f'FWG_Christian_Holiness{n}' for n in range(9)]),
    ('grant-the-lessons-of-the-ages', 'The Lessons of the Ages', 'F. W. Grant', 'died 1902', 1902, 'FW_Grant',
     ['FWG_Ages_Lessons'] + [f'FWG_Ages_Lessons{n}' for n in range(6)]),
    ('grant-the-crowned-christ', 'The Crowned Christ', 'F. W. Grant', 'died 1902', 1902, 'FW_Grant',
     ['FWG_Crowned_Christ'] + [f'FWG_Crowned_Christ{n:02}' for n in range(15)]),
    ('grant-genesis-in-the-light-of-the-new-testament', 'Genesis in the Light of the New Testament', 'F. W. Grant', 'died 1902', 1902,
     'FW_Grant', ['FWG_Genesis'] + [f'FWG_Genesis{n}' for n in range(8)]),
    ('grant-the-prophetic-history-of-the-church', 'The Prophetic History of the Church', 'F. W. Grant', 'died 1902', 1902, 'FW_Grant',
     ['FWG_Prophetic_History_Church'] + [f'FWG_Prophetic_History_Church{n}' for n in range(1, 9)]),
]
STEM_CANADA = 'Public domain in Canada (the author died in {died}); STEM Publishing’s edition (stempublishing.com), free for personal study, not to be republished'
BOOKS += [(bid, f'STEM/{bid}', title, author, written, BRETHREN, (STEM_CANADA if died > 1950 else STEM_LICENCE).format(died=died))
          for bid, title, author, written, died, _, _ in STEM_PAGES]
# Added 2026-11-21 (the second STEM batch): books STEM gives whole on a page, in folders under STEM/
# named for the site's (STEM_WHOLE_PAGES; server/htmlbooks.read_stem_page). Rossier wrote in French:
# John the Baptist, Simon Peter and the Red Heifer were translated in the Christian Friend
# (1887–1890); the others' translations aren't dated (STEM has most of Rossier's English "by kind
# permission of Believer's Bookshelf"). Dennett died in 1914. Knight's preface is dated October
# 1888 (G. Morrish); his death year wasn't found, but a man writing a church history in 1888 died
# long before 1972. No page carries a notice of its own. Their expositions of Bible books are
# commentaries (server/stem.py). (id, folder under STEM/, its site path, pages, title, author,
# written, licence)
ROSSIER_UNDATED = ('Rossier died in 1928; the English translation’s date isn’t given (STEM has most of Rossier’s English “by '
                   'kind permission of Believer’s Bookshelf”), so it may not be public domain; STEM Publishing’s edition '
                   '(stempublishing.com), free for personal study, not to be republished')
STEM_WHOLE_PAGES = [
    ('rossier-jobs-three-questions', 'rossier', 'authors/rossier', ['JOBS3QST'], 'Job’s Three Questions and Their Answers',
     'H. L. Rossier', 'died 1928', ROSSIER_UNDATED),
    ('rossier-john-the-baptist', 'rossier', 'authors/rossier', ['JOHNBAPT'], 'John the Baptist', 'H. L. Rossier',
     '1887 (in English)', STEM_LICENCE.format(died=1928)),
    ('rossier-simon-peter', 'rossier', 'authors/rossier', ['SimonPtr'], 'Simon Peter', 'H. L. Rossier', '1890 (in English)',
     STEM_LICENCE.format(died=1928)),
    ('rossier-the-red-heifer-and-a-meeting-of-the-assembly', 'rossier', 'authors/rossier', ['RedHeif', 'ASSM_MTG'],
     'The Red Heifer; What Is a Meeting of the Assembly?', 'H. L. Rossier', 'died 1928', ROSSIER_UNDATED),
    ('dennett-typical-teachings-of-exodus', 'dennett', 'authors/dennett', ['EXODUS1', 'EXODUS2'], 'Typical Teachings of Exodus',
     'Edward Dennett', '1889'),
    ('dennett-unsearchable-riches', 'dennett', 'authors/dennett', ['Unsearch'], 'Unsearchable Riches', 'Edward Dennett', 'died 1914'),
    ('dennett-the-children-of-god', 'dennett', 'authors/dennett', ['Children'], 'The Children of God', 'Edward Dennett', '1883'),
    ('dennett-fundamental-truths-of-salvation', 'dennett', 'authors/dennett', ['Fundamen'], 'Fundamental Truths of Salvation',
     'Edward Dennett', 'died 1914'),
    ('dennett-the-three-marys', 'dennett', 'authors/dennett', ['3marys'], 'The Three Marys', 'Edward Dennett', 'died 1914'),
    ('dennett-the-blessed-hope', 'dennett', 'authors/dennett', ['Hope_the'], 'The Blessed Hope', 'Edward Dennett', 'died 1914'),
    ('dennett-gods-way', 'dennett', 'authors/dennett', ['Godsways'], 'God’s Way of Peace; of Rest, Power and Consecration; of Holiness',
     'Edward Dennett', 'died 1914'),
    ('dennett-the-christian-household', 'dennett', 'authors/dennett', ['Houshold'], 'The Christian Household', 'Edward Dennett',
     'died 1914'),
    ('dennett-the-name-above-every-name', 'dennett', 'authors/dennett', ['NAMEABVE'], 'The Name Above Every Name', 'Edward Dennett',
     'died 1914'),
    ('dennett-recovered-truths', 'dennett', 'authors/dennett', ['Recoverd'], 'Recovered Truths', 'Edward Dennett', '1875'),
    ('dennett-twelve-letters-to-young-believers', 'dennett', 'authors/dennett', ['12lettrs'], 'Twelve Letters to Young Believers',
     'Edward Dennett', 'died 1914'),
    ('dennett-simple-christian-truths', 'dennett', 'authors/dennett', ['SIMPLE'], 'Simple Christian Truths', 'Edward Dennett', '1886'),
    ('dennett-the-glories-of-christ-as-the-son-of-man', 'dennett', 'authors/dennett', ['Son_man'],
     'The Glories of Christ as the Son of Man', 'Edward Dennett', 'died 1914'),
    ('dennett-christ-as-the-morning-star', 'dennett', 'authors/dennett', ['Star_sun'],
     'Christ as the Morning Star and the Sun of Righteousness', 'Edward Dennett', 'died 1914'),
    ('knight-a-concise-history-of-the-church', 'knight-church-history', 'history/Young', ['AEK'],
     'A Concise History of the Church: From the Apostolic Era to the Establishment of the Reformation', 'Alfred E. Knight', '1888',
     'Public domain (published 1888; Knight’s death year not found, but he wrote it as a grown man in 1888); STEM Publishing’s '
     'edition (stempublishing.com), free for personal study, not to be republished'),
]
BOOKS += [(bid, tuple(f'STEM/{folder}/{page}.html' for page in pages), title, author, written, BRETHREN,
           rest[0] if rest else STEM_LICENCE.format(died=1914))
          for bid, folder, _, pages, title, author, written, *rest in STEM_WHOLE_PAGES]
STEM_WHOLE_FOLDERS = {folder for _, folder, *_ in STEM_WHOLE_PAGES}
# Darby's letters (1832–1882), STEM's page for each under its three volumes' lists
# (authors/darby/letters/): a letter's page is 5, its volume, its number in three figures and the
# language it was written in (E, F, G, I), as these strings give them, a letter a character ('-'
# where the list skips a number). STEM's index of them names the correspondents from L. J. L.
# Hodgett's list ("Published September 1995 by: L. J. L. Hodgett©"); that index isn't read, and the
# letters' own pages carry no notice.
DARBY_LETTERS = [
    ('EEEEEEEEEEEFFEEEFEFEEFFFEFFEEEFFFFFFFFEFEEEEFEEFEEEEEEEEFEEEEEEEFEEFEEEFFEEEFFEFFFEFFEFEEEFEEEEEEEFF'
     'FFFFEFEFEEEEEEEFFFEEFEEEEFFEFEFFFFFFEFEFFEEEEFFFFFFFFEEFFFEEEFEEEFFEEEEEEEEEEEEEFFFFFFFFFFEEFFFEFFEE'
     'EEEEEEEEEEEEEEEEEEEEFEEEEEEEEEEEEEEEEEFEEEEFEEEEEFEEEEEFEEEEEEEEEEEFEEFEEEEEEEEFEIEEEEFFFEEEEFEEEEEE'
     'EEEEEEGEFEEEFEEEEEEEEEEEEF'),
    ('EEEEEEEEFEEEEFEEEEFFEEEEEFEEEEEIFEEIEEEEEFIEEEEEEEEEEEEEFEIIEFFEEEEEEEFFEEEEEEEEEEEEFFEEIEFEEEEEGIIE'
     'EEEIEEEEEEEEEEEEEEEFFEEEEEEEEIEEEEEEEEEEIFEEEEEIEFEEEEEFEFGEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEFFEEEFFFFEE'
     'EEEEFFEEEEEEEEEEEEEEEEEEGEEEEIIEEFEEEEEFIGEEFEFFEEEIEEEEEEEEFGEEEEEEEEEEEEEEEEEEFFFEEEEEFEEEFFEEEEEE'
     'EFFFEEEEEEEEEEEEEEEEEEEEEEEEEIEEEEEEEEEEEEEEEIEEE'),
    ('EEEEEEEEFEEEEEEEEEEEEEEEEEEEEEEEEEIEEEEEIEEEEFEEEGEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEFEEEE'
     'EEEEEEEEEEEEEFEEEEEEEEEEEEEEEEEEEEEFEEGEEEEEEEEFFEEEEEEEEEEEEEFEEEEEEEEEEEEEEEEEEEEEEEFEEEEFEEEEEEEF'
     'EFEEEEFEFFFFEFFEEFEEEEEEEEEEEEEEEEEEFEEEEEE-EEEEEEEEEEEFEEEEEEEEEEFFFEEEEEEEEEFEEEEEEEEEEEEEEEEEEEEE'
     'EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEFEEEEEEEEEEEEEEEEEEEEEEE'),
]
DARBY_LETTER_PAGES = [f'5{v}{n:03}{lang}' for v, langs in enumerate(DARBY_LETTERS, 1) for n, lang in enumerate(langs, 1) if lang != '-']
BOOKS.append(('darby-letters', tuple(f'STEM/darby-letters/{page}.html' for page in ['volume-1', 'volume-2', 'volume-3'] + DARBY_LETTER_PAGES),
              'Letters of J. N. Darby', 'J. N. Darby', '1832–1882', BRETHREN,
              'Public domain (Darby died in 1882; the letters first collected in three volumes by G. Morrish); STEM Publishing’s '
              'edition (stempublishing.com), free for personal study, not to be republished'))
# William Gross's modernized editions (onthewing.org): "free for your personal use … you may not
# modify them, or sell them", so the text is kept as he edited it, with his notices.
OTW = 'https://onthewing.org/user/'
OTW_LICENCE = ('Public domain original ({year}); William Gross’s modernized edition (onthewing.org), free for personal use, '
               'not to be sold or modified')
# (id, file under OnTheWing/, title, author, written, group, the original's year, its name at On the Wing)
ON_THE_WING = [
    ('rare-jewel-of-christian-contentment', 'burroughs-rare-jewel', 'The Rare Jewel of Christian Contentment', 'Jeremiah Burroughs',
     '1648', 'The Christian life', 1648, 'Burroughs%20-%20Jewel%20of%20Contentment%20-%20Modern.epub'),
    ('the-bruised-reed', 'sibbes-bruised-reed', 'The Bruised Reed', 'Richard Sibbes', '1630', 'The Christian life', 1630,
     'Sibbes%20-%20Bruised%20Reed%20-%20Updated.epub'),
    ('a-lifting-up-for-the-downcast', 'bridge-lifting-up-for-the-downcast', 'A Lifting Up for the Downcast', 'William Bridge', '1649',
     'The Christian life', 1649, 'Bridge_Wm%20-%20Lifting%20Up%20the%20Downcast.epub'),
    ('marrow-of-sacred-divinity', 'ames-marrow-of-sacred-divinity', 'The Marrow of Sacred Divinity', 'William Ames',
     '1627 (the English translation, 1639)', 'Theology', 1639, 'Ames%20-%20Marrow%20of%20Sacred%20Divinity.epub'),
    ('east-london-tabernacle-sermons', 'brown-east-london-tabernacle-sermons', 'East London Tabernacle Sermons', 'Archibald G. Brown',
     '1868–1873', 'The Christian life', 1873, 'Brown_AG%20-%20Sermons.epub'),
]
BOOKS += [(bid, f'OnTheWing/{file}.epub', title, author, written, group, OTW_LICENCE.format(year=year))
          for bid, file, title, author, written, group, year, _ in ON_THE_WING]
# CCEL's ThML of Watson's two treatises that go with A Body of Divinity, and Yonge's Philo: an older
# translation and a background source, not commentary. CCEL's Philo follows a modern reprint (its
# order, titles and section numbers); that reprint's own notes ("Yonge's title, …") are left out.
BACKGROUND = 'Background'
# A. W. Pink's books at CCEL (2026-10-20): he died in 1952, so they are public domain in Canada (his
# expositions of John and Hebrews are a commentary in library.sqlite3).
PINK = [
    ('pink-the-antichrist', ['pink/antichrist'], 'The Antichrist', 'A. W. Pink', '1923', 'Theology'),
    ('pink-the-redeemers-return', ['pink/return'], 'The Redeemer’s Return', 'A. W. Pink', '1918', 'Theology'),
    ('pink-divine-inspiration', ['pink/inspiration'], 'The Divine Inspiration of the Bible', 'A. W. Pink', '1917', 'Theology'),
    ('pink-the-godhood-of-god', ['pink/godhood'], 'The Godhood of God', 'A. W. Pink', '1920s', 'Theology'),
    ('pink-the-law-and-the-saint', ['pink/law'], 'The Law and the Saint', 'A. W. Pink', '1920s', 'The Christian life'),
    ('pink-the-doctrine-of-justification', ['pink/just'], 'The Doctrine of Justification', 'A. W. Pink', '1930s', 'Theology'),
    ('pink-comfort-for-christians', ['pink/comfort'], 'Comfort for Christians', 'A. W. Pink', '1920s', 'The Christian life'),
    ('pink-tithing', ['pink/tithing'], 'Tithing', 'A. W. Pink', '1920s', 'The Christian life'),
]
CCEL_BOOKS += [
    ('ten-commandments', ['watson/commandments'], 'The Ten Commandments', 'Thomas Watson', '1692', 'Theology'),
    ('lords-prayer', ['watson/prayer'], 'The Lord’s Prayer', 'Thomas Watson', '1692', 'Theology'),
]
BOOKS += [(bid, tuple(f'CCEL/books/{w.replace("/", "-")}' for w in works), title, author, written, group, CCEL_LICENCE)
          for bid, works, title, author, written, group in CCEL_BOOKS[-2:]]
CCEL_BOOKS += PINK
BOOKS += [(bid, tuple(f'CCEL/books/{w.replace("/", "-")}' for w in works), title, author, written, group,
           'Public domain in Canada (Pink died in 1952); CCEL’s edition')
          for bid, works, title, author, written, group in PINK]
BOOKS.append(('philo', ('CCEL/books/philo-works',), 'The Works of Philo Judaeus', 'Philo of Alexandria',
              'c. 20 BC–AD 50 (Yonge’s translation, 1854–1855)', BACKGROUND,
              'Public domain (Yonge’s translation, 1854–1855); CCEL’s edition, free for personal, educational and non-profit use, '
              'without the modern reprint’s editorial notes'))
# Added 2026-11-21 (lane content-ccel; the author: "download ALL the suggested things"): Puritan, prayer
# and devotional classics from CCEL's ThML. CCEL's terms: its editions are "based on books that are
# public domain in the United States" and "may be used for personal, educational, or non-profit
# purposes"; none of these books' pages notes another publisher's copyright or permission.
CCEL_CLASSICS = [
    ('power-through-prayer', ['bounds/power'], 'Power Through Prayer', 'E. M. Bounds', '1907', 'The Christian life'),
    ('purpose-in-prayer', ['bounds/purpose'], 'Purpose in Prayer', 'E. M. Bounds', '1920', 'The Christian life'),
    ('necessity-of-prayer', ['bounds/necessity'], 'The Necessity of Prayer', 'E. M. Bounds', '1929', 'The Christian life'),
    ('essentials-of-prayer', ['bounds/essentials'], 'The Essentials of Prayer', 'E. M. Bounds', '1925', 'The Christian life'),
    ('weapon-of-prayer', ['bounds/weapon'], 'The Weapon of Prayer', 'E. M. Bounds', '1931', 'The Christian life'),
    ('prayer-and-praying-men', ['bounds/prayingmen'], 'Prayer and Praying Men', 'E. M. Bounds', '1921', 'The Christian life'),
    ('saints-everlasting-rest', ['baxter/saints_rest'], 'The Saints’ Everlasting Rest', 'Richard Baxter',
     '1650 (the American Tract Society’s abridgment)', 'The Christian life'),
    ('watson-beatitudes', ['watson/beatitudes'], 'The Beatitudes: An Exposition of Matthew 5:1–12', 'Thomas Watson', '1660',
     'The Christian life'),
    ('art-of-divine-contentment', ['watson/contentment'], 'The Art of Divine Contentment', 'Thomas Watson', '1653',
     'The Christian life'),
    ('divine-cordial', ['watson/cordial'], 'A Divine Cordial (All Things for Good)', 'Thomas Watson', '1663', 'The Christian life'),
    ('holy-war', ['bunyan/holy_war'], 'The Holy War', 'John Bunyan', '1682', 'The Christian life'),
    ('crook-in-the-lot', ['boston/crook'], 'The Crook in the Lot', 'Thomas Boston', '1737', 'The Christian life'),
    ('upper-room', ['ryle/upper_room'], 'The Upper Room: Being a Few Truths for the Times', 'J. C. Ryle', '1888',
     'The Christian life'),
    ('deeper-christian-life', ['murray/deeper'], 'The Deeper Christian Life', 'Andrew Murray', '1895', 'The Christian life'),
    ('masters-indwelling', ['murray/indwelling'], 'The Master’s Indwelling', 'Andrew Murray', '1895', 'The Christian life'),
    ('lords-table', ['murray/lords_table'], 'The Lord’s Table', 'Andrew Murray', '1897', 'The Christian life'),
    ('new-life', ['murray/new_life'], 'The New Life: Words of God for Young Disciples', 'Andrew Murray', '1891',
     'The Christian life'),
    ('school-of-obedience', ['murray/obedience'], 'The School of Obedience', 'Andrew Murray', '1898', 'The Christian life'),
    ('working-for-god', ['murray/working'], 'Working for God!', 'Andrew Murray', '1901', 'The Christian life'),
    ('life-of-god-in-the-soul-of-man', ['scougal/life'], 'The Life of God in the Soul of Man', 'Henry Scougal', '1677',
     'The Christian life'),
    ('christians-great-interest', ['guthrie/interest2'], 'The Christian’s Great Interest', 'William Guthrie', '1658',
     'The Christian life'),
    # The nine volumes of Nichol's edition CCEL has (of 22): the Lord's Prayer, the Temptation and
    # Transfiguration, 2 Thessalonians 2, Isaiah 53, James, Jude, Psalm 119 up to the end of volume
    # VIII, and sermons; each volume a top-level section.
    ('manton-works', [f'manton/manton{n:02}' for n in (*range(1, 9), 20)], 'The Works of Thomas Manton (volumes I–VIII and XX)',
     'Thomas Manton', '1640s–1677 (Nichol’s edition, 1870–1874)', 'The Christian life'),
    # Lane content-puritans (2026-11-21): two the research found only at Monergism, which CCEL has
    # too. Rutherford's from True Covenanter's transcription (its bracketed glosses of old words kept).
    ('trial-and-triumph-of-faith', ['rutherford/triumph'], 'The Trial and Triumph of Faith', 'Samuel Rutherford', '1645',
     'The Christian life'),
    ('commenting-and-commentaries', ['spurgeon/comment'], 'Commenting and Commentaries', 'C. H. Spurgeon', '1876',
     'Theology'),
]
CCEL_CLASSICS_LICENCE = 'Public domain; CCEL’s edition, free for personal, educational and non-profit use'
CCEL_BOOKS += CCEL_CLASSICS
BOOKS += [(bid, tuple(f'CCEL/books/{w.replace("/", "-")}' for w in works), title, author, written, group,
           'Public domain in Canada (Bounds died in 1913), marked “Public Domain” by CCEL; CCEL’s edition, free for '
           'personal, educational and non-profit use' if bid == 'weapon-of-prayer' else CCEL_CLASSICS_LICENCE)
          for bid, works, title, author, written, group in CCEL_CLASSICS]
CLASSIC_FILES = {f'{w.replace("/", "-")}.xml.gz' for _, works, *_ in CCEL_CLASSICS for w in works}
# Machen from CCEL's pages of Shane Rosenthal's electronic edition, which "may be copied and
# distributed without restriction" (a few spellings modernized), a page a chapter.
MACHEN_PAGES = ['home.html'] + [f'chr_and_lib_{n}.html' for n in range(1, 8)]
CCEL_HTML['machen-liberalism'] = ('https://ccel.org/ccel/machen/liberalism/', MACHEN_PAGES)
BOOKS.append(('christianity-and-liberalism', 'CCEL/html/machen-liberalism', 'Christianity and Liberalism', 'J. Gresham Machen', '1923',
              'Theology', 'Public domain (1923); CCEL’s pages of Shane Rosenthal’s electronic edition, free to copy and distribute '
              '(a few spellings modernized)'))
# Project Gutenberg's HTML (each catalogue page says "Public domain in the USA"; each author died
# before 1972, so Canada too), the transcribers credited in the licence and Gutenberg's own
# licence left out; and Faded Page's Mere Christianity, public domain in Canada only.
GUTENBERG = 'https://www.gutenberg.org/cache/epub/'
# (id, Gutenberg's number, title, author, written, group, the e-text's makers)
GUTENBERG_BOOKS = [
    ('practical-religion', 38162, 'Practical Religion', 'J. C. Ryle', '1878', 'The Christian life',
     'Colin Bell, Hazel Batey and the Online Distributed Proofreading Team'),
    ('george-muller-of-bristol', 26522, 'George Müller of Bristol and His Witness to a Prayer-Hearing God', 'Arthur T. Pierson', '1899',
     'The Christian life', 'Carl D. DuBois'),
    ('pursuit-of-god', 25141, 'The Pursuit of God', 'A. W. Tozer', '1948', 'The Christian life',
     'Free Elf, Colin Bell and the Online Distributed Proofreading Team'),
    ('wondrous-love', 33520, 'Wondrous Love, and Other Gospel Addresses', 'D. L. Moody', '1876', 'The Christian life',
     'Keith G. Richardson'),
    ('code-of-hammurabi', 17150, 'The Oldest Code of Laws in the World (the Code of Hammurabi)', 'C. H. W. Johns', '1903', BACKGROUND,
     'David Price, from the 1903 T. & T. Clark edition'),
    ('babylonian-legends-of-the-creation', 9914, 'The Babylonian Legends of the Creation', 'E. A. Wallis Budge', '1921', BACKGROUND,
     'the PG Distributed Proofreaders'),
    ('chapman-choice-sayings', 75038, 'Choice Sayings: Notes of Expositions of the Scriptures', 'Robert Cleaver Chapman', '1876 (1888 edition)',
     BRETHREN, 'the Online Distributed Proofreading Team'),
    ('old-babylonian-gilgamesh', 11000, 'An Old Babylonian Version of the Gilgamesh Epic', 'Morris Jastrow and Albert T. Clay', '1920',
     BACKGROUND, 'Jeroen Hellingman'),
]
BOOKS += [(bid, f'Gutenberg/pg{n}.html', title, author, written, group,
           f'Public domain in the USA and Canada; Project Gutenberg’s e-text #{n} (gutenberg.org), made by {makers}')
          for bid, n, title, author, written, group, makers in GUTENBERG_BOOKS]
# Added 2026-10-20 (docs/lanes/library-topics.md): books in several Gutenberg files, each file a
# part (htmlbooks.read_journal: a journal with few headings, cut where its entries are dated).
# Mackintosh's Notes on the Pentateuch is left out: library.sqlite3 has it as a commentary.
# (id, Gutenberg's numbers, the parts' titles, title, author, written, group, the e-texts' makers)
GUTENBERG_PARTS = [
    ('muller-narrative', (20379, 22034, 22148, 20245), ('Part 1', 'Part 2', 'Part 3', 'Part 4'),
     'A Narrative of Some of the Lord’s Dealings with George Müller', 'George Müller', '1837–1856 (the ninth edition, 1895)',
     BRETHREN, 'the Bookworm (bookworm.librivox AT gmail.com) and the Online Distributed Proofreading Team'),
]
BOOKS += [(bid, tuple(f'Gutenberg/pg{n}.html' for n in numbers), title, author, written, group,
           f'Public domain in the USA and Canada; Project Gutenberg’s e-texts #{", #".join(map(str, numbers))} (gutenberg.org), '
           f'made by {makers}')
          for bid, numbers, _, title, author, written, group, makers in GUTENBERG_PARTS]
JOURNAL_PARTS = {f'pg{numbers[0]}': (numbers, parts) for _, numbers, parts, *_ in GUTENBERG_PARTS}
# William MacDonald (1917–2007) from plymouthbrethren.org (2026-10-20): he gave the site his
# permission "to use all his material" (October 2004), and each page says "This work is licensed
# under a Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International License". Christ
# Loved the Church is left out: the author has it in his vault. One Day at a Time's May and June aren't
# on the site. (id, the site's article numbers, title, written, how it's read)
PB = 'https://plymouthbrethren.org/article/'
PB_LICENCE = ('William MacDonald’s, with his permission (October 2004), from plymouthbrethren.org, licensed CC BY-NC-SA 4.0 '
              '(creativecommons.org/licenses/by-nc-sa/4.0): attributed, not sold')
MACDONALD = [
    ('macdonald-true-discipleship', (4000,), 'True Discipleship', '1962', 'book'),
    ('macdonald-where-is-your-treasure', (4001,), 'Where Is Your Treasure?', '1960s', 'book'),
    ('macdonald-lord-break-me', (4002,), 'Lord, Break Me!', '1960s', 'book'),
    ('macdonald-one-day-at-a-time', (4494, 4507, 4496, 4497, 4498, 4501, 4502, 4503, 4504, 4505, 4506),
     'One Day at a Time (January to April, July to December)', '1985', 'months'),
    ('macdonald-articles', (153, 5050, 5221, 2634, 9785, 1065, 10180, 7402, 1919, 9830, 9932, 9673, 2633, 7553, 10340, 6872, 485,
                            442, 1688, 10291, 7568, 231, 165, 164, 7979, 515, 282, 1353, 291, 290, 298, 297, 292, 280, 288, 279, 306,
                            284, 285, 287, 293, 5240, 283, 303, 295, 302, 301, 308, 296, 307, 281, 278, 305, 300, 286, 304, 299, 289,
                            5326),
     'Booklets and Articles', '1960s–2000s', 'articles'),
]
BOOKS += [(bid, tuple(f'PlymouthBrethren/article-{n}.html' for n in numbers), title, 'William MacDonald', written, BRETHREN, PB_LICENCE)
          for bid, numbers, title, written, _ in MACDONALD]
PB_MODES = {bid: mode for bid, *_, mode in MACDONALD}
# the author's own copies (2026-10-20), under Personal/ in the downloads, read for his own study like
# the MacArthur Study Bible: never in Git, exports, tests or anything published (AGENTS.md).
# (id, file under Personal/, title, author, written, group, licence, how it's read)
PERSONAL_BOOKS = [
    ('muller-autobiography-condensed', 'muller-autobiography-condensed.pdf', 'The Autobiography of George Müller (condensed)',
     'George Müller', '1837–1895, condensed and modernized', BRETHREN,
     'the author’s own copy of georgemuller.org’s condensed, modernized version of Müller’s Narrative (the condensation is not '
     'public domain): for his own study, never shared',
     {'start': r'Introduction', 'chapter': r'(.+): Chapter (\d+)', 'headings': r'Conclusion'}),
    # Added 2026-11-01: his e-book of Keller's Generous Justice, its 184 endnotes put where they're cited.
    ('keller-generous-justice', 'keller-generous-justice.pdf', 'Generous Justice: How God’s Grace Makes Us Just',
     'Timothy Keller', '2010', 'The Christian life',
     'the author’s own copy of the Penguin e-book (© 2010 Timothy Keller, not freely licensed): for his own study, never shared',
     {'start': r'INTRODUCTION', 'number': r'INTRODUCTION|ONE|TWO|THREE|FOUR|FIVE|SIX|SEVEN|EIGHT|CHAPTER \d+',
      'notes': r'NOTES', 'headings': r'ACKNOWLEDGMENTS', 'stop': r'ABOUT THE AUTHOR', 'pages': True,
      'caps': lambda text: title_case(text)}),
    # Added 2026-11-21: his e-book of Keller's Preaching (the same Penguin layout as Generous Justice),
    # its endnotes put where they're cited.
    ('keller-preaching', 'keller-preaching.pdf', 'Preaching: Communicating Faith in an Age of Skepticism',
     'Timothy Keller', '2015', 'The Christian life',
     'the author’s own copy of the Viking e-book (© 2015 Redeemer City to City and Timothy Keller, not freely licensed): for his '
     'own study, never shared',
     {'start': r'INTRODUCTION: THREE LEVELS OF THE MINISTRY OF THE', 'start_title': 'Introduction: Three Levels of the Ministry of the Word',
      'number': r'ONE|TWO|THREE|FOUR|FIVE|SIX|SEVEN', 'notes': r'NOTES', 'notes_end': r'ABOUT THE IMPRINT',
      'chapter_notes': r'(?:INTRODUCTION|PROLOGUE|APPENDIX): .+|CHAPTER \d+: .+',
      'headings': r'PROLOGUE: WHAT IS GOOD PREACHING\?|PART (?:ONE|TWO|THREE)|ACKNOWLEDGMENTS|APPENDIX: WRITING AN EXPOSITORY MESSAGE',
      'drop': r'WORD|Serving the Word|Reaching the People|In Demonstration of the Spirit and of Power',
      'subheads': r"[A-Z][A-Z’'‘,:;.\-—?!() ]{6,}", 'stop': r'ABOUT THE IMPRINT', 'pages': True,
      'caps': lambda text: title_case(text)}),
    # Added 2026-11-21: Keller's How to Reach the West Again, Redeemer City to City's free PDF
    # (© 2020, all rights reserved), read from its fonts; its pull quotes and rules left out.
    ('keller-reach-the-west', 'keller-reach-the-west.pdf', 'How to Reach the West Again', 'Timothy Keller', '2020',
     'The Christian life',
     'the author’s own copy of Redeemer City to City’s PDF (© 2020 Redeemer City to City, all rights reserved, given away by '
     'the publisher): for his own study, never shared',
     {'typeset': True, 'top': 60, 'bottom': 715, 'start': r'BY TIMOTHY KELLER', 'start_title': 'Introduction',
      'stop': r'(?!x)x', 'heads': r'^Gotham', 'part': 21, 'title': 15, 'number': 999, 'epigraph': 0, 'notes': 12,
      'leading': 24, 'omit_sizes': {18, 20}, 'omit': r'_{6,}',
      'caps': lambda text: title_case(text)}),
    # Added 2026-11-06 (lane reshelving's folder check): his copy of Piper's Think, Crossway's
    # print PDF, read from its fonts (htmlbooks.read_typeset_pdf).
    ('piper-think', 'piper-think.pdf', 'Think: The Life of the Mind and the Love of God', 'John Piper', '2010', 'The Christian life',
     'the author’s own copy of the Crossway book (© 2010 Desiring God Foundation, not freely licensed): for his own study, '
     'never shared',
     {'typeset': True, 'top': 105, 'bottom': 900, 'start': r'Foreword', 'stop': r'General Index', 'heads': r'^Gotham',
      'part': 33, 'title': 24, 'number': 40, 'epigraph': 12, 'notes': 10, 'leading': 21, 'verse': 'MiloOT'}),
    # Added 2026-11-21: his copy of Sproul's Everyone's a Theologian (Reformation Trust's e-book as a
    # PDF): eight parts, sixty chapters with their headings, and the creeds; the subject and Scripture
    # indexes and the reading notes after them (each chapter's "for more, see") left out.
    ('sproul-everyones-a-theologian', 'sproul-everyones-a-theologian.pdf',
     'Everyone’s a Theologian: An Introduction to Systematic Theology', 'R. C. Sproul', '2014', 'Theology',
     'the author’s own copy of the Reformation Trust e-book (© 2014 R.C. Sproul, not freely licensed): for his own study, '
     'never shared',
     {'start': r'Part One', 'number': r'Chapter \d+', 'headings': r'Part [A-Z][a-z]+|Appendix', 'stop': r'SUBJECT INDEX',
      'drop': r'(?=.*\b[B-HJ-Z]\b)(?:[A-Z]{1,7} )+[A-Z]{1,7}', 'subheads': r"[A-Z][A-Z’'‘,:;.\-—?! ]+", 'pages': True,
      'caps': lambda text: title_case(text)}),
    # Added 2026-11-21: his e-book of Keller's The Reason for God (2018 edition with new preface),
    # read through pdftohtml -xml for its parts, subheadings, italics and 290 per-chapter endnotes.
    ('keller-reason-for-god', 'keller-reason-for-god.pdf',
     'The Reason for God: Belief in an Age of Skepticism', 'Timothy Keller', '2008 (new preface 2018)', 'Theology',
     'the author’s own copy of the Penguin e-book (© 2008, 2018 Timothy Keller, not freely licensed): for his own study, '
     'never shared',
     {'ebook_xml': True, 'start': r'PREFACE', 'nth': 2,
      'number': r'PART [12]|ONE|TWO|THREE|FOUR|FIVE|SIX|SEVEN|EIGHT|NINE|TEN|ELEVEN|TWELVE|THIRTEEN|FOURTEEN|EPILOGUE',
      'headings': r'PREFACE|INTRODUCTION|INTERMISSION|ACKNOWLEDGMENTS',
      'notes': r'NOTES', 'notes_groups': r'Preface|Introduction|Intermission|Epilogue|[A-Z]+—.+', 'stop': r'INDEX',
      'drop': r'•\s*•\s*•|For a complete list of this author.*|www\.penguin\.com/\S+',
      'caps': lambda text: title_case(text)}),
    # Added 2026-11-21: his e-book of Keller's Hidden Christmas (Penguin, as a PDF): the
    # introduction, eight chapters with their headings, the acknowledgments, and 39 endnotes
    # numbered from 1 in each chapter, put where they're cited.
    ('keller-hidden-christmas', 'keller-hidden-christmas.pdf', 'Hidden Christmas: The Surprising Truth Behind the Birth of Christ',
     'Timothy Keller', '2016', 'Christ and the Gospels',
     'the author’s own copy of the Penguin e-book (© 2016 Timothy Keller, not freely licensed): for his own study, never shared',
     {'start': r'INTRODUCTION', 'start_nth': 2, 'start_title': 'Introduction', 'number': r'CHAPTER \d+',
      'headings': r'ACKNOWLEDGMENTS', 'notes': r'NOTES', 'chapter_notes': r'INTRODUCTION|CHAPTER \d+—.+',
      'subheads': r"[A-Z][A-Z’'‘,:;.\-—?! ]+", 'subhead_lines': True, 'dropcaps': True, 'pages': True, 'caps': lambda text: title_case(text)}),
    # Added 2026-11-27: Beale and Carson's Commentary on the New Testament Use of the Old Testament, his
    # copy (a calibre print of the e-book), read by its fonts with every reference resolved against its
    # own Index of Scripture (server/nt_use_of_ot.py); also a commentary in the library.
    (nt_use_of_ot.BOOK_ID, nt_use_of_ot.FILE, nt_use_of_ot.TITLE, nt_use_of_ot.AUTHOR, nt_use_of_ot.WRITTEN, 'Theology',
     nt_use_of_ot.LICENCE, {'reader': 'nt-use-of-ot'}),
    # Added 2026-11-29: Piper's two books of Advent readings (Desiring God's free PDFs, all rights
    # reserved), read by their fonts (server/piper_advent.py); also daily devotionals on Today.
    *[(bid, file, title, piper_advent.AUTHOR, written, piper_advent.GROUP, piper_advent.licence(written),
       {'reader': 'piper-advent'}) for bid, _, file, title, _, written, _ in piper_advent.WORKS],
]
# Books added with scripts/add_book.py (2026-11-21, "make it 100x faster to upload new books"): his
# own copies and other files he hands over, listed in local-books.json in the downloads (never in Git,
# so a book needs no landing) and read like the ones above; an id already here is left out.
from server import localbooks  # noqa: E402
LOCAL_IDS = set()
for _entry in localbooks.entries():
    if _entry[0] not in {b[0] for b in PERSONAL_BOOKS} | {b[0] for b in BOOKS}:
        PERSONAL_BOOKS.append(_entry)
        LOCAL_IDS.add(_entry[0])
BOOKS += [(bid, f'Personal/{file}', title, author, written, group, licence) for bid, file, title, author, written, group, licence, _ in PERSONAL_BOOKS]
# Added 2026-11-11: public-domain PDFs from the KEE Ministry Library (kee-ministry-library.netlify.app,
# "most works here are in the public domain"; a work under copyright shows its notice on its page,
# and these show none), under KEE/ in the downloads. (id, file, title, author, written, group, licence, how it's read)
KEE = 'https://kee-ministry-library.netlify.app/files/'
KEE_BOOKS = [
    ('elliott-expectation-corner', 'expectation-corner.pdf', 'Expectation Corner; or, Adam Slowman', 'E. S. Elliott',
     'n.d. (19th century)', 'The Christian life',
     'Public domain in the USA and Canada (Emily Steele Elliott died in 1897); the KEE Ministry Library’s PDF '
     '(kee-ministry-library.netlify.app)',
     {'start': r'Slowman: "Is Your Door Open\?"', 'start_title': 'Is Your Door Open?',
      'headings': r'A Chronicle of the Redeemed Land', 'pages': True, 'folio': r'\d{1,3}', 'breaks': r'>'}),
]
BOOKS += [(bid, f'KEE/{file}', title, author, written, group, licence) for bid, file, title, author, written, group, licence, _ in KEE_BOOKS]
PDF_BOOKS = {Path(file).stem: spec for _, file, *_, spec in PERSONAL_BOOKS + KEE_BOOKS}
# How each is read (htmlbooks.read_html_book): where the book starts and stops, which headings are
# its sections, its footnotes' links, what's left out (the contents, a half-title, the index,
# the plates, which are pictures).
HTML_BOOKS = {
    'pg38162': {'start': r'^preface$', 'stop': r'^footnotes$', 'levels': {2: 0}, 'notes': r'ft_\d+', 'skip': r'^practical religion$'},
    'pg26522': {'start': r'^introduction$', 'levels': {2: 0, 3: 0}, 'skip': r'^(?:table of contents|george müller of bristol)$',
                'drop': r'^where is the lord god of elijah\?$'},
    'pg25141': {'start': r'^introduction$', 'levels': {2: 0}, 'notes': r'Footnote_\d+_\d+', 'numbered': True},
    'pg33520': {'start': r'^wondrous love$', 'nth': 2, 'start_title': 'Wondrous Love (a hymn)', 'levels': {1: 0}, 'verse': r'p\d+s?',
                'drop': r'^(?:wondrous love|addresses by d\. l\. moody)$'},
    'pg17150': {'start': r'^introduction$', 'stop': r'^index$', 'levels': {2: 0}},
    'pg9914': {'start': r'^discovery of the tablets', 'stop': r'^footnotes', 'levels': {2: 0, 3: 1}, 'notes': r'fn\d+'},
    'pg75038': {'start': r'^the gospel$', 'levels': {2: 0}, 'skip': r'^(?:contents|choice sayings)$'},
    'pg11000': {'start': r'^prefatory note$', 'stop': r'^plates$', 'levels': {2: 0, 3: 1, 4: 2}, 'notes': r'd0e\d+'},
    # Mere Christianity: its four books, each with its chapters.
    '20150620': {'start': r'^preface$', 'stop': r'^footnotes$', 'notes': r'fn_\d+',
                 'depth': lambda title: 1 if re.match(r'\d+\.', title) else 0},
}
FADED_PAGE = 'https://www.fadedpage.com/'
BOOKS.append(('mere-christianity', 'FadedPage/20150620.html', 'Mere Christianity', 'C. S. Lewis', '1952', 'Theology',
              'Public domain in Canada (Lewis died in 1963), not in the USA; Faded Page’s e-text #20150620 (fadedpage.com), made by '
              'Marcia Brooks, Mark Akrigg, Stephen Hutcheson and Distributed Proofreaders Canada'))
# Lane content-puritans (2026-11-21; the author: "download ALL the suggested things"): the classic
# books the research found only at Monergism, whose terms bar its editions from "apps" and any
# "database, retrieval system … or application", so nothing of Monergism's is used. These come from
# Project Gutenberg instead (its PGLAF mirror while www.gutenberg.org was down) and are read by
# server/classic_books.py. Each e-text's header: "This eBook is for the use of anyone anywhere in
# the United States and most other parts of the world at no cost and with almost no restrictions
# whatsoever." (id, Gutenberg's numbers, title, author, written, group, the e-texts' makers)
PURITAN_MIRROR = 'https://gutenberg.pglaf.org/cache/epub/'
PURITAN_GUTENBERG = [
    ('existence-and-attributes-of-god', (53527,), 'The Existence and Attributes of God', 'Stephen Charnock',
     '1682 (Symington’s edition, 1853)', 'Theology', 'Richard Hulse, Colin Bell, Jonathan Cone and the Online Distributed Proofreading Team'),
    ('origin-of-pauls-religion', (43503,), 'The Origin of Paul’s Religion', 'J. Gresham Machen', '1921', 'Christ and the Gospels',
     'Heather Clark, Julia Neufeld and the Online Distributed Proofreading Team'),
    ('heavenly-footman', (13750,), 'The Heavenly Footman', 'John Bunyan', '1698', 'The Christian life', 'the PG Online Distributed Proofreading Team'),
    ('bunyan-works-1', (6046,), 'The Works of John Bunyan, Volume 1: Experimental, Doctrinal and Practical', 'John Bunyan',
     '1650s–1688 (Offor’s edition, 1853)', 'The Christian life', 'Charles Aldarondo and David Widger'),
    ('whitefield-works', (68976, 71140, 73012, 73267, 77034, 77041), 'The Works of George Whitefield', 'George Whitefield',
     '1734–1770 (Gillies’s edition, 1771–1772)', 'The Christian life', 'Brian Wilson, Richard Hulse, Heather Clark, BookBuff and the Online Distributed Proofreading Team'),
    ('history-of-the-reformation', (40858, 41470, 41253, 40971, 41484), 'History of the Reformation in the Sixteenth Century',
     'J. H. Merle d’Aubigné', '1835–1853 (Beveridge’s translation of volumes 1–2, H. White’s of 3–5)', 'History and the fathers',
     'Colin Bell, Delphine Lettau, Julia Neufeld and the Online Distributed Proofreading Team'),
]
BOOKS += [(bid, tuple(f'Gutenberg/pg{n}.html' for n in numbers), title, author, written, group,
           ('Public domain in Canada (Machen died in 1937) and in the USA (published 1921)' if bid == 'origin-of-pauls-religion'
            else 'Public domain in the USA and Canada') +
           f'; Project Gutenberg’s e-text{"s" if len(numbers) > 1 else ""} #{", #".join(map(str, numbers))} (gutenberg.org), made by {makers}')
          for bid, numbers, title, author, written, group, makers in PURITAN_GUTENBERG]
# Wesley's Journal from CCEL (read by server/classic_books.py, not with CCEL's other classics):
# Parker's abridgment (1903) as the Moody Press reprinted it in 1951, from CCEL's OCR text, which
# CCEL marks "Public Domain" and says "needs a good proofreading".
BOOKS.append(('wesley-journal', ('CCEL/books/wesley-journal',), 'The Journal of John Wesley (abridged)', 'John Wesley',
              '1735–1790 (Percy Livingstone Parker’s abridgment, 1903)', 'History and the fathers',
              'Public domain (Parker’s abridgment, 1903, with Hughes’s introduction and Birrell’s appreciation); CCEL’s OCR '
              'edition, marked “Public Domain” by CCEL, free for personal, educational and non-profit use; the 1951 reprint’s '
              'Biographical Sketch left out'))
# And from archive.org's OCR of public-domain scans (read by server/classic_books.py), each item's
# metadata saying "possible-copyright-status": "NOT_IN_COPYRIGHT" unless the licence says otherwise.
# (id, archive.org identifiers, title, author, written, group, the edition scanned)
ARCHIVE = 'https://archive.org/download/'
PURITAN_SCANS = [
    ('brooks-works-1-2', ('completeworksoft01broouoft', 'completeworksoft02broouoft'), 'The Works of Thomas Brooks, Volumes 1–2',
     'Thomas Brooks', '1652–1662 (Grosart’s edition, 1866)', 'The Christian life', 'Grosart’s edition (Edinburgh: Nichol, 1866)'),
    ('human-nature-in-its-fourfold-state', ('humannatureinits00bostuoft',), 'Human Nature in Its Fourfold State', 'Thomas Boston', '1720',
     'Theology', 'the Presbyterian Board of Publication’s edition (Philadelphia, undated)'),
    ('mystery-of-providence', ('divineconductorm00flavuoft',), 'The Mystery of Providence', 'John Flavel', '1678', 'The Christian life',
     'the Presbyterian Board of Publication’s edition, as Divine Conduct (Philadelphia, undated)'),
    ('gospel-mystery-of-sanctification', ('gospelmysteryofs02mars',), 'The Gospel Mystery of Sanctification', 'Walter Marshall', '1692',
     'The Christian life', 'Carter’s edition (New York, 1859)'),
    ('alarm-to-the-unconverted', ('alarmtounconvert00alle',), 'An Alarm to the Unconverted', 'Joseph Alleine', '1671', 'The Christian life',
     'Chalmers and Collins’s edition with Andrew Thomson’s introductory essay (Glasgow, 1824)'),
    ('old-paths', ('oldpathsbeingpla00ryle',), 'Old Paths', 'J. C. Ryle', '1877', 'The Christian life', 'Hunt’s edition (London, 1878)'),
    ('christian-leaders', ('christianleaders00ryleuoft',), 'The Christian Leaders of the Last Century', 'J. C. Ryle', '1868',
     'History and the fathers', 'Thynne’s fourth edition (London)'),
    ('light-from-old-times', ('lightfromoldtime00ryleuoft',), 'Light from Old Times', 'J. C. Ryle', '1890', 'History and the fathers',
     'Thynne’s edition (London, 1902)'),
    ('christian-race', ('thechristianrace00ryleuoft',), 'The Christian Race and Other Sermons', 'J. C. Ryle', '1900', 'The Christian life',
     'Hodder and Stoughton’s edition (London, 1900)'),
    ('lectures-to-my-students', ('lecturestomystu00spuruoft', 'secondseriesofle00spuruoft', 'thirdseriesoflec00spuruoft'),
     'Lectures to My Students', 'C. H. Spurgeon', '1875–1894', 'The Christian life',
     'the first series (Passmore and Alabaster, 1875), the second (1906) and the third, The Art of Illustration (1905)'),
    ('soul-winner', ('soulwinnerorhowt00spur',), 'The Soul-Winner', 'C. H. Spurgeon', '1895', 'The Christian life',
     'Revell’s edition (New York, 1895)'),
    ('john-ploughmans-talk', ('johnploughmanst00spurgoog',), 'John Ploughman’s Talk', 'C. H. Spurgeon', '1869', 'The Christian life',
     'Altemus’s edition (Philadelphia, 1896), Google’s scan'),
    ('personal-declension-and-revival', ('personaldeclensi00wins',), 'Personal Declension and Revival of Religion in the Soul',
     'Octavius Winslow', '1841', 'The Christian life', 'Shaw’s edition (London, 1845)'),
    ('charity-and-its-fruits', ('charityitsfruits00edwa',), 'Charity and Its Fruits', 'Jonathan Edwards', '1738 (first printed 1851)',
     'The Christian life', 'Tryon Edwards’s edition (London: Nisbet, 1852)'),
    ('communicants-companion', ('communicantscom00henr',), 'The Communicant’s Companion', 'Matthew Henry', '1704', 'The Christian life',
     'the Presbyterian Board of Publication’s edition with John Brown’s introductory essay (Philadelphia, 1843)'),
    ('daily-communion-with-god', ('dailycommunionwi00henruoft',), 'Directions for Daily Communion with God, and Other Tracts', 'Matthew Henry',
     '1712', 'The Christian life', 'Nelson’s edition (London, 1847)'),
    ('plan-of-salvation', ('planofsalvation00warf',), 'The Plan of Salvation', 'B. B. Warfield', '1915', 'Theology',
     'the Presbyterian Board of Publication’s edition (Philadelphia, 1915)'),
    ('counterfeit-miracles', ('counterfeitmirac00warf',), 'Counterfeit Miracles', 'B. B. Warfield', '1918', 'Theology',
     'Scribner’s edition (New York, 1918)'),
    ('faith-and-life', ('faithandlife00warfuoft',), 'Faith and Life', 'B. B. Warfield', '1916', 'The Christian life',
     'Longmans, Green’s edition (New York, 1916)'),
    ('revelation-and-inspiration', ('revelationinspir00warf',), 'Revelation and Inspiration', 'B. B. Warfield', '1927 (essays of 1888–1915)',
     'Theology', 'Oxford University Press’s edition (New York, 1927)'),
    ('what-is-faith', ('whatisfaith0000mach',), 'What Is Faith?', 'J. Gresham Machen', '1925', 'Theology',
     'Hodder and Stoughton’s edition (London, 1925)'),
    ('virgin-birth-of-christ', ('virginbirthofchr00mach_0',), 'The Virgin Birth of Christ', 'J. Gresham Machen', '1930',
     'Christ and the Gospels', 'Harper & Brothers’ first edition (New York, 1930)'),
    ('bonar-family-sermons', ('familysermons00bona',), 'Family Sermons', 'Horatius Bonar', '1863', 'The Christian life',
     'Carter’s edition (New York, 1863)'),
    ('goodwin-works-3-5', ('goodwinsworks03gooduoft', 'theworksofthomas05gooduoft'), 'The Works of Thomas Goodwin, Volumes 3 and 5',
     'Thomas Goodwin', '1630s–1680 (Nichol’s edition, 1861–1863)', 'Theology', 'Nichol’s edition (Edinburgh, 1861–1863)'),
    ('mcheyne-remains', ('memoirsandremai00bonagoog',), 'The Remains of Robert Murray M’Cheyne (Letters, Sermons and Other Pieces)',
     'Robert Murray M’Cheyne', '1835–1843 (Bonar’s Memoir and Remains, 1894 edition)', 'The Christian life',
     'Bonar’s Memoir and Remains (Edinburgh: Oliphant, 1894), Google’s scan; the Memoir left out'),
    # Lane content-free-classics (2026-12-07).
    ('fairbairn-typology', ('thetypologyofscr01fairuoft', 'typologyscriptur02fairuoft'), 'The Typology of Scripture', 'Patrick Fairbairn',
     '1845–1847 (the fourth edition, 1864)', 'Theology', 'Clark’s fourth edition (Edinburgh, 1864), two volumes'),
    ('girdlestone-synonyms', ('synonymsofoldtes00gird',), 'Synonyms of the Old Testament: Their Bearing on Christian Faith and Practice',
     'Robert Baker Girdlestone', '1871', BACKGROUND, 'Longmans, Green’s first edition (London, 1871)'),
    ('hengstenberg-christology-3-4', ('christologyofold03heng', 'christologyofold04heng'),
     'Christology of the Old Testament, Volumes 3–4 (Ezekiel, Daniel, Haggai, Zechariah and Malachi; the dissertations)',
     'E. W. Hengstenberg', '1856–1857 (the second edition)', 'Christ and the Gospels',
     'Clark’s Foreign Theological Library edition, James Martin’s translation (Edinburgh; archive.org dates both volumes 1861)'),
]
# Cremer's Biblico-Theological Lexicon (biblicotheologic00cremuoft; classic_books.SCANS keeps its reader) is left out: the
# review of 2026-12-07 found 80% of its index's Greek words with a section of their own and about 24 entries under another
# word's title, so a word looked up could land on the wrong article.
SCAN_RIGHTS = {  # an item whose metadata says something else than NOT_IN_COPYRIGHT
    'gospel-mystery-of-sanctification': 'Public domain (1859; archive.org: “The Library of Congress is unaware of any copyright '
                                        'restrictions for this item.”)',
    'old-paths': 'Public domain (1878; Ryle died in 1900)',
    'revelation-and-inspiration': 'Public domain in the USA (published 1927) and Canada (Warfield died in 1921; the prefatory '
                                  'note’s and sketch’s Ethelbert Warfield in 1936)',
    'what-is-faith': 'Public domain in the USA (published 1925) and Canada (Machen died in 1937)',
    'virgin-birth-of-christ': 'Public domain in the USA (published 1930, so since 2026) and Canada (Machen died in 1937)',
    'soul-winner': 'Public domain (1895; archive.org: “NOT_IN_COPYRIGHT”)',
    'john-ploughmans-talk': 'Public domain (1896; archive.org: “NOT_IN_COPYRIGHT”); Google asks that its scans be used non-commercially',
}
BOOKS += [(bid, tuple(f'Archive/{i}_djvu.txt' for i in ids), title, author, written, group,
           SCAN_RIGHTS.get(bid, 'Public domain (archive.org: “NOT_IN_COPYRIGHT”)') + f'; archive.org’s OCR of {edition} '
           f'({", ".join(ids)}), uncorrected: misread words and stray marks remain')
          for bid, ids, title, author, written, group, edition in PURITAN_SCANS]
PURITAN_DOWNLOADS = {**{f'Gutenberg/pg{n}.html': f'{PURITAN_MIRROR}{n}/pg{n}-images.html' for _, numbers, *_ in PURITAN_GUTENBERG for n in numbers},
                     'CCEL/books/wesley-journal.xml.gz': f'{CCEL}wesley/journal.xml',
                     **{f'Archive/{i}_djvu.txt': f'{ARCHIVE}{i}/{i}_djvu.txt' for _, ids, *_ in PURITAN_SCANS for i in ids}}
# ---- lane content-modern (2026-11-21): modern works given away with a stated permission.
# TGC's Concise Theology essays (server/tgcessays.py), one book, CC BY-SA 4.0.
TGC_ESSAYS = ('tgc-concise-theology', tgcessays.PATHS, 'Concise Theology: Essays', 'The Gospel Coalition (various authors)',
              '2017–2026', 'Theology',
              'The Gospel Coalition’s Concise Theology essays (thegospelcoalition.org/essays), each by its author named at its '
              'head; licensed CC BY-SA 4.0 (creativecommons.org/licenses/by-sa/4.0), as each essay says at its end. Changed: '
              'gathered into one book under the essays’ index headings, the pages’ layout and pictures left out')
BOOKS.append(TGC_ESSAYS)
# Vern and Diane Poythress's free e-books (frame-poythress.org/ebooks): "You are free to download and
# to print the electronic files on this page for your own personal use. But the authors retain the
# copyright, and the publisher retains publication rights." For the author's own study, like his own
# copies (AGENTS.md): never in Git, tests or exports. Left out: the books the site shows as web pages
# whose own page says "No part of this book may be reproduced, stored in a retrieval system…" (The
# Returning King, God-Centered Biblical Interpretation, Symphonic Theology).
FP = 'https://frame-poythress.org/'
POYTHRESS_LICENCE = ('© {year} {author}; from frame-poythress.org, which says “You are free to download and to print the '
                     'electronic files on this page for your own personal use. But the authors retain the copyright, and the '
                     'publisher retains publication rights.” For the author’s own study, never shared')
# The books the site gives as web pages, without such a notice: (id, pages under Poythress/pages, title,
# written, its web pages, how each is read: htmlbooks.read_html_book's spec).
POYTHRESS_STOP = r'^(?:share this|like this|related|trackbacks|comments|footer cta|subscribe to blog)'  # the site's own parts after the book
POYTHRESS_HTML = [
    ('poythress-shadow-of-christ', ('the-shadow-of-christ-in-the-law-of-moses', 'the-shadow-of-christ-in-the-law-of-moses-part-2'),
     'The Shadow of Christ in the Law of Moses', '1991',
     ('ebooks/the-shadow-of-christ-in-the-law-of-moses/', 'ebooks/the-shadow-of-christ-in-the-law-of-moses-part-2/'),
     ({'start': r'^preface$', 'levels': {2: 0, 3: 1}, 'skip': r'^table of contents$', 'stop': POYTHRESS_STOP},
      {'start': r'^10 the principle of penal substitution', 'levels': {2: 0, 3: 1}, 'stop': POYTHRESS_STOP})),
    ('poythress-understanding-dispensationalists', ('understanding-dispensationalists',), 'Understanding Dispensationalists',
     '1987', ('ebooks/understanding-dispensationalists/',),
     {'start': r'^acknowledgements$', 'levels': {2: 0, 3: 1}, 'skip': r'^table of contents$', 'stop': POYTHRESS_STOP}),
    ('poythress-science-and-hermeneutics', ('science-and-hermeneutics',), 'Science and Hermeneutics', '1988',
     ('ebooks/science-and-hermeneutics/',),
     {'start': r'^chapter 1$', 'levels': {2: 0, 3: 0, 5: 1}, 'skip': r'^table of contents$', 'stop': POYTHRESS_STOP}),
]
BOOKS += [(bid, tuple(f'Poythress/pages/{page}.html' for page in pages), title, 'Vern S. Poythress', written, 'Theology',
           POYTHRESS_LICENCE.format(year=written, author='Vern S. Poythress'))
          for bid, pages, title, written, _, _ in POYTHRESS_HTML]
POYTHRESS_SPECS = {page: spec[i] if isinstance(spec, tuple) else spec
                   for _, pages, *_, spec in POYTHRESS_HTML for i, page in enumerate(pages)}
# Third Millennium's seminary courses (server/thirdmill.py): a book a course, its lessons' manuscripts.
BOOKS += thirdmill.books()
# Added 2026-11-21 (lane content-lives; the author: "download ALL the suggested things"): missionary
# lives, Brethren pioneers and their history, Rutherford's letters, books on prayer and family
# worship, and Hurlbut's atlas. Gutenberg's www host answered 503 that day, so the files came from
# its mirror (gutenberg.pglaf.org/cache/epub/<n>/pg<n>-images.html, the same files); DOWNLOADS
# keeps the www form the others use. Each Gutenberg file's own header reads "This eBook is for the
# use of anyone anywhere in the United States and most other parts of the world at no cost and
# with almost no restrictions whatsoever", and each author died before 1972.
# (id, Gutenberg's number, title, author, written, group, the e-text's makers)
LIVES_GUTENBERG = [
    ('hudson-taylor-retrospect', 26744, 'A Retrospect', 'J. Hudson Taylor', '1894 (the edition of 1902)', 'The Christian life',
     'Free Elf, Emmy and the Online Distributed Proofreading Team'),
    ('union-and-communion', 26172, 'Union and Communion; or, Thoughts on the Song of Solomon', 'J. Hudson Taylor', '1893',
     'The Christian life', 'Free Elf, Emmy and the Online Distributed Proofreading Team'),
    ('life-of-william-carey', 2056, 'The Life of William Carey, Shoemaker and Missionary', 'George Smith', '1885',
     'The Christian life', 'John Bechard (HTML by Al Haines)'),
    ('personal-life-of-david-livingstone', 13262, 'The Personal Life of David Livingstone', 'William Garden Blaikie', '1880',
     'The Christian life', 'Juliet Sutherland, Charlie Kirschner and the Online Distributed Proofreading Team'),
    ('mary-slessor-of-calabar', 8906, 'Mary Slessor of Calabar: Pioneer Missionary', 'W. P. Livingstone', '1915',
     'The Christian life', 'Distributed Proofreaders'),
    ('henry-martyn-saint-and-scholar', 35873, 'Henry Martyn, Saint and Scholar: First Modern Missionary to the Mohammedans',
     'George Smith', '1892', 'The Christian life', 'the Bookworm, Rose Mawhorter and the Online Distributed Proofreading Team'),
    ('biography-of-mcheyne', 15251, 'The Biography of Robert Murray M‘Cheyne', 'Andrew A. Bonar', '1844',
     'The Christian life', 'Juliet Sutherland, Keren Vergon and the PG Online Distributed Proofreading Team'),
    ('letters-of-samuel-rutherford', 42557, 'Letters of Samuel Rutherford', 'Samuel Rutherford',
     '1627–1661 (Andrew A. Bonar’s edition, 1891)', 'The Christian life', 'Colin Bell, Julia Neufeld and the Online Distributed Proofreading Team'),
    ('hurlbut-bible-atlas', 41140, 'Bible Atlas: A Manual of Biblical Geography and History', 'Jesse Lyman Hurlbut',
     '1884 (revised 1910)', BACKGROUND, 'Emmy, Kevin Handy, John Hagerson and the Online Distributed Proofreading Team'),
    ('murray-humility', 57121, 'Humility: The Beauty of Holiness', 'Andrew Murray', '1895', 'The Christian life', 'Free Elf'),
    ('murray-ministry-of-intercession', 29296, 'The Ministry of Intercession: A Plea for More Prayer', 'Andrew Murray', '1897',
     'The Christian life', 'Heiko Evermann, Nigel Blower and the Online Distributed Proofreading Team'),
    ('groves-christian-devotedness', 24293, 'Christian Devotedness', 'Anthony Norris Groves', '1825', BRETHREN, 'David Haslam'),
]
BOOKS += [(bid, f'Gutenberg/pg{n}.html', title, author, written, group,
           f'Public domain in the USA and Canada; Project Gutenberg’s e-text #{n} (gutenberg.org), made by {makers}')
          for bid, n, title, author, written, group, makers in LIVES_GUTENBERG]
# How each is read (htmlbooks.read_html_book).
PATON = {'levels': {2: 0, 3: 1}, 'skip': r'^(?:contents|list of illustrations)\.?$', 'notes': r'f\d+'}
HTML_BOOKS.update({
    'pg26744': {'start': r'^chapter i$', 'stop': r'^stations of the china inland mission$', 'levels': {2: 0, 3: 0},
                'notes': r'Footnote_\d+_\d+'},
    'pg26172': {'start': r'^foreword$', 'levels': {2: 0, 3: 0}, 'notes': r'Footnote_\d+_\d+', 'skip': r'^contents$'},
    'pg2056': {'start': r'^preface$', 'stop': r'^footnotes$', 'levels': {3: 0}, 'omit': [(r'^contents$', r'^life of william carey')],
               'drop': r'^life of william carey, d\.d\.$'},
    'pg13262': {'start': r'^preface\.$', 'levels': {2: 0, 3: 0}, 'notes': r'Footnote_\d+',
                'omit': [(r'^contents\.$', r'^dayid livingstone\.$')], 'drop': r'^dayid livingstone\.$'},
    'pg8906': {'start': r'^prefatory note$', 'omit': [(r'^contents$', r'^illustrations$'), (r'^illustrations$', r'^first phase$')],
               'drop': r'^the end$',
               'depth': lambda title: (0 if re.fullmatch(r'(?:first|second|third|fourth|fifth) phase|prefatory note', title, re.I)
                                       else 1 if re.match(r'[IVXL]+\. ', title) else None)},
    'pg35873': {'start': r'^preface$', 'stop': r'^index$', 'levels': {2: 0}, 'notes': r'Footnote_\d+_\d+',
                'subs': [(r'(<h2>(?:(?!</h2>).)*CHAPTER [IVXL]+)</h2>\s*<p class="subheading">(.*?)</p>', r'\1 \2</h2>')],
                'skip': r'^(?:contents|list of illustrations)$'},
    'pg15251': {'start': r"^publisher's preface$", 'stop': r"^transcriber's note", 'levels': {2: 0, 3: 0},
                'notes': r'Footnote_\d+_\d+', 'drop': r'^memoir\.$'},
    'pg42557': {'start': r'^preface\.$', 'stop': r'^index of the chief places', 'notes': r'Footnote_\d+_\d+', 'skip': r'^contents\.$',
                'depth': lambda title: None if title.startswith('(') else 1 if re.match(r'[IVXLC]+\.[\s\-—]', title) else 0},
    'pg41140': {'start': r'^introduction\.$', 'stop': r'^index to map of palestine', 'levels': {2: 0, 3: 1},
                'skip': r'^(?:general index|table of contents|list of illustrations)\.?$'},
    'pg57121': {'start': r'^preface\.$', 'levels': {3: 0, 4: 0, 5: 0},
                'subs': [(r'(<h5\b[^>]*>\s*[IVXL]+\.)\s*</h5>\s*<p\b[^>]*>([^<]{3,90})</p>', r'\1 \2</h5>')]},
    'pg29296': {'start': r'^the ministry of intercession$', 'nth': 2, 'stop': r'^transcriber', 'levels': {1: 0, 2: 0, 3: 1},
                'subs': [(r'<small class="toclink">.*?</small>', ''),
                         (r'<span class="ns">\[p</span><span class="pgmark">\w+</span><span class="ns">\]\s*</span>', ''),
                         (r'<h4>\s*<img\b[^>]*\balt="([^"]+)"[^>]*>\s*</h4>', r'<h2>\1</h2>'),
                         (r'<h3[^>]*>(?:(?!</h3>).)*PRAY WITHOUT CEASING(?:(?!</h3>).)*</h3>', '')],
                'drop': r'^(?:a plea for more prayer|helps to intercession|contents)$'},
    'pg24293': {'start': r'^preface$', 'levels': {3: 0}, 'notes': r'Footnote\d+-\d+',
                'subs': [(r'<em>\(referred to in <a[^>]*>note 1</a>\)</em>', '')]},
    'pg71542': {'start': r'^introductory note\.$', **PATON},
    'pg75800': {'start': r'^introductory note\.$', **PATON},
    'pg74994': {'start': r'^editor’s preface\.$', **PATON},
    '1000351h': {'start': r'^preface$', 'levels': {2: 0, 3: 0}, 'notes': r'Footnote_\d+_\d+', 'skip': r'^index$',
                 'omit': [(r'^list of some of the books', r'^index$')]},
})
# A book in several Gutenberg files, each a volume (read_html_book each, as HTML_BOOKS says).
# (id, Gutenberg's numbers, the volumes' titles, title, author, written, group, the e-texts' makers)
GUTENBERG_VOLUMES = [
    ('paton-autobiography', (71542, 75800, 74994), ('Volume I', 'Volume II', 'Volume III'),
     'John G. Paton, Missionary to the New Hebrides: An Autobiography', 'John G. Paton',
     '1889–1898 (edited by his brother James Paton)', 'The Christian life',
     'Richard Tonsing, Brian Wilson, Chris Miceli and the Online Distributed Proofreading Team'),
    # Lane content-free-classics (2026-12-07): volumes 3 and 4 are archive.org's scans (PURITAN_SCANS).
    ('hengstenberg-christology-1-2', (30410, 30608), ('Volume I', 'Volume II'),
     'Christology of the Old Testament, Volumes 1–2 (the Pentateuch to Micah; Isaiah, Zephaniah and Jeremiah)',
     'E. W. Hengstenberg', '1854–1857 (the second edition; Theodore Meyer’s translation, Clark’s printings of 1868 and 1861)', 'Christ and the Gospels',
     'Charles Bowen'),
]
# Hengstenberg's sections are the e-text's numbered divisions (div1–div3), whatever heading size each was given; a
# passage under a heading ("(Gen. ix. 18-27.)") goes into its title, and the other headings stay in the text.
HENGSTENBERG_HTML = {'levels': {1: 0, 2: 1, 3: 2, 4: 3}, 'notes': r'ftn_\d+[a-z]?',
                     'drop': r'^(?:the|\[blank page\]|works published by t\. & t\. clark, edinburgh\.)$',
                     'subs': [(r'</a>\s*</h([1-6])>\s*<h[1-6]>\s*(\([^<]{3,40}\))\s*</h[1-6]>', r' \2</a></h\1>'),
                              (r'<h[1-6]>(\s*(?:<span[^>]*>\s*)?<a href="#div(\d)Ref_\d+"[^>]*>.*?</a>\s*(?:</span>\s*)?)</h[1-6]>', r'<h\2>\1</h\2>'),
                              (r'<h([1-4])>(?!\s*(?:<span[^>]*>\s*)?<a href="#div)(?!CHAP\. IV\. 9-14\.)(.*?)</h\1>', r'<h6>\2</h6>')]}


def hengstenberg_division(anchor, level, title):
    """A division of the contents that begins inside a paragraph (its anchor there, not on a heading):
    a heading of its level put before that paragraph."""
    return (rf'(<p\b[^>]*>)((?:(?!</p>).){{0,300}}?id="{anchor}")', rf'<h{level}> <a href="#{anchor.replace("_", "Ref_")}">{title}</a></h{level}>\1\2')


HTML_BOOKS.update({
    # The Messianic Psalms and Micah v. 2-14 begin inside paragraphs; the History of the Interpretation of Micah v. 1
    # (which the contents put beside the prophets) goes under Micah, and Micah vi.-vii. beside it.
    'pg30410': {**HENGSTENBERG_HTML, 'start': r'^translator.s preface', 'stop': r'^prospectus',
                'subs': HENGSTENBERG_HTML['subs'] + [
                    hengstenberg_division('div1_149', 1, 'MESSIANIC PSALMS.'), hengstenberg_division('div3_513', 3, 'CHAP. V. 2-14.'),
                    (r'<h2>((?:(?!</h2>).)*?href="#div2Ref_490".*?)</h2>', r'<h3>\1</h3>'),
                    (r'<h3>((?:(?!</h3>).)*?href="#div3Ref_(?:490|499|504)".*?)</h3>', r'<h4>\1</h4>')]},
    # Isaiah xxviii.-xxxiii. and xxxv. begin inside paragraphs.
    'pg30608': {**HENGSTENBERG_HTML, 'start': r'^the prophet isaiah', 'stop': r'^end of volume second',
                'subs': HENGSTENBERG_HTML['subs'] + [hengstenberg_division('div2_154', 2, 'CHAPS. XXVIII.-XXXIII.'),
                                                     hengstenberg_division('div2_158', 2, 'CHAP. XXXV.')]}})
# The OCR's steady misreadings of books' names in the scans ("Eom. 12. 19", "Mai. 3. 1"): only for the books
# named in REF_STYLES, since elsewhere "Mai" is Angelo Mai, the Fathers' editor.
OCR_NAMES = {'eom': 'Rom', 'kom': 'Rom', 'eev': 'Rev', 'kev': 'Rev', 'pev': 'Rev', 'mai': 'Mal', 'dent': 'Deut', 'dau': 'Dan'}
# How a book writes its references where it differs from the rest (a RefContext for each section, from
# insert_book): `aliases`, its own abbreviations and the OCR's names; `hebrew`, verses numbered as the
# Hebrew Bible numbers them (Hengstenberg's "Is. ix. 5" is NASB95's Isaiah 9:6); `expository`, an
# exposition whose sections each expound the passage their titles name (section_passage), where a
# "Ver. 5." lemma is in that passage, not in the last book cited. `passages` names a section's passage
# where its title doesn't ('' for none; (title, False) when the section only discusses it, so it isn't
# listed as citing it); `cues` move the chapter a section has reached, as (words opening a paragraph,
# chapter); `whole`, whole chapters in Roman numerals ("Ps. xxii.") read as well.
HENGSTENBERG_DISCUSSES = {title: ('Isa. lii. 13-liii. 12', False) for title in (
    'I. History of the Interpretation', 'II. The Arguments Against the Messianic Interpretation',
    'III. The Arguments in Favour of the Messianic Interpretation', 'IV. Examination of the Non-Messianic Interpretations')}
REF_STYLES = {
    'hengstenberg-christology-1-2': {
        'aliases': {'jud': 'Judg'}, 'hebrew': True, 'expository': True, 'whole': True,
        'passages': {'The Protevangelium': 'Gen. iii. 14-15', 'The Promise to the Patriarchs': 'Genesis',
                     'The Angel of the Lord in the Pentateuch, and the Book of Joshua': '',
                     'History of the Interpretation': ('Mic. v. 1', False), 'The Quotation in Matt. II. 6': ('Mic. v. 1', False),
                     'The Twig of Jesse': 'Isa. xi.', 'On Matthew II. 23': ('Isa. xi.', False),
                     'General Preliminary Remarks on Chapters XL.-LXVI': ('Isa. xl.-lxvi.', False),
                     'The Prophet Zephaniah': ('Zeph. i.-iii.', False), **HENGSTENBERG_DISCUSSES},
        'cues': {'Chap. I. and II': [(r'After the prophet has thus hitherto described', 2)],
                 'Chap. III.-V': [(r'The intimate relation of the first part', 4)],
                 'The Prophecy—Chap. II.-IV': [(r'It is with the third part only', 4)]}},
    'girdlestone-synonyms': {'aliases': {'ez': 'Ezek', 'jud': 'Judg', 'lu': 'Luke', **OCR_NAMES}},
    'fairbairn-typology': {'aliases': OCR_NAMES, 'whole': True},
    # Volumes 3-4 number verses both ways (Ps. xlv. 8 and Joel iv. 4 as the Hebrew; Ps. xxxix. 5 and Joel iii. 14 as the
    # English), so they are left as the English numbers them.
    'hengstenberg-christology-3-4': {'aliases': {'jud': 'Judg', **OCR_NAMES}, 'whole': True},
}
BOOKS += [(bid, tuple(f'Gutenberg/pg{n}.html' for n in numbers), title, author, written, group,
           f'Public domain in the USA and Canada; Project Gutenberg’s e-texts #{", #".join(map(str, numbers))} (gutenberg.org), '
           f'made by {makers}')
          for bid, numbers, _, title, author, written, group, makers in GUTENBERG_VOLUMES]
VOLUME_PARTS = {f'pg{numbers[0]}': (numbers, parts) for _, numbers, parts, *_ in GUTENBERG_VOLUMES}
# Broadbent's Pilgrim Church from Project Gutenberg Australia, whose page says its e-books "are
# created from printed editions which are in the public domain in Australia, unless a copyright
# notice is included" (none is) and may be re-used "under the terms of the Project Gutenberg
# Australia License". First published in 1931, so not public domain in the USA until 2027.
PGA = 'https://gutenberg.net.au/ebooks10/'
BOOKS.append(('pilgrim-church', 'GutenbergAustralia/1000351h.html', 'The Pilgrim Church', 'E. H. Broadbent', '1931', BRETHREN,
              'Public domain in Canada (Broadbent died in 1945), not in the USA until 2027; Project Gutenberg Australia’s e-text '
              '#1000351h (gutenberg.net.au)'))
# Bullinger's Figures of Speech (2026-11-28): every section as his Analytical Table of Contents names
# it, found in turn (htmlbooks.read_ocr_text's `outline`): the Divisions, their parts and groups, each
# figure ("Zeugma; or, Unequal Yoke"; its heading found by its name in capitals), and the largest
# figures' parts (Ellipsis, Heterosis, Metonymy, Synecdoche). The titles are typed as the book prints
# them, its ligatures too (Homœopropheron, Aphæresis); the text stays as the OCR reads it. Where the
# body and the contents differ, the body's heading wins (Apostrophe under "As to Subject-Matter",
# "Topographia", "Antimereia"); a group the page doesn't print opens with its first figure (None).
BULLINGER_OUTLINE = [
    (0, 'Introduction', r'^INTRODUCTION\.$'), (1, 'The Use of the Work', r'^TH\S\s+[IU]S\S\s+O\S{1,2}\s+TH\S{1,3}\s+WORK\.?$'),
    (0, 'Note on Figures in General', r'^NOTE$'),
    (0, 'First Division: Figures Involving Omission', r'^FIRST\s+DIVISION\.?$'),
    (1, 'I. Affecting Words', r'^I\.\s+AFFECT\S{2,5}\s+WORDS\.?$'),
    (2, 'Ellipsis; or, Omission'),
    (3, 'A. Absolute Ellipsis', r'^A\.\s+Absolute\s+Ellipsis\s*:'),
    (4, 'I. The Omission of Nouns and Pronouns', r'^I\.\s+The\s+Omission\s+of\s+Nouns'),
    (4, 'II. The Omission of Verbs and Participles', r'^II\.\s+The\s+Omission\s+of\s+Verbs'),
    (4, 'III. When Certain Connected Words Are Omitted in the Same Member of a Passage', r'^III\.\s+When\s+Certain\s+Connected'),
    (4, 'IV. When a Whole Clause Is Omitted in a Connected Passage', r'^IV\.\s+When\s+a\s+Whole\s+Clause'),
    (3, 'B. Relative Ellipsis', r'^B\.\s+Relative\s+Ellipsis\s*:'),
    (4, 'I. Where the Omitted Word Is Supplied from a Cognate Word Occurring in the Immediate Context',
     r'^\S{1,2}\s+Where\s+the\s+omitted\s+Word\s+is\s+supplied\s+from\s+a\s+COGNATE'),
    (4, 'II. Where the Omitted Word Is to Be Supplied from a Contrary Word', r'^II\.\s+Wh\S{2,4}\s+th\S{1,2}\s+omit'),
    (4, 'III. Where the Omitted Word Is to Be Supplied from Analogous, or Related Words',
     r'^III\.\s+Where\s+the\s+omitted\s+Word\s+is\s+to\s+be\s+supplied\s+from$'),
    (4, 'IV. Where the Omitted Word Is Contained in Another Word, the One Combining the Two Significations',
     r'^IV\.\s+Where\s+the\s+omitted\s+Word\s+is\s+contained'),
    (3, 'C. The Ellipsis of Repetition', r'^C\.\s+Th\S\s+\S?llipsis\s+o\S\s+Rep'),
    (4, 'I. Simple', r'^I\.\s+Simple\.$'), (4, 'II. Complex: Where Both Clauses Are Involved', r'^II\.\s+Co\.?MPL\S{1,3}\s*:'),
    (3, 'False Ellipsis', r'^FALSE\s+ELLIPSIS\.$'),
    (2, 'Zeugma; or, Unequal Yoke'), (2, 'Asyndeton; or, No-Ands'), (2, 'Aphæresis; or, Front-Cut'),
    (2, 'Apocope; or, End-Cut'),
    (1, 'II. Affecting the Sense', r'^II\.\s+AFFECT\S{2,5}\s+THE\s+SENSE\.?$'),
    (2, 'Aposiopesis; or, Sudden-Silence'), (2, 'Meiosis; or, A Be-littleing'), (2, 'Tapeinosis; or, Demeaning'),
    (2, 'Syllogismus; or, Omission of the Conclusion'), (2, 'Enthymema; or, Omission of Premiss'),
    (0, 'Second Division: Figures Involving Addition', r'^SECOND\s+DIVISION\.?$'),
    (1, 'I. Affecting Words', r'^I\.\s+AFFECT\S{2,5}\s+WORDS\.?$'),
    (2, '1. Repetition of Letters and Syllables', r'^1\.\s+Of\s+Letters\s+and\s+Syllables'),
    (3, '(a) Of the Same Letters', r'^\(a\)\s+Of\s+the\s+same\s+Letters'),
    (4, 'Homœopropheron; or, Alliteration'), (4, 'Homœoteleuton; or, Like Endings'), (4, 'Homœoptoton; or, Like Inflections'),
    (4, 'Paromœosis; or, Like-Sounding Inflections'),
    (3, '(b) Of Different Letters', None),
    (4, 'Acrostichion; or, Acrostic'),
    (2, '2. The Repetition of the Same Word', r'^2\.\s+Of\s+the\s+Same\s+Word'),
    (3, '(a) In the Same Sense', r'^\(a\)\s+In\s+the\s+Same\s+Sense'),
    (4, 'Epizeuxis; or, Duplication'), (4, 'Anaphora; or, Like Sentence-Beginnings'), (4, 'Epanalepsis; or, Resumption'),
    (4, 'Polysyndeton; or, Many-Ands'), (4, 'Paradiastole; or, Neithers and Nors'), (4, 'Epistrophe; or, Like Sentence-Endings'),
    (4, 'Epiphoza; or, Epistrophe in Argument'), (4, 'Epanadiplosis; or, Encircling'), (4, 'Epadiplosis; or, Double Encircling'),
    (4, 'Anadiplosis; or, Like Sentence-Endings and Beginnings'), (4, 'Climax; or, Gradation'),
    (4, 'Mesarchia; or, Beginning and Middle Repetition'), (4, 'Mesodiplosis; or, Middle Repetition'),
    (4, 'Mesoteleuton; or, Middle and End Repetition'), (4, 'Repetitio; or, Repetition'), (4, 'Polyptoton; or, Many Inflections'),
    (3, '(b) In a Different Sense', r'^\(b\)\s+Repetition\s+of\s+the\s+same\s+word'),
    (4, 'Antanaclasis; or, Word-Clashing'), (4, 'Ploce; or, Word-Folding'), (4, 'Synœceiosis; or, Cohabitation'),
    (4, 'Syllepsis; or, Combination'),
    (2, '3. The Repetition of Different Words', r'^\d\.\s+Of\s+Different\s+Words'),
    (3, '(a) In a Similar Order (but Same Sense)', r'^\(\S\)\s+In\s+a\s+similar\s+order'),
    (4, 'Symploce; or, Intertwining'),
    (3, '(b) In a Different Order (but Same Sense)', r'^\(b\)\s+In\s+a\s+different\s+order'),
    (4, 'Epanodos; or, Inversion'), (4, 'Antimetabole; or, Counterchange'),
    (3, '(c) Similar in Sound (but Different in Sense)', r'^\W{0,2}\(\S{1,2}\)\s+Similar\s+in\s+sound'),
    (4, 'Paregmenon; or, Derivation'), (4, 'Paronomasia; or, Rhyming-Words'), (4, 'Parechesis; or, Foreign Paronomasia'),
    (3, '(d) With a Different Sound (but Similar Sense)', r'^\(\S{1,2}\)\s+With\s+a\s+different\s+sound'),
    (4, 'Synonymia; or, Synonymous Words'), (4, 'Repeated Negation; or, Many Noes'),
    (2, '4. The Repetition of Sentences and Phrases', r'^4\.\s+Repetition\s+of\s+Sentences'),
    (3, 'Cycloides; or, Circular Repetition'), (3, 'Amœbæon; or, Refrain'), (3, 'Cœnotes; or, Combined Repetition'),
    (3, 'Epibole; or, Overlaid Repetition'), (3, 'Synantesis; or, Introverted Repetition'),
    (2, '5. The Repetition of Subjects', r'^5\.\s+Repetition\s+of\s+Subjects'),
    (3, 'Parallelism; or, Parallel Lines'), (3, 'Correspondence'),
    (1, 'II. Affecting the Sense (Figures of Rhetoric)', r'^\S{1,3}\s+AFFEC\S{2,5}\s+THE\s+SENSE\.?$'),
    (2, '1. Repetitio: By Way of Repetition', r'^1\.\s+REPETITIO\.?$'),
    (3, 'Prosapodosis; or, Detailing'), (3, 'Epidiegesis; or, Re-Statement'), (3, 'Epexegesis; or, Fuller Explaining'),
    (3, 'Exergasia; or, Working Out'), (3, 'Epimone; or, Lingering'), (3, 'Hermeneia; or, Interpretation'),
    (3, 'Battologia; or, Vain Repetition'),
    (2, '2. Amplificatio: By Way of Addition or Amplification', r'^2\.\s+AMPLIFICATIO\.?$'),
    (3, 'Pleonasm; or, Redundancy'), (3, 'Periphrasis; or, Circumlocution'), (3, 'Hyperbole; or, Exaggeration'),
    (3, 'Anabasis; or, Gradual Ascent'), (3, 'Catabasis; or, Gradual Descent'), (3, 'Merismos; or, Distribution'),
    (3, 'Synathrœsmos; or, Enumeration'), (3, 'Epitrochasmos; or, Summarising'), (3, 'Diexodos; or, Expansion'),
    (3, 'Epitheton; or, Epithet'), (3, 'Syntheton; or, Combination'), (3, 'Horismos; or, Definition'),
    (2, '3. Descriptio: By Way of Description', r'^3\.\s+DESCRIPTIO\.?$'),
    (3, 'Hypotyposis; or, Word-Picture'), (3, 'Prosopographia; or, Description of Persons'), (3, 'Effictio; or, Word-Portrait'),
    (3, 'Characterismos; or, Description of Character'), (3, 'Ethopœia; or, Description of Manners'),
    (3, 'Pathopœia; or, Description of Feelings'), (3, 'Mimesis; or, Description of Sayings'),
    (3, 'Pragmatographia; or, Description of Actions'), (3, 'Topographia; or, Description of Place'),
    (3, 'Chronographia; or, Description of Time'), (3, 'Peristasis; or, Description of Circumstances'),
    (3, 'Protimesis; or, Description of Order'),
    (2, '4. Conclusio: By Way of Conclusion', r'^4\.\s+CONCLUSIO\.?$'),
    (3, 'Epicrisis; or, Judgment'), (3, 'Epitasis; or, Amplification'), (3, 'Anesis; or, Abating'),
    (3, 'Epiphonema; or, Exclamation'), (3, 'Proecthesis; or, Justification'), (3, 'Epitherapeia; or, Qualification'),
    (3, 'Exemplum; or, Example'), (3, 'Symperasma; or, Concluding Summary'),
    (2, '5. Interpositio: By Way of Interposition', r'^5\.\s+INTERPOSITIO\.?$'),
    (3, 'Parenthesis'), (3, 'Epitrechon; or, Running Along'), (3, 'Cataploce; or, Sudden Exclamation'),
    (3, 'Parembole; or, Insertion'), (3, 'Interjectio; or, Interjection'), (3, 'Ejaculatio; or, Ejaculation'),
    (3, 'Hypotimesis; or, Under-Estimating'), (3, 'Anæresis; or, Detraction'),
    (2, '6. Ratiocinatio: By Way of Reasoning', r'^6\.\s+RATI\s?OC\s?IN\s?ATI\s?O\.?$'),
    (3, 'Paradiegesis; or, A Bye-Leading'), (3, 'Sustentatio; or, Suspense'), (3, 'Paraleipsis; or, A Passing By'),
    (3, 'Proslepsis; or, Assumption'), (3, 'Apophasis; or, Insinuation'), (3, 'Cataphasis; or, Affirmation'),
    (3, 'Asteismos; or, Politeness'),
    (0, 'Third Division: Figures Involving Change', r'^THIRD\s+DIVISION\.?$'),
    (1, 'I. Affecting the Meaning of Words', r'^\S{1,2}\s+AFFEC\S{2,5}\s+THE\s+MEANING\s+OF\s+WORDS\.?$'),
    (2, 'Enallage; or, Exchange'), (2, 'Antimereia; or, Exchange of Parts of Speech'), (2, 'Antiptosis; or, Exchange of Cases'),
    (2, 'Heterosis; or, Exchange of Accidence'),
    (3, 'I. Of Forms and Voices', r'^I\.\s+Of\s+Forms\s+and\s+Vo\S{2,4}\.$'), (3, 'II. Heterosis of Moods', r'^II\.\s+Heterosis\s+of\s+Moods\.$'),
    (3, 'III. Heterosis of the Tenses', r'^III\.\s+Heterosis\s+of\s+the\s+Tenses\.$'),
    (3, 'IV. Heterosis of Person and Number (Verbs)', r'^\S{1,4}\s+H\S{4,9}\s+\S{1,3}\s+P\S{4,6}\s+and\s+\S{4,8}\s+\(V\S{4,6}\)'),
    (3, 'V. Heterosis of Degree', r'^\S{1,2}\s+H\S{4,9}\s+of\s+D\S{1,2}gree\.$'),
    (3, 'VI. Heterosis of Number', r'^\S{1,4}\s+H\S{4,9}\s+O\S{1,3}\s+N\S{4,9}\.$'),
    (3, 'VII. Heterosis of Gender', r'^VII\.\s+Heterosis\s+of\s+Gender\.$'),
    (2, 'Hypallage; or, Interchange'), (2, 'Metonymy; or, Change of Noun'),
    (3, 'I. Metonymy of the Cause', r'^I\.\s+Metonymy\s+of\s+the\s+CAUSE\.$'),
    (3, 'II. Metonymy of the Effect', r'^\S{1,3}\s+Metonymy\s+\S{2,3}\s+the\s+EFFECT\.$'),
    (3, 'III. Metonymy of the Subject', r'^III\.\s+Metonymy\s+of\s+the\s+SUBJECT\.$'),
    (3, 'IV. Metonymy of the Adjunct', r'^IV\.\s+Metonymy\s+of\s+the\s+ADJUNCT\.$'),
    (2, 'Metalepsis; or, Double Metonymy'), (2, 'Synecdoche; or, Transfer'),
    (3, 'I. Synecdoche of the Genus', r'^I\.\s+Synecdoche\s+of\s+the\s+GENUS:$'),
    (3, 'II. Synecdoche of the Species', r'^II\.\s+Synecdoche\s+of\s+the\s+SPECIES\.$'),
    (3, 'III. Synecdoche of the Whole', r'^III\.\s+Synecdoche\s+of\s+the\s+WHOLE\.$'),
    (3, 'IV. Synecdoche of the Part', r'^\S{1,4}\s+S\S{6,14}\s+OF\s+TH\S\s+PART\.$'), (2, 'Hendiadys; or, Two for One'),
    (2, 'Hendiatris; or, Three for One'), (2, 'Catachresis; or, Incongruity'), (2, 'Metallage; or, A Changing Over'),
    (2, 'Antonomasia; or, Name-Change'), (2, 'Euphemismos; or, Euphemy'),
    (2, 'Ampliatio; or, Adjournment: i.e., An Old Name for a New Thing'),
    (2, 'Antiphrasis; or, Permutation: i.e., A New Name for the Old Thing'),
    (1, 'II. Affecting the Arrangement and Order of Words', r'^II\.\s+A\S{4,12}\s+THE\s+ARRA\S{3,9}\s+A\S{1,2}\s+ORDER$'),
    (2, '1. Separate Words', r'^1\.\s+Separate\s+Words'),
    (3, 'Hyperbaton; or, Transposition'), (3, 'Anastrophe; or, Arraignment'), (3, 'Syllepsis; or, Change in Concord'),
    (3, 'Tmesis; or, Mid-Cut'),
    (2, '2. Sentences and Phrases', r'^2\.\s+Sentences\s+and\s+Phrases'),
    (3, 'Hysteron-Proteron; or, Last-First'), (3, 'Hysterologia; or, The First, Last'),
    (3, 'Hysteresis; or, Subsequent Narration'), (3, 'Simultaneum; or, Insertion'), (3, 'Antithesis; or, Contrast'),
    (3, 'Enantiosis; or, Contraries'), (3, 'Anacoluthon; or, Non-Sequence'),
    (1, 'III. Affecting the Application of Words', r'^III\.\s+AFFECTING\s+THE\s+APPLICATION\s+OF$'),
    (2, '1. As to Sense', r'^1\.\s+As\s+TO\s+Sense'),
    (3, 'Simile; or, Resemblance'), (3, 'Syncrisis; or, Repeated Simile'), (3, 'Metaphor; or, Representation'),
    (3, 'Hypocatastasis; or, Implication'), (3, 'Allegory; or, Continued Metaphor and Hypocatastasis'),
    (3, 'Parabola; or, Parable: i.e., Continued Simile'), (3, 'Apologue; or, Fable'), (3, 'Parœmia; or, Proverb'),
    (3, 'Type'), (3, 'Symbol'), (3, 'Ænigma; or, Dark Saying'), (3, 'Polyonymia; or, Many Names'), (3, 'Gnome; or, Quotation'),
    (3, 'Amphibologia; or, Double Meaning'), (3, 'Eironeia; or, Irony'), (3, 'Oxymoron; or, Wise-Folly'), (3, 'Idioma; or, Idiom'),
    (2, '2. As to Persons', r'^2\.\s+As\s+TO\s+Persons'),
    (3, 'Prosopopœia; or, Personification'), (3, 'Antiprosopopœia; or, Anti-Personification'),
    (3, 'Anthropopatheia; or, Condescension'), (3, 'Antimetathesis; or, Dialogue'), (3, 'Association; or, Inclusion'),
    (2, '3. As to Subject-Matter', r'^3\.\s+As\s+TO\s+S\S{2,4}ject'),
    (3, 'Apostrophe'), (3, 'Parecbasis; or, Digression'), (3, 'Metabasis; or, Transition'), (3, 'Epanorthosis; or, Correction'),
    (3, 'Amphidiorthosis; or, Double Correction'), (3, 'Anachoresis; or, Regression'),
    (2, '4. As to Time', None),
    (3, 'Prolepsis (Ampliatio); or, Anticipation'),
    (2, '5. As to Feeling', r'^5\.\s+As\s+TO\s+Feel'),
    (3, 'Pathopœia; or, Pathos'), (3, 'Asteismos; or, Urbanity'), (3, 'Anamnesis; or, Recalling'), (3, 'Benedictio; or, Blessing'),
    (3, 'Euche; or, Prayer'), (3, 'Paræneticon; or, Exhortation'), (3, 'Œonismos; or, Wishing'), (3, 'Thaumasmos; or, Wondering'),
    (3, 'Pæanismos; or, Exultation'), (3, 'Asterismos; or, Indicating'), (3, 'Ecphonesis; or, Exclamation'),
    (3, 'Aporia; or, Doubt'), (3, 'Epitimesis; or, Reprimand'), (3, 'Eleutheria; or, Candour'), (3, 'Aganactesis; or, Indignation'),
    (3, 'Apodioxis; or, Detestation'), (3, 'Deprecatio; or, Deprecation'), (3, 'Diasyrmos; or, Raillery'),
    (3, 'Cataplexis; or, Menace'), (3, 'Exouthenismos; or, Contempt'), (3, 'Maledictio; or, Imprecation'),
    (3, 'Deasis; or, Adjuration'), (3, 'Chleuasmos; or, Mocking'),
    (2, '6. As to Argumentation', r'^\d\.\s+As\s+TO\s+Argumentation'),
    (3, 'Erotesis; or, Interrogating'), (3, 'Dialogismos; or, Dialogue'), (3, 'Dianœa; or, Animated Dialogue'),
    (3, 'Affirmatio; or, Affirmation'), (3, 'Negatio; or, Negation'), (3, 'Accismus; or, Apparent Refusal'),
    (3, 'Ætiologia; or, Cause Shown'), (3, 'Anteisagoge; or, Counter-Question'), (3, 'Antistrophe; or, Retort'),
    (3, 'Anticategoria; or, Tu Quoque'), (3, 'Metastasis; or, Counter-Blame'), (3, 'Anacœnosis; or, Common Cause'),
    (3, 'Synchoresis; or, Concession'), (3, 'Epitrope; or, Admission'), (3, 'Paromologia; or, Confession'),
    (3, 'Protherapeia; or, Conciliation'), (3, 'Prodiorthosis; or, Warning'), (3, 'Palinodia; or, Retracting'),
    (3, 'Prolepsis (Occupatio); or, Anticipation'),
    (0, 'Appendices', None),
    (1, 'Appendix A. On the Use of Different Types in the English Versions', r'^APPENDIX\s+A$'),
    (1, 'Appendix B. On the Usage of the Genitive Case', r'^APPENDIX\s+B$'),
    (1, 'Appendix C. On Homœoteleuta in the MSS. and Printed Text of the Hebrew Bible', r'^APPENDIX\s+C$'),
    (1, 'Appendix D. On Hebrew Homonyms', r'^APPENDIX\s+D$'),
    (1, 'Appendix E. On the Eighteen Emendations of the Sopherim', r'^APPENDIX\s+E$'),
]
# Public-domain scans at the Internet Archive, read from its OCR (`_djvu.txt`, htmlbooks.read_ocr_text):
# the words as the OCR reads them, never corrected, so a misread reference is simply not linked.
# Each scan's record says "NOT_IN_COPYRIGHT" unless noted. The Google scans (…goog) carry Google's
# request to keep them for personal, non-commercial use. Left out: the 1803 Method for Prayer (its
# OCR misreads the long s throughout; the 1834 Glasgow scan is used), Watts's Guide in the 1800
# Philadelphia scan (garbled every few words; the 1844 Aids to Devotion's text is used),
# Abide in Christ (the only scan is a 2013 large-print edition, "Copyright 2013"), and The
# Possibilities of Prayer (only a later Baker reprint).
ARCHIVE = 'https://archive.org/download/'
# (id, the scan's identifier, title, author, written, group, licence, how it's read)
OCR_BOOKS = [
    ('henry-method-for-prayer', 'a587258300henruoft',
     'A Method for Prayer, with Directions for Daily Communion with God, and A Discourse concerning Meekness',
     'Matthew Henry', '1710–1712 (Glasgow, 1834)', 'The Christian life',
     'Public domain in the USA and Canada (Henry died in 1714); OCR text of the Internet Archive’s scan of the Glasgow edition '
     'of 1834 (archive.org/details/a587258300henruoft, "NOT_IN_COPYRIGHT"), the words as the OCR reads them, a Roman '
     'chapter’s “l” that it read as a capital I put back',
     {'start': r'^TO THE READER\.$', 'start_title': 'To the Reader', 'numerals': True,
      'omit': [(r'^CONTENTS\.?$', r'^METHOD FOR PRAYER,$'), (r'^FOR$', r'^TO THE READER\.$'), (r'^CONCERNING$', r'^TO$'),
               (r'^\W{0,3}F\s?I\s?N\s?I\s?S\W{0,3}$', r'^DISCOURSE$')],
      'heads': r'(?:^\S{0,5}\s*A\s+M\S{0,3}TH|^\S{0,5}\s*CHAP\.?\s*\S{1,4}\s+FOR\s|^FOR\s+\S{0,2}RA\S*\W*\S{0,4}$'
               r'|^\S{0,5}\s*DAILY\s+COMMUNION\.?$|^WITH\s+GOD\.\s*\S{0,3}$|^\S{1,5}\s+A\s+DISCOURSE\s+CONC|^A\S?[DN]D?\s+QUIETNESS\s+OF\s+SPIR)',
      'after_heads': r'^\W*[A-Z][a-z]+(?: \w+){0,4}[,.]?\W*$',
      'parts': [(r'^METHOD FOR PRAYER,$', 'A Method for Prayer'), (r'^DIRECTIONS$', 'Directions for Daily Communion with God'),
                (r'^DISCOURSE$', 'A Discourse concerning Meekness and Quietness of Spirit')],
      'chapter': r'^\W{0,3}(?:CHAP(?:\.|TER)\s+\S{1,6}|(?:FIRST|SECOND|THIRD)\s+DISCOURSE[;.,]?)\s*$', 'titled': 40,
      'chapter_title': lambda line, n: (f'{("First", "Second", "Third")[min(n, 3) - 1]} Discourse' if 'DISCOURSE' in line
                                        else f'Chapter {htmlbooks.ROMAN_NUMERALS[n - 1]}'),
      'headings': r'^TO THE READER\.$|^TO$', 'notes': r'^[a-z]{1,2}\s+(?:[1-3]\s?)?[A-Z][a-z]{1,8}[.,]'}),
    ('alexander-family-worship', 'thoughtsonfamily00alexuoft', 'Thoughts on Family-Worship', 'James W. Alexander', '1847',
     'The Christian life',
     'Public domain in the USA and Canada (Alexander died in 1859); OCR text of the Internet Archive’s scan of the 1847 '
     'Philadelphia edition (archive.org/details/thoughtsonfamily00alexuoft, "NOT_IN_COPYRIGHT"), the words as the OCR reads them',
     {'start': r'^PREFACE\.$', 'start_title': 'Preface', 'omit': [(r'^CONTENTS,?$', r'^FAMILY-WORSHIP\.$')],
      'heads': r'^(?:\S{1,4}\s+(?:FAMILY-?\s?WORSHIP|PREFACE|CONTENTS)\.?|(?:FAMILY-?\s?WORSHIP|PREFACE|CONTENTS)\.?(?:\s+\S{1,4}){1,2})$',
      'drop': r'^FAMILY-WORSHIP\.$',
      'chapter': r'^CHAPTER\s+\S{1,6}\.?$', 'titled': 20}),
    ('watts-guide-to-prayer', 'aidstodevotioni00socigoog', 'A Guide to Prayer', 'Isaac Watts', '1715 (as printed in Aids to Devotion, 1844)',
     'The Christian life',
     'Public domain in the USA and Canada (Watts died in 1748); OCR text of the Internet Archive’s scan of Aids to Devotion '
     '(Philadelphia, 1844; archive.org/details/aidstodevotioni00socigoog, "NOT_IN_COPYRIGHT", digitized by Google for '
     'personal, non-commercial use), its Part II, the words as the OCR reads them',
     {'start': r'^ISAA[OC] WATTS, D\.D\.$', 'start_title': 'Introduction', 'stop': r'^PART\s+III\.$',
      'heads': r'^(?!CHAPTER|SECTION)(?:\d{1,4}\s+[A-Z][A-Z\' ,]{4,}\.?|[A-Z][A-Z\' ,]{4,}\.\s+\S{1,4})$',
      'drop': r'^\d{1,3}$|^(?:GUIDE TO PRAYER|INTRODUCTION)\.$|Digitized|VjOOQ|Google|[Cc]oogle',
      'chapter': r'^CHAPTER\s+\S{1,5}\.?$', 'titled': 12,
      'sections': r'^SECTION\s+\S{1,5}\.?$'}),
    ('jay-family-prayers', 'prayersforuseoffdma00jayw', 'Prayers for the Use of Families; or, The Domestic Minister’s Assistant',
     'William Jay', '1820 (New York, 1857)', 'The Christian life',
     'Public domain in the USA and Canada (Jay died in 1853); OCR text of the Internet Archive’s scan of the 1857 New York '
     'edition (archive.org/details/prayersforuseoffdma00jayw, "NOT_IN_COPYRIGHT"), the words as the OCR reads them',
     {'start': r'^PREFACE$', 'start_title': 'Preface', 'omit': [(r'^CONTENTS\.$', r'^FIRST\s+WEEK\.$')],
      'heads': r'^\S{1,4}\s+\S{0,3}\s*\S*\s+WEEK\W*$|^[A-Z][A-Z—\- ]{6,40}\.?\s+\S{0,2}\d\S{0,3}$|^CONTENTS\.$'
               r'|^[ivxlcIVXL]{1,5}\s+PREFACE\.?$|^PREFACE\.?\s+[ivxlIVXL]{1,5}$',
      'chapter': r'^(?:FIRST|SECOND|THIRD|FOURTH|FIFTH|SIXTH)\s+W[A-Z]{2,4}[.,]?$',
      'chapter_title': lambda line, n: f'{line[:3].title().replace("Fir", "First").replace("Sec", "Second").replace("Thi", "Third").replace("Fou", "Fourth").replace("Fif", "Fifth").replace("Six", "Sixth")} Week',
      'headings': r'^(?![A-Z]{2,6}DAY\s+[A-Z]{6,8}\.?$)[A-Z][A-Z—,;\'’ -]{5,60}\.?$', 'stop': r'^TH\S\s+EN\S,?$',
      'sections': r'^[A-Z]{2,6}DAY\s+[A-Z]{6,8}\.?$'}),
    ('groves-memoir', 'memoiranthonyno00grovgoog', 'Memoir of Anthony Norris Groves, Compiled Chiefly from His Journals and Letters',
     'Harriet Groves', '1856 (the third edition, 1869)', BRETHREN,
     'Public domain in the USA and Canada (compiled by his widow, who died in 1881); OCR text of the Internet Archive’s scan '
     'of the third edition (London, 1869; archive.org/details/memoiranthonyno00grovgoog, "NOT_IN_COPYRIGHT", digitized by '
     'Google for personal, non-commercial use), the words as the OCR reads them',
     {'start': r'^PREFACE TO THE FIRST EDITION,?$', 'start_title': 'Preface to the First Edition',
      'omit': [(r'^CONTENTS\.$', r'^CHAPTER\s+L$')],
      'heads': r'^(?!CHAP)\S{0,4}\s*[A-Z0-9][A-Z0-9 .,\'’&;:-]{6,}\s+\S{1,4}$|^\d{1,3}\s+[A-Z][A-Z .,\'’&-]{6,}$',
      'drop': r'^(?!(?:APPENDIX|SUPPLEMENT))[A-Z0-9][A-Z0-9 .,;:\'’&()£^—-]{25,}$|Digitized|VjOOQ|Google|[Cc]oogle|^by\s?G',
      'untitled': True, 'chapter': r'^C\S{4,7}\s+\S{1,5}[.,]?$', 'heads_keep': r'^C\S{4,7}\s+\S{1,5}[.,]?$', 'chapter_title': lambda line, n: f'Chapter {htmlbooks.ROMAN_NUMERALS[n - 1]}',
      'headings': r'^(?:PREFACE TO THE (?:SECOND|THIRD) EDITION|APPENDIX|SUPPLEMENT(?: TO THE APPENDIX)?)\.?$'}),
    ('chapman-of-barnstaple', 'robertcleaverch00benngoog', 'Robert Cleaver Chapman of Barnstaple', 'W. H. Bennet', '1902', BRETHREN,
     'Public domain in the USA and Canada (Bennet died in 1920); OCR text of the Internet Archive’s scan (Glasgow, 1902; '
     'archive.org/details/robertcleaverch00benngoog, "NOT_IN_COPYRIGHT", digitized by Google for personal, non-commercial '
     'use), the words as the OCR reads them',
     {'start': r'^Preface,?$', 'start_title': 'Preface', 'omit': [(r'^Contents\.$', r'^Introduction\.$')],
      'heads': r'^\S{0,4}\s*Robert Cleaver Chapman[.,]?$|^[A-Z][A-Za-z’\' .,]{3,40}[.,]\s+\S{1,3}$|^\d{1,3}\s+[A-Z][A-Za-z’\' .,]{3,40}$'
               r'|^Preface\.$|^Contents\.$|^Introduction\.$',
      'drop': r'Digitized|VjOOQ|Google|[Cc]oogle|^by\s?G',
      'headings': r'^(?![A-Z]\. [A-Z]\. )(?:[A-Z][a-z’\'-]+|[A-Z]\.)(?: (?:[A-Z][a-z’\'-]+|[A-Z]\.,?|of|and|the|in|to|for|at|with|on|a|an|its|his|our|by|\([^)]*\))){0,7}[.,!?]?$'}),
    ('neatby-history-of-the-plymouth-brethren', 'ahistoryoftheply00neatuoft', 'A History of the Plymouth Brethren',
     'W. Blair Neatby', '1901', BRETHREN,
     'Public domain in the USA and Canada (Neatby died before 1972; first published 1901); OCR text of the Internet Archive’s '
     'scan (London, 1901; archive.org/details/ahistoryoftheply00neatuoft, "NOT_IN_COPYRIGHT"), the words as the OCR reads them',
     {'start': r'^PREFACE$', 'start_title': 'Preface', 'stop': r'^BIBLIOGRAPHICAL\s+APPENDIX$', 'omit': [(r'^CONTENTS$', r'^I$')],
      'heads': r'^(?:\S{0,4}\s*PLYMOUTH\s+BRETHREN|PREFACE\s+[ivxl]+|[A-Z][A-Z\'’ .,—-]{5,}\s+\S{1,4})$', 'drop': r'^[IVXLl]{1,5}$',
      'contents': [r'^The Beginnings of Brethrenism', r'^Causes and Conditions', r'^The Expansion of Brethrenism\s?—\s?the Movement',
                   r'^The Expansion of Brethrenism\s?—\s?Groves', r'^The Expansion of Brethrenism\s?—\s?Darby', r'^The Strife at Plymouth',
                   r'^The Doctrinal Controversy', r'^The Strife at Bristol', r'^The Epoch of Exclusivism', r'^High Church Claims',
                   r'^The Theological Position', r'^Darby\'s Strange Corrective', r'^Life among the Brethren',
                   r'^The Dissolution of Darbyism\s?—\s?Formation', r'^The Dissolution of Darbyism\s?—\s?The Later', r'^A General Review'],
      'notes': r'^[1-9]\s?[A-Z“"][a-z]'}),
    ('chief-men-among-the-brethren', 'chiefmenamongbre0000hypi', 'Chief Men among the Brethren', 'Henry Pickering (ed.)',
     '1918 (the printing of 1919)', BRETHREN,
     'Public domain in the USA and Canada (Pickering died in 1941; published 1918); OCR text of the Internet Archive’s scan of '
     'the Pickering & Inglis printing of 1919 (archive.org/details/chiefmenamongbre0000hypi), the words as the OCR reads them',
     {'start': r'^EDITOR’S EXPLANATION\.$', 'start_title': 'Editor’s Explanation', 'stop': r'^BY OR ABOUT BRETHREN NAMED',
      'omit': [(r'^INDEX AND DATES\.$', r'^LORD CONGLETON\.$')],
      'heads': r'^\S{0,4}\s*Chief Men Among the Brethren\.?\s*\S{0,4}$',
      'drop': r'^(?:AND|IN|OF|AUTHOR|AN|A|HAS|MANY|VALUABLE|OTHER|HYMNS|NOW|WORKER|RESPECTED|SANKEY|LONDON|CAVAN|CENTRAL|PREACHER'
              r'|TAYLOR AND|THE HARVEST|INDEX AND DATES|WHO)\b[A-Z .,’\'-]*$|^(?=(?:\S+\s+){5})[A-Z][A-Z .,;:’\'“”"£0-9&*()—-]+$'
              r'|^[A-Z .,’\'-]*[“”"‘0-9£][A-Z .,;:’\'“”"‘£0-9&*()—-]*$',
      'headings': r'^(?:[A-Z][A-Z’\'-]*\.?,?\s){1,5}[A-Z][A-Z’\'-]+[.,]$|^\W{0,3}PREFACE\W{0,3}$', 'heading_next': 4}),
    ('bullinger-figures-of-speech', 'figuresofspeechu00bull', 'Figures of Speech Used in the Bible, Explained and Illustrated',
     'E. W. Bullinger', '1898', BACKGROUND,
     'Public domain in the USA and Canada (Bullinger died in 1913); OCR text of the Internet Archive’s scan of the 1898 London '
     'edition (archive.org/details/figuresofspeechu00bull, "NOT_IN_COPYRIGHT"), the words as the OCR reads them',
     # The errata, the contents and the list of abbreviations left out, and the seven indexes.
     {'start': r'^INTRODUCTION\.$', 'start_title': 'Introduction', 'numerals': True,
      'omit': [(r'^SUMMARY\s+OF\s+CLASSIFICATION\.?$', r'^LIST\s+OF\s+ABBRE'), (r'^LIST\s+OF\s+ABBRE', r'^FIRST\s+DIVISION\.?$'),
               (r'^APPENDICES\.$', r'^APPENDIX\s+A$'), (r'^INDEXES\.$', r'(?!)')],
      # Left-hand pages: "36 FIGURES OF SPEECH." (the OCR's "FIGURhS", "SPEF.CH."); right-hand: the figure and its
      # part, with the page number or without ("ELLIPSIS (ABSOLUTE: OF NOMINATIVE). 5", "CORRESPONDENCE (COMPLEX).").
      'heads': r'^\S{0,6}\s*\S{1,10}(?:\s\S{1,3}){0,2}\s+[O0]F\s+S\S{3,8}$|^[ivxlX]{1,5}\.\s+F\S{1,9}(?:\s\S{1,8}){1,3}$'
               r'|^\W{0,2}[A-Z][A-Z0-9 ()\[\]{}.:;,\'’&^-]{2,}[A-Z.)}]\s+(?=\S*\d)\S{1,5}$'
               r'|^\W{0,2}[A-Z][A-Z ]{3,}\s*[({][A-Z :;,.\'’-]+[)}]\.?(?:\s+\S{1,5})?$'
               r'|^\W{0,2}(?=(?:[^a-z]*[a-z]){0,8}[^a-z]*$)(?=.*\b(?=[A-Z]*[ABD-HJ-UWYZ])[A-Z]{5,})[A-Z][^0-9]{3,60}[.)]\s+(?:\S\s)?\d{2,4}$'
               r'|^[A-Z][A-Z^ ]{3,}\.\s+(?:Ill|Ml|xn|\?\.t)$',
      # The Divisions' second lines, the introduction's heads, two heads without their numbers, the printer's
      # signatures ("A2", "h2").
      'drop': r'^FIGURES\s+INVOLVING\s+(?:OMISSION|ADDITION|CHANGE)\.?$|^INTRODUCTION\.(?:\s+[ivxl]{1,5}\.?)?$'
              r'|^\(Figures\s+of\s+Rhetoric\)\.?$|^REPETITIONS\s+OF\s+WORDS\.$|^(?:POLYSYNDETON|HOMOEOPROPHERON)\.$'
              r'|^[A-Za-z]{1,2}\d{1,2}$',
      'notes': r'^(?:\*|t|†|‡|\+|§)\s+\S',
      # In turn, one heading at a time: Synecdoche's parts are listed, word for word, before the first is reached.
      'outline': BULLINGER_OUTLINE, 'outline_look': 1}),
]
BOOKS += [(bid, f'Archive/{scan}_djvu.txt', title, author, written, group, licence)
          for bid, scan, title, author, written, group, licence, _ in OCR_BOOKS]
OCR_SPECS = {f'{scan}_djvu': spec for _, scan, *_, spec in OCR_BOOKS}
LIVES_DOWNLOADS = {**{f'Gutenberg/pg{n}.html': f'{GUTENBERG}{n}/pg{n}-images.html' for _, n, *_ in LIVES_GUTENBERG},
                   **{f'Gutenberg/pg{n}.html': f'{GUTENBERG}{n}/pg{n}-images.html' for _, numbers, *_ in GUTENBERG_VOLUMES
                      for n in numbers},
                   'GutenbergAustralia/1000351h.html': f'{PGA}1000351h.html',
                   **{f'Archive/{scan}_djvu.txt': f'{ARCHIVE}{scan}/{scan}_djvu.txt' for _, scan, *_ in OCR_BOOKS}}
# The books whose footnotes are kept, as notes after the paragraph citing them (and tables a row a
# paragraph); the older books' notes still give only their references, so a note made on one of
# their paragraphs stays where it is.
NOTED = {bid for bid, *_ in BOOKS[[b[0] for b in BOOKS].index(STEM_PAGES[0][0]):]}
STEM_PAGE_BOOKS = {bid for bid, *_ in STEM_PAGES}
# Added 2026-10-07 (content plan item 16): Robertson's Harmony of the Gospels from Gutenberg's HTML
# (server/harmony.py reads it; the library has its sections for the Harmony view).
BOOKS.append(harmony.BOOK)
# BibleProject's podcast transcripts (server/bibleproject.py, lane content-bibleproject): a book a series, its
# references spoken and marked up by the reader (so not in WRITTEN_REFS), its words unchanged and private.
BOOKS += bibleproject.books()
SWORD_PACKAGES = 'https://www.crosswire.org/ftpmirror/pub/sword/packages/rawzip/'
XIPHOS_PACKAGES = 'http://ftp.xiphos.org/pub/xiphos/packages/'
# What server.opendata downloads for these (FILES.update): CCEL's kept gzip-compressed.
DOWNLOADS = {'SWORD/Books/Summa.zip': SWORD_PACKAGES + 'Summa.zip', 'SWORD/Books/LawGospel.zip': SWORD_PACKAGES + 'LawGospel.zip',
             'SWORD/Books/Xiphos/LuthersWorks.zip': XIPHOS_PACKAGES + 'LuthersWorks.zip',
             'SWORD/Books/Xiphos/SacredMeditations.zip': XIPHOS_PACKAGES + 'SacredMeditations.zip',
             **{f'CCEL/books/{w.replace("/", "-")}.xml.gz': f'{CCEL}{w}.xml' for _, works, *_ in CCEL_BOOKS for w in works},
             **{f'CCEL/html/{folder}/{page}': base + page for folder, (base, pages) in CCEL_HTML.items() for page in pages},
             **{f'STEM/{file}.epub': f'{STEM}ebooks/{path}' for file, _, _, _, path in STEM_EBOOKS},
             **{f'STEM/miller-church-history/{page}': f'{STEM}history/{page}'
                for page in ['index.html'] + [f'MILLER{n:02}.html' for n in range(57)]},
             'CCEL/books/philo-works.xml.gz': f'{CCEL}philo/works.xml',
             **{f'STEM/{bid}/{page}.html': f'{STEM}authors/{folder}/{page}.html' for bid, *_, folder, pages in STEM_PAGES for page in pages},
             **{f'STEM/{folder}/{page}.html': f'{STEM}{site}/{page}.html' for _, folder, site, pages, *_ in STEM_WHOLE_PAGES for page in pages},
             **{f'STEM/darby-letters/{page}.html': f'{STEM}authors/darby/letters/{page}.html'
                for page in ['volume-1', 'volume-2', 'volume-3'] + DARBY_LETTER_PAGES},
             **{f'OnTheWing/{file}.epub': OTW + name for _, file, *_, name in ON_THE_WING},
             **{f'Gutenberg/pg{n}.html': f'{GUTENBERG}{n}/pg{n}-images.html' for _, n, *_ in GUTENBERG_BOOKS},
             **{f'Gutenberg/pg{n}.html': f'{GUTENBERG}{n}/pg{n}-images.html' for _, numbers, *_ in GUTENBERG_PARTS for n in numbers},
             **{f'PlymouthBrethren/article-{n}.html': f'{PB}{n}' for _, numbers, *_ in MACDONALD for n in numbers},
             **{f'KEE/{file}': KEE + file for _, file, *_ in KEE_BOOKS}}
DOWNLOADS.update(PURITAN_DOWNLOADS)
DOWNLOADS.update(classic_commentaries.DOWNLOADS)  # the classic commentaries' scans (lane content-puritans)
DOWNLOADS.update(sermonindex_commentaries.DOWNLOADS)  # SermonIndex's commentary pages (lane content-free-classics)
DOWNLOADS.update(tcp_commentaries.DOWNLOADS)  # the TCP's keyed Hutcheson
DOWNLOADS.update(tgcessays.DOWNLOADS)  # lane content-modern
DOWNLOADS.update(thirdmill.DOWNLOADS)
DOWNLOADS.update(bibleproject.DOWNLOADS)
DOWNLOADS.update({f'Poythress/pages/{page}.html': FP + url for _, pages, _, _, urls, _ in POYTHRESS_HTML
                  for page, url in zip(pages, urls)})
# Faded Page gives a book only to a visitor of its page (a session cookie), so `fetch` gets it,
# and not server.opendata (which would save the page about the book instead).
DOWNLOADS.update(LIVES_DOWNLOADS)
FADED_PAGE_FILES = {'FadedPage/20150620.html': (f'{FADED_PAGE}showbook.php?pid=20150620', f'{FADED_PAGE}link.php?file=20150620.html')}
GROUPS = ['Theology', 'Christ and the Gospels', 'The Christian life', 'History and the fathers', BRETHREN, BACKGROUND]
# Sections left out: the app draws its own contents, and the 1970s reprint's forewords to the
# Training of the Twelve are still under copyright.
LEFT_OUT = re.compile(r'^(?:(?:table of )?contents|toc|foreword by olan hendrix|foreword by d\. stuart briscoe'
                      # CCEL's own: its generated indexes, its note on the electronic edition, and a modern
                      # publisher's foreword (Grace Abounding's).
                      r'|indexes\.?|addendum to the electronic edition|publisher[’\']?s forew[oa]rd)$', re.I)
# Owen's modules modernized archaic words automatically, keeping each original in a note:
# "in that<note n="therein">Auto-modernized</note>". These originals took two modern words.
TWO_WORDS = {'therein', 'thereof', 'thereby', 'thereto', 'thereunto', 'thereupon', 'therewith', 'therefrom', 'whereof',
             'whereby', 'wherein', 'whereto', 'whereunto', 'whereupon', 'wherewith', 'wherefrom', 'herein', 'hereof',
             'hereby', 'hereto', 'hereunto', 'hereupon', 'herewith'}
MODERNIZED = re.compile(r'(?:\b([A-Za-z]+)(\s+))?\b([A-Za-z’\']+)\s?<note\b[^>]*\bn="([^"]+)"[^>]*>\s*Auto-modernized\s*</note>')
PREPOSITIONS = {'in', 'of', 'by', 'to', 'through', 'for', 'with', 'from', 'on', 'upon', 'at', 'unto', 'into'}
# Books whose references are written out, not marked up ("Rom. iii. 20", "Mark 1:16", "(ver. 3)"):
# they are read from the text and the footnotes as well. The Fathers' editors wrote nearly all of
# theirs in footnotes ("Eph. v. 21 ; 1 Pet. v. 5."), which the module marks up only one time in
# fifteen.
WRITTEN_REFS = {'bondage-of-the-will', 'training-of-the-twelve', 'early-church-fathers', 'luthers-works', 'law-and-gospel',
                'sacred-meditations', 'christian-in-complete-armour', 'book-of-martyrs', 'short-papers-on-church-history',
                *(f'stem-{file}' for file, *_ in STEM_EBOOKS), harmony.BOOK[0],
                # The new books, but for CCEL's, whose Scripture is marked up.
                *(NOTED - {'ten-commandments', 'lords-prayer', 'philo'} - {bid for bid, *_ in PINK} - {bid for bid, *_ in CCEL_CLASSICS})}
WRITTEN_REFS.discard('wesley-journal')  # CCEL marks its Scripture up (lane content-puritans)
WRITTEN_REFS.discard(nt_use_of_ot.BOOK_ID)  # its references are resolved and marked up (server/nt_use_of_ot.py)
# Verses after a chapter: "20", "1-5", "19 -25", "2, 3", "4–6, 8"; a number before a book's name
# ("28, 1 John iv. 9") belongs to the next reference. After a chapter in figures, so does a number
# before a full stop and a verse ("Gen. 30. 27, 31. 49": chapter 31's verse 49, not verse 31; but
# "Rom. 8. 28, 29. 1 Cor." keeps its 29); after one in Roman numerals it stays a verse ("2 Pet. iii.
# 3, 4. 2" is 3-4, a note's mark after it).
_PAIR = r'\s*[.:]\s?\d{1,3}(?!\d)(?!\s+[A-Z])'
_VERSES = r'\d{1,3}(?:\s*[-–]\s*\d{1,3})?(?:\s*,\s*\d{1,3}(?:\s*[-–]\s*\d{1,3})?(?!\d)(?!\s+[A-Z]))*'
_FIGURE_VERSES = rf'\d{{1,3}}(?:\s*[-–]\s*\d{{1,3}})?(?:\s*,\s*\d{{1,3}}(?:\s*[-–]\s*\d{{1,3}})?(?!\d)(?!\s+[A-Z])(?!{_PAIR}))*'
# A chapter in Roman numerals, and as the OCR reads one with a capital I for an l ("Ps. Ixxxiv. 10").
_ROMAN_CH = r'[ivxlc]{1,8}|[IVXLC]{1,8}|I[ivxlc]{1,7}'
WRITTEN = re.compile(
    # "Rom. iii. 20", "1 Pet. v. 1-5", "Matt. V. 1, 2", "II Cor. iv. 6": a chapter in Roman numerals;
    # "Ps, xxxvi. 7", a comma the OCR read for the book's full stop.
    rf'\b(?P<name>(?:[1-3]|I{{1,3}})\s?[A-Z][a-z]{{1,10}}|[A-Z][a-z]{{1,10}})(?P<sep>[.,])?\s+(?P<ch>{_ROMAN_CH})\.?,?\s?'
    rf'(?P<vs>{_VERSES})(?!\d)'
    # "John 1. 32-34", "Rom. 8: 9", "1 Cor. 12. 13": a chapter in figures, then a full stop or colon
    # and the verses, as the Brethren write them ("Mark 1:16" too, which passage_list also finds).
    rf'|\b(?P<aname>(?:[1-3]|I{{1,3}})\s?[A-Z][a-z]{{1,10}}|[A-Z][a-z]{{1,10}})\.?\s+(?P<ach>\d{{1,3}})[.:]\s?(?P<avs>{_FIGURE_VERSES})(?!\d)'
    # "Jude 4", "Philem. 10", "3 John 9", "Obad. ver. 17": a book of one chapter.
    rf'|\b(?P<one>Jude|Philem(?:on)?|Obad(?:iah)?|[23] John)\.?\s+(?:vers?\.\s*)?(?P<ovs>{_VERSES})(?!\d)(?![:.]\d)'
    # "(ver. 5)", "vers. 7-10", "vv. 3-6": in the chapter cited just before, or the psalm a section expounds.
    rf'|\b(?P<cont>[Vv]ers?|[Vv]erses?|vv)\.?\s+(?P<cvs>{_VERSES})(?!\d)'
    # "(Matt. 2)", "Luke 9 - 24": whole chapters, as expositions cite them (Kelly's on the Gospels).
    # After "(ver. 5)", so "Verses 1-5" isn't taken for a book.
    rf'|\b(?P<wname>(?:[1-3]|I{{1,3}})\s?[A-Z][a-z]{{1,10}}|[A-Z][a-z]{{1,10}})\.?\s+(?P<wch>\d{{1,3}})'
    rf'(?:\s*[-–]\s*(?P<wto>\d{{1,3}})(?!\s*[.:]\s?\d))?(?!\d)(?!\s*[.:]\s?\d)')
# A list going on in the same book: "Gen. 30. 27, 31. 49" (chapters in figures) and "Rev. vii. 4-17,
# xii. 14, and xv. 3" (in Roman numerals), each pair after a comma or semicolon; not "v. 3", which
# older writers write for a verse, nor a pair before a book's name ("28; 2. 1 Cor.").
NEXT_FIGURES = re.compile(rf'\s*[,;]\s*(?:and\s+)?(?P<ch>\d{{1,3}})[.:]\s?(?P<vs>{_FIGURE_VERSES})(?!\d)(?!\s+[A-Z])(?!\s*[.:]\s?\d)')
NEXT_ROMAN = re.compile(rf'\s*[,;]\s*(?:and\s+)?(?P<ch>{_ROMAN_CH})\.\s?(?P<vs>{_VERSES})(?!\d)(?!\s*[.:]\s?\d)')
STRICT_ROMAN = re.compile(r'(?=[ivxlc])c{0,3}(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})')
# A chapter cited without its book ("chap. xi. 6-9", "chaps. vii.-xxvii.", "chap. i. and ii.", "Chap. liii. 1:"),
# in a section expounding a passage: a chapter of the book it expounds (RefContext).
CHAP = re.compile(rf'\b[Cc]hap(?:ter)?s?\.?\s+(?P<ch>{_ROMAN_CH})\b\.?(?:\s*[-–]\s*(?P<cto>{_ROMAN_CH})\b\.?'
                  rf'|\s+and\s+(?P<cand>{_ROMAN_CH})\b(?=\.(?!\s?\d)))?(?:,?\s*(?:vers?\.\s*)?(?P<vs>{_VERSES})(?!\d))?')
# A whole chapter in Roman numerals ("Ps. xxii.", "Is. Ixv.", "Ps. ii., xlv., cx."), for a book whose RefContext
# reads them (`whole`): lower case only, so "Am I." isn't one, and only before a full stop.
ROMAN_WHOLE = re.compile(r'\b(?P<name>(?:[1-3]|I{1,3})\s?[A-Z][a-z]{1,10}|[A-Z][a-z]{1,10})\.?,?\s+(?P<ch>[ivxlc]{1,8}|I[ivxlc]{1,7})(?=\.(?!\s?\d))')
NEXT_WHOLE = re.compile(r'\.?(?:\s*[,;]\s*(?:and\s+)?|\s+and\s+)(?P<ch>[ivxlc]{2,8}|[ix]|I[ivxlc]{1,7})(?=\.(?!\s?\d))')
# Words before a full stop that don't end a sentence, for a "ver. 5" after a citation in another
# sentence (RefContext.near).
NOT_A_STOP = {'comp', 'cf', 'ver', 'vers', 'chap', 'chaps', 'ch', 'vid', 'sq', 'sqq', 'seq', 'ff', 'p', 'pp', 'vol', 'al',
              'ib', 'ibid', 'viz', 'e', 'i', 'g', 'etc', 'st', 'dr', 'mr', 'prof', 'comm', 'ps', 'is'}
# A section expounding a psalm ("Psalm XXII", Augustine's), for its "(ver. 5)".
PSALM_TITLE = re.compile(r'^Psalm\s+([IVXLC]+|\d{1,3})\b')
ROMAN = {'i': 1, 'v': 5, 'x': 10, 'l': 50, 'c': 100}
# The Fathers' writers, as the church fathers by verse (library.sqlite3) name them, so the two can
# be listed together: the Fathers' volumes put each writer's works under his name, except NPNF's
# first series (Augustine, then Chrysostom) and a few sections named for what they hold.
FATHER_NAMES = {
    'Mathetes': 'Mathetes (Epistle to Diognetus)', 'Polycarp': 'Polycarp of Smyrna', 'Ps Polycarp': 'Pseudo-Polycarp',
    'Ignatius': 'Ignatius of Antioch', 'Barnabas': 'Epistle of Barnabas', 'Papias': 'Papias of Hierapolis',
    'Irenæus': 'Irenaeus', 'Hermas': 'Shepherd of Hermas', 'Tatian': 'Tatian the Assyrian', 'Athenagoras': 'Athenagoras of Athens',
    'Minucius Felix': 'Marcus Minucius Felix', 'Commodianus': 'Commodian', 'Origen': 'Origen of Alexandria',
    'Hippolytus': 'Hippolytus of Rome', 'Caius': 'Caius Presbyter of Rome', 'Gregory Thaumaturgus': 'Gregory of Neocaesarea',
    'Gregorius Thaumaturgus': 'Gregory of Neocaesarea', 'Archelaus': 'Archelaus of Carrhae', 'Methodius': 'Methodius of Olympus',
    'Arnobius': 'Arnobius of Sicca', 'Lactantius': 'Lucius Caecilius Firmianus Lactantius', 'Victorinus': 'Victorinus of Pettau',
    'Attrib the Twelve Patriarchs': 'Testaments of the Twelve Patriarchs', 'Pseudo Clementina': 'Pseudo-Clement',
    'Attributed to Apostles or Apostolic Fathers': 'Attributed to the apostles', 'Chrysostom': 'John Chrysostom',
    'Eusebius': 'Eusebius of Caesarea', 'Church History': 'Eusebius of Caesarea', 'Regarding Constantine': 'Eusebius of Caesarea',
    'History of Scholasticus': 'Socrates Scholasticus', 'History of Sozomen': 'Sozomen', 'Theodoret': 'Theodoret of Cyrus',
    'Athanasius': 'Athanasius of Alexandria', 'Gregory Of Nyssa': 'Gregory of Nyssa', 'Gregory Nazianzen': 'Gregory of Nazianzus',
    'Basil The Great': 'Basil of Caesarea', 'St Hilary of Poitiers': 'Hilary of Poitiers', 'John of Damascus': 'John Damascene',
    'Ambrose': 'Ambrose of Milan', 'Sulpitius Severus': 'Sulpicius Severus', 'Vincent of Lerins': 'Vincent of Lérins',
    'Leo The Great': 'Leo the Great', 'Gregory The Great': 'Gregory the Dialogist', 'Apostolical Constitutions': 'Apostolic Constitutions',
}
# Dionysius of Alexandria in volume 6, Dionysius of Rome in volume 7.
FATHER_IN_VOLUME = {('Ante-Nicene Fathers, volume 6', 'Dionysius'): 'Dionysius of Alexandria',
                    ('Ante-Nicene Fathers, volume 7', 'Dionysius'): 'Pope Dionysius'}
# The editors' own sections: prefaces, introductions, essays, tables, indexes.
EDITORIAL = re.compile(r'^(?:preface|introductory|introduction|contents|subject index|index|appendix|note\b|comparative table|editor|'
                       r'prolegomena|advertisement|dedication|general introduction|bibliographical|a select bibliography|'
                       r'chronological tables|tables of bishops|chrysostom as a homilist|relation of roman|toc$)', re.I)
SMALL_WORDS = {'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'from', 'in', 'into', 'of', 'on', 'or', 'the', 'to', 'with', 'his', 'her', 'its'}
FATHERS_SERIES = {'ANF': 'Ante-Nicene Fathers', 'NPNF1': 'Nicene and Post-Nicene Fathers, first series',
                  'NPNF2': 'Nicene and Post-Nicene Fathers, second series'}

SCHEMA = '''
CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, written TEXT NOT NULL,
  grp TEXT NOT NULL, licence TEXT NOT NULL, ord INTEGER NOT NULL, sections INTEGER NOT NULL, words INTEGER NOT NULL,
  refs INTEGER NOT NULL);
CREATE TABLE sections(id INTEGER PRIMARY KEY, book TEXT NOT NULL, ord INTEGER NOT NULL, parent INTEGER,
  depth INTEGER NOT NULL, title TEXT NOT NULL, body BLOB, words INTEGER NOT NULL, children INTEGER NOT NULL);
CREATE TABLE section_refs(section INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
  para INTEGER NOT NULL, note INTEGER NOT NULL);
CREATE TABLE section_writers(section INTEGER PRIMARY KEY, writer TEXT NOT NULL);
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE VIRTUAL TABLE sections_fts USING fts5(title, body, content='', tokenize='porter unicode61');
'''
INDEXES = '''
CREATE INDEX section_refs_at ON section_refs(book, start);
CREATE INDEX section_refs_range ON section_refs(book, start, finish, section);
CREATE INDEX section_refs_section ON section_refs(section);
CREATE INDEX sections_in_book ON sections(book, ord);
CREATE INDEX sections_parent ON sections(parent);
CREATE INDEX section_writers_by ON section_writers(writer);
'''


def database(home):
    return Path(home) / 'books.sqlite3'


def installed(home):
    return database(home).exists()


def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


def sources(folder, entry):
    """The files a book is read from: a SWORD module's zip, CCEL's file of each volume, an EPUB,
    or the pages of a book on the web (server/htmlbooks.py)."""
    folder = Path(folder)
    if entry[0] == harmony.BOOK[0]:
        return [folder / harmony.FILE]
    if isinstance(entry[1], tuple):
        return [folder / (name if name.endswith(('.html', '.pdf', '.txt')) else f'{name}.xml.gz') for name in entry[1]]
    if entry[1].endswith(('.epub', '.html', '.pdf', '.txt')):
        return [folder / entry[1]]
    if entry[1].startswith(('CCEL/html/', 'STEM/')):
        prefix = f'{entry[1]}/'
        return [folder / name for name in DOWNLOADS if name.startswith(prefix)]
    return [folder / 'SWORD' / f'{entry[1]}.zip']


def modules(folder):
    """The books whose files are all downloaded: (entry, [paths])."""
    found = []
    for entry in BOOKS:
        paths = sources(folder, entry)
        if all(p.exists() for p in paths):
            found.append((entry, paths))
    return found


def signature(folder):
    return json.dumps([PARSER] + [[e[0], sum(p.stat().st_size for p in paths)] for e, paths in modules(folder)])


def stale(home, folder):
    if not modules(folder):
        return False
    if not installed(home):
        return True
    db = connect(home)
    try:
        row = db.execute("SELECT value FROM meta WHERE key='signature'").fetchone()
    except sqlite3.Error:
        return True
    finally:
        db.close()
    return not row or row[0] != signature(folder)


# ------------------------------------------------------------------------------- reading a module

def read_module(path):
    """[(depth, title, markup)] in reading order, from a general-book module's zip, or from CCEL's
    files (a list: each volume of several a top-level section holding its own)."""
    if isinstance(path, list):
        pages = {p.parent.name for p in path}
        if path and path[0].parent.name == 'essays' and path[0].parent.parent.name == 'TGC':
            return tgcessays.read_essays(path)
        if path and path[0].parent.name == 'manuscripts' and path[0].parent.parent.name == 'Thirdmill':
            return thirdmill.read_course(path)
        if path and bibleproject.FOLDER in (path[0].parent.name, path[0].parent.parent.name):
            return bibleproject.read_series(path)
        if path and path[0].parent.name == 'pages' and path[0].parent.parent.name == 'Poythress':
            return [node for page in path for node in htmlbooks.read_html_book(page, POYTHRESS_SPECS[page.stem])]
        if path and path[0].parent.name == 'OnTheWing':
            return htmlbooks.read_onthewing(path[0])
        if path and path[0].name == Path(harmony.FILE).name:
            return harmony.read_book(path[0])
        if path and path[0].suffix == '.epub':
            return htmlbooks.read_epub(path[0])
        if pages == {'gurnall-armour'}:
            return htmlbooks.read_gurnall(path[0].parent)
        if pages == {'foxe-martyrs'}:
            return htmlbooks.read_foxe(path[0].parent)
        if pages == {'miller-church-history'}:
            return htmlbooks.read_miller(path[0].parent)
        if pages == {'darby-letters'}:
            return htmlbooks.read_darby_letters(path)
        if pages <= STEM_WHOLE_FOLDERS and path[0].parent.parent.name == 'STEM':
            return htmlbooks.read_stem_page(path)
        if pages <= STEM_PAGE_BOOKS and len(pages) == 1:
            return htmlbooks.read_stem_pages(path)
        if pages == {'machen-liberalism'}:
            return htmlbooks.read_machen([p for p in path if p.name != 'home.html'])
        if path and path[0].parent.name == 'PlymouthBrethren':
            first = path[0].name
            return htmlbooks.read_pb_pages(path, next(PB_MODES[bid] for bid, numbers, *_ in MACDONALD
                                                      if f'article-{numbers[0]}.html' == first))
        if path and path[0].suffix == '.pdf':
            spec = PDF_BOOKS[path[0].stem]
            if spec.get('sized'):
                return sized_pdf.read(path[0], spec)
            if spec.get('scanned'):
                return scanned_pdf.read(path[0], spec)
            if spec.get('reader') == 'nt-use-of-ot':
                return nt_use_of_ot.read_book(path[0], path[0].parent.parent)
            if spec.get('reader') == 'piper-advent':
                return piper_advent.read_book(path[0])
            if spec.get('ebook_xml'):
                return htmlbooks.read_ebook_pdf(path[0], spec)
            return (htmlbooks.read_typeset_pdf if spec.get('typeset') else htmlbooks.read_pdf_book)(path[0], spec)
        if path and classic_books.reads(path[0]):
            return classic_books.read(path)
        if path and path[0].parent.name == 'Gutenberg' and path[0].stem in JOURNAL_PARTS:
            return htmlbooks.read_journal(path, JOURNAL_PARTS[path[0].stem][1])
        if path and path[0].parent.name == 'Gutenberg' and path[0].stem in VOLUME_PARTS:
            return [node for volume, part in zip(path, VOLUME_PARTS[path[0].stem][1])
                    for node in [(0, part, '')] + [(d + 1, t, m) for d, t, m in htmlbooks.read_html_book(volume, HTML_BOOKS[volume.stem])]]
        if path and path[0].parent.name == 'Archive':
            return htmlbooks.read_ocr_text(path[0], OCR_SPECS[path[0].stem])
        if path and path[0].parent.name in ('Gutenberg', 'FadedPage', 'GutenbergAustralia'):
            return htmlbooks.read_html_book(path[0], HTML_BOOKS[path[0].stem])
        if path and path[0].name == 'philo-works.xml.gz':
            return read_philo(path[0])
        if path and all(p.name in CLASSIC_FILES for p in path):
            if len(path) == 1:
                return tidy_classic(read_thml(path[0]))
            return [node for volume in path for node in
                    [(0, thml_title(volume), '')] + [(d + 1, t, m) for d, t, m in tidy_classic(read_thml(volume))]]
        if len(path) == 1 and path[0].suffix == '.zip':
            path = path[0]
        else:
            if len(path) == 1:
                return read_thml(path[0])
            out = []
            for volume in path:
                nodes = read_thml(volume)
                out.append((0, thml_title(volume), ''))
                out += [(d + 1, t, m) for d, t, m in nodes]
            return out
    with tempfile.TemporaryDirectory() as temp:
        with zipfile.ZipFile(path) as archive:
            archive.extractall(temp)
        data = next(Path(temp).glob('modules/genbook/rawgenbook/*/*.bdt'), None)
        return sword.read_genbook(data.with_suffix('')) if data else []


DIV = re.compile(r'<div([1-6])\b([^>]*)>|</div[1-6]\s*>', re.I)


def thml_text(path):
    data = Path(path).read_bytes()
    return (gzip.decompress(data) if str(path).endswith('.gz') else data).decode('utf-8', errors='replace')


def thml_title(path):
    """A CCEL file's own title ("History of the Christian Church, Volume II: Ante-Nicene Christianity")."""
    m = re.search(r'<DC\.Title\b[^>]*>([^<]*)', thml_text(path))
    return re.sub(r'\s+', ' ', html.unescape(m[1])).strip() if m else Path(path).name.split('.')[0]


def read_thml(path):
    """[(depth, title, markup)] in reading order from a CCEL ThML book: each div1–div6 a section
    (div1 at depth 0), its own text what isn't inside a section under it; a section without a
    title takes its first heading's."""
    text = thml_text(path)
    start, end = text.find('<ThML.body'), text.rfind('</ThML.body>')
    body = text[text.find('>', start) + 1 if start >= 0 else 0:end if end >= 0 else len(text)]
    nodes, open_, pos = [], [], 0
    for m in DIV.finditer(body):
        if open_:
            nodes[open_[-1]][2].append(body[pos:m.start()])
        pos = m.end()
        if m[1]:
            title = re.search(r'\stitle="([^"]*)"', m[2])
            nodes.append([int(m[1]) - 1, html.unescape(title[1]).strip() if title else '', []])
            open_.append(len(nodes) - 1)
        elif open_:
            open_.pop()
    out = []
    for depth, title, parts in nodes:
        markup = ''.join(parts)
        if not title:
            heading = re.search(r'<h[1-6]\b[^>]*>(.*?)</h[1-6]>', markup, re.S | re.I)
            title = re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', '', heading[1]))).strip() if heading else 'Untitled'
        out.append((depth, re.sub(r'\s+', ' ', title), markup))
    return out


# Philo's modern reprint, which CCEL's edition follows, numbered each treatise's chapters with
# headings of its own ("Worse.I") and added notes naming Yonge's titles and its reordering.
PHILO_CODE = re.compile(r'<h[1-6]\b[^>]*>\s*[A-Za-z0-9 ]+\.[IVXLC]+\s*</h[1-6]>', re.I)
PHILO_EDITOR = re.compile(r'<note\b[^>]*>(?:(?!</note>).)*\b(?:Yonge|Loeb|Cohn-Wendland)\b(?:(?!</note>).)*</note>', re.S)


def read_philo(path):
    """Yonge's Philo from CCEL's ThML: each treatise titled by its heading ("On the Creation"; the
    divisions carry short codes), the reprint's chapter codes and its editor's notes left out,
    Yonge's own notes and the Scripture references kept; the treatises under "Treatises"."""
    out = []
    for depth, title, markup in read_thml(path):
        markup = PHILO_CODE.sub('', PHILO_EDITOR.sub('', markup))
        heading = re.search(r'<h[1-6]\b[^>]*>(.*?)</h[1-6]>', markup, re.S)
        if heading and (depth == 1 or title.startswith('Appendix') or title == 'Questions and Answers on Genesis'):
            words = htmlbooks.nice_title(re.sub(r'<note\b.*?</note>', '', heading[1], flags=re.S))
            markup = markup.replace(heading[0], '', 1)
            if words.lower() == 'appendices':  # "Appendices", then the treatise's own heading
                second = re.search(r'<h[1-6]\b[^>]*>(.*?)</h[1-6]>', markup, re.S)
                if second:
                    words = htmlbooks.nice_title(second[1])
                    markup = markup.replace(second[0], '', 1)
            if re.fullmatch(r'Book \d+', words) and out:  # "On Dreams", then "Book 2"
                words = f'{out[-1][1]}, {words}'
            title = words.rstrip('—–-, ') or title
        if title == 'Subjects':
            title, markup = 'Treatises', ''
        out.append((depth, title, markup))
    return out


CHAPTER_ONLY = re.compile(r'chapter\s+([IVXLC]+|\d+)\.?', re.I)
VERSE_START = re.compile(r'<p\b[^>]*>\s*(?:<[^>]+>\s*)*Ver(?:se)?\.?\s*(\d{1,3}(?:\s*[,\-–]\s*\d{1,3})*)\s*(?:</scripRef>)?\s*\.', re.I)


VERSE_LABEL = re.compile(r'(<p\b[^>]*>\s*(?:<[^>]+>\s*)*)(Ver(?:se)?\.?\s*(\d{1,3})(?:\s*[,\-–]\s*(\d{1,3}))*)(?=\s*\.)', re.I)
EXPOUNDED_EPISTLES = {'james': 'Jas', 'jude': 'Jude'}


def linked_verses(markup, trail):
    """In an exposition of James or Jude verse by verse (Manton's), each "Ver. 5." starting a
    paragraph linked to the verse it opens, so the section is found by that verse: CCEL marks up
    the references the text cites, not the verses it expounds."""
    epistle = next((EXPOUNDED_EPISTLES[m[1].lower()] for t in trail for m in [re.search(r'epistle of (james|jude)\b', t, re.I)] if m),
                   None)
    if not epistle:
        return markup
    chapter = 1
    if epistle == 'Jas':
        numbered = [CHAPTER_ONLY.fullmatch(t.strip()) for t in trail]
        numbered = [m[1] for m in numbered if m]
        if not numbered:
            return markup
        chapter = int(numbered[-1]) if numbered[-1].isdigit() else roman(numbered[-1].lower())

    def link(m):
        first, last = m[3], m[4] or m[3]
        osis = f'Bible:{epistle}.{chapter}.{first}' + (f'-{epistle}.{chapter}.{last}' if last != first else '')
        return f'{m[1]}<scripRef osisRef="{osis}">{m[2]}</scripRef>'
    return VERSE_LABEL.sub(link, markup)


def tidy_classic(nodes):
    """CCEL_CLASSICS' sections, titled as their books title them: a "Chapter I" whose heading goes on
    to the chapter's own title ("CHAPTER I / Acts 1:13 / "THEY WENT UP INTO AN UPPER ROOM."") takes
    it ("I. "They Went Up into an Upper Room""), a title in capitals ("VI. PRAYER AND TROUBLE
    (Continued)") is put in title case, and a printed contents page is left out (as "Contents"), with
    the "Prefatory Material" holding only that, and a half-title before the title page. A section expounding verse by verse ("Ver. 2. My
    brethren, count it all joy…", Manton's James) is parted at each verse ("Verse 2", "Verses 23, 24")
    when it marks three or more and holds no sections of its own, each "Ver. N" linked to its verse
    in James and Jude (linked_verses)."""
    out, trail = [], []
    for i, (depth, title, markup) in enumerate(nodes):
        trail = trail[:depth] + [title]
        markup = linked_verses(markup, trail)
        if re.fullmatch(r'(?:original )?table of contents\.?', title, re.I):
            title = 'Contents'
        later = nodes[i + 1:i + 3]
        if (re.fullmatch(r'prefatory material\.?', title, re.I) and later and later[0][0] == depth + 1
                and section_title(later[0][1]).lower() == 'contents' and (len(later) < 2 or later[1][0] <= depth)):
            title = 'Contents'
        if i == 0 and later and later[0][1].startswith('Title Page') and not title.startswith('Title Page'):
            continue  # a half-title before the title page (Manton's volume V: "THE / WORKS OF …", its council)
        bare = CHAPTER_ONLY.fullmatch(title)
        heading = re.search(r'<h[1-6]\b[^>]*>(.*?)</h[1-6]>', markup, re.S | re.I)
        if bare and heading:
            inner = re.sub(r'<note\b.*?</note>', '', heading[1], flags=re.S | re.I)
            lines = [' '.join(html.unescape(re.sub(r'<[^>]+>', ' ', line)).split())
                     for line in re.split(r'<br\b[^>]*>', inner, flags=re.I) if not REF.search(line)]
            lines = [line.strip(' .') for line in lines[1:] if line.strip(' .')]
            if lines:
                words = re.sub(r'[.,!]+(["”])$', r'\1', lines[-1])
                title = f'{bare[1]}. {title_case(words) if words.upper() == words else words}'
        numbered = re.match(r'((?:[IVXLC]+|\d+)\.\s+)?(.*)', title)
        head = re.match(r'([^(]*)(.*)', numbered[2])  # "PRAYER AND TROUBLE" then "(Continued)"
        letters = [c for c in head[1] if c.isalpha()]
        if len(letters) > 3 and sum(c.isupper() for c in letters) > 0.7 * len(letters):
            title = (numbered[1] or '') + title_case(head[1].strip()) + (' ' + head[2] if head[2] else '')
        verses = list(VERSE_START.finditer(markup))
        if len(verses) >= 3 and not (i + 1 < len(nodes) and nodes[i + 1][0] > depth):
            out.append((depth, title, markup[:verses[0].start()]))
            for k, m in enumerate(verses):
                numbers = re.sub(r'\s*([,\-–])\s*', lambda s: ', ' if s[1] == ',' else '–', m[1])
                out.append((depth + 1, f'Verse{"s" if re.search(r"[,–]", numbers) else ""} {numbers}',
                            markup[m.start():verses[k + 1].start() if k + 1 < len(verses) else len(markup)]))
            continue
        out.append((depth, title, markup))
    return out


def roman(numeral):
    total = 0
    for i, ch in enumerate(numeral):
        value = ROMAN[ch]
        total += -value if i + 1 < len(numeral) and ROMAN[numeral[i + 1]] > value else value
    return total


def verse_runs(text):
    """"2, 3" -> [(2, 3)], "3, 5-7, 8" -> [(3, 3), (5, 8)], "19 -25" -> [(19, 25)]: neighbouring
    verses joined into one run."""
    runs = []
    for part in text.split(','):
        bounds = [int(n) for n in re.findall(r'\d+', part)]
        if not bounds:
            continue
        a, b = bounds[0], max(bounds[-1], bounds[0])
        if runs and runs[-1][1] + 1 >= a >= runs[-1][0]:
            runs[-1] = (runs[-1][0], max(runs[-1][1], b))
        else:
            runs.append((a, b))
    return runs


def in_chapter(book, chapter, first, last, verses):
    """(book, start, finish) for verses of a chapter, cut to the chapter's end; None when the chapter
    hasn't the first verse. `verses` is {book: [verses in each chapter]} (or None: not checked)."""
    if verses is not None:
        chapters = verses.get(book) or []
        if not 1 <= chapter <= len(chapters) or not 1 <= first <= chapters[chapter - 1]:
            return None
        last = min(last, chapters[chapter - 1])
    return book, library.position(chapter, first), library.position(chapter, max(first, last))


def chapter_number(numeral, strict=False):
    """A chapter in Roman numerals as a number; the OCR's capital I for an l read as an l
    ("Ixxxiv" is 84, which must be a well-formed numeral). With `strict`, None for any numeral
    that isn't well formed."""
    if len(numeral) > 1 and numeral[0] == 'I' and numeral[1:].islower():
        numeral, strict = 'l' + numeral[1:], True
    numeral = numeral.lower()
    if strict and not STRICT_ROMAN.fullmatch(numeral):
        return None
    return roman(numeral)


class HebrewNumbering:
    """Verses numbered as the Hebrew Bible numbers them ("Is. ix. 5", "Mic. v. 1", Hengstenberg's),
    placed as NASB95 numbers them: `mapping` is library.hebrew_numbering's {(book, chapter, verse):
    (book, chapter, verse)}, for the verses whose numbers differ; `verses` the English chapters'
    lengths (library.kjv_counts), for the Hebrew chapters' lengths."""

    def __init__(self, mapping, verses=None):
        self.mapping = mapping
        self.lengths = {}
        for book, chapter, verse in mapping:
            self.lengths[(book, chapter)] = max(self.lengths.get((book, chapter), 0), verse)
        moved = set(mapping.values())
        for book, chapters in (verses or {}).items():
            for chapter, count in enumerate(chapters, 1):
                kept = next((v for v in range(count, 0, -1) if (book, chapter, v) not in moved and (book, chapter, v) not in mapping), 0)
                if kept:
                    self.lengths[(book, chapter)] = max(self.lengths.get((book, chapter), 0), kept)

    def place(self, book, chapter, first, last, verses=None):
        """(book, start, finish) for Hebrew-numbered verses of a chapter, as NASB95 numbers them;
        None when the chapter hasn't the first verse (or the verses are a psalm's title)."""
        count = self.lengths.get((book, chapter))
        if count is None or first > count:
            # A verse only the English chapter has ("Joel iii. 14", where the Hebrew's chapter iii. ends at 5)
            # is numbered as the English Bible numbers it.
            return in_chapter(book, chapter, first, last, verses)
        if first < 1:
            return None
        last = min(max(first, last), count)

        def at(v):
            c, w = self.mapping.get((book, chapter, v), (book, chapter, v))[1:]
            if w < 1 and (book, chapter, v + 1) not in self.mapping:
                return chapter, v  # a title in verse 1 in both numberings (Ps. lxxiv. 1), the next verse unmoved
            return c, w
        while at(first)[1] < 1 and first < last:  # a psalm's title, verse 1 in Hebrew
            first += 1
        (c1, v1), (c2, v2) = at(first), at(last)
        if v1 < 1 or v2 < 1:
            return None
        return book, library.position(c1, v1), library.position(c2, v2)


class RefContext:
    """How a book writes its references, for written_refs and blocks_of (REF_STYLES): its own
    abbreviations and the OCR's steady misreadings of books' names (`aliases`, {'ez': 'Ezek'});
    verses numbered as the Hebrew Bible numbers them (`hebrew`, a HebrewNumbering); and, with
    `expository`, a "ver. 5" that is in the passage a section expounds unless it follows a
    citation closely (in the same sentence, and not "ver. 9 here"). `passage` is that passage,
    (book, first chapter, first verse, last chapter, last verse) or (book, None, …) for a book
    alone, from the section's titles: a chapter cited without its book ("chap. xi. 6") is the
    book's, and a "Ver. 5." the passage's. `chapter` is the chapter a section has reached (a
    paragraph opening "Chap. liii. 1." moves it, and so do `cues`, [(words opening a paragraph,
    chapter)]). With `whole`, a whole chapter in Roman numerals ("Ps. xxii.") is read too."""

    def __init__(self, aliases=None, hebrew=None, expository=False, passage=None, cues=(), whole=False):
        self.aliases, self.hebrew, self.expository, self.whole = aliases or {}, hebrew, expository, whole
        self.passage, self.cues, self.chapter = passage, list(cues), None

    def place(self, book, chapter, first, last, verses):
        if self.hebrew is not None:
            return self.hebrew.place(book, chapter, first, last, verses)
        return in_chapter(book, chapter, first, last, verses)

    def chapters(self, book, chapter, last, verses):
        """Whole chapters (a book's chapter `chapter` to `last`), numbered as the book numbers them."""
        a, b = self.place(book, chapter, 1, 999, verses), self.place(book, last, 1, 999, verses)
        return (book, a[1], b[2]) if a and b else None

    def verse_chapter(self, verse):
        """(book, chapter) of the passage a "Ver. 5." is in: the chapter reached, or the one a passage
        over two chapters ("lii. 13-liii. 12") has that verse in; None without a chapter."""
        if not self.passage or not self.passage[0] or self.passage[1] is None:
            return None
        book, c1, v1, c2, v2 = self.passage
        if self.chapter is not None:
            return book, self.chapter
        if c2 == c1 + 1 and v1 > 1:
            return (book, c1) if verse >= v1 else (book, c2) if verse <= v2 else None
        return (book, c1) if c2 - c1 < 4 else None  # not "Chapters XL.-LXVI"'s, till a chapter is reached

    def own(self, verses):
        """The passage itself, (book, start, finish), when it is a few chapters at most; else None."""
        if not self.passage or self.passage[1] is None:
            return None
        book, c1, v1, c2, v2 = self.passage
        if c2 - c1 > 2:
            return None
        a, b = self.place(book, c1, v1, 999 if c2 > c1 else v2, verses), self.place(book, c2, 1 if c2 > c1 else v1, v2, verses)
        return (book, a[1], b[2]) if a and b else None

    def moved(self, words):
        """A paragraph or heading opening with its chapter ("Chap. liii. 1.") or a cue moves the
        chapter the section has reached (within its passage's chapters)."""
        if not self.passage or self.passage[1] is None:
            return
        for cue, chapter in self.cues:
            if re.match(cue, words):
                self.chapter = chapter
                return
        m = re.match(r'\s*(?:(?:On|In)\s+)?' + CHAP.pattern, words)
        if m:
            chapter = chapter_number(m['ch'], strict=True)
            if chapter and self.passage[1] <= chapter <= self.passage[3]:
                self.chapter = chapter

    def near(self, text, end, start, after):
        """Whether a "ver. 5" (text[start:after]) follows the citation ending at `end` closely."""
        # A citation in brackets closed before the "ver." ("(Ps. li. 9) … ver. 14") is left behind; the
        # English verse put after one ("Mic. v. 1 (2), comp. ver. 3") isn't a bracket.
        if start - end > 60 or re.match(r'\s*here\b', text[after:]) or \
                ')' in re.sub(r'[(\[]\s*\d{1,3}\s*[)\]]', '', text[end:start]):
            return False
        gap = text[end:start + 1]
        for m in re.finditer(r'([A-Za-z]*|\d*)[.!?]["”’)\]]*\s*(?:--|—)?\s*["“‘(]?(?=[A-Z])', gap):
            word = m[1].lower()
            if word in NOT_A_STOP or (word and not word.isdigit() and STRICT_ROMAN.fullmatch(word)):
                continue
            return False
        return True

    def named_book(self, text, start, counts):
        """A book named just before a book-less "chap. xii." ("Zechariah, chap. xii.", "Zechariah (in
        chap. ix."), else None: "chap." alone is a chapter of the book expounded."""
        named = re.search(r'((?:[1-3]\s?)?[A-Z][a-z]{2,})\.?[\s,(]*(?:in\s+|at\s+)?$', text[max(0, start - 30):start])
        if not named:
            return None
        name = named[1]
        book = find_book(name, counts, exact=True) or (find_book(name, counts) if ref_key(name) in ALIAS_INDEX else None)
        return book[0] if book else None


def written_refs(text, counts, verses=None, default=None, expounds=None, context=None):
    """References written out: "Rom. iii. 20" and "1 Pet. v. 1-5" (a chapter in Roman numerals),
    "Jude 4", "Mark 1:16", and "(ver. 3)": in `expounds` (book, chapter), the psalm a section
    expounds, else in the chapter cited just before, else in `default`. Neighbouring verses of a
    list are one reference ("Mal. iv. 2, 3" is 2–3), and a list goes on in the same book ("Gen. 30.
    27, 31. 49", "Rev. vii. 4-17, xii. 14"); with `verses`, a verse the chapter hasn't is dropped.
    `context` (a RefContext) is how the book writes them: its abbreviations, verses numbered as
    the Hebrew Bible numbers them, the passage a section expounds."""
    found, previous, pos, end = [], None, 0, 0
    seen = []  # the chapters cited, in order
    ctx = context
    place_in = ctx.place if ctx else in_chapter
    chapters_here = bool(ctx and ctx.passage)

    def go_on(m, book, figures):
        """The pairs after a citation in the same book ("…, 31. 49", "…, xii. 14"); where they end."""
        nonlocal previous
        at = m.end()
        pattern = NEXT_FIGURES if figures else NEXT_ROMAN
        while (n := pattern.match(text, at)):
            if figures:
                chapter = int(n['ch'])
            else:
                chapter = None if n['ch'].lower() in ('v', 'c', 'l') else chapter_number(n['ch'], strict=True)
            if not chapter:
                break
            previous, at = (book, chapter), n.end()
            for a, b in verse_runs(n['vs']):
                r = place_in(book, chapter, a, b, verses)
                if r:
                    found.append(r)
        return at

    while True:
        if previous and (not seen or seen[-1] != previous):
            seen.append(previous)
        m = WRITTEN.search(text, pos)
        c = CHAP.search(text, pos) if chapters_here else None
        w = ROMAN_WHOLE.search(text, pos) if ctx and ctx.whole else None
        if w and (not m or w.start() < m.start()) and (not c or w.start() < c.start()):
            # "Ps. xxii.", "Ps. ii., xlv., cx.": whole chapters.
            pos = w.start() + 1
            name = re.sub(r'^(I{1,3})\s?(?=[A-Z])', lambda r: f'{len(r[1])} ', w['name'])
            name = ctx.aliases.get(name.lower(), name)
            parsed = parse_reference(f'{name} 1:1', counts)
            if not parsed or 'ref' not in parsed:
                continue
            book, at, n, took = parsed['ref']['book'], w.end(), w, False
            while n:
                chapter = chapter_number(n['ch'], strict=True)
                known = chapter and (verses is None or 1 <= chapter <= len(verses.get(book) or []) or
                                     ctx.hebrew is not None and (book, chapter) in ctx.hebrew.lengths)
                if not known:
                    break
                r = ctx.chapters(book, chapter, chapter, verses)
                if r:
                    found.append(r)
                if ctx.expository:
                    # Elsewhere a "ver. 36" after it stays in the chapter cited before ("John v. 37 … as well
                    # as Is. vi. … ver. 36"); an exposition places its verses itself (seen, below).
                    previous = (book, chapter)
                at, took = n.end(), True
                n = NEXT_WHOLE.match(text, at)
            if took:
                pos = end = at
            continue
        if c and (not m or c.start() <= m.start()):
            # "chap. xi. 6-9", "chaps. i.-iii.": in the book named just before, else the passage's.
            pos = c.start() + 1
            chapter = chapter_number(c['ch'], strict=True)
            last = chapter_number(c['cto'] or c['cand'], strict=True) if c['cto'] or c['cand'] else chapter
            book = ctx.named_book(text, c.start(), counts) or ctx.passage[0]
            if not chapter or not last or not book:
                continue
            if c['vs']:
                for a, b in verse_runs(c['vs']):
                    r = place_in(book, chapter, a, b, verses)
                    if r:
                        found.append(r)
                previous, end = (book, chapter), c.end()
                before = re.sub(r'(?:--|—|["”’)\]])+$', '', text[max(0, c.start() - 12):c.start()].rstrip()).rstrip()
                if book == ctx.passage[0] and ctx.passage[1] is not None and ctx.passage[1] <= chapter <= ctx.passage[3] and \
                        (c.start() < 12 and not before or before[-1:] in ('.', ':', ';', '!', '?') and
                         not (re.search(r'\b([A-Za-z]+)\.$', before) or [0, ''])[1].lower() in NOT_A_STOP):
                    ctx.chapter = chapter  # a lemma opening a sentence ("… at hand. Chap. lii. 1-6: As the Lord")
                pos = end = go_on(c, book, False)
            elif not text.startswith('.', c.end('cto') if c['cto'] else c.end('cand') if c['cand'] else c.end('ch')):
                continue  # a whole chapter only as "chap. iv." ("this chapter I" isn't one)
            else:
                r = ctx.chapters(book, chapter, max(chapter, last), verses)
                if r:
                    found.append(r)
                previous, pos, end = (book, chapter), c.end(), c.end()
            continue
        if not m:
            break
        # A match that isn't a reference ("Comp. 1" before "1 Tim. v. 21") gives up only its first
        # character, so a reference starting inside it is still read.
        pos = m.start() + 1
        if m['name'] or m['aname']:
            name = re.sub(r'^(I{1,3})\s?(?=[A-Z])', lambda r: f'{len(r[1])} ', m['name'] or m['aname'])  # "II Cor.", not "Isa."
            if ctx and ctx.aliases:
                name = ctx.aliases.get(name.lower(), name)
            spans = m['vs'] or m['avs']
            if m['name']:
                if m['sep'] == ',' and not text.startswith('.', m.end('ch')):
                    continue  # "Ps, xxxvi. 7" only with the chapter's full stop
                chapter = chapter_number(m['ch'])
                if chapter is None:
                    continue
            else:
                chapter = int(m['ach'])
            if ctx and ctx.hebrew is not None:
                # Its chapters may be more than NASB95's (Joel iv. 18 is Joel 3:18), so only the book is checked here.
                parsed = parse_reference(f'{name} 1:1', counts)
                if not parsed or 'ref' not in parsed:
                    continue
                place = (parsed['ref']['book'], chapter)
                if verses is not None and not (1 <= chapter <= len(verses.get(place[0]) or []) or place in ctx.hebrew.lengths):
                    continue
            else:
                parsed = parse_reference(f'{name} {chapter}:{verse_runs(spans)[0][0]}', counts)
                if not parsed or 'verse' not in parsed.get('ref', {}):
                    continue
                place = (parsed['ref']['book'], parsed['ref']['chapter'])
        elif m['wname']:
            name = re.sub(r'^(I{1,3})\s?(?=[A-Z])', lambda r: f'{len(r[1])} ', m['wname'])
            if ctx and ctx.aliases:
                name = ctx.aliases.get(name.lower(), name)
            parsed = parse_reference(f'{name} {m["wch"]}', counts)
            if not parsed or 'ref' not in parsed or 'verse' in parsed['ref']:
                continue
            book, chapter = parsed['ref']['book'], parsed['ref']['chapter']
            last = max(chapter, int(m['wto'] or chapter))
            chapters = len((verses or {}).get(book) or []) if verses is not None else None
            if chapters is not None and not 1 <= chapter <= chapters:
                continue
            last = min(last, chapters) if chapters else last
            previous, pos, end = (book, chapter), m.end(), m.end()
            r = ctx.chapters(book, chapter, last, verses) if ctx and ctx.hebrew is not None else \
                (book, library.position(chapter, 1), library.position(last, 999))
            if r:
                found.append(r)
            continue
        elif m['one']:
            parsed = parse_reference(f'{m["one"]} 1:1', counts)
            if not parsed or 'ref' not in parsed:
                continue
            place, spans = (parsed['ref']['book'], 1), m['ovs']
        else:
            spans = m['cvs']
            if expounds:
                place = expounds
            elif ctx and ctx.expository and ctx.passage:
                # Close after a citation, or after its book is named again ("It is the passage in Proverbs
                # only … Ver. 18."), in its chapter; else in the passage the section expounds (its chapter
                # unknown, in the chapter cited just before, as elsewhere).
                first = verse_runs(spans)[0][0]
                close = previous and (ctx.near(text, end, m.start(), m.end()) or
                                      re.search(r'\bib(?:id)?\.,?\s*$', text[max(0, m.start() - 8):m.start()]) or
                                      previous[0] != ctx.passage[0] and re.search(rf'\b{re.escape(previous[0])}\b', text[end:m.start()]))
                place = previous if close else ctx.verse_chapter(first)
                if place is None:
                    place = previous
                elif not place_in(*place, first, first, verses):
                    # Not a verse of that chapter: the chapter cited latest that has it ("… Gen. xlix. … Ver. 38—" John v.'s).
                    place = next((p for p in reversed(seen) if p != place and place_in(*p, first, first, verses)), None)
            elif m['cont'].lower() == 'vers':
                # "(vers. 9, 10)" only where the section's passage is known (above). Read from the citation before
                # it, 4 in 20 were wrong in the older books (Kelly quoting James 1 after citing Luke 18), and half of
                # those from the heading's chapter (his notes on a whole epistle under "1 Corinthians 1").
                place = None
            else:
                place = previous or default
            if not place:
                continue
        previous, pos, end = place, m.end(), m.end()
        for a, b in verse_runs(spans):
            r = place_in(*place, a, b, verses)
            if r:
                found.append(r)
        if m['name'] or m['aname']:
            pos = end = go_on(m, place[0], bool(m['aname']))
    for book, start, finish in library.passage_list(text, counts):
        chapter, first = library.unposition(start)
        r = place_in(book, chapter, first, library.unposition(finish)[1], verses)
        if r:
            found.append(r)
    return found


def expounded(titles):
    """(Psalms, n) for a section under a psalm's title ("Psalm XXII"), else None."""
    for title in reversed(titles):
        m = PSALM_TITLE.match(title)
        if m:
            n = int(m[1]) if m[1].isdigit() else roman(m[1].lower())
            return ('Psalms', n) if 1 <= n <= 150 else None
    return None


TITLE_NAME = re.compile(r'((?:[1-3]\.?\s?)?[A-Z][a-z]+)\.?')
TITLE_CHAPTERS = re.compile(r'[\s.,]*(?:(?:on\s+)?chap(?:ter)?s?\.?\s*)?(?P<c1>[ivxlc]+)\b\.?(?:\s*(?P<v1>\d{1,3})\.?)?'
                            r'(?:\s*(?:[-–]|,|\band\b|(?<=\.)(?=\s))\s*(?:(?P<c2>[ivxlc]+)\b\.?)?(?:\s*(?P<v2>\d{1,3}))?)?', re.I)


def title_passage(title, counts):
    """(book, chapters) a title names, either None: "(Gen. ix. 18-27.)" is ('Genesis', (9, 18, 9, 27)),
    "The Prophet Hosea" ('Hosea', None), "Chapters LII. 13-LIII. 12" (None, (52, 13, 53, 12)), "Chap.
    I.-II. 3 (II. 1)" (None, (1, 1, 2, 3)): its first chapters only, a whole chapter to verse 999."""
    title = re.sub(r'(?<=[\s\-–])l(?=[.\d])', '1', title)  # the e-text's "XIII. l.-XIV." and "14-l7"
    title = re.sub(r'(?<=[IVXLCivxlc]),\s*(?=\d)', '. ', title)  # "Chap. III, 14-17"
    book, at = None, None
    for m in TITLE_NAME.finditer(title):
        name = re.sub(r'^([1-3])\.?\s?', r'\1 ', m[1])
        bare = re.sub(r'^\d ', '', name)
        found = find_book(name, counts, exact=True) or (find_book(name, counts) if ref_key(name) in ALIAS_INDEX or len(bare) >= 4 else None)
        if found and len(bare) >= 3:
            book, at = found, m.end()
            break
    if book is None:
        keyword = re.search(r'\bchap(?:ter)?s?\b\.?\s*(?=[ivxlc]+\b)', title, re.I)
        at = keyword.start() if keyword else None
    m = TITLE_CHAPTERS.match(title, at) if at is not None else None
    chapters = None
    if m and STRICT_ROMAN.fullmatch(m['c1'].lower()) and (not m['c2'] or STRICT_ROMAN.fullmatch(m['c2'].lower())):
        c1 = roman(m['c1'].lower())
        c2 = roman(m['c2'].lower()) if m['c2'] else c1
        v1 = int(m['v1']) if m['v1'] else 1
        v2 = int(m['v2']) if m['v2'] else (999 if m['c2'] or not m['v1'] else v1)
        chapters = (c1, v1, c2, v2) if (c2, v2) >= (c1, v1) else (c1, v1, c1, 999)
    elif book and book[1] == 1:
        chapters = (1, 1, 1, 999)  # "The Prophecy of Obadiah"
    return (book[0] if book else None), chapters


def section_passage(titles, counts, style):
    """The passage a section of an exposition expounds (RefContext.passage), its cues, and whether its own
    title names it: the book of the innermost title naming one, the chapters of the innermost giving
    them (a book's `passages` naming it in their place: a title, or (a title, False) when the section
    only discusses it), and the book's `cues` for its title."""
    overrides, book, chapters, own = style.get('passages', {}), None, None, False
    for depth, title in enumerate(reversed(titles)):
        named = overrides.get(title, title)
        if named == '':
            break  # a section about no one passage, nor anything under it
        mine = not isinstance(named, tuple) or named[1]
        b, c = title_passage(named[0] if isinstance(named, tuple) else named, counts)
        if c and chapters is None:
            chapters, own = c, depth == 0 and mine
            if b:
                book = book or b
        if b and book is None:
            book = b
        if book and chapters:
            break
    if not book:
        return None, (), False
    cues = style.get('cues', {}).get(titles[-1], ()) if titles else ()
    return (book, *(chapters or (None, None, None, None))), cues, own


def father_of(titles):
    """Which writer a section of the Fathers is by, from the titles above it (the volume's first);
    None for the editors' own sections."""
    if len(titles) < 2 or not titles[0].startswith(('Ante-Nicene', 'Nicene')):
        return None
    volume, top = titles[0], titles[1]
    if EDITORIAL.match(top):
        return None
    if top in ('Rules of Faith', 'More Fathers'):
        if len(titles) < 3 or EDITORIAL.match(titles[2]):
            return None
        name = re.sub(r'\s+(?:About\s+)?AD\s+\d+$', '', titles[2])
        return FATHER_NAMES.get(name, name)
    m = re.match(r'Nicene and Post-Nicene Fathers, first series, volume (\d+)$', volume)
    if m:
        return 'Augustine of Hippo' if int(m[1]) <= 8 else 'John Chrysostom'
    if volume == 'Nicene and Post-Nicene Fathers, second series, volume 14':
        return 'The seven ecumenical councils'
    if top == 'Ephraim and Aphrahat' and len(titles) > 2:
        return 'Aphrahat the Persian Sage' if 'aphrahat' in titles[2].lower() else 'Ephrem the Syrian'
    return FATHER_IN_VOLUME.get((volume, top)) or FATHER_NAMES.get(top, top)


def title_case(text):
    """A heading in capitals as a title: small words lower case after the first, Roman numerals kept."""
    words = text.lower().split(' ')
    out = []
    for i, w in enumerate(words):
        bare = w.strip('.,:;()[]')
        if re.fullmatch(r'[ivxlc]+', bare) and bare not in ('i',) or bare == 'i' and i > 0 and words[i - 1].strip('.,:;') in ('chapter', 'book', 'part', 'section', 'volume'):
            out.append(w.upper())
        elif i and bare in SMALL_WORDS and not re.search(r'[.:\-–—]$', words[i - 1]):
            out.append(w)
        else:
            out.append(re.sub(r'^([^A-Za-z]*)([a-z])', lambda m: m[1] + m[2].upper(), w))  # "(four" -> "(Four"
    return ' '.join(out)


def section_title(name):
    """A node's name as a title: underscores as spaces, the Fathers' volume codes spelt out,
    a heading in capitals in title case."""
    m = re.fullmatch(r'(ANF|NPNF[12])(\d\d|Extras)', name)
    if m:
        series = FATHERS_SERIES[m[1]]
        return f'{series}, more' if m[2] == 'Extras' else f'{series}, volume {int(m[2])}'
    title = re.sub(r'\s+', ' ', name.replace('_', ' ')).strip().rstrip('.')
    if title.isupper() and len(title) > 3:
        title = title_case(title)
    return title


# Modules whose sections are all named by codes ("Fp Q22 A2": the Summa's First Part, Question 22,
# Article 2), titled from their headings instead.
CODED_TITLES = {'summa'}
SUMMA_CODE = re.compile(r'(?:Fp|Fs|Ss|Tp|Xp) Q(\d+)(?: A(\d+))?')


def coded_title(title, blocks):
    """A Summa section's title from its heading: "Question 22. The Providence of God (Four
    Articles)", "Article 2. Whether everything is subject to the providence of God?", "First Part"."""
    if not blocks or blocks[0]['t'] != 'h':
        return title
    heading = re.sub(r'\s+', ' ', ''.join(s if isinstance(s, str) else s.get('i') or s.get('r') or '' for s in blocks[0]['s'])).strip()
    if not heading:
        return title
    heading = re.sub(r'\s*\((?:[A-Z]{2}\b|QQ)[^)]*\)', '', heading).strip()  # "(FP: QQ 1-119)", "(QQ[2]-26)"
    if heading.isupper():
        heading = title_case(heading)
    m = SUMMA_CODE.fullmatch(title)
    if m and m[2]:
        return f'Article {m[2]}. {heading}'[:160]
    if m:
        return f'Question {m[1]}. {heading}'[:160]
    return heading[:160]


def better_title(title, blocks):
    """A module's code for a section ("C1", "S2", "Intro") replaced by the section's own heading."""
    if re.fullmatch(r'[A-Z]{1,2}\d{1,3}|Intro', title) and blocks and blocks[0]['t'] == 'h':
        heading = ''.join(s if isinstance(s, str) else s.get('i') or s.get('r') or '' for s in blocks[0]['s']).strip()
        if heading:
            head, sep, rest = heading.partition(':')
            if rest.strip().isupper():
                heading = f'{title_case(head) if head.isupper() else head}{sep} {title_case(rest.strip())}'
            elif heading.isupper():
                heading = title_case(heading)
            return heading[:120]
    return title


def shape(nodes, module_name=''):
    """The sections as (depth, title, markup) without what's left out, and without the wrapper
    levels some modules put everything under (Shaw's "Shaw › The Reformed Faith"): while the book
    has one top-level section holding the rest, its own text becomes a title page and its
    sections move up a level."""
    nodes = [(d, section_title(n), t) for d, n, t in nodes]
    pages = []
    while True:
        top = [i for i, (d, _, _) in enumerate(nodes) if d == 0]
        if len(top) != 1 or len(nodes) < 2 or nodes[1][0] != 1:
            break
        _, title, text = nodes[0]
        if sword.plain(text).strip():
            pages.append((0, title if pages else 'Title page', text))
        nodes = [(d - 1, n, t) for d, n, t in nodes[1:]]
    nodes = pages + nodes
    out, skip_below = [], None
    for depth, title, text in nodes:
        if skip_below is not None and depth > skip_below:
            continue
        skip_below = None
        if LEFT_OUT.match(title):
            skip_below = depth
            continue
        if module_name and title.lower() == module_name.lower():
            title = 'Title page'
        out.append((depth, title, text))
    return out


def restore_wording(markup):
    """Owen's archaic words back where the module modernized them, keeping the modern word's
    capital: "in that<note n="therein">…" is "therein", "has<note n="hath">…" is "hath"."""
    def put_back(m):
        before, gap, modern, original = m[1], m[2], m[3], m[4]
        if before and original.lower() in TWO_WORDS and before.lower() in PREPOSITIONS:
            first = before
            replaced = ''
        else:
            first = modern
            replaced = (before + gap) if before else ''
        word = original[0].upper() + original[1:] if first[:1].isupper() else original
        return replaced + word
    return MODERNIZED.sub(put_back, markup)


REF = re.compile(r'<(scripRef|reference)\b([^>]*)>(.*?)</\1>', re.S | re.I)
BLOCK = re.compile(r'<(p|h[1-6]|title|l|lg|li|item|blockquote|div)\b([^>]*?)(/?)>|</(p|h[1-6]|title|l|lg|li|item|blockquote|div)>', re.I)


def reference(attrs, label, counts):
    """(book, start, finish) a reference element points at: its osisRef, else its passage."""
    osis = re.search(r'osisRef="([^"]+)"', attrs)
    if osis:
        for part in osis[1].split():
            # CCEL names the version in some: "Bible.kjv:John.5.39".
            found = library.osis_range(re.sub(r'Bible\.\w+:', 'Bible:', part))
            if found:
                return found
    passage = re.search(r'passage="([^"]+)"', attrs)
    text = passage[1] if passage else label
    if re.fullmatch(r'[1-3]?[A-Za-z]+\.\d+(?:\.\d+)?(?:-[1-3]?[A-Za-z]+\.\d+(?:\.\d+)?)?', text.strip()):
        return library.osis_range(text.strip())
    found = library.passage_list(text, counts) or written_refs(text, counts)
    return found[0] if found else None


def blocks_of(markup, counts, written=False, verses=None, expounds=None, notes=False, context=None):
    """A section's markup as (blocks, refs): blocks {'t': 'p'|'q'|'h', 's': spans} with spans as
    the sermons have them (text, {'i': italics}, {'r': label, 'b': book, 's': start, 'f':
    finish}); refs (book, start, finish, paragraph, in_a_note) for every reference, those in
    footnotes too (the notes themselves are left out of the text). With `written`, references
    written out are read as well, in the text and the notes (written_refs, checked against
    `verses`); a "(ver. 5)" is in `expounds` (book, chapter), else the chapter of the section's
    heading's first reference ("Homily XV. Matt. V. 1, 2."), else the one cited just before it.
    With `notes`, the footnotes are kept: "[1]" where each is, and the note itself, "[1] …", as an
    'n' block after the paragraph (its references still the paragraph's); and a table's rows
    are paragraphs, their cells parted by " | ". `context` (a RefContext) is how the book writes
    its references; a paragraph or heading opening with a chapter ("Chap. liii. 1.") moves the
    chapter its "Ver. 5." are in."""
    found = []
    shown = []  # with `notes`, each note's spans, by the number in its \x04 marker
    default = None
    if written and not expounds:
        heading = re.search(r'<(h[1-6]|title)\b[^>]*>(.*?)</\1>', markup, re.S | re.I)
        if heading:
            words = html.unescape(re.sub(r'<[^>]+>', ' ', re.sub(r'<note\b.*?</note>', '', heading[2], flags=re.S | re.I)))
            cited = written_refs(words, counts, verses)
            default = (cited[0][0], library.unposition(cited[0][1])[0]) if cited else None

    def mark(m, in_note):
        label = re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', '', m[3]))).strip()
        r = reference(m[2], label, counts)
        found.append((label, r, in_note))
        return f'\x03{len(found) - 1}\x03'

    reached = []  # with a context's passage: (where a block starts, the chapter reached there), for the notes

    def note(m):
        tokens = ''.join(re.findall(r'\x03\d+\x03', REF.sub(lambda r: mark(r, True), m[0])))
        if reached:
            context.chapter = next((chapter for at, chapter in reversed(reached) if at <= m.start()), None)
        if written:
            # The note's written references, besides those marked up (counted already).
            words = html.unescape(re.sub(r'<[^>]+>', ' ', REF.sub(' ', m[0])))
            for r in written_refs(words, counts, verses, default, expounds, context):
                found.append(('', r, True))
                tokens += f'\x03{len(found) - 1}\x03'
        if notes:
            shown.append(note_spans(m[0], counts))
            tokens = f'\x04{len(shown) - 1}\x04' + tokens
        return tokens

    if notes:
        markup = table_rows(markup)
    text = re.sub(r'<note\b[^>]*/>', '', markup)
    if written and context is not None and context.passage and '<note' in text.lower():
        # The notes are read before the blocks: the chapter each block opening moves to, first.
        starts = [0] + [b.end() for b in BLOCK.finditer(text)]
        for at in starts:
            words = re.sub(r'<note\b.*?(?:</note>|$)', '', text[at:at + 400], flags=re.S | re.I)
            context.moved(html.unescape(re.sub(r'<[^>]+>', '', words)))
            reached.append((at, context.chapter))
        context.chapter = None
    text = re.sub(r'<note\b.*?</note>', note, text, flags=re.S | re.I)
    if reached:
        context.chapter = None
    text = REF.sub(lambda m: mark(m, False), text)
    # Blocks: the markup between block-level tags, each kept with the kind it opened as.
    pieces, kind, pos = [], 'p', 0
    for m in BLOCK.finditer(text):
        pieces.append((kind, text[pos:m.start()]))
        pos = m.end()
        tag = (m[1] or m[4] or '').lower()
        if m[1] and not m[3]:
            kind = 'h' if tag.startswith('h') or tag == 'title' else 'q' if tag in ('l', 'lg') else 'p'
        else:
            kind = 'p'
    pieces.append((kind, text[pos:]))
    blocks, refs = [], []
    numbered = 0
    for kind, raw in pieces:
        if '<br' in raw.lower() and kind == 'p' and re.search(r'<br\b[^>]*>.*\S.*<br\b', raw, re.S | re.I):
            kind = 'q'
        spans = spans_of(raw, found, edges=notes)
        here = []  # this block's notes: (number, index in `shown`)
        if notes:
            def number(m):
                nonlocal numbered
                numbered += 1
                here.append((numbered, int(m[1])))
                return f'[{numbered}]'
            spans = [re.sub(r'\x04(\d+)\x04', number, s) if isinstance(s, str)
                     else {**s, 'i': re.sub(r'\x04(\d+)\x04', number, s['i'])} if isinstance(s, dict) and 'i' in s else s
                     for s in spans]
        visible = ''.join(s if isinstance(s, str) else s.get('i') or s.get('r') or '' for s in spans if not isinstance(s, int))
        tokens = [s for s in spans if isinstance(s, int)]
        if not re.sub(r'\[\d+\]', '', visible).strip():
            # A paragraph that is only a note's references: they belong to the paragraph before,
            # and so do its notes.
            for i in tokens:
                if found[i][1]:
                    refs.append((*found[i][1], max(0, len(blocks) - 1), 1))
            blocks.extend(note_block(n, shown[k]) for n, k in here)
            continue
        for s in spans:
            i = s if isinstance(s, int) else s.get('_ref') if isinstance(s, dict) else None
            if i is not None and found[i][1]:
                refs.append((*found[i][1], len(blocks), int(found[i][2])))
        if written:
            if context is not None:
                context.moved(visible)
            refs.extend((*r, len(blocks), 0) for r in written_refs(visible, counts, verses, default, expounds, context))
        spans = [strip_private(s) for s in spans if not isinstance(s, int)]
        if notes:
            spans = joined(spans)
        if kind == 'h':
            # A heading's footnote mark left a space before its full stop ("Chapter 1 .").
            spans = [re.sub(r'\s+([.,;:])', r'\1', s) if isinstance(s, str) else s for s in spans]
        blocks.append({'t': kind, 's': spans})
        blocks.extend(note_block(n, shown[k]) for n, k in here)
    return blocks, refs


def note_spans(markup, counts):
    """A footnote's words as spans (its references shown, and linked, but not counted again)."""
    inner = re.sub(r'^<note\b[^>]*>|</note>$', '', markup.strip(), flags=re.I)
    inner = re.sub(r'</?(?:p|div|blockquote|lg|l|li|item)\b[^>]*>|<br\b[^>]*/?>', ' ', inner, flags=re.I)
    mine = []

    def mark(m):
        label = re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', '', m[3]))).strip()
        mine.append((label, reference(m[2], label, counts), False))
        return f'\x03{len(mine) - 1}\x03'
    return joined([strip_private(s) for s in spans_of(REF.sub(mark, inner), mine, edges=True) if not isinstance(s, int)])


def joined(spans):
    """Neighbouring plain words as one span (a note's mark taken out leaves them apart)."""
    out = []
    for s in spans:
        if isinstance(s, str) and out and isinstance(out[-1], str):
            out[-1] += s
        else:
            out.append(s)
    return out


def note_block(number, spans):
    """A footnote as an 'n' block: "[1] " and its words."""
    spans = list(spans)
    if spans and isinstance(spans[0], str):
        return {'t': 'n', 's': [f'[{number}] {spans[0]}'] + spans[1:]}
    return {'t': 'n', 's': [f'[{number}] '] + spans}


def table_rows(markup):
    """A table's rows as paragraphs, cells parted by " | " (ThML and HTML alike)."""
    if '<t' not in markup.lower():
        return markup
    markup = re.sub(r'</t[dh]>\s*<t[dh]\b[^>]*>', ' | ', markup, flags=re.I)
    markup = re.sub(r'<tr\b[^>]*>', '<p>', markup, flags=re.I)
    markup = re.sub(r'</tr>', '</p>', markup, flags=re.I)
    return re.sub(r'</?(?:table|tbody|thead|tfoot|t[dh]|caption)\b[^>]*>', ' ', markup, flags=re.I)


def strip_private(span):
    return {k: v for k, v in span.items() if k != '_ref'} if isinstance(span, dict) else span


def spans_of(raw, found, edges=False):
    """A block's markup as spans; reference tokens become reference spans (or, from a note,
    bare ints that show nothing); an `<a data-out="https://…">` a web link ({'w': its words, 'u': the
    address}: a BibleProject episode's Listen link, lane listen-links; no other book writes one). The
    older books trim the first and last plain words; with `edges` (the books with their notes kept)
    only the block's own first and last."""
    out = []

    def add(item):
        if isinstance(item, str):
            if not item:
                return
            if out and isinstance(out[-1], str):
                out[-1] += item
                return
        out.append(item)

    def text(part):
        part = re.sub(r'<(?:br|lb)\b[^>]*/?>', '\x00', part, flags=re.I)
        part = re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', '', part)))
        return re.sub(r' ?\x00 ?', '\n', part)

    pattern = re.compile(r'\x03(\d+)\x03|<(i|em)\b[^>]*>(.*?)</\2>|<hi\b[^>]*type="italic"[^>]*>(.*?)</hi>'
                         r'|<a\b[^>]*\bdata-out="(https?://[^"]+)"[^>]*>(.*?)</a>', re.S | re.I)
    pos = 0
    for m in pattern.finditer(raw):
        add(text(raw[pos:m.start()]))
        pos = m.end()
        if m[1] is not None:
            i = int(m[1])
            label, r, in_note = found[i]
            if in_note:
                add(i)
            elif r and label:
                add({'r': label, 'b': r[0], 's': r[1], 'f': r[2], '_ref': i})
            else:
                add(label)
        elif m[5] is not None:
            words = text(m[6]).strip()
            add({'w': words, 'u': html.unescape(m[5])} if words else '')
        else:
            inner = re.sub(r'\x03(\d+)\x03', lambda t: found[int(t[1])][0] if not found[int(t[1])][2] else '', m[3] or m[4] or '')
            inner = text(inner)
            add({'i': inner} if inner.strip() else inner)
    add(text(raw[pos:]))
    if edges:
        # Only the block's own edges trimmed, so "were <i>disgusting</i>" keeps its space.
        shown = [i for i, s in enumerate(out) if isinstance(s, str) or isinstance(s, dict) and ('i' in s or 'w' in s)]
        if shown:
            first, last = shown[0], shown[-1]

            def trimmed(s, strip):
                if isinstance(s, str):
                    return strip(s)
                key = 'i' if 'i' in s else 'w'
                return {**s, key: strip(s[key])}
            out[first] = trimmed(out[first], str.lstrip)
            out[last] = trimmed(out[last], str.rstrip)
        return [s for s in out if s != '' and s != {'i': ''}]
    strings = [i for i, s in enumerate(out) if isinstance(s, str)]
    if strings:
        out[strings[0]] = out[strings[0]].lstrip()
        out[strings[-1]] = out[strings[-1]].rstrip()
    return [s for s in out if s != '']


def plain(blocks):
    return '\n'.join(''.join(s if isinstance(s, str) else s.get('i') or s.get('r') or '' for s in b['s']) for b in blocks)


# --------------------------------------------------------------------------------------- building

def counts_for(folder):
    """[(book, chapters)] for the reference parser."""
    counts = library.kjv_counts(folder)
    return [(b, len(counts[b]) if counts else 150) for b in BIBLE]


def build(home, folder, log=print):
    """Reads the downloaded book modules into books.sqlite3, replacing the old one only when done."""
    started = time.time()
    found = modules(folder)
    if not found:
        raise ValueError(f'No book modules in {Path(folder) / "SWORD" / "Books"}: run `python3 -m server.opendata` first')
    counts = counts_for(folder)
    verses = library.kjv_counts(folder)
    target = database(home)
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    done = False
    total = {'books': 0, 'sections': 0, 'refs': 0, 'words': 0}
    try:
        db.execute('PRAGMA page_size = 16384')
        db.executescript(SCHEMA)
        hebrew = hebrew_for(folder, verses, [entry for entry, _ in found])
        for order, (entry, path) in enumerate(found):
            added = insert_book(db, order, entry, path, counts, verses, log, hebrew=hebrew)
            for key in total:
                total[key] += added[key]
        db.executescript(INDEXES)
        db.executemany('INSERT INTO meta VALUES(?,?)', [('signature', signature(folder)), ('built_at', time.strftime('%Y-%m-%dT%H:%M:%S')),
                                                        ('counts', json.dumps(total))])
        db.execute("INSERT INTO sections_fts(sections_fts) VALUES('optimize')")
        db.execute('ANALYZE')
        db.commit()
        if shutil.disk_usage(temp.parent).free > 3 * temp.stat().st_size + 2e9:
            db.execute('VACUUM')
        done = True
    finally:
        db.close()
        if not done:
            temp.unlink(missing_ok=True)
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    log(f"Classic books: {total['books']} books, {total['sections']:,} sections, {total['refs']:,} references, "
        f"{target.stat().st_size / 1e6:.0f} MB in {time.time() - started:.0f} s")
    return total


def hebrew_for(folder, verses, entries):
    """A HebrewNumbering when one of these books' REF_STYLES numbers verses as the Hebrew Bible does, else None."""
    if not any(REF_STYLES.get(entry[0], {}).get('hebrew') for entry in entries):
        return None
    return HebrewNumbering(library.hebrew_numbering(Path(folder)), verses)


def section_context(style, titles, counts, hebrew):
    """A RefContext for a section of a book with REF_STYLES `style`, and whether it lists its own passage."""
    passage, cues, own = section_passage(titles, counts, style) if style.get('expository') else (None, (), False)
    context = RefContext(aliases=style.get('aliases'), hebrew=hebrew if style.get('hebrew') else None,
                         expository=bool(style.get('expository')), passage=passage, cues=cues, whole=bool(style.get('whole')))
    return context, own


def insert_book(db, order, entry, path, counts, verses, log=print, hebrew=None):
    """One book's sections, references and words into an open books database; its totals. `hebrew` is
    a HebrewNumbering (hebrew_for), for a book whose REF_STYLES numbers verses as the Hebrew Bible does."""
    bid, zip_name, title, author, written, group, licence = entry
    module_name = Path(zip_name).name if isinstance(zip_name, str) else ''
    sections = shape(read_module(path), module_name)
    parents, titles = [], []
    words = refs = 0
    style = REF_STYLES.get(bid) if bid in WRITTEN_REFS else None
    for i, (depth, name, markup) in enumerate(sections):
        if 'Auto-modernized' in markup:
            markup = restore_wording(markup)
        titles = titles[:depth] + [name]
        context, own = section_context(style, titles, counts, hebrew) if style else (None, False)
        blocks, cited = blocks_of(markup, counts, written=bid in WRITTEN_REFS, verses=verses, expounds=expounded(titles),
                                  notes=bid in NOTED, context=context)
        passage = context.own(verses) if own else None
        if passage and blocks:
            cited = [(*passage, 0, 0)] + cited  # the passage its title names
        name = coded_title(name, blocks) if bid in CODED_TITLES else better_title(name, blocks)
        parents = parents[:depth]
        parent = parents[-1] if parents else None
        n = len(plain(blocks).split())
        body = zlib.compress(json.dumps(blocks, ensure_ascii=False, separators=(',', ':')).encode(), 6) if blocks else None
        cur = db.execute('INSERT INTO sections(book,ord,parent,depth,title,body,words,children) VALUES(?,?,?,?,?,?,?,0)',
                         (bid, i, parent, depth, name, body, n))
        sid = cur.lastrowid
        if parent:
            db.execute('UPDATE sections SET children=children+1 WHERE id=?', (parent,))
        parents.append(sid)
        writer = father_of(titles) if bid == 'early-church-fathers' else None
        if writer:
            db.execute('INSERT INTO section_writers VALUES(?,?)', (sid, writer))
        # An index cites everything: it stays to read, but isn't listed as citing a passage.
        cited = [] if re.search(r'\bindex\b', name, re.I) else list(dict.fromkeys(cited))
        db.executemany('INSERT INTO section_refs VALUES(?,?,?,?,?,?)', [(sid, *r) for r in cited])
        if blocks:
            db.execute('INSERT INTO sections_fts(rowid,title,body) VALUES(?,?,?)', (sid, name, plain(blocks)))
        words += n
        refs += len(cited)
    db.execute('INSERT INTO books VALUES(?,?,?,?,?,?,?,?,?,?)',
               (bid, title, author, written, group, licence, order, len(sections), words, refs))
    log(f'{title} ({author}): {len(sections):,} sections, {words:,} words, {refs:,} references')
    return {'books': 1, 'sections': len(sections), 'refs': refs, 'words': words}


def add_one(home, folder, bid, log=print):
    """Adds one new book to books.sqlite3 in place (seconds, where a build takes minutes), when the
    database was current before the book's file and entry were added; otherwise builds it all. A book
    already in the database is built again with the rest (its rows can't be taken out of the
    contentless search index one by one). Returns the book's totals."""
    entry, path = next(((e, p) for e, p in modules(folder) if e[0] == bid), (None, None))
    if entry is None:
        raise ValueError(f'{bid}: no such book, or its file is missing')
    if not installed(home):
        build(home, folder, log)
        return None
    from server.ref_lock import reference_db_lock
    needs_rebuild = False
    with reference_db_lock(database(home), blocking=True):
        db = sqlite3.connect(database(home), timeout=30)  # connect() is read-only, for the readers
        try:
            if db.execute('SELECT 1 FROM books WHERE id=?', (bid,)).fetchone():
                needs_rebuild = True
            else:
                row = db.execute("SELECT value FROM meta WHERE key='signature'").fetchone()
                others = json.dumps([PARSER] + [[e[0], sum(p.stat().st_size for p in paths)] for e, paths in modules(folder) if e[0] != bid])
                if not row or row[0] != others:
                    log('The books were not up to date: building them all.')
                    needs_rebuild = True
                else:
                    order = db.execute('SELECT COALESCE(MAX(ord), -1) + 1 FROM books').fetchone()[0]
                    verses = library.kjv_counts(folder)
                    added = insert_book(db, order, entry, path, counts_for(folder), verses, log,
                                        hebrew=hebrew_for(folder, verses, [entry]))
                    counts = json.loads((db.execute("SELECT value FROM meta WHERE key='counts'").fetchone() or ['{}'])[0])
                    for key, value in added.items():
                        counts[key] = counts.get(key, 0) + value
                    db.executemany('INSERT OR REPLACE INTO meta VALUES(?,?)', [('signature', signature(folder)), ('counts', json.dumps(counts)),
                                                                               ('built_at', time.strftime('%Y-%m-%dT%H:%M:%S'))])
                    db.commit()
                    return added
        finally:
            try:
                db.close()
            except sqlite3.Error:
                pass
    if needs_rebuild:
        build(home, folder, log)
    return None


def refresh(home, folder, log=print, force=False):
    """Builds the database when it's missing or older than the downloads; False when nothing to do."""
    if force or stale(home, folder):
        build(home, folder, log)
        return True
    return False


# ------------------------------------------------------------------------------- reading it (for wol)

def for_passage(home, book, chapter, start, end, most=40):
    """The sections citing these verses, book by book: [{book, title, author, total, sections:
    [{id, title, path, para, writer}]}], the books in their order and each book's sections in
    reading order, up to `most` a book; `writer` is who wrote it, in the Fathers."""
    if not installed(home):
        return []
    first, last = library.position(chapter, start), library.position(chapter, end)
    db = connect(home)
    try:
        writers = has_writers(db)
        rows = db.execute(f'''SELECT r.section, MIN(r.para) AS para, s.title, s.book, s.ord, b.title AS book_title, b.author,
            {'w.writer' if writers else 'NULL'} AS writer
            FROM section_refs r JOIN sections s ON s.id=r.section JOIN books b ON b.id=s.book
            {'LEFT JOIN section_writers w ON w.section=r.section' if writers else ''}
            WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY r.section ORDER BY b.ord, s.ord''',
                          (book, last, first)).fetchall()
        out = []
        for r in rows:
            if not out or out[-1]['book'] != r['book']:
                out.append({'book': r['book'], 'title': r['book_title'], 'author': r['author'], 'total': 0, 'sections': []})
            out[-1]['total'] += 1
            if len(out[-1]['sections']) < most:
                out[-1]['sections'].append({'id': r['section'], 'title': r['title'], 'path': path_of(db, r['section']),
                                            'para': r['para'], 'writer': r['writer']})
        return out
    finally:
        db.close()


def has_writers(db):
    return db.execute("SELECT 1 FROM sqlite_master WHERE name='section_writers'").fetchone() is not None


def fathers(home, book, chapter, start, end, most=5):
    """The Fathers citing these verses, writer by writer, those citing them in most sections first:
    [{writer, total, sections: [{id, title, path, para}]}], each writer's sections in reading order."""
    if not installed(home):
        return []
    first, last = library.position(chapter, start), library.position(chapter, end)
    db = connect(home)
    try:
        if not has_writers(db):
            return []
        rows = db.execute('''SELECT r.section, MIN(r.para) AS para, s.title, w.writer FROM section_refs r
            JOIN sections s ON s.id=r.section JOIN section_writers w ON w.section=r.section
            WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY r.section ORDER BY s.ord''', (book, last, first)).fetchall()
        by = {}
        for r in rows:
            w = by.setdefault(r['writer'], {'writer': r['writer'], 'total': 0, 'sections': []})
            w['total'] += 1
            if len(w['sections']) < most:
                w['sections'].append({'id': r['section'], 'title': r['title'], 'path': path_of(db, r['section'])[1:], 'para': r['para']})
        return sorted(by.values(), key=lambda w: (-w['total'], w['writer']))
    finally:
        db.close()


def path_of(db, section):
    """The titles above a section, outermost first."""
    titles = []
    row = db.execute('SELECT parent FROM sections WHERE id=?', (section,)).fetchone()
    parent = row['parent'] if row else None
    while parent:
        r = db.execute('SELECT title, parent FROM sections WHERE id=?', (parent,)).fetchone()
        if not r:
            break
        titles.insert(0, r['title'])
        parent = r['parent']
    return titles


def section_text(home, section):
    """One section: its book, titles above it, and its paragraphs as plain text."""
    db = connect(home)
    try:
        row = db.execute('SELECT s.*, b.title AS book_title, b.author FROM sections s JOIN books b ON b.id=s.book WHERE s.id=?',
                         (section,)).fetchone()
        if not row:
            raise ValueError('No such section')
        blocks = json.loads(zlib.decompress(row['body'])) if row['body'] else []
        return {'id': row['id'], 'book': row['book'], 'book_title': row['book_title'], 'author': row['author'],
                'title': row['title'], 'path': path_of(db, section), 'text': plain(blocks)}
    finally:
        db.close()


def listing(home):
    """The books, in their order."""
    if not installed(home):
        return []
    db = connect(home)
    try:
        return [dict(r) for r in db.execute('SELECT id,title,author,written,grp,licence,sections,words,refs FROM books ORDER BY ord')]
    finally:
        db.close()


def search(home, text, limit=12):
    """Sections by their words ("a phrase" kept together), titles counting most, each with the
    start of its text."""
    from server import sermons
    match = sermons.fts_query(text)
    if not match or not installed(home):
        return []
    db = connect(home)
    try:
        out = []
        for r in db.execute('SELECT s.id, s.title, s.book, b.title AS book_title, b.author, s.body FROM sections_fts f '
                            'JOIN sections s ON s.id=f.rowid JOIN books b ON b.id=s.book WHERE sections_fts MATCH ? '
                            'ORDER BY bm25(sections_fts, 10.0, 1.0) LIMIT ?', (match, limit)):
            words = plain(json.loads(zlib.decompress(r['body']))) if r['body'] else ''
            out.append({'id': r['id'], 'title': r['title'], 'book': r['book'], 'book_title': r['book_title'], 'author': r['author'],
                        'path': path_of(db, r['id']), 'start': ' '.join(words.split())[:240]})
        return out
    finally:
        db.close()


def fetch(folder, log=print, pause=1.5):
    """Downloads the books' files that aren't there yet, one at a time with a pause between requests
    (STEM, CCEL and Gutenberg are shared), as server.opendata would but without the rest of the
    library; Faded Page's through its book's page, as a visitor gets it. A file that fails is
    reported and left for the next time."""
    import http.cookiejar
    import urllib.request
    from server.opendata import AGENT, get, save
    folder = Path(folder).expanduser()
    failed = []
    for name, url in DOWNLOADS.items():
        target = folder / name
        if target.exists():
            continue
        try:
            data = get(url)
        except Exception as error:
            failed.append(name)
            log(f'{name}: not downloaded ({error})')
            continue
        save(target, gzip.compress(data) if name.endswith('.gz') and not url.endswith('.gz') else data)
        log(f'{name}: {len(data) / 1e3:,.0f} KB')
        time.sleep(pause)
    for name, (page, link) in FADED_PAGE_FILES.items():
        target = folder / name
        if target.exists():
            continue
        opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
        opener.addheaders = [('User-Agent', AGENT)]
        try:
            opener.open(page, timeout=60).read()
            time.sleep(pause)
            data = opener.open(urllib.request.Request(link, headers={'Referer': page}), timeout=120).read()
        except Exception as error:
            failed.append(name)
            log(f'{name}: not downloaded ({error})')
            continue
        if b'Distributed Proofreaders Canada eBook' not in data[:5000]:
            failed.append(name)
            log(f'{name}: Faded Page sent its page about the book, not the book')
            continue
        save(target, data)
        log(f'{name}: {len(data) / 1e3:,.0f} KB')
    return failed


def main(argv=None):
    parser = argparse.ArgumentParser(description='Build the classic books database from the downloaded SWORD book modules.')
    parser.add_argument('folder', type=Path, help='the folder server.opendata downloaded to')
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--force', action='store_true', help='build again even if up to date')
    parser.add_argument('--fetch', action='store_true', help='download the books not yet downloaded first (nothing else)')
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    if args.fetch:
        fetch(args.folder, lambda line: print(line, flush=True))
    if not refresh(home, args.folder.expanduser(), lambda line: print(line, flush=True), force=args.force):
        print(f'{database(home)} is up to date.')
    return 0


# server.opendata downloads these with the rest: it adds them when it loads after this module, and
# this adds them when it loads first (each imports the other last).
from server import opendata as _opendata  # noqa: E402
_opendata.FILES.update(DOWNLOADS)


if __name__ == '__main__':
    sys.exit(main())

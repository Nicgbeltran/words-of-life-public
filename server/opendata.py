"""Downloads the open study library (translations, commentaries, topical indexes, confessions,
church fathers, devotionals and UBS dictionaries) into one folder, ready for `server.library` to
load. Everything here is public domain or openly licensed for this use; the licence of each is
in `SOURCES` and shown in the app beside what it provides.

    python3 -m server.opendata "$HOME/Downloads/Words of Life data"

Nothing is downloaded twice: a file already in the folder is kept, so an interrupted run can be
started again. Scripture and reference data never go into git.
"""
import argparse
import concurrent.futures
import gzip
import json
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

HELLOAO = 'https://bible.helloao.org/api'
AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'

# Translations from the Free Use Bible API (bible.helloao.org), which serves eBible.org's and
# berean.bible's texts as JSON. Each is public domain unless noted.
TRANSLATIONS = {
    'BSB': ('Berean Standard Bible', 'BSB', 'Public domain (berean.bible, dedicated 2023)'),
    'eng_kjv': ('King James Version', 'KJV', 'Public domain'),
    'eng_asv': ('American Standard Version (1901)', 'ASV', 'Public domain'),
    'ENGWEBP': ('World English Bible', 'WEB', 'Public domain'),
    'eng_ylt': ("Young's Literal Translation", 'YLT', 'Public domain'),
    'eng_lsv': ('Literal Standard Version', 'LSV', 'CC BY-SA 4.0 (Covenant Press)'),
    'eng_dby': ('Darby Translation', 'Darby', 'Public domain'),
    'eng_gnv': ('Geneva Bible (1599)', 'Geneva', 'Public domain'),
        'eng_jps': ('JPS Tanakh (1917)', 'JPS', 'Public domain'),
}

COMMENTARIES = ['tyndale', 'matthew-henry', 'jamieson-fausset-brown', 'john-gill', 'adam-clarke',
                'keil-delitzsch', 'john-calvin']

UBS = 'https://raw.githubusercontent.com/ubsicap/ubs-open-license/main/'
FILES = {
    # Topical indexes (public domain; CCEL's ThML editions).
    'CCEL/nave.xml': 'https://ccel.org/ccel/nave/bible.xml',
    'CCEL/torrey.xml': 'https://ccel.org/ccel/torrey/ttt.xml',
    # Daily devotional (public domain, 1865).
    'CCEL/morneve.xml': 'https://ccel.org/ccel/spurgeon/morneve.xml',
    # Church fathers by verse (public-domain dedication, with fair-use excerpts the loader leaves out).
    'ChurchFathers/commentaries.sqlite':
        'https://github.com/HistoricalChristianFaith/Commentaries-Database/releases/download/latest/commentaries.sqlite',
    # Creeds, confessions and catechisms with proof texts (Unlicense, except eight documents the loader leaves out).
    'Creeds/creeds.zip': 'https://codeload.github.com/NonlinearFruit/Creeds.json/zip/refs/heads/master',
    # United Bible Societies, CC BY-SA 4.0.
    'UBS/UBSGreekNTDic-v1.1-en.JSON': UBS + 'dictionaries/greek/JSON/UBSGreekNTDic-v1.1-en.JSON',
    'UBS/UBSGreekNTDicLexicalDomains-v1.1-en.JSON': UBS + 'dictionaries/greek/JSON/UBSGreekNTDicLexicalDomains-v1.1-en.JSON',
    'UBS/UBSHebrewDic-v0.9.4-en.JSON': UBS + 'dictionaries/hebrew/JSON/UBSHebrewDic-v0.9.4-en.JSON',
    'UBS/UBSHebrewDicLexicalDomains-v0.9.4-en.JSON': UBS + 'dictionaries/hebrew/JSON/UBSHebrewDicLexicalDomains-v0.9.4-en.JSON',
    'UBS/UBSHebrewDicContextualDomains-v0.9.4-en.JSON': UBS + 'dictionaries/hebrew/JSON/UBSHebrewDicContextualDomains-v0.9.4-en.JSON',
    'UBS/ParallelPassages.xml': UBS + 'parallel%20passages/ParallelPassages.xml',
    'UBS/FAUNA_1.1_en.xml': UBS + 'flora-fauna-realia/XML/FAUNA_1.1_en.xml',
    'UBS/FLORA_1.1_en.xml': UBS + 'flora-fauna-realia/XML/FLORA_1.1_en.xml',
    'UBS/REALIA_1.1_en.xml': UBS + 'flora-fauna-realia/XML/REALIA_1.1_en.xml',
}
# CrossWire SWORD modules, each "Public Domain" in its .conf: Treasury of David, Barnes' Notes,
# complete Matthew Henry and Adam Clarke, Wesley's Notes, Aquinas's Catena Aurea, Luther's
# commentary on selected passages, Daily Light, the ISBE (1915) and Smith's dictionary.
SWORD = 'https://www.crosswire.org/ftpmirror/pub/sword/packages/rawzip/'
for _module in ['TDavid', 'Barnes', 'MHC', 'Clarke', 'Wesley', 'Catena', 'Luther', 'Daily', 'ISBE', 'Smith']:
    FILES[f'SWORD/{_module}.zip'] = SWORD + f'{_module}.zip'
# More of CrossWire's commentaries (2026-10-05): Burkitt, Lightfoot's Talmud and Hebraica, the 1917
# Scofield notes, Johnson's People's New Testament, McGarvey's Fourfold Gospel, the Family Bible
# notes, the Geneva notes, Abbott's Illustrated New Testament ("Public Domain" in each .conf, the
# Family and Geneva notes stating none, being 1851 and 1599), and KingComments ("Copyrighted; Free
# non-commercial distribution").
for _module in ['Burkitt', 'Lightfoot', 'Scofield', 'PNT', 'TFG', 'Family', 'Geneva', 'Abbott', 'KingComments']:
    FILES[f'SWORD/{_module}.zip'] = SWORD + f'{_module}.zip'
# Dictionaries and topics (public domain): Easton's (1897), the American Tract Society's (1859),
# Hitchcock's Bible Names (1869), the Thompson Chain-Reference topics (1908); and from Xiphos,
# Vine's Expository Dictionary (1940, "published … without copyright").
for _module in ['Easton', 'AmTract', 'Hitchcock', 'TCR']:
    FILES[f'SWORD/{_module}.zip'] = SWORD + f'{_module}.zip'
FILES['SWORD/Xiphos/Vines.zip'] = 'http://ftp.xiphos.org/pub/xiphos/packages/Vines.zip'
# Greek lexicons keyed to Strong's: the Middle Liddell (CC BY-SA 4.0) and Dodson (public domain).
for _module in ['MLStrong', 'Dodson']:
    FILES[f'SWORD/{_module}.zip'] = SWORD + f'{_module}.zip'
# Xiphos's repository: Augustine's and Chrysostom's homilies in commentary form (public domain,
# from the Nicene and Post-Nicene Fathers) and Kretzmann's Popular Commentary (public domain; the
# Kretzmann Project's edition, "full permission to replicate and distribute … not altered").
for _module in ['Augustin', 'Chrysostom', 'Kretzmann']:
    FILES[f'SWORD/Xiphos/{_module}.zip'] = f'http://ftp.xiphos.org/pub/xiphos/packages/{_module}.zip'
# M'Cheyne's Bible reading calendar (1842, public domain), for a reading plan.
FILES['SWORD/Xiphos/mcheyne.zip'] = 'http://ftp.xiphos.org/pub/xiphos/packages/mcheyne.zip'
# Pictures and hymns (server/media.py): Doré's woodcuts by verse (public domain; Felix Just's scans,
# free for non-commercial use with credit), the American Bible Society's maps (1888) and the Smith
# Bible Atlas (1915), and the Open Hymnal (each hymn public domain or free to reproduce).
for _module in ['dorewoodcutscom', 'absmaps', 'smithatlas', 'openhymnal']:
    FILES[f'SWORD/Xiphos/{_module}.zip'] = f'http://ftp.xiphos.org/pub/xiphos/packages/{_module}.zip'
# OpenBible.info's Topical Bible (CC BY 4.0): its topics and their passages by readers' votes, updated weekly.
FILES['OpenBible/topic-scores.zip'] = 'https://a.openbible.info/data/topic-scores.zip'
# SermonIndex.net's SWORD modules of the public-domain commentaries on its site ("Free to copy and
# pass on"; each "Public Domain" in its .conf), the classics Logos gives free among them. Barnes's
# is read for the Old Testament only (server.library SWORD_OLD_TESTAMENT).
for _module in ['sibarnes', 'sipoole', 'siellicott', 'sicambridge', 'sipulpit', 'sieb', 'silange', 'sibenson',
                'sitrapp', 'sibi', 'simaclaren', 'sihomileticae', 'simorgan', 'siexpgr', 'sicamgreek', 'sialford',
                'sihmeyer', 'signomon', 'sihodge', 'siowenhebrews', 'sijblightfoot', 'sigodet', 'sieadie',
                'sipink', 'sidarbysyn', 'siwkelly', 'sichmnp', 'sinumbible', 'sihsmith', 'siannbible', 'siiron', 'sifbhole']:
    FILES[f'SWORD/SermonIndex/{_module}.zip'] = f'https://www.sermonindex.net/modules/sword/{_module}.zip'
# Classic books (server.books): CrossWire's and Xiphos's general-book modules of public-domain
# works, each "Public Domain" in its .conf except the Training of the Twelve and the Fathers ("GPL";
# their texts are public domain).
for _module in ['Institutes', 'JEAffections', 'Orthodoxy', 'JOChrist', 'JOGlory', 'JOMortSin', 'JOCommGod', 'JCRHoliness',
                'Pilgrim', 'JESermons', 'EMBReality', 'Practice', 'Josephus']:
    FILES[f'SWORD/Books/{_module}.zip'] = SWORD + f'{_module}.zip'
for _module in ['HodgeSysTheo', 'Shaw', 'LutherBondageOfTheWill', 'LifeTimes', 'TrainTwelve', 'BaxterPastor', 'EarlyFathers']:
    FILES[f'SWORD/Books/Xiphos/{_module}.zip'] = f'http://ftp.xiphos.org/pub/xiphos/packages/{_module}.zip'
# unfoldingWord's Translation Notes (CC BY-SA 4.0), one TSV a book, pinned to the commit checked.
UTN = 'https://git.door43.org/unfoldingWord/en_tn/raw/commit/b32b60cbd105fbe8bc55a6e7f79066f7de4e5a9f/'
for _code in ('GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG ISA JER LAM EZK DAN HOS '
              'JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL MAT MRK LUK JHN ACT ROM 1CO 2CO GAL EPH PHP COL 1TH 2TH 1TI 2TI '
              'TIT PHM HEB JAS 1PE 2PE 1JN 2JN 3JN JUD REV').split():
    FILES[f'unfoldingWord/tn_{_code}.tsv'] = UTN + f'tn_{_code}.tsv'
# Robertson's Word Pictures: volumes 1–4 public domain; volumes 5–6 (John, Hebrews, James to
# Revelation, 1932–1933) © Broadman Press, renewed 1960, in the module by permission ("Copyrighted;
# Free non-commercial distribution" in its .conf).
FILES['SWORD/RWP.zip'] = SWORD + 'RWP.zip'
# Vincent's Word Studies (public domain, 1887–1900), which has no SWORD module: LaParola's edition,
# one page per chapter from its own repository, pinned to the commit it was checked at.
LAPAROLA = ('https://raw.githubusercontent.com/LPN6/LaParola/789d38e59eb22c13eac3c5a9795467dce1868dde/'
            'Sito/Pagine/app/content/texts/')
# Tyndale House's own files (CC BY-SA 4.0): the full study notes with profiles and theme articles,
# and the Tyndale Open Bible Dictionary.
TYNDALE = 'https://tyndaleopenresources.com/wp-content/themes/tyndale-openresources/files/'
FILES['Tyndale/tyndale_open-studynotes.zip'] = TYNDALE + 'tyndale_open-studynotes.zip'
FILES['Tyndale/TyndaleOpenBibleDictionary.zip'] = TYNDALE + 'TyndaleOpenBibleDictionary.zip'
# Natural Earth's 1:10m land, lakes and rivers (public domain) for the offline atlas.
NATURAL_EARTH = 'https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/'
for _layer in ['ne_10m_land', 'ne_10m_lakes', 'ne_10m_rivers_lake_centerlines']:
    FILES[f'Atlas/{_layer}.geojson'] = NATURAL_EARTH + f'{_layer}.geojson'
ROUTES = 'https://api.github.com/repos/ubsicap/ubs-open-license/contents/ubs-bible-routes/GeoJsonRoutes'
# Brenton's Septuagint, Greek and English (public domain), for the Septuagint beside NASB95.
FILES['HelloAO/septuagint/grc_bre.json'] = HELLOAO + '/grc_bre/complete.json'
FILES['HelloAO/septuagint/eng_bre.json'] = HELLOAO + '/eng_bre/complete.json'
# The Berean Standard Bible's translation tables (public domain): each original word with its English.
FILES['BSB/bsb_tables.tsv'] = 'https://bereanbible.com/bsb_tables.tsv'
# Spurgeon's sermons (public domain, 1855–1917): CCEL's ThML edition of the New Park Street and
# Metropolitan Tabernacle Pulpit, 63 volumes, kept gzip-compressed (about a third of the size).
for _volume in range(1, 64):
    FILES[f'CCEL/spurgeon/sermons{_volume:02}.xml.gz'] = f'https://ccel.org/ccel/spurgeon/sermons{_volume:02}.xml'
# Ryle's Expository Thoughts on the Gospels (public domain, 1856–1873): Matthew from CCEL's edition;
# the other six volumes only as the OCR text of scans of the first American and English editions.
FILES['Ryle/matthew.xml'] = 'https://ccel.org/ccel/ryle/matthew.xml'
RYLE_SCANS = {'mark': 'expositorythough00ryleuoft', 'luke1': 'expositorythoug06rylegoog',
              'luke2': 'expositorythough0000ryle_p5i8', 'john1': 'expositorythough05ryle',
              'john2': 'expositorythough06ryle', 'john3': 'expositorythough07ryle'}
for _name, _scan in RYLE_SCANS.items():
    FILES[f'Ryle/{_name}.txt'] = f'https://archive.org/download/{_scan}/{_scan}_djvu.txt'


def get(url, attempts=4):
    for attempt in range(attempts):
        try:
            request = urllib.request.Request(url, headers={'User-Agent': AGENT})
            with urllib.request.urlopen(request, timeout=120) as response:
                return response.read()
        except Exception:
            if attempt == attempts - 1:
                raise
            time.sleep(2 * (attempt + 1))


def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + '.part')
    temp.write_bytes(data)
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, path)


def fetch_commentary(folder, cid, log):
    """One commentary as a single file shaped like a translation's complete.json:
    {commentary, books: [{...book (with its introduction), chapters: [{number, content}]}]}."""
    target = folder / 'HelloAO' / 'commentaries' / f'{cid}.json'
    if target.exists():
        return log(f'kept {target.name}')
    listing = json.loads(get(f'{HELLOAO}/c/{cid}/books.json'))
    jobs = [(b, n) for b in listing['books'] for n in range(1, (b.get('numberOfChapters') or 0) + 1)]
    chapters, failed = {}, []

    def one(job):
        book, number = job
        try:
            data = json.loads(get(f"{HELLOAO}/c/{cid}/{book['id']}/{number}.json"))
            return job, data['chapter']
        except Exception as error:  # a chapter the commentary doesn't cover answers 404
            return job, error

    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for (book, number), chapter in pool.map(one, jobs):
            if isinstance(chapter, Exception):
                failed.append(f"{book['id']} {number}")
            else:
                chapters.setdefault(book['id'], []).append({'number': number, 'content': chapter.get('content', [])})
    books = []
    for book in listing['books']:
        books.append({**book, 'chapters': sorted(chapters.get(book['id'], []), key=lambda c: c['number'])})
    save(target, json.dumps({'commentary': listing['commentary'], 'books': books, 'missing': failed}).encode())
    log(f'{cid}: {sum(len(b["chapters"]) for b in books)} chapters' + (f', {len(failed)} not found' if failed else ''))


def fetch(folder, log=print):
    folder = Path(folder).expanduser()
    for tid in TRANSLATIONS:
        target = folder / 'HelloAO' / 'translations' / f'{tid}.json'
        if target.exists():
            log(f'kept {target.name}')
            continue
        save(target, get(f'{HELLOAO}/{tid}/complete.json'))
        log(f'{tid}: {target.stat().st_size / 1e6:.1f} MB')
    for name, url in FILES.items():
        target = folder / name
        if target.exists():
            log(f'kept {name}')
            continue
        data = get(url)
        save(target, gzip.compress(data) if name.endswith('.gz') and not url.endswith('.gz') else data)
        log(f'{name}: {target.stat().st_size / 1e6:.1f} MB')
    for cid in COMMENTARIES:
        fetch_commentary(folder, cid, log)
    fetch_routes(folder, log)
    fetch_laparola(folder, 'vincentsws', log)
    _media.fetch_ubs_images(folder, log)
    for crawl in CRAWLS:
        crawl(folder, log)


def fetch_laparola(folder, text, log):
    """One of LaParola's texts: its info.json (which lists the chapters), its about page and a page
    per chapter."""
    target = folder / 'LaParola' / text
    done = target / '.complete'
    if done.exists():
        return log(f'kept LaParola/{text}')
    info = json.loads(get(LAPAROLA + f'{text}/info.json'))
    for name in ['info.json', 'about.html'] + [f'{s}.html' for s in info['sections']]:
        if not (target / name).exists():
            save(target / name, get(LAPAROLA + f'{text}/{name}'))
    save(done, b'')
    log(f"LaParola/{text}: {len(info['sections'])} chapters")


def fetch_routes(folder, log):
    """The UBS Bible Routes (CC BY-SA 4.0): one GeoJSON file per journey, listed by GitHub's API."""
    target = folder / 'Atlas' / 'routes'
    done = target / '.complete'
    if done.exists():
        return log('kept Atlas/routes')
    listing = json.loads(get(ROUTES))
    for item in listing:
        name, url = item.get('name', ''), item.get('download_url')
        if name.endswith('.geojson') and url and not (target / name).exists():
            save(target / name, get(urllib.parse.quote(url, safe=':/%')))
    save(done, b'')
    log(f"Atlas/routes: {len(list(target.glob('*.geojson')))} journeys")


def main(argv=None):
    parser = argparse.ArgumentParser(description='Download the open study library for Words of Life.')
    parser.add_argument('folder', type=Path, help='where to put it, e.g. "~/Downloads/Words of Life data"')
    args = parser.parse_args(argv)
    fetch(args.folder, lambda line: print(line, flush=True))
    return 0



# The classic books keep their own downloads (server.books); imported last, since server.books
# imports server.library, which imports this module's TRANSLATIONS.
from server import books as _books  # noqa: E402
FILES.update(getattr(_books, 'DOWNLOADS', {}))
# So do the Bibles beside NASB95 and the books outside the 66 (server.bibles).
from server import bibles as _bibles  # noqa: E402
FILES.update(_bibles.DOWNLOADS)
# BDB and the full LSJ (server.lexicons), and the grammars (server.grammars); each also adds its
# own when it loads first.
from server import grammars as _grammars, lexicons as _lexicons  # noqa: E402
FILES.update(getattr(_lexicons, 'DOWNLOADS', {}))
FILES.update(getattr(_grammars, 'DOWNLOADS', {}))
# The Little Flock (1881, STEM) and the Scottish Psalter and Paraphrases (CCEL) for the hymns;
# Robertson's Harmony of the Gospels (Gutenberg 36264); Koechlin's Day by Day (STEM's five EPUBs).
from server import devotionals as _devotionals, harmony as _harmony, hymnals as _hymnals  # noqa: E402
for _module in (_hymnals, _harmony, _devotionals):
    FILES.update(_module.DOWNLOADS)
# So do the textual variants (server.variants: HOTTP, SBLGNT's TEI, CNTR's transcriptions).
from server import variants as _variants  # noqa: E402
FILES.update(getattr(_variants, 'DOWNLOADS', {}))
# The atlas's places, photographs and relief (server.geo), and Blake's Job and the UBS pictures'
# metadata (server.media; fetch_ubs_images then takes the pictures one by one).
from server import geo as _geo, media as _media  # noqa: E402
FILES.update(_geo.DOWNLOADS)
FILES.update(_media.DOWNLOADS)
# Added 2026-10-07 (docs/content-plan.md 1, 4, 10, 12, 19): CCEL's JFB for its Song of Solomon,
# unfoldingWord's translationWords, translationQuestions and translationAcademy at pinned commits,
# and sites read a page at a time, politely (STEM's Darby and Morrish, Utley's commentary).
from server import jfb as _jfb, stem as _stem, unfoldingword as _unfoldingword, utley as _utley  # noqa: E402
FILES.update(_jfb.DOWNLOADS)
FILES.update(_unfoldingword.DOWNLOADS)
FILES.update(_stem.DOWNLOADS)  # Rossier's and Dennett's expositions, a page a book
CRAWLS = [_stem.fetch, _utley.fetch]
# Added 2026-11-21 (lane content-modern): TGC's Bible Commentary, a page a book, and Garland's
# Revelation as one ZIP (server/tgc.py, server/garland.py).
from server import garland as _garland, pbdigest as _pbdigest, tgc as _tgc  # noqa: E402
FILES.update(_tgc.DOWNLOADS)
FILES.update(_garland.DOWNLOADS)
FILES.update(_pbdigest.DOWNLOADS)
# Added 2026-11-21 (content-datasets): the Bible Aquifer's Biblica Study Notes and SIL's Open Translator's
# Notes, and Clear Bible's edition of Manser's Dictionary of Bible Themes, each at the commit checked.
from server import aquifer as _aquifer, manser as _manser  # noqa: E402
FILES.update(_aquifer.DOWNLOADS)
FILES.update(_manser.DOWNLOADS)
# Added 2026-11-21 (lane content-plans): the Five Day Bible Reading Schedule's PDF and Joshua Project's people
# groups as CSV (server/fiveday.py, server/joshua.py).
from server import fiveday as _fiveday, joshua as _joshua  # noqa: E402
FILES.update(_fiveday.DOWNLOADS)
FILES.update(_joshua.DOWNLOADS)


# Last, so that run as the program (python3 -m server.opendata) every module's downloads above are
# in FILES before fetch() starts.
if __name__ == '__main__':
    sys.exit(main())

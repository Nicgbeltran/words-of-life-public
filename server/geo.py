"""The atlas's places, photographs and relief (`atlas.sqlite3`), beside the open library.

- OpenBible.info's Bible Geocoding Data (Stephen Smith, 2021; CC BY 4.0; pinned to a commit):
  every place the Bible names, with each modern site proposed for it, how confident current
  scholarship is in each (OpenBible's score out of 1000), the votes of the sources it counted,
  and those sources. Nothing is merged into one coordinate: a place keeps all its candidates.
  Coordinates OpenBible took from OpenStreetMap are ODbL 1.0 and are marked so; OpenBible's
  polygons and paths are not imported.
- OpenBible's photographs (its 512-pixel thumbnails), only those whose own licence permits this
  use, each with its creator, licence and the page it came from; resized to 448 pixels (satellite
  views to 320), JPEG.
- Natural Earth II with shaded relief and land cover (Tom Patterson, public domain), cropped to the
  atlas's region with its georeferencing kept (plate carrée, WGS 84), drawn under the coastlines.
- Theographic's places (people.sqlite3) joined to OpenBible's by name *and* the verses that name
  them, so two places sharing a name are never merged.

Built by `server.library` (after the library) when its downloads change, or alone:

    python3 -m server.geo "$HOME/Downloads/Words of Life data"
"""
import argparse
import hashlib
import json
import os
import re
import sqlite3
import sys
import tempfile
import zipfile
from pathlib import Path

from server import images

COMMIT = '7eb18a5ee62f27b9b93bd6689ea272d76dd23b8f'
RAW = f'https://raw.githubusercontent.com/openbibleinfo/Bible-Geocoding-Data/{COMMIT}/'
FOLDER = 'OpenBible/Geo'
RELIEF_ZIP = 'Atlas/NE2_LR_LC_SR.zip'
DOWNLOADS = {f'{FOLDER}/{name}': RAW + f'data/{name}' for name in
             ['ancient.jsonl', 'modern.jsonl', 'image.jsonl', 'source.jsonl']}
DOWNLOADS.update({f'{FOLDER}/license.txt': RAW + 'license.txt', f'{FOLDER}/readme.md': RAW + 'readme.md',
                  # The 512-pixel thumbnails (180 MB), from the publisher's own link in the readme.
                  f'{FOLDER}/thumbnails.zip': 'https://a.openbible.info/geo/thumbnails.zip',
                  # Natural Earth's own download host (its Downloads page links naciscdn.org; the raster
                  # page's links, through naturalearthdata.com/http//…, answer 500).
                  RELIEF_ZIP: 'https://naciscdn.org/naturalearth/10m/raster/NE2_LR_LC_SR.zip'})

BUILD = 2  # raise when the build changes what it makes from the same downloads
REGION = (-12.0, 5.0, 80.0, 48.0)  # server.atlas REGION: west, south, east, north
PHOTO_SIDE, SATELLITE_SIDE, PHOTO_QUALITY = 448, 320, 68

ATTRIBUTION = ('Places and their possible sites: OpenBible.info Bible Geocoding Data (2021), CC BY 4.0; '
               'coordinates from OpenStreetMap where marked, ODbL 1.0')
PHOTO_ATTRIBUTION = 'Photographs chosen by OpenBible.info; each under its own licence, as credited'
RELIEF_ATTRIBUTION = 'Relief: Natural Earth II (Tom Patterson), public domain'
OSM = ('OpenStreetMap contributors, ODbL 1.0', 'https://opendatacommons.org/licenses/odbl/1-0/')

CC = 'https://creativecommons.org/'
# OpenBible's licence codes that permit this use, as (name, URL). "copyright" (and anything not
# named here) stays out.
LICENCES = {
    'PD': ('Public domain', ''), 'CC-PD-Mark': ('Public domain', CC + 'publicdomain/mark/1.0/'),
    'CC-Zero': ('CC0', CC + 'publicdomain/zero/1.0/'),
    'CC-BY-2.0': ('CC BY 2.0', CC + 'licenses/by/2.0/'), 'CC-BY-2.5': ('CC BY 2.5', CC + 'licenses/by/2.5/'),
    'CC-BY-3.0': ('CC BY 3.0', CC + 'licenses/by/3.0/'), 'CC-BY-4.0': ('CC BY 4.0', CC + 'licenses/by/4.0/'),
    'CC-BY-SA-1.0': ('CC BY-SA 1.0', CC + 'licenses/by-sa/1.0/'), 'CC-BY-SA-2.0': ('CC BY-SA 2.0', CC + 'licenses/by-sa/2.0/'),
    'CC-BY-SA-2.5': ('CC BY-SA 2.5', CC + 'licenses/by-sa/2.5/'), 'CC-BY-SA-3.0': ('CC BY-SA 3.0', CC + 'licenses/by-sa/3.0/'),
    'CC-BY-SA-3.0-DE': ('CC BY-SA 3.0 DE', CC + 'licenses/by-sa/3.0/de/'),
    'CC-BY-SA-3.0-FR': ('CC BY-SA 3.0 FR', CC + 'licenses/by-sa/3.0/fr/'),
    'CC-BY-SA-3.0-IGO': ('CC BY-SA 3.0 IGO', CC + 'licenses/by-sa/3.0/igo/'),
    'CC-BY-SA-4.0': ('CC BY-SA 4.0', CC + 'licenses/by-sa/4.0/'),
    'GFDL': ('GFDL', 'https://www.gnu.org/licenses/fdl-1.3.html'), 'FAL': ('Free Art License', 'https://artlibre.org/licence/lal/en/'),
    'GPL': ('GPL', 'https://www.gnu.org/licenses/gpl-3.0.html'),
    'OGL-1.0': ('Open Government Licence 1.0', 'https://www.nationalarchives.gov.uk/doc/open-government-licence/version/1/'),
    'attribution': ('Attribution', 'https://commons.wikimedia.org/wiki/Template:Attribution'),
    'sentinel': ('Copernicus Sentinel data licence', 'https://sentinels.copernicus.eu/documents/247904/690755/Sentinel_Data_Legal_Notice'),
}

SCHEMA = '''
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE places(id TEXT PRIMARY KEY, name TEXT, article TEXT, kind TEXT, comment TEXT, verses INTEGER, unresolved TEXT);
CREATE TABLE place_verses(place TEXT, book TEXT, chapter INTEGER, verse INTEGER);
CREATE TABLE candidates(place TEXT, ord INTEGER, location TEXT, name TEXT, lon REAL, lat REAL, score INTEGER, confidence TEXT,
  how TEXT, via TEXT, kind TEXT, radius INTEGER, votes TEXT, sources INTEGER, trend TEXT, photo TEXT);
CREATE TABLE locations(id TEXT PRIMARY KEY, name TEXT, kind TEXT, lon REAL, lat REAL, other_names TEXT, precision TEXT,
  precision_m INTEGER, coordinates TEXT, coordinates_url TEXT, osm INTEGER, claims TEXT, photo TEXT);
CREATE TABLE sources(id TEXT PRIMARY KEY, name TEXT, year INTEGER, url TEXT);
CREATE TABLE place_sources(place TEXT, source TEXT, detail TEXT);
CREATE TABLE photos(id TEXT PRIMARY KEY, image BLOB, width INTEGER, height INTEGER, creator TEXT, licence TEXT,
  licence_url TEXT, source_url TEXT, caption TEXT, satellite INTEGER, edits TEXT);
CREATE TABLE photo_places(photo TEXT, target TEXT);
CREATE TABLE links(people_place TEXT, place TEXT, shared INTEGER);
CREATE TABLE relief(west REAL, south REAL, east REAL, north REAL, width INTEGER, height INTEGER, image BLOB, attribution TEXT);
'''
INDEXES = '''
CREATE INDEX place_verses_at ON place_verses(book, chapter);
CREATE INDEX candidates_place ON candidates(place, ord);
CREATE INDEX place_sources_place ON place_sources(place);
CREATE INDEX photo_places_target ON photo_places(target);
CREATE INDEX links_people ON links(people_place);
CREATE INDEX links_place ON links(place);
CREATE INDEX places_name ON places(name COLLATE NOCASE);
'''


def database(home):
    return Path(home) / 'atlas.sqlite3'


def installed(home):
    return database(home).exists()


def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


# ------------------------------------------------------------------------------ reading the data

def jsonl(path):
    with open(path, encoding='utf-8') as f:
        return [json.loads(line) for line in f if line.strip()]


TAG = re.compile(r'<(ancient|modern|source)\b[^>]*>(.*?)</\1>', re.S)


def plain(text):
    """OpenBible's descriptions and claims as plain words: its <ancient>, <modern> and <source>
    tags become their text, and any HTML is dropped."""
    text = TAG.sub(lambda m: m[2], text or '')
    text = re.sub(r'<[^>]+>', '', text)
    return ' '.join(text.replace('&amp;', '&').replace('&quot;', '"').replace('&#39;', "'").split())


def lonlat(text):
    try:
        lon, lat = (float(v) for v in (text or '').split(','))
        return lon, lat
    except ValueError:
        return None, None


def confidence(score):
    """OpenBible's score (out of 1000; 500 or more is high confidence) as words."""
    if score is None:
        return ''
    if score >= 700:
        return 'Generally agreed'
    if score >= 400:
        return 'Likely'
    if score >= 150:
        return 'Possible'
    if score >= 0:
        return 'Less likely'
    return 'Doubted'


VOTE_WORDS = [('likely', ('confidence_yes', 'confidence_likely', 'confidence_mostlikely', 'confidence_map', 'identified_is',
                          'identified_been', 'identified_adjective', 'authority_usually', 'authority_preserved',
                          'authority_parallel', 'authority_scholar', 'authority_variant', 'authority_traditional')),
              ('possible', ('confidence_possible',)), ('formerly held', ('authority_old',)),
              ('unlikely', ('confidence_unlikely', 'confidence_no')), ('unsure', ('unknown', 'uncertain'))]


def votes(identification):
    """How the sources voted on an identification: ("12 sources: 3 likely, 8 possible, 1 unlikely", 12)."""
    tags = ((identification.get('votes') or {}).get('tags')) or {}
    count = (identification.get('score') or {}).get('vote_count') or 0
    parts = []
    for word, keys in VOTE_WORDS:
        n = sum(int(tags.get(k) or 0) for k in keys)
        if n:
            parts.append(f'{n} {word}')
    if not count and not parts:
        return '', 0
    head = f"{count} source{'s' if count != 1 else ''}" if count else ''
    return (f'{head}: ' if head and parts else head) + ', '.join(parts), count


def trend(score):
    """Whether scholarship has moved towards or away from an identification since 1969 (OpenBible's
    line through its six decades), when the line fits well enough to say."""
    if not score or score.get('time_r_squared', 0) < 0.3:
        return ''
    slope = score.get('time_slope') or 0
    return 'more favoured lately' if slope > 2 else 'less favoured lately' if slope < -2 else ''


SPECIAL = {'unknown_place': 'Where it was is unknown', 'nonspecific_place': 'Not a particular place (symbolic or prophetic)',
           'multiple_locations': 'More than one place (it moved)', 'not_a_place': 'Perhaps not a place at all (some read a name)',
           'not_a_proper_name': 'Perhaps not a name (some read a common noun)', 'recursive': 'Identified only by its other names'}


def candidates(place, ancient_names):
    """[candidate rows] for one ancient place: every modern site proposed (OpenBible's associations,
    best first), then any special reading (location unknown, not a place…)."""
    identifications = place.get('identifications') or []
    try:
        associations = json.loads(place.get('extra') or '{}').get('associations') or []
    except ValueError:
        associations = []
    rows = []
    for a in associations:
        ids = a.get('identification_ids') or []
        ident = identifications[ids[0][0]] if ids and ids[0][0] < len(identifications) else {}
        resolutions = ident.get('resolutions') or []
        resolution = resolutions[ids[0][1]] if ids and len(ids[0]) > 1 and ids[0][1] < len(resolutions) else {}
        lon, lat = lonlat(resolution.get('lonlat'))
        how = plain(ident.get('description'))
        name = a.get('name') or ''
        via = []
        for path in resolution.get('paths') or []:
            via += [ancient_names.get(step['ancient_id'], '') for step in path[1:] if step.get('ancient_id')]
        summary, count = votes(ident)
        photo = ((a.get('thumbnail') or {}).get('file') or '')
        rows.append(dict(location=a.get('modern_id'), name=name, lon=lon, lat=lat, score=a.get('score'),
                         confidence=confidence(a.get('score')), how=how if how and how != name else '',
                         via=', '.join(dict.fromkeys(v for v in via if v)), kind=resolution.get('lonlat_type') or '',
                         radius=resolution.get('geometry_radius_meters') or ident.get('geometry_radius_meters'),
                         votes=summary, sources=count, trend=trend(ident.get('score')), photo=photo.rsplit('.', 1)[0] or None))
    for ident in identifications:
        if ident.get('id_source') == 'special':
            summary, count = votes(ident)
            score = (ident.get('score') or {}).get('time_total')
            rows.append(dict(location=None, name=SPECIAL.get(ident.get('special'), plain(ident.get('description'))),
                             lon=None, lat=None, score=score, confidence=confidence(score), how='', via='', kind='special',
                             radius=None, votes=summary, sources=count, trend=trend(ident.get('score')), photo=None))
    return rows


def verse_refs(place, books):
    """[(book, chapter, verse)] from OpenBible's verse list (its sort key is BBCCCVVV)."""
    out = []
    for v in place.get('verses') or []:
        key = v.get('sort') or ''
        if re.fullmatch(r'\d{8}', key) and 1 <= int(key[:2]) <= len(books):
            out.append((books[int(key[:2]) - 1], int(key[2:5]), int(key[5:])))
    return out


def names_of(place):
    """The names an OpenBible place goes by, folded, as (its own, the translations'): its own name
    (without its number) and its 2007 and STEP (TIPNR) names, each also without a word like "Mount"
    or "Wilderness of" ("Mount Sinai" answers to "Sinai"; the verses they share still decide); and
    the spellings the ten translations use, some of which name another place (the NLT's "Babylon"
    for Sheshach, "Jerusalem" for Jebus)."""
    own = {re.sub(r'\s+\d+$', '', place.get('friendly_id') or '')}
    linked = place.get('linked_data') or {}
    for key in ('openbible_2007', 'tipnr'):
        ident = str((linked.get(key) or {}).get('id') or '')
        if ident:
            own.add(re.sub(r'\s+\d+$', '', ident.split('@')[0]))
    own |= {GENERIC.sub('', n) for n in own}
    translations = set((place.get('translation_name_counts') or {}).keys())
    translations |= {GENERIC.sub('', n) for n in translations}
    own = {fold(n) for n in own if n}
    return own, {fold(n) for n in translations if n} - own


GENERIC = re.compile(r'^(?:the\s+)?(?:Mount|Mountains? of|Hill of|Wilderness of|Desert of|Valley of|Brook|River|Plain of|Land of)\s+', re.I)


def fold(name):
    """A name for matching: lower case, letters only, without a possessive ("Jerusalem's")."""
    return re.sub(r'[^a-z]', '', re.sub(r"['’]s$", '', (name or '').strip()).lower())


# ------------------------------------------------------------------------------ Theographic's places

def theographic(folder):
    """{place id: (names, {(book, chapter, verse)})} from Theographic's places.json and verses.json."""
    root = Path(folder) / 'Theographic'
    if not (root / 'places.json').exists() or not (root / 'verses.json').exists():
        return {}
    from server.crossrefs import OSIS
    where = {}
    for v in json.loads((root / 'verses.json').read_text(encoding='utf-8')):
        parts = v['fields'].get('osisRef', '').split('.')
        if len(parts) == 3 and parts[0] in OSIS:
            where[v['id']] = (OSIS[parts[0]], int(parts[1]), int(parts[2]))
    out = {}
    for p in json.loads((root / 'places.json').read_text(encoding='utf-8')):
        f = p['fields']
        given = [f.get(k) or '' for k in ('kjvName', 'esvName', 'displayTitle')] + re.split(r'[,;]', f.get('aliases') or '')
        names = {fold(n) for n in given}
        names.discard('')
        out[p['id']] = (names, {where[v] for v in f.get('verses', []) if v in where})
    return out


def link(theo, places):
    """[(Theographic id, OpenBible id, verses shared)]: a pair is joined only when a name matches
    and they share verses: with one of OpenBible's own names, at least half the verses of the one
    named less; with only a translation's spelling, half of Theographic's verses (so Jebus, which
    one translation calls Jerusalem in four verses, isn't joined to Jerusalem's 754). Several
    OpenBible places can join one of Theographic's, and the reverse."""
    own_names, other_names = {}, {}
    for pid, ((own, translated), verses) in places.items():
        for n in own:
            own_names.setdefault(n, []).append(pid)
        for n in translated:
            other_names.setdefault(n, []).append(pid)
    out = []
    for tid, (names, verses) in theo.items():
        if not verses:
            continue
        found = {}
        for n in names:
            for pid in own_names.get(n, []):
                found[pid] = True
            for pid in other_names.get(n, []):
                found.setdefault(pid, False)
        for pid, by_own_name in found.items():
            other = places[pid][1]
            shared = len(verses & other)
            enough = min(len(verses), len(other)) if by_own_name else len(verses)
            if shared and shared * 2 >= enough:
                out.append((tid, pid, shared))
    return out


# ------------------------------------------------------------------------------ building

def inputs(folder):
    root = Path(folder) / FOLDER
    names = ['ancient.jsonl', 'modern.jsonl', 'image.jsonl', 'source.jsonl', 'thumbnails.zip']
    found = [root / n for n in names] + [Path(folder) / RELIEF_ZIP, Path(folder) / 'Theographic' / 'places.json',
                                         Path(folder) / 'Theographic' / 'verses.json']
    return [p for p in found if p.exists()]


def signature(folder):
    h = hashlib.sha256(f'build {BUILD}'.encode())
    for p in inputs(folder):
        st = p.stat()
        h.update(f'{p.name} {st.st_size} {int(st.st_mtime)}'.encode())
    return h.hexdigest()


def stale(home, folder):
    if not (Path(folder) / FOLDER / 'ancient.jsonl').exists():
        return False
    if not installed(home):
        return True
    try:
        db = connect(home)
        try:
            row = db.execute("SELECT value FROM meta WHERE key='signature'").fetchone()
        finally:
            db.close()
    except sqlite3.Error:
        return True
    return not row or row[0] != signature(folder)


def refresh(home, folder, log=print, force=False):
    """Builds atlas.sqlite3 when it's missing or older than its downloads; False when nothing to do."""
    if force or stale(home, folder):
        build(home, folder, log)
        return True
    return False


def load_places(db, root, books, log):
    ancient = jsonl(root / 'ancient.jsonl')
    modern = {m['id']: m for m in jsonl(root / 'modern.jsonl')}
    names = {a['id']: a['friendly_id'] for a in ancient}
    place_rows, verse_rows, candidate_rows, source_rows, joinable = [], [], [], [], {}
    for a in ancient:
        refs = verse_refs(a, books)
        joinable[a['id']] = (names_of(a), set(refs))
        found = candidates(a, names)
        unresolved = '' if any(c['location'] for c in found) else (found[0]['name'] if found else 'Where it was is unknown')
        types = a.get('types') or []
        place_rows.append((a['id'], a['friendly_id'], a.get('preceding_article') or '', ', '.join(types) if isinstance(types, list) else str(types),
                           plain(a.get('comment')), len(refs), unresolved))
        verse_rows += [(a['id'], *r) for r in refs]
        for order, c in enumerate(found):
            candidate_rows.append((a['id'], order, c['location'], c['name'], c['lon'], c['lat'], c['score'], c['confidence'], c['how'],
                                   c['via'], c['kind'], c['radius'], c['votes'], c['sources'], c['trend'], c['photo']))
        for sid, detail in (a.get('identification_sources') or {}).items():
            bits = [detail.get('title') or ''] + ([f"p. {detail['page']}"] if detail.get('page') else []) \
                + ([f"pp. {', '.join(detail['pages'])}"] if detail.get('pages') else []) + ([f"map {detail['map']}"] if detail.get('map') else [])
            source_rows.append((a['id'], sid, ', '.join(b for b in bits if b)))
    db.executemany('INSERT INTO places VALUES(?,?,?,?,?,?,?)', place_rows)
    db.executemany('INSERT INTO place_verses VALUES(?,?,?,?)', verse_rows)
    db.executemany('INSERT INTO candidates VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)', candidate_rows)
    db.executemany('INSERT INTO place_sources VALUES(?,?,?)', source_rows)
    location_rows = []
    for m in modern.values():
        lon, lat = lonlat(m.get('lonlat'))
        source = m.get('coordinates_source') or {}
        precision = m.get('precision') or {}
        claims = [plain(c) for c in (m.get('accuracy_claims') or []) + (m.get('precision_claims') or [])]
        others = [n['name'] for n in (m.get('names') or [])[1:] if n.get('name')]
        photo = ((m.get('media') or {}).get('thumbnail') or {}).get('file') or ''
        location_rows.append((m['id'], m['friendly_id'], m.get('type') or '', lon, lat, ', '.join(others), precision.get('description') or '',
                              precision.get('meters'), source_name(source), source_url(source), 1 if source.get('type') == 'osm' else 0,
                              json.dumps([c for c in claims if c], ensure_ascii=False), photo.rsplit('.', 1)[0] or None))
    db.executemany('INSERT INTO locations VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)', location_rows)
    sources = []
    for s in jsonl(root / 'source.jsonl'):
        url = s.get('url') or s.get('google_books_url') or s.get('worldcat_url') or ''
        sources.append((s['id'], s.get('display_name') or s.get('friendly_id') or s['id'], s.get('year'), url))
    db.executemany('INSERT INTO sources VALUES(?,?,?,?)', sources)
    log(f'OpenBible places: {len(place_rows):,} places, {len(candidate_rows):,} possible sites, {len(location_rows):,} modern sites')
    return joinable


SOURCE_NAMES = {'wikidata': 'Wikidata', 'daahl': 'Digital Archaeological Atlas of the Holy Land', 'megajordan': 'MEGA-Jordan',
                'geonames': 'GeoNames', 'iaa': 'Israel Antiquities Authority', 'osm': 'OpenStreetMap', 'palopenmaps': 'Palestine Open Maps',
                'pleiades': 'Pleiades', 'amudanan': 'Amud Anan', 'wikipedia_article': 'Wikipedia', 'google_maps': 'Google Maps',
                'known_book': 'a book OpenBible cites', 'representative_point_in_region': 'a point within the region',
                'representative_point_along_path': 'a point along the way', 'epsg_28191': 'Palestine grid reference'}


def source_name(source):
    kind = source.get('type') or ''
    return SOURCE_NAMES.get(kind, kind.replace('_', ' '))


def source_url(source):
    """Where a site's coordinates came from (a Wikidata item is named by its id alone)."""
    if source.get('url'):
        return source['url']
    if source.get('type') == 'wikidata' and re.fullmatch(r'Q\d+', str(source.get('id') or '')):
        return f"https://www.wikidata.org/wiki/{source['id']}"
    return ''


def load_photos(db, root, log):
    """The thumbnails whose image's licence permits it, made smaller; returns how many, and bytes."""
    zip_path = root / 'thumbnails.zip'
    if not zip_path.exists():
        return 0, 0, 0
    rows, links_rows, skipped, stored = [], [], 0, 0
    with zipfile.ZipFile(zip_path) as archive:
        present = set(archive.namelist())
        for image in jsonl(root / 'image.jsonl'):
            for target, thumb in (image.get('thumbnails') or {}).items():
                file = thumb.get('file') or ''
                if file not in present:
                    continue
                rights = LICENCES.get(image.get('license'))
                if not rights:
                    skipped += 1
                    continue
                satellite = image.get('role') == 'satellite' or file.endswith('.satellite.jpg')
                made = images.jpeg(archive.read(file), SATELLITE_SIDE if satellite else PHOTO_SIDE, PHOTO_QUALITY)
                if not made:
                    continue
                caption = plain(thumb.get('description') or (image.get('descriptions') or {}).get(target) or '')
                creator = image.get('credit') or image.get('author') or ''
                rows.append((file.rsplit('.', 1)[0], made[0], made[1], made[2], creator, rights[0], rights[1],
                             image.get('credit_url') or image.get('url') or '', caption, 1 if satellite else 0,
                             ', '.join(thumb.get('edits') or [])))
                links_rows.append((file.rsplit('.', 1)[0], target))
                stored += len(made[0])
    db.executemany('INSERT OR IGNORE INTO photos VALUES(?,?,?,?,?,?,?,?,?,?,?)', rows)
    db.executemany('INSERT INTO photo_places VALUES(?,?)', links_rows)
    # A candidate or site whose photo didn't come in shows none.
    db.execute('UPDATE candidates SET photo=NULL WHERE photo NOT IN (SELECT id FROM photos)')
    db.execute('UPDATE locations SET photo=NULL WHERE photo NOT IN (SELECT id FROM photos)')
    log(f'OpenBible photographs: {len(rows):,} ({stored / 1e6:.1f} MB)' + (f', {skipped} left out for their licence' if skipped else ''))
    return len(rows), stored, skipped


def load_relief(db, folder, log):
    """Natural Earth II cropped to the atlas's region, at its own resolution (45 pixels a degree)."""
    path = Path(folder) / RELIEF_ZIP
    if not path.exists():
        return 0
    with zipfile.ZipFile(path) as archive, tempfile.TemporaryDirectory() as temp:
        tif = next((n for n in archive.namelist() if n.lower().endswith('.tif')), None)
        tfw = next((n for n in archive.namelist() if n.lower().endswith('.tfw')), None)
        if not tif or not tfw:
            return 0
        # The world file: pixel size and the centre of the top-left pixel.
        a, _, _, e, x0, y0 = (float(v) for v in archive.read(tfw).decode().split())
        archive.extract(tif, temp)
        west, south, east, north = REGION
        left = round((west - (x0 - a / 2)) / a)
        top = round((north - (y0 - e / 2)) / e)
        width = round((east - west) / a)
        height = round((north - south) / -e)
        data = images.crop(Path(temp) / tif, left, top, width, height)
        # The crop's edges, exactly, from the pixels taken.
        box = (x0 - a / 2 + left * a, y0 - e / 2 + (top + height) * e, x0 - a / 2 + (left + width) * a, y0 - e / 2 + top * e)
    db.execute('INSERT INTO relief VALUES(?,?,?,?,?,?,?,?)', (*[round(v, 6) for v in box], width, height, data, RELIEF_ATTRIBUTION))
    log(f'Relief: {width} × {height} pixels ({len(data) / 1e6:.1f} MB)')
    return 1


def build(home, folder, log=print):
    """Builds atlas.sqlite3 from the downloads, replacing the old one only when done."""
    from server.wordstudy import BOOKS
    folder = Path(folder).expanduser()
    root = folder / FOLDER
    if not (root / 'ancient.jsonl').exists():
        raise ValueError(f'No OpenBible geodata in {root}: run `python3 -m server.opendata` first')
    target = database(home)
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    done = False
    try:
        db.executescript(SCHEMA)
        places = load_places(db, root, BOOKS, log)
        joined = link(theographic(folder), places)
        db.executemany('INSERT INTO links VALUES(?,?,?)', joined)
        log(f'Joined to Theographic: {len({t for t, _, _ in joined}):,} of its places')
        photos, stored, skipped = load_photos(db, root, log)
        load_relief(db, folder, log)
        db.executemany('INSERT INTO meta VALUES(?,?)', [
            ('signature', signature(folder)), ('commit', COMMIT), ('attribution', ATTRIBUTION),
            ('photo_attribution', PHOTO_ATTRIBUTION), ('relief_attribution', RELIEF_ATTRIBUTION),
            ('osm', OSM[0]), ('osm_url', OSM[1]), ('photos', str(photos)), ('photo_bytes', str(stored)),
            ('photos_left_out', str(skipped))])
        db.executescript(INDEXES)
        db.commit()
        db.execute('VACUUM')
        done = True
    finally:
        db.close()
        if not done:
            temp.unlink(missing_ok=True)
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    log(f'{target}: {target.stat().st_size / 1e6:.1f} MB')


# ------------------------------------------------------------------------------ reading it (wol, MCP)

def photo_row(r):
    return {'id': r['id'], 'caption': r['caption'], 'creator': r['creator'], 'licence': r['licence'],
            'licence_url': r['licence_url'], 'source_url': r['source_url'], 'satellite': bool(r['satellite'])}


def place(db, ident):
    """One OpenBible place: its candidates (best first) with confidence, votes and photo credits,
    the sources it counted, and its verses' count."""
    p = db.execute('SELECT * FROM places WHERE id=?', (ident,)).fetchone()
    if not p:
        return None
    out = dict(p)
    out['candidates'] = []
    for c in db.execute('''SELECT c.*, l.precision, l.precision_m, l.coordinates, l.coordinates_url, l.osm, l.claims, l.other_names
                           FROM candidates c LEFT JOIN locations l ON l.id=c.location WHERE c.place=? ORDER BY c.ord''', (ident,)):
        item = {k: c[k] for k in ('location', 'name', 'lon', 'lat', 'score', 'confidence', 'how', 'via', 'kind', 'radius', 'votes',
                                  'sources', 'trend', 'precision', 'precision_m', 'coordinates', 'coordinates_url', 'other_names')}
        item['osm'] = bool(c['osm'])
        item['claims'] = json.loads(c['claims']) if c['claims'] else []
        photo = db.execute('SELECT id,caption,creator,licence,licence_url,source_url,satellite FROM photos WHERE id=?',
                           (c['photo'],)).fetchone() if c['photo'] else None
        item['photo'] = photo_row(photo) if photo else None
        out['candidates'].append(item)
    out['sources'] = [dict(r) for r in db.execute('''SELECT s.name, s.year, s.url, p.detail FROM place_sources p
        JOIN sources s ON s.id=p.source WHERE p.place=? ORDER BY s.year DESC, s.name''', (ident,))]
    return out


def for_people_place(home, people_id):
    """The OpenBible places joined to one of Theographic's (people.sqlite3) places, with all their candidates."""
    if not installed(home):
        return []
    db = connect(home)
    try:
        return [place(db, r[0]) for r in db.execute('SELECT place FROM links WHERE people_place=? ORDER BY shared DESC', (people_id,))]
    finally:
        db.close()


def find(home, name):
    """OpenBible places by name ("Emmaus", "Aroer"), most-named first."""
    if not installed(home):
        return []
    db = connect(home)
    try:
        rows = db.execute('''SELECT id FROM places WHERE name=? COLLATE NOCASE OR name LIKE ? ORDER BY (name=? COLLATE NOCASE) DESC,
                             verses DESC LIMIT 8''', (name, f'{name} %', name)).fetchall()
        return [place(db, r[0]) for r in rows]
    finally:
        db.close()


def chapter_photos(home, book, chapter, most=24):
    """Photos of the places a chapter names: each place's best candidate with a photo, most-named first."""
    if not installed(home):
        return []
    db = connect(home)
    try:
        rows = db.execute('''SELECT p.id AS place, p.name AS place_name, c.name AS site, c.confidence, ph.*
            FROM (SELECT DISTINCT place FROM place_verses WHERE book=? AND chapter=?) v JOIN places p ON p.id=v.place
            JOIN candidates c ON c.place=p.id AND c.ord=(SELECT MIN(ord) FROM candidates WHERE place=p.id AND photo IS NOT NULL)
            JOIN photos ph ON ph.id=c.photo ORDER BY p.verses DESC LIMIT ?''', (book, chapter, most)).fetchall()
        return [{'place': r['place'], 'place_name': r['place_name'], 'site': r['site'], 'confidence': r['confidence'], **photo_row(r)}
                for r in rows]
    finally:
        db.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description='Build atlas.sqlite3: OpenBible places, photographs and the relief.')
    parser.add_argument('folder', type=Path, help='the folder server.opendata downloaded to')
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--force', action='store_true', help='build even when the downloads have not changed')
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    if not refresh(home, args.folder.expanduser(), lambda line: print(line, flush=True), force=args.force):
        print(f'{database(home)} is up to date.')
    return 0


if __name__ == '__main__':
    sys.exit(main())

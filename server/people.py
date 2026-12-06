"""People, places and events of the Bible from Theographic Bible Metadata (Robert Rouse,
viz.bible; CC BY-SA 4.0): every person and place named, the verses that name them, family ties,
estimated dates, map coordinates (from OpenBible.info) and Easton's Bible Dictionary entries
(public domain).

Reference data, not study content: it lives in `people.sqlite3` beside the study, is never
exported, and is loaded (again) from the folder the JSON files were downloaded to:

    python3 -m server.people "~/Downloads/Words of Life data/Theographic"

Only references and names come in; Theographic's KJV verse text is not used.
"""
import argparse
import json
import os
import re
import sqlite3
import sys
from pathlib import Path
from server.crossrefs import OSIS

# CC BY-SA 4.0 ("free to use and copy under a Creative Commons Attribution Share-Alike 4.0 License", its
# repository and the LICENSE.txt with its data, checked 2026-10-07), credited to its author as the licence asks.
ATTRIBUTION = 'People, places and events from Theographic Bible Metadata by Robert Rouse (viz.bible), CC BY-SA 4.0'
LINK = re.compile(r'\[([^\]]+)\]\([^)]*\)')


def database(home):
    return Path(home) / 'people.sqlite3'


def plain(text):
    """Easton's Markdown links ([Gen. 25:26](/gen#Gen.25.26)) as their words."""
    return LINK.sub(r'\1', text or '').replace('  ', ' ').strip()


def year(value):
    """Theographic's astronomical years (0 = 1 BC) as an integer, or None."""
    try:
        return int(str(value).strip())
    except (TypeError, ValueError):
        return None


def number(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def load(home, folder):
    folder = Path(folder).expanduser()
    tables = {}
    for name in ['verses', 'people', 'places', 'events', 'peopleGroups']:
        path = folder / f'{name}.json'
        if not path.exists():
            raise ValueError(f'That folder needs Theographic’s {name}.json')
        tables[name] = json.loads(path.read_text(encoding='utf-8'))
    where = {}
    for v in tables['verses']:
        parts = v['fields'].get('osisRef', '').split('.')
        if len(parts) == 3 and parts[0] in OSIS:
            where[v['id']] = (OSIS[parts[0]], int(parts[1]), int(parts[2]))
    if len(where) < 30000:
        raise ValueError('verses.json looks incomplete')
    groups = {g['id']: g['fields'].get('groupName', '') for g in tables['peopleGroups']}
    people, places, events, mentions = [], [], [], []

    def describe(f):
        parts = f.get('dictText')
        return '\n\n'.join(plain(p) for p in parts) if isinstance(parts, list) and parts else plain(f.get('dictionaryText'))

    for p in tables['people']:
        f = p['fields']
        if not f.get('name'):
            continue
        people.append(dict(id=p['id'], slug=f.get('slug', ''), name=f['name'], display=f.get('displayTitle') or f['name'],
                           gender=f.get('gender', ''), birth=year(f.get('birthYear')), death=year(f.get('deathYear')),
                           also_called=f.get('alsoCalled', ''), description=describe(f), verse_count=f.get('verseCount', 0),
                           family=json.dumps({k: f.get(k, []) for k in ['father', 'mother', 'siblings', 'halfSiblingsSameFather',
                                                                        'halfSiblingsSameMother', 'partners', 'children']}),
                           groups=json.dumps([groups[g] for g in f.get('memberOf', []) if g in groups]),
                           events=json.dumps(f.get('timeline', []))))
        mentions += [('person', p['id'], *where[v]) for v in f.get('verses', []) if v in where]
    for p in tables['places']:
        f = p['fields']
        name = f.get('displayTitle') or f.get('kjvName') or f.get('esvName')
        if not name:
            continue
        places.append(dict(id=p['id'], slug=f.get('slug', ''), name=f.get('kjvName') or name, display=name,
                           feature=f.get('featureType', ''), subtype=f.get('featureSubType', ''),
                           lat=number(f.get('latitude') or f.get('openBibleLat')), lon=number(f.get('longitude') or f.get('openBibleLong')),
                           precision=f.get('precision', ''), aliases=f.get('aliases', ''), description=describe(f),
                           verse_count=f.get('verseCount', 0), events=json.dumps(f.get('eventsHere', []))))
        mentions += [('place', p['id'], *where[v]) for v in f.get('verses', []) if v in where]
    for e in tables['events']:
        f = e['fields']
        if not f.get('title'):
            continue
        # startDate is a year (-2245) or a day (0030-05-01): the year is its leading signed number.
        start = re.match(r'^-?\d+', str(f.get('startDate') or ''))
        events.append(dict(id=e['id'], title=f['title'], start=int(start[0]) if start else None,
                           approximate=1 if f.get('rangeFlag') else 0, duration=f.get('duration', ''),
                           sort_key=number(f.get('sortKey')), participants=json.dumps(f.get('participants', [])),
                           locations=json.dumps(f.get('locations', []))))
        mentions += [('event', e['id'], *where[v]) for v in f.get('verses', []) if v in where]
    target = database(home)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    try:
        db.executescript('''
            CREATE TABLE people(id TEXT PRIMARY KEY, slug TEXT, name TEXT, display TEXT, gender TEXT, birth INTEGER,
              death INTEGER, also_called TEXT, description TEXT, verse_count INTEGER, family TEXT, groups TEXT, events TEXT);
            CREATE TABLE places(id TEXT PRIMARY KEY, slug TEXT, name TEXT, display TEXT, feature TEXT, subtype TEXT,
              lat REAL, lon REAL, precision TEXT, aliases TEXT, description TEXT, verse_count INTEGER, events TEXT);
            CREATE TABLE events(id TEXT PRIMARY KEY, title TEXT, start INTEGER, approximate INTEGER, duration TEXT,
              sort_key REAL, participants TEXT, locations TEXT);
            CREATE TABLE mentions(kind TEXT, ident TEXT, book TEXT, chapter INTEGER, verse INTEGER);
            CREATE TABLE source(people INTEGER, places INTEGER, events INTEGER, attribution TEXT);''')
        for table, rows in [('people', people), ('places', places), ('events', events)]:
            keys = list(rows[0])
            db.executemany(f"INSERT INTO {table}({','.join(keys)}) VALUES({','.join('?' * len(keys))})",
                           ([r[k] for k in keys] for r in rows))
        db.executemany('INSERT INTO mentions VALUES(?,?,?,?,?)', mentions)
        db.execute('CREATE INDEX mentions_verse ON mentions(book,chapter,verse)')
        db.execute('CREATE INDEX mentions_ident ON mentions(kind,ident)')
        db.execute('CREATE INDEX people_name ON people(name COLLATE NOCASE)')
        db.execute('CREATE INDEX places_name ON places(name COLLATE NOCASE)')
        db.execute('INSERT INTO source VALUES(?,?,?,?)', (len(people), len(places), len(events), ATTRIBUTION))
        db.commit()
    finally:
        db.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    return {'people': len(people), 'places': len(places), 'events': len(events), 'mentions': len(mentions)}


def installed(home):
    return database(home).exists()


def connect_people(home):
    db = sqlite3.connect(database(home))
    db.row_factory = sqlite3.Row
    return db


def in_chapter(home, data):
    """Who and where a chapter names, and the events it tells, most-mentioned first."""
    if not installed(home):
        return {'installed': False, 'people': [], 'places': [], 'events': []}
    book, chapter = data.get('book'), int(data.get('chapter'))
    db = connect_people(home)
    try:
        found = {}
        for kind, table, name in [('person', 'people', 'display'), ('place', 'places', 'display'), ('event', 'events', 'title')]:
            extra = ', t.birth, t.death, t.gender' if kind == 'person' else ', t.feature, t.lat, t.lon' if kind == 'place' \
                else ', t.start, t.approximate'
            found[table] = [dict(r) | {'verses': [int(v) for v in r['verses'].split(',')]} for r in db.execute(f'''
                SELECT t.id, t.{name} AS name{extra}, GROUP_CONCAT(m.verse) AS verses, COUNT(*) AS times FROM mentions m
                JOIN {table} t ON t.id=m.ident WHERE m.kind=? AND m.book=? AND m.chapter=?
                GROUP BY t.id ORDER BY times DESC, MIN(m.verse)''', (kind, book, chapter))]
    finally:
        db.close()
    return {'installed': True, **found, 'attribution': ATTRIBUTION}


def in_box(home, data):
    """The most-named places inside a map's box, for labelling a journey."""
    if not installed(home):
        return {'installed': False, 'places': []}
    try:
        w, so, e, n = (float(data[k]) for k in ('west', 'south', 'east', 'north'))
    except (KeyError, TypeError, ValueError):
        raise ValueError('Give the map’s west, south, east and north')
    db = connect_people(home)
    try:
        rows = db.execute('''SELECT id,display AS name,lat,lon,verse_count FROM places WHERE lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?
            AND feature NOT IN ('Region','Water') ORDER BY verse_count DESC LIMIT ?''', (so, n, w, e, min(300, int(data.get('limit') or 16))))
        return {'installed': True, 'places': [dict(r) for r in rows]}
    finally:
        db.close()


def verses_page(study, places, offset, limit):
    order = {r[0]: r[1] for r in study.execute('SELECT book,MIN(book_order) FROM chapters GROUP BY book')}
    places = sorted(places, key=lambda p: (order.get(p[0], 99), p[1], p[2]))
    page = []
    for book, chapter, verse in places[offset:offset + limit]:
        text = study.execute("SELECT text FROM verses WHERE resource='NASB95' AND book=? AND chapter=? AND verse=? AND missing=0",
                             (book, chapter, verse)).fetchone()
        page.append({'book': book, 'chapter': chapter, 'verse': verse, 'text': text[0] if text else None})
    return page


def your_notes(study, places):
    places = set(places)
    return [dict(n) for n in study.execute('''SELECT n.id,n.book,n.chapter,n.start,n.end,n.quote,r.body FROM notes n
        JOIN revisions r ON r.id=n.revision WHERE n.deleted_at IS NULL''')
            if any((n['book'], n['chapter'], v) in places for v in range(n['start'], n['end'] + 1))]


def named(db, table, ids):
    if not ids:
        return []
    column = 'title' if table == 'events' else 'display'
    rows = db.execute(f"SELECT id,{column} AS name FROM {table} WHERE id IN ({','.join('?' * len(ids))})", ids).fetchall()
    found = {r['id']: r['name'] for r in rows}
    return [{'id': i, 'name': found[i]} for i in ids if i in found]


def entity(study, home, data):
    """A person, place or event: what the data says, every verse naming it (a page at a time, with
    your library's text), and your notes on any of those verses."""
    kind = data.get('kind')
    table = {'person': 'people', 'place': 'places', 'event': 'events'}.get(kind)
    if table is None:
        raise ValueError('Choose a person, place or event')
    if not installed(home):
        return {'installed': False}
    offset = max(0, int(data.get('offset') or 0))
    limit = min(100, int(data.get('limit') or 25))
    db = connect_people(home)
    try:
        row = db.execute(f'SELECT * FROM {table} WHERE id=?', (data.get('id'),)).fetchone()
        if not row:
            raise ValueError('Not found in the people and places data')
        item = dict(row)
        places = [(r['book'], r['chapter'], r['verse']) for r in db.execute(
            'SELECT book,chapter,verse FROM mentions WHERE kind=? AND ident=?', (kind, item['id']))]
        if kind == 'person':
            family = json.loads(item.pop('family'))
            item['family'] = {k: named(db, 'people', v) for k, v in family.items() if v}
            item['groups'] = json.loads(item['groups'])
            item['events'] = named(db, 'events', json.loads(item['events']))
        elif kind == 'place':
            item['events'] = named(db, 'events', json.loads(item['events']))
        else:
            item['participants'] = named(db, 'people', json.loads(item.pop('participants')))
            item['locations'] = named(db, 'places', json.loads(item.pop('locations')))
    finally:
        db.close()
    return {'installed': True, 'kind': kind, 'item': item, 'verses': len(places), 'offset': offset,
            'page': verses_page(study, places, offset, limit), 'notes': your_notes(study, places), 'attribution': ATTRIBUTION}


def find(home, kind, name):
    """People or places by name (or another name they're called), most-mentioned first."""
    table = {'person': 'people', 'place': 'places'}[kind]
    other = 'also_called' if kind == 'person' else 'aliases'
    db = connect_people(home)
    try:
        return [dict(r) for r in db.execute(f'''SELECT id,display AS name,verse_count FROM {table}
            WHERE name=? COLLATE NOCASE OR display LIKE ? OR {other} LIKE ? ORDER BY (name=? COLLATE NOCASE) DESC,
            verse_count DESC LIMIT 20''', (name, f'{name}%', f'%{name}%', name))]
    finally:
        db.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description='Load Theographic people, places and events into Words of Life.')
    parser.add_argument('folder', type=Path, help='the folder with verses, people, places, events and peopleGroups.json')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    c = load(home, args.folder)
    print(f"Loaded {c['people']:,} people, {c['places']:,} places and {c['events']:,} events "
          f"({c['mentions']:,} verse mentions). {ATTRIBUTION}.")
    return 0


if __name__ == '__main__':
    sys.exit(main())

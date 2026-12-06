"""An offline atlas of the Bible lands: Natural Earth's coastlines, lakes and rivers (public
domain), clipped once to the region and simplified, and the UBS Bible Routes (journeys drawn by
Leen Ritmeyer for the United Bible Societies, CC BY-SA 4.0). Loaded into `library.sqlite3` with
the rest of the open library; maps are drawn in the app from it, with no map service.

Coordinates are [longitude, latitude] in degrees, rounded to 0.001°.
"""
import json
import re
from pathlib import Path

REGION = (-12.0, 5.0, 80.0, 48.0)  # west, south, east, north: Spain to India, Ethiopia to the Black Sea
ROUTES_ATTRIBUTION = 'Bible routes © United Bible Societies 2023 (MARBLE; Leen Ritmeyer), CC BY-SA 4.0'
MAP_ATTRIBUTION = 'Coastlines, lakes and rivers: Natural Earth (public domain)'

SCHEMA = '''
CREATE TABLE geo(kind TEXT, west REAL, south REAL, east REAL, north REAL, coords TEXT);
CREATE TABLE routes(id INTEGER PRIMARY KEY, number TEXT, name TEXT, west REAL, south REAL, east REAL, north REAL, coords TEXT);
CREATE TABLE route_refs(route INTEGER, book TEXT, start INTEGER, finish INTEGER);
'''


def clip_ring(ring, west, south, east, north):
    """A polygon ring clipped to a rectangle (Sutherland–Hodgman)."""
    def clip(points, inside, cross):
        out = []
        if not points:
            return out
        prev = points[-1]
        for cur in points:
            if inside(cur):
                if not inside(prev):
                    out.append(cross(prev, cur))
                out.append(cur)
            elif inside(prev):
                out.append(cross(prev, cur))
            prev = cur
        return out

    def at_x(x):
        return lambda a, b: [x, a[1] + (x - a[0]) * (b[1] - a[1]) / ((b[0] - a[0]) or 1e-12)]

    def at_y(y):
        return lambda a, b: [a[0] + (y - a[1]) * (b[0] - a[0]) / ((b[1] - a[1]) or 1e-12), y]

    points = ring
    points = clip(points, lambda p: p[0] >= west, at_x(west))
    points = clip(points, lambda p: p[0] <= east, at_x(east))
    points = clip(points, lambda p: p[1] >= south, at_y(south))
    points = clip(points, lambda p: p[1] <= north, at_y(north))
    return points


def clip_line(line, west, south, east, north):
    """The runs of a line inside a rectangle (keeping the point either side, for continuity)."""
    inside = lambda p: west <= p[0] <= east and south <= p[1] <= north
    runs, current = [], []
    for i, p in enumerate(line):
        near = inside(p) or (i > 0 and inside(line[i - 1])) or (i + 1 < len(line) and inside(line[i + 1]))
        if near:
            current.append(p)
        elif current:
            runs.append(current)
            current = []
    if current:
        runs.append(current)
    return [r for r in runs if len(r) > 1]


def simplify(points, tolerance, closed=False):
    """Drops points closer than `tolerance` to the last kept one; rounds to 0.001°."""
    if len(points) < 3:
        return [[round(x, 3), round(y, 3)] for x, y in points]
    kept = [points[0]]
    for p in points[1:-1]:
        if abs(p[0] - kept[-1][0]) > tolerance or abs(p[1] - kept[-1][1]) > tolerance:
            kept.append(p)
    kept.append(points[-1])
    out = []
    for x, y in kept:
        q = [round(x, 3), round(y, 3)]
        if not out or q != out[-1]:
            out.append(q)
    return out if not closed or len(out) >= 4 else []


def bounds(points):
    xs = [p[0] for p in points]
    ys = [p[1] for p in points]
    return min(xs), min(ys), max(xs), max(ys)


def shapes(geometry):
    """(kind, coordinates) parts of a GeoJSON geometry: 'ring' for polygon rings, 'line' for lines."""
    t, c = geometry.get('type'), geometry.get('coordinates')
    if t == 'Polygon':
        return [('ring', r) for r in c]
    if t == 'MultiPolygon':
        return [('ring', r) for poly in c for r in poly]
    if t == 'LineString':
        return [('line', c)]
    if t == 'MultiLineString':
        return [('line', l) for l in c]
    if t == 'GeometryCollection':
        return [s for g in geometry.get('geometries', []) for s in shapes(g)]
    return []


def load(db, folder, log):
    """Builds the geo and routes tables from what Atlas/ holds; returns how many parts loaded."""
    db.executescript(SCHEMA)
    atlas = Path(folder) / 'Atlas'
    count = 0
    files = [('land', 'ne_10m_land.geojson'), ('lake', 'ne_10m_lakes.geojson'), ('river', 'ne_10m_rivers_lake_centerlines.geojson')]
    rows = []
    for kind, name in files:
        path = atlas / name
        if not path.exists():
            continue
        data = json.loads(path.read_text(encoding='utf-8'))
        for feature in data.get('features', []):
            for shape, coords in shapes(feature.get('geometry') or {}):
                coords = [p[:2] for p in coords]
                if not coords:
                    continue
                w, s, e, n = bounds(coords)
                if e < REGION[0] or w > REGION[2] or n < REGION[1] or s > REGION[3]:
                    continue
                if shape == 'ring':
                    clipped = simplify(clip_ring(coords, *REGION), 0.004, closed=True)
                    if clipped:
                        rows.append((kind, *bounds(clipped), json.dumps(clipped)))
                else:
                    for run in clip_line(coords, *REGION):
                        run = simplify(run, 0.004)
                        if len(run) > 1:
                            rows.append((kind, *bounds(run), json.dumps(run)))
        count = 1
    db.executemany('INSERT INTO geo VALUES(?,?,?,?,?,?)', rows)
    if count:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('natural-earth', 'atlas', 'Natural Earth (1:10m)', 'Natural Earth',
                                                                 MAP_ATTRIBUTION, len(rows), 0))
        log(f'Atlas: {len(rows):,} coastlines, lakes and rivers')
    routes = []
    for path in sorted((atlas / 'routes').glob('*.geojson')) if (atlas / 'routes').exists() else []:
        m = re.match(r'^(\d+[a-z]?)\.\s*(.*)$', path.stem)
        number, name = (m[1], m[2]) if m else ('', path.stem)
        try:
            data = json.loads(path.read_text(encoding='utf-8'))
        except ValueError:
            continue
        lines = []
        features = [data] if data.get('type') == 'Feature' else data.get('features') or []
        for feature in features:
            for shape, coords in shapes((feature or {}).get('geometry') or {}):
                if shape == 'line' and len(coords) > 1:
                    lines.append(simplify([p[:2] for p in coords], 0.002))
        lines = [l for l in lines if len(l) > 1]
        if not lines:
            continue
        w, s, e, n = bounds([p for l in lines for p in l])
        name = re.sub(r'^(GEN|EXO|NUM|JOS|JDG|1SA|2SA|1KI|2KI)\s+\d+\s+', '', name).strip().rstrip('.')
        routes.append((number, name.replace('_', ' '), w, s, e, n, json.dumps(lines)))
    if routes:
        db.executemany('INSERT INTO routes(number,name,west,south,east,north,coords) VALUES(?,?,?,?,?,?,?)', routes)
        # Where each journey is told (ROUTE_PASSAGES), for the Mac app, which reads this table.
        db.executemany('INSERT INTO route_refs VALUES(?,?,?,?)', [(ident, *ref) for ident, name in db.execute('SELECT id,name FROM routes')
                                                                  for ref in route_passages(name)])
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('ubs-routes', 'atlas', 'UBS Bible Routes', 'Routes',
                                                                 ROUTES_ATTRIBUTION, len(routes), 1))
        log(f'Bible routes: {len(routes)} journeys')
        count += 1
    return count


def view(db, data):
    """The coastlines, lakes and rivers inside a box (west, south, east, north), clipped to it and
    simplified for its size, for one map."""
    try:
        w, s, e, n = (float(data[k]) for k in ('west', 'south', 'east', 'north'))
    except (KeyError, TypeError, ValueError):
        raise ValueError('Give the map’s west, south, east and north')
    if not (e > w and n > s) or e - w > 60 or n - s > 45:
        raise ValueError('That map is too large')
    tolerance = max(e - w, n - s) / 500
    out = {'land': [], 'lake': [], 'river': []}
    for row in db.execute('SELECT kind,coords FROM geo WHERE east>=? AND west<=? AND north>=? AND south<=?', (w, e, s, n)):
        coords = json.loads(row[1])
        if row[0] == 'river':
            for run in clip_line(coords, w, s, e, n):
                run = simplify(run, tolerance)
                if len(run) > 1:
                    out['river'].append(run)
        else:
            ring = simplify(clip_ring(coords, w, s, e, n), tolerance, closed=True)
            if ring:
                out[row[0]].append(ring)
    return {'installed': True, **out, 'attribution': MAP_ATTRIBUTION}


# Where the Bible tells each journey (the UBS routes carry no references). Made by hand from the
# routes' names, only where the passage is plain; a name that could mean several passages
# ("David", "Capernaum to Jerusalem") is left without one rather than given a guess.
ROUTE_PASSAGES = {
    'Abram\'s Journey to Haran': 'Genesis 11:31-32', 'Abram\'s Journey to Shechem': 'Genesis 12:4-9',
    'Abram\'s Journey to Egypt': 'Genesis 12:10-20', 'Abram\'s Journey from the Negev to Egypt': 'Genesis 12:9-10',
    'Battle in the Siddim Valley': 'Genesis 14:1-12', 'Abram\'s Journey to Damascus': 'Genesis 14:13-16',
    'Abram meets Melchizedek': 'Genesis 14:17-24', 'Abram\'s Journey to Salem': 'Genesis 14:17-20',
    'Angels to Sodom': 'Genesis 19:1-11', 'Lot to Zoar': 'Genesis 19:15-23', 'Hebron to Gerar': 'Genesis 20:1-18',
    'Gerar to Moriah': 'Genesis 22:1-19', 'Land of Moriah': 'Genesis 22:1-19', 'Moriah to Beersheba': 'Genesis 22:19',
    'Isaac to Gerar': 'Genesis 26:1-6', 'Isaac to Beersheba': 'Genesis 26:23-25', 'Beersheba to Haran': 'Genesis 28:10-22',
    'Haran to Gilead': 'Genesis 31:17-25', 'Jacob to Bethel': 'Genesis 35:1-15', 'Joseph to Dothan': 'Genesis 37:12-17',
    'Judah to Timnah': 'Genesis 38:12-14', 'Joseph\'s brothers to Egypt': 'Genesis 42:1-5', 'Jacob to Goshen': 'Genesis 46:28-34',
    'Going to Egypt': 'Genesis 46:1-7', 'Jacob to Pharaoh': 'Genesis 47:7-10', 'Burial of Jacob': 'Genesis 50:7-14',
    'Moses to Midian': 'Exodus 2:11-22', 'Moses to Horeb': 'Exodus 3:1-12', 'Aaron to Horeb': 'Exodus 4:27-31',
    'Exodus Route1': 'Exodus 12:37-15:22; Numbers 33:1-15', 'Exodus Route2': 'Exodus 12:37-15:22; Numbers 33:1-15',
    'Spies': 'Numbers 13:1-33', 'Sihon and Og battle': 'Numbers 21:21-35', 'Balaam\'s Journey': 'Numbers 22:1-41',
    'Balaam\'s prophecies': 'Numbers 23:1-24:25', 'Blessings and Curses': 'Deuteronomy 27:11-26; Joshua 8:30-35',
    'Spies to Jericho': 'Joshua 2:1-24', 'Crossing the Jordan': 'Joshua 3:1-4:24', 'Capture of Jericho': 'Joshua 6:1-27',
    'Conquest of Ai': 'Joshua 7:2-8:29', 'Deception of The Gibeonites': 'Joshua 9:1-27', 'Battle against Gibeon': 'Joshua 10:1-15',
    'Southern campaign': 'Joshua 10:28-43', 'King of Hazor': 'Joshua 11:1-15', 'Nothern Campaign': 'Joshua 11:1-15',
    'Mesopotamian Invasion': 'Judges 3:7-11', 'Ehud\'s battle': 'Judges 3:12-30', 'Deborah': 'Judges 4:1-24',
    'Gideon': 'Judges 7:1-25', 'Abimelech': 'Judges 9:1-57', 'Jephthah': 'Judges 11:29-33', 'Samson': 'Judges 14:1-16:31',
    'Dan Migration': 'Judges 18:1-31', 'Benjamites': 'Judges 20:1-48', 'Ruth': 'Ruth 1:1-22', 'Hannah': '1 Samuel 1:1-28',
    'Ark Journeys': '1 Samuel 5:1-7:2', 'Samuel\'s Circuit': '1 Samuel 7:15-17', 'Saul\'s donkey': '1 Samuel 9:1-10:2',
    'Jabesh battle': '1 Samuel 11:1-11', 'Michmash battle 1': '1 Samuel 13:1-23', 'Michmash battle 2': '1 Samuel 14:1-23',
    'David and Goliath': '1 Samuel 17:1-58', 'Queen of Sheba': '1 Kings 10:1-13', 'Rehoboam to Shechem': '1 Kings 12:1-20',
    'Jeroboams wife': '1 Kings 14:1-18', 'Shishak': '1 Kings 14:25-28; 2 Chronicles 12:1-12', 'Zerah the Ethiopian': '2 Chronicles 14:9-15',
    'Ministry of Elijah': '1 Kings 17:1-24', 'Elijah on Mount Carmel': '1 Kings 18:20-46', 'Elijah to Sinai': '1 Kings 19:1-18',
    'Naboth\'s vineyard': '1 Kings 21:1-29', 'Elijah and Elisha': '2 Kings 2:1-14', 'Moab\'s Revolt': '2 Kings 3:4-27',
    'Moabite Rebellion': '2 Kings 3:4-27', 'Naaman': '2 Kings 5:1-27', 'Siege of Samaria': '2 Kings 6:24-7:20',
    'Elisha and Hazael': '2 Kings 8:7-15', 'Jehu': '2 Kings 9:1-10:36', 'Fall of Samaria': '2 Kings 17:1-6',
    'Sennacherib': '2 Kings 18:13-19:37', 'Sennacheribs defeat': '2 Kings 19:35-37', 'Uzziah': '2 Chronicles 26:6-8',
    'Neco': '2 Kings 23:29-35', 'Josiah': '2 Kings 23:29-30', 'Babylonian Exile': '2 Kings 25:1-21',
    'Gedaliah': 'Jeremiah 40:1-41:18', 'Babylon to Jerusalem': 'Ezra 1:1-2:70', 'Jonah': 'Jonah 1:1-3; Jonah 3:1-4',
    'Nazareth to Hebron': 'Luke 1:39-56', 'Nazareth to Bethlehem': 'Luke 2:1-7', 'Bethlehem to Egypt': 'Matthew 2:13-15',
    'Bethlehem-Egypt-Nazareth': 'Matthew 2:13-23', 'Bethabara and Aenon': 'John 1:28; John 3:22-24',
    'Nazareth to Capernaum': 'Matthew 4:12-17', 'Fishermen disciples': 'Mark 1:16-20', 'First miracle in Cana': 'John 2:1-11',
    'Preaching in the synagogues of Galilee': 'Mark 1:35-39', 'Jesus to Samaria': 'John 4:1-42', 'Second miracle in Cana': 'John 4:46-54',
    'Nain': 'Luke 7:11-17', 'Storm': 'Mark 4:35-41', 'Tyre Sidon': 'Mark 7:24-31', 'Transfiguration': 'Matthew 17:1-13',
    'Herod imprisons John the baptist': 'Mark 6:17-29', 'Raising Lazarus': 'John 11:1-44', 'Road to Emmaus': 'Luke 24:13-35',
    'Ascension in Bethany': 'Luke 24:50-53; Acts 1:9-12', 'Philip in Samaria': 'Acts 8:4-13',
    'Philip and the Ethiopian Eunuch': 'Acts 8:26-40', 'Saul on the Road to Damascus': 'Acts 9:1-25',
    'Paul to Arabia and back to Damascus': 'Galatians 1:15-17', 'Paul to Tarsus': 'Acts 9:26-30',
    'Peter in the Coastal Plain': 'Acts 9:32-10:48', 'Paul’s journey from Tarsus to Antioch': 'Acts 11:25-26',
    'First Missionary Journey': 'Acts 13:1-14:28', 'Second Missionary Journey': 'Acts 15:36-18:22',
    'Third Missionary Journey': 'Acts 18:23-21:17', 'Paul\'s Voyage to Rome': 'Acts 27:1-28:16',
}


def route_passages(name):
    """[(book, start, finish)] where a route's journey is told, as positions (Acts 13:1 is 13001)."""
    from server.library import BOOKS, position
    from server.references import parse_reference
    books = [(b, 150) for b in BOOKS]
    out = []
    for text in ROUTE_PASSAGES.get(name, '').split(';'):
        parsed = parse_reference(text.strip(), books) if text.strip() else None
        if parsed and 'ref' in parsed:
            r = parsed['ref']
            first = position(r['chapter'], r.get('verse', 1))
            last = position(r.get('endChapter', r['chapter']), r.get('endVerse', r.get('verse', 999) if 'endChapter' not in r else 999))
            out.append((r['book'], first, last))
    return out


def told_in(db, book, chapter):
    """The routes whose journey is told in a chapter."""
    from server.library import position
    lo, hi = position(chapter, 0), position(chapter, 999)
    found = []
    for ident, name in db.execute('SELECT id,name FROM routes ORDER BY id'):
        if any(b == book and start <= hi and finish >= lo for b, start, finish in route_passages(name)):
            found.append({'id': ident, 'name': name})
    return found


def route_list(db):
    return [dict(id=r[0], number=r[1], name=r[2]) for r in db.execute('SELECT id,number,name FROM routes ORDER BY id')]


def route(db, ident):
    r = db.execute('SELECT id,number,name,west,south,east,north,coords FROM routes WHERE id=?', (int(ident),)).fetchone()
    if not r:
        raise ValueError('That journey isn’t in the atlas')
    from server.library import label
    passages = [{'label': label(b, s, f), 'book': b, 'chapter': s // 1000, 'start': max(1, s % 1000),
                 'end': f % 1000 if f // 1000 == s // 1000 and f % 1000 < 999 else None} for b, s, f in route_passages(r[2])]
    return {'id': r[0], 'number': r[1], 'name': r[2], 'bounds': [r[3], r[4], r[5], r[6]], 'lines': json.loads(r[7]),
            'passages': passages, 'attribution': ROUTES_ATTRIBUTION}

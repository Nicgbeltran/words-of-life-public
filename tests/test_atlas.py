import io
import json
import sqlite3
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from server import atlas, library

# Made-up shapes in GeoJSON, not Natural Earth's or the UBS routes' data.
LAND = {'type': 'FeatureCollection', 'features': [
    {'type': 'Feature', 'geometry': {'type': 'Polygon', 'coordinates': [[[30, 30], [40, 30], [40, 35], [30, 35], [30, 30]]]}},
    {'type': 'Feature', 'geometry': {'type': 'Polygon', 'coordinates': [[[-100, 40], [-90, 40], [-90, 45], [-100, 40]]]}}]}
LAKES = {'type': 'FeatureCollection', 'features': [
    {'type': 'Feature', 'geometry': {'type': 'MultiPolygon', 'coordinates': [[[[35.5, 32.7], [35.6, 32.7], [35.6, 32.9], [35.5, 32.7]]]]}}]}
RIVERS = {'type': 'FeatureCollection', 'features': [
    {'type': 'Feature', 'geometry': {'type': 'LineString', 'coordinates': [[35.5, 33.0], [35.55, 32.5], [35.5, 31.8]]}}]}
JOURNEY = {'type': 'Feature', 'geometry': {'type': 'LineString', 'coordinates': [[36.1, 36.2], [33.0, 35.0], [30.7, 36.9]]}}


class AtlasTests(unittest.TestCase):
    def test_journeys_know_where_they_are_told(self):
        self.assertEqual(atlas.route_passages('First Missionary Journey'), [('Acts', 13001, 14028)])
        self.assertEqual(atlas.route_passages('Bethabara and Aenon'), [('John', 1028, 1028), ('John', 3022, 3024)])
        self.assertEqual(atlas.route_passages('David'), [])  # too many passages to name one
        db = sqlite3.connect(':memory:')
        db.execute('CREATE TABLE routes(id INTEGER PRIMARY KEY, number TEXT, name TEXT, west REAL, south REAL, east REAL, north REAL, coords TEXT)')
        db.executemany("INSERT INTO routes(number,name,coords) VALUES(?,?,'[]')",
                       [('175', 'First Missionary Journey'), ('176', 'Second Missionary Journey'), ('9', 'David')])
        self.assertEqual([r['name'] for r in atlas.told_in(db, 'Acts', 14)], ['First Missionary Journey'])
        self.assertEqual(atlas.told_in(db, 'Acts', 12), [])

        self.assertEqual(atlas.route(db, 1)['passages'], [{'label': 'Acts 13:1–14:28', 'book': 'Acts', 'chapter': 13, 'start': 1, 'end': None}])

    def test_clipping_and_simplifying(self):
        square = [[0, 0], [10, 0], [10, 10], [0, 10]]
        # The same ring, whichever corner it starts from.
        self.assertEqual(sorted(map(tuple, atlas.clip_ring(square, 5, -1, 20, 5))), [(5, 0), (5, 5), (10, 0), (10, 5)])
        self.assertEqual(atlas.clip_line([[0, 0], [1, 1], [2, 2], [3, 3], [9, 9]], 0.5, 0.5, 2.5, 2.5), [[[0, 0], [1, 1], [2, 2], [3, 3]]])
        self.assertEqual(atlas.simplify([[0, 0], [0.0001, 0], [0.5, 0.5], [1, 1]], 0.01), [[0, 0], [0.5, 0.5], [1, 1]])

    def test_loads_and_draws_a_region(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            folder = root / 'open' / 'Atlas'
            (folder / 'routes').mkdir(parents=True)
            for name, data in [('ne_10m_land', LAND), ('ne_10m_lakes', LAKES), ('ne_10m_rivers_lake_centerlines', RIVERS)]:
                (folder / f'{name}.geojson').write_text(json.dumps(data))
            (folder / 'routes' / '202. First Missionary Journey.geojson').write_text(json.dumps(JOURNEY))
            (folder / 'routes' / '061. Empty.geojson').write_text(json.dumps({'type': 'FeatureCollection', 'features': [None]}))
            with redirect_stdout(io.StringIO()):
                self.assertEqual(library.load(root / 'data', folder.parent), 2)
            home = root / 'data'
            view = library.atlas_view(home, {'west': 34, 'south': 31, 'east': 36, 'north': 33.5})
            # The land outside the region (America) was dropped at load; this map gets its corner of the square.
            self.assertEqual(len(view['land']), 1)
            self.assertEqual(sorted({tuple(p) for p in view['land'][0]}), [(34.0, 31.0), (34.0, 33.5), (36.0, 31.0), (36.0, 33.5)])
            self.assertEqual(len(view['lake']), 1)
            self.assertEqual(view['river'], [[[35.5, 33.0], [35.55, 32.5], [35.5, 31.8]]])
            routes = library.journeys(home, {})['routes']
            self.assertEqual(routes, [{'id': 1, 'number': '202', 'name': 'First Missionary Journey'}])
            one = library.journeys(home, {'id': '1'})
            self.assertEqual((one['lines'], one['bounds']), ([[[36.1, 36.2], [33.0, 35.0], [30.7, 36.9]]], [30.7, 35.0, 36.1, 36.9]))
            with self.assertRaises(ValueError):
                library.atlas_view(home, {'west': 0, 'south': 0, 'east': 90, 'north': 10})
            with self.assertRaises(ValueError):
                library.journeys(home, {'id': '99'})
            db = sqlite3.connect(home / 'library.sqlite3')
            self.assertEqual(db.execute("SELECT kind FROM sources WHERE id='ubs-routes'").fetchone()[0], 'atlas')
            # Where each journey is told, as a table for the Mac app.
            self.assertEqual(db.execute('SELECT route,book,start,finish FROM route_refs').fetchall(), [(1, 'Acts', 13001, 14028)])
            db.close()


if __name__ == '__main__':
    unittest.main()

"""The atlas's places, photographs and relief (server/geo.py) and the pictures' own rights
(server/media.py: Blake's Job, the UBS illustrations), with `wol place` and `wol pictures`, from
small made-up files in the sources' formats. None of it is any source's data."""
import io
import json
import sqlite3
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path

try:
    from PIL import Image
except ImportError:  # Pillow isn't in every Python here (Homebrew's 3.15 has none), and land.sh runs this suite
    raise unittest.SkipTest('needs Pillow (PIL) to make its test pictures')

from server import cli, geo, library, media, people
from server.store import connect, import_source
from test_crossrefs import chapter_file


def record(ident, **fields):
    return {'id': ident, 'fields': fields}


def jpeg(colour, size=(600, 600)):
    out = io.BytesIO()
    Image.new('RGB', size, colour).save(out, 'JPEG')
    return out.getvalue()


def png(colour, size=(470, 600)):
    out = io.BytesIO()
    Image.new('L', size, colour).save(out, 'PNG')
    return out.getvalue()


def thumb(file, image_id, credit='Made-up Photographer', role=None):
    return {'file': file, 'image_id': image_id, 'credit': credit, 'description': 'made-up view', **({'role': role} if role else {})}


# Two places named Aroer in different verses (never one place), and Emmaus with three sites.
ANCIENT = [
    {'id': 'aEmm', 'friendly_id': 'Emmaus', 'preceding_article': '', 'types': ['settlement'], 'geojson_file': '', 'kml_file': '',
     'translation_name_counts': {'Emmaus': 10},
     'verses': [{'sort': '42024013', 'osis': 'Luke.24.13'}],
     'identification_sources': {'s1': {'title': 'Emmaus', 'page': '3'}, 's2': {}},
     'identifications': [
         {'id': 'm1', 'id_source': 'modern', 'description': '<modern id="m1">Made-up Qal</modern>', 'class': 'human', 'types': [],
          'score': {'time_total': 338, 'vote_count': 21, 'time_r_squared': 0.42, 'time_slope': 7.7},
          'votes': {'tags': {'confidence_likely': 3, 'confidence_mostlikely': 1, 'confidence_possible': 13, 'confidence_unlikely': 3, 'unknown': 1}},
          'resolutions': [{'lonlat': '35.164190,31.792890', 'lonlat_type': 'point', 'description': 'x', 'paths': [[{'ancient_id': 'aEmm'}, {'modern_id': 'm1'}]]}]},
         {'id': 'aNico', 'id_source': 'ancient', 'description': 'another name for <ancient id="aNico">Nicopolis</ancient>', 'class': 'human',
          'types': [], 'score': {'time_total': 240, 'vote_count': 2}, 'votes': {'tags': {'confidence_possible': 2}},
          'resolutions': [{'lonlat': '34.989458,31.839300', 'lonlat_type': 'point', 'description': 'x',
                           'paths': [[{'ancient_id': 'aEmm'}, {'ancient_id': 'aNico'}, {'modern_id': 'm2'}]]}]},
         {'id_source': 'special', 'special': 'not_a_place', 'description': 'not a place', 'class': 'special', 'types': [],
          'score': {'time_total': 0, 'vote_count': 1}, 'votes': {'tags': {'unknown': 1}}, 'resolutions': []}],
     'extra': json.dumps({'associations': [
         {'modern_id': 'm1', 'name': 'Made-up Qal', 'score': 338, 'identification_ids': [[0, 0]], 'thumbnail': thumb('m1.i1.jpg', 'i1')},
         {'modern_id': 'm2', 'name': 'Made-up Nicopolis', 'score': 240, 'identification_ids': [[1, 0]], 'thumbnail': thumb('m2.i2.jpg', 'i2')},
         {'modern_id': 'm3', 'name': 'Made-up Ruin', 'score': -17, 'identification_ids': [[0, 0]]}]})},
    {'id': 'aNico', 'friendly_id': 'Nicopolis', 'preceding_article': '', 'types': ['settlement'], 'geojson_file': '', 'kml_file': '',
     'verses': [], 'identifications': [], 'extra': '{}'},
    {'id': 'aAr1', 'friendly_id': 'Aroer 1', 'preceding_article': '', 'types': ['settlement'], 'geojson_file': '', 'kml_file': '',
     'translation_name_counts': {'Aroer': 10}, 'verses': [{'sort': '42024033'}, {'sort': '42024034'}],
     'identifications': [{'id': 'm4', 'id_source': 'modern', 'description': 'x', 'class': 'human', 'types': [],
                          'score': {'time_total': 1000, 'vote_count': 1}, 'resolutions': [{'lonlat': '35.7,31.4', 'lonlat_type': 'point',
                                                                                       'description': 'x', 'paths': []}]}],
     'extra': json.dumps({'associations': [{'modern_id': 'm4', 'name': 'Made-up Arair', 'score': 1000, 'identification_ids': [[0, 0]],
                                            'thumbnail': thumb('m4.satellite.jpg', 'i4', 'Contains modified Copernicus Sentinel data', 'satellite')}]})},
    {'id': 'aAr2', 'friendly_id': 'Aroer 2', 'preceding_article': '', 'types': ['settlement'], 'geojson_file': '', 'kml_file': '',
     'translation_name_counts': {'Aroer': 2}, 'verses': [{'sort': '42024050'}],
     'identifications': [], 'extra': json.dumps({'associations': [{'modern_id': 'm5', 'name': 'Made-up Ararah', 'score': 400,
                                                                    'identification_ids': []}]})},
    # Another place one translation calls Aroer in a verse it shares with Theographic's Aroer.
    {'id': 'aShe', 'friendly_id': 'Made-up Sheshach', 'preceding_article': '', 'types': ['settlement'], 'geojson_file': '', 'kml_file': '',
     'translation_name_counts': {'Made-up Sheshach': 9, 'Aroer': 1}, 'verses': [{'sort': '42024035'}, {'sort': '42024040'}],
     'identifications': [], 'extra': '{}'},
]
MODERN = [
    {'id': 'm1', 'friendly_id': 'Made-up Qal', 'type': 'settlement', 'lonlat': '35.164190,31.792890', 'names': [{'name': 'Made-up Qal'}, {'name': 'Qal B'}],
     'precision': {'description': 'point in recent settlement', 'meters': 250}, 'coordinates_source': {'type': 'osm', 'url': 'https://example.org/osm'},
     'accuracy_claims': ['<source id="s1">Made-up Atlas</source>: on the <i>ridge</i>'], 'media': {'thumbnail': {'file': 'm1.i1.jpg'}}},
    {'id': 'm2', 'friendly_id': 'Made-up Nicopolis', 'type': 'settlement', 'lonlat': '34.989458,31.839300', 'names': [],
     'precision': {}, 'coordinates_source': {'type': 'wikidata', 'id': 'Q1'}, 'media': {}},
]
IMAGES = [
    {'id': 'i1', 'license': 'CC-BY-2.5', 'credit': 'Made-up Photographer', 'credit_url': 'https://example.org/i1',
     'descriptions': {'m1': 'ruins at <modern id="m1">Made-up Qal</modern>'}, 'thumbnails': {'m1': {'file': 'm1.i1.jpg', 'edits': ['crop']}}},
    {'id': 'i2', 'license': 'copyright', 'credit': 'Someone', 'thumbnails': {'m2': {'file': 'm2.i2.jpg'}}},  # left out
    {'id': 'i4', 'license': 'sentinel', 'role': 'satellite', 'credit': 'Contains modified Copernicus Sentinel data 2019',
     'descriptions': {'m4': 'satellite view'}, 'thumbnails': {'m4': {'file': 'm4.satellite.jpg'}}},
]
SOURCES = [{'id': 's1', 'display_name': 'Made-up Atlas (1999)', 'year': 1999, 'url': 'https://example.org/atlas'},
           {'id': 's2', 'display_name': 'Made-up Dictionary (1975)', 'year': 1975}]
UBS_XML = '''<?xml version="1.0"?>
<BibleImages>
  <BibleImage Id="WEB-1_olive" Type="IMG"><Collection>WEB</Collection><FileName>WEB-1_olive.jpg</FileName>
    <Copyright>© Made-up Person, CC BY-SA 3.0, via Wikimedia Commons</Copyright>
    <Definitions><Definition LanguageCode="en"><Title>Olive</Title><Description>A made-up olive tree</Description></Definition></Definitions>
    <References><Reference>04202401300002</Reference><Reference>04202401400002</Reference><Reference>04202402000002</Reference></References></BibleImage>
  <BibleImage Id="PTZ-1_lamp" Type="IMG"><Collection>PRITZ</Collection><FileName>PTZ-1_lamp.png</FileName>
    <Copyright>© Made-up Pritz by United Bible Societies</Copyright>
    <Definitions><Definition LanguageCode="en"><Title></Title><Description></Description></Definition></Definitions>
    <References><Reference>04202403300010</Reference></References></BibleImage>
  <BibleImage Id="WEB-2_x" Type="IMG"><Collection>WEB</Collection><FileName>WEB-2_x.jpg</FileName>
    <Copyright>Source unknown</Copyright><References><Reference>04202401300002</Reference></References></BibleImage>
  <BibleImage Id="OAI-1_x" Type="ILL"><Collection>OPEN-AI</Collection><FileName>OAI-1_x.png</FileName>
    <Copyright>Image generated by ChatGPT using OpenAI technology</Copyright></BibleImage>
</BibleImages>'''


class RightsTests(unittest.TestCase):
    def test_a_rights_line_names_a_licence_or_the_picture_stays_out(self):
        self.assertEqual(media.licence_of('© H. Zell, CC BY-SA 3.0, via Wikimedia Commons'),
                         ('CC BY-SA 3.0', 'https://creativecommons.org/licenses/by-sa/3.0/'))
        self.assertEqual(media.licence_of('Walters Art Museum, Public domain, CC BY-SA 3.0')[0], 'CC BY-SA 3.0')  # the strictest
        self.assertEqual(media.licence_of('© Marcin, CCA-SA 3.0, via Wikimedia Commons')[0], 'CC BY-SA 3.0')
        self.assertEqual(media.licence_of('© Ben, CC BY 2.0, via Wikimedia Commons')[0], 'CC BY 2.0')
        self.assertEqual(media.licence_of('Gary Todd, Israel Museum, CC0, via Wikimedia Commons')[0], 'CC0')
        self.assertEqual(media.licence_of('Matson Collection, Library of Congress, Public domain'), ('Public domain', ''))
        self.assertEqual(media.licence_of('© Carsten (GNU Free Documentation License), via Wikimedia Commons')[0], 'GFDL')
        self.assertEqual(media.licence_of("© Giovanni, Attribution, via Wikimedia Commons")[0], 'Attribution')
        for line in ['Source unknown', '© Doron Horovitz, Israel Government Press Office', '© Unknown - Wikimedia Commons',
                     '© Free Bible Images © David Padfield', '© Pixabay', '']:
            self.assertIsNone(media.licence_of(line), line)
        self.assertEqual(media.ubs_rights('PRITZ', '© Ray Pritz by United Bible Societies')[0], 'CC BY-SA 4.0')
        self.assertEqual(media.ubs_rights('UBS', '© Katja, CC BY-SA 3.0, via Wikimedia Commons')[0], 'CC BY-SA 3.0')  # its own line
        self.assertIsNone(media.ubs_rights('OPEN-AI', 'OpenAI'))
        self.assertIsNone(media.ubs_rights('WEB', 'Image generated by ChatGPT, CC0'))
        self.assertIsNone(media.ubs_rights('FAUNA', ''))
        # A labelled drawing comes in once, in English.
        self.assertTrue(all(media.OTHER_LABELS.search(f) for f in ['BOT-0019_keystone_hans.jpg', 'X_hant.jpg', 'X_sp.jpg', 'X_prt.png']))
        self.assertFalse(any(media.OTHER_LABELS.search(f) for f in ['BOT-0019_keystone_en.jpg', 'PTZ-0124_sinai_desert.jpg']))

    def test_every_blake_plate_names_verified_passages(self):
        self.assertEqual(len(media.BLAKE_PLATES), 22)  # the title page and 21 plates
        for order, (file, words, job, others) in enumerate(media.BLAKE_PLATES):
            refs = media.passages(job) + media.passages(others)
            if order:
                self.assertTrue(refs and all(b == 'Job' for b, _, _ in media.passages(job)), file)
        self.assertEqual(media.passages('Job 38:1-2; Psalm 104:3'), [('Job', 38001, 38002), ('Psalms', 104003, 104003)])
        self.assertEqual(media.ubs_ranges([(42, 24, 13), (42, 24, 14), (42, 24, 20), (1, 1, 1)]),
                         [('Genesis', 1001, 1001), ('Luke', 24013, 24014), ('Luke', 24020, 24020)])


class AtlasAndPicturesTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.folder = root / 'open'
        geo_folder = self.folder / geo.FOLDER
        geo_folder.mkdir(parents=True)
        for name, rows in [('ancient', ANCIENT), ('modern', MODERN), ('image', IMAGES), ('source', SOURCES)]:
            (geo_folder / f'{name}.jsonl').write_text('\n'.join(json.dumps(r) for r in rows))
        with zipfile.ZipFile(geo_folder / 'thumbnails.zip', 'w') as z:
            for name in ['m1.i1.jpg', 'm2.i2.jpg', 'm4.satellite.jpg']:
                z.writestr(name, jpeg('olive', (512, 512)))
        # A whole made-up world at 1 pixel a degree, the region in the middle (west -12 is pixel 168).
        tif = io.BytesIO()
        Image.new('RGB', (360, 180), 'tan').save(tif, 'TIFF')
        (self.folder / 'Atlas').mkdir()
        with zipfile.ZipFile(self.folder / geo.RELIEF_ZIP, 'w') as z:
            z.writestr('NE2_LR_LC_SR.tif', tif.getvalue())
            z.writestr('NE2_LR_LC_SR.tfw', '1.0\n0.0\n0.0\n-1.0\n-179.5\n89.5\n')
        # Theographic: one Emmaus and one Aroer in the verses only the first OpenBible Aroer shares.
        theo = self.folder / 'Theographic'
        theo.mkdir()
        verses = [record(f'v{n}', osisRef=f'Luke.24.{n}') for n in range(1, 54)] + [record(f'x{n}', osisRef=f'Gen.1.{n}') for n in range(1, 31000)]
        (theo / 'verses.json').write_text(json.dumps(verses))
        (theo / 'places.json').write_text(json.dumps([
            record('recEmmaus', kjvName='Emmaus', esvName='Emmaus', displayTitle='Emmaus', featureType='City', latitude='31.8',
                   longitude='34.9', verses=['v13']),
            record('recAroer', kjvName='Aroer', esvName='Aroer', displayTitle='Aroer', featureType='City', latitude='31.4',
                   longitude='35.7', verses=['v33', 'v34', 'v35'])]))
        (theo / 'people.json').write_text(json.dumps([record('cleopas', name='Cleopas', displayTitle='Cleopas', verses=['v18'])]))
        (theo / 'events.json').write_text(json.dumps([record('e1', title='Made-up walk', verses=['v13'])]))
        (theo / 'peopleGroups.json').write_text('[]')
        # Pictures: the UBS metadata and its fetched files, and Blake's book.
        ubs = self.folder / media.UBS_FOLDER
        (ubs / 'WEB').mkdir(parents=True)
        (ubs / 'PRITZ').mkdir()
        (ubs / 'ubs-release.xml').write_text(UBS_XML)
        (ubs / 'WEB' / 'WEB-1_olive.jpg').write_bytes(jpeg('green', (800, 1200)))
        (ubs / 'PRITZ' / 'PTZ-1_lamp.png').write_bytes(png(200))
        (ubs / 'WEB' / 'WEB-2_x.jpg').write_bytes(jpeg('red'))
        (self.folder / media.BLAKE_ZIP).parent.mkdir(parents=True)
        with zipfile.ZipFile(self.folder / media.BLAKE_ZIP, 'w') as z:
            for file, *_ in media.BLAKE_PLATES:
                z.writestr(f'images/{file}', png(120))
        # A study with Luke 24 and the people and places loaded.
        source = root / 'source'
        source.mkdir()
        (source / 'Lk 24.md').write_text(chapter_file('Luke', 24, 53, 'NT', 42))
        (source / 'Job 38.md').write_text(chapter_file('Job', 38, 41, 'OT', 18))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        people.load(self.home, theo)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_places_keep_every_possible_site_with_its_evidence(self):
        with redirect_stdout(io.StringIO()) as out:
            self.assertEqual(geo.main(['--data-home', str(self.home), str(self.folder)]), 0)
        self.assertIn('Joined to Theographic: 2 of its places', out.getvalue())
        self.assertIn('1 left out for their licence', out.getvalue())
        db = geo.connect(self.home)
        emmaus = geo.place(db, 'aEmm')
        sites = emmaus['candidates']
        self.assertEqual([(c['name'], c['score'], c['confidence']) for c in sites],
                         [('Made-up Qal', 338, 'Possible'), ('Made-up Nicopolis', 240, 'Possible'), ('Made-up Ruin', -17, 'Doubted'),
                          ('Perhaps not a place at all (some read a name)', 0, 'Less likely')])
        self.assertEqual(sites[0]['votes'], '21 sources: 4 likely, 13 possible, 3 unlikely, 1 unsure')
        self.assertEqual(sites[0]['trend'], 'more favoured lately')
        self.assertTrue(sites[0]['osm'])
        self.assertEqual(sites[0]['claims'], ['Made-up Atlas: on the ridge'])
        self.assertEqual((sites[1]['how'], sites[1]['via']), ('another name for Nicopolis', 'Nicopolis'))
        self.assertEqual(sites[1]['coordinates_url'], 'https://www.wikidata.org/wiki/Q1')
        self.assertEqual(sites[0]['photo']['licence'], 'CC BY 2.5')
        self.assertIsNone(sites[1]['photo'])  # its photo is copyrighted: left out
        self.assertEqual([s['name'] for s in emmaus['sources']], ['Made-up Atlas (1999)', 'Made-up Dictionary (1975)'])
        # Same-named places are never merged: Theographic's Aroer shares verses with Aroer 1 only.
        self.assertEqual([p['name'] for p in geo.for_people_place(self.home, 'recAroer')], ['Aroer 1'])
        self.assertEqual(db.execute('SELECT COUNT(*) FROM links WHERE place=?', ('aAr2',)).fetchone()[0], 0)
        # A translation's spelling joins only a place sharing half of Theographic's verses (1 of 3 isn't).
        self.assertEqual(db.execute('SELECT COUNT(*) FROM links WHERE place=?', ('aShe',)).fetchone()[0], 0)
        photo = db.execute('SELECT width,height,satellite FROM photos WHERE id=?', ('m4.satellite',)).fetchone()
        self.assertEqual(tuple(photo), (geo.SATELLITE_SIDE, geo.SATELLITE_SIDE, 1))
        relief = db.execute('SELECT west,south,east,north,width,height FROM relief').fetchone()
        self.assertEqual(tuple(relief), (-12.0, 5.0, 80.0, 48.0, 92, 43))
        db.close()
        self.assertEqual([p['place_name'] for p in geo.chapter_photos(self.home, 'Luke', 24)], ['Aroer 1', 'Emmaus'])
        self.assertFalse(geo.stale(self.home, self.folder))
        # wol place: the sites with their share, never one coordinate alone.
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'place', 'Emmaus'], out, io.StringIO()), 0)
        text = out.getvalue()
        self.assertIn('Where it was (Emmaus, OpenBible', text)
        self.assertIn('Made-up Qal (31.7929, 35.1642): Possible, 34%', text)
        self.assertIn('photo: ruins at Made-up Qal — Made-up Photographer, CC BY 2.5', text)
        self.assertIn('coordinates from OpenStreetMap (ODbL 1.0)', text)

    def test_pictures_with_their_rights_by_passage(self):
        db = sqlite3.connect(':memory:')
        db.executescript(library.SCHEMA)
        with redirect_stdout(io.StringIO()):
            self.assertEqual(media.load(db, self.folder, print, None, library.osis_range), 2)  # Blake and UBS
        rows = db.execute('SELECT source,title,creator,licence,caption FROM pictures ORDER BY id').fetchall()
        blake = [r for r in rows if r[0] == 'blake-job']
        self.assertEqual(len(blake), 22)
        self.assertEqual(blake[13][1], 'Plate 13: Then the Lord answered Job out of the Whirlwind')
        self.assertEqual(blake[13][4], 'Engraved with Job 38:1–2, Job 38:28; in its margins also Psalm 104:3.')
        ubs = [r for r in rows if r[0] == 'ubs-images']
        self.assertEqual([(r[1], r[3]) for r in ubs], [('Olive', 'CC BY-SA 3.0'), ('Lamp', 'CC BY-SA 4.0')])  # unknown and AI left out
        self.assertEqual(ubs[0][2], '© Made-up Person, CC BY-SA 3.0, via Wikimedia Commons')  # its original credit kept
        size = Image.open(io.BytesIO(db.execute("SELECT image FROM pictures WHERE title='Olive'").fetchone()[0])).size
        self.assertEqual(max(size), media.UBS_LONGEST)
        found = media.for_passage(db, 'Luke', 24013, 24013)
        self.assertEqual([(c['source'], [p['title'] for p in c['pictures']]) for c in found], [('ubs-images', ['Olive'])])
        self.assertEqual(found[0]['pictures'][0]['passages'], ['Luke 24:13–14', 'Luke 24:20'])
        self.assertEqual([c['source'] for c in media.for_passage(db, 'Job', 38001, 38001)], ['blake-job'])
        db.commit()
        target = sqlite3.connect(library.database(self.home))
        db.backup(target)
        target.close()
        db.close()
        with redirect_stdout(io.StringIO()):
            geo.build(self.home, self.folder)
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'pictures', 'Job 38:7'], out, io.StringIO()), 0)
        self.assertIn('Plate 14: When the morning Stars sang together', out.getvalue())
        self.assertIn('William Blake (invented and engraved 1825, published 1826), Public domain', out.getvalue())
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'pictures', 'Luke 24', '--json'], out, io.StringIO()), 0)
        result = json.loads(out.getvalue())
        self.assertEqual(result['collections'][0]['pictures'][0]['licence_url'], 'https://creativecommons.org/licenses/by-sa/3.0/')
        self.assertEqual([p['place_name'] for p in result['place_photos']], ['Aroer 1', 'Emmaus'])


if __name__ == '__main__':
    unittest.main()

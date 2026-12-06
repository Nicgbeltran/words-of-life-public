"""docs/app-map.json, the app map: it agrees with itself and with the code, one place reads as a
card, and the page builds from it with every tool it had."""
import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).parent.parent
spec = importlib.util.spec_from_file_location('app_map', ROOT / 'scripts/app_map.py')
app_map = importlib.util.module_from_spec(spec)
spec.loader.exec_module(app_map)

# The screen files on no place when the check began (lane map-levels, 2026-12-05). The map's
# `unplaced` may only hold names from this list, so it can shrink and never grow: a new screen file
# gets a place, or a line under `helpers`, in the landing that adds it, and an unplaced file that is
# renamed gets a place then. When a lane places files, take them off here in the same landing.
UNPLACED_WHEN_THE_CHECK_BEGAN = frozenset((
    'Mac/MousePenGestures.swift',
    'Mac/StrokeTools.swift',
    'Views/AddToManuscript.swift',
    'Views/BiblicalTimelineViews.swift',
    'Views/BoardInkTiles.swift',
    'Views/BookViews.swift',
    'Views/CommentaryCompareSheet.swift',
    'Views/DiscourseArcViews.swift',
    'Views/HighlightViews.swift',
    'Views/InductiveLensBar.swift',
    'Views/KeyWordsObserveFirstViews.swift',
    'Views/LibraryStepView.swift',
    'Views/LiveNoteLinks.swift',
    'Views/NoteBracketLayer.swift',
    'Views/PrayerAmendmentSheet.swift',
    'Views/PrayerAnswerEpisodeSheet.swift',
    'Views/PrayerBoundaryViews.swift',
    'Views/PrayerDictation.swift',
    'Views/PrayerDispositionSheet.swift',
    'Views/PrayerHandAliasSheet.swift',
    'Views/PrayerHandoffViews.swift',
    'Views/PrayerHistoricalAliasRow.swift',
    'Views/PrayerLoadRecovery.swift',
    'Views/PrayerNamedViewsSheet.swift',
    'Views/PrayerPasteSheet.swift',
    'Views/PrayerPermissionSheet.swift',
    'Views/PrayerReminderWindow.swift',
    'Views/PrayerSheet.swift',
    'Views/PreachMode.swift',
    'Views/ReferenceSyncViews.swift',
    'Views/RenderingsSideBySide.swift',
    'Views/ReverseInterlinear.swift',
    'Views/SelectionSheets.swift',
    'Views/SermonAudioReplayViews.swift',
    'Views/SermonScrollBoard.swift',
    'Views/StudyHeatmapViews.swift',
    'Views/SynopsisViews.swift',
    'Views/TSKViews.swift',
    'Views/TopicalPlanViews.swift',
    'Views/VerseCardViews.swift',
    'Views/VerseStudyStrip.swift',
    'Views/VoiceCaptureViews.swift',
    'Views/WritingTrash.swift',
    'iOS/CanvasShapesTape.swift',
    'iOS/Diagnostics.swift',
    'iOS/DrawingCommandFocus.swift',
    'iOS/MemoryInkCanvas.swift',
    'iOS/MemoryPracticeField.swift',
    'iOS/OwnInk.swift',
    'iOS/PenGesturesPad.swift',
    'iOS/PrayerCommandFocus.swift',
))


def a_map(**more):
    m = {'areas': [{'id': 'a', 'name': 'A'}],
         'sections': [{'id': 'x', 'name': 'X', 'area': 'a', 'kind': 'window', 'sits': 'window', 'purpose': 'p', 'platforms': ['mac']}],
         'links': [], 'modes': []}
    m.update(more)
    return m


def a_native(tmp, *files):
    for f in files:
        (Path(tmp) / f).parent.mkdir(parents=True, exist_ok=True)
        (Path(tmp) / f).write_text('// a file')
    return Path(tmp)


class AppMapTests(unittest.TestCase):
    def test_the_map_agrees_with_itself_and_with_the_code(self):
        m = app_map.load()
        self.assertEqual(app_map.problems(m) + app_map.coverage(m), [],
                         'Fix docs/app-map.json (python3 scripts/app_map.py check)')

    def test_a_dangling_link_or_loop_is_caught(self):
        m = {'areas': [{'id': 'a', 'name': 'A'}],
             'sections': [{'id': 'x', 'name': 'X', 'area': 'a', 'kind': 'pane', 'purpose': 'p', 'platforms': ['mac'], 'sits': 'part', 'inside': ['y']},
                          {'id': 'y', 'name': 'Y', 'area': 'a', 'kind': 'pane', 'purpose': 'p', 'platforms': ['mac'], 'sits': 'part', 'inside': ['x']}],
             'links': [{'from': 'x', 'to': 'z', 'how': 'tap'}], 'modes': [{'id': 'm', 'in': 'q'}]}
        found = app_map.problems(m)
        self.assertTrue(any('unknown to' in f for f in found), found)
        self.assertTrue(any('inside itself' in f for f in found), found)
        self.assertTrue(any("mode 'm'" in f for f in found), found)

    def test_a_place_naming_a_file_that_is_gone_is_caught(self):
        m = a_map()
        m['sections'][0]['files'] = ['Views/Here.swift', 'Views/Gone.swift', 'Model/Gone.swift']
        with tempfile.TemporaryDirectory() as tmp:
            found = app_map.coverage(m, a_native(tmp, 'Views/Here.swift'))
        self.assertEqual(len(found), 2, found)
        self.assertTrue(all('Gone.swift (named by x)' in f for f in found), found)

    def test_a_screen_file_on_no_place_is_caught(self):
        with tempfile.TemporaryDirectory() as tmp:
            native = a_native(tmp, 'Views/A.swift', 'Views/Deep/B.swift', 'iOS/C.swift', 'Mac/D.swift', 'Model/E.swift')
            found = app_map.coverage(a_map(), native)
            # Views, iOS and Mac are the screens; a model file needs no place.
            self.assertEqual([f.split(' ')[0] for f in found], ['Mac/D.swift', 'Views/A.swift', 'Views/Deep/B.swift', 'iOS/C.swift'], found)
            self.assertTrue(all('Never add it to unplaced' in f for f in found), found)
            m = a_map(helpers=[{'file': 'Views/A.swift', 'why': 'shared'}], unplaced=['Views/Deep/B.swift', 'iOS/C.swift'])
            m['sections'][0]['files'] = ['Mac/D.swift']
            self.assertEqual(app_map.coverage(m, native), [])

    def test_a_file_in_two_buckets_or_gone_is_caught(self):
        with tempfile.TemporaryDirectory() as tmp:
            native = a_native(tmp, 'Views/A.swift', 'Views/B.swift')
            m = a_map(helpers=[{'file': 'Views/A.swift', 'why': 'shared'}, {'file': 'Views/Gone.swift', 'why': 'shared'}],
                      unplaced=['Views/A.swift', 'Views/B.swift', 'Views/B.swift'])
            m['sections'][0]['files'] = ['Views/B.swift']
            found = app_map.coverage(m, native)
        for want in ('Views/A.swift is under helpers and unplaced', 'Views/B.swift is under unplaced twice',
                     'Views/B.swift is under unplaced and named by x', 'Views/Gone.swift is under helpers but is not a file'):
            self.assertTrue(any(want in f for f in found), (want, found))
        self.assertTrue(any('needs a file and why' in f for f in app_map.problems(a_map(helpers=[{'file': 'Views/A.swift'}]))))

    def test_unplaced_only_shrinks(self):
        grown = sorted(set(app_map.load().get('unplaced', [])) - UNPLACED_WHEN_THE_CHECK_BEGAN)
        self.assertEqual(grown, [], 'unplaced only shrinks: give these a place in docs/app-map.json, or a line under '
                                    'helpers with why (python3 scripts/app_map.py show <place>)')

    def test_builds_are_his_build_and_the_public_edition(self):
        m = a_map()
        m['sections'][0]['builds'] = ['mine']
        self.assertTrue(any('builds must be some of his, public' in f for f in app_map.problems(m)))
        m['sections'][0]['builds'] = ['his']
        self.assertEqual(app_map.problems(m), [])
        self.assertIn('· his build', app_map.card(m, m['sections'][0], rows=[]))
        self.assertNotIn('public edition', app_map.card(m, m['sections'][0], rows=[]))
        del m['sections'][0]['builds']
        self.assertIn('his build and public edition', app_map.card(m, m['sections'][0], rows=[]))

    def test_one_place_reads_as_a_card(self):
        m = app_map.load()
        kind, reader = app_map.find(m, 'reader')
        self.assertEqual((kind, reader['id']), ('section', 'reader'))
        card = app_map.card(m, reader)
        for want in (reader['purpose'], 'Sits: Mac, iPad: one of the main tabs, inside Tiles [tiles]; iPhone: one of the bottom bar’s six tabs', 'Worth knowing: ', 'How you get here (',
                     'Where you can go (', '… ', 'On it (', 'Opens over it (',
                     'Code (native/WordsOfLife/): ', 'Decisions: ', 'From the code map'):
            self.assertIn(want, card)
        self.assertLess(len(card.splitlines()), 80, 'a card stays short; --all gives every way in and out')
        self.assertGreater(len(app_map.card(m, reader, every=True).splitlines()), len(card.splitlines()))
        self.assertEqual(app_map.find(m, 'Area:Library')[0], 'area')
        self.assertIn('[area:library]', app_map.area_card(m, app_map.find(m, 'area:library')[1]))
        kind, close = app_map.find(m, 'no such place at all')
        self.assertIsNone(kind)
        self.assertEqual(app_map.find(m, 'readr')[0], None)
        self.assertIn('reader', app_map.find(m, 'readr')[1])

    def test_the_decisions_a_place_names(self):
        s = {'purpose': 'A strip (decision 118), amending decisions 117 and 152.', 'notes': 'See Decision 93; lane 7 is not one.'}
        self.assertEqual(app_map.decisions_of(s), [93, 117, 118, 152])

    def test_a_card_is_not_given_its_hub_files_features(self):
        rows = [{'name': 'Its own', 'files': {'Views/Own.swift', 'Views/Hub.swift'}, 'tests': ['OwnTests', 'OwnUITests']}]
        rows += [{'name': f'Another {i}', 'files': {'Views/Hub.swift', f'Views/Other{i}.swift'}, 'tests': [f'Other{i}UITests']} for i in range(12)]
        m = a_map()
        m['sections'][0]['files'] = ['Views/Own.swift', 'Views/Hub.swift']
        got = app_map.derived(m, rows)['x']
        self.assertEqual([f['name'] for f in got['features']], ['Its own'])
        self.assertEqual(got['shots'], ['OwnUITests'])
        # A place with only the hub file still gets the hub's features, up to five.
        m['sections'][0]['files'] = ['Views/Hub.swift']
        self.assertEqual(len(app_map.derived(m, rows)['x']['features']), 5)

    def test_the_places_a_file_belongs_to(self):
        m = app_map.load()
        self.assertTrue(any('[reader]' in line for line in app_map.touching(m, 'native/WordsOfLife/Views/ReaderView.swift')))
        self.assertTrue(any(line.startswith('Views/ReaderView.swift: ') for line in app_map.touching(m, 'ReaderView.swift')))
        self.assertIn('a shared part', app_map.touching(m, 'Views/Theme.swift')[0])
        self.assertEqual(app_map.touching(m, 'Views/NoSuchFile.swift'), [])

    def test_the_command_answers_an_unknown_name_with_the_closest(self):
        run = subprocess.run([sys.executable, str(ROOT / 'scripts/app_map.py'), 'show', 'readr'], capture_output=True, text=True)
        self.assertEqual(run.returncode, 1)
        self.assertIn('Closest: ', run.stdout)
        run = subprocess.run([sys.executable, str(ROOT / 'scripts/app_map.py'), 'touching', 'ReaderView.swift'], capture_output=True, text=True)
        self.assertEqual(run.returncode, 0)
        self.assertIn('[reader]', run.stdout)

    def test_the_page_builds_with_every_tool_it_had(self):
        with tempfile.TemporaryDirectory() as tmp:
            page = app_map.build(Path(tmp) / 'index.html').read_text()
            local = app_map.build(Path(tmp) / 'local.html', inventory='../inventory/index.html').read_text()
        self.assertNotIn('%%', page.split('window.APP_MAP = ', 1)[0])
        self.assertNotIn('flowchart LR', page)
        script = page.split('window.APP_MAP = ', 1)[1].split(';\n', 1)[0]
        self.assertNotIn('</script', script.lower())
        data = json.loads(script.replace('<\\/', '</'))
        m = app_map.load()
        self.assertEqual(set(data['derived']), {s['id'] for s in m['sections']})
        self.assertEqual(data['buildNames'], {'his': 'Your build', 'public': 'Public edition'})
        # The copy to publish never links the gate's pictures (they hold the QA study's Scripture).
        self.assertIsNone(data['inventory'])
        self.assertIn('"inventory": "../inventory/index.html"', local)
        # The window drawn from the map (lane map-window), and every tool the page had before it.
        for want in ('id="picture"', 'id="legend"', 'id="here"', 'id="card"',                            # the picture and the one open place
                     'id="q"', 'id="results"', 'id="dev-mac"', 'id="dev-ipad"', 'id="dev-iphone"',         # Find, devices
                     'id="diff"', 'id="ways"', 'id="findings"', 'id="modes"', 'id="index"', 'id="unplaced"', 'id="counts"',
                     'Shortest way here, from', 'What leads here, and where it leads', 'Its own parts',    # the card
                     'Modes here', 'Worth knowing', 'For agents: code, decisions, tests',
                     'Decisions', 'From the code map', 'Pictures', 'Column tab',
                     'id="err"', 'window.APP_MAP_CHECK',                                                   # the page checks itself
                     "localStorage.getItem('wol-app-map-3')", "'#p-' + id", '[data-theme="dark"]'):         # kept choice, address, dark
            self.assertIn(want, page, want)
        # What the picture is laid out from, and this script's own answers the page compares its finders with.
        self.assertEqual(data['picture'], app_map.PICTURE)
        self.assertEqual([g['id'] for g in data['frame']['sidebar']], app_map.code_lists()['sidebarGroups'])
        self.assertEqual([w['title'] for w in data['ways']], [w[0] for w in app_map.WAYS])
        self.assertGreaterEqual(len(data['checks']['routes']), 20)
        self.assertTrue(all(r['path'] for r in data['checks']['routes']), 'each main way exists on each device it is drawn for')
        self.assertEqual([f['q'] for f in data['checks']['finds']], list(app_map.FIND_CHECKS))
        self.assertTrue(all(f['top'] for f in data['checks']['finds']))
        self.assertIn('sidebar reader', data['rows'])


if __name__ == '__main__':
    unittest.main()

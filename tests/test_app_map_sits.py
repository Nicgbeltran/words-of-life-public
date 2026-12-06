"""Where each place of the app map sits (lane map-window): `sits`, `inside`, the ways in, the code's
own lists of rows and tabs, and the shortest way from one place to another."""
import importlib.util
import re
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).parent.parent
spec = importlib.util.spec_from_file_location('app_map', ROOT / 'scripts/app_map.py')
app_map = importlib.util.module_from_spec(spec)
spec.loader.exec_module(app_map)

ALL = ['mac', 'ipad', 'iphone']


def place(pid, kind='page', sits='tab', inside=('tiles',), platforms=ALL, **more):
    s = {'id': pid, 'name': pid.title(), 'area': 'a', 'kind': kind, 'purpose': 'p', 'platforms': list(platforms), 'sits': sits}
    if inside:
        s['inside'] = dict(inside) if isinstance(inside, dict) else list(inside)
    s.update(more)
    return s


def a_window(*more, links=()):
    """A window with its tiles, a main tab, and whatever a test adds."""
    sections = [place('win', kind='window', sits='window', inside=None),
                place('tiles', kind='pane', sits='window-part', inside=['win']),
                place('home', sits='main-tab')] + list(more)
    return {'areas': [{'id': 'a', 'name': 'A'}], 'sections': sections, 'modes': [],
            'links': [{'from': 'win', 'to': 'home', 'how': 'the app opens on it', 'platforms': ALL}] + list(links)}


def link(a, b, how='tap', platforms=ALL):
    return {'from': a, 'to': b, 'how': how, 'platforms': list(platforms)}


class WhereAPlaceSitsTests(unittest.TestCase):
    def found(self, m, want):
        found = app_map.problems(m)
        self.assertTrue(any(want in f for f in found), (want, found))

    def test_a_window_built_by_the_rules_has_no_problems(self):
        self.assertEqual(app_map.problems(a_window()), [])

    def test_every_place_says_where_it_sits(self):
        m = a_window(place('x'), links=[link('home', 'x')])
        del m['sections'][-1]['sits']
        self.found(m, "'x' doesn't say where it sits")
        m['sections'][-1]['sits'] = 'somewhere'
        self.found(m, "'x' sits 'somewhere'")

    def test_sits_by_device_names_exactly_the_places_devices(self):
        m = a_window(place('x', kind='sheet', sits={'mac': 'over', 'ipad': 'beside-app'}, inside=['home']), links=[link('home', 'x')])
        self.found(m, "'x' sits by device but not for iphone")
        m['sections'][-1]['sits']['iphone'] = 'beside-app'
        self.found(m, "'beside-app' is the iPad’s only")
        m['sections'][-1]['sits']['iphone'] = 'over'
        self.assertEqual(app_map.problems(m), [])
        self.assertEqual(app_map.sits_on(m['sections'][-1], 'ipad'), 'beside-app')

    def test_parent_is_retired(self):
        m = a_window()
        m['sections'][-1]['parent'] = 'win'
        self.found(m, "'home' still has `parent`")

    def test_a_place_is_inside_something_unless_it_is_a_window_or_outside(self):
        m = a_window(place('bar', kind='bar', sits='part', inside=None))
        self.found(m, "'bar' doesn't say what it is inside")
        m['sections'][-1]['inside'] = ['nowhere']
        self.found(m, "'bar' is inside unknown place 'nowhere'")
        m['sections'][-1]['inside'] = ['home']
        self.assertEqual(app_map.problems(m), [])
        out = a_window(place('shortcut', kind='menu', sits='outside', inside=None), links=[link('shortcut', 'home')])
        self.assertEqual(app_map.problems(out), [])

    def test_a_place_is_not_on_a_device_its_container_is_not_on(self):
        m = a_window(place('phone-pane', kind='pane', sits='part', inside=['home'], platforms=['iphone']),
                     place('child', kind='bar', sits='part', inside=['phone-pane']))
        self.found(m, "'child' is on mac, but 'phone-pane', which it is inside, is not")
        m['sections'][-1]['inside'] = {'mac': ['home'], 'ipad': ['home'], 'iphone': ['phone-pane']}
        self.assertEqual(app_map.problems(m), [])
        self.assertEqual(app_map.inside_on(m['sections'][-1], 'iphone'), ['phone-pane'])

    def test_a_place_is_not_inside_itself(self):
        m = a_window(place('a1', kind='pane', sits='part', inside=['b1']), place('b1', kind='pane', sits='part', inside=['a1']))
        self.found(m, 'is inside itself')

    def test_kind_is_shape_and_agrees_with_sits(self):
        m = a_window(place('x', kind='sheet', sits='part', inside=['home']))
        self.found(m, "'x' is a sheet but sits 'part'")
        m = a_window(place('x', kind='column-tab', sits='column-tab'), links=[link('home', 'x')])
        self.found(m, "kind 'column-tab'")

    def test_kind_is_the_shape_on_the_widest_device(self):
        # A page that is a tab on the Mac and the iPad is a sheet over the page on the iPhone.
        m = a_window(place('x', kind='page', sits={'mac': 'tab', 'ipad': 'tab', 'iphone': 'over'}), links=[link('home', 'x')])
        self.assertEqual(app_map.problems(m), [])
        m = a_window(place('x', kind='bar', sits={'mac': 'over', 'ipad': 'part', 'iphone': 'part'}), links=[link('home', 'x')])
        self.found(m, "'x' is a bar but sits 'over' on mac")

    def test_an_opened_place_needs_a_way_in_and_a_part_does_not(self):
        m = a_window(place('sheet', kind='sheet', sits='over', inside=['home']))
        self.found(m, "'sheet' is opened (over) but no link leads to it")
        m['links'].append(link('home', 'sheet'))
        self.assertEqual(app_map.problems(m), [])
        part = a_window(place('strip', kind='bar', sits='part', inside=['home']))
        self.assertEqual(app_map.problems(part), [])

    def test_a_link_names_only_devices_both_ends_are_on(self):
        m = a_window(place('x', platforms=['mac', 'ipad'], inside=['tiles']), links=[link('home', 'x')])
        self.found(m, 'home -> x) names iphone, which x is not on')

    def test_an_exact_duplicate_link_is_caught_and_two_controls_are_not(self):
        m = a_window(place('x'), links=[link('home', 'x', 'a row'), link('home', 'x', 'a menu item')])
        self.assertEqual(app_map.problems(m), [])
        m['links'].append(link('home', 'x', 'a row'))
        self.found(m, 'home -> x is linked twice by the same control')

    def test_words_are_search_words(self):
        m = a_window(place('x', words='advent'), links=[link('home', 'x')])
        self.found(m, "'x' words must be a short list")
        m['sections'][-1]['words'] = ['Advent', 'whiteboard']
        self.assertEqual(app_map.problems(m), [])

    def test_the_card_says_where_a_place_sits(self):
        m = a_window(place('bar', kind='bar', sits='part', inside=['home']))
        card = app_map.card(m, m['sections'][-1], rows=[])
        self.assertIn('Sits: drawn on the page', card)
        self.assertIn('inside Home [home]', card)
        self.assertIn('On it (1): Bar [bar]', app_map.card(m, m['sections'][2], rows=[]))


class RouteTests(unittest.TestCase):
    def a_map(self):
        return a_window(
            place('bar', kind='bar', sits='part', inside=['home']),
            place('sheet', kind='sheet', sits='over', inside=['home']),
            place('far', sits='tab'),
            place('mac-only', sits='tab', platforms=['mac']),
            links=[link('bar', 'sheet', 'More'), link('sheet', 'far', 'Open'), link('home', 'far', 'a long way; a second step'),
                   link('home', 'mac-only', 'a Mac menu', ['mac']), link('mac-only', 'sheet', 'a button', ['mac'])])

    def test_the_shortest_way_counts_links_and_passes_through_what_is_on_a_page(self):
        m = self.a_map()
        self.assertEqual([(s['to'], s['how']) for s in app_map.route(m, 'home', 'sheet')],
                         [('bar', None), ('sheet', 'More')])
        self.assertEqual([s['to'] for s in app_map.route(m, 'home', 'far')], ['far'])
        self.assertEqual(app_map.route(m, 'home', 'home'), [])

    def test_a_part_reaches_what_its_page_reaches(self):
        self.assertEqual([(s['to'], s['how']) for s in app_map.route(self.a_map(), 'bar', 'far')],
                         [('home', None), ('far', 'a long way; a second step')])

    def test_a_route_is_one_devices(self):
        m = self.a_map()
        self.assertEqual([s['to'] for s in app_map.route(m, 'home', 'mac-only', 'mac')], ['mac-only'])
        self.assertIsNone(app_map.route(m, 'home', 'mac-only', 'iphone'))

    def test_a_sheet_does_not_reach_what_is_under_it(self):
        m = a_window(place('sheet', kind='sheet', sits='over', inside=['home']), place('far', sits='tab'),
                     links=[link('home', 'sheet'), link('home', 'far')])
        self.assertIsNone(app_map.route(m, 'sheet', 'far'))

    def test_the_route_as_text(self):
        text = app_map.route_text(self.a_map(), 'home', 'sheet', 'mac')
        self.assertIn('Home → Sheet on the Mac: 1 step', text)
        self.assertIn('on Home: Bar', text)
        self.assertIn('More → Sheet', text)
        self.assertIn('no way found', app_map.route_text(self.a_map(), 'home', 'mac-only', 'iphone'))


    def test_nothing_leads_on_from_a_part_that_shows_by_itself(self):
        m = a_window(place('banner', kind='bar', sits='part', inside=['home'], byItself=True), place('far', sits='tab'),
                     links=[link('banner', 'far', 'Open')])
        self.assertEqual(app_map.problems(m), [])
        self.assertIsNone(app_map.route(m, 'home', 'far'), 'no way says "wait for the banner"')
        self.assertEqual([(s['to'], s['how']) for s in app_map.route(m, 'banner', 'far')], [('far', 'Open')])
        self.assertEqual(app_map.unreachable(m), [], 'the banner does lead there, so the place is not lost')
        self.assertIn('(it shows by itself)', app_map.sits_text(m, m['sections'][-2]))
        m['sections'][-1]['byItself'] = True
        self.assertTrue(any("'far': `byItself`" in f for f in app_map.problems(m)), app_map.problems(m))

    def test_a_part_drawn_on_two_pages_does_not_join_them(self):
        m = a_window(place('other', sits='tab'), place('mid', sits='tab'),
                     place('player', kind='bar', sits='part', inside=['home', 'other']),
                     links=[link('home', 'mid', 'one'), link('mid', 'other', 'two')])
        self.assertEqual([s['to'] for s in app_map.route(m, 'home', 'other')], ['mid', 'other'])
        self.assertIsNone(app_map.route(m, 'player', 'mid'), 'which page it is on is not known, so it leads up to neither')

    def test_two_ways_of_one_link_take_the_busier_place_then_the_maps_order(self):
        def a_map(*more):
            return a_window(place('a', kind='bar', sits='part', inside=['home']), place('b', kind='bar', sits='part', inside=['home']),
                            place('goal', sits='tab'), place('far', sits='tab'),
                            links=[link('a', 'goal', 'by a'), link('b', 'goal', 'by b'), link('home', 'far')] + list(more))
        self.assertEqual(app_map.route(a_map(), 'home', 'goal')[-1]['how'], 'by a')
        self.assertEqual(app_map.route(a_map(link('b', 'far', 'also')), 'home', 'goal')[-1]['how'], 'by b')

    def test_a_way_prefers_what_is_in_front_of_him_then_the_rows_that_are_always_there(self):
        m = a_window(place('sidebar', kind='pane', sits='window-part', inside=['win']),
                     place('strip', kind='bar', sits='window-part', inside=['win']),
                     place('goal', sits='tab'), place('other', sits='tab'),
                     links=[link('strip', 'goal', 'a button in the strip'), link('strip', 'other', 'another'),
                            link('sidebar', 'goal', 'Goal'), link('other', 'goal', 'a button on the page')])
        self.assertEqual(app_map.route(m, 'other', 'goal')[-1]['how'], 'a button on the page', 'the page’s own control first')
        self.assertEqual(app_map.route(m, 'home', 'goal')[-1]['how'], 'a button in the strip', 'the busier place, until the code names the row')
        m['code'] = {'sidebarRows': {'goal': {'label': 'Goal', 'place': 'goal'}}}
        way = app_map.route(m, 'home', 'goal')
        self.assertEqual((way[-1]['from'], way[-1]['how']), ('sidebar', 'Goal'))
        self.assertEqual(sum(1 for s in way if s['how']), 1)
        self.assertEqual(app_map.route(m, 'other', 'goal')[-1]['how'], 'a button on the page', 'and still the page’s own control')

    def test_back_out_of_a_pushed_page_is_a_step_and_the_bottom_bar_is_still_there(self):
        m = a_window(place('bar', kind='bar', sits='window-part', inside=['win']), place('list', sits='tab'), place('far', sits='tab'),
                     place('detail', sits={'mac': 'tab', 'ipad': 'tab', 'iphone': 'pushed'},
                           inside={'mac': ['tiles'], 'ipad': ['tiles'], 'iphone': ['list']}),
                     links=[link('home', 'list', 'List'), link('list', 'detail', 'a row'), link('list', 'far', 'Far'),
                            link('home', 'detail', 'a card'), link('bar', 'home', 'Home tab')])
        self.assertEqual(app_map.problems(m), [])
        self.assertEqual([(s['to'], s['how']) for s in app_map.route(m, 'detail', 'far', 'iphone')], [('list', 'Back'), ('far', 'Far')])
        self.assertEqual([s['how'] for s in app_map.route(m, 'home', 'far', 'iphone')], ['List', 'Far'], 'not by the card and Back')
        self.assertEqual(len([s for s in app_map.route(m, 'detail', 'home', 'iphone') if s['how']]), 1, 'one step, not Back and then one')
        self.assertEqual([(s['to'], s['how']) for s in app_map.route(m, 'detail', 'bar', 'iphone')], [('win', None), ('bar', None)])

    def test_the_notes_tab_shows_one_of_its_views_at_a_time(self):
        m = a_window(place('notes', sits='tab'), place('far', sits='tab'),
                     place('v1', kind='pane', sits='notes-part', inside=['notes']), place('v2', kind='pane', sits='notes-part', inside=['notes']),
                     place('panel', kind='bar', sits='part', inside=['notes']),
                     links=[link('home', 'v1', 'open one'), link('home', 'notes', 'Notes'), link('panel', 'far', 'Far')])
        self.assertEqual(app_map.problems(m), [])
        self.assertEqual([(s['to'], s['how']) for s in app_map.route(m, 'home', 'v2')], [('notes', 'Notes'), ('v2', None)])
        self.assertEqual([(s['to'], s['how']) for s in app_map.route(m, 'v1', 'notes')], [('notes', None)])
        self.assertEqual([(s['to'], s['how']) for s in app_map.route(m, 'v1', 'far')], [('notes', None), ('panel', None), ('far', 'Far')])
        self.assertEqual([s['how'] for s in app_map.route(m, 'v1', 'v2') if s['how']], ['the app opens on it', 'Notes'],
                         'opening one view does not put the others in reach for nothing')
        self.assertEqual([s['how'] for s in app_map.route(m, 'panel', 'v2') if s['how']], ['the app opens on it', 'Notes'],
                         'nor does a part of the tab: which view is showing is not known')
        self.assertEqual(app_map.unreachable(m), [])

    def test_a_control_that_is_there_only_sometimes_is_on_a_way_only_when_there_is_no_other(self):
        m = a_window(place('mid', sits='tab'), place('goal', sits='tab'), place('rare', sits='tab'),
                     links=[dict(link('home', 'goal', 'a gloss under a word'), onlyWhen='while glosses show'),
                            link('home', 'mid', 'Mid'), link('mid', 'goal', 'Goal'),
                            dict(link('home', 'rare', 'a card at the end'), onlyWhen='at the end of the reading')])
        self.assertEqual(app_map.problems(m), [])
        self.assertEqual([s['how'] for s in app_map.route(m, 'home', 'goal')], ['Mid', 'Goal'], 'two sure links, not one that may not be there')
        self.assertEqual([s['how'] for s in app_map.route(m, 'home', 'rare')], ['a card at the end (only at the end of the reading)'])
        self.assertEqual(app_map.unreachable(m), [])
        m['links'][1]['onlyWhen'] = ' '
        self.assertTrue(any('`onlyWhen` says in a few words' in f for f in app_map.problems(m)))

    def test_the_ipads_menu_bar_needs_a_keyboard_so_no_way_leans_on_it_there(self):
        both = ['mac', 'ipad']
        m = a_window(place('menu', kind='menu', sits='menu-bar', inside=['win'], platforms=both),
                     place('mid', sits='tab'), place('goal', sits='tab'), place('help', sits='tab', platforms=both),
                     links=[link('menu', 'goal', 'Go › Goal ⌘G', both), link('home', 'mid', 'Mid'), link('mid', 'goal', 'Goal'),
                            link('menu', 'help', 'Help', both), link('win', 'menu', 'the menu bar', both)])
        self.assertEqual(app_map.problems(m), [])
        self.assertEqual([s['how'] for s in app_map.route(m, 'home', 'goal', 'mac') if s['how']], ['Go › Goal ⌘G'])
        self.assertEqual([s['how'] for s in app_map.route(m, 'home', 'goal', 'ipad') if s['how']], ['Mid', 'Goal'])
        self.assertEqual([s['how'] for s in app_map.route(m, 'home', 'help', 'ipad') if s['how']],
                         ['the menu bar (only with a keyboard attached)', 'Help'], 'the only way says what it needs')
        self.assertEqual(app_map.unreachable(m), [], 'and what only the menu bar opens can still be reached')


class FindTests(unittest.TestCase):
    def a_map(self):
        return a_window(
            place('board', sits='tab', words=['Advent', 'whole book']),
            place('plan', sits='tab', purpose='The reading plan for Advent.'),
            place('advent', sits='tab', name='Advent'),
            place('col', sits='column-tab', inside=['home'], name='Outline'),
            place('tabs-help', sits='tab', name='Help', purpose='What a column tab is.'),
            links=[link('home', 'board'), link('home', 'plan', 'Advent plan'), link('home', 'advent'), link('home', 'col'),
                   link('home', 'tabs-help')])

    def ids(self, query):
        return [s['id'] for s in app_map.search(self.a_map(), query)]

    def test_the_name_then_the_search_words_then_what_it_is_for(self):
        self.assertEqual(self.ids('advent'), ['advent', 'board', 'plan'])
        self.assertEqual(self.ids('Whole  BOOK'), ['board'])
        self.assertEqual(self.ids('adv'), ['advent', 'board', 'plan'], 'a word matches at its start')
        self.assertEqual(self.ids('vent'), [], 'and not in its middle')
        self.assertEqual(self.ids(''), [])

    def test_where_a_place_sits_said_whole_finds_it(self):
        self.assertEqual(self.ids('column tab'), ['col', 'tabs-help'])

    def test_the_control_that_leads_to_a_place_finds_it(self):
        self.assertEqual(self.ids('advent plan'), ['plan'])


class TheCodesOwnListsTests(unittest.TestCase):
    SIDEBAR = '''enum SidebarPlan {
    enum Group: String, CaseIterable {
        case read, write
    }
    enum Row: String, CaseIterable {
        // Read
        case today, bible
        // Write
        case notes, exportStudy

        var group: Group {
            switch self {
            case .today, .bible: .read
            case .notes, .exportStudy: .write
            }
        }
        var isSection: Bool {
            switch self {
            case .notes: true
            default: false
            }
        }
        var onPhoneTabs: Bool {
            switch self {
            case .today, .bible, .notes: true
            default: false
            }
        }
    }
}
'''
    TILES = '''struct Tiles {
    enum Tab {
        static let bible = "bible"
        static let today = "today"
        static func isBible(_ id: String) -> Bool { id == bible }
    }
}
enum PhoneTab: Hashable, CaseIterable {
    case today, bible, tabs
}
'''
    PAGES = '''enum TabPage: Hashable {
    /// Search.
    case search
    case verseStory(History.Reference)
    indirect case column(String)
    case vaultDocument(id: Int, at: Int?, block: Int? = nil)

    static let prefix = "page:"
    var id: String { "x" }
    private var parts: [String] {
        switch self {
        case .search: ["search"]
        }
    }
}
'''

    def native(self, tmp):
        for name, text in (('Model/SidebarPlan.swift', self.SIDEBAR), ('Model/Tiles.swift', self.TILES.split('enum PhoneTab')[0]),
                           ('App/TilesModel.swift', 'enum PhoneTab' + self.TILES.split('enum PhoneTab')[1]),
                           ('Model/TabPages.swift', self.PAGES)):
            (Path(tmp) / name).parent.mkdir(parents=True, exist_ok=True)
            (Path(tmp) / name).write_text(text)
        return Path(tmp)

    def test_the_lists_are_read_from_the_swift(self):
        with tempfile.TemporaryDirectory() as tmp:
            lists = app_map.code_lists(self.native(tmp))
        self.assertEqual(lists['sidebarRows'], ['today', 'bible', 'notes', 'exportStudy'])
        self.assertEqual(lists['sidebarGroups'], ['read', 'write'])
        self.assertEqual(lists['rowGroup'], {'today': 'read', 'bible': 'read', 'notes': 'write', 'exportStudy': 'write'})
        self.assertEqual(lists['rowIsSection'], ['notes'])
        self.assertEqual(lists['rowOnPhoneTabs'], ['today', 'bible', 'notes'])
        self.assertEqual(lists['mainTabs'], ['bible', 'today'])
        self.assertEqual(lists['phoneTabs'], ['today', 'bible', 'tabs'])
        self.assertEqual(lists['tabPages'], ['search', 'verseStory', 'column', 'vaultDocument'])

    def test_a_row_or_tab_the_map_lacks_and_one_the_code_lacks_are_caught(self):
        m = a_window(place('today-page'), links=[link('home', 'today-page')])
        m['code'] = {'sidebarRows': {'today': {'label': 'Today', 'place': 'today-page'},
                                     'exportStudy': {'label': 'Export Study…', 'none': 'writes a file; opens no place'},
                                     'gone': {'label': 'Gone', 'place': 'home'}},
                     'phoneTabs': {'today': {'label': 'Today', 'place': 'nowhere'}},
                     'mainTabs': {'bible': 'home', 'today': 'today-page'},
                     'tabPages': {'search': ['home', 'today-page'], 'verseStory': {'none': ''}}}
        with tempfile.TemporaryDirectory() as tmp:
            found = app_map.code_problems(m, self.native(tmp))
        for want in ("sidebarRows: the code has 'bible'", "sidebarRows: the code has 'notes'",
                     "sidebarRows: 'gone' is not in the code", "phoneTabs: 'today' names unknown place 'nowhere'",
                     "phoneTabs: the code has 'bible'", "tabPages: the code has 'column'",
                     "tabPages: 'verseStory' has no place and doesn't say why"):
            self.assertTrue(any(want in f for f in found), (want, found))
        self.assertFalse(any('mainTabs' in f or "'today'" in f and 'sidebarRows' in f or "'search'" in f for f in found), found)

    def test_a_row_names_a_place_the_sidebar_has_a_link_to(self):
        m = a_window(place('sidebar', kind='pane', sits='window-part', inside=['win']), place('today-page'),
                     links=[link('home', 'today-page')])
        m['code'] = {'sidebarRows': {'today': {'label': 'Today', 'place': 'today-page'}}}
        want = "code.sidebarRows: 'today' opens 'today-page', but no link leads there from 'sidebar'"
        with tempfile.TemporaryDirectory() as tmp:
            native = self.native(tmp)
            self.assertTrue(any(want in f for f in app_map.code_problems(m, native)))
            m['links'].append(link('sidebar', 'today-page', 'Today'))
            self.assertFalse(any('no link leads there' in f for f in app_map.code_problems(m, native)))


class TheRealMapTests(unittest.TestCase):
    def test_the_real_map_agrees_with_the_codes_own_lists(self):
        self.assertEqual(app_map.code_problems(app_map.load()), [], 'Fix `code` in docs/app-map.json (python3 scripts/app_map.py check)')

    def test_the_six_main_tabs_and_the_iphones_six(self):
        m = app_map.load()
        by_id = {s['id']: s for s in m['sections']}
        for name, entry in m['code']['mainTabs'].items():
            for pid in app_map.code_places(entry):
                self.assertEqual(app_map.sits_on(by_id[pid], 'mac'), 'main-tab', (name, pid))
        for name, entry in m['code']['phoneTabs'].items():
            for pid in app_map.code_places(entry):
                self.assertEqual(app_map.sits_on(by_id[pid], 'iphone'), 'main-tab', (name, pid))
        # The reading tab's name is the author's to choose; the map says what the bar says, whichever it is.
        bar = (app_map.ROOT / 'native/WordsOfLife/Views/PhoneRoot.swift').read_text()
        titled = re.search(r'barItem\(\.bible, title: "([^"]+)"', bar)
        self.assertIsNotNone(titled, 'PhoneRoot.swift no longer titles the reading tab with barItem(.bible, title:)')
        label = m['code']['phoneTabs']['bible']['label']
        self.assertEqual(label, titled.group(1))
        self.assertEqual(app_map.phone_sits_words(m)['tab'], f'an open tab the {label} tab pages through')
        renamed = dict(m, code=dict(m['code'], phoneTabs=dict(m['code']['phoneTabs'], bible={'label': 'Pages', 'place': 'reader'})))
        self.assertIn('the Pages tab pages through', app_map.phone_sits_words(renamed)['tab'])
        page = (app_map.ROOT / 'scripts/app_map_page.html').read_text()
        self.assertNotIn('tab pages through', page, 'the page takes these words from the map (phoneSitsWords)')

    def test_real_routes(self):
        m = app_map.load()
        way = app_map.route(m, 'today', 'word-study', 'mac')
        self.assertIsNotNone(way)
        self.assertLessEqual(sum(1 for s in way if s['how']), 3, way)
        self.assertIsNotNone(app_map.route(m, 'today', 'study-board', 'ipad'))
        self.assertIn('step', app_map.route_text(m, 'today', 'note-editor', 'iphone'))
        for device in app_map.PLATFORMS:
            for a, b in (('today', 'word-study'), ('reader', 'word-study'), ('reader', 'note-editor'), ('study-window', 'note-editor')):
                hows = [s['how'] for s in app_map.route(m, a, b, device) if s['how']]
                self.assertFalse([h for h in hows if '(only ' in h], (device, a, b, hows))
        ipad = app_map.route(m, 'study-window', 'drawing-box', 'ipad')
        self.assertFalse([s for s in ipad if s['to'].startswith('menu-')], 'the iPad’s menu bar needs a keyboard')
        self.assertEqual([s['how'] for s in app_map.route(m, 'study-window', 'reader', 'iphone') if s['how']], [m['code']['phoneTabs']['bible']['label'] + ' tab'])

    def test_real_finds(self):
        m = app_map.load()
        self.assertEqual(app_map.search(m, 'advent')[0]['id'], 'study-board', 'the Study board is what he built for Advent')
        self.assertIn('study-board', [s['id'] for s in app_map.search(m, 'whole book')][:3])
        columns = [s['id'] for s in m['sections'] if app_map.sits_on(s, 'mac') == 'column-tab']
        self.assertEqual([s['id'] for s in app_map.search(m, 'column tab')][:len(columns)], columns)
        self.assertEqual(sorted(columns), sorted(m['code']['tabPages']['column']))

    def test_every_place_can_be_reached_from_the_window_on_each_of_its_devices(self):
        m = app_map.load()
        lost = app_map.unreachable(m)
        self.assertEqual(lost, [], 'no way from the window to these on that device: give the place that opens each a link')


if __name__ == '__main__':
    unittest.main()

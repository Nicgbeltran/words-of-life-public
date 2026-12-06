import io
import json
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

from server import cli, mcp, timing

NOW = datetime(2026, 11, 9, 16, 0, tzinfo=timezone.utc)


def stamp(hours_ago):
    return (NOW - timedelta(hours=hours_ago)).isoformat().replace('+00:00', 'Z')


def stall(hours_ago, length, act='chapter.turn', scr='bible', ago=0.05, front=True, kind='ipad', v='0.154.0'):
    return dict(t=stamp(hours_ago), e='stall', d=length, scr=scr, act=act, ago=ago, front=front, kind=kind,
                model='iPad14,10', os='27.0.1', v=v, b='199')


def launch(hours_ago, event, length, prewarm=False, kind='ipad'):
    return dict(t=stamp(hours_ago), e=event, d=length, prewarm=prewarm, kind=kind, model='iPad14,10', os='27.0.1', v='0.154.0', b='199')


class TimingReadTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder = Path(self.temp.name)

    def write(self, name, rows, tail=''):
        (self.folder / name).write_text(''.join(json.dumps(row) + '\n' for row in rows) + tail)

    def read(self, **kw):
        return timing.read(self.folder, now=NOW, **kw)

    def test_the_arithmetic_by_action_screen_and_device(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.1), stall(2, 0.2), stall(3, 0.9), stall(4, 0.4, act='stroke', scr='box')])
        self.write('mac-bbbb.jsonl', [stall(1, 2.0, act='highlight.save', kind='mac')])
        result = self.read()
        self.assertEqual([d['device'] for d in result['devices']], ['ipad', 'mac'])
        ipad = result['devices'][0]
        self.assertEqual((ipad['stalls'], ipad['total'], ipad['longest']), (4, 1.6, 0.9))
        turn = ipad['by_action'][0]
        self.assertEqual((turn['name'], turn['count'], turn['median'], turn['p95'], turn['longest'], turn['total']),
                         ('chapter.turn', 3, 0.2, 0.9, 0.9, 1.2))
        self.assertEqual([r['name'] for r in ipad['by_screen']], ['bible', 'box'])

    def test_by_span_says_what_ran_in_each_stall(self):
        # Lane w1-ink: a stall's `w` names its largest spans (TimingWork.swift); "By span" adds them up, with "other"
        # for the time no span covers, and each named action's largest.
        rows = [dict(stall(1, 0.5, act='drawing box.stroke'), w={'leaf save': 0.3, 'page read': 0.1}),
                dict(stall(2, 0.2, act='drawing box.stroke'), w={'leaf save': 0.2}),
                dict(stall(3, 0.4, act='drawing box.tool'), w={'box body': 0.1, 'ZZCANARY/his words: far too long to be a span name': 0.2, 'room': 'x'}),
                stall(4, 0.9)]
        self.write('ipad-aaaa.jsonl', rows)
        ipad = self.read()['devices'][0]
        spans = {r['name']: r for r in ipad['by_span']}
        self.assertEqual(ipad['with_spans'], 3)
        self.assertEqual((spans['leaf save']['count'], spans['leaf save']['total'], spans['leaf save']['longest']), (2, 0.5, 0.3))
        self.assertEqual(spans['page read']['total'], 0.1)
        self.assertEqual(spans['other']['total'], 0.4)  # 0.1 of the first stall and 0.3 of the tool's
        self.assertFalse(any('ZZCANARY' in name for name in spans))
        self.assertNotIn('room', spans)
        stroke = next(a for a in ipad['spans_by_action'] if a['name'] == 'drawing box.stroke')
        self.assertEqual((stroke['stalls'], stroke['spans'][0]['name']), (2, 'leaf save'))
        text = timing.show(self.read())
        self.assertIn('By span (what ran in the 3 stalls that name it):', text)
        self.assertIn('leaf save: 2', text)
        self.assertIn('in drawing box.stroke (2): leaf save 0.50 s (2)', text)
        self.assertNotIn('ZZCANARY', text)

    def test_rows_without_spans_print_no_span_section(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.1)])
        self.assertEqual(self.read()['devices'][0]['by_span'], [])
        self.assertNotIn('By span', timing.show(self.read()))

    def test_only_the_period_asked_for(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.1), stall(24 * 8, 5.0)])
        self.assertEqual(self.read()['devices'][0]['longest'], 0.1)
        self.assertEqual(self.read(since='9d')['devices'][0]['longest'], 5.0)
        self.assertEqual(self.read(since='1h')['devices'][0]['stalls'], 1)

    def test_a_torn_line_is_left_out(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.1)], tail='{"t":"2026-11-09T15:00:00Z","e":"stall","d"')
        (self.folder / 'iphone-cccc.jsonl').write_text('not json\n[1,2]\n{"e":"stall","d":1}\n{"t":"nope","e":"stall","d":1}\n'
                                                       '{"t":5,"e":"stall","d":1}\n{"t":null,"e":"stall","d":1}\n'
                                                       '{"t":"2026-11-09T15:00:00","e":"stall","d":1}\n{"t":"2026-11-09","e":"stall","d":1}\n')
        result = self.read()
        self.assertEqual([d['device'] for d in result['devices']], ['ipad'])
        self.assertEqual(result['devices'][0]['stalls'], 1)

    def test_a_stall_far_from_any_action_is_the_screens(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.3, ago=9), stall(2, 0.3, act=None, ago=None, scr='today')])
        names = sorted(r['name'] for r in self.read()['devices'][0]['by_action'])
        self.assertEqual(names, [f'{timing.UNNAMED} (bible)', f'{timing.UNNAMED} (today)'])

    def test_with_the_app_not_in_front_it_is_counted_apart(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.3), stall(2, 8.0, front=False)])
        ipad = self.read()['devices'][0]
        self.assertEqual((ipad['stalls'], ipad['longest'], ipad['away']), (1, 0.3, 1))

    def test_launches_leave_prewarmed_ones_out(self):
        self.write('ipad-aaaa.jsonl', [launch(5, 'first-frame', 1.0), launch(3, 'first-frame', 3.0), launch(2, 'first-frame', 90.0, prewarm=True),
                                       launch(3, 'first-content', 3.5)])
        ipad = self.read()['devices'][0]
        self.assertEqual(ipad['first_frame'], dict(count=2, prewarmed=1, median=1.0, longest=3.0, last=3.0))
        self.assertEqual(ipad['first_content']['count'], 1)

    def test_one_device_and_one_version(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.1), stall(2, 0.7, v='0.153.0')])
        self.write('mac-bbbb.jsonl', [stall(1, 2.0, kind='mac')])
        self.assertEqual([d['device'] for d in self.read(device='mac')['devices']], ['mac'])
        self.assertEqual(self.read(version='0.153.0')['devices'][0]['longest'], 0.7)
        with self.assertRaises(ValueError):
            self.read(device='tv')

    def test_only_names_are_ever_printed(self):
        secret = 'In the beginning God created the heavens and the earth, and he wrote more here'
        self.write('ipad-aaaa.jsonl', [stall(1, 0.3, act=secret, scr=secret), dict(stall(2, 0.3, act='a\nb'), model='<x>')])
        result = self.read()
        text = timing.show(result) + json.dumps(result)
        self.assertNotIn('beginning', text)
        ipad = result['devices'][0]
        self.assertTrue(all(r['name'] == 'other' for r in ipad['by_action']))
        self.assertEqual({r['name'] for r in ipad['by_screen']}, {'bible', 'other'})

    def test_a_coarse_action_says_so(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.3, act='toolbar.page'), stall(2, 0.3, act='note.way.12'), stall(3, 0.3, act='chapter.turn')])
        names = sorted(r['name'] for r in self.read()['devices'][0]['by_action'])
        self.assertEqual(names, ['chapter.turn', 'note.way.12 (coarse)', 'toolbar.page (coarse)'])

    # MARK: Where a launch's time went (lane launch-phases)

    def phases(self, hours_ago, length, event='first-frame', **more):
        row = launch(hours_ago, event, length)
        row.update(ph={'init': 0.31, 'store': 0.9, 'model': 1.25, 'window': 1.6, 'layout': 1.7, 'laid out': round(length - 0.4, 3), 'frame': length},
                   sp={'inputs': round(length - 2.2, 3), 'leaves': round(length - 2.6, 3), 'marks': 0.14, 'text': 0.07},
                   n={'inputs': 1, 'leaves': 1, 'marks': 1, 'text': 2}, c={'main pieces': 812, 'main elements': 15010, 'worker pieces': 1524})
        row.update(more)
        return row

    def test_a_launch_says_where_its_time_went(self):
        self.write('ipad-aaaa.jsonl', [self.phases(30, 12.6, first=True, f=['cold words']), launch(20, 'first-frame', 2.0),
                                       self.phases(3, 4.71, ph={'init': 0.3, 'warmed': 0.8, 'layout': 1.2, 'frame': 4.71}),
                                       self.phases(3, 5.2, event='first-content')])
        ipad = self.read(since='3d')['devices'][0]
        frame = ipad['first_frame']
        self.assertEqual((frame['count'], frame['median'], frame['longest'], frame['last']), (3, 4.71, 12.6, 4.71))
        slowest, latest = frame['slowest'], frame['latest']
        self.assertEqual((slowest['seconds'], slowest['first'], slowest['noted'], slowest['late']), (12.6, True, ['cold words'], False))
        self.assertEqual(slowest['reached'][:3], [['init', 0.31], ['store', 0.9], ['model', 1.25]])
        self.assertEqual(slowest['reached'][-1], ['frame', 12.6], 'in the order they were reached')
        self.assertEqual(slowest['spent'][:2], [['inputs', 10.4, 1], ['leaves', 10.0, 1]], 'the longest first')
        self.assertEqual(slowest['spent'][-1], ['text', 0.07, 2])
        self.assertEqual(slowest['counted'], {'main elements': 15010, 'main pieces': 812, 'worker pieces': 1524})
        self.assertEqual((latest['seconds'], latest['first'], latest['version'], latest['build']), (4.71, False, '0.154.0', '199'))
        self.assertEqual(ipad['first_content']['latest']['seconds'], 5.2)
        text = timing.show(self.read(since='3d'))
        self.assertIn('    slowest, 12.60 s (0.154.0 (199), ' + stamp(30) + ', first launch of this build):', text)
        self.assertIn('      reached: init 0.31 · store 0.90 · model 1.25 · window 1.60 · layout 1.70 · laid out 12.20 · frame 12.60', text)
        self.assertIn('      spent: inputs 10.40 s (1) · leaves 10.00 s (1) · marks 0.14 s (1) · text 0.07 s (2)', text)
        self.assertIn('      counted: main elements 15010 · main pieces 812 · worker pieces 1524', text)
        self.assertIn('noted: cold words · the first layout began before the worker had decoded every piece', text)
        self.assertIn('    latest, 4.71 s (', text)
        self.assertIn('noted: every piece decoded before the first layout', text)

    def test_one_launch_with_phases_is_the_latest_and_the_slowest(self):
        self.write('ipad-aaaa.jsonl', [self.phases(3, 4.71)])
        text = timing.show(self.read())
        self.assertIn('    latest and slowest, 4.71 s (', text)
        self.assertEqual(text.count('reached:'), 1)

    def test_rows_without_phases_read_as_they_did(self):
        self.write('ipad-aaaa.jsonl', [launch(5, 'first-frame', 1.0), launch(3, 'first-frame', 3.0), launch(3, 'first-content', 3.5)])
        result = self.read()
        ipad = result['devices'][0]
        self.assertEqual(ipad['first_frame'], dict(count=2, prewarmed=0, median=1.0, longest=3.0, last=3.0))
        self.assertEqual(ipad['window_frame'], dict(count=0, prewarmed=0))
        self.assertEqual(ipad['settled'], dict(count=0, prewarmed=0))
        self.assertEqual(ipad['cut_short'], dict(count=0, launches=[], prewarmed_without_window=0))
        text = timing.show(result)
        self.assertIn('  First frame: 2 launches · median 1.00 s · longest 3.00 s · last 3.00 s', text)
        for absent in ('reached:', 'Window opened later', 'cut short', 'Launch over', 'ended'):
            self.assertNotIn(absent, text)

    def test_a_window_opened_later_and_a_launch_cut_short(self):
        late = self.phases(4, 9.7, event='window-frame', late=True, up=3021.5, ph={'window': 0.0, 'layout': 0.4, 'box': 2.1, 'frame': 9.7},
                           sp={'box': 5.5, 'upkeep': 1.2}, n={'box': 1, 'upkeep': 1}, c={})
        cut = self.phases(2, 9.87, event='launch-cut-short', first=True, last='layout', ph={'init': 0.3, 'window': 1.6, 'layout': 1.7},
                          sp={'mentions': 0.2}, n={'mentions': 1})
        cut.update({'in': 'leaves', 'at': 9.87, 'v': '0.156.6', 'b': '212'})
        self.write('ipad-aaaa.jsonl', [late, cut, stall(1, 0.2)])
        ipad = self.read()['devices'][0]
        self.assertEqual(ipad['first_frame'], dict(count=0, prewarmed=0), 'neither is a launch to its first frame')
        self.assertEqual((ipad['window_frame']['count'], ipad['window_frame']['latest']['up'], ipad['window_frame']['latest']['late']), (1, 3021.5, True))
        self.assertEqual(ipad['cut_short']['count'], 1)
        reached = ipad['cut_short']['launches'][0]
        self.assertEqual((reached['seconds'], reached['running'], reached['last'], reached['build'], reached['first']), (9.87, 'leaves', 'layout', '212', True))
        self.assertEqual((ipad['stalls'], ipad['version']), (1, '0.154.0'), 'the stalls are counted as before')
        text = timing.show(self.read())
        self.assertIn('  Window opened later, to its first frame: 1 launches · median 9.70 s', text)
        self.assertIn('the app had been running 3021.50 s', text)
        self.assertIn('      spent: box 5.50 s (1) · upkeep 1.20 s (1)', text)
        self.assertIn("  Launches ended while still being timed: 1 (by the system, a crash, or a quit: the log can't tell which)", text)
        self.assertIn('    cut short before its first frame, having reached, 9.87 s (0.156.6 (212), ' + stamp(2) + ', first launch of this build, in leaves):', text)
        self.assertIn('      reached: init 0.30 · window 1.60 · layout 1.70', text)

    def test_a_launch_out_of_sight_and_what_lane_launch_speed_names(self):
        # A push woke the iPad: the window was built with nobody watching. No launch time, but where its time went;
        # and one the system ended says it was out of sight too.
        unseen = self.phases(5, 13.4, event='launch-background', f=['background'],
                             ph={'init': 0.4, 'store': 1.1, 'files checked': 1.9, 'model': 2.2, 'aliased': 2.9, 'window': 3.9, 'sidebar': 4.0,
                                 'tiles': 4.6, 'page': 4.7, 'reader': 5.2, 'appeared': 7.3, 'layout': 8.2, 'laid out': 9.0, 'reading ready': 12.8},
                             sp={'stores': 0.6, 'books': 0.2, 'tabs': 0.3, 'missing files': 0.05, 'aliases': 0.4, 'sermon cards': 0.9,
                                 'index': 0.9, 'reading': 2.1, 'marks': 0.01},
                             n={'stores': 1, 'books': 1, 'tabs': 1, 'missing files': 2, 'aliases': 1, 'sermon cards': 1, 'index': 1, 'reading': 2, 'marks': 1}, c={})
        cut = self.phases(2, 9.9, event='launch-cut-short', f=['background', 'cold words'], last='layout', ph={'init': 0.3, 'window': 3.8, 'layout': 8.3},
                          sp={'mentions': 0.6}, n={'mentions': 1}, c={})
        cut.update({'in': 'reading', 'at': 9.9})
        self.write('ipad-aaaa.jsonl', [unseen, cut, stall(1, 0.2)])
        ipad = self.read()['devices'][0]
        self.assertEqual(ipad['first_frame'], dict(count=0, prewarmed=0), 'not a launch he waited for')
        self.assertEqual(ipad['settled'], dict(count=0, prewarmed=0))
        self.assertEqual((ipad['background']['count'], ipad['background']['latest']['noted']), (1, ['background']))
        self.assertEqual(dict((name, seconds) for name, seconds, _ in ipad['background']['latest']['spent'])['reading'], 2.1)
        self.assertEqual((ipad['cut_short']['launches'][0]['noted'], ipad['cut_short']['launches'][0]['running']), (['background', 'cold words'], 'reading'))
        text = timing.show(self.read())
        self.assertIn("  Launched out of sight, to its first frame's moment (not a launch he waited for): 1 launches · median 13.40 s", text)
        self.assertIn('files checked 1.90', text)
        self.assertIn('sidebar 4.00 · tiles 4.60 · page 4.70 · reader 5.20', text)
        self.assertIn('reading ready 12.80', text)
        self.assertIn('reading 2.10 s (2)', text)
        self.assertIn('missing files 0.05 s (2)', text)
        self.assertEqual(text.count('noted: the app was not in front'), 2, 'the row of its own, and the launch cut short')
        self.assertIn('      noted: the app was not in front · cold words', text)
        self.assertNotIn('noted: background', text)
        # A log from before the lane has no such rows and reads as it did.
        self.write('ipad-aaaa.jsonl', [self.phases(3, 4.71), stall(1, 0.2)])
        self.assertNotIn('out of sight', timing.show(self.read()))
        self.assertEqual(self.read()['devices'][0]['background'], dict(count=0, prewarmed=0))

    def test_a_launchs_end_and_one_ended_after_its_frame(self):
        settled = self.phases(3, 15.6, event='launch-settled', end='quiet', sp={'inputs': 3.4, 'upkeep': 9.1}, n={'inputs': 1, 'upkeep': 1})
        late = self.phases(3, 9.9, event='window-settled', late=True, up=3021.5, end='action', ph={'window': 0.0, 'frame': 0.4}, sp={'surfaces': 9.2}, n={'surfaces': 1})
        after = self.phases(2, 6.2, event='launch-cut-short', last='frame', ph={'init': 0.3, 'window': 1.6, 'frame': 4.7}, sp={}, n={})
        after.update({'in': 'upkeep', 'at': 6.2})
        self.write('ipad-aaaa.jsonl', [self.phases(3, 4.71), settled, late, after])
        ipad = self.read()['devices'][0]
        self.assertEqual((ipad['settled']['count'], ipad['settled']['latest']['end'], ipad['settled']['latest']['seconds']), (1, 'quiet', 15.6))
        self.assertEqual((ipad['window_settled']['latest']['end'], ipad['window_settled']['latest']['late']), ('action', True))
        self.assertEqual(ipad['first_frame']['count'], 1, 'the closing rows are no launches to a first frame')
        ended = ipad['cut_short']['launches'][0]
        self.assertEqual((ended['after_frame'], ended['running']), (True, 'upkeep'))
        text = timing.show(self.read())
        self.assertIn('  Launch over (its last felt stall): 1 launches · median 15.60 s', text)
        self.assertIn('over by quiet', text)
        self.assertIn('      spent: upkeep 9.10 s (1) · inputs 3.40 s (1)', text)
        self.assertIn('  Window opened later, over (its last felt stall): 1 launches · median 9.90 s', text)
        self.assertIn('    ended after its first frame, having reached, 6.20 s (0.154.0 (199), ' + stamp(2) + ', in upkeep):', text)
        self.assertNotIn('cut short before its first frame', text)

    def test_a_prewarmed_launch_says_so(self):
        # Timed from the app's first line, so out of the figures as before; its phases are shown, saying what they count from.
        self.write('ipad-aaaa.jsonl', [self.phases(5, 2.0), self.phases(3, 3.1, prewarm=True, ph={'init': 0.0, 'window': 0.9, 'frame': 3.1})])
        frame = self.read()['devices'][0]['first_frame']
        self.assertEqual((frame['count'], frame['prewarmed'], frame['longest']), (1, 1, 2.0))
        self.assertEqual((frame['latest']['seconds'], frame['latest']['prewarm'], frame['slowest']['prewarm']), (3.1, True, True))
        text = timing.show(self.read())
        self.assertIn('  First frame: 1 launches · median 2.00 s · longest 2.00 s · last 2.00 s (1 prewarmed left out)', text)
        self.assertIn("    latest and slowest, 3.10 s (0.154.0 (199), " + stamp(3) + ", prewarmed: timed from the app's first line):", text)
        # Only prewarmed launches in the period: no figures, and the phases all the same.
        self.write('ipad-aaaa.jsonl', [self.phases(3, 3.1, prewarm=True)])
        text = timing.show(self.read())
        self.assertIn('  First frame: none timed (1 prewarmed)', text)
        self.assertIn("prewarmed: timed from the app's first line", text)

    def test_a_prewarmed_start_that_never_had_a_window_is_not_a_launch_cut_short(self):
        def cut(hours_ago, **more):
            row = self.phases(hours_ago, 1.2, event='launch-cut-short', sp={}, n={}, **more)
            row['at'] = 1.2
            return row
        unseen = cut(4, prewarm=True, ph={'init': 0.0, 'store': 0.4, 'ready': 1.2})
        waited = cut(3, prewarm=True, last='layout', ph={'init': 0.0, 'window': 0.9, 'layout': 1.2})
        self.write('ipad-aaaa.jsonl', [unseen, waited])
        short = self.read()['devices'][0]['cut_short']
        self.assertEqual((short['count'], short['prewarmed_without_window']), (1, 1))
        self.assertEqual((short['launches'][0]['prewarm'], short['launches'][0]['last']), (True, 'layout'))
        text = timing.show(self.read())
        self.assertIn("  Launches ended while still being timed: 1 (by the system, a crash, or a quit: the log can't tell which)", text)
        self.assertIn("prewarmed: timed from the app's first line, last reached layout):", text)
        self.assertIn('  (1 prewarmed starts that never had a window are left out: nobody waited for them)', text)
        self.assertEqual(text.count('having reached'), 1)

    def test_only_names_and_numbers_come_out_of_a_launchs_phases(self):
        secret = 'In the beginning God created the heavens and the earth, and he wrote more here'
        row = self.phases(3, 4.0, ph={'init': 0.3, secret: 1.0, 'store': secret, 'model': -1, 'window': True, 'layout': float('nan'), 'a\nb': 2.0},
                          sp={'leaves': 1.5, secret: 2.0, 'marks': secret}, n={'leaves': secret, 'marks': 2}, c={'main pieces': secret, secret: 4, 'worker pieces': 2.5},
                          f=['cold words', secret, 7, None], first=secret, late=secret, up=secret, last=secret, end=secret)
        row['in'] = secret
        self.write('ipad-aaaa.jsonl', [row, dict(self.phases(2, 3.0), ph=secret, sp=[secret], f=secret)])
        result = self.read()
        text = timing.show(result) + json.dumps(result)
        self.assertNotIn('beginning', text)
        slowest = result['devices'][0]['first_frame']['slowest']
        self.assertEqual(slowest['reached'], [['init', 0.3]])
        self.assertEqual(slowest['spent'], [['leaves', 1.5, 0]], 'a count that is no count is none')
        self.assertEqual((slowest['counted'], slowest['noted'], slowest['first'], slowest['late']), ({}, ['cold words'], False, False))
        for absent in ('up', 'last', 'running', 'end'):
            self.assertNotIn(absent, slowest)
        self.assertNotIn('latest', {k for k, v in result['devices'][0]['first_frame'].items() if v is None})

    def test_no_folder_says_so(self):
        result = timing.read(self.folder / 'none', now=NOW)
        self.assertFalse(result['found'])
        self.assertIn("isn't there", timing.show(result))

    def test_a_period_is_checked(self):
        for bad in ('', 'week', '0d', '7', 7):
            with self.assertRaises(ValueError):
                self.read(since=bad)

    def test_the_words_read_as_a_table(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.25), launch(2, 'first-content', 1.5)])
        text = timing.show(self.read())
        self.assertIn('ipad (iPad14,10, 27.0.1) · 0.154.0 (199)', text)
        self.assertIn('chapter.turn: 1 · median 0.25 s', text)
        self.assertIn("Bible's text: 1 launches", text)

    def test_cli_and_mcp_need_no_study(self):
        self.write('ipad-aaaa.jsonl', [stall(1, 0.25)])
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.object(cli, 'connect', side_effect=AssertionError('read the study')), \
                mock.patch.object(timing, 'datetime', wraps=datetime) as clock:
            clock.now.return_value = NOW
            self.assertEqual(cli.main(['--data-home', str(self.folder), 'timing', '--from', str(self.folder), '--json'], out, err), 0, err.getvalue())
        self.assertEqual(json.loads(out.getvalue())['devices'][0]['stalls'], 1)
        with mock.patch.object(timing, 'FOLDER', self.folder), mock.patch.object(timing, 'datetime', wraps=datetime) as clock:
            clock.now.return_value = NOW
            result = mcp.call_tool(self.folder, 'timing', {'device': 'ipad'})
        self.assertFalse(result['isError'], result)
        self.assertEqual(result['structuredContent']['devices'][0]['device'], 'ipad')
        self.assertIn('timing', [tool['name'] for tool in mcp.tool_list()])


if __name__ == '__main__':
    unittest.main()

import io
import json
import unittest
from unittest import mock

import test_store as fixture
from schema_wave_fixture import cached
from test_native_export import NATIVE
from server import cli, mcp


class FeatureUseReadTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def usage_home(self):
        study = json.loads(NATIVE.read_text())
        row = dict(id='compare.translations|mac-a|2026-W44', feature_id='compare.translations', device_id='mac-a',
                   device_kind='mac', bucket='2026-W44', count=3, updated_at='2026-10-29T12:00:00Z')
        study['feature_use'] = [row, dict(row, count=2, updated_at='2026-10-29T13:00:00Z'),
                                dict(row, id='compare.translations|phone-b|2026-W44', device_id='phone-b', device_kind='iphone', count=4)]
        # Start metadata is not a public feature and must survive the read-only native cache.
        study['feature_use_started'] = [{'device_id': 'mac-a', 'device_kind': 'mac', 'started_at': '2026-10-26T12:00:00Z'},
                                       {'device_id': 'phone-b', 'device_kind': 'iphone', 'started_at': '2026-10-28T12:00:00Z'}]
        return cached(self, study)

    def usage(self, home, *arguments):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(home), 'usage', *arguments, '--json'], out, err), 0, err.getvalue())
        return json.loads(out.getvalue())

    def test_cli_usage_takes_duplicate_max_adds_devices_and_lists_unused_and_uncounted(self):
        result = self.usage(self.usage_home())
        features = {row['feature_id']: row for row in result['features']}
        compare = features['compare.translations']
        self.assertEqual(compare['total'], 7)
        self.assertEqual(compare['by_device_kind'], {'mac': 3, 'iphone': 4})
        self.assertEqual(compare['status'], 'counted')
        self.assertEqual(features['note.save']['total'], 0)
        self.assertEqual(features['note.save']['status'], 'not used')
        self.assertEqual(result['counting_started_at'], '2026-10-26T12:00:00Z')
        ways = [features[f'note.way.{number}'] for number in range(1, 70)]
        self.assertTrue(any(row['status'] == 'not counted' for row in ways))
        self.assertFalse(any(key.startswith('_') for key in features))

    def test_mcp_feature_use_reads_same_totals_and_is_read_only(self):
        home = self.usage_home()
        with mock.patch('server.native.native_home', return_value=home):
            mcp.NATIVE = True
            try:
                result = mcp.call_tool(self.root, 'feature_use', {})
            finally:
                mcp.NATIVE = False
        self.assertFalse(result.get('isError'), result)
        compare = next(row for row in result['structuredContent']['features'] if row['feature_id'] == 'compare.translations')
        self.assertEqual(compare['total'], 7)
        tool = next(tool for tool in mcp.tool_list() if tool['name'] == 'feature_use')
        self.assertTrue(tool['annotations']['readOnlyHint'])

    def test_since_90d_includes_intersecting_week_and_reports_covered_weeks(self):
        # A fixed clock makes the lower bound Wednesday 29 July, within ISO week 31.
        from datetime import datetime
        from zoneinfo import ZoneInfo
        from server import feature_use
        now = datetime(2026, 10, 27, 12, tzinfo=ZoneInfo('America/Los_Angeles'))
        study = json.loads(NATIVE.read_text())
        study['feature_use'] = [dict(id=f'compare.translations|mac-a|{week}', feature_id='compare.translations',
                                    device_id='mac-a', device_kind='mac', bucket=week, count=count,
                                    updated_at='2026-10-27T12:00:00Z')
                                for week, count in [('2026-W30', 100), ('2026-W31', 2), ('2026-W44', 3)]]
        study['feature_use_started'] = [{'device_id': 'mac-a', 'device_kind': 'mac', 'started_at': '2026-07-01T12:00:00Z'}]
        home = cached(self, study)
        result = feature_use.read(home, since='90d', now=now)
        compare = next(row for row in result['features'] if row['feature_id'] == 'compare.translations')
        self.assertEqual(compare['total'], 5)
        self.assertEqual(result['covered_weeks'][0], '2026-W31')
        self.assertEqual(result['covered_weeks'][-1], '2026-W44')

    def test_text_usage_discloses_counting_start_and_not_counted_ways(self):
        home = self.usage_home(); out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(home), 'usage'], out, err), 0, err.getvalue())
        self.assertIn('not used since counting began on', out.getvalue().lower())
        self.assertIn('2026-10-26', out.getvalue())
        self.assertIn('not counted', out.getvalue().lower())

    def test_since_zero_with_older_use_is_counted_not_never_used(self):
        from datetime import datetime
        from zoneinfo import ZoneInfo
        from server import feature_use
        result = feature_use.read(self.usage_home(), since='7d',
                                  now=datetime(2027, 1, 27, 12, tzinfo=ZoneInfo('America/Los_Angeles')))
        compare = next(row for row in result['features'] if row['feature_id'] == 'compare.translations')
        self.assertEqual(compare['total'], 0)
        self.assertEqual(compare['status'], 'counted')
        line = next(line for line in feature_use.show(result).splitlines() if line.startswith('compare.translations:'))
        self.assertIn('0 uses', line)
        self.assertNotIn('not used since counting began', line)

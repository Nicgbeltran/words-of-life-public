"""Lane content-plans: the Five Day schedule's reader and Joshua Project's people groups, on made-up text only."""
import sqlite3
import unittest

from server import cli, fiveday, joshua, mcp

BOOKS = [('Genesis', 50), ('Psalms', 150), ('Jude', 1), ('1 Corinthians', 16), ('Malachi', 4), ('1 Samuel', 31)]

# Two columns of weeks as pdftotext -layout prints them, with prose beside and the weekly register below.
LAYOUT = '\n'.join([
    'WEEK 1                                  WEEK 2                                  How it Works',
    '[ ] Genesis 1-2; Psalm 19               [ ] Gen 9; 1 Cor15                      Some words about the plan,',
    '[ ] Gen 3-5                             [ ] Malachi; Ps 56, 57, 142             more words here.',
    '[ ] 1 Sa 20;Jude   [ ] 13 Mar 22-28',
    '',
    '                                                                                [ ] 14   Mar 29-Apr 4',
])


class FiveDayTests(unittest.TestCase):
    def test_items_follow_their_week_in_their_column(self):
        printed = fiveday.printed_readings(LAYOUT)
        self.assertEqual(printed, {(1, 1): 'Genesis 1-2; Psalm 19', (1, 2): 'Gen 3-5', (1, 3): '1 Sa 20;Jude',
                                   (2, 1): 'Gen 9; 1 Cor15', (2, 2): 'Malachi; Ps 56, 57, 142'})

    def test_readings_become_chapters_in_the_printed_order(self):
        self.assertEqual(fiveday.chapters('Genesis 1-2; Psalm 19', BOOKS), ['Genesis 1', 'Genesis 2', 'Psalms 19'])
        self.assertEqual(fiveday.chapters('Malachi; Ps 56, 57, 142', BOOKS),
                         ['Malachi 1', 'Malachi 2', 'Malachi 3', 'Malachi 4', 'Psalms 56', 'Psalms 57', 'Psalms 142'])
        self.assertEqual(fiveday.chapters('1 Sa 20;Jude', BOOKS), ['1 Samuel 20', 'Jude 1'])
        self.assertEqual(fiveday.chapters('Gen 9; 1 Cor15', BOOKS), ['Genesis 9', '1 Corinthians 15'])
        with self.assertRaises(ValueError):
            fiveday.chapters('Gen 51', BOOKS)
        with self.assertRaises(ValueError):
            fiveday.chapters('Nowhere 2', BOOKS)

    def test_a_schedule_short_of_52_weeks_is_refused(self):
        with self.assertRaises(ValueError):
            fiveday.calendar(LAYOUT, BOOKS)

    def test_its_download_is_registered(self):
        from server import opendata
        self.assertEqual(opendata.FILES[fiveday.PDF], fiveday.URL)


CSV = '\n'.join([
    '﻿Joshua Project People Group Data', '',
    'ROG3,Ctry,PeopleID3,PeopNameInCountry,Population,PrimaryReligion,PercentEvangelical,PrimaryLanguageName,BibleStatus,'
    'Continent,Frontier',
    'XA,Exampleland,101,"Made-up, Hill",12000,Islam,0.010,Examplish,5,Asia,Y',
    'XB,Otherland,202,Made-up River,300,Buddhism,,Riverish,2,Asia,N',
    '', 'Bible Translation status:', '2,Translation Started', '5,Complete Bible', '',
    '"Joshua Project welcomes corrections / updates to this data."',
])


class JoshuaProjectTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')
        found, legend = joshua.rows(CSV)
        self.db.execute(joshua.SCHEMA)
        self.db.executemany('INSERT INTO people_groups VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', joshua.table(found, legend))

    def test_rows_and_their_legend(self):
        found, legend = joshua.rows(CSV)
        self.assertEqual([r['PeopNameInCountry'] for r in found], ['Made-up, Hill', 'Made-up River'])
        self.assertEqual(legend, {'2': 'Translation Started', '5': 'Complete Bible'})

    def test_one_group_a_day_with_the_credit(self):
        days = {joshua.people_group(self.db, d)['group']['name'] for d in ('2026-11-21', '2026-11-22')}
        self.assertEqual(days, {'Made-up, Hill', 'Made-up River'})  # two groups, two days: each in turn
        today = joshua.people_group(self.db, '2026-11-21')
        self.assertEqual(today['credit'], 'Data provided by Joshua Project')
        self.assertEqual(today['credit_url'], 'https://joshuaproject.net')
        self.assertEqual(joshua.people_group(self.db, '2026-11-23')['group'], today['group'])
        river = next(joshua.people_group(self.db, d)['group'] for d in ('2026-11-21', '2026-11-22')
                     if joshua.people_group(self.db, d)['group']['people_id'] == 202)
        self.assertEqual((river['bible'], river['evangelical'], river['url']),
                         ('Translation Started', None, 'https://joshuaproject.net/people_groups/202/XB'))
        # The same day as the app counts it: days since 2001-01-01 round the groups.
        self.assertEqual(joshua.index('2001-01-03', 2), 0)

    def test_nothing_before_the_table_is_built(self):
        self.assertIsNone(joshua.people_group(sqlite3.connect(':memory:'), '2026-11-21'))

    def test_read_by_wol_and_claude(self):
        self.assertIn('people-groups', cli.COMMANDS)
        self.assertEqual(mcp.TOOLS['people_group_today'][4], 'people-groups')
        text = cli.show_people_groups(joshua.people_group(self.db, '2026-11-21'))
        self.assertIn('Data provided by Joshua Project', text)


if __name__ == '__main__':
    unittest.main()

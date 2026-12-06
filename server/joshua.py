"""Joshua Project's unreached people groups as `people_groups` in library.sqlite3: one is shown each prayer
day at the foot of Pray for (Model/OpenLibrary.swift `peopleGroup(on:)`), and read by `wol people-groups`.

Joshua Project's terms (joshuaproject.net/help/terms and api.joshuaproject.net/terms_of_use, read
2026-11-21): the data is for "non-commercial missions research and educational use"; "Your use of the
data is free of charge"; "You may not use the Joshua Project data or API for commercial purposes"; credit
it by "displaying the following acknowledgment: 'Data provided by Joshua Project' (including the
hyperlink)" on whatever shows it; the licence is revocable ("Upon termination, you must immediately cease
using the API and delete any downloaded or cached data"). Photos, maps and profile text are other
people's and left out: only the CSV's data fields are kept, and the app always shows the credit with them.

Read from the plain CSV download "Unreached Peoples by Country" (joshuaproject.net/resources/datasets/2, no
key), its legend for Bible status at the foot of the file. A group's place in the day's order (`ord`) is
the hash of its people and country codes, so neighbouring days are seldom the same country.
"""
import csv
import hashlib
import io
from datetime import date
from pathlib import Path

FOLDER = 'JoshuaProject'
CSV = f'{FOLDER}/UnreachedPeoplesByCountry.csv'
DOWNLOADS = {CSV: 'https://joshuaproject.net/resources/datasets/2',
             f'{FOLDER}/FieldDefinitions.csv': 'https://joshuaproject.net/resources/datasets/7'}
CREDIT = 'Data provided by Joshua Project'
CREDIT_URL = 'https://joshuaproject.net'
LICENCE = ('Joshua Project (joshuaproject.net): free, non-commercial, revocable; shown with “Data provided by Joshua Project” '
           'and its link. Data fields only: no photos, maps or profile text')
EPOCH = date(2001, 1, 1)  # a Monday; the app counts days from it too (Model/PlanSkips.swift)
SCHEMA = '''CREATE TABLE IF NOT EXISTS people_groups(ord INTEGER PRIMARY KEY, people_id INTEGER, country_code TEXT,
  country TEXT, name TEXT, population INTEGER, religion TEXT, evangelical REAL, language TEXT, bible TEXT,
  continent TEXT, frontier INTEGER)'''


def rows(text):
    """The people groups in a CSV download: [dict], and its Bible-status legend {"5": "Complete Bible"}."""
    lines = text.lstrip('﻿').splitlines()
    start = next(i for i, line in enumerate(lines) if line.startswith('ROG3,'))
    legend, found = {}, []
    reader = csv.reader(io.StringIO('\n'.join(lines[start:])))
    header = next(reader)
    for values in reader:
        if len(values) == 2 and values[0].isdigit():
            legend[values[0]] = values[1].strip()
        if len(values) < len(header) or not values[2].isdigit():
            continue
        found.append(dict(zip(header, values)))
    return found, legend


def number(text, kind=int):
    try:
        return kind(text)
    except (TypeError, ValueError):
        return None


def table(found, legend):
    """Rows for people_groups, in the day order."""
    keyed = sorted(found, key=lambda r: hashlib.sha1(f"{r['PeopleID3']}-{r['ROG3']}".encode()).hexdigest())
    return [(i, int(r['PeopleID3']), r['ROG3'], r['Ctry'], r['PeopNameInCountry'], number(r['Population']), r['PrimaryReligion'],
             number(r['PercentEvangelical'], float), r['PrimaryLanguageName'], legend.get(r['BibleStatus'], ''), r['Continent'],
             int(r.get('Frontier') == 'Y')) for i, r in enumerate(keyed)]


def load(db, folder, log):
    path = Path(folder) / CSV
    if not path.exists():
        return 0
    found, legend = rows(path.read_text(encoding='utf-8-sig'))
    if not found:
        raise ValueError('Joshua Project: no people groups in ' + str(path))
    db.execute(SCHEMA)
    db.executemany('INSERT INTO people_groups VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', table(found, legend))
    log(f'Joshua Project: {len(found)} unreached people groups')
    return 1


def index(day, count):
    """The day's place in the order: days since 2001-01-01, round the groups (Swift: OpenLibrary.peopleGroup)."""
    return (date.fromisoformat(day) - EPOCH).days % count


def people_group(db, day):
    """The people group for a day (yyyy-MM-dd), with the credit, or None when the table isn't built."""
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='people_groups'").fetchone():
        return None
    count = db.execute('SELECT COUNT(*) FROM people_groups').fetchone()[0]
    if not count:
        return None
    row = db.execute('SELECT * FROM people_groups WHERE ord=?', (index(day, count),)).fetchone()
    names = [d[0] for d in db.execute('SELECT * FROM people_groups LIMIT 0').description]
    group = dict(zip(names, row))
    group['url'] = f"https://joshuaproject.net/people_groups/{group['people_id']}/{group['country_code']}"
    return dict(day=day, group=group, of=count, credit=CREDIT, credit_url=CREDIT_URL)

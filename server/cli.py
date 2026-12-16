"""wol: read Words of Life study notes, propose drafts, and change the Mac app's study.

Meant for Claude Code (and the author). It reads everything; it proposes drafts, which wait in the
app's Drafts view until accepted there; and `wol ops` sends changes (notebooks, filing, tags,
notes, highlights, bookmarks, reading, plans, studies…) that the Mac app checks and makes through
its own actions (docs/claude-ops.md). Reading goes through the same store functions as the app,
so source checks, revisions and conflict rules are the same.
"""
import argparse
import json
import os
import re
import sys
from datetime import date, datetime, timedelta
from pathlib import Path
from server import feature_use, timing
from server.documents import study_document
from server.drafts import anchor_for_words, draft_rows, propose_edit, propose_note
from server.drawings import MAP_BOOKS, drawing_words, from_files, load_drawing, map_books, references, render_svg, verse_cards
from server.filters import BOOK_GROUPS, check_definition, select
from server.organization import study_payload
from server.references import find_book, format_passage, parse_reference, passage_contains
from server.store import (DEFAULT_HOME, chapter_data, connect, note_markdown, rows, search as bible_search,
                          write_archive)

RESOURCE = 'NASB95'


class Problem(Exception):
    pass


def book_list(db):
    return [(r['book'], r['chapters']) for r in db.execute(
        'SELECT book, MAX(chapter) AS chapters, MIN(book_order) AS o FROM chapters WHERE resource=? GROUP BY book ORDER BY o', (RESOURCE,))]


def passage(db, text):
    parsed = parse_reference(text, book_list(db))
    if parsed is None:
        raise Problem(f'“{text}” is not a Bible reference (try Rom 8:1-4)')
    if 'error' in parsed:
        raise Problem(parsed['error'])
    return parsed['ref']


def resolve(db, table, prefix, label):
    """Full IDs, or a unique prefix of at least 6 characters."""
    found = [r[0] for r in db.execute(f'SELECT id FROM {table} WHERE id LIKE ?', (prefix + '%',))] if len(prefix) >= 6 else []
    if prefix in found:
        return prefix
    if len(found) != 1:
        raise Problem(f'No single {label} matches “{prefix}”' + (' (give more characters)' if len(found) > 1 else ''))
    return found[0]


def named(items, name, label):
    match = [i for i in items if not i['deleted_at'] and i['name'].casefold() == name.casefold().lstrip('#')]
    if not match:
        known = ', '.join(i['name'] for i in items if not i['deleted_at']) or 'none yet'
        raise Problem(f'No {label} named “{name}” (known: {known})')
    return match[0]['id']


def body_from(args):
    if args.body is not None:
        return args.body
    if args.file == '-':
        return sys.stdin.read()
    if args.file:
        return Path(args.file).read_text()
    raise Problem('Give the draft text with --body TEXT or --file PATH (- for standard input)')


def reference(item):
    if item.get('place'):  # a note on a book (server/booknotes.py)
        return item['place']
    if item.get('end_chapter'):
        return f"{item['book']} {item['chapter']}:{item['start']}–{item['end_chapter']}:{item['end_verse']}"
    return f"{item['book']} {item['chapter']}:{item['start']}" + (f"–{item['end']}" if item['end'] != item['start'] else '')


def with_books(db, home):
    """The study payload with the notes and highlights on books (the Mac app's reader) added."""
    from server import booknotes, note_attachments, highlight_meanings
    return highlight_meanings.add_to(note_attachments.add_to(booknotes.add_to(study_payload(db), db, home), home), home)


def local_time(iso):
    return datetime.fromisoformat(iso).astimezone().strftime('%Y-%m-%d %H:%M')


def short(text, width=110):
    text = ' '.join(text.split())
    return text if len(text) <= width else text[:width - 1] + '…'


# ---- daily study: questions, links, reading, memory (read only) ----

QUESTION = re.compile(r'^\s*(?:[-*]\s+)?\?\s*(.+)$')


def book_order(db):
    return {r[0]: r[1] for r in db.execute('SELECT book,MIN(book_order) FROM chapters GROUP BY book')}


def question_notes(db, home):
    """Every live note's current words, how it reads, and its place in Bible order (books' and
    sermons' after), for the questions and prayers in them (server/question_record.py)."""
    from server import booknotes
    order = book_order(db)
    notes = [dict(n, reference=reference(n), key=(0, order.get(n['book'], 99), n['chapter'], n['start'], ''))
             for n in rows(db, 'SELECT n.*,r.body FROM notes n JOIN revisions r ON r.id=n.revision WHERE n.deleted_at IS NULL')]
    book_notes, _ = booknotes.items(db, home)
    return notes + [dict(n, reference=n['place'], key=(1, 0, 0, 0, n['place'])) for n in book_notes if not n.get('deleted_at')]


def cmd_study_runs(db, args, home):
    from server import study_workflows
    return study_workflows.listing(db, home, run=getattr(args, "run", None), removed=getattr(args, "removed", False))


def show_study_runs(result, args=None):
    from server import study_workflows
    return study_workflows.as_text(result)


# w1-lesson: group lessons (server/lessons.py).
def cmd_lessons(db, args, home):
    from server import lessons
    result = lessons.listing(home, lesson=getattr(args, "lesson", None), removed=getattr(args, "removed", False))
    handout, leader = bool(getattr(args, "handout", False)), bool(getattr(args, "leader", False))
    if handout or leader:
        result['markdown'] = lessons.as_text(result, show_handout=handout, leader=leader)
    return result


def show_lessons(result, args=None):
    from server import lessons
    return result['markdown'] if 'markdown' in result else lessons.as_text(result)


def cmd_questions(db, args, home):
    """Open questions (the Today page's list): lines in a note's current text that start with "?",
    and places on handwritten pages flagged with the drawing box's Question button
    (server/question_record.py), on Scripture, on books and in sermons heard. Answered ones only
    with --answered."""
    from server import question_record
    found = question_record.questions(question_notes(db, home), home, answered=getattr(args, 'answered', False))
    found.sort(key=lambda q: q.pop('key'))
    return dict(questions=found)


def show_questions(r):
    def line(q):
        mark = '✓' if q['is_answered'] else '?'
        where = f"{q['reference']} (note {q['note_id'][:8]}" + (f", drawing {q['drawing']}" if q['kind'] == 'ink' else '') + ')'
        answer = f"\n  Answer: {short(q['answer'])}" if q.get('answer') else ''
        return f"{mark} {q['question']}\n  {where}{answer}"
    return '\n'.join(line(q) for q in r['questions']) \
        or 'No open questions. A line in a note that starts with "?" is one, and so is a place flagged with Question in the drawing box.'


def prayer_read_args(args):
    return {key: getattr(args, key, default) for key, default in (
        ('on', None), ('answered', False), ('person', None), ('request', None), ('status', None),
        ('query', None), ('cursor', None), ('history_cursor', None), ('limit', 50), ('detail', 'full'), ('include_removed', False))}


def cmd_prayers(db, args, home):
    from server import prayer_record
    return prayer_record.read(question_notes(db, home), home, **prayer_read_args(args))


def cmd_prayer_hand(db, args, home):
    from server import prayer_record
    snapshot = prayer_record.Snapshot(home)
    notes = question_notes(db, home) if any(f.get("kind") != "request" for f in snapshot.resolved_flags.values()) else []
    return prayer_record.read(notes, snapshot, hand_only=True, **prayer_read_args(args))


def show_prayers(r):
    def line(p):
        mark = '✓' if p.get('is_answered') else '♡'
        where = p.get('reference') or 'Standalone request'
        if p.get('note_id'):
            where += f" (note {p['note_id'][:8]}" + (f", drawing {p['drawing']}" if p.get('drawing') else '') + ')'
        subject = p.get('subject') or {}
        person = f" · {subject['personName']}" if subject.get('kind') == 'person' else ''
        body = (p.get('details') or {}).get('body', '')
        answer = f"\n  Answer: {short(p['answer'])}" if p.get('answer') else ''
        return f"{mark} {p['prayer']}{person}\n  {where}" + (f"\n  {short(body)}" if body else '') + answer
    freshness = r.get('freshness') or {}
    sections = ["Readable archive: " + freshness.get('state', 'unknown') + " · exported " + str(freshness.get('exported_at') or 'unverified'), '\n'.join(line(p) for p in r['prayers']) or 'No open prayers.', show_prayer_hand(r)]
    if r.get('people'):
        sections.append('Person prayer cards\n' + '\n'.join(head['payload'].get('name', 'Person') + (' (removed)' if head['payload'].get('removed') else '') for card in r['people'] for head in card['heads']))
    if r['wall']:
        sections.append('Answered wall\n' + '\n'.join(line(p) for p in r['wall']))
    return '\n\n'.join(sections)


def show_prayer_hand(r):
    hand = r['hand']
    if hand is None:
        return f"No saved prayer hand for {r['on']}."
    lines = [f"Saved prayer hand · {r['on']}"]
    for row in hand['rows']:
        entry = row['entry']
        lines.append(('✓ ' if row.get('is_prayed') else '♡ ') + entry.get('title', entry.get('label', 'Prayer')))
    lines += [('✓ ' if row.get('is_prayed') else '♡ ') + 'Added to session: ' + row['entry'].get('title', 'Prayer') for row in hand.get('manual_rows', [])]
    lines += ['Also prayed: ' + r['entry'].get('title', 'Prayer') for r in hand.get('also_prayed', [])]
    return '\n'.join(lines) if hand['entries'] else lines[0] + '\n(empty)' + ('\n' + '\n'.join(lines[1:]) if len(lines) > 1 else '')


def cmd_actions(db, args, home):
    """Actions (what he'll do about a sermon; decision 81): lines in a note's current text that start
    with "Action:", and handwriting marked with the drawing box's Action button
    (server/question_record.py), on Scripture, on books and in sermons heard. Done ones, with what he
    did, only with --done."""
    from server import question_record
    found = question_record.actions(question_notes(db, home), home, answered=getattr(args, 'done', False))
    found.sort(key=lambda q: q.pop('key'))
    return dict(actions=found)


def show_actions(r):
    def line(a):
        mark = '✓' if a['is_answered'] else '→'
        where = f"{a['reference']} (note {a['note_id'][:8]}" + (f", drawing {a['drawing']}" if a['kind'] == 'ink' else '') + ')'
        did = f"\n  Did: {short(a['answer'])}" if a.get('answer') else ''
        return f"{mark} {a['action']}\n  {where}{did}"
    return '\n'.join(line(a) for a in r['actions']) \
        or 'No actions to do. A line in a note that starts with "Action:" is one, and so is handwriting marked with Action in the drawing box.'


def cmd_marks(db, args, home):
    """The Bible's live highlights and ink, optionally only those unanchored here."""
    from server import scripture_ink
    from server.unanchored_marks import is_unanchored, native_marks
    native = native_marks(home)
    ref = passage(db, args.passage) if getattr(args, 'passage', None) else None
    from server.references import passage_contains
    raw = native['highlights'] if native is not None else rows(db, 'SELECT * FROM marks')
    highlights = [dict(m, kind='highlight') for m in raw]
    inks = [dict(i, kind='ink') for i in scripture_ink.section(home).get('inks', [])]
    chapters = {(c['book'], c['chapter']): c for c in native['chapters']} if native is not None else {}
    found = []
    for row in highlights + ([] if getattr(args, 'kind', None) == 'highlight' else inks):
        if (getattr(args, 'kind', None) and row['kind'] != args.kind) or row.get('resource', 'NASB95') != 'NASB95' or row.get('removed_at') or (ref and not passage_contains(ref, row)):
            continue
        key = (row['book'], row['chapter'])
        if key not in chapters and native is not None:
            chapters[key] = None  # no device chapter: never guess from a different vault text
        if key not in chapters:
            try:
                chapters[key] = chapter_data(db, RESOURCE, *key)
            except ValueError:
                chapters[key] = None
        # Without the device text a mismatch cannot be verified. Report unavailable, don't guess.
        chapter = chapters[key]
        stale = is_unanchored(row, chapter, ink=row['kind'] == 'ink') if chapter else None
        if getattr(args, 'unanchored', False) and stale is not True:
            continue
        found.append(dict(id=row['id'], kind=row['kind'], reference=reference(row), quote=row['quote'],
                          style=row.get('style'), created_at=row.get('created_at'), note=row.get('note_uid'),
                          unanchored=stale))
    found.sort(key=lambda r: (r['created_at'] or '', r['id']))
    return dict(marks=found)


def show_marks(result):
    return '\n'.join(f"{m['reference']} · {m['kind']} · {m['quote']} ({m['id']})" for m in result['marks']) or 'No marks match.'


def cmd_ink(db, args, home):
    """Ink drawn on the chapters' words in the Mac and iPad app (server/scripture_ink.py)."""
    from server import scripture_ink
    if getattr(args, 'book', None):  # a book's (lane Pen on books)
        return dict(inks=scripture_ink.book_inks(home, args.book, removed=getattr(args, 'removed', False)))
    ref = passage(db, args.passage) if getattr(args, 'passage', None) else None
    return dict(inks=scripture_ink.inks(home, ref, removed=getattr(args, 'removed', False), order=book_order(db)))


def show_ink(r):
    return '\n'.join(f"✎ {i['reference']} “{i['word']}” · {i['strokes']} stroke{'s' if i['strokes'] != 1 else ''}"
                     + (f", {', '.join(i['colors'])}" if i['colors'] else '') + f" (ink {i['id'][:8]})" for i in r['inks']) \
        or 'No ink on the text. It is drawn in the app: the reader’s Pen.'


def cmd_leaves(db, args, home):
    from server import leaves
    ref = passage(db, args.passage) if getattr(args, 'passage', None) else None
    return dict(leaves=leaves.read(home, ref=ref, book=getattr(args, 'book', None), removed=getattr(args, 'removed', False), leaf=getattr(args, 'leaf', None)))


def cmd_writing(db, args, home):
    """Writing on the Bible's page in the iPad app: the margin lane's sections and room under
    verses (server/page_writing.py); with --svg, one piece's writing as a picture."""
    from server import page_writing
    if getattr(args, 'svg', None):
        svg = page_writing.picture(home, args.svg)
        if svg is None:
            raise SystemExit(f'No writing {args.svg} with strokes (wol writing lists them)')
        return dict(svg=svg)
    if getattr(args, 'book', None):  # a book's (lane Pen on books)
        return dict(writing=page_writing.book_writing(home, args.book, removed=getattr(args, 'removed', False)), squashed_only=False)
    ref = passage(db, args.passage) if getattr(args, 'passage', None) else None
    only = getattr(args, 'squashed', False)
    found = page_writing.writing(home, ref, removed=getattr(args, 'removed', False), order=book_order(db), squashed_only=only)
    return dict(writing=found, squashed_only=only)


def show_writing(r):
    if 'svg' in r:
        return r['svg']

    def line(w):
        where = ('left margin' if w.get('side') == 'left' else 'margin') if w['place'] == 'margin' else 'room under'
        title = f" “{w['title']}”" if w['title'] else ''
        state = ' (folded)' if w['folded'] else ''
        typed = w.get('text') or ''
        typed = f" · typed “{typed[:60]}{'…' if len(typed) > 60 else ''}”" if typed else ''
        ticks = w.get('squashed') or 0
        ticks = f" · {ticks} of them squashed to the left edge (place lost, 0.77.0–0.80.0)" if ticks else ''
        versions = w.get('earlier_versions') or 0
        versions = f" · {versions} earlier version{'s' if versions != 1 else ''} kept" if versions else ''
        return (f"✎ {w['reference']} {where}{title}{state} · {w['strokes']} stroke{'s' if w['strokes'] != 1 else ''}{ticks}{versions}{typed}"
                f" (writing {w['id'][:8]})")
    if r.get('squashed_only') and not r['writing']:
        return 'No margin writing squashed to the lane\'s left edge.'
    return '\n'.join(line(w) for w in r['writing']) \
        or 'No writing on the page. It is written in the iPad app: in the margin beside a verse, or in the room a highlight opens.'


def cmd_links(db, args, home):
    from server.daily import all_links
    from server import crossrefs
    links = []
    ref = passage(db, args.passage) if args.passage else None
    for l in all_links(db):
        ends = [dict(book=l[f'{s}_book'], chapter=l[f'{s}_chapter'], start=l[f'{s}_start'], end=l[f'{s}_end']) for s in ('from', 'to')]
        if ref and not any(passage_contains(ref, e) for e in ends):
            continue
        links.append(dict(id=l['id'], **{'from': reference(ends[0]), 'to': reference(ends[1])}, note=l['note'],
                          created_at=l['created_at']))
    result = dict(links=links)
    if args.crossrefs:
        if not ref or 'verse' not in ref or 'endChapter' in ref:
            raise Problem('Cross-references need verses within one chapter, e.g. "Rom 8:28" or "Rom 8:28-30"')
        found = crossrefs.for_verses(db, home, dict(book=ref['book'], chapter=ref['chapter'], start=ref['verse'],
                                                     end=ref.get('endVerse', ref['verse']), limit=args.limit))
        result['crossrefs'] = dict(installed=found['installed'], attribution=found.get('attribution'),
                                   references=[dict(reference=reference(c), votes=c['votes'],
                                                    text=' '.join(v['text'] for v in c['verses'])) for c in found['references']])
        # The Treasury of Scripture Knowledge, Enhanced by phrase, as the app's Cross refs tab shows it (server/tske.py).
        from server import tske
        first = ref['verse']
        treasury = []
        for verse in range(first, min(ref.get('endVerse', first), first + 9) + 1):
            groups = tske.entry(home, ref['book'], ref['chapter'], verse)
            if groups:
                treasury.append(dict(verse=verse, entry=tske.plain([g for g in groups if g['k'] not in ('overview', 'intro')])))
        if treasury:
            result['crossrefs']['treasury'] = treasury
            result['crossrefs']['treasury_attribution'] = tske.ATTRIBUTION
    return result


def show_links(r):
    lines = [f"{l['from']} ↔ {l['to']}" + (f"  {short(l['note'], 80)}" if l['note'] else '') for l in r['links']] \
        or ['No links between passages yet.']
    if 'crossrefs' in r:
        c = r['crossrefs']
        lines.append('')
        if not c['installed']:
            lines.append('Cross-references are not loaded (python3 -m server.crossrefs FILE; see README).')
        else:
            lines += [f"{x['reference']} ({x['votes']} votes): {short(x['text'], 90)}" for x in c['references']]
            lines.append(c['attribution'])
            for t in c.get('treasury', []):
                lines += ['', f"Treasury of Scripture Knowledge, verse {t['verse']}:", t['entry']]
            if c.get('treasury'):
                lines.append(c['treasury_attribution'])
    return '\n'.join(lines)


def cmd_reading(db, args, home):
    from server.daily import plans, reading_summary
    s = reading_summary(db)
    return dict(chapters_read=s['chapters_read'], total_chapters=s['total_chapters'], reads_this_year=s['reads_this_year'],
                days_this_year=s['days_this_year'], days_this_month=s['days_this_month'], days_read=s['days_read'],
                recent=[f"{r['book']} {r['chapter']} ({r['read_on']})" for r in s['recent'][:20]],
                plans=[reading_plan_json(p) for p in plans(db)])


def reading_plan_json(p):
    """One plan as `wol reading --json` shows it. `behind_since` is the date of the day the oldest
    reading still to read belongs to (calendar plans; None when nothing is behind), so a reader can
    say "caught up through" the day before it."""
    days = [c['day'] for t in p['tracks'] for c in t.get('catch_up', []) if isinstance(c.get('day'), int)]
    start = p.get('start_on')
    behind = (date.fromisoformat(start) + timedelta(days=min(days))).isoformat() if days and start else None
    return dict(name=p['name'], done=p['done'], total=p['total'], days_left=p['days_left'], ahead=p['ahead'],
                finished=p['finished'], removed=bool(p.get('removed_at')), start_on=start, end_on=p.get('end_on'),
                behind_since=behind,
                today=[c.get('reading', f"{c['book']} {c['chapter']}") + (' ✓' if c['read'] else '')
                       for t in p['tracks'] for c in t['portion']],
                catch_up=[c['reading'] for t in p['tracks'] for c in t.get('catch_up', [])])


def show_reading(r):
    lines = [f"{r['chapters_read']} of {r['total_chapters']} chapters read; {r['reads_this_year']} this year on "
             f"{r['days_this_year']} days; read on {r['days_this_month']} days this month, {r['days_read']} in all"]
    for p in r['plans']:
        if p['removed']:
            continue
        lines.append(f"Plan: {p['name']}: {p['done']}/{p['total']}, {p['days_left']} days left"
                     + ('' if p['finished'] else f"; today: {', '.join(p['today'])}")
                     + (f"; still to read from earlier days: {', '.join(p['catch_up'])}" if p['catch_up'] else ''))
    if r['recent']:
        lines.append('Recently read: ' + ', '.join(r['recent']))
    return '\n'.join(lines)


def cmd_memory(db, args, home):
    from server.daily import memory_list
    m = memory_list(db)
    return dict(verses=[dict(reference=reference(v), due_on=v['due_on'], due=v['due'], reps=v['reps'], lapses=v['lapses'],
                             retired=bool(v['retired_at']), text=' '.join(x['text'] for x in v['verses'])) for v in m['verses']])


def show_memory(r):
    return '\n'.join(f"{v['reference']}: " + ('retired' if v['retired'] else 'due now' if v['due'] else f"next {v['due_on']}")
                     + f" ({v['reps']} in a row, forgotten {v['lapses']}×)" for v in r['verses']) or 'No memory verses yet.'


def cmd_my_words(db, args, home):
    """My words: the Greek and Hebrew words the author kept from a word study (server/my_words.py), or the
    removed ones; lemma and Strong's number only, never a lexicon's words."""
    from server import my_words
    return my_words.listing(home, removed=getattr(args, 'removed', False))


# ---- Hebrew and Greek; people, places and events (read only) ----

def cmd_words(db, args, home):
    from server import wordstudy
    ref = passage(db, args.passage)
    if 'endChapter' in ref:
        raise Problem('Give verses within one chapter')
    found = wordstudy.verse_words(home, dict(book=ref['book'], chapter=ref['chapter'], start=ref.get('verse', 1),
                                             end=ref.get('endVerse', ref.get('verse', 1))))
    if not found['installed']:
        raise Problem('Hebrew and Greek are not loaded (python3 -m server.wordstudy FOLDER; see README)')
    # The NASB95 words each one is linked to, where nasb_align.sqlite3 has the verse (decision 94).
    from server import nasb_align
    links = nasb_align.linked(home, ref['book'], ref['chapter'], ref.get('verse', 1), ref.get('endVerse', ref.get('verse', 1)), study=db)
    for v in found['verses']:
        for w in v['words']:
            if v['verse'] in links:
                w['nasb'] = [dict(word=t, how=m) for t, m in links[v['verse']].get(w['position'], [])]
    # What the word card says of each (lane content-wordcard): who does it, the Septuagint's word,
    # what kind of "if", who is speaking. A role's target is named by NASB95's words linked to it,
    # else STEPBible's gloss.
    from server import syntax
    facts = syntax.word_facts(home, ref['book'], ref['chapter'], ref.get('verse', 1), ref.get('endVerse', ref.get('verse', 1)))
    glosses = {(v['verse'], w['position']): w['gloss'] for v in found['verses'] for w in v['words']}

    verse_links = {(ref['book'], ref['chapter'], v): by for v, by in links.items()}

    def named(t):
        key = (t['book'], t['chapter'], t['verse'])
        if key not in verse_links:
            verse_links[key] = nasb_align.linked(home, *key, t['verse'], study=db).get(t['verse'], {})
        nasb = syntax.english_name([x for x, _ in verse_links[key].get(t['position'], [])])
        gloss = syntax.english_name(glosses.get((t['verse'], t['position']), '').replace('/', ' ').split())
        return nasb or gloss or t['word']
    for v in found['verses']:
        for w in v['words']:
            f = facts.get((v['verse'], w['position']))
            if not f:
                continue
            roles = []
            for r in f.get('roles', []):
                own = (r['target']['verse'], r['target']['position']) == (v['verse'], w['position'])
                refers = [n for n in (named(x) for x in r['refers_to']) if n]
                # A suffix of this very word ("Vindicate me"): only who it is, or nothing.
                who = ', '.join(refers) if own else named(r['target'])
                if who:
                    roles.append(dict(role=r['label'], who=who, refers_to=[] if own else refers))
            if roles:
                w['roles'] = roles
            for k in ('septuagint', 'if', 'speaker'):
                if f.get(k):
                    w[k] = f[k]
    return dict(reference=format_passage(ref), verses=found['verses'], attribution=found['attribution'])


def show_words(r):
    lines = [r['reference']]
    for v in r['verses']:
        lines.append(f"{'title' if v['verse'] == 0 else v['verse']}: " + '  '.join(
            f"{w['original']} ({w['translit']}, {w['gloss']}, {w['strong']})"
            + (f" ← “{' '.join(n['word'] for n in w['nasb'])}”" if w.get('nasb') else '') for w in v['words']))
        for w in v['words']:
            said = [' · '.join(f"{x['role']}: “{x['who']}”" + (f" ({', '.join(x['refers_to'])})" if x['refers_to'] else '')
                               for x in w.get('roles', []))]
            if w.get('septuagint'):
                x = w['septuagint']
                said.append(f"Septuagint: {x['lemma']} “{x['gloss']}” ({x['strong']})")
            if w.get('if'):
                said.append(f"This “if”: {w['if']}")
            said = [x for x in said if x]
            if said:
                lines.append(f"   {w['original']}: " + '; '.join(said))
        speakers = list(dict.fromkeys(w['speaker'] for w in v['words'] if w.get('speaker')))
        if speakers:
            lines.append('   ' + '; '.join(speakers))
    return '\n'.join(lines + [r['attribution']])


def cmd_word(db, args, home):
    from server import wordstudy
    found = wordstudy.word_study(db, home, dict(strong=args.strong, offset=args.offset, limit=args.limit,
                                                compare=getattr(args, 'compare', None)))
    if not found['installed']:
        raise Problem('Hebrew and Greek are not loaded (python3 -m server.wordstudy FOLDER; see README)')
    return dict(strong=found['strong'], entry=found['entry'], occurrences=found['occurrences'], verses=found['verses'],
                glosses=found['glosses'], page=[dict(reference=f"{p['book']} {p['chapter']}:{p['verse']}", glosses=p['glosses'],
                                                     text=p['text']) for p in found['page']],
                notes=[dict(id=n['id'], reference=reference(n), body=n['body']) for n in found['notes']],
                bsb_renderings=found['bsb_renderings'],
                bible_renderings=found.get('bible_renderings', {}),
                compare=found.get('compare'),
                attribution=found['attribution'])


def show_word(r):
    e = r['entry'] or {}
    lines = [f"{r['strong']} {e.get('lemma', '')} ({e.get('translit', '')}): {e.get('gloss', '')}",
             f"{r['occurrences']} times in {r['verses']} verses; glossed as " + ', '.join(f"“{g['gloss']}” {g['n']}" for g in r['glosses'][:8])]
    bsb = r.get('bsb_renderings', {})
    if bsb.get('installed'):
        lines += ['', f"BSB renderings — {bsb['total']} occurrences (Berean Standard Bible, public-domain tables).",
                  "Counts are the BSB's; NASB95's, the ESV's and the NIV's follow when renderings.sqlite3 is built."]
        for rendering in bsb['renderings']:
            label = f"“{rendering['english']}”" if not rendering['unrendered'] else 'Not a word of its own'
            spellings = ', '.join(f"“{s['english']}” {s['count']}" for s in rendering['spellings'][:12])
            if len(rendering['spellings']) > 12:
                spellings += f", and {len(rendering['spellings']) - 12} more"
            lines.append(f"  {label}: {rendering['count']} ({rendering['share']:.1%}); spellings: {spellings}")
        if not bsb['renderings']:
            lines.append('  No BSB occurrences for this number.')
    for bible, found in r.get('bible_renderings', {}).items():
        top = ', '.join(f"“{x['english']}” {x['count']}" for x in found['renderings'][:12])
        more = f", and {len(found['renderings']) - 12} more" if len(found['renderings']) > 12 else ''
        lines += ['', f"{bible} renderings — {found['total']} occurrences linked ({found['attribution']}).",
                  f"  {top or 'none linked'}{more}"]
    side = r.get('compare')
    if side and side.get('bibles'):
        rows = side['rows']
        differ = sum(1 for x in rows if x['differs'])
        lines += ['', f"Side by side — {' · '.join(side['bibles'])}: {len(rows)} uses, the English differs in {differ}."]
        for x in rows[:40]:
            cells = ' | '.join(x['english'].get(b, '—') for b in side['bibles'])
            lines.append(f"  {'•' if x['differs'] else ' '} {x['reference']}: {cells}")
        if len(rows) > 40:
            lines.append(f"  and {len(rows) - 40} more (--json for all)")
    if r['notes']:
        lines.append('Your notes on these verses: ' + ', '.join(f"{n['reference']} ({n['id'][:8]})" for n in r['notes']))
    lines += ['', e.get('definition', '')[:1500], ''] + [f"{p['reference']} [{p['glosses']}]: {short(p['text'] or '', 90)}" for p in r['page']]
    return '\n'.join(lines + [r['attribution']])


def cmd_original_search(db, args, home):
    """Every use of a word, a parsing, or both, in books (server/original_search.py): as the Mac
    and iPad apps' Search the Greek and Hebrew finds them."""
    from server import original_search
    try:
        return original_search.search(home, args.query, book=args.book, form=args.form, strong_=args.strong,
                                      offset=args.offset, limit=args.limit, study=db)
    except original_search.QueryError as error:
        raise Problem(str(error))


def show_original_search(r):
    from server.wordstudy import ATTRIBUTION
    lines = [f"{r['query']}: {r['total']:,} use{'' if r['total'] == 1 else 's'} in {r['verses']:,} verse{'' if r['verses'] == 1 else 's'}"
             + (f" ({', '.join(f'{k} {v}' for k, v in r['filter'].items())})" if r['filter'] else '')]
    lines += r['notes']
    if r['lemmas']:
        lines.append('Words: ' + '; '.join(f"{w['lemma'] or w['strong']} ({w['translit']}, {w['strong']}) {w['gloss']}: {w['count']}"
                                          for w in r['lemmas'][:12]) + (f"; and {len(r['lemmas']) - 12} more" if len(r['lemmas']) > 12 else ''))
    if r['by_book']:
        lines.append('By book: ' + ' · '.join(f"{b['book']} {b['count']}" for b in r['by_book']))
    if r['forms']:
        lines.append('Forms: ' + '; '.join(f"{f['spelling']} {f['grammar']} {f['count']}" for f in r['forms'][:15])
                     + (f"; and {r['form_count'] - 15} more" if r['form_count'] > 15 else ''))
    lines.append('')
    for v in r['page']:
        where = f"{v['book']} {v['chapter']}:{'title' if v['verse'] == 0 else v['verse']}"
        uses = '  '.join(f"{h['original']} {h['grammar']} “{h['gloss']}”" + (f" ← {' '.join(h['nasb'])}" if h.get('nasb') else '')
                         for h in v['hits'])
        lines.append(f'{where}  {uses}')
    shown = r['offset'] + len(r['page'])
    if shown < r['verses']:
        lines.append(f"… {r['verses'] - shown:,} more verses (--offset {shown})")
    return '\n'.join(lines + [ATTRIBUTION + '; NASB95 words linked by rules from open data (decision 94), not Lockman’s tagging.'])


def cmd_entity(kind):
    def run(db, args, home):
        from server import people
        if not people.installed(home):
            raise Problem('People and places are not loaded (python3 -m server.people FOLDER; see README)')
        matches = people.find(home, kind, args.name)
        if not matches:
            raise Problem(f'No {kind} named “{args.name}”')
        found = people.entity(db, home, dict(kind=kind, id=matches[args.which - 1 if 0 < args.which <= len(matches) else 0]['id'],
                                             offset=args.offset, limit=args.limit))
        result = dict(kind=kind, item=found['item'], verses=found['verses'], others=[m['name'] for m in matches[1:6]],
                      page=[dict(reference=f"{p['book']} {p['chapter']}:{p['verse']}", text=p['text']) for p in found['page']],
                      notes=[dict(id=n['id'], reference=reference(n), body=n['body']) for n in found['notes']],
                      attribution=found['attribution'])
        if kind == 'place':
            # Where it was: OpenBible's possible sites with their confidence, votes, sources and photos.
            from server import geo
            result['locations'] = [p for p in geo.for_people_place(home, found['item']['id']) if p]
            if result['locations']:
                result['locations_attribution'] = geo.ATTRIBUTION + '. ' + geo.PHOTO_ATTRIBUTION
        return result
    return run


def show_locations(places):
    """OpenBible's places joined to a Theographic one: each candidate site with its confidence."""
    lines = []
    for p in places:
        lines.append(f"\nWhere it was ({p['name']}, OpenBible; named in {p['verses']} verses" + (f"; {p['comment']}" if p['comment'] else '') + '):')
        for c in p['candidates']:
            if c['lon'] is None:
                lines.append(f"  · {c['name']}" + (f" ({c['votes']})" if c['votes'] else ''))
                continue
            where = f"{c['lat']:.4f}, {c['lon']:.4f}"
            lines.append(f"  · {c['name']} ({where}): {c['confidence']}" + (f", {max(0, c['score']) / 10:.0f}%" if c['score'] is not None else '')
                         + (f"; {c['votes']}" if c['votes'] else '') + (f"; {c['trend']}" if c['trend'] else ''))
            detail = '; '.join(filter(None, [c['how'], c['via'] and f"by way of {c['via']}", c['precision'],
                                             c['coordinates'] and f"coordinates from {c['coordinates']}" + (' (ODbL 1.0)' if c['osm'] else '')]))
            if detail:
                lines.append(f'      {detail}')
            if c['photo']:
                ph = c['photo']
                lines.append(f"      photo: {ph['caption']} — {ph['creator']}, {ph['licence']}" + (f" ({ph['source_url']})" if ph['source_url'] else ''))
        if p['sources']:
            lines.append('  Sources counted: ' + '; '.join(s['name'] + (f" ({s['detail']})" if s['detail'] else '') for s in p['sources'][:12])
                         + (f" and {len(p['sources']) - 12} more" if len(p['sources']) > 12 else ''))
    return lines


def show_entity(r):
    it = r['item']
    lines = [it.get('display') or it.get('title')]
    if r['kind'] == 'person':
        when = lambda y: f"c. {1 - y} BC" if y <= 0 else f"c. AD {y}"
        b, d = it['birth'], it['death']
        span = f"{when(b)} – {when(d)}" if b is not None and d is not None else f"born {when(b)}" if b is not None \
            else f"died {when(d)}" if d is not None else ''
        lines.append(' · '.join(filter(None, [it['gender'], span, it['also_called'] and f"also called {it['also_called']}"])))
        for key, label in [('father', 'father'), ('mother', 'mother'), ('partners', 'married to'), ('siblings', 'siblings'), ('children', 'children')]:
            if it['family'].get(key):
                lines.append(f"{label}: " + ', '.join(x['name'] for x in it['family'][key]))
    elif r['kind'] == 'place':
        # Theographic's one point only when OpenBible's possible sites aren't there to show instead.
        point = it['lat'] is not None and not r.get('locations') and f"{it['lat']}, {it['lon']}"
        lines.append(' · '.join(filter(None, [it['feature'], point, it['aliases']])))
    lines.append(f"Named in {r['verses']} verses" + (f"; also: {', '.join(r['others'])}" if r['others'] else ''))
    if r['notes']:
        lines.append('Your notes on these verses: ' + ', '.join(f"{n['reference']} ({n['id'][:8]})" for n in r['notes']))
    if r.get('locations'):
        lines += show_locations(r['locations'])
    lines += ['', (it.get('description') or '')[:1200], ''] + [f"{p['reference']}: {short(p['text'] or '', 90)}" for p in r['page']]
    return '\n'.join(lines + [r['attribution']] + ([r['locations_attribution']] if r.get('locations') else []))


def cmd_pictures(db, args, home):
    """The pictures on a passage, collection by collection, with each one's credits; and photos of
    the places its chapter names."""
    from server import geo, media
    library = library_ready(home)
    ref = passage(db, args.passage)
    start = ref.get('verse', 1)
    end = ref.get('endVerse', ref.get('verse', 999) if 'endChapter' not in ref else 999)
    lib = library.connect(home)
    try:
        collections = media.for_passage(lib, ref['book'], library.position(ref['chapter'], start), library.position(ref['chapter'], end))
    finally:
        lib.close()
    return dict(passage=library.label(ref['book'], library.position(ref['chapter'], start), library.position(ref['chapter'], end)),
                collections=collections, place_photos=geo.chapter_photos(home, ref['book'], ref['chapter']),
                place_photo_attribution=geo.PHOTO_ATTRIBUTION)


def show_pictures(r):
    lines = [f"Pictures on {r['passage']}"]
    if not r['collections'] and not r['place_photos']:
        lines.append('None in the library.')
    for c in r['collections']:
        lines.append(f"\n{c['collection']} ({c['total']}" + (', shown with the whole book' if c['kind'] == 'maps' else '') + ')')
        for p in c['pictures']:
            credit = ', '.join(filter(None, [p['creator'], p['licence'] and p['licence'] + (f" <{p['licence_url']}>" if p['licence_url'] else '')]))
            lines.append(f"  [{p['id']}] {p['title']}" + (f" — {credit}" if credit else ''))
            if p['caption']:
                lines.append(f"      {short(p['caption'], 140)}")
            if p['passages']:
                lines.append('      on ' + ', '.join(p['passages']))
            if p['source_url']:
                lines.append(f"      from {p['source_url']}")
        if c['licence']:
            lines.append(f"  ({c['collection']}: {short(c['licence'], 220)})")
    if r['place_photos']:
        lines.append('\nPhotos of the places the chapter names')
        for p in r['place_photos']:
            lines.append(f"  {p['place_name']}: {p['caption']} ({p['site']}, {p['confidence'].lower()}) — {p['creator']}, {p['licence']}"
                         + (f" <{p['licence_url']}>" if p['licence_url'] else '') + (f", {p['source_url']}" if p['source_url'] else ''))
        lines.append(r['place_photo_attribution'])
    return '\n'.join(lines)


def cmd_here(db, args, home):
    from server import people
    ref = passage(db, args.passage)
    found = people.in_chapter(home, dict(book=ref['book'], chapter=ref['chapter']))
    if not found['installed']:
        raise Problem('People and places are not loaded (python3 -m server.people FOLDER; see README)')
    pick = lambda items: [dict(name=x['name'], verses=x['verses']) for x in items]
    return dict(chapter=f"{ref['book']} {ref['chapter']}", people=pick(found['people']), places=pick(found['places']),
                events=pick(found['events']), attribution=found['attribution'])


def show_here(r):
    fmt = lambda items: ', '.join(f"{x['name']} ({','.join(map(str, x['verses']))})" for x in items) or 'none'
    return '\n'.join([r['chapter'], 'People: ' + fmt(r['people']), 'Places: ' + fmt(r['places']),
                      'Events: ' + fmt(r['events']), r['attribution']])


# ---- the open library: translations, commentaries, fathers, topics, confessions (read only) ----

def library_ready(home):
    from server import library
    if not library.installed(home):
        raise Problem('The open library is not loaded (python3 -m server.opendata FOLDER, then python3 -m server.library FOLDER; see README)')
    return library


def verses_of(db, text, most=50):
    ref = passage(db, text)
    if 'endChapter' in ref:
        raise Problem('Give verses within one chapter')
    start = ref.get('verse', 1)
    end = ref.get('endVerse', ref.get('verse', 999 if 'verse' not in ref else start))
    if end == 999:
        end = db.execute("SELECT MAX(verse) FROM verses WHERE resource='NASB95' AND book=? AND chapter=?",
                         (ref['book'], ref['chapter'])).fetchone()[0] or 1
    if end - start >= most:
        raise Problem(f'Choose up to {most} verses')
    return ref, dict(book=ref['book'], chapter=ref['chapter'], start=start, end=end)


def cmd_compare(db, args, home):
    library = library_ready(home)
    ref, q = verses_of(db, args.passage, 30)
    found = library.compare(db, home, dict(q, sources=args.sources or ''))
    out = dict(reference=format_passage(ref), nasb=found['nasb'],
               translations=[dict(short=t['short'], name=t['name'], licence=t['licence'], verses=t['verses'])
                             for t in found['translations'] if t['verses']])
    if getattr(args, 'differences', False):
        # The Translations tab's comparison (server/wording.py): each verse's words that differ from NASB95's.
        from server import wording
        wording.with_differences(out, ignore_case=not getattr(args, 'keep_case', False),
                                 ignore_punctuation=not getattr(args, 'keep_punctuation', False),
                                 ignore_marks=not getattr(args, 'keep_marks', False))
        out['differences'] = ('Each verse compared word by word with NASB95: difference is the % of words unmatched on '
                              'either side; changes are NASB95\'s words and the version\'s where they differ ("" where '
                              'one side has none). Verses NASB95\'s source is missing are not compared.')
    return out


def show_compare(r):
    lines = [r['reference'], 'NASB95: ' + ' '.join(f"[{v['verse']}] {v['text']}" for v in r['nasb'])]

    def changed(v):
        if 'difference' not in v:
            return ''
        changes = '; '.join(f"“{c['nasb']}” → “{c['text']}”" for c in v['changes'][:8])
        return f" ⟨{v['difference']}% differs" + (f": {changes}" if changes else '') + '⟩'
    for t in r['translations']:
        lines.append(f"{t['short']}: " + ' '.join(f"[{v['verse']}{' = ' + v['native'] if v.get('native') else ''}] {v['text']}{changed(v)}"
                                                  for v in t['verses']))
    licences = [f"{t['short']}: {t['licence']}" for t in r['translations'] if not t['licence'].startswith('Public domain')]
    return '\n'.join(lines + ['Other translations: public domain' + (', except:' if licences else '.')] + licences)


def cmd_commentary(db, args, home):
    from server import sermons
    library = library_ready(home)
    ref, q = verses_of(db, args.passage)
    found = sermons.add_to_commentary(library.commentary(home, dict(q, source=args.source or '')), home,
                                      dict(q, source=args.source or ''))
    return dict(reference=format_passage(ref), commentaries=[dict(id=c['id'], name=c['name'], licence=c['licence'],
                sections=c['sections'], overview=c['overview'] if args.overview else None, entries=c['entries'])
                for c in found['commentaries'] if c['entries']])


def show_commentary(r):
    lines = [r['reference']]
    for c in r['commentaries']:
        lines += ['', f"## {c['name']} ({c['licence']})"]
        if c.get('overview'):
            lines += ['[overview of the chapter]', c['overview'], '']
        for e in c['entries']:
            if e.get('earlier'):
                lines.append(f"[from verse {e['verse']}, the section this verse is in]" if c['sections']
                             else f"[verse {e['verse']}, the nearest note before]")
            elif e['last'] > e['verse']:
                lines.append(f"[verses {e['verse']}–{e['last'] if e['last'] < 999 else 'end'}]")
            else:
                lines.append(f"[verse {e['verse']}]")
            if e.get('sermon'):
                s = e['sermon']
                lines[-1] = lines[-1][:-1] + f"; from the exposition of {s['on']} printed with {s['label']}, “{s['title']}”" \
                    + (f" ({s['year']})" if s.get('year') else '') + ']'
            lines.append(e['text'])
    return '\n'.join(lines) if len(lines) > 1 else f"No commentary on {r['reference']}."


def cmd_differ(db, args, home):
    """Where the commentators differ on verses (decision 90): what is kept, checked against the
    library; with --add, keeps new questions (every quote checked first); with no passage, the
    verses that have them."""
    from server import differ
    library_ready(home)
    if not args.passage:
        return dict(prepared=[dict(reference=f'{b} {c}:{s}' + (f'–{e}' if e != s else ''), made_by=m, made_on=d)
                              for b, c, s, e, m, d in differ.prepared(home)])
    ref, q = verses_of(db, args.passage)
    if args.add:
        raw = sys.stdin.read() if args.add == '-' else Path(args.add).read_text()
        questions = json.loads(raw)
        if isinstance(questions, dict):
            questions = questions.get('questions', [])
        result = differ.add(home, q['book'], q['chapter'], q['start'], q['end'], questions,
                            made_by=args.model or 'claude', strict=not args.keep_checked)
        return dict(reference=format_passage(ref), added=True, questions=result['kept'], problems=result['problems'],
                    made_by=result['made_by'], made_on=result['made_on'])
    found = differ.read(home, q['book'], q['chapter'], q['start'], q['end'])
    return dict(reference=format_passage(ref), added=False, **(found or dict(questions=[], made_by=None, made_on=None, problems=[])))


def show_differ(r):
    if 'prepared' in r:
        return '\n'.join([f"{p['reference']} ({p['made_by']}, {p['made_on']})" for p in r['prepared']]) \
            or 'No verses have Where they differ yet (wol differ PASSAGE --add FILE).'
    if not r['questions']:
        return f"Nothing prepared on where the commentators differ on {r['reference']}."
    lines = [('Kept: ' if r['added'] else '') + f"Where they differ on {r['reference']} ({r['made_by']}, {r['made_on']})"]
    for q in r['questions']:
        lines += ['', q['question']]
        for a in q['answers']:
            lines.append(f"  - {a['answer']}: " + '; '.join(f"{w['source']} (“{w['quote']}”)" for w in a['works']))
    if r.get('problems'):
        lines += ['', 'Left out: ' + '; '.join(r['problems'])]
    return '\n'.join(lines)


def cmd_intro(db, args, home):
    library = library_ready(home)
    ref = passage(db, args.book)
    return library.introduction(home, dict(book=ref['book'], source=args.source or 'tyndale'))


def show_intro(r):
    return f"{r['book']}: introduction from {r['name']} ({r['licence']})\n\n{r['text']}\n\nAlso: " + ', '.join(o['id'] for o in r['others'])


def cmd_fathers(db, args, home):
    library = library_ready(home)
    ref, q = verses_of(db, args.passage)
    found = library.fathers(home, dict(q, father=args.father or '', offset=args.offset, limit=args.limit))
    return dict(reference=format_passage(ref), total=found['total'], writers=found['writers'], entries=found['entries'],
                attribution=found['attribution'])


def show_fathers(r):
    lines = [f"{r['reference']}: {r['total']} excerpts from " + ', '.join(f"{w['name']} ({w['n']})" for w in r['writers'])]
    for e in r['entries']:
        lines += ['', f"{e['father']}{e['note']}" + (f", AD {e['year']}" if e['year'] else '') + f" — {e['title']} (on {e['on']})", e['text']]
    return '\n'.join(lines + ['', r['attribution']])


def cmd_topics(db, args, home):
    library = library_ready(home)
    ref, q = verses_of(db, args.passage)
    return dict(reference=format_passage(ref), topics=library.topics_for(home, q, db)['topics'])


def show_topics(r):
    return '\n'.join([f"Topics listing {r['reference']}:"] + [f"{t['name']} ({'Nave' if t['source'] == 'nave' else 'Torrey'}, "
                     f"{t['refs']} passages; id {t['id']})" + (f": {'; '.join(t['headings'])}" if t['headings'] else '')
                     for t in r['topics']]) if r['topics'] else f"No topic lists {r['reference']}."


def cmd_topic(db, args, home):
    library = library_ready(home)
    if args.name.isdigit():
        ident = int(args.name)
    else:
        found = library.find_topics(home, args.name)
        if not found:
            raise Problem(f'No topic named “{args.name}”')
        ident = found[args.which - 1 if 0 < args.which <= len(found) else 0]['id']
    t = library.topic(db, home, dict(id=ident, with_text=args.with_text))
    return dict(id=t['id'], name=t['name'], source=t['source_name'], attribution=t['attribution'],
                sections=[dict(heading=s['heading'], level=s['level'], passages=[dict(reference=p['label'],
                          text=' '.join(v['text'] for v in p['verses'])) for p in s['passages']]) for s in t['sections']],
                notes=[dict(id=n['id'], reference=reference(n), body=n['body']) for n in t['notes']],
                also=[dict(id=a['id'], source=a['source']) for a in t['also']])


def show_topic(r):
    lines = [f"{r['name']} — {r['source']} (id {r['id']})"]
    if r['notes']:
        lines.append('Your notes on these passages: ' + ', '.join(f"{n['reference']} ({n['id'][:8]})" for n in r['notes']))
    for s in r['sections']:
        lines += ['', '  ' * s['level'] + (s['heading'] or '(passages)')]
        lines += ['  ' * s['level'] + f"  {p['reference']}" + (f": {short(p['text'], 110)}" if p['text'] else '') for p in s['passages']]
    return '\n'.join(lines + ['', r['attribution']])


def cmd_confessions(db, args, home):
    library = library_ready(home)
    ref, q = verses_of(db, args.passage)
    found = library.confessions_for(home, q)
    return dict(reference=format_passage(ref), items=found['items'], attribution=found['attribution'])


def show_confessions(r):
    lines = [f"Confessions and catechisms citing {r['reference']}:"]
    for i in r['items']:
        lines += ['', f"{i['document']} {i['label']}" + (f" ({i['title']})" if i['title'] else '') + f"  [wol creed {i['creed']} --item {i['ord']}]"]
        lines += [x for x in [i['question'], i['text']] if x]
    return '\n'.join(lines + ['', r['attribution']]) if r['items'] else f"No confession or catechism cites {r['reference']}."


def cmd_creed(db, args, home):
    library = library_ready(home)
    if not args.id:
        return dict(list=library.creeds_list(home)['creeds'])
    return library.creed(db, home, dict(id=args.id, item=str(args.item) if args.item is not None else ''))


def show_creed(r):
    if 'list' in r:
        return '\n'.join(f"{c['id']}: {c['title']} ({c['year']}, {c['items']} items)" for c in r['list'])
    lines = [f"{r['title']} ({r['year']})"]
    for i in r['items']:
        if r['chosen'] is not None and i['ord'] != r['chosen']:
            continue
        lines += ['', f"{i['label']}" + (f" {i['title']}" if i['title'] else '')] + [x for x in [i['question'], i['text']] if x]
        if i['proofs']:
            lines.append('Proofs: ' + '; '.join(p['label'] for p in i['proofs']))
            if r['chosen'] is not None:
                lines += [f"  {p['label']}: " + ' '.join(v['text'] for v in p.get('verses', [])) for p in i['proofs']]
    return '\n'.join(lines + ['', r['attribution']])


def cmd_devotional(db, args, home):
    library = library_ready(home)
    from datetime import date
    day = args.day or date.today().strftime('%m-%d')
    return library.devotional(db, home, dict(day=day))


def cmd_people_groups(db, args, home):
    """The unreached people group shown at the foot of Pray for on a day (lane content-plans)."""
    library = library_ready(home)
    from datetime import date
    from server import joshua
    conn = library.connect(home)
    try:
        found = joshua.people_group(conn, args.day or date.today().isoformat())
    finally:
        conn.close()
    return found or {'installed': False, 'note': "Joshua Project's people groups aren't in the library: rebuild it "
                                                 '(python3 -m server.library) with the CSV in the downloads'}


def show_people_groups(r):
    if not r.get('group'):
        return r.get('note', '')
    g = r['group']
    facts = [f"{g['population']:,} people" if g['population'] else '', g['religion'],
             f"{g['evangelical']:g}% evangelical" if g['evangelical'] is not None else '', g['language'], 'Bible: ' + g['bible']]
    return '\n'.join([f"{r['day']}: {g['name']}, {g['country']}", ' · '.join(f for f in facts if f), g['url'],
                      f"{r['credit']} ({r['credit_url']})"])


def show_devotional(r):
    lines = []
    for chain in r.get('daily_light', []):
        lines += [f"Daily Light, {chain['time']}:"] + [f"  {p['label']}: " + ' '.join(v['text'] for v in p['verses'])
                                                      for p in chain['passages']] + ['']
    for x in r['readings']:
        verse = x['passage']
        lines += [f"{x['title']} — {verse['label'] if verse else ''}",
                  ' '.join(v['text'] for v in verse['verses']) if verse else x['quote'], '', x['text'], '']
    if lines:
        lines.append(f"{r['name']}: {r['attribution']}")
    c = r.get('checkbook')
    if c:
        verse = c['passage']
        lines += ['', f"{c['name']}: {c['title']} — {verse['label'] if verse else ''}",
                  ' '.join(v['text'] for v in verse['verses']) if verse else c['quote'], '', c['text'], '',
                  f"{c['name']}: {c['licence']}. Spurgeon quotes the KJV; the verse above is NASB95."]
    return '\n'.join(lines) if lines else 'No reading for that day.'


# ---- Hymns, Robertson's harmony, Koechlin's Day by Day (read only) ----

def cmd_hymns(db, args, home):
    from server import hymnals, library
    library_ready(home)
    if args.id:
        return dict(hymn=hymnals.hymn(db, home, args.id))
    if args.passage:
        ref, q = verses_of(db, args.passage)
        found = hymnals.for_passage(home, q['book'], library.position(q['chapter'], q['start']),
                                    library.position(q['chapter'], q['end']))
        return dict(reference=format_passage(ref), hymns=found)
    r = hymnals.listing(home, args.query or '', args.collection, args.number, args.limit)
    # A number in a collection ("Little Flock 123") is printed in full.
    if r['hymns'] and (args.number or (args.query and hymnals.lookup(args.query))):
        r['full'] = [hymnals.hymn(db, home, h['id']) for h in r['hymns'][:6]]
    return r


def show_hymn(h):
    head = (f"{h['collection_name']} {h['number']}: " if h['number'] else f"{h['collection_name']}: ") + h['title']
    lines = [head + (f" ({h['metre']})" if h['metre'] else ''), '']
    lines += [s + '\n' for s in h['stanzas']]
    if h['credits']:
        lines.append(h['credits'])
    for p in h['passages']:
        lines.append(f"{p['label']}: " + ' '.join(v['text'] for v in p['verses']) + (' …' if p['continues'] else ''))
    return '\n'.join(lines + [f"{h['collection_name']}: {h['licence']}."])


def show_hymns(r):
    if 'hymn' in r:
        return show_hymn(r['hymn'])
    if 'reference' in r:
        return '\n'.join([f"Hymns on {r['reference']}:"] + [f"  [{h['id']}] {h['collection_name']} {h['number']}: {h['title']}"
                                                             for h in r['hymns']]) if r['hymns'] else f"No hymn draws on {r['reference']}."
    if r.get('full'):
        return '\n\n'.join(show_hymn(h) for h in r['full'])
    if r['hymns']:
        return '\n'.join(f"[{h['id']}] {h['collection_name']}" + (f" {h['number']}" if h['number'] else '') + f": {h['title']}"
                         + (f" — {h['first_line']}" if h['first_line'] and h['first_line'] != h['title'] else '')
                         + (f" ({h['metre']})" if h['metre'] else '') for h in r['hymns'])
    return '\n'.join(['Hymn collections (look one up as "Little Flock 123", "Psalter 23", "Paraphrase 2"):']
                     + [f"  {c['short']}: {c['name']}, {c['rows']} — {c['licence']}" for c in r['collections']])


def cmd_harmony(db, args, home):
    from server import harmony, library
    library_ready(home)
    if args.passage:
        ref, q = verses_of(db, args.passage)
        return dict(reference=format_passage(ref), sections=harmony.sections_for(
            home, q['book'], library.position(q['chapter'], q['start']), library.position(q['chapter'], q['end'])))
    if args.section:
        return dict(section=harmony.section(db, home, args.section))
    r = harmony.outline_of(home)
    if not r['installed']:
        raise Problem('Robertson’s Harmony is not in the open library (python3 -m server.library FOLDER)')
    return r


def show_harmony(r):
    if 'reference' in r:
        return '\n'.join([f"{r['reference']} in Robertson’s Harmony:"] + [f"  § {s['label']}. {s['title']}" for s in r['sections']]) \
            if r['sections'] else f"{r['reference']} is in no section of Robertson’s Harmony."
    if 'section' in r:
        s = r['section']
        lines = [f"§ {s['label']}. {s['title']}"]
        if s['part']:
            lines.append(f"{s['part']['label']}: {s['part']['title']}" + (f" — {s['part']['period']}" if s['part']['period'] else ''))
        for p in s['passages']:
            lines += ['', p['reference'] + ' (NASB95):', ' '.join(f"[{v['verse']}] {v['text']}" for v in p['verses'])]
        if s['parts']:
            lines += [''] + [f"  § {c['label']} {c['title']}" for c in s['parts']]
        if s['notes']:
            lines += ['', 'Robertson’s notes:'] + s['notes']
        return '\n'.join(lines + ['', f"{s['name']}: {s['licence']}. Robertson printed the Revised Version; the passages "
                                      'above are NASB95.'])
    lines = [f"{r['name']}: {r['licence']}."]
    for p in r['parts']:
        lines += ['', f"{p['label']}. {p['title']}" + (f" — {p['period']}" if p['period'] else '')]
        lines += [f"  {'  ' if s['parent'] else ''}§ {s['label']}. {s['title']}" + (f" ({'; '.join(s['passages'])})" if s['passages'] else '')
                  for s in p['sections']]
    return '\n'.join(lines)


def cmd_koechlin(db, args, home):
    from datetime import date
    from server import devotionals
    library_ready(home)
    key = args.key
    if args.day:
        if not 1 <= args.day <= devotionals.KOECHLIN_YEARS * 365:
            raise Problem('Give a day from 1 to 1,825')
        key = devotionals.koechlin_day(args.day - 1)
    today = date.fromisoformat(args.date) if args.date else None
    return devotionals.koechlin_reading(db, home, key, today)


def show_koechlin(r):
    lines = [f"Day by Day, Year {r['year']}, {r['date']}: {r['printed']}"
             + (f" (day {r['plan']['day']} of “{r['plan']['name']}”)" if r['plan'] else '')]
    for p in r['passages']:
        lines += ['', p['reference'] + ' (NASB95):', ' '.join(f"[{v['verse']}] {v['text']}" for v in p['verses'])]
    lines += [''] + r['comment']
    return '\n'.join(lines + ['', f"{r['name']}: {r['licence']}. Koechlin quoted the KJV; the passages above are NASB95."])


def cmd_parallels(db, args, home):
    library = library_ready(home)
    ref, q = verses_of(db, args.passage)
    found = library.parallels_for(db, home, q)
    return dict(reference=format_passage(ref), sets=[dict(here=s['here'], passages=[dict(reference=p['label'],
                text=' '.join(v['text'] for v in p['verses'])) for p in s['passages']]) for s in found['sets']],
                attribution=found.get('attribution', ''), uses=found.get('uses'))


def show_parallels(r):
    lines = [f"Parallels to {r['reference']}:"]
    for s in r['sets']:
        lines += [f"{s['here']} ∥"] + [f"  {p['reference']}: {short(p['text'], 140)}" for p in s['passages']]
    uses = r.get('uses')
    if uses:
        # Lane used-in-the-nt: where the New Testament uses these verses, or which texts it uses.
        lines += [f"{uses['heading']}: " + ' · '.join(
            p['reference'] + (' (Beale and Carson)' if p['source'] == 'beale-carson' else '') for p in uses['passages'])]
    if not r['sets'] and not uses:
        return f"No parallel passages for {r['reference']}."
    return '\n'.join(lines + ([r['attribution']] if r['sets'] else []))


def cmd_dictionary(db, args, home):
    library = library_ready(home)
    ref, q = verses_of(db, args.passage)
    return dict(reference=format_passage(ref), articles=library.articles_for(db, home, q)['articles'])


def show_dictionary(r):
    return '\n'.join([f"Dictionary articles citing {r['reference']}:"] + [
        f"{a['title']} ({a['source']}, cites {a['refs']}; id {a['id']}): {a['snippet']}" for a in r['articles']]) \
        if r['articles'] else f"No dictionary article cites {r['reference']}."


def cmd_article(db, args, home):
    library = library_ready(home)
    if args.name.isdigit():
        ident = int(args.name)
    else:
        found = [a for a in library.find_articles(home, args.name, exact=True) if not args.source or a['source'] == args.source] \
            or [a for a in library.find_articles(home, args.name) if not args.source or a['source'] == args.source]
        if not found:
            raise Problem(f'No dictionary article named “{args.name}”')
        ident = found[0]['id']
    a = library.article(db, home, dict(id=ident))
    return dict(id=a['id'], title=a['title'], source=a['source_name'], attribution=a['attribution'], text=a['text'],
                cites=[p['label'] for p in a['passages']], also=[dict(id=o['id'], source=o['source']) for o in a['also']])


def show_article(r):
    also = '; also in ' + ', '.join(f"{o['source']} (id {o['id']})" for o in r['also']) if r['also'] else ''
    return '\n'.join([f"{r['title']} — {r['source']} (id {r['id']}){also}", '', r['text'], '',
                      'Cites: ' + '; '.join(r['cites'][:80]), r['attribution']])


def cmd_interlinear(db, args, home):
    library = library_ready(home)
    ref, q = verses_of(db, args.passage, 10)
    found = library.interlinear(home, q)
    if not found['installed']:
        raise Problem('The BSB translation tables are not loaded (README › Open library)')
    return dict(reference=format_passage(ref), verses=found['verses'], attribution=found['attribution'])


def show_interlinear(r):
    lines = [r['reference'] + ' (the BSB’s English order)']
    for v in r['verses']:
        lines.append(f"{v['verse']}: " + '  '.join(
            f"{w['english'] or ('(with next)' if w['with_next'] else '(not rendered)')} = {w['original']} ({w['translit']}, {w['strong']}, {w['parsing']})"
            for w in v['words']))
    return '\n'.join(lines + [r['attribution']])


def cmd_syntax(db, args, home):
    from server import library, syntax
    ref, q = verses_of(db, args.passage, 30)
    found = syntax.outline(home, q['book'], q['chapter'], q['start'], q['end'],
                           library=library.database(home) if library.installed(home) else None)
    if not found['installed']:
        raise Problem('The clause data is not loaded (python3 -m server.syntax FOLDER; see README)')
    return dict(reference=format_passage(ref), **{k: v for k, v in found.items() if k != 'installed'})


def show_syntax(r):
    lines = [f"{r['reference']}: clauses ({r['source']}), each indented under the clause it's part of"]
    for ln in r['lines']:
        pad = '  ' * ln['depth']
        lines.append(f"{pad}{ln['verse']}  {ln['original']}   [{ln['place'] or 'joining words'}{', continued' if ln['resumes'] else ''}]")
        if ln['english']:
            lines.append(f"{pad}      {ln['english']}")
    if r['referents']:
        lines += ['', "Who they are (a pronoun, or a verb's implied subject):"]
        for x in r['referents']:
            lines.append(f"  {x['verse']}  {x['text']} ({x['kind']}) → " + '; '.join(
                f"{t['word']}" + (f" “{t['gloss']}”" if t.get('gloss') else '') + f" ({t['reference']})" for t in x['refers_to']))
    if r['bhsa']:
        lines += ['', "ETCBC's BHSA, its own analysis (clause atoms, indented as it indents them):"]
        for b in r['bhsa']:
            about = ', '.join(x for x in (b['type'], b['kind'], b['relation'], b['text_type']) if x)
            lines.append(f"{'  ' * b['tab']}{b['verse']}  {b['original']}   [{about}]")
            lines.append(f"{'  ' * b['tab']}      " + ' | '.join(f"{p['function'] or p['type']}: {p['text']}" for p in b['phrases']))
    lines += ['', r['attribution'] or ''] + ([r['bhsa_attribution']] if r.get('bhsa_attribution') else [])
    if any(ln['english'] for ln in r['lines']):
        lines.append('English: the Berean Standard Bible’s, in its own order (public domain); NASB95 isn’t aligned word by word.')
    return '\n'.join(lines)


def cmd_lxx(db, args, home):
    library = library_ready(home)
    ref, q = verses_of(db, args.passage, 30)
    found = library.compare(db, home, dict(q, sources='LXX'))
    if not found.get('septuagint'):
        raise Problem('No Septuagint for that passage (it is loaded for the Old Testament; README › Open library)')
    return dict(reference=format_passage(ref), nasb=found['nasb'], septuagint=found['septuagint'],
                attribution=found['septuagint_attribution'])


EXTRA_REF = re.compile(r'^\s*(.+?)\s+(\d+)(?:\s*[:.]\s*(\d+)(?:\s*[-–]\s*(\d+))?)?\s*$')


def extra_reference(lib, text):
    """(book row, chapter, first verse, last verse) for a reference in a book outside the 66
    ("Tobit 1:1-5", "1 Macc 2", "Psalm 151", "Sus 5" for a book of one chapter), else None."""
    from server import bibles
    text = (text or '').strip()
    if re.match(r'(?i)^ps(a(lm)?s?)?\.?\s*151\b', text):
        rest = re.sub(r'(?i)^ps(a(lm)?s?)?\.?\s*151\s*', '', text).lstrip(':').strip()
        text = 'PS2 1' + (f':{rest}' if rest else '')
    m = EXTRA_REF.match(text)
    name = m[1] if m else text
    if not name.upper().startswith('PS2') and find_book(name, [(b, 150) for b in bibles.BOOKS]):
        return None  # one of the 66 ("Ps 23" isn't Psalm 151)
    book = bibles.find_extra_book(lib, name)
    if not book:
        return None
    if not m:
        return book, 1, 1, 999
    chapter, first, last = int(m[2]), m[3], m[4]
    if book['chapters'] == 1 and first is None and chapter > 1:
        chapter, first, last = 1, chapter, None  # one chapter: "Susanna 5" is its verse 5
    first = int(first) if first else 0
    return book, chapter, first, int(last) if last else (first if first else 999)


def library_source(lib, wanted):
    """A translation, form of the Septuagint or the KJV's Apocrypha by its id or short name."""
    row = lib.execute("""SELECT id,kind,name,short,licence FROM sources WHERE kind IN ('translation','septuagint','apocrypha')
        AND (id=? COLLATE NOCASE OR short=? COLLATE NOCASE) ORDER BY id=? COLLATE NOCASE DESC, kind DESC LIMIT 1""",
                      (wanted, wanted, wanted)).fetchone()
    if not row:
        ids = [r[0] for r in lib.execute("SELECT id FROM sources WHERE kind IN ('translation','septuagint','apocrypha') ORDER BY kind DESC, ord")]
        raise Problem(f'No translation "{wanted}". Loaded: {", ".join(ids)}')
    return dict(row)


def cmd_translation(db, args, home):
    """A passage in one translation: in the 66 books at NASB95's numbers (with the text's own where
    it differs), or in a book outside them (the Apocrypha, the Septuagint's own books)."""
    from server import bibles, septuagint
    library = library_ready(home)
    lib = library.connect(home)
    try:
        source = library_source(lib, args.source)
        extra = extra_reference(lib, args.passage)
        if extra:
            book, chapter, first, last = extra
            if source['id'] == 'KJV':
                source = library_source(lib, 'KJVA')
            rows = lib.execute('''SELECT verse,text,native,heading FROM extra_verses WHERE source=? AND book=? AND chapter=?
                                  AND verse BETWEEN ? AND ? ORDER BY verse''', (source['id'], book['id'], chapter, first, last)).fetchall()
            where = 'Psalm 151' if book['id'] == 'PS2' else f"{book['name']} {chapter}"
            if not rows:
                has = ', '.join(t['short'] for t in book['texts'])
                raise Problem(f"{source['name']} doesn't have {where}" + (f' (it is in: {has})' if has else ''))
            span = f':{first}' + (f'–{last}' if last != first else '') if first and last < 999 else ''
            return dict(reference=where + span, source=source, outside=True, status=book['status'],
                        verses=[{'verse': r['verse'], 'text': r['text'], **({'native': r['native']} if r['native'] else {}),
                                 **({'heading': r['heading']} if r['heading'] else {})} for r in rows])
    finally:
        lib.close()
    if source['kind'] == 'apocrypha':
        raise Problem(f"{source['name']} has only the books outside the 66; for the others use KJV")
    ref, q = verses_of(db, args.passage, 50)
    if source['kind'] == 'septuagint':
        found = library.compare(db, home, dict(q, sources='LXX')).get('septuagint') or []
        column = septuagint.COLUMNS[source['id']]
        verses = [{'verse': v['verse'], 'text': v[column], **({'native': v['lxx']} if v['renumbered'] else {}),
                   **({'loose': True} if v['loose'] else {})} for v in found if v[column]]
    else:
        found = library.compare(db, home, dict(q, sources=source['id']))['translations']
        verses = found[0]['verses'] if found else []
    if not verses:
        raise Problem(f"{source['name']} doesn't have {format_passage(ref)}")
    return dict(reference=format_passage(ref), source=source, outside=False, verses=verses)


def show_translation(r):
    s = r['source']
    lines = [f"{r['reference']} · {s['name']}"]
    if r.get('status'):
        lines.append(r['status'])
    for v in r['verses']:
        if v.get('heading'):
            lines.append(v['heading'])
        own = f" ({v['native']})" if v.get('native') else ''
        lines.append(f"[{v['verse']}]{own} {v['text']}" + (' ≈' if v.get('loose') else ''))
    return '\n'.join(lines + [s['licence']])


def cmd_other_books(db, args, home):
    """The books outside the 66 (grouped, with the texts that have each), or one chapter of one in
    every text that has it, verse by verse."""
    from server import bibles
    library = library_ready(home)
    lib = library.connect(home)
    try:
        if not bibles.installed(lib):
            raise Problem('The books outside the 66 are not loaded (python3 -m server.library FOLDER; README › Open library)')
        if not args.book:
            return dict(books=bibles.extra_books(lib))
        found = extra_reference(lib, f'{args.book} {args.chapter}' if args.chapter else args.book)
        if not found:
            raise Problem(f'No book outside the 66 called "{args.book}" (wol other-books lists them)')
        book, chapter = found[0], found[1]
        wanted = [s for s in (args.sources or '').split(',') if s]
        chapter_text = bibles.extra_chapter(lib, book['id'], chapter, wanted or None)
        if not chapter_text['verses']:
            raise Problem(f"{book['name']} has no chapter {chapter} here (it has {book['chapters']})")
        return dict(chapter_text, status=book['status'], group=book['group'], chapters=book['chapters'])
    finally:
        lib.close()


def show_other_books(r):
    if 'books' in r:
        lines, group = [], None
        for b in r['books']:
            if b['group'] != group:
                group = b['group']
                lines += ['', group]
            lines.append(f"  {b['name']} ({b['id']}, {b['chapters']} chapter{'s' if b['chapters'] != 1 else ''}): "
                         + ', '.join(t['short'] for t in b['texts']))
        return '\n'.join(lines[1:] + ['', 'Read one: wol other-books Tobit 1; one text: wol translation KJVA "Tobit 1:1-5"'])
    title = 'Psalm 151' if r['book'] == 'PS2' else f"{r['name']} {r['chapter']}"
    lines = [f"{title} ({r['group']}; {r['chapters']} chapter{'s' if r['chapters'] != 1 else ''})", r['status'], '']
    names = {t['id']: t['short'] for t in r['texts']}
    for v in r['verses']:
        lines.append(f"{v['verse'] or 'Before verse 1'}")
        for source, t in v['texts'].items():
            own = f" ({t['native']})" if t.get('native') else ''
            lines.append(f"  {names.get(source, source)}{own}: {t['text']}")
    return '\n'.join(lines + [''] + [f"{t['short']}: {t['licence']}" for t in r['texts']])


def show_lxx(r):
    nasb = {v['verse']: v['text'] for v in r['nasb']}
    lines = [r['reference']]
    for v in r['septuagint']:
        lines += ['', f"{v['verse']} NASB95: {nasb.get(v['verse'], '')}",
                  f"   LXX {v['lxx']}{' (loose match)' if v['loose'] else ''}: {v['greek'] or ''}", f"   Brenton: {v['english'] or ''}"]
    return '\n'.join(lines + ['', r['attribution']])


def cmd_variants(db, args, home):
    """Textual variants of verses (server/variants.py): HOTTP's ratings, the editions SBLGNT's
    apparatus and TAGNT compare, the early manuscripts CNTR transcribes, and NASB95's own notes
    that speak of manuscripts."""
    from server import nasbnotes, variants
    ref, q = verses_of(db, args.passage, 50)
    found = variants.passage(home, q, minor=getattr(args, 'minor', False))
    if not found['installed']:
        raise Problem('Textual variants are not loaded (python3 -m server.opendata FOLDER, then python3 -m server.variants FOLDER; '
                      'see README › Textual variants)')
    notes = nasbnotes.chapter_notes(db, home, q)
    nasb = [dict(verse=v['verse'], **n) for v in notes.get('verses', []) if q['start'] <= v['verse'] <= q['end']
            for n in variants.textual_notes(v['notes'])]
    sources = {k: dict(name=s['name'], kind=s['kind'], licence=s['licence']) for k, s in found['sources'].items()}
    return dict(reference=format_passage(ref), nasb_notes=nasb, rated=found['rated'], editions=found['editions'],
                minor_hidden=found['minor_hidden'], manuscripts=found['manuscripts'], sigla=found['sigla'], sources=sources)


def show_variants(r):
    sigla = r['sigla']

    def named(source, editions):
        return ', '.join(sigla.get(source, {}).get(e, e) for e in editions.split())

    def place(u):
        end = '' if (u['end_chapter'], u['end_verse']) == (u['chapter'], u['verse']) else \
            f"–{u['end_verse']}" if u['end_chapter'] == u['chapter'] else f"–{u['end_chapter']}:{u['end_verse']}"
        return f"{u['chapter']}:{u['verse']}{end}"

    lines = [f"{r['reference']}: textual variants"]
    if r['nasb_notes']:
        lines += ['', "NASB95's own notes:"] + [f"  {n['verse']}{n['letter']} {n['text']}" for n in r['nasb_notes']]
    if r['rated']:
        lines += ['', 'Editorial ratings: UBS Hebrew Old Testament Text Project (a committee rates its preferred reading A–D)']
        for u in r['rated']:
            lines.append(f"  {place(u)} (Hebrew {u['hebrew_ref']})")
            for x in u['readings']:
                versions = ', '.join(v[0] for v in x['versions'])
                lines.append(f"    {x['rating'] or '–'} {x['text']} “{x['literal']}”" + (f" [{versions}]" if versions else ''))
                if x['factors']:
                    lines.append('      factors: ' + '; '.join(f"{f['code']} {f['title']}".strip() for f in x['factors']))
            if u['remark']:
                lines.append(f"    Remark: {u['remark']}")
            if u['suggestion'] and u['suggestion'] != 'See Remark':
                lines.append(f"    Suggested: {u['suggestion']}")
    for source, title in (('sblgnt', 'SBLGNT apparatus'), ('tagnt', 'TAGNT edition readings')):
        units = [u for u in r['editions'] if u['source'] == source]
        if units:
            lines += ['', f'Printed editions compared ({title}; editions, not manuscripts)']
            for u in units:
                lines.append(f"  {place(u)} {u['base'] or '(nothing)'}" + ('  [minor]' if u['minor'] else ''))
                for x in u['readings']:
                    text = 'omit' if x['kind'].startswith('omit') else ('adds ' if x['kind'].startswith('add') else '') + x['text']
                    english = f" “{x['english']}”" if x['english'] else ''
                    lines.append(f"    {text}{english}: {named(source, x['editions'])}"
                                 + (' (a conjecture)' if 'conjecture' in x['kind'] else ''))
                if u['note']:
                    lines.append(f"    {u['note']}")
    if r['minor_hidden']:
        lines.append(f"  ({r['minor_hidden']} minor edition differences not shown: --minor shows them)")
    if r['manuscripts']:
        lines += ['', 'Early manuscripts (CNTR transcriptions; a manuscript with no surviving text of a verse is not listed)']
        for m in r['manuscripts']:
            shown = {'absent': 'the verse is not in this manuscript', 'absent?': 'apparently not in this manuscript',
                     'present': 'the verse is there, no letters legible', 'present?': 'apparently there'}.get(m['state'], m['reading'])
            lines.append(f"  {m['verse']} {m['name']}: {shown}")
    if len(lines) == 1:
        lines.append('No textual variants recorded for these verses.')
    lines += [''] + [f"{s['name']}: {s['licence']}" for s in r['sources'].values()]
    return '\n'.join(lines)


def cmd_vault(db, args, home):
    """The Obsidian vault's sermons, study notes and books: citing a passage, by words, or one to read."""
    from server import vault
    if not vault.installed(home):
        raise Problem('The Obsidian vault isn’t read in yet: python3 -m server.vault (or open the app once)')
    if args.doc:
        key = args.doc
        found = vault.document(db, home, {'id': key} if key.isdigit() else {'path': key})
        return dict(mode='doc', **{k: found[k] for k in ('id', 'kind', 'collection', 'title', 'author', 'date', 'url', 'path', 'body')},
                    refs=[r['label'] for r in found['refs']])
    if args.meaning:
        from server import meaning
        try:
            found = vault.meaning_search(home, args.meaning, kind=args.kind or None, most=args.limit)
        except meaning.Unavailable as error:
            raise Problem(str(error))
        return dict(mode='search', query=args.meaning, total=found['total'], results=found['results'], meaning=True,
                    indexed=found.get('indexed'), passages=found.get('passages'))
    if args.search or not args.passage:
        found = vault.search(home, dict(q=args.search or '', kind=args.kind or '', offset=args.offset))
        return dict(mode='search', query=args.search or '', total=found['total'], results=found['results'])
    ref, q = verses_of(db, args.passage)
    found = vault.for_passage(home, q, most=args.limit)
    return dict(mode='passage', reference=format_passage(ref), total=found['total'], groups=found['groups'])


def show_vault(r, args=None):
    def when(d):
        return ' · '.join(x for x in [d.get('collection'), d.get('date')] if x)
    if r['mode'] == 'doc':
        head = [f"{r['title']} ({r['kind']}, {r['collection']}{', ' + r['date'] if r['date'] else ''}; id {r['id']}; {r['path']})"]
        if r['url']:
            head.append(r['url'])
        if r['refs']:
            head.append('Cites: ' + ', '.join(r['refs'][:60]) + (' …' if len(r['refs']) > 60 else ''))
        return '\n'.join(head + ['', r['body']])
    if r['mode'] == 'search':
        how = ' by meaning' if r.get('meaning') else ''
        lines = [f"{r['total']} vault documents{how}" + (f" for “{r['query']}”" if r['query'] else '')]
        if r.get('meaning') and r.get('passages') and r['indexed'] < r['passages']:
            lines.append(f"  ({r['indexed']:,} of {r['passages']:,} passages indexed so far)")
        for d in r['results']:
            at = f" at {d['at'] // 60}:{d['at'] % 60:02d}" if d.get('at') is not None else ''
            score = f" ({d['score']:.2f})" if d.get('score') is not None else ''
            lines.append(f"  {d['id']:>5} {d['title']} — {when(d)}{at}{score}\n        {short(d.get('snippet') or '', 160)}")
        return '\n'.join(lines)
    lines = [f"{r['reference']}: {r['total']} documents in the Obsidian vault"]
    for g in r['groups']:
        if not g['items']:
            continue
        lines += ['', f"{g['name']} ({g['total']})"]
        for d in g['items']:
            at = f" at {d['at'] // 60}:{d['at'] % 60:02d}" if d.get('at') is not None else ''
            lines.append(f"  {d['id']:>5} {d['title']} — {when(d)} — on {d['label']}{at}")
            lines.append(f"        {short(d['excerpt'], 160)}")
    return '\n'.join(lines)


def cmd_sermons(db, args, home):
    """Spurgeon's sermons: on a passage (its text, the expositions, those quoting it), by words, or one to read."""
    from server import sermons, sermonindex
    if args.id and sermonindex.is_ours(args.id):
        # One of SermonIndex's (lane content-sermonindex): its words as SermonIndex gives them.
        found = sermonindex.sermon(home, args.id)
        if not found:
            raise Problem(f'No SermonIndex sermon {args.id} (python3 -m server.sermonindex FOLDER builds them)')
        return dict(mode='sermon', id=found['id'], label='', title=found['title'], volume=None, preached=None, published=None,
                    place=f"{found['preacher']}, {found['source']}", occasion=found['note'], texts=found['texts'], quote=found['note'],
                    words=found['words'], original_wording=None, passages=[], expositions=[], cites=[],
                    text='\n\n'.join(found['paragraphs']),
                    attribution=f"{found['preacher']}, from {found['source']} ({found['url']}): {found['licence']}")
    if not sermons.installed(home):
        raise Problem('Spurgeon’s sermons are not loaded (python3 -m server.opendata FOLDER, then python3 -m server.library '
                      'FOLDER; see README)')
    if args.number or args.id:
        found = sermons.sermon(db, home, {'number': args.number} if args.number else {'id': args.id})
        keep = ('id', 'label', 'title', 'volume', 'preached', 'published', 'place', 'occasion', 'texts', 'quote', 'words',
                'original_wording', 'attribution')
        return dict(mode='sermon', **{k: found[k] for k in keep},
                    passages=[dict(label=p['label'], verses=p.get('verses', [])) for p in found['passages']],
                    expositions=[e['label'] for e in found['expositions']], cites=[c['label'] for c in found['cites']],
                    text=sermons.as_text(found['blocks']))
    if getattr(args, 'meaning', None):
        found = sermons.search(home, dict(q=args.meaning, meaning='1', limit=args.limit))
        if found.get('reason'):
            raise Problem(found['reason'])
        return dict(mode='search', query=args.meaning, total=found['total'], results=found['results'], meaning=True,
                    indexed=found.get('indexed'), passages=found.get('passages'))
    if args.search is not None or not args.passage:
        found = sermons.search(home, dict(q=args.search or '', offset=args.offset, limit=args.limit))
        return dict(mode='search', query=found.get('query', ''), total=found['total'], results=found['results'])
    ref, q = verses_of(db, args.passage)
    found = sermons.for_passage(db, home, dict(q, offset=args.offset, limit=args.limit))
    return dict(mode='passage', reference=format_passage(ref), texts=found['texts'], texts_total=found['texts_total'],
                expositions=found['expositions'], quoting=found['quoting'], quoting_total=found['quoting_total'],
                attribution=found['attribution'])


def cmd_my_sermons(db, args, home):
    """Sermons the author heard, his own record (server/sermon_record.py): the list, or one with its notes."""
    from server import sermon_record
    if getattr(args, 'templates', False):
        return dict(mode='templates', removed=args.trash, templates=sermon_record.templates(home, removed=args.trash))
    if args.sermon:
        result = sermon_record.sermon(db, home, args.sermon)
        if getattr(args, 'scroll', False):
            from server import sermon_scroll
            result['scroll'] = sermon_scroll.read(home, sermon_record.find(home, args.sermon))
        return dict(mode='sermon', sermon=result)
    return dict(mode='list', query=args.search or '', sermons=sermon_record.listing(home, args.search, trash=args.trash))


def cmd_journal(db, args, home):
    """The author's journal, a page for every day (server/journal.py): the days written, newest first, or one."""
    from server import journal
    day, pages, trash = getattr(args, 'day', None) or None, bool(getattr(args, 'pages', False)), bool(getattr(args, 'trash', False))
    limit = getattr(args, 'limit', None)
    if limit is None:
        limit = 7 if pages else 30  # a day's pages are a whole projection of its leaf each
    today = journal.today()
    if day:
        day = today if day == 'today' else journal.checked_day(day)
        if not day:
            raise Problem('Give a day as yyyy-MM-dd, or "today"')
    listed = journal.days(home, day=day, trash=trash)
    found = journal.days(home, day=day, limit=limit, pages=True, trash=trash) if pages else listed[:max(0, limit)]
    return dict(today=today, day=day, trash=trash, total=len(listed), days=found)


def cmd_setups(db, args, home):
    """Pen sets and study arrangements made in the app (server/setups.py), or the removed ones."""
    from server import setups
    return dict(removed=args.removed, **setups.listing(home, removed=args.removed))


def show_setups(r):
    from server import setups
    which = 'Removed ' if r['removed'] else ''
    lines = [f"{which}pen sets:" if r['pen_sets'] else f"No {which.lower()}pen sets."]
    for p in r['pen_sets']:
        lines.append(f"  {p['name']}  ({setups.describe_pens(p['pens'])}; id {(p['id'] or '')[:8]})")
    lines.append(f"{which}study arrangements:" if r['arrangements'] else f"No {which.lower()}study arrangements.")
    for a in r['arrangements']:
        lines.append(f"  {a['name']}  ({setups.describe_setup(a['setup'])}; id {(a['id'] or '')[:8]})")
    if r.get('closed_layouts'):
        lines.append("As each device last closed:")
        for a in r['closed_layouts']:
            lines.append(f"  {a['name']}  ({setups.describe_setup(a['setup'])}; id {(a['id'] or '')[:8]})")
    return '\n'.join(lines)


def show_my_sermons(r):
    def head(s):
        who = f" — {s['speaker']}" if s['speaker'] else ''
        return f"{s['held_on'] or 'no day'}  {s['title']}{who}" + ('  [in Trash]' if s['in_trash'] else '')
    if r['mode'] == 'templates':
        if not r['templates']:
            return 'No removed templates.' if r['removed'] else 'No templates.'
        def template(t):
            paper = t['paper'] or "the device's own paper"
            kind = 'removed' if r['removed'] else ('built in, changed' if t['edited'] else 'built in') if t['built_in'] else 'his own'
            return f"{t['name']}  ({paper}; {kind}; id {t['id'][:16]})\n  " + (' · '.join(t['headings']) or 'nothing printed on the page')
        return '\n'.join(template(t) for t in r['templates'])
    if r['mode'] == 'list':
        if not r['sermons']:
            return 'No sermons match.' if r['query'] else 'No sermons yet.'
        def line(s):
            facts = '; '.join(x for x in [s['passage'] or '', f"{s['entries']} notes", f"id {s['id'][:8]}"] if x)
            return head(s) + f'  ({facts})' + ('\n  Cited: ' + ', '.join(s['cited']) if s['cited'] else '')
        return '\n'.join(line(s) for s in r['sermons'])
    s = r['sermon']
    lines = [head(s) + f"  (id {s['id']})"]
    recording = s.get('recording')
    if recording and recording.get('choice'):
        choice = recording['choice']
        seconds = int(choice.get('startsAt', 0))
        removed = ' [removed; Restore available]' if recording.get('removed_at') else ''
        lines.append(f"Recording: {choice.get('link', '')}{removed} · Starts at {seconds // 60}:{seconds % 60:02d}")
    facts = [f"Main passage: {s['passage']}" if s['passage'] else '', f"Speaker reads: {s['speaker_reads']}" if s['speaker_reads'] else '']
    if any(facts):
        lines.append(' · '.join(x for x in facts if x))
    if s['cited']:
        lines.append('Passages cited: ' + ', '.join(s['cited']))
    for o in s.get('outline_files', []):
        what = 'pasted words' if o['kind'] == 'text' else ('a PDF' if o['content_type'] == 'com.adobe.pdf' else 'a picture')
        lines.append(f"Outline: {o['name']} ({what}; id {o['id'][:8]})" + (f"\n    {short(o['text'])}" if o['text'] else ''))
    for part in s['parts']:
        if not part['notes']:
            continue
        lines += ['', part['name']]
        for n in part['notes']:
            where = 'page' if n['page'] else n['reference']
            lines.append(f"  {'• point ' if n['kind'] == 'point' else ''}{where}  note {n['id'][:8]}")
            if n['body']:
                lines.append('    ' + short(n['body']))
    return '\n'.join(lines)


def cmd_books(db, args, home):
    """Classic books (Calvin, Hodge, Owen, Edersheim, the Fathers…): those citing a passage, by
    words, one section to read, or the list."""
    from server import books
    if not books.installed(home):
        raise Problem('The classic books are not loaded (python3 -m server.opendata FOLDER, then python3 -m server.books '
                      'FOLDER; see README)')
    if args.section:
        return dict(mode='section', **books.section_text(home, args.section))
    if args.search:
        return dict(mode='search', query=args.search, results=books.search(home, args.search, args.limit))
    if not args.passage:
        return dict(mode='list', books=books.listing(home))
    ref, q = verses_of(db, args.passage)
    found = books.for_passage(home, q['book'], q['chapter'], q['start'], q['end'], most=args.limit * 4)
    return dict(mode='passage', reference=format_passage(ref), books=found)


def cmd_library(db, args, home):
    """Every work in the library in its eleven kinds (the Mac app's Library; lane reshelving), with its writer, when and
    who (tradition) and, for a work read in the reader, whether the author is reading it or has finished
    it (lane Lib, server/catalog.py)."""
    from server import booknotes, catalog
    found = catalog.works(home, booknotes.places(home))

    def fold(text):
        return (text or '').casefold()
    if getattr(args, 'kind', None):
        want = fold(args.kind)
        kinds = [k for k in catalog.KINDS if fold(k) == want] or [k for k in catalog.KINDS if fold(k).startswith(want)]
        if not kinds:
            raise Problem('Kinds: ' + ', '.join(catalog.KINDS))
        found = [w for w in found if w['kind'] in kinds]
    if getattr(args, 'tradition', None):
        want = fold(args.tradition)
        ids = {t['id'] for t in catalog.TRADITIONS if want in (t['id'], fold(t['name'])) or fold(t['name']).startswith(want)}
        if not ids:
            raise Problem('Traditions: ' + ', '.join(f"{t['id']} ({t['name']})" for t in catalog.TRADITIONS))
        found = [w for w in found if w['tradition'] in ids]
    if getattr(args, 'status', None):
        want = {'reading': 'Reading', 'finished': 'Finished', 'not-started': None}[args.status]
        found = [w for w in found if 'status' in w and w['status'] == want]
    if getattr(args, 'search', None):
        words = fold(args.search).split()
        found = [w for w in found if all(x in fold(f"{w['title']} {w['author']} {w['id']}") for x in words)]
    # Each sermon is its own work (lane sermon-items): listed one by one for a source, words or a
    # status; otherwise one row for each source with how many sermons it has.
    if getattr(args, 'source', None):
        want = fold(args.source)
        sources = sorted({w['from'] for w in found if w.get('from')})
        chosen = [x for x in sources if fold(x) == want] or [x for x in sources if want in fold(x)]
        if not chosen:
            raise Problem('Sermons come from: ' + ', '.join(sources))
        found = [w for w in found if w.get('from') == chosen[0]]
    elif not getattr(args, 'search', None) and not getattr(args, 'status', None):
        folded, seen = [], {}
        for w in found:
            if not w.get('from'):
                folded.append(w)
                continue
            if w['from'] not in seen:
                seen[w['from']] = dict(id='from:' + w['from'], kind=w['kind'], title=w['from'], author=w['author'], when='',
                                       tradition=w['tradition'], tradition_name=w['tradition_name'], sermons=0, authors=set())
                folded.append(seen[w['from']])
            seen[w['from']]['sermons'] += 1
            seen[w['from']]['authors'].add(w['author'])
        for row in seen.values():
            authors = row.pop('authors')
            row['author'] = next(iter(authors)) if len(authors) == 1 else ''
        found = folded
    groups = [dict(kind=k, count=sum(w['kind'] == k for w in found), works=[w for w in found if w['kind'] == k])
              for k in catalog.KINDS]
    return dict(total=len(found), kinds=[g for g in groups if g['count']], traditions=catalog.TRADITIONS)


def show_library(r):
    if not r['total']:
        return 'No works in the library match.'
    lines = [f"{r['total']} works"]
    for g in r['kinds']:
        lines.append(f"\n{g['kind']} ({g['count']})")
        for w in g['works']:
            about = [w['author'], w['tradition_name'], w['when']]
            if 'sermons' in w:
                about.append(f"{w['sermons']:,} sermon{'s' if w['sermons'] != 1 else ''} (--from \"{w['title']}\" lists them)")
            if w.get('status'):
                about.append(w['status'] + (f" ({w['page']})" if w['status'] == 'Reading' and w.get('page') else ''))
            said = ' · '.join(x for x in about if x)
            lines.append(f"  {w['title']}" + (f" — {said}" if said else '') + f"  [{w['id']}]")
    return '\n'.join(lines)


def facsimiles_ready(home):
    from server import facsimiles
    if not facsimiles.installed(home):
        raise Problem('The facsimiles are not loaded (python3 -m server.facsimiles FOLDER; see README › Facsimiles)')
    return facsimiles


def cmd_facsimiles(db, args, home):
    """The scanned books (Moulton–Milligan, Trench, Gesenius, Charles, Strong I) with their licences."""
    return dict(facsimiles=facsimiles_ready(home).listing(home))


def show_facsimiles(r):
    return '\n\n'.join(f"{f['id']}: {f['title']} ({f['author']}; {f['edition']}), {f['pages']} pages, opens by "
                       f"{f['opens']}{'' if f['searchable'] else '; page images only, not searchable'}\n  {f['licence']}\n  {f['path']}"
                       for f in r['facsimiles'])


def cmd_facsimile(db, args, home):
    """Where a facsimile opens: a Greek word (--lemma, --strong), a § (--section), one of Charles's
    works and chapters (--chapter), a printed page (--page), or its contents."""
    facsimiles = facsimiles_ready(home)
    places = facsimiles.lookup(home, args.facsimile, page=args.page, strong=args.strong, lemma=args.lemma,
                               section=args.section, chapter=args.chapter)
    return dict(places=places)


def show_facsimile(r):
    if not r['places']:
        return 'Nothing in the index for that.'
    lines = []
    for p in r['places']:
        where = f"p. {p['printed']}" if p['printed'] else 'an unnumbered page'
        if p.get('last') not in (None, p['page']):
            where += f" (somewhere up to scan page {p['last'] + 1})"
        sure = '' if p['certain'] else ' — where it falls by the alphabet or its neighbours, not checked'
        lines.append(f"{'  ' * p.get('depth', 0)}{p['work']}: {p['title']} — {where}, scan page {p['page'] + 1}{sure}")
    return '\n'.join(lines + ['', r['places'][0]['path']])


def cmd_audio(db, args, home):
    """The World English Bible read aloud (David Williams): a chapter's file, or a book's, or the list."""
    facsimiles = facsimiles_ready(home)
    result = facsimiles.audio(home)
    if not result['chapters']:
        raise Problem('The WEB recording is not loaded (python3 -m server.facsimiles FOLDER; see README › Facsimiles)')
    if args.passage:
        books = {}
        for c in result['chapters']:
            books[c['book']] = max(books.get(c['book'], 0), c['chapter'])
        parsed = parse_reference(args.passage, list(books.items()))
        if not parsed or 'error' in parsed:
            raise Problem(parsed['error'] if parsed else f'“{args.passage}” is not a book or chapter of the Bible')
        whole_book = not re.search(r'\d\s*$', args.passage) or args.passage.strip().split()[-1] == args.passage.strip()
        result = facsimiles.audio(home, parsed['ref']['book'], None if whole_book else parsed['ref']['chapter'])
    if not result['chapters']:
        raise Problem('The WEB recording is not loaded (python3 -m server.facsimiles FOLDER; see README › Facsimiles)')
    return result


def show_audio(r):
    info, chapters = r['info'], r['chapters']
    head = (f"{info.get('audio_title')} read by {info.get('audio_reader')} ({info.get('audio_recorded')}): "
            f"{info.get('audio_licence')}")
    if len(chapters) > 30:
        books = {}
        for c in chapters:
            books.setdefault(c['book'], []).append(c)
        return head + '\n' + '\n'.join(f"{b}: {len(cs)} chapters, {sum(c['bytes'] for c in cs) / 1e6:.0f} MB, "
                                       f"{sum(c['seconds'] or 0 for c in cs) / 60:.0f} min" for b, cs in books.items())
    return head + '\n' + '\n'.join(f"{c['book']} {c['chapter']}: {(c['seconds'] or 0) / 60:.1f} min, {c['bytes'] / 1e6:.1f} MB, "
                                   f"{c['path'] or c['url']}" for c in chapters)


def cmd_cited(db, args, home):
    """Everything citing or explaining a passage (the Mac app's Everything tab): the vault, the
    classic books, the fathers by writer, commentaries, Spurgeon, confessions, dictionaries, topics."""
    from server import citations
    ref, q = verses_of(db, args.passage)
    label = format_passage(ref)
    return dict(reference=label, groups=citations.gather(db, home, q, label, most=args.limit))


def cmd_cited_in(db, args, home):
    """Where the classic books, Spurgeon and the vault cite a chapter (verse by verse) or a whole
    book (chapter by chapter), and the works citing it most (the Everything group's Chapter and
    Book scopes)."""
    from server import citations
    parsed = parse_reference(args.passage, book_list(db))
    if not parsed or 'error' in parsed:
        raise Problem(parsed['error'] if parsed else f'“{args.passage}” is not a book or chapter of the Bible')
    whole_book = not re.search(r'\d\s*$', args.passage) or args.passage.strip().split()[-1] == args.passage.strip()
    return citations.spread(home, parsed['ref']['book'], None if whole_book else parsed['ref']['chapter'], most=args.limit)


def cmd_subjects(db, args, home):
    """What the library is about (subjects.sqlite3): the areas and subjects, one subject's works,
    sections, sermons and vault documents, or a work's subjects."""
    from server import subjects
    if not subjects.installed(home):
        raise Problem('The library’s subjects are not built (python3 -m server.meaning --books, then python3 -m server.subjects; '
                      'see README › Subjects)')
    if args.work:
        work = args.work if ':' in args.work else f'book:{args.work}'
        return dict(mode='work', work=work, subjects=subjects.of_work(home, work))
    if not args.subject:
        return dict(mode='list', areas=subjects.listing(home))
    found = subjects.report(home, args.subject, most=args.limit)
    if not found:
        raise Problem(f'No subject goes by “{args.subject}” (wol subjects lists them)')
    return dict(mode='subject', subject=found)


def show_books(r):
    if r['mode'] == 'section':
        return '\n'.join([f"{r['book_title']} ({r['author']}) › " + ' › '.join(r['path'] + [r['title']]), f"section {r['id']}",
                          '', r['text']])
    if r['mode'] == 'list':
        return '\n'.join(f"{b['id']}: {b['title']} ({b['author']}, {b['written']}), {b['words']:,} words, "
                         f"{b['refs']:,} Scripture references" for b in r['books'])
    if r['mode'] == 'search':
        if not r['results']:
            return f"Nothing in the books has “{r['query']}”."
        return '\n\n'.join(f"section {x['id']}: {x['book_title']} › " + ' › '.join(x['path'] + [x['title']]) + f"\n{x['start']}"
                            for x in r['results'])
    if not r['books']:
        return f"No classic book cites {r['reference']}."
    lines = [f"Classic books citing {r['reference']}:"]
    for b in r['books']:
        lines.append(f"\n{b['title']} ({b['author']})" + (f", {b['total']} sections" if b.get('total', 0) > len(b['sections']) else ''))
        lines += [f"  section {s['id']}: " + (f"{s['writer']}: " if s.get('writer') else '') + ' › '.join(s['path'] + [s['title']])
                  for s in b['sections']]
    return '\n'.join(lines)


def show_sermons(r):
    def when(s):
        bits = [f"preached {s['preached']}" if s.get('preached') else '',
                f"published {s['published']}" if s.get('published') and not s.get('preached') else '',
                s.get('place') or '']
        return ', '.join(b for b in bits if b)
    if r['mode'] == 'sermon':
        head = [f"{r['label']} {r['title']}".strip(), when(r), f"Text: {r['texts']}" if r['texts'] else '',
                r['quote'], f"Exposition printed with it: {'; '.join(r['expositions'])}" if r['expositions'] else '']
        return '\n'.join(h for h in head if h) + '\n\n' + r['text'] + '\n\n' + r['attribution']
    if r['mode'] == 'search':
        lines = [f"{r['total']} sermons" + (' by meaning' if r.get('meaning') else '') + (f" for “{r['query']}”" if r['query'] else '')]
        if r.get('meaning') and r.get('passages') and r['indexed'] < r['passages']:
            lines.append(f"  ({r['indexed']:,} of {r['passages']:,} passages indexed so far: python3 -m server.meaning --sermons)")
        for s in r['results']:
            lines.append(f"  {s['label'] or 'id ' + str(s['id'])} {s['title']} — {s['texts'] or 'no text'}"
                         f"{' (' + s['year'] + ')' if s.get('year') else ''}\n        {short(s.get('snippet') or '', 160)}")
        return '\n'.join(lines)
    lines = [f"{r['reference']}: {r['texts_total']} sermons of Spurgeon’s on it"]
    for s in r['texts']:
        lines.append(f"  {s['label'] or 'id ' + str(s['id'])} {s['title']} — on {s['on']}; {when(s)}")
        lines.append(f"        {short(s['quote'], 160)}")
    if r['expositions']:
        lines += ['', 'Expositions printed with his sermons:']
        lines += [f"  {e['on']}, with {e['label']} {e['title']}{' (' + e['year'] + ')' if e.get('year') else ''}"
                  for e in r['expositions']]
    if r['quoting_total']:
        lines += ['', f"Sermons citing it ({r['quoting_total']}):"]
        lines += [f"  {s['label']} {s['title']} — {s['on']}" for s in r['quoting']]
    return '\n'.join(lines + ['', r['attribution']])


def cmd_meaning(db, args, home):
    from server import meaning
    found = meaning.search(db, home, dict(q=args.query, limit=args.limit, verses='1' if args.verses else '0'))
    if not found['available']:
        raise Problem(found['reason'])
    return dict(query=args.query, model=found['model'], verses_indexed=found['verses_indexed'],
                notes=[dict(id=n['id'], reference=reference(n), score=n['score'], body=n['body']) for n in found['notes']],
                verses=[dict(reference=f"{v['book']} {v['chapter']}:{v['verse']}", score=v['score'], text=v['text'])
                        for v in found['verses']])


def show_meaning(r):
    lines = [f"By meaning: “{r['query']}” ({r['model']})", 'Notes:']
    lines += [f"  {n['score']:.2f} {n['reference']} ({n['id'][:8]}): {short(n['body'], 110)}" for n in r['notes']] or ['  none']
    if r['verses']:
        lines += ['Verses:'] + [f"  {v['score']:.2f} {v['reference']}: {short(v['text'], 110)}" for v in r['verses']]
    elif not r['verses_indexed']:
        lines.append('(Verses join once indexed: python3 -m server.meaning --verses)')
    return '\n'.join(lines)


def cmd_guide(db, args, home):
    from server import guide
    found = guide.guide(db, home, dict(q=args.theme))
    if not found.get('installed'):
        raise Problem('The open library is not loaded (README › Open library)')
    return found


def show_guide(r):
    lines = [f"Topic Guide: {r['query']}" + ('' if r['meaning'] else f"  (by names and words only: {r.get('reason')})")]
    if r['notes']:
        lines += ['', 'Your notes:'] + [f"  {n['book']} {n['chapter']}:{n['start']} ({n['id'][:8]}, {'about this' if n['why'] == 'meaning' else 'on a key passage'}): "
                                       f"{short(n['body'], 100)}" for n in r['notes']]
    lines += ['', 'Key passages:']
    for p in r['passages']:
        why = (['close in meaning'] if p['closeness'] else []) + [x['label'] for x in p['reasons']]
        lines += [f"  {p['label']}: {short(' '.join(v['text'] for v in p['verses']), 140)}", f"      ({'; '.join(why)})"]
    if r['topics']:
        lines += ['', 'Topics: ' + '; '.join(f"{t['name']} ({t['source']}, id {t['id']})" for t in r['topics'])]
    if r['articles']:
        lines += ['', 'Articles:'] + [f"  {a['title']} ({a['source']}, id {a['id']}): {short(a['snippet'], 100)}" for a in r['articles']]
    if r['confessions']:
        lines += ['', 'Confessions:'] + [f"  {c['document']} {c['label']}: {short((c['question'] + ' ' if c['question'] else '') + c['text'], 140)}"
                                         for c in r['confessions']]
    if r['fathers']:
        lines += ['', 'Church fathers:'] + [f"  {f['father']} on {f['passage']}: {short(f['text'], 140)}" for f in r['fathers']]
    return '\n'.join(lines)


def cmd_clippings(db, args, home):
    from server import clippings
    return clippings.listing(home, args.collection, args.include_removed, args.limit, args.offset)


def show_clippings(result, args):
    if 'markdown' in result:
        return result['markdown'] + ('\nMore cards: --offset ' + str(result['next_offset']) if result['next_offset'] is not None else '')
    return '\n'.join(f"{c['title']} ({c['cards']} clippings; id {c['id']})" + (' [Trash]' if c.get('deleted_at') else '') for c in result['collections']) or 'No clippings collections yet.'


def cmd_arcs(db, args, home):
    path = Path(home) / 'discourse_arcs.json'
    rows = json.loads(path.read_text()) if path.exists() else []
    arcs = []
    removed = []
    for r in rows:
        if not isinstance(r, dict) or not r.get('id'):
            continue
        try:
            props = json.loads(r.get('propositions_json') or '[]')
        except Exception:
            props = []
        try:
            raw_rels = json.loads(r.get('arcs_json') or '[]')
        except Exception:
            raw_rels = []
        include_removed = bool(getattr(args, 'include_removed', False))
        rels = [rel for rel in raw_rels if isinstance(rel, dict) and (include_removed or not rel.get('deletedAt'))]
        ref = f"{r.get('book', '')} {r.get('chapter', '')}:{r.get('start_verse', 1)}"
        if r.get('end_verse', 1) != r.get('start_verse', 1):
            ref += f"-{r.get('end_verse')}"
        entry = dict(
            id=r['id'],
            title=r.get('title', ''),
            reference=ref.strip(),
            propositions=props,
            relations=rels,
            deleted_at=r.get('deleted_at'),
        )
        if r.get('deleted_at'):
            removed.append(entry)
        else:
            arcs.append(entry)
    if not args.arc:
        return dict(
            arcs=[dict(id=a['id'], title=a['title'], reference=a['reference'], propositions=len(a['propositions']), relations=len(a['relations'])) for a in arcs],
            removed=[dict(id=a['id'], title=a['title']) for a in removed],
        )
    pool = arcs + (removed if args.include_removed else [])
    wanted = args.arc.casefold()
    match = [a for a in pool if a['id'].startswith(args.arc) or a['title'].casefold() == wanted] or \
        [a for a in pool if wanted in a['title'].casefold() or wanted in a['reference'].casefold()]
    if not match:
        raise Problem(f'No discourse arc “{args.arc}”')
    a = match[0]
    lines = [f"# {a['title']} ({a['reference']})", '']
    for p in a['propositions']:
        pad = '  ' * max(0, min(6, int(p.get('indent', 0))))
        lines.append(f"{pad}- **{p.get('label', '')}** {p.get('text', '')}")
    if a['relations']:
        by_id = {p.get('id'): p.get('label', f'#{i}') for i, p in enumerate(a['propositions']) if isinstance(p, dict) and p.get('id')}
        lines += ['', '## Logical Arcs']
        for rel in a['relations']:
            f_i, t_i = rel.get('fromIndex', 0), rel.get('toIndex', 0)
            a_lbl = by_id.get(rel.get('fromPropID')) or (a['propositions'][f_i].get('label', f'#{f_i}') if 0 <= f_i < len(a['propositions']) else f'#{f_i}')
            b_lbl = by_id.get(rel.get('toPropID')) or (a['propositions'][t_i].get('label', f'#{t_i}') if 0 <= t_i < len(a['propositions']) else f'#{t_i}')
            main_side = rel.get('mainSide', '')
            main_tag = f' [Main: {a_lbl}]' if main_side == 'first' else (f' [Main: {b_lbl}]' if main_side == 'second' else (' [Coordinate]' if main_side == 'equal' else ''))
            note = f" — {rel.get('note')}" if rel.get('note') else ''
            lines.append(f"- **{a_lbl} -> {b_lbl}**: {rel.get('kind', '')}{main_tag}{note}")
    return dict(arc=a, markdown='\n'.join(lines))


def show_arcs(r, a):
    if 'markdown' in r:
        return r['markdown']
    lines = [f"{x['title']} ({x['reference']}; {x['propositions']} clauses, {x['relations']} arcs; id {x['id'][:8]})" for x in r['arcs']] or ['No discourse arcs yet.']
    if r.get('removed'):
        lines += ['Removed: ' + '; '.join(x['title'] for x in r['removed'])]
    return '\n'.join(lines)


# w1-bookpage: a book's outline (server/book_outline.py).
def cmd_book_outline(db, args, home):
    from server import book_outline
    rows = book_outline.load(home)
    if not args.book:
        return dict(books=book_outline.listing(rows))
    wanted = args.book.strip()
    names = {r['book'] for r in rows}
    if db is not None:
        try:
            names |= {r[0] for r in db.execute("SELECT DISTINCT book FROM chapters WHERE resource='NASB95'").fetchall()}
        except Exception:
            pass
    book = next((n for n in sorted(names) if n.casefold() == wanted.casefold()), wanted)
    o = book_outline.outline(rows, book, book_outline.headings(home, db, book))
    o['layout_name'] = book_outline.layout_name(home, o['layout_id'])
    return dict(outline=o, markdown=book_outline.markdown(o, o['layout_name']))


def show_book_outline(r, a):
    if 'markdown' in r:
        return r['markdown']
    return '\n'.join(f"{b['book']} ({b['versions']} versions)" for b in r['books']) or 'No book outlines yet.'


def board_ink(home):
    """Each study board's zones and open area (the native app's lane study-board-zones), from the archive's
    board_writing: {board id: [leaf, ...]}, each leaf with its pages and the strokes still showing on it."""
    path = Path(home) / 'board_writing.json'
    section = json.loads(path.read_text()) if path.exists() else {}
    if not isinstance(section, dict):
        return {}
    changes = [c for c in section.get('piece_changes') or [] if isinstance(c, dict)]
    undone = {c.get('undoes') for c in changes if c.get('action') == 'restore'}
    erased = {}
    for c in changes:
        if c.get('action') == 'remove' and c.get('id') not in undone:
            erased.setdefault(c.get('place_id'), set()).update(c.get('element_ids') or [])
    pages, strokes = {}, {}
    for p in section.get('pieces') or []:
        if not isinstance(p, dict):
            continue
        place = p.get('place_id')
        if p.get('page_id'):
            pages.setdefault(place, set()).add(p['page_id'])
        gone = erased.get(place, set())
        strokes[place] = strokes.get(place, 0) + sum(1 for e in p.get('elements') or []
                                                     if isinstance(e, dict) and e.get('kind') == 'stroke' and e.get('id') not in gone)
    out = {}
    for leaf in section.get('leaves') or []:
        if not isinstance(leaf, dict) or not leaf.get('board_id'):
            continue
        out.setdefault(leaf['board_id'], []).append(dict(
            id=leaf.get('id'), kind=leaf.get('kind'), title=leaf.get('title', ''), chapters=leaf.get('chapters') or [],
            removed=bool(leaf.get('removed_at')), pages=len(pages.get(leaf.get('id'), ())), strokes=strokes.get(leaf.get('id'), 0)))
    return out


def chapters_label(chapters):
    """[5, 6, 7, 9] as "5–7, 9" (StudyBoards.chaptersLabel in the native app)."""
    runs = []
    for c in sorted(chapters):
        if runs and c == runs[-1][1] + 1:
            runs[-1][1] = c
        else:
            runs.append([c, c])
    return ', '.join(str(a) if a == b else f'{a}–{b}' for a, b in runs)


def cmd_boards(db, args, home):
    path = Path(home) / 'study_boards.json'
    rows = json.loads(path.read_text()) if path.exists() else []
    ink = board_ink(home)
    boards = []
    removed = []
    for r in rows:
        if not isinstance(r, dict) or not r.get('id'):
            continue
        try:
            raw_cards = json.loads(r.get('cards_json') or '[]')
        except Exception:
            raw_cards = []
        try:
            raw_arrows = json.loads(r.get('arrows_json') or '[]')
        except Exception:
            raw_arrows = []
        try:
            places = {z.get('id'): z for z in json.loads(r.get('zones_json') or '[]') if isinstance(z, dict)}
        except Exception:
            places = {}
        include_removed = bool(getattr(args, 'include_removed', False))
        cards = [c for c in raw_cards if isinstance(c, dict) and (include_removed or not c.get('deletedAt'))]
        leaves = ink.get(r['id'], [])
        zones = [dict(z, place={k: places[z['id']].get(k) for k in ('x', 'y', 'width', 'height')} if z['id'] in places else None)
                 for z in leaves if z['kind'] == 'zone' and z['id'] in places and (include_removed or not z['removed'])]
        open_area = next((dict(z, title=('Board notes' if not r.get('book') else r['book'] + ' · Book notes')) for z in leaves if z['kind'] == 'board'), None)
        live_ids = {c.get('id') for c in cards} | {z['id'] for z in zones if not z['removed']}
        arrows = [a for a in raw_arrows if isinstance(a, dict)
                  and (include_removed or (not a.get('deletedAt') and a.get('fromCardID') in live_ids and a.get('toCardID') in live_ids))]
        entry = dict(
            id=r['id'],
            title=r.get('title', ''),
            summary=r.get('summary', ''),
            book=r.get('book', ''),
            cards=cards,
            zones=zones,
            open_area=open_area,
            arrows=arrows,
            created_at=r.get('created_at'),
            updated_at=r.get('updated_at'),
            deleted_at=r.get('deleted_at'),
        )
        if r.get('deleted_at'):
            removed.append(entry)
        else:
            boards.append(entry)
    if not args.board:
        return dict(boards=[dict(id=b['id'], title=b['title'], summary=b['summary'], book=b['book'], cards=len(b['cards']), zones=len(b['zones']),
                                 arrows=len(b['arrows'])) for b in boards],
                    removed=[dict(id=b['id'], title=b['title']) for b in removed])
    pool = boards + (removed if args.include_removed else [])
    wanted = args.board.casefold()
    match = [b for b in pool if b['id'].startswith(args.board) or b['title'].casefold() == wanted] or \
        [b for b in pool if wanted in b['title'].casefold()]
    if not match:
        raise Problem(f'No study board “{args.board}”')
    b = match[0]
    lines = [f"# {b['title']}"]
    if b['book'] and b['book'] != b['title']:
        lines.append(f"*{b['book']}*")
    if b['summary']:
        lines.append(b['summary'])
    if b['zones']:
        lines.append('')
        lines.append('## Zones')
        for z in b['zones']:
            place = z.get('place') or {}
            size = f", {place.get('width'):g} by {place.get('height'):g} at {place.get('x'):g}, {place.get('y'):g}" if place.get('width') else ''
            gone = ' (removed)' if z['removed'] else ''
            lines.append(f"- **{z['title']}** ({b['book']} {chapters_label(z['chapters'])}){gone}: {z['strokes']} strokes on {z['pages']} pages{size}")
    if b['open_area'] and b['open_area']['strokes']:
        lines.append('')
        lines.append(f"## {b['open_area']['title']}")
        lines.append(f"{b['open_area']['strokes']} strokes on {b['open_area']['pages']} pages")
    if b['cards']:
        lines.append('')
        lines.append('## Cards')
        for c in b['cards']:
            lines.append(f"- **{c.get('title') or 'Untitled'}** ({c.get('kind', 'text')}): {short(c.get('body', ''), 160)}")
    if b['arrows']:
        by_id = {c.get('id'): c.get('title') or short(c.get('body', ''), 40) or c.get('id') for c in b['cards']} | {z['id']: z['title'] for z in b['zones']}
        lines.append('')
        lines.append('## Connections')
        for a in b['arrows']:
            lbl = f" — {a.get('label')}" if a.get('label') else ''
            lines.append(f"- {by_id.get(a.get('fromCardID'), a.get('fromCardID'))} -> {by_id.get(a.get('toCardID'), a.get('toCardID'))}{lbl}")
    return dict(board=b, markdown='\n'.join(lines))


def show_boards(r, a):
    if 'markdown' in r:
        return r['markdown']
    lines = [f"{b['title']}{' · ' + b['book'] if b.get('book') and b['book'] != b['title'] else ''} ({b['cards']} cards, "
             f"{str(b['zones']) + ' zones, ' if b.get('zones') else ''}{b['arrows']} links; id {b['id'][:8]})" for b in r['boards']] or ['No study boards yet.']
    if r.get('removed'):
        lines += ['Removed: ' + '; '.join(b['title'] for b in r['removed'])]
    return '\n'.join(lines)


# w1-writing: manuscripts and sermon preparations (server/writing.py).
def cmd_manuscripts(db, args, home):
    from server import writing
    return writing.manuscripts(home, args.manuscript, args.include_removed)


def cmd_preps(db, args, home):
    from server import writing
    return writing.preps(home, args.prep, args.include_removed)


def show_manuscripts(result, args):
    from server import writing
    return writing.show_manuscripts(result)


def show_preps(result, args):
    from server import writing
    return writing.show_preps(result)


def cmd_studies(db, args, home):
    from server import studies
    found = studies.listing(db)
    if not args.study:
        return found
    pool = found['studies'] + found['removed']
    wanted = args.study.casefold()
    match = [s for s in pool if s['id'].startswith(args.study) or s['title'].casefold() == wanted] or \
        [s for s in pool if wanted in s['title'].casefold()]
    if not match:
        raise Problem(f'No topic study “{args.study}”')
    study = studies.resolve(db, home, {'id': match[0]['id']})
    study.update(studies.read_outline(home, study['id']))  # w1-doctrine: the native app's summary and headings
    return dict(study=study, markdown=studies.markdown(study, getattr(args, 'order', None) or 'study'))


def show_studies(r, a):
    if 'markdown' in r:
        return r['markdown']
    lines = [f"{s['title']} ({s['items']} items; on “{s['query']}”; id {s['id'][:8]})" for s in r['studies']] or ['No topic studies yet.']
    if r['removed']:
        lines += ['Removed: ' + '; '.join(s['title'] for s in r['removed'])]
    return '\n'.join(lines)


def cmd_senses(db, args, home):
    library = library_ready(home)
    return library.senses(home, dict(strong=args.strong))


def show_senses(r):
    lines = [f"{r['strong']}: {len(r['senses'])} meanings"]
    for s in r['senses']:
        lines += ['', f"{s['code'] + ' ' if s['code'] else ''}{'; '.join(s['glosses'])} — " + ' › '.join(d['label'] for d in s['domains'])
                  + (' (machine-drafted)' if s['machine'] else ''), s['definition']]
        if s['comments']:
            lines.append(s['comments'])
        lines.append(f"{s['count']} verses: " + ', '.join(f"{x['book']} {x['chapter']}:{x['verse']}" for x in s['refs'][:20])
                     + (' …' if s['count'] > 20 else ''))
    return '\n'.join(lines + ['', r['attribution']])


def cmd_lexicon(db, args, home):
    """Every lexicon on a word, by Strong's number (H1254A, G25) or headword (בָּרָא, ἀγαπάω)."""
    from server import language
    library = library_ready(home)
    lib = library.connect(home)
    try:
        loaded = language.has_tables(lib)
        found = language.lexicon(lib, home, args.word, citations=args.citations)
    finally:
        lib.close()
    if args.source:
        found['entries'] = [e for e in found['entries'] if e['source'] == args.source]
    if not found['brief'] and not found['lexicons'] and not found['entries']:
        raise Problem(f'No lexicon has “{args.word}” (give a Strong\'s number, H1254A or G25, or a headword)'
                      + ('' if loaded else '; BDB and LSJ are not loaded (python3 -m server.opendata FOLDER, then server.library)'))
    return found


def show_lexicon(r):
    lines = []
    b = r['brief']
    if b:
        lines += [f"{b['strong']} {b['lemma']} ({b['translit']}): {b['gloss']} — {b['work']}", b['definition'][:1200], '']
    for x in r['lexicons']:
        lines += [f"{x['work']}: {x['headword']}", x['text'][:1500], '']
    for e in r['entries']:
        ids = list(dict.fromkeys([e['key']] + e['strongs'][:8]))
        lines += [f"{e['work']}: {e['title']} ({', '.join(ids)}; cites {e['cites']})", e['text']]
        if e.get('abbreviations'):
            lines.append('Abbreviations: ' + '; '.join(f'{a} {m}' for a, m in e['abbreviations']))
        lines += [e['attribution'], '']
    return '\n'.join(lines).rstrip()


def cmd_grammar(db, args, home):
    """Grammar articles: by key, by a parsing (HVqp3ms, V-AAP-NPM) or by words ("Qal perfect"), or
    a grammar's contents."""
    from server import language
    library = library_ready(home)
    lib = library.connect(home)
    try:
        if not language.has_tables(lib):
            raise Problem('The grammars are not loaded (python3 -m server.opendata FOLDER, then server.library)')
        sources = language.source_rows(lib, 'grammar')
        if args.contents or not args.term:
            grammar = args.grammar or 'uhg'
            return dict(grammar=grammar, work=sources.get(grammar, {}).get('name', grammar),
                        contents=language.grammar_contents(lib, grammar))
        rows = language.grammar_entries(lib, args.term, args.grammar)
        terms = [dict(grammar=g, key=k, term=t) for g, k, t in language.grammar_terms(args.term)] if ' ' not in args.term.strip() else []
        articles = [language.entry_dict(lib, r, sources=sources) for r in rows[:args.limit]]
    finally:
        lib.close()
    if not articles:
        raise Problem(f'No grammar article on “{args.term}” (try a term like "Qal", "perfect", "aorist participle", a key '
                      'like verb_perfect, or a parsing like HVqp3ms or V-AAP-NPM)')
    if args.brief:
        for a in articles:
            a['text'] = a['text'][:600] + ('…' if len(a['text']) > 600 else '')
    return dict(term=args.term, terms=terms, articles=articles, more=max(0, len(rows) - args.limit))


def show_grammar(r):
    if 'contents' in r:
        return '\n'.join([r['work']] + [('  ' if c['parent'] else '') + f"{c['title']} ({c['key']})"
                                       + (' [under construction]' if c['unfinished'] else '') for c in r['contents']])
    lines = []
    if r['terms']:
        lines += ['Parsing: ' + ', '.join(f"{t['term']} ({t['grammar']} {t['key']})" for t in r['terms']), '']
    for a in r['articles']:
        lines += [f"{a['title']} — {a['work']} ({a['key']}{', under construction' if a['unfinished'] else ''})", a['text'],
                  a['attribution'], '']
    if r['more']:
        lines.append(f"{r['more']} more (--limit)")
    return '\n'.join(lines).rstrip()


# ---- reading ----

def cmd_status(db, args, home):
    from server import booknotes, journal, sermon_record
    s = study_payload(db)
    on_books, marked_books = booknotes.items(db, home)
    pending = sum(d['status'] == 'pending' for d in s['drafts'])
    # Pages whose place is a sermon he heard, or a journal day (server/journal.py: never counted as a sermon).
    session_pages = [n for n in on_books if n['resource'].startswith(booknotes.SESSION)]
    pages = [n for n in session_pages if not journal.is_journal(n['resource'][len(booknotes.SESSION):])]
    return dict(data_home=str(home), schema=db.execute('PRAGMA user_version').fetchone()[0],
                notes=sum(not n['deleted_at'] for n in s['notes']), trash=sum(bool(n['deleted_at']) for n in s['notes']),
                notes_on_books=sum(not n['deleted_at'] for n in on_books) - sum(not n['deleted_at'] for n in session_pages),
                highlights_on_books=len(marked_books),
                sermons=len(sermon_record.listing(home)), sermon_pages=sum(not n['deleted_at'] for n in pages),
                journal_days=len(journal.days(home)),
                reading=booknotes.places(home),
                highlights=len(s['highlights']), notebooks=sum(not n['deleted_at'] for n in s['notebooks']),
                tags=sum(not t['deleted_at'] for t in s['tags']), bookmarks=len(s['bookmarks']), pending_drafts=pending,
                archive=str(home / 'Archive'), app='mac' if getattr(args, 'inbox', None) else 'web')


def show_status(r):
    first = ("The Mac app's study (read from its Native/Archive/study.json; --web for the browser app's)"
             if r.get('app') == 'mac' else f"The web app's study at {r['data_home']} (schema {r['schema']})")
    return '\n'.join([first,
                      f"{r['notes']} notes ({r['trash']} in Trash), {r['highlights']} highlights, {r['notebooks']} notebooks, "
                      f"{r['tags']} tags, {r['bookmarks']} bookmarks, {r['pending_drafts']} drafts waiting for review"]
                     + ([f"On books: {r['notes_on_books']} notes, {r['highlights_on_books']} highlights"]
                        if r.get('notes_on_books') or r.get('highlights_on_books') else [])
                     + ([f"Sermons heard: {r['sermons']} ({r['sermon_pages']} pages written in them)"] if r.get('sermons') else [])
                     + ([f"Journal: {r['journal_days']} day{'s' if r['journal_days'] != 1 else ''} written (wol journal)"] if r.get('journal_days') else [])
                     + (['Reading: ' + '; '.join(f"{p['book']} ({p['page']}, ¶{p['paragraph']})"
                                                 for p in [p for p in r['reading'] if not p.get('finished')][:6])]
                        if any(not p.get('finished') for p in r.get('reading') or []) else [])
                     + ([f"Finished: {sum(bool(p.get('finished')) for p in r['reading'])} (wol library --status finished)"]
                        if any(p.get('finished') for p in r.get('reading') or []) else [])
                     + ([] if r.get('app') == 'mac' else [f"Readable archive: {r['archive']}"]))


def cmd_read(db, args, home):
    ref = passage(db, args.passage)
    last_chapter = ref.get('endChapter', ref['chapter'])
    chapters = []
    for number in range(ref['chapter'], last_chapter + 1):
        data = chapter_data(db, RESOURCE, ref['book'], number)
        # The first chapter starts at the given verse; the last stops at the end verse (or, for a
        # single verse in one chapter, at that verse). None means "to the end of the chapter".
        first = ref.get('verse', 1) if number == ref['chapter'] else 1
        if number != last_chapter:
            final = None
        elif 'endChapter' in ref:
            final = ref.get('endVerse')
        else:
            final = ref.get('endVerse', ref.get('verse'))
        verses = [v for v in data['verses'] if v['verse'] >= first and (final is None or v['verse'] <= final)]
        if not verses:
            raise Problem(f"{ref['book']} {number} has verses 1–{data['verses'][-1]['verse']}")
        chapters.append(dict(book=ref['book'], chapter=number, source_hash=data['hash'],
                             verses=[dict(verse=v['verse'], text=None if v['missing'] else v['text'], missing=bool(v['missing']))
                                     for v in verses]))
    return dict(reference=format_passage(ref), resource=RESOURCE, chapters=chapters)


def show_read(r):
    lines = [f"{r['reference']} ({r['resource']})"]
    for c in r['chapters']:
        if len(r['chapters']) > 1:
            lines.append(f"[{c['book']} {c['chapter']}]")
        for v in c['verses']:
            lines.append(f"{v['verse']} " + ('[missing from the imported source; no text]' if v['missing'] else v['text']))
    return '\n'.join(lines)


def cmd_bible(db, args, home):
    found = bible_search(db, args.query, args.offset)
    out = dict(query=args.query, total=found['total'], offset=args.offset,
               results=[dict(reference=f"{r['book']} {r['chapter']}:{r['verse']}", text=r['text']) for r in found['results']])
    if found.get('problem'):
        out['problem'] = found['problem']
    return out


def show_bible(r):
    lines = [f"{r['total']} {'verse' if r['total'] == 1 else 'verses'} for {r['query']}" + (f" (from {r['offset'] + 1})" if r['offset'] else '')]
    if r.get('problem'):
        lines.append(r['problem'])
    lines += [f"{x['reference']}  {x['text']}" for x in r['results']]
    if r['total'] > r['offset'] + len(r['results']):
        lines.append(f"… more with --offset {r['offset'] + len(r['results'])}")
    return '\n'.join(lines)


def resolve_book(db, text):
    """--book takes a book (any abbreviation), OT/NT, or a group such as "Pauline Epistles"."""
    t = text.strip()
    if t.lower() in ('ot', 'old testament', 'nt', 'new testament'):
        return t.lower()[0] + 't'
    for group in BOOK_GROUPS:
        if t.casefold() in (group.casefold(), 'group:' + group.casefold()):
            return 'group:' + group
    book = find_book(t, book_list(db))
    if not book:
        raise Problem(f"“{text}” is not a book, testament (OT/NT) or group ({', '.join(BOOK_GROUPS)})")
    return book[0]


def saved_filter(payload, name):
    match = [f for f in payload['saved_filters'] if f['name'].casefold() == name.casefold()]
    if not match:
        known = ', '.join(f['name'] for f in payload['saved_filters']) or 'none yet'
        raise Problem(f'No saved filter named “{name}” (known: {known})')
    return match[0]


def search_definition(db, s, args):
    """A saved filter (if named), narrowed or changed by the options given explicitly."""
    definition = dict(saved_filter(s, args.saved)['definition']) if args.saved else {'sort': 'canon'}
    if args.query:
        definition['query'] = args.query
    if args.notebook:
        definition['notebook'] = 'unfiled' if args.notebook.lower() == 'unfiled' else named(s['notebooks'], args.notebook, 'notebook')
    if args.tag:
        definition['tag'] = named(s['tags'], args.tag, 'tag')
    if args.kind:
        definition['view'] = {'note': 'Notes', 'highlight': 'Highlights'}[args.kind]
    if getattr(args, 'content', None):
        definition['content'] = args.content
    if getattr(args, 'unplaced', False):
        definition['book'] = 'unplaced'
    elif args.book:
        definition['book'] = resolve_book(db, args.book)
    if args.since or args.until or args.within:
        definition['dates'] = {'field': args.dates, 'preset': args.within or '', 'from': args.since, 'to': args.until}
    if args.order:
        definition['sort'] = args.order
    return check_definition(db, definition)


def cmd_search(db, args, home):
    s = with_books(db, home)
    definition = search_definition(db, s, args)
    found = select(db, s, definition)
    return dict(total=len(found), definition=definition, results=[
        dict(kind=f['kind'], id=f['id'], reference=reference(f), title=f.get('title') or '', quote=f['quote'], body=f.get('body'),
             notebook=f['notebook'], tags=f['tags'], color=f.get('color'), style=f.get('style'),
             meaning=f.get('meaning'), meaning_name=f.get('meaning_name'),
             created=f['created_at'], changed=f['changed'], note_attachments=f.get('note_attachments', [])) for f in found[:args.limit]])


def cmd_note_attachments(db, args, home):
    from server import note_attachments
    return note_attachments.read(with_books(db, home), home, note=args.note,
                                 passage=passage(db, args.passage) if args.passage else None, removed=args.removed)


def show_note_attachments(result):
    return '\n'.join(f"{row['id']} · note {row['note_id']} · " +
                     (row.get('place_label') or f"{row['book']} {row['chapter']}:{row['start']}") +
                     f" · from {row['origin']}" for row in result['attachments']) or 'No note attachments match.'


def cmd_meanings(db, args, home):
    from server import highlight_meanings
    return highlight_meanings.listing(home, removed=getattr(args, 'removed', False))


def show_meanings(result):
    return '\n'.join(f"{m['name']} · {m['color']} · {m['style']} · {m['meaning_id']}" +
                     (' (removed)' if m.get('removed') else '') for m in result['meanings']) or 'No meanings yet.'


def cmd_filters(db, args, home):
    s = with_books(db, home)
    return dict(filters=[dict(id=f['id'], name=f['name'], definition=f['definition'],
                              count=len(select(db, s, f['definition']))) for f in s['saved_filters']])


def show_filters(r):
    return '\n'.join(f"{f['name']}  ({f['count']})  {json.dumps(f['definition'], ensure_ascii=False)}"
                     for f in r['filters']) or 'No saved filters yet.'


def show_search(r):
    if not r['results']:
        return 'Nothing matches.'
    lines = [f"{r['total']} found" + (f" (showing {len(r['results'])})" if r['total'] > len(r['results']) else '')]
    for f in r['results']:
        filing = ' '.join(([f"[{f['notebook']}]"] if f['notebook'] else []) + [f'#{t}' for t in f['tags']])
        lines.append(f"{f['reference']}  {f['kind']} {f['id']}  {local_time(f['changed'])}" + (f'  {filing}' if filing else ''))
        if f.get('meaning'):
            lines.append(f"  {f.get('meaning_name') or f['meaning']} ({f['meaning']})")
        for attachment in f.get('note_attachments', []):
            label = attachment.get('place_label') or f"{attachment['book']} {attachment['chapter']}:{attachment['start']}"
            lines.append(f"  Attached to {label} ({attachment['id']})")
        if f.get('title'):  # a note's own name (the Mac app's title)
            lines.append(f"  {f['title']}")
        if f['quote']:  # a sermon's own page has no words it is on
            lines.append(f"  “{short(f['quote'], 100)}”")
        if f['body']:
            lines.append('  ' + short(f['body']))
    return '\n'.join(lines)


def cmd_note(db, args, home):
    try:
        ident = resolve(db, 'notes', args.id, 'note')
    except Problem:
        book_note = book_note_result(db, args, home)
        if book_note is None:
            raise
        return book_note
    s = study_payload(db)
    note = next(n for n in s['notes'] if n['id'] == ident)
    notebooks = {n['id']: n['name'] for n in s['notebooks'] if not n['deleted_at']}
    tags = {t['id']: t['name'] for t in s['tags'] if not t['deleted_at']}
    history = rows(db, '''SELECT r.id,r.parent,r.body,r.created_at,r.draft_id,d.author,d.model,d.edited
        FROM revisions r LEFT JOIN drafts d ON d.id=r.draft_id WHERE r.note_id=? ORDER BY r.created_at DESC''', (ident,))
    current = history[0]
    drafted = f"{current['author']} ({current['model']})" + (', edited' if current['edited'] else '') if current['draft_id'] else None
    from server import booknotes
    result = dict(id=ident, reference=reference(note), title=booknotes.titles(home).get(ident, ''), resource=note['resource'], quote=note['quote'],
                  context_before=note['context_before'], context_after=note['context_after'],
                  notebook=notebooks.get(note['notebook_id']), tags=[tags[t] for t in note['tag_ids'] if t in tags],
                  in_trash=bool(note['deleted_at']), revision=note['revision'], body=note['body'],
                  created_at=note['created_at'], modified_at=note['modified_at'], drafted_by=drafted,
                  archive_file=str(home / 'Archive/Notes' / f'{ident}.md'))
    # Handwriting stays a picture: say what is there and where its file is, with any words pasted onto
    # the page (a verse copied with its reference), which the note's links count as its words.
    from server import note_attachments
    result['note_attachments'] = [row for row in note_attachments.resolved(note_attachments.load(home)) if row.get('note_id') == note['id']]
    result['drawings'] = drawing_rows(db, note['body'], home)
    result['map'] = note_map(result['drawings'], note['book'] if note['resource'] == RESOURCE else None)
    if args.history:
        result['history'] = history
    result['markdown'] = note_markdown(note, note['body'], result['notebook'], sorted(result['tags'], key=str.casefold), drafted)
    return result


def drawing_rows(db, body, home):
    """A note's drawings: strokes, the words pasted onto the page, the words read in its handwriting
    (the Mac app's recognition, or the author's own words for it) and the picture's file."""
    from server import booknotes
    written = booknotes.handwriting(home)
    rows_ = []
    for d in references(body):
        drawing = load_drawing(db, d)
        text, corrected = written.get(d, ('', False))
        rows_.append(dict(id=d, strokes=len(drawing['strokes']), words=drawing_words(drawing), handwriting=text,
                          handwriting_from='his words' if corrected else 'recognized' if text else None,
                          verse_cards=verse_cards(drawing),
                          file=str(home / 'Archive/Drawings' / f'{d}.svg')))
    return rows_


def note_map(drawings, own_book=None):
    """Whether a note's handwritten pages make a map (verses quoted from 3+ books, the note's own
    verse's book counting; VerseMaps in the native app) and which books."""
    books = map_books([c for d in drawings for c in d.get('verse_cards', [])], own_book)
    return dict(is_map=len(books) >= MAP_BOOKS, books=books)


def book_note_result(db, args, home):
    """A note on a book (server/booknotes.py) by ID or a 6+ character prefix, as cmd_note gives a Bible note's."""
    from server import booknotes
    notes, _ = booknotes.items(db, home)
    found = [n for n in notes if n['id'] == args.id] or ([n for n in notes if n['id'].startswith(args.id)] if len(args.id) >= 6 else [])
    if len(found) != 1:
        return None
    note = found[0]
    notebooks = {n['id']: n['name'] for n in rows(db, 'SELECT id, name FROM notebooks WHERE deleted_at IS NULL')}
    tags = {t['id']: t['name'] for t in rows(db, 'SELECT id, name FROM tags WHERE deleted_at IS NULL')}
    result = dict(id=note['id'], reference=note['place'], title=note.get('title') or '', resource=note['resource'], quote=note['quote'],
                  context_before=note['context_before'], context_after=note['context_after'],
                  notebook=notebooks.get(note['notebook_id']), tags=[tags[t] for t in note['tag_ids'] if t in tags],
                  in_trash=bool(note['deleted_at']), revision=note['revision'], body=note['body'],
                  created_at=note['created_at'], modified_at=note['modified_at'], drafted_by=None,
                  on_a_book=not note['resource'].startswith(booknotes.SESSION),
                  page=dict(book=note['book'], number=note['chapter'], paragraphs=[note['start'], note['end']]))
    if note['resource'].startswith(booknotes.SESSION):  # a page of a sermon he heard (server/sermon_record.py)
        from server import journal
        owner = note['resource'][len(booknotes.SESSION):]
        if journal.is_journal(owner):  # or of a journal day (server/journal.py): never named a sermon
            result['journal'] = journal.journal_day(owner) or owner
        else:
            result['sermon'] = owner
        result.pop('page')
    from server import note_attachments
    result['note_attachments'] = [row for row in note_attachments.resolved(note_attachments.load(home)) if row.get('note_id') == note['id']]
    result['drawings'] = drawing_rows(db, note['body'], home)
    result['map'] = note_map(result['drawings'])
    if args.history:
        result['history'] = [dict(r, author=None, model=None, edited=None) for r in booknotes.revisions_of(home, note['id'])]
    markdown = note_markdown(note, note['body'], result['notebook'], sorted(result['tags'], key=str.casefold), None)
    result['markdown'] = re.sub(r'^# .*$', '# ' + note['place'].replace('\\', '\\\\'), markdown, count=1, flags=re.M)
    return result


def show_note(r, args):
    if args.markdown:
        return r['markdown'].rstrip('\n')
    lines = ([f"“{r['title']}”"] if r.get('title') else []) + [
             f"{r['reference']} ({r['resource']})  note {r['id']}" + ('  [in Trash]' if r['in_trash'] else ''),
             f"Words: …{r['context_before'][-20:]}[{r['quote']}]{r['context_after'][:20]}…".replace('\n', ' / ')]
    if r['notebook'] or r['tags']:
        lines.append('Filed: ' + ' '.join(([f"[{r['notebook']}]"] if r['notebook'] else []) + [f'#{t}' for t in r['tags']]))
    lines.append(f"Revision {r['revision']} ({local_time(r['modified_at'])})" + (f", drafted by {r['drafted_by']}" if r['drafted_by'] else ''))
    lines += ['', r['body']]
    for d in r['drawings']:
        lines.append(f"[handwritten drawing {d['id']}: {d['strokes']} strokes, picture at {d['file']}]")
        if d.get('words'):
            lines.append('Pasted onto the page: ' + d['words'].replace('\n', ' / '))
        if d.get('handwriting'):
            lines.append(f"Handwriting ({d['handwriting_from']}): " + d['handwriting'].replace('\n', ' / '))
        if d.get('verse_cards'):
            lines.append('Verses pasted: ' + ', '.join(c['reference'] + (' (card, folded)' if c['folded'] else ' (card)' if c['card'] else '')
                                                       for c in d['verse_cards']))
    if r.get('map', {}).get('is_map'):
        lines.append('A map: verses from ' + ', '.join(r['map']['books']))
    for h in r.get('history', []):
        lines += ['', f"--- {local_time(h['created_at'])}  {h['id']}" + (f"  (from a draft by {h['author']}, {h['model']}{', edited' if h['edited'] else ''})" if h['draft_id'] else ''), h['body']]
    return '\n'.join(lines)


def cmd_containers(table):
    def run(db, args, home):
        column = 'notebook_id' if table == 'notebooks' else 'tag_id'
        items = rows(db, f'''SELECT c.id,c.name,(SELECT COUNT(*) FROM item_{table} a WHERE a.{column}=c.id AND (
                (a.item_type='note' AND a.item_id IN (SELECT id FROM notes WHERE deleted_at IS NULL)) OR
                (a.item_type='highlight' AND a.item_id IN (SELECT id FROM marks)))) AS items
            FROM {table} c WHERE c.deleted_at IS NULL ORDER BY c.name COLLATE NOCASE''')
        return dict(items=items)
    return run


def show_containers(r, prefix=''):
    return '\n'.join(f"{prefix}{i['name']}  ({i['items']})  {i['id']}" for i in r['items']) or 'None yet.'


def cmd_export(db, args, home):
    s = study_payload(db)
    request = dict(full_verses=args.full_verses, include_marks=not args.no_highlights, title=args.title)
    if args.notebook:
        request['notebook_id'] = named(s['notebooks'], args.notebook, 'notebook')
    elif args.tag:
        request['tag_id'] = named(s['tags'], args.tag, 'tag')
    elif args.passage:
        ref = passage(db, args.passage)
        request['items'] = [dict(type='note', id=n['id']) for n in s['notes'] if not n['deleted_at'] and passage_contains(ref, n)] + \
                           [dict(type='highlight', id=h['id']) for h in s['highlights'] if passage_contains(ref, h)]
        request['title'] = args.title or format_passage(ref)
    doc = study_document(db, request)
    if args.output:
        Path(args.output).write_text(doc['markdown'])
    return dict(title=doc['title'], counts=doc['counts'], output=args.output, markdown=doc['markdown'])


def cmd_drawing(db, args, home):
    ident = resolve(db, 'drawings', args.id, 'drawing')
    svg = render_svg(load_drawing(db, ident), args.theme)
    if args.output:
        Path(args.output).write_text(svg)
    return dict(id=ident, output=args.output, svg=svg)


def show_export(r):
    if r['output']:
        return f"Wrote “{r['title']}” ({r['counts']['notes']} notes, {r['counts']['highlights']} highlights) to {r['output']}"
    return r['markdown'].rstrip('\n')


def cmd_drafts(db, args, home):
    drafts = [d for d in draft_rows(db) if args.status == 'all' or d['status'] == args.status]
    return dict(drafts=[dict(id=d['id'], kind=d['kind'], status=d['status'], edited=d['edited'],
                             reference=reference(d) if d['kind'] == 'new-note' else
                             f"{d['note_book']} {d['note_chapter']}:{d['note_start']}" + (f"–{d['note_end']}" if d['note_end'] != d['note_start'] else ''),
                             quote=d['quote'] if d['kind'] == 'new-note' else d['note_quote'], note_id=d['note_id'] or d['result_note_id'],
                             body=d['body'], author=d['author'], model=d['model'], request=d['request'], sources=d['sources'],
                             created_at=d['created_at'], decided_at=d['decided_at']) for d in drafts])


def show_drafts(r):
    if not r['drafts']:
        return 'No drafts.'
    lines = []
    for d in r['drafts']:
        state = d['status'] + (' (edited before accepting)' if d['status'] == 'accepted' and d['edited'] else '')
        lines.append(f"{local_time(d['created_at'])}  {d['kind']}  {state}  {d['reference']}  draft {d['id']}")
        lines.append(f"  “{short(d['quote'] or '', 90)}”  by {d['author']} ({d['model']})")
        lines.append('  ' + short(d['body']))
    return '\n'.join(lines)


# ---- changing the Mac app's study (docs/claude-ops.md) ----

def cmd_bookmarks(db, args, home):
    marks = rows(db, 'SELECT * FROM bookmarks ORDER BY created_at,id')
    return dict(bookmarks=[dict(id=b['id'], reference=reference(dict(book=b['book'], chapter=b['chapter'], start=b['start'], end=b['end']))
                                if b['start'] else f"{b['book']} {b['chapter']}", label=b['label'], created_at=b['created_at'])
                           for b in marks])


def show_bookmarks(r):
    if not r['bookmarks']:
        return 'No bookmarks.'
    return '\n'.join(f"{b['reference']}" + (f" — {b['label']}" if b['label'] else '') + f"  ({b['id'][:8]})" for b in r['bookmarks'])


def cmd_ops(db, args, home):
    if not getattr(args, 'inbox', None):
        raise Problem("Changes go to the Mac app's study; drop --web (the browser app is frozen)")
    from server import ops
    if args.ops_json is not None:
        text = args.ops_json
    elif args.file in (None, '-'):
        text = sys.stdin.read()
    else:
        text = Path(args.file).read_text()
    try:
        given = json.loads(text)
    except ValueError as error:
        raise Problem(f'The ops are not JSON: {error}') from error
    dry = args.dry_run or (isinstance(given, dict) and bool(given.get('dryRun')))
    return ops.apply(given, args.model, args.request, args.author, args.cite or [], dry, timeout=args.timeout,
                     open_app=not args.no_open)


def show_ops(r):
    if r.get('status') in ('sent', 'waiting'):
        return f"{r['status'].capitalize()}: {r['note']} ({r['id']})"
    lines = [f"{r['status'].capitalize()} ({r['id']}): {r.get('changed', 0)} change(s)"]
    for o in r.get('results', []):
        made = ', '.join(f'{k} {v}' for k, v in (o.get('made') or {}).items())
        lines.append(f"  {o['index']:>3}. {o['status']:<7} {o['op']}: {o['detail']}" + (f'  [{made}]' if made else ''))
    for p in r.get('problems', []):
        lines.append(f'  PROBLEM {p}')
    archive = r.get('archive')
    if archive:
        lines.append("Readable archive: " + archive.get('state', 'unknown') + " · exported " + str(archive.get('exported_at') or 'unverified'))
        if archive.get('state') != 'ready':
            lines.append('Saved changes stay saved. Retry the readable export with the retryPrayerArchive op.')
    return '\n'.join(lines)


# ---- proposing (drafts only) ----

def provenance(args):
    return dict(author=args.author, model=args.model, request=args.request, sources=args.cite or [])


def after_write(db, home, result, args):
    """The web app's readable archive gets the new draft; for the Mac app it goes to its inbox."""
    if getattr(args, 'inbox', None):
        result['waits_in'] = 'mac'
        if not result.get('existing'):
            from server.native import send
            send(db, result['id'], args.inbox)
        return result
    try:
        write_archive(db, home / 'Archive')
    except OSError:
        result['warning'] = 'Draft saved, but the readable archive could not be updated.'
    return result


def cmd_propose_note(db, args, home):
    s = study_payload(db)
    if args.highlight:
        mark = db.execute('SELECT * FROM marks WHERE id=?', (resolve(db, 'marks', args.highlight, 'highlight'),)).fetchone()
        anchor = {k: mark[k] for k in ['resource', 'book', 'chapter', 'start', 'end', 'source_hash', 'quote', 'start_offset', 'end_offset']}
        highlight_id = mark['id']
    else:
        if not args.passage:
            raise Problem('Give a passage (e.g. "Rom 8:1"), or --highlight ID')
        ref = passage(db, args.passage)
        if 'endChapter' in ref:
            raise Problem('Notes anchor within one chapter; split a passage that crosses chapters')
        chapter = chapter_data(db, RESOURCE, ref['book'], ref['chapter'])
        start = ref.get('verse', 1)
        end = ref.get('endVerse', ref.get('verse', chapter['verses'][-1]['verse']))
        if args.words:
            anchor = anchor_for_words(db, RESOURCE, ref['book'], ref['chapter'], start, end, args.words, args.occurrence)
        else:
            anchor = dict(resource=RESOURCE, book=ref['book'], chapter=ref['chapter'], start=start, end=end,
                          source_hash=chapter['hash'], start_offset=0, end_offset=None)
        highlight_id = None
    notebook = named(s['notebooks'], args.notebook, 'notebook') if args.notebook else None
    result = propose_note(db, dict(anchor, body=body_from(args), highlight_id=highlight_id, notebook_id=notebook,
                                   tags=args.tag or [], **provenance(args)))
    draft = next(d for d in draft_rows(db) if d['id'] == result['id'])
    return after_write(db, home, dict(id=result['id'], kind='new-note', reference=reference(draft), quote=draft['quote'],
                                      existing=result.get('existing', False)), args)


def cmd_propose_edit(db, args, home):
    ident = resolve(db, 'notes', args.note_id, 'note')
    result = propose_edit(db, dict(note_id=ident, base_revision=args.base_revision, body=body_from(args), **provenance(args)))
    return after_write(db, home, dict(id=result['id'], kind='note-edit', note_id=ident, existing=result.get('existing', False)), args)


def parse_note_file(text):
    """Read the note Markdown that `wol note --markdown` and Archive/Notes produce."""
    match = re.match(r'---\n(.*?)\n---\n', text, re.S)
    if not match:
        raise Problem('This is not a Words of Life note file (no frontmatter)')
    front = dict(re.findall(r'^(\w+): (.*)$', match[1], re.M))
    parts = text[match.end():].split('\n\n', 2)
    if len(parts) < 3 or not parts[0].startswith('# ') or not all(l.startswith('>') for l in parts[1].splitlines()):
        raise Problem('Keep the heading and quoted words above the note text unchanged')
    if not front.get('id') or not front.get('revision'):
        raise Problem('The note file has lost its id or revision line')
    return front['id'], front['revision'], from_files(parts[2].rstrip('\n'))


def cmd_import_note(db, args, home):
    ident, base, body = parse_note_file(Path(args.file).read_text())
    result = propose_edit(db, dict(note_id=resolve(db, 'notes', ident, 'note'), base_revision=base, body=body, **provenance(args)))
    return after_write(db, home, dict(id=result['id'], kind='note-edit', note_id=ident, base_revision=base,
                                      existing=result.get('existing', False)), args)


def show_proposed(r):
    what = f"a new note on {r['reference']} (“{short(r['quote'], 60)}”)" if r['kind'] == 'new-note' else f"an edit to note {r['note_id']}"
    if r['existing']:
        return f"Already waiting for review as draft {r['id']}: {what}."
    where = ('the Mac app under Drafts from Claude (in its sidebar)' if r.get('waits_in') == 'mac'
             else 'the web app under Notes & highlights › Drafts')
    return (f"Draft {r['id']}: {what}.\nIt waits in {where} and becomes a note only when accepted there."
            + (f"\n{r['warning']}" if r.get('warning') else ''))


def cmd_handwriting(db, args, home):
    from server import handwriting
    return handwriting.read(home, query=args.query, where=args.book, facet=args.kind, limit=args.limit, offset=args.offset)


def show_handwriting(result):
    from server import journal
    def line(r):
        if journal.is_journal(r.get('session_id')):  # a journal day's page is on no verse (server/journal.py)
            return f"{journal.title(journal.journal_day(r['session_id']))} · {r['kind']} — {r['text']}"
        return f"{r['book']} {r['chapter']}:{r['verse']} · {r['kind']} — {r['text']}"
    return '\n'.join(line(r) for r in result['hits']) or result.get('reason') or 'No handwriting found.'


def cmd_history(db, args, home):
    from server import history
    ref = passage(db, args.passage)
    return dict(reference=ref, story=history.verse_story(history.read(home), ref))


def cmd_asof(db, args, home):
    from server import history
    ref = passage(db, args.passage) if getattr(args, 'passage', None) else None
    try:
        end = history.cutoff(args.date)
    except ValueError as error:
        raise Problem('Give a date as yyyy-MM-dd') from error
    return dict(date=args.date, reference=ref, **history.page_state(history.read(home), end, ref))


COMMANDS = {
    'handwriting': (cmd_handwriting, lambda r, a: show_handwriting(r)),
    'history': (cmd_history, lambda r, a: json.dumps(r, ensure_ascii=False, indent=2)),
    'asof': (cmd_asof, lambda r, a: json.dumps(r, ensure_ascii=False, indent=2)),
    'status': (cmd_status, lambda r, a: show_status(r)),
    'read': (cmd_read, lambda r, a: show_read(r)),
    'bible': (cmd_bible, lambda r, a: show_bible(r)),
    'attachments': (cmd_note_attachments, lambda r, a: show_note_attachments(r)),
    'usage': (lambda db, a, home: feature_use.read(home, since=a.since),
              lambda r, a: feature_use.show(r)),
    'timing': (lambda db, a, home: timing.read(a.from_folder, since=a.since, device=a.device, version=a.on),
               lambda r, a: timing.show(r)),
    'search': (cmd_search, lambda r, a: show_search(r)),
    'meanings': (cmd_meanings, lambda r, a: show_meanings(r)),
    'filters': (cmd_filters, lambda r, a: show_filters(r)),
    'note': (cmd_note, show_note),
    'notebooks': (cmd_containers('notebooks'), lambda r, a: show_containers(r)),
    'tags': (cmd_containers('tags'), lambda r, a: show_containers(r, '#')),
    'export': (cmd_export, lambda r, a: show_export(r)),
    'drawing': (cmd_drawing, lambda r, a: f"Wrote drawing {r['id']} to {r['output']}" if r['output'] else r['svg']),
    'drafts': (cmd_drafts, lambda r, a: show_drafts(r)),
    'study-runs': (cmd_study_runs, show_study_runs),
    'study_runs': (cmd_study_runs, show_study_runs),
    'lessons': (cmd_lessons, show_lessons),  # w1-lesson
    'questions': (cmd_questions, lambda r, a: show_questions(r)),
    'prayers': (cmd_prayers, lambda r, a: show_prayers(r)),
    'prayer-hand': (cmd_prayer_hand, lambda r, a: show_prayer_hand(r)),
    'actions': (cmd_actions, lambda r, a: show_actions(r)),
    'marks': (cmd_marks, lambda r, a: show_marks(r)),
    'ink': (cmd_ink, lambda r, a: show_ink(r)),
    'leaves': (cmd_leaves, lambda r, a: json.dumps(r, ensure_ascii=False, indent=2)),
    'writing': (cmd_writing, lambda r, a: show_writing(r)),
    'links': (cmd_links, lambda r, a: show_links(r)),
    'reading': (cmd_reading, lambda r, a: show_reading(r)),
    'memory': (cmd_memory, lambda r, a: show_memory(r)),
    'my-words': (cmd_my_words, lambda r, a: __import__('server.my_words', fromlist=['as_text']).as_text(r)),
    'my_words': (cmd_my_words, lambda r, a: __import__('server.my_words', fromlist=['as_text']).as_text(r)),
    'words': (cmd_words, lambda r, a: show_words(r)),
    'word': (cmd_word, lambda r, a: show_word(r)),
    'original-search': (cmd_original_search, lambda r, a: show_original_search(r)),
    'original_search': (cmd_original_search, lambda r, a: show_original_search(r)),
    'person': (cmd_entity('person'), lambda r, a: show_entity(r)),
    'place': (cmd_entity('place'), lambda r, a: show_entity(r)),
    'here': (cmd_here, lambda r, a: show_here(r)),
    'pictures': (cmd_pictures, lambda r, a: show_pictures(r)),
    'compare': (cmd_compare, lambda r, a: show_compare(r)),
    'commentary': (cmd_commentary, lambda r, a: show_commentary(r)),
    'differ': (cmd_differ, lambda r, a: show_differ(r)),
    'intro': (cmd_intro, lambda r, a: show_intro(r)),
    'fathers': (cmd_fathers, lambda r, a: show_fathers(r)),
    'topics': (cmd_topics, lambda r, a: show_topics(r)),
    'topic': (cmd_topic, lambda r, a: show_topic(r)),
    'confessions': (cmd_confessions, lambda r, a: show_confessions(r)),
    'creed': (cmd_creed, lambda r, a: show_creed(r)),
    'devotional': (cmd_devotional, lambda r, a: show_devotional(r)),
    'people-groups': (cmd_people_groups, lambda r, a: show_people_groups(r)),
    'parallels': (cmd_parallels, lambda r, a: show_parallels(r)),
    'hymns': (cmd_hymns, lambda r, a: show_hymns(r)),
    'harmony': (cmd_harmony, lambda r, a: show_harmony(r)),
    'koechlin': (cmd_koechlin, lambda r, a: show_koechlin(r)),
    'senses': (cmd_senses, lambda r, a: show_senses(r)),
    'lexicon': (cmd_lexicon, lambda r, a: show_lexicon(r)),
    'grammar': (cmd_grammar, lambda r, a: show_grammar(r)),
    'dictionary': (cmd_dictionary, lambda r, a: show_dictionary(r)),
    'interlinear': (cmd_interlinear, lambda r, a: show_interlinear(r)),
    'syntax': (cmd_syntax, lambda r, a: show_syntax(r)),
    'guide': (cmd_guide, lambda r, a: show_guide(r)),
    'clippings': (cmd_clippings, show_clippings),
    'manuscripts': (cmd_manuscripts, show_manuscripts),  # w1-writing
    'preps': (cmd_preps, show_preps),
    'studies': (cmd_studies, show_studies),
    'boards': (cmd_boards, show_boards),
    'book-outline': (cmd_book_outline, show_book_outline),  # w1-bookpage
    'arcs': (cmd_arcs, show_arcs),
    'lxx': (cmd_lxx, lambda r, a: show_lxx(r)),
    'translation': (cmd_translation, lambda r, a: show_translation(r)),
    'other-books': (cmd_other_books, lambda r, a: show_other_books(r)),
    'variants': (cmd_variants, lambda r, a: show_variants(r)),
    'meaning': (cmd_meaning, lambda r, a: show_meaning(r)),
    'vault': (cmd_vault, lambda r, a: show_vault(r)),
    'sermons': (cmd_sermons, lambda r, a: show_sermons(r)),
    'my-sermons': (cmd_my_sermons, lambda r, a: json.dumps(r, ensure_ascii=False, indent=2) if getattr(a, 'scroll', False) else show_my_sermons(r)),
    'sermon': (cmd_my_sermons, lambda r, a: json.dumps(r, ensure_ascii=False, indent=2) if getattr(a, 'scroll', False) else show_my_sermons(r)),
    'journal': (cmd_journal, lambda r, a: __import__('server.journal', fromlist=['as_text']).as_text(r)),
    'setups': (cmd_setups, lambda r, a: show_setups(r)),
    'books': (cmd_books, lambda r, a: show_books(r)),
    'library': (cmd_library, lambda r, a: show_library(r)),
    'facsimiles': (cmd_facsimiles, lambda r, a: show_facsimiles(r)),
    'facsimile': (cmd_facsimile, lambda r, a: show_facsimile(r)),
    'audio': (cmd_audio, lambda r, a: show_audio(r)),
    'cited-in': (cmd_cited_in, lambda r, a: __import__('server.citations', fromlist=['spread_text']).spread_text(r)),
    'subjects': (cmd_subjects, lambda r, a: __import__('server.subjects', fromlist=['as_text']).as_text(r)),
    'cited': (cmd_cited, lambda r, a: __import__('server.citations', fromlist=['as_text']).as_text(r['reference'], r['groups'])),
    'article': (cmd_article, lambda r, a: show_article(r)),
    'bookmarks': (cmd_bookmarks, lambda r, a: show_bookmarks(r)),
    'ops': (cmd_ops, lambda r, a: show_ops(r)),
    'propose-note': (cmd_propose_note, lambda r, a: show_proposed(r)),
    'propose-edit': (cmd_propose_edit, lambda r, a: show_proposed(r)),
    'import-note': (cmd_import_note, lambda r, a: show_proposed(r)),
}


WRITES = {'propose-note', 'propose-edit', 'import-note', 'ops'}


def parser():
    shared = argparse.ArgumentParser(add_help=False)
    shared.add_argument('--json', action='store_true', help='print JSON instead of text')
    draft = argparse.ArgumentParser(add_help=False)
    draft.add_argument('--model', required=True, help='the model writing this draft, e.g. claude-opus-5-5')
    draft.add_argument('--request', required=True, help="the request that led to this draft, in the author's words")
    draft.add_argument('--author', default='Claude')
    draft.add_argument('--cite', action='append', help='a note ID, highlight ID or reference this draft relies on (repeatable)')
    text = argparse.ArgumentParser(add_help=False)
    text.add_argument('--body', help='the draft text')
    text.add_argument('--file', help='read the draft text from a file (- for standard input)')

    p = argparse.ArgumentParser(prog='wol', description=__doc__.split('\n\n')[0],
                                epilog='Writes drafts, and changes through the Mac app (wol ops). See docs/cli.md and docs/claude-ops.md.')
    p.add_argument('--data-home', type=Path, help="the web app's data folder (implies --web)")
    which = p.add_mutually_exclusive_group()
    which.add_argument('--native', action='store_true',
                       help="the Mac app's study (the default once the Mac app has written Native/Archive/study.json)")
    which.add_argument('--web', action='store_true', help="the browser app's study instead of the Mac app's")
    sub = p.add_subparsers(dest='command', required=True)
    x = sub.add_parser('handwriting', parents=[shared], help='read handwriting across visible pieces, from the device index')
    x.add_argument('query', nargs='?', default='')
    x.add_argument('--book', default='')
    x.add_argument('--kind', choices=['On the text', 'Margins', 'Rooms', 'Leaves', 'Sermons', 'Journal'], default='')
    x.add_argument('--limit', type=int, default=100)
    x.add_argument('--offset', type=int, default=0)
    x = sub.add_parser('marks', parents=[shared], help='Bible highlights and ink groups, read only')
    x.add_argument('--unanchored', action='store_true', help='only marks whose saved offsets no longer agree with this text')
    x.add_argument('--passage')
    x.add_argument('--kind', choices=['highlight', 'ink'])
    x = sub.add_parser('history', parents=[shared], help="This Verse's Story, from native kept rows")
    x.add_argument('passage')
    x = sub.add_parser('asof', parents=[shared], help='Your Bible as in a date, read only')
    x.add_argument('date')
    x.add_argument('--passage', help='one chapter or verse instead of the whole study')
    x = sub.add_parser('study-runs', aliases=['study_runs'], parents=[shared], help='saved study runs, their steps and answer notes')
    x.add_argument('run', nargs='?', help='a full study run ID')
    x.add_argument('--removed', action='store_true', help='include studies and methods in Trash')
    # w1-lesson
    x = sub.add_parser('lessons', parents=[shared], help='group lessons: main point, questions by kind, leader\'s notes; or one as its handout')
    x.add_argument('lesson', nargs='?', help='a group lesson ID')
    x.add_argument('--removed', action='store_true', help='include lessons in Trash and removed questions')
    x.add_argument('--handout', action='store_true', help='print the Handout (no leader\'s notes) as Markdown')
    x.add_argument('--leader', action='store_true', help="print the Leader's copy as Markdown")
    sub.add_parser('status', parents=[shared], help='counts and where the study lives')
    x = sub.add_parser('read', parents=[shared], help='print Scripture exactly as imported, e.g. "Rom 8:1-4"')
    x.add_argument('passage')
    x = sub.add_parser('bible', parents=[shared], help='full-text search of the Bible (words, "phrase", prefix*, OR, -word)')
    x.add_argument('query')
    x.add_argument('--offset', type=int, default=0)
    x = sub.add_parser('attachments', parents=[shared], help='explicit places for one note, or notes attached to a passage')
    x.add_argument('--note')
    x.add_argument('--passage')
    x.add_argument('--removed', action='store_true')
    x = sub.add_parser('usage', parents=[shared], help='weekly feature counts, without study content')
    x.add_argument('--since', help='include whole weeks intersecting a period such as 90d')
    x = sub.add_parser('timing', parents=[shared], help='what was slow in real use, by button and device (timing only, no study content)')
    x.add_argument('--since', default='7d', help='a period such as 7d or 24h (default 7d)')
    x.add_argument('--device', choices=timing.KINDS, help='one kind of device')
    x.add_argument('--on', help='one version, such as 0.154.0')
    x.add_argument('--from', dest='from_folder', type=Path, help="a folder of logs pulled with devicectl, instead of iCloud Drive's")
    x = sub.add_parser('search', parents=[shared], help='search notes and highlights (words, a passage, #tag, book, dates)')
    x.add_argument('query', nargs='?', default='')
    x.add_argument('--unplaced', action='store_true', help='notes with no passage yet and no attached place')
    x.add_argument('--notebook', help='a notebook name, or "unfiled"')
    x.add_argument('--tag')
    x.add_argument('--kind', choices=['note', 'highlight'])
    x.add_argument('--content', choices=['typed', 'handwritten', 'mixed'],
                   help='notes typed, written by hand (drawings), or both')
    x.add_argument('--book', help='a book (any abbreviation), OT, NT, or a group such as "Pauline Epistles"')
    x.add_argument('--since', help='on or after this day, e.g. 2026-09-01')
    x.add_argument('--until', help='on or before this day')
    x.add_argument('--within', choices=['today', '7d', '30d', '90d', 'year'], help='a recent period (relative to today)')
    x.add_argument('--dates', choices=['created', 'edited'], default='edited', help='which date --since/--until/--within use')
    x.add_argument('--saved', help='start from a saved filter (by name); other options narrow or change it')
    x.add_argument('--order', choices=['canon', 'recent'], help='Bible order (default) or most recently changed first')
    x.add_argument('--limit', type=int, default=50)
    x = sub.add_parser('meanings', parents=[shared], help='the highlight key with kept versions and former names')
    x.add_argument('--removed', action='store_true')
    sub.add_parser('filters', parents=[shared], help='saved filters with how many items each matches now')
    x = sub.add_parser('note', parents=[shared], help='one note with its exact words, filing and text')
    x.add_argument('id')
    x.add_argument('--history', action='store_true', help='include every revision')
    x.add_argument('--markdown', action='store_true', help='print the note file format that import-note reads')
    sub.add_parser('notebooks', parents=[shared], help='notebooks with item counts')
    sub.add_parser('tags', parents=[shared], help='tags with item counts')
    x = sub.add_parser('export', parents=[shared], help='a study document as Markdown')
    group = x.add_mutually_exclusive_group()
    group.add_argument('--notebook')
    group.add_argument('--tag')
    group.add_argument('--passage')
    x.add_argument('--title')
    x.add_argument('--full-verses', action='store_true')
    x.add_argument('--no-highlights', action='store_true', help='leave out highlights without notes')
    x.add_argument('-o', '--output')
    x = sub.add_parser('drawing', parents=[shared], help='a handwritten drawing from a note, as SVG')
    x.add_argument('id', help='the drawing ID (or a prefix) from `wol note`')
    x.add_argument('--theme', choices=['light', 'dark'], default='light')
    x.add_argument('-o', '--output')
    x = sub.add_parser('drafts', parents=[shared], help='drafts and what became of them')
    x.add_argument('--status', choices=['pending', 'accepted', 'dismissed', 'all'], default='all')
    x = sub.add_parser('questions', parents=[shared], help='open questions: note lines that start with "?", and places flagged on handwriting')
    x.add_argument('--answered', action='store_true', help='answered ones too, with their answers')
    x = sub.add_parser('prayers', parents=[shared], help='requests and note prayers, the saved daily hand and answered wall')
    x.add_argument('--answered', action='store_true', help='answered ones too ("Answered:" lines, and answers)')
    x.add_argument('--on', help='exact day YYYY-MM-DD; default today in the shared prayer time zone')
    x.add_argument('--person', help='exact opaque person UID')
    x.add_argument('--request', help='exact prayer UID')
    x.add_argument('--status', choices=['active', 'resting', 'answered', 'removed', 'situation-changed', 'no-longer-current'])
    x.add_argument('--query', help='words in the selected prayer records')
    x.add_argument('--cursor', help='opaque cursor from the preceding unchanged scoped snapshot')
    x.add_argument('--history-cursor', help='bounded update/revision page for one --request with --detail full')
    x.add_argument('--limit', type=int, default=50)
    x.add_argument('--detail', choices=['summary', 'full'], default='full')
    x.add_argument('--include-removed', action='store_true')
    x = sub.add_parser('prayer-hand', parents=[shared], help='read a saved hand; never deal one')
    x.add_argument('--on', help='exact day YYYY-MM-DD; default today in the shared prayer time zone')
    x.add_argument('--person', help='exact opaque person UID')
    x.add_argument('--request', help='exact prayer UID')
    x.add_argument('--status', choices=['active', 'resting', 'answered', 'removed', 'situation-changed', 'no-longer-current'])
    x.add_argument('--query', help='words in the selected prayer records')
    x.add_argument('--cursor', help='opaque cursor from the preceding unchanged scoped snapshot')
    x.add_argument('--history-cursor', help='bounded update/revision page for one --request with --detail full')
    x.add_argument('--limit', type=int, default=50)
    x.add_argument('--detail', choices=['summary', 'full'], default='full')
    x.add_argument('--include-removed', action='store_true')
    x = sub.add_parser('actions', parents=[shared], help='actions: note lines that start with "Action:", and handwriting marked as an action')
    x.add_argument('--done', action='store_true', help='done ones too, with what was done')
    x = sub.add_parser('ink', parents=[shared], help='ink drawn on the chapters\' words (all, or on a passage), or on a book\'s (--book)')
    x.add_argument('passage', nargs='?')
    x.add_argument('--removed', action='store_true', help='erased ink (restoreInk brings it back)')
    x.add_argument('--book', help='ink on a book\'s words instead: its resource ("book:institutes") or id')
    x = sub.add_parser('leaves', parents=[shared], help='leaves after Bible verses or book paragraphs, including their writing')
    x.add_argument('passage', nargs='?')
    x.add_argument('--book')
    x.add_argument('--leaf')
    x.add_argument('--removed', action='store_true')
    x = sub.add_parser('writing', parents=[shared], help='writing on the Bible\'s page: margin sections and room under verses')
    x.add_argument('passage', nargs='?')
    x.add_argument('--removed', action='store_true', help='removed writing (pageWriting restore brings it back)')
    x.add_argument('--svg', help='one piece\'s writing as an SVG picture (its ID)')
    x.add_argument('--book', help='writing beside and under a book\'s paragraphs instead: its resource ("book:institutes") or id')
    x.add_argument('--squashed', action='store_true',
                   help='only margin sections with strokes squashed to the left edge (0.77.0 to 0.80.0; read only)')
    x = sub.add_parser('links', parents=[shared], help='links between passages (all, or touching a passage)')
    x.add_argument('passage', nargs='?')
    x.add_argument('--crossrefs', action='store_true', help="also OpenBible.info's cross-references for the passage's verses, and the "
                   "Treasury of Scripture Knowledge, Enhanced by phrase when it's loaded")
    x.add_argument('--limit', type=int, default=12)
    sub.add_parser('reading', parents=[shared], help='the reading log, days read and reading plans with today\'s chapters')
    sub.add_parser('memory', parents=[shared], help='verses being memorised and when each is next due')
    x = sub.add_parser('my-words', aliases=['my_words'], parents=[shared],
                       help='My words: Greek and Hebrew words kept from a word study, where each was kept from, and its '
                            'review in Memory (on or off, next due)')
    x.add_argument('--removed', action='store_true', help='the removed ones (restoreWord brings one back)')
    x = sub.add_parser('words', parents=[shared], help='the Hebrew or Greek words of verses (STEPBible), e.g. "Ps 23:1"')
    x.add_argument('passage')
    x = sub.add_parser('word', parents=[shared], help="a Strong's number: lexicon, grouped BSB renderings, occurrences, your notes")
    x.add_argument('strong', help='e.g. H7462 or G0025 (G25 works too)')
    x.add_argument('--offset', type=int, default=0)
    x.add_argument('--limit', type=int, default=25)
    x.add_argument('--compare', help='up to three Bibles side by side, use by use: "NASB95,ESV,NIV" (also BSB)')
    x = sub.add_parser('original-search', aliases=['original_search'], parents=[shared],
                       help='search the Greek and Hebrew: a Strong\'s number, a word, a parsing and books, '
                            'e.g. "G25 aorist imperative in John" (docs/cli.md)')
    x.add_argument('query')
    x.add_argument('--book', help='only this book (as the results name it)')
    x.add_argument('--form', help='only this form, as the results give it: "G0025 V-AAM-2S"')
    x.add_argument('--strong', help='only this word, when the query found several')
    x.add_argument('--offset', type=int, default=0, help='verses to skip')
    x.add_argument('--limit', type=int, default=60, help='verses to list (up to 500)')
    for kind in ('person', 'place'):
        x = sub.add_parser(kind, parents=[shared], help=f'a {kind} by name: what is known, the verses naming them, your notes')
        x.add_argument('name')
        x.add_argument('--which', type=int, default=1, help='when several share the name, which one (1 = most named)')
        x.add_argument('--offset', type=int, default=0)
        x.add_argument('--limit', type=int, default=25)
    x = sub.add_parser('here', parents=[shared], help='the people, places and events a chapter names')
    x.add_argument('passage')
    x = sub.add_parser('pictures', parents=[shared], help='pictures on a passage (Doré, Blake, UBS illustrations, old maps), '
                                                       'each with its credits and licence, and photos of the places its chapter names')
    x.add_argument('passage')
    x = sub.add_parser('compare', parents=[shared], help='verses in the other translations beside NASB95')
    x.add_argument('passage')
    x.add_argument('--sources', help='comma-separated, e.g. BSB,KJV (default: all)')
    x.add_argument('--differences', action='store_true', help='each verse compared word by word with NASB95: %% differing '
                                                              'and the words that differ (the Translations tab\'s Compare)')
    x.add_argument('--keep-case', action='store_true', help='with --differences: capitals count as differences')
    x.add_argument('--keep-punctuation', action='store_true', help='with --differences: punctuation counts')
    x.add_argument('--keep-marks', action='store_true', help='with --differences: accents and other marks count')
    x = sub.add_parser('commentary', parents=[shared], help='what the commentaries and study notes say on verses')
    x.add_argument('passage')
    x.add_argument('--source', help='tyndale, treasury-of-david, matthew-henry, jamieson-fausset-brown, barnes, robertson, '
                                   'vincent, john-gill, adam-clarke, wesley, keil-delitzsch, john-calvin, luther, catena-aurea, '
                                   'ryle, ryle-notes, spurgeon-expositions, darby, utley, utley-revelation-1996, '
                                   'translation-questions… (any commentary id in the library)')
    x.add_argument('--overview', action='store_true', help="add each commentary's overview of the chapter (or psalm)")
    x = sub.add_parser('differ', parents=[shared], help='where the commentators differ on verses (Every work): the '
                                                      'questions kept, each answer with its works and their own words; '
                                                      'with no passage, the verses that have them')
    x.add_argument('passage', nargs='?')
    x.add_argument('--add', help='keep these questions (a JSON file, or - for standard input); every quote is checked '
                                 'against the library first and any problem refuses them all')
    x.add_argument('--model', help='who prepared them, e.g. claude-opus-5-5 (default: claude)')
    x.add_argument('--keep-checked', action='store_true', help='keep what passes the check, leaving out the rest')
    x = sub.add_parser('intro', parents=[shared], help="a commentary's introduction to a book (Tyndale's by default)")
    x.add_argument('book')
    x.add_argument('--source')
    x = sub.add_parser('fathers', parents=[shared], help='the church fathers on verses, oldest first')
    x.add_argument('passage')
    x.add_argument('--father', help='only this writer, e.g. "Augustine of Hippo"')
    x.add_argument('--offset', type=int, default=0)
    x.add_argument('--limit', type=int, default=10)
    x = sub.add_parser('topics', parents=[shared], help="topics in Nave's and Torrey's that list verses")
    x.add_argument('passage')
    x = sub.add_parser('topic', parents=[shared], help='a topic by name (or id): its headings and passages, your notes there')
    x.add_argument('name')
    x.add_argument('--which', type=int, default=1, help='which of several topics by that name (1 = best match)')
    x.add_argument('--with-text', type=int, default=150, help='how many passages to print with their words')
    x = sub.add_parser('confessions', parents=[shared], help='confessions and catechisms that cite verses as proof')
    x.add_argument('passage')
    x = sub.add_parser('creed', parents=[shared], help='list the confessions and catechisms, or read one (with --item, its proofs)')
    x.add_argument('id', nargs='?')
    x.add_argument('--item', type=int)
    x = sub.add_parser('devotional', parents=[shared], help="Spurgeon's Morning and Evening, Daily Light and Faith's Checkbook, "
                                                          'for today or MM-DD')
    x.add_argument('day', nargs='?')
    x = sub.add_parser('people-groups', parents=[shared], help="the unreached people group for a day (Joshua Project's data), "
                                                             'as shown at the foot of Pray for')
    x.add_argument('--day', help='yyyy-MM-dd (today when left out)')
    x = sub.add_parser('parallels', parents=[shared], help='parallel passages (Gospels, Kings–Chronicles, OT quoted in the NT)')
    x.add_argument('passage')
    x = sub.add_parser('hymns', parents=[shared], help='hymns: the collections; one by number ("Little Flock 123", "Psalter 23", '
                                                     '"Paraphrase 2"); by words; on a passage (--passage); or one by --id')
    x.add_argument('query', nargs='?', help='"Little Flock 123", or words in the title or text')
    x.add_argument('--collection', help='little-flock-1881, scottish-psalter, scottish-paraphrases, open-hymnal (or "Little Flock")')
    x.add_argument('--number', help="a printed number in --collection (27A is the Little Flock's appendix, D1 a doxology)")
    x.add_argument('--passage', help='hymns from every collection that draw on these verses')
    x.add_argument('--id', type=int, help='one hymn by its id (from a list)')
    x.add_argument('--limit', type=int, default=60)
    x = sub.add_parser('harmony', parents=[shared], help="Robertson's Harmony of the Gospels: its sections, one section with the "
                                                       'Gospels in NASB95 (e.g. 72), or the sections on a passage (--passage)')
    x.add_argument('section', nargs='?', help='a section: 72, 128a, 64.1a')
    x.add_argument('--passage', help='the sections that set these verses beside the other Gospels')
    x = sub.add_parser('koechlin', parents=[shared], help="Koechlin's Day by Day: today's reading in the study's plan (or Year 1's "
                                                        "for today's date), its passages in NASB95 and his comment")
    x.add_argument('--day', type=int, help='the plan day, 1 to 1,825')
    x.add_argument('--key', help='Year-MM-DD, e.g. 1-01-01 (Year 1, 1 January) to 5-12-31')
    x.add_argument('--date', help="the plan's day on this date (YYYY-MM-DD) instead of today")
    x = sub.add_parser('senses', parents=[shared], help="a Strong's number's meanings and semantic domains (UBS dictionaries)")
    x.add_argument('strong')
    x = sub.add_parser('lexicon', parents=[shared], help="every lexicon on a word, by Strong's number (H1254A, G25) or "
                                                         "headword: STEPBible's brief entry, the Middle Liddell and Dodson, "
                                                         'the unabridged BDB (Hebrew, Aramaic) and the full LSJ (Greek)')
    x.add_argument('word')
    x.add_argument('--source', choices=['bdb', 'lsj'], help='only BDB or only LSJ among the full entries')
    x.add_argument('--citations', action='store_true', help="LSJ's citations in full, not just their dates")
    x = sub.add_parser('grammar', parents=[shared], help='the Hebrew, Aramaic and Greek grammars: the articles a parsing '
                                                         '(HVqp3ms, V-AAP-NPM) or a term ("Qal perfect", aorist) names, '
                                                         'an article by key (verb_perfect), or --contents')
    x.add_argument('term', nargs='?')
    x.add_argument('--grammar', choices=['uhg', 'uag', 'ugg'], help='uhg Hebrew, uag Aramaic, ugg Greek')
    x.add_argument('--contents', action='store_true', help="a grammar's articles in order")
    x.add_argument('--limit', type=int, default=6)
    x.add_argument('--brief', action='store_true', help='the start of each article only')
    x = sub.add_parser('guide', parents=[shared], help='a Topic Guide: notes, key passages with reasons, topics, articles, confessions')
    x.add_argument('theme')
    x = sub.add_parser('clippings', parents=[shared], help='research clippings: collections, or a collection and its attributed cards')
    x.add_argument('collection', nargs='?')
    x.add_argument('--include-removed', action='store_true', help='include recoverable Trash')
    x.add_argument('--limit', type=int, default=100)
    x.add_argument('--offset', type=int, default=0)
    # w1-writing
    x = sub.add_parser('manuscripts', parents=[shared], help='manuscripts (long writing with footnotes), or one (id or title) as Markdown with its head ID')
    x.add_argument('manuscript', nargs='?')
    x.add_argument('--include-removed', action='store_true', help='include recoverable Trash')
    x = sub.add_parser('preps', parents=[shared], help='sermon preparations, or one (id or title): its steps, head IDs and manuscript')
    x.add_argument('prep', nargs='?')
    x.add_argument('--include-removed', action='store_true', help='include recoverable Trash')
    x = sub.add_parser('studies', parents=[shared], help="The author's topic studies, or one (id or title) as Markdown")
    x.add_argument('study', nargs='?')
    x.add_argument('--order', choices=['study', 'bible'], default='study',
                   help='study: his order under his headings; bible: Genesis to Revelation along the covenants (a view only)')
    x = sub.add_parser('book-outline', parents=[shared], help="a book's outline as the author keeps it (paragraph titles, divisions, purpose, key verses), or the books that have one")
    x.add_argument('book', nargs='?')
    x = sub.add_parser('boards', parents=[shared], help="The author's spatial study boards, or one (id or title) as Markdown")
    x.add_argument('board', nargs='?')
    x.add_argument('--include-removed', action='store_true', help='include recoverable Trash')
    x = sub.add_parser('arcs', parents=[shared], help="The author's visual phrasing & discourse arcing diagrams, or one as Markdown")
    x.add_argument('arc', nargs='?')
    x.add_argument('--include-removed', action='store_true', help='include recoverable Trash')
    x = sub.add_parser('interlinear', parents=[shared], help='verses word by word in the BSB’s English order (BSB tables)')
    x.add_argument('passage')
    x = sub.add_parser('syntax', parents=[shared],
                       help="verses' clauses (MACULA; for Hebrew also ETCBC's BHSA), roles and who pronouns refer to")
    x.add_argument('passage')
    x = sub.add_parser('lxx', parents=[shared], help='the Septuagint (Greek and Brenton) for Old Testament verses, NASB95-numbered')
    x.add_argument('passage')
    x = sub.add_parser('translation', parents=[shared], help="a passage in one translation (compare's ids, LXX, LXXG, LXXU, "
                                                           'KJVA), in the 66 books or outside them, e.g. Vulgate "Ps 23", KJVA "Tobit 1"')
    x.add_argument('source')
    x.add_argument('passage')
    x = sub.add_parser('other-books', parents=[shared], help="the books outside the 66 (the Apocrypha, the Septuagint's own), or "
                                                           'a chapter of one in every text that has it, e.g. Tobit 1')
    x.add_argument('book', nargs='?')
    x.add_argument('chapter', nargs='?', type=int)
    x.add_argument('--sources', help='comma-separated source ids, e.g. KJVA,LXX (default: all)')
    x = sub.add_parser('variants', parents=[shared], help='textual variants of verses: HOTTP ratings, editions compared, '
                                                        'early manuscripts, NASB95\'s notes on manuscripts')
    x.add_argument('passage')
    x.add_argument('--minor', action='store_true', help='also edition differences too small to change a translation')
    x = sub.add_parser('meaning', parents=[shared], help='notes (and verses, once indexed) by meaning, via Ollama on this Mac')
    x.add_argument('query')
    x.add_argument('--verses', action='store_true', help='include verses (after python3 -m server.meaning --verses)')
    x.add_argument('--limit', type=int, default=10)
    x = sub.add_parser('vault', parents=[shared], help="the Obsidian vault's sermons, study notes and books: citing a passage, "
                                                     'by words (--search), or one to read (--doc)')
    x.add_argument('passage', nargs='?')
    x.add_argument('--search', help='words to look for (with no passage: the newest sermons and your notes)')
    x.add_argument('--meaning', help='what to look for by meaning (Ollama on this Mac): passages closest to it')
    x.add_argument('--kind', choices=['research', 'lesson', 'notebook', 'note', 'topic', 'reference', 'sermon', 'book'])
    x.add_argument('--doc', help='a document id (from a list) or its path in the vault')
    x.add_argument('--limit', type=int, default=12)
    x.add_argument('--offset', type=int, default=0)
    x = sub.add_parser('sermons', parents=[shared], help="Spurgeon's sermons: on a passage, by words (--search), or one to "
                                                       'read (--number)')
    x.add_argument('passage', nargs='?')
    x.add_argument('--search', help='words to look for, or "a phrase" (with no passage and no words: the first sermons)')
    x.add_argument('--meaning', help='what to look for by meaning (Ollama on this Mac, once python3 -m server.meaning '
                                    '--sermons has indexed them)')
    x.add_argument('--number', help='a sermon by its number, e.g. 1762 or 1451A')
    x.add_argument('--id', type=int, help='a sermon by its id (from a list)')
    x.add_argument('--limit', type=int, default=12)
    x.add_argument('--offset', type=int, default=0)
    x = sub.add_parser('my-sermons', aliases=['sermon'], parents=[shared], help="sermons the author heard (his own record, not Spurgeon's): the list, "
                                                          'or one (ID or title) with its passages and notes')
    x.add_argument('--scroll', action='store_true', help='the dated scroll, its verse drops and writing stretches')
    x.add_argument('sermon', nargs='?', help="a sermon's ID (or its start) or title")
    x.add_argument('--search', help='words in the title, speaker, day, translation or passages')
    x.add_argument('--trash', action='store_true', help='the sermons in Trash (with --templates: the removed templates)')
    x.add_argument('--templates', action='store_true', help="the sermon page templates: the built-ins (as he changed them) "
                                                            'and his own, each with its paper and headings')
    x = sub.add_parser('journal', parents=[shared], help="The author's journal, a page for every day: the days written, newest "
                                                       'first (each with the passages cited on it), or one day')
    x.add_argument('day', nargs='?', help='one day: yyyy-MM-dd, or "today" (the journal\'s day turns at 3 a.m. local time)')
    x.add_argument('--limit', type=int, help='how many days (30; 7 with --pages)')
    x.add_argument('--pages', action='store_true', help="each day's handwritten pages (strokes, typed words) and the words read "
                                                        'in its handwriting')
    x.add_argument('--trash', action='store_true', help='the journal days in Trash')
    x = sub.add_parser('setups', parents=[shared], help='pen sets and study arrangements made in the app (chosen by name on any '
                                                      'device), or the removed ones')
    x.add_argument('--removed', action='store_true', help='the removed ones (restorable)')
    x = sub.add_parser('books',parents=[shared], help='Classic books (Calvin, Hodge, Owen, Edersheim, the Fathers…): those '
                                                     'citing a passage, by words (--search), a section to read (--section), or '
                                                     'the list')
    x.add_argument('passage', nargs='?')
    x.add_argument('--search', help='words to look for, or "a phrase"')
    x.add_argument('--section', type=int, help='a section to read, by its id (from a list)')
    x.add_argument('--limit', type=int, default=12)
    x = sub.add_parser('library', parents=[shared], help='every work in the library by kind (Bibles, Study Bibles, Commentaries, '
                                                       'Books, Lives and letters, Sermons…), with its writer, when and who, and '
                                                       'Reading or Finished')
    x.add_argument('--kind', help='one kind, e.g. Commentaries, "Study Bibles", books')
    x.add_argument('--tradition', help='fathers, reformation, puritans, c18-19, brethren or modern (or the name)')
    x.add_argument('--status', choices=['reading', 'finished', 'not-started'], help='works read in the reader, by status')
    x.add_argument('--search', help='words in the title, writer or id')
    x.add_argument('--from', dest='source', help='the sermons from one source, each listed: "Gospel in Life", "Desiring God", '
                                                 '"Example Bible Chapel", Spurgeon (without it, sermons are counted by source)')
    sub.add_parser('facsimiles', parents=[shared], help='the scanned books (Moulton-Milligan, Trench, Gesenius, Charles, '
                                                         'Strong I): what each opens by, its licence and its PDF')
    x = sub.add_parser('facsimile', parents=[shared], help='where a scanned book opens: a Greek word in Moulton-Milligan and '
                                                         'Trench, a § of Gesenius or Trench, a work and chapter of Charles, a '
                                                         'section of Strong, a printed page, or its contents')
    x.add_argument('facsimile', nargs='?', help='moulton-milligan (mm), trench, gesenius (gkc), charles, strong (strong2, strong3)')
    x.add_argument('--lemma', help='a Greek word, e.g. λόγος')
    x.add_argument('--strong', help="a Greek word's Strong's number, e.g. G3056")
    x.add_argument('--section', help='a § (Gesenius: 52, 84a; Trench: xii) or words of a section title (Strong)')
    x.add_argument('--chapter', help='one of Charles\'s works and a chapter: "1 Enoch 6", "Jubilees 21", "Testament of Levi 3"')
    x.add_argument('--page', help='a printed page (213, or xiv)')
    x = sub.add_parser('audio', parents=[shared], help='the World English Bible read aloud (David Williams, public domain): a '
                                                     "chapter's or book's MP3s on this Mac and at the source, or every book")
    x.add_argument('passage', nargs='?', help='a book or chapter, e.g. "John" or "John 1"')
    x = sub.add_parser('cited', parents=[shared], help='everything citing or explaining verses, work by work: the vault, the '
                                                     'classic books, the fathers by writer, commentaries, Spurgeon, confessions, '
                                                     'dictionaries, topics, each with the command that opens it')
    x.add_argument('passage')
    x.add_argument('--limit', type=int, default=5, help='places shown for each work')
    x = sub.add_parser('cited-in', parents=[shared], help='where the books, Spurgeon and the vault cite a chapter (verse by verse) '
                                                        'or a whole book (chapter by chapter), and the works citing it most')
    x.add_argument('passage', help='a chapter ("Romans 8") or a book ("Romans")')
    x.add_argument('--limit', type=int, default=12, help='works shown')
    x = sub.add_parser('subjects', parents=[shared], help='what the library is about: the areas and subjects; one subject\'s '
                                                        'works, sections, sermons and vault documents; or a work\'s subjects')
    x.add_argument('subject', nargs='?', help='a subject ("prayer", "the rapture", "living-by-faith")')
    x.add_argument('--work', help='a work\'s subjects: a classic book\'s id, or "vault:<collection>", "sermons:spurgeon"')
    x.add_argument('--limit', type=int, default=10, help='places shown of each kind')
    x = sub.add_parser('dictionary', parents=[shared], help='dictionary articles that cite verses (Tyndale, ISBE, Morrish, '
                                                          'the UBS handbooks, Translation Words…)')
    x.add_argument('passage')
    x = sub.add_parser('article', parents=[shared], help='a Bible dictionary article by title (or id)')
    x.add_argument('name')
    x.add_argument('--source', help="only this dictionary, by its id: tyndale-dictionary, tyndale-profiles, tyndale-themes, "
                                   'isbe, smith, easton, vine, ats, hitchcock, morrish, ubs-fauna, ubs-flora, ubs-realia, '
                                   'utley-topics, translation-words, translation-academy…')
    x = sub.add_parser('propose-note', parents=[shared, draft, text], help='draft a new note on exact words')
    x.add_argument('passage', nargs='?', help='verses within one chapter, e.g. "Rom 8:1" or "Rom 8:1-4"')
    x.add_argument('--words', help='the exact words within the passage to anchor to')
    x.add_argument('--occurrence', type=int, help='which occurrence of --words, when they appear more than once')
    x.add_argument('--highlight', help='anchor to the words of this highlight (ID or prefix)')
    x.add_argument('--notebook', help='suggested notebook (must exist)')
    x.add_argument('--tag', action='append', help='suggested tag (repeatable)')
    x = sub.add_parser('propose-edit', parents=[shared, draft, text], help='draft a new version of a note')
    x.add_argument('note_id')
    x.add_argument('--base-revision', help='the revision this draft was written from (default: the current one)')
    x = sub.add_parser('import-note', parents=[shared, draft], help='turn an edited copy of a note file into a draft')
    x.add_argument('file')
    sub.add_parser('bookmarks', parents=[shared], help='bookmarked chapters and verses, with their names')
    x = sub.add_parser('ops', parents=[shared, draft], help="change the Mac app's study: an ops file the app checks and runs "
                                                             '(docs/claude-ops.md); prints its report')
    x.add_argument('file', nargs='?', help='the ops as JSON ([...] or {"ops": [...]}); - or nothing for standard input')
    x.add_argument('--ops', dest='ops_json', help='the ops as JSON on the command line instead of a file')
    x.add_argument('--dry-run', action='store_true', help='check only: the report says what each op would do')
    x.add_argument('--timeout', type=float, default=45, help='seconds to wait for the report (0: send and return)')
    x.add_argument('--no-open', action='store_true', help="don't open Words of Life if it isn't running")
    return p


# These don't read the study, so they don't wait for its archive to be restored.
WITHOUT_STUDY = ('ops', 'timing')


def use_native(native, web, data_home):
    """The Mac app's study unless the web app's is asked for (--web, or a data folder named); with
    neither flag, the Mac app's once it has written its archive."""
    from server import native as mac
    if native or web or data_home is not None or 'WORDS_OF_LIFE_HOME' in os.environ:
        return native
    return mac.ARCHIVE.exists()


def main(argv=None, out=sys.stdout, err=sys.stderr):
    args = parser().parse_args(argv)
    run, show = COMMANDS[args.command]
    if use_native(args.native, args.web, args.data_home):
        try:
            from server import native
            if args.command not in WITHOUT_STUDY:
                args.data_home = native.native_home()
            args.inbox = native.INBOX
        except (ValueError, OSError) as error:
            print(f'wol: {error}', file=err)
            return 2
    elif args.data_home is None:
        args.data_home = Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    db = connect(args.data_home) if args.command not in WITHOUT_STUDY else None
    try:
        result = run(db, args, args.data_home)
    except (Problem, ValueError, OSError) as error:
        print(f"wol: {error}", file=err)
        return 2
    finally:
        if db is not None:
            db.close()
    if args.json:
        if args.command == 'note' and not args.markdown:
            result.pop('markdown')
        print(json.dumps(result, ensure_ascii=False, indent=2), file=out)
    else:
        print(show(result, args), file=out)
    return 0


if __name__ == '__main__':
    sys.exit(main())

"""My words: the Greek and Hebrew words the author kept from a word study (lane my-words), for
`wol my-words` and the MCP tool `my_words`.

The Mac app keeps each as a synced StudiedWord (native/WordsOfLife/Model/MyWords.swift), one row per
Strong's number (`word/G0026`), with where it was kept from and, when he turns it on, its review in
Memory (the same schedule as memory verses). The archive carries them in its `studied_words`
section, which server.native writes beside its copy of the study (my_words.json); the web app's
restore leaves the section alone. Change them with change_study (keepWord, removeWord, restoreWord,
reviewWord); grading a review is his alone. Only the lemma and the Strong's number are listed here,
never a lexicon's words: `wol word` reads the word study.
"""
import json
from datetime import date, datetime
from pathlib import Path

FILE = 'my_words.json'


def section(home):
    """The archive's studied_words, as server.native wrote it beside the study (empty when none)."""
    try:
        data = json.loads((Path(home) / FILE).read_text())
    except (OSError, ValueError):
        return []
    return [r for r in data if isinstance(r, dict)] if isinstance(data, list) else []


def kept_from(row):
    """"1 Corinthians 13:4", with the Bible it was kept in when it wasn't NASB95."""
    book, chapter, verse = row.get('book'), row.get('chapter'), row.get('verse')
    if not book or type(chapter) is not int or type(verse) is not int:
        return ''
    return f'{book} {chapter}:{verse}' + (f" ({row['bible']})" if row.get('bible') else '')


def listing(home, removed=False, today=None):
    """The words in My words, newest kept first (with `removed`, the removed ones), each with where it
    was kept from and its review: on or off, the next day due and whether it's due today."""
    today = today or date.today().isoformat()
    newest = {}
    for row in section(home):
        ident = row.get('id')
        if not isinstance(ident, str) or not isinstance(row.get('strong'), str):
            continue
        # One row per word in the archive; should two ever come, the later change wins, as in the app.
        if ident not in newest or (row.get('updated_at') or '') > (newest[ident].get('updated_at') or ''):
            newest[ident] = row
    words = []
    for row in newest.values():
        if bool(row.get('removed_at')) != removed:
            continue
        reviewing = bool(row.get('reviewing'))
        due_on = row.get('due_on') or ''
        words.append(dict(id=row['id'], strong=row['strong'], lemma=row.get('lemma') or '', kept_from=kept_from(row),
                          book=row.get('book'), chapter=row.get('chapter'), verse=row.get('verse'),
                          position=row.get('position'), bible=row.get('bible'),
                          kept_at=row.get('created_at'), updated_at=row.get('updated_at'),
                          removed=bool(row.get('removed_at')), removed_at=row.get('removed_at'),
                          reviewing=reviewing, due_on=due_on or None,
                          due=reviewing and not row.get('removed_at') and bool(due_on) and due_on <= today,
                          last_reviewed_on=row.get('last_reviewed_on'), reps=row.get('reps') or 0,
                          lapses=row.get('lapses') or 0, interval_days=row.get('interval_days') or 0))
    words.sort(key=lambda w: (w['kept_at'] or '', w['id']), reverse=True)
    return dict(removed=removed, today=today, words=words, total=len(words),
                reviewing=sum(1 for w in words if w['reviewing']), due=sum(1 for w in words if w['due']))


def local_day(stamp):
    """The local calendar day of an archive timestamp (2026-10-29T21:49:31.120Z), '' when none."""
    if not isinstance(stamp, str) or not stamp:
        return ''
    try:
        return datetime.fromisoformat(stamp.replace('Z', '+00:00')).astimezone().date().isoformat()
    except ValueError:
        return stamp[:10]


def as_text(result):
    if not result['words']:
        return 'No removed words.' if result['removed'] else 'No words in My words yet.'
    lines = [f"Removed from My words: {result['total']} (restoreWord brings one back)" if result['removed'] else
             f"My words: {result['total']} ({result['reviewing']} in review, {result['due']} due today)"]
    for w in result['words']:
        kept = local_day(w['kept_at'])
        line = f"{w['lemma'] or '?'} ({w['strong']})"
        if w['kept_from']:
            line += f", kept from {w['kept_from']}"
        if kept:
            line += f" on {kept}"
        if w['removed']:
            line += f" · removed {local_day(w['removed_at'])}"
        elif not w['reviewing']:
            line += ' · review off'
        elif w['due']:
            line += ' · review on, due now'
        else:
            line += f" · review on, next {w['due_on'] or 'not set'}"
        lines.append(line)
    return '\n'.join(lines)

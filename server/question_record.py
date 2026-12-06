"""Questions the author left open, his prayers and his actions (what he'll do about a sermon), for `wol
questions` / `wol prayers` / `wol actions` and the MCP tools `open_questions` / `prayers` / `actions`
(docs/native-plan.md decisions 59 and 81; the newcomer walkthrough's ideas 22, 34 and 60;
docs/redesign.md "Questions and prayers, on any note").

Two kinds of each, as the Mac app lists them (native/WordsOfLife/Model/Questions.swift):

- typed: a line of a note's current words that starts with "?" (a question: the Today page's old
  rule), or with "Prayer:" (a prayer) or "Answered:" (an answered prayer), bold or not, as
  src/daily.ts and the app's Daily.prayers read them, or with "Action:" (an action). Once he answers one from a list, the app keeps
  a record of it (kind "typed": the note, the line's words, the answer), and it is no longer open,
  though the line stays in the note as he wrote it. An "Answered:" line is answered as written.
- ink: a place on a handwritten page marked with the drawing box's Question, Prayer or Action button
  (a tap, or a free-form loop drawn round the writing), or the lasso round the writing (kind "ink":
  the note, the drawing, the region in the drawing's units, the loop as [[x, y], ...] when it was
  marked with one, its words if read from the ink or written later, the answer). Listed while the
  note's current words still hold that drawing.

Each record's `purpose` is "question", "prayer" or "action"; a record from before prayers has none
and is a question. An action's answer is what he did about it (it's "done"). The app keeps the records in its archive's `question_study` section, which server.native
writes beside its copy of the study (question_study.json). Notes on Scripture come from the copy's
store; notes on books and the pages of sermons he heard from book_study and sermon_study
(server/booknotes.py).
"""
import re
from pathlib import Path
from server import booknotes
from server.drawings import references

FILE = 'question_study.json'
QUESTION = re.compile(r'^\s*(?:[-*]\s+)?\?\s*(.+)$')
PRAYER = re.compile(r'^\s*(?:[-*]\s+)?\**(prayer|answered)\s*:\**\s*(.+)$', re.I)
ACTION = re.compile(r'^\s*(?:[-*]\s+)?\**action\s*:\**\s*(.+)$', re.I)
PURPOSES = ('question', 'prayer', 'action')
UNLABELLED = {'question': 'A question marked on the handwriting', 'prayer': 'A prayer marked on the handwriting',
              'action': 'An action marked on the handwriting'}


def section(home):
    """The archive's question_study, as server.native wrote it beside the study (empty when none)."""
    return booknotes.read(Path(home) / FILE)


def fold(text):
    """A question's words as compared: case, curly quotes and spacing aside (the app's Questions.fold)."""
    text = text.lower().replace('’', "'").replace('‘', "'").replace('“', '"').replace('”', '"')
    return ' '.join(text.split())


def purpose_of(record):
    """A record's purpose: "prayer" or "action", or else a question (a record from before prayers has
    none)."""
    return record.get('purpose') if record.get('purpose') in PURPOSES else 'question'


def newest(rows):
    """One record per id, the newest of any copies two devices made."""
    found = {}
    for r in rows:
        if r.get('id') and (r['id'] not in found or (r.get('updated_at') or '') > (found[r['id']].get('updated_at') or '')):
            found[r['id']] = r
    return list(found.values())


def outline(record):
    """The loop drawn round an ink record, as [[x, y], ...] in the drawing's units ([] for a spot or a
    box, or a record from before loops)."""
    pairs = []
    for point in (record.get('outline') or '').split():
        try:
            x, y = (float(v) for v in point.split(','))
        except ValueError:
            return []
        pairs.append([x, y])
    return pairs if len(pairs) >= 3 else []


def typed_lines(body, purpose):
    """The note's typed questions, prayers or actions: (words, answered as written) for each line."""
    for line in body.splitlines():
        if purpose == 'question':
            m = QUESTION.match(line)
            if m and m[1].strip():
                yield m[1].strip(), False
        elif purpose == 'action':
            m = ACTION.match(line)
            if m and m[1].strip():
                yield m[1].strip(), False
        else:
            m = PRAYER.match(line)
            if m and m[2].strip():
                yield m[2].strip(), m[1].lower() == 'answered'


def is_answered(record, by_line=False):
    """Shared flag/legacy-line rule, matching native Prayers.isAnswered; no guessed timestamp."""
    record = record or {}
    return bool(record.get('prayer_state') == 'answered' or record.get('answered_at')
                or (not record.get('prayer_state') and by_line))


def items(notes, home, answered=False, purpose='question'):
    """The questions (or prayers, or actions) in `notes` (each a dict with id, body and how it reads,
    `reference`), typed and ink, open ones only unless `answered` (then answered ones too, with
    their answers; an action's: done, with what he did). Each row names its words under `purpose`
    ("question", "prayer" or "action")."""
    records = [r for r in newest(section(home).get('questions', [])) if not r.get('removed_at') and purpose_of(r) == purpose]
    typed = {(r.get('note_id'), fold(r.get('label') or '')): r for r in records if r.get('kind') == 'typed'}
    ink = [r for r in records if r.get('kind') == 'ink']
    found = []

    def add(row, record, by_line=False):
        row.update(is_answered=is_answered(record, by_line), prayer_state=(record or {}).get('prayer_state', ''),
                   prayer_answered_on=(record or {}).get('prayer_answered_on'))
        if row['is_answered']:
            if not answered:
                return
            row.update(answered_at=(record or {}).get('answered_at'), answer=(record or {}).get('answer') or '',
                       answer_note_id=(record or {}).get('answer_note_id'))
            if by_line:
                row['answered_line'] = True
        found.append(row)

    for n in notes:
        body = n.get('body') or ''
        for text, by_line in typed_lines(body, purpose):
            record = typed.get((n['id'], fold(text)))
            add({purpose: text, 'purpose': purpose, 'kind': 'typed', 'id': record['id'] if record else None, 'note_id': n['id'],
                 'reference': n['reference'], 'quote': n.get('quote', ''), 'key': n.get('key')}, record, by_line)
        drawings = references(body)
        for r in sorted(ink, key=lambda r: (r.get('y') or 0, r.get('x') or 0)):
            if r.get('drawing_id') not in drawings or (r.get('note_id') and r['note_id'] != n['id']):
                continue
            add({purpose: r.get('label') or UNLABELLED[purpose], 'purpose': purpose, 'kind': 'ink', 'id': r['id'], 'note_id': n['id'],
                 'reference': n['reference'], 'quote': n.get('quote', ''), 'drawing_id': r['drawing_id'],
                 'drawing': drawings.index(r['drawing_id']) + 1,
                 'label_origin': r.get('label_origin') or '', 'raw_label': r.get('raw_label') or '',
                 'label_suggestion': r.get('label_suggestion') or '', 'reading_version': r.get('reading_version') or 0,
                 'region': [r.get('x') or 0, r.get('y') or 0, r.get('width') or 0, r.get('height') or 0],
                 **({'outline': outline(r)} if outline(r) else {}),
                 'flagged_at': r.get('created_at'), 'key': n.get('key')}, r)
    return found


def questions(notes, home, answered=False):
    """The questions in `notes`: "?" lines and places flagged as questions on the handwriting."""
    return items(notes, home, answered, 'question')


def prayers(notes, home, answered=False):
    """The prayers in `notes`: "Prayer:" lines ("Answered:" ones with `answered`) and places marked as
    prayers on the handwriting."""
    return items(notes, home, answered, 'prayer')


def actions(notes, home, answered=False):
    """The actions in `notes`: "Action:" lines and places marked as actions on the handwriting (done
    ones, with what he did, with `answered`)."""
    return items(notes, home, answered, 'action')

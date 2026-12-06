"""Read-only manuscripts and sermon preparations from the native archive (lane w1-writing).

`manuscripts.json` and `sermon_prep.json` are the archive's own sections, written by server/native.py.
Each record's words are immutable revisions; the current words are the newest head (a revision no
other builds on or merges). Two heads mean two devices wrote: both are shown, nothing is chosen here.
"""
import json
import re
from pathlib import Path
from server.cli import Problem

MANUSCRIPTS = 'manuscripts.json'
PREPS = 'sermon_prep.json'
MARKER = re.compile(r'\[\^([A-Za-z0-9_-]{1,40})\]')
STEPS = ['text', 'exegesis', 'subject', 'complement', 'focus', 'exegetical', 'homiletical', 'illustrations', 'cut']
LABELS = {'text': 'First reading', 'exegesis': 'Exegesis notes', 'subject': 'Subject', 'complement': 'Complement',
          'focus': 'Fallen-condition focus', 'exegetical': 'Exegetical outline', 'homiletical': 'Homiletical outline',
          'illustrations': 'Illustrations', 'cut': 'Cut'}


def _read(home, name, keys):
    path = Path(home) / name
    if not path.exists():
        return dict(version=1, **{k: [] for k in keys})
    value = json.loads(path.read_text() or '{}')
    if not value:
        return dict(version=1, **{k: [] for k in keys})
    if not isinstance(value, dict) or value.get('version') != 1:
        raise Problem(f'Unsupported {name} version')
    for key in keys:
        rows = value.get(key)
        if not isinstance(rows, list) or any(not isinstance(r, dict) or not isinstance(r.get('id'), str) or not r['id'] for r in rows):
            raise Problem(f'{name} has invalid {key}')
    return value


def read_manuscripts(home):
    return _read(home, MANUSCRIPTS, ('manuscripts', 'revisions'))


def read_preps(home):
    return _read(home, PREPS, ('preps', 'revisions'))


def heads(rows):
    replaced = {r.get('parent_id') for r in rows if r.get('parent_id')}
    for r in rows:
        replaced.update(r.get('merges') or [])
    return sorted((r for r in rows if r['id'] not in replaced), key=lambda r: (r.get('created_at') or '', r['id']), reverse=True)


def source_text(f):
    if f.get('noteUID'):
        title, place = (f.get('noteTitle') or '').strip(), (f.get('notePlace') or '').strip()
        if title:
            return f'Your note “{title}”' + (f', {place}' if place else '')
        return 'Your note on ' + place if place else 'Your note'
    s = f.get('source') or {}
    anchor = s.get('anchor') or {}
    if s.get('kind', 'anchor') == 'anchor' and anchor and ':' not in (anchor.get('resource') or ''):
        ref = f"{anchor.get('book')} {anchor.get('chapter')}:{anchor.get('start')}"
        if anchor.get('end') and anchor.get('end') != anchor.get('start'):
            ref += f"–{anchor['end']}"
        bible = 'NASB95' if anchor.get('resource') == 'NASB95' else (s.get('title') or anchor.get('resource'))
        return f'{ref} ({bible})'
    return ', '.join(p for p in (s.get('author'), f"*{s['title']}*" if s.get('title') else '', s.get('place')) if p)


def as_markdown(body, footnotes):
    """The words with footnotes numbered 1, 2, 3… in reading order and their definitions at the end."""
    by_key = {f['key']: f for f in footnotes if isinstance(f, dict) and f.get('key')}
    order = []
    for key in MARKER.findall(body):
        if key in by_key and key not in order:
            order.append(key)
    strays = {k for k in MARKER.findall(body) if k not in by_key}
    numbers, n = {}, 1
    for key in order:
        while str(n) in strays:
            n += 1
        numbers[key] = str(n)
        n += 1
    text = MARKER.sub(lambda m: f'[^{numbers[m.group(1)]}]' if m.group(1) in numbers else m.group(0), body).strip('\n')
    if order:
        text += '\n\n' + '\n'.join(f'[^{numbers[k]}]: {source_text(by_key[k])}' for k in order)
    return text


def _find(rows, ref, what):
    exact = [r for r in rows if r['id'] == ref]
    if exact:
        return exact[0]
    named = [r for r in rows if (r.get('title') or r.get('display_title') or '').lower() == ref.lower()]
    if len(named) == 1:
        return named[0]
    raise Problem(f'No {what} “{ref}”' if not named else f'“{ref}” names more than one {what}; use its ID')


def manuscripts(home, manuscript=None, include_removed=False):
    archive = read_manuscripts(home)
    by_owner = {}
    for r in archive['revisions']:
        by_owner.setdefault(r.get('manuscript_id'), []).append(r)
    rows = [m for m in archive['manuscripts'] if include_removed or not m.get('deleted_at')]
    if manuscript is None:
        out = []
        for m in rows:
            h = heads(by_owner.get(m['id'], []))
            body = h[0]['body'] if h else ''
            out.append(dict(id=m['id'], title=m.get('title'), prep_id=m.get('prep_id'), deleted_at=m.get('deleted_at'),
                            words=len(body.split()), footnotes=len(h[0].get('footnotes') or []) if h else 0,
                            heads=len(h), written_at=h[0].get('created_at') if h else m.get('created_at')))
        return dict(manuscripts=sorted(out, key=lambda r: (r['written_at'] or '', r['id']), reverse=True))
    m = _find(archive['manuscripts'], manuscript, 'manuscript')
    h = heads(by_owner.get(m['id'], []))
    versions = [dict(head_id=r['id'], created_at=r.get('created_at'), device=r.get('device'), author=r.get('author'),
                     markdown=as_markdown(r.get('body') or '', r.get('footnotes') or []), footnotes=r.get('footnotes') or [])
                for r in h]
    return dict(id=m['id'], title=m.get('title'), prep_id=m.get('prep_id'), deleted_at=m.get('deleted_at'), tray=m.get('tray') or [],
                revisions=len(by_owner.get(m['id'], [])), heads=versions,
                markdown=versions[0]['markdown'] if versions else '', head_id=versions[0]['head_id'] if versions else None)


def preps(home, prep=None, include_removed=False):
    archive = read_preps(home)
    rows = [p for p in archive['preps'] if include_removed or not p.get('deleted_at')]
    if prep is None:
        return dict(preps=[dict(id=p['id'], title=p.get('display_title') or p.get('title'), passage=(p.get('passage') or {}).get('label'),
                                target_minutes=p.get('target_minutes', 0), deleted_at=p.get('deleted_at'), updated_at=p.get('updated_at'))
                           for p in sorted(rows, key=lambda p: (p.get('updated_at') or '', p['id']), reverse=True)])
    p = _find(archive['preps'], prep, 'sermon preparation')
    revisions = [r for r in archive['revisions'] if r.get('prep_id') == p['id']]
    steps = {}
    for step in STEPS:
        h = heads([r for r in revisions if r.get('step') == step])
        steps[step] = dict(label=LABELS[step], text=h[0]['text'] if h else '', head_id=h[0]['id'] if h else None,
                           heads=[dict(head_id=r['id'], text=r.get('text'), created_at=r.get('created_at'), device=r.get('device')) for r in h])
    script = None
    try:
        script = manuscripts(home, p.get('manuscript_id'), include_removed=True) if p.get('manuscript_id') else None
    except Problem:
        script = None
    return dict(id=p['id'], title=p.get('display_title') or p.get('title'), passage=p.get('passage'), target_minutes=p.get('target_minutes', 0),
                links=p.get('links') or [], deleted_at=p.get('deleted_at'), steps=steps, manuscript=script)


def show_manuscripts(result):
    if 'manuscripts' in result:
        return '\n'.join(f"{m['title']} ({m['words']} words, {m['footnotes']} footnotes; id {m['id']})"
                         + (' [Trash]' if m.get('deleted_at') else '') + (' [edited on two devices]' if m['heads'] > 1 else '')
                         for m in result['manuscripts']) or 'No manuscripts yet.'
    lines = [f"# {result['title']}", f"(id {result['id']}; current head {result['head_id']})"]
    if len(result['heads']) > 1:
        lines.append(f"Edited on two devices: {len(result['heads'])} versions are kept; the newest is shown.")
    return '\n'.join(lines + ['', result['markdown']])


def show_preps(result):
    if 'preps' in result:
        return '\n'.join(f"{p['title']} ({p.get('passage') or 'no passage'}; id {p['id']})" + (' [Trash]' if p.get('deleted_at') else '')
                         for p in result['preps']) or 'No sermon preparations yet.'
    lines = [f"# {result['title']}", f"(id {result['id']})"]
    for step in STEPS:
        s = result['steps'][step]
        if s['text']:
            lines += ['', f"## {s['label']} (head {s['head_id']})" + (' [two versions]' if len(s['heads']) > 1 else ''), s['text']]
    if result.get('manuscript') and result['manuscript'].get('markdown'):
        lines += ['', f"## Manuscript (id {result['manuscript']['id']}, head {result['manuscript']['head_id']})", result['manuscript']['markdown']]
    return '\n'.join(lines)

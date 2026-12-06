"""One-time, read-only Obsidian prayer parsing and reviewed native ops.

No study/vault defaults, database access, YAML execution or template evaluation.
The native side owns all mutations; docs/prayer/import-ops.md is its contract.
"""
import hashlib
import json
import os
import re
import subprocess
import tempfile
import unicodedata
import uuid
from collections import Counter, defaultdict
from datetime import date
from pathlib import Path, PurePosixPath

NAMESPACE = 'words-of-life/prayer-import/v1'
REQUEST_ROOTS = ('Prayer/Requests', 'Personal Area/Spiritual Fitness/Prayer/Requests')
ROOTS = (*REQUEST_ROOTS, 'Journals')
WEEKDAYS = ('Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday')
CATEGORIES = ('family', 'church', 'world', 'personal')
MOST = 500
IDENTITY_FIELDS = frozenset(('sourcePath', 'fragmentKey', 'label', 'name', 'personName',
                             'personUID', 'uid', 'recordUID', 'prayerUID', 'candidateUID', 'dealKey', 'folder'))


def nfc(value):
    return unicodedata.normalize('NFC', value)


def identity_values(value):
    """Canonical identities; source writing and verbatim fence text stay untouched."""
    if isinstance(value, dict):
        return {k: nfc(v) if k in IDENTITY_FIELDS and isinstance(v, str) else identity_values(v)
                for k, v in value.items()}
    if isinstance(value, list):
        return [identity_values(v) for v in value]
    return value


def canonical(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':'))


def digest(value):
    # A label's composition inside a verbatim fence must not turn a replay into an edit.
    return hashlib.sha256(nfc(canonical(value)).encode('utf-8')).hexdigest()


def source_uid(namespace, path):
    return 'obsidian-' + hashlib.sha256((nfc(namespace) + '\0' + nfc(path)).encode('utf-8')).hexdigest()


def relative_path(value, roots=ROOTS):
    """Normalize separators and NFC, rejecting traversal, absolute paths and other collections."""
    if not isinstance(value, str) or not value or '\0' in value:
        raise ValueError('A source path must be nonempty vault-relative text')
    value = nfc(value).replace('\\', '/')
    if value.startswith('/') or re.match(r'^[A-Za-z]:', value) or '..' in value.split('/'):
        raise ValueError(f'Unsafe source path: {value}')
    value = PurePosixPath(value).as_posix()
    if not any(value == root or value.startswith(root + '/') for root in roots):
        raise ValueError(f'Outside the prayer import roots: {value}')
    return value


def scoped_files(vault, folder):
    """Walk only one permitted root; check links before following them or opening files."""
    root = vault / folder
    if not root.exists() and not root.is_symlink():
        return
    # The boundary is lexical: a symlink at a root or in its parents cannot widen it.
    boundary = root.absolute()

    def walk(path, ancestors):
        target = path.resolve(strict=True)
        if not target.is_relative_to(boundary):
            raise ValueError(f'Symlink leaves {folder}: {path.relative_to(vault)}')
        if target.is_dir():
            if target in ancestors:
                raise ValueError(f'Symlink cycle: {path.relative_to(vault)}')
            for child in sorted(path.iterdir()):
                if child.is_symlink() and not child.resolve(strict=True).is_relative_to(boundary):
                    raise ValueError(f'Symlink leaves {folder}: {child.relative_to(vault)}')
                if not child.name.startswith('.'):
                    yield from walk(child, ancestors | {target})
        elif target.is_file() and path.suffix.lower() == '.md':
            yield path

    yield from walk(root, set())


def scalar(value):
    """Small inert scalar grammar used by Ebenezer, not a general YAML interpreter."""
    value = value.strip()
    quote, escaped = None, False
    for i, char in enumerate(value):
        if escaped:
            escaped = False
        elif quote:
            if char == '\\' and quote == '"':
                escaped = True
            elif char == quote:
                quote = None
        elif char in ('"', "'"):
            quote = char
        elif char == '#' and (i == 0 or value[i - 1].isspace()):
            value = value[:i].rstrip()
            break
    if value.startswith('"'):
        try:
            found = json.loads(value)
            if isinstance(found, str):
                return found
        except ValueError:
            pass
    if len(value) >= 2 and value[0] == value[-1] == "'":
        return value[1:-1].replace("''", "'")
    return value


def frontmatter(text):
    lines = text.splitlines(keepends=True)
    fields = defaultdict(list)
    if not lines or lines[0].strip() != '---':
        return fields, text
    end = next((i for i in range(1, len(lines)) if lines[i].strip() == '---'), None)
    if end is None:
        raise ValueError('Unclosed request frontmatter')
    for line in lines[1:end]:
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        m = re.match(r'^([\w-]+):\s*(.*?)\s*$', line)
        if not m:
            raise ValueError('Unsupported request frontmatter; expected scalar key: value')
        fields[m[1]].append(scalar(m[2]))
    return fields, ''.join(lines[end + 1:])


def field(fields, key, default=''):
    values = list(dict.fromkeys(fields.get(key, [])))
    if len(values) > 1:
        raise ValueError(f'Conflicting {key} values')
    return values[0] if values else default


def name_candidate(title):
    title = nfc(title)
    if re.match(r'^Me(?:\s*[-–—]|\s|$)', title, re.I):
        return 'Me-'
    prefix = re.split(r'\s*[-–—]\s*', title, maxsplit=1)[0].strip()
    return prefix if prefix != title else title.split()[0]


def sections(text):
    """Separate human request writing, updates and answer; code fences stay inert."""
    parts = {'body': [], 'updates': [], 'answer': []}
    section, fence = 'body', None
    for line in text.splitlines():
        m = re.match(r'^\s*(`{3,}|~{3,})', line)
        if m:
            if fence is None:
                fence = m[1]
            elif m[1][0] == fence[0] and len(m[1]) >= len(fence):
                fence = None
        if fence is None:
            heading = re.fullmatch(r'##\s+(Updates|Answer)\s*', line, re.I)
            if heading:
                section = heading[1].lower()
                continue
            if section == 'body' and not any(s.strip() for s in parts['body']) and re.match(r'^#\s+', line):
                continue
        parts[section].append(line)
    return {key: '\n'.join(lines).strip() for key, lines in parts.items()}


def updates(text):
    """Dated plugin lines and dated subheadings, preserving paragraphs under a heading."""
    found, current = [], None
    for line in text.splitlines():
        if not line.strip():
            if current:
                current['lines'].append(line)
            continue
        m = re.match(r'^\s*(?:[-*]\s+|#{1,6}\s+)?(?:\*\*)?(\d{4}-\d{2}-\d{2})(?:\*\*)?\s*(?:[—–:-]\s*)?(.*)$', line)
        if m:
            current = {'rawDate': m[1], 'lines': [m[2]] if m[2] else []}
            found.append(current)
        elif current:
            current['lines'].append(line)
        else:
            current = {'rawDate': '', 'lines': [line]}
            found.append(current)
    return [dict(rawDate=r['rawDate'], text='\n'.join(r['lines']).strip()) for r in found
            if '\n'.join(r['lines']).strip()]


class PrayerBlockError(ValueError):
    def __init__(self, line, reason, block=None):
        self.line, self.reason, self.block = line, reason, block
        super().__init__(f'Prayer block line {line}: {reason}')


def prayer_fences(path):
    """Stream journals; retain only prayer fences, never their general prose/inline fields."""
    fence, selected, block, lines = None, False, 0, []
    with path.open('r', encoding='utf-8') as stream:
        for line in stream:
            if fence is None:
                m = re.match(r'^ {0,3}(`{3,}|~{3,})([^\n]*)\s*$', line)
                if m:
                    fence = m[1]
                    selected = fence[0] == '`' and m[2].strip() == 'prayer'
                    if selected:
                        block += 1
                        lines = []
            elif re.fullmatch(r' {0,3}' + re.escape(fence[0]) + '{' + str(len(fence)) + r',}\s*', line):
                if selected:
                    yield block, ''.join(lines)
                fence, selected = None, False
            elif selected:
                lines.append(line)
    if selected:
        raise PrayerBlockError(len(lines) + 1, 'Unclosed prayer fence; expected a closing fence', block)


def inline_list(value):
    if not value.startswith('[') or not value.endswith(']'):
        raise ValueError('A hand must be a dash list or a bracketed list')
    # Split only outside quotes and wikilinks: commas can be part of a title.
    items, start, quote, depth, escaped = [], 1, None, 0, False
    for i, char in enumerate(value[1:-1], 1):
        if escaped:
            escaped = False
        elif quote:
            if char == '\\' and quote == '"':
                escaped = True
            elif char == quote:
                quote = None
        elif char in ('"', "'"):
            quote = char
        elif char == '[':
            depth += 1
        elif char == ']':
            depth -= 1
        elif char == ',' and depth == 0:
            items.append(scalar(value[start:i]))
            start = i + 1
    if quote or depth:
        raise ValueError('Unclosed quote or link in hand list')
    items.append(scalar(value[start:-1]))
    return [item for item in items if item]


def hand_block(text):
    config, config_lines, lists, active = {}, {}, [], None
    for number, line in enumerate(text.splitlines(), 1):
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        key = re.match(r'^([\w-]+):\s*(.*?)\s*$', line.strip())
        bare_mode = line.strip().casefold()
        if key or bare_mode in ('verse', 'hand'):
            name, raw = key.groups() if key else ('mode', bare_mode)
            active = None
            if name == 'hand':
                active = []
                lists.append(active)
                if raw.strip():
                    try:
                        active.extend(inline_list(raw.strip()))
                    except ValueError as error:
                        raise PrayerBlockError(number, str(error)) from None
            else:
                value = scalar(raw)
                if name in ('mode', 'view'):
                    value = value.casefold()
                if name in config and config[name] != value:
                    raise PrayerBlockError(number, f'Conflicting prayer block {name}')
                config[name] = value
                config_lines[name] = number
        elif item := re.match(r'^\s*-\s+(.*?)\s*$', line):
            if active is None:
                raise PrayerBlockError(number, 'Dash item without an active hand list')
            value = scalar(item[1])
            if value:
                active.append(value)
        else:
            reason = ('Unknown bare word; expected verse or hand' if re.fullmatch(r'[\w-]+', line.strip())
                      else 'Unsupported prayer block line; expected key: value, verse, hand or a hand list item')
            raise PrayerBlockError(number, reason)
    mode = config.get('mode', config.get('view', 'hand'))
    if mode == 'verse':
        return None
    if mode != 'hand':
        raise PrayerBlockError(config_lines.get('mode', config_lines.get('view', 1)),
                               'Unknown prayer block mode; expected verse or hand')
    folder = config.get('folder', REQUEST_ROOTS[0]).rstrip('/')
    try:
        folder = relative_path(folder, REQUEST_ROOTS)
    except ValueError:
        raise PrayerBlockError(config_lines.get('folder', 1),
                               'Outside the prayer import roots or unsafe prayer block folder') from None
    return folder, lists


def iso_day(value):
    if re.fullmatch(r'\d{4}-\d{2}-\d{2}', value or ''):
        try:
            return date.fromisoformat(value).isoformat()
        except ValueError:
            pass
    return None


class Review:
    def __init__(self, dates=None):
        if dates is not None and (not isinstance(dates, dict) or not isinstance(dates.get('dates'), list)):
            raise ValueError('dates.json must be an object with a dates list')
        for row in (dates or {}).get('dates', []):
            if not isinstance(row, dict) or not isinstance(row.get('field'), str) or 'raw' not in row:
                raise ValueError('Each date decision needs sourcePath, field, raw and choice')
            relative_path(row.get('sourcePath'))
        self.old = {(relative_path(r['sourcePath']), nfc(r['field'])): r for r in (dates or {}).get('dates', [])}
        if len(self.old) != len((dates or {}).get('dates', [])):
            raise ValueError('Duplicate date decisions for the same source and field')
        self.dates, self.pending = [], []

    def day(self, path, key, values, schedule=False, required=False):
        path, key = relative_path(path), nfc(key)
        values = list(dict.fromkeys(v for v in values if v not in ('', 'null', '~')))
        raw = values[0] if len(values) == 1 else values
        value = values[0] if len(values) == 1 else ''
        valid = iso_day(value)
        if schedule:
            valid = valid or next((d for d in WEEKDAYS if d.casefold() == value.casefold()), None)
        if valid:
            return valid
        if not values and not required:
            return None
        old = self.old.get((path, key), {})
        choice = old.get('choice') if old.get('raw') == raw else None
        entry = dict(sourcePath=path, field=key, raw=raw, choice=choice)
        self.dates.append(entry)
        if choice == '' and not required:
            return None
        chosen = iso_day(choice) if isinstance(choice, str) else None
        if schedule and isinstance(choice, str):
            chosen = chosen or next((d for d in WEEKDAYS if d.casefold() == choice.casefold()), None)
        if chosen:
            return chosen
        self.pending.append(f'{path}: choose {key} in dates.json')
        return None


def checked_aliases(names):
    if names is not None and (not isinstance(names, dict) or not isinstance(names.get('names', []), list)):
        raise ValueError('names.json must be an object with a names list')
    aliases = (names or {}).get('requestPathAliases', {})
    if not isinstance(aliases, dict):
        raise ValueError('requestPathAliases must be an object')
    normalized = {}
    for path, target in aliases.items():
        path, target = relative_path(path, REQUEST_ROOTS), relative_path(target, REQUEST_ROOTS)
        if not path.endswith('.md') or not target.endswith('.md'):
            raise ValueError('Request path aliases must name .md files')
        if path == target:
            continue  # Composition-only renames already have the same identity.
        if path in normalized and normalized[path] != target:
            raise ValueError(f'Conflicting request path aliases: {path}')
        normalized[path] = target
    aliases = normalized
    if any(not p.endswith('.md') for pair in aliases.items() for p in pair):
        raise ValueError('Request path aliases must name .md files')
    for path in aliases:
        original_path(path, aliases)
    return aliases


def original_path(path, aliases):
    path = nfc(path)
    seen = set()
    while path in aliases:
        if path in seen:
            raise ValueError(f'Cycle in requestPathAliases: {path}')
        seen.add(path)
        path = aliases[path]
    return path


def reviewed_names(requests, old, aliases):
    """Retain decisions by NFC path (including rename aliases), never title substrings."""
    old_rows = (old or {}).get('names', [])
    for row in old_rows:
        if not isinstance(row, dict) or not isinstance(row.get('paths'), list) or not isinstance(row.get('name'), str):
            raise ValueError('Each name decision needs a name and a paths list')
    old_rows = [dict(identity_values(row), paths=list(dict.fromkeys(relative_path(p, REQUEST_ROOTS)
                                                                  for p in row['paths']))) for row in old_rows]
    for row in old_rows:
        person_uid = row.get('personUID')
        if person_uid is not None:
            if not isinstance(person_uid, str) or not re.fullmatch(r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}', person_uid):
                raise ValueError('A reviewed personUID must be a canonical UUID')
            row['personUID'] = str(uuid.UUID(person_uid))
    rows, pending = [], []
    for request in requests:
        path, candidate = request['path'], request['name']
        matches = [r for r in old_rows if any(original_path(relative_path(p, REQUEST_ROOTS), aliases) == request['identityPath']
                                             for p in r.get('paths', []))]
        if len(matches) > 1:
            raise ValueError(f'Multiple name decisions for {path}')
        decision = matches[0] if matches else {}
        kind = decision.get('kind')
        person_uid, person_name = decision.get('personUID'), decision.get('personName')
        if kind not in ('person', 'self', 'topic'):
            pending.append(f'{path}: choose {candidate} in names.json')
        if person_name is not None and not isinstance(person_name, str):
            raise ValueError(f'Invalid personName for {path}')
        subject = dict(kind=kind, personUID=person_uid if kind == 'person' else None,
                       personName=(person_name or candidate) if kind == 'person' else None)
        request['subject'] = subject
        row = next((r for r in rows if r['name'] == candidate and all(r.get(k) == v for k, v in subject.items())), None)
        if row is None:
            row = dict(name=candidate, paths=[], **subject)
            rows.append(row)
        row['paths'].append(path)
    # Keep decisions for temporarily absent files. Restoring an unchanged source
    # must not lose its reviewed identity; these rows never create a request.
    identities = {r['identityPath'] for r in requests}
    for old_row in old_rows:
        absent = [p for p in old_row['paths'] if original_path(relative_path(p, REQUEST_ROOTS), aliases) not in identities]
        if absent:
            rows.append(dict(old_row, paths=absent))
    return dict(version=1, names=rows, requestPathAliases=aliases), pending


def entry_target(title):
    value = nfc(title).strip()
    if value.startswith('[[') and value.endswith(']]'):
        value = value[2:-2].split('|', 1)[0].split('#', 1)[0]
    return value[:-3] if value.endswith('.md') else value


def resolve_entry(title, folder, paths, basenames):
    value = entry_target(title).replace('\\', '/')
    if '..' in value.split('/') or value.startswith('/'):
        return None
    # A fully qualified historical path or the fence's explicit folder wins.
    qualified = value + '.md'
    if '/' in value and qualified in paths:
        return paths[qualified]
    candidate = folder + '/' + qualified
    if candidate in paths:
        return paths[candidate]
    options = basenames.get(value, set())
    return next(iter(options)) if len(options) == 1 else None


def old_folder_entry(entry):
    target = entry_target(entry['label']).replace('\\', '/')
    if any(target.startswith(root + '/') for root in REQUEST_ROOTS):
        return target.startswith(REQUEST_ROOTS[1] + '/')
    return entry['folder'].startswith(REQUEST_ROOTS[1])


def scan(vault, names=None, dates=None):
    vault = Path(vault).expanduser().resolve(strict=True)
    if not vault.is_dir():
        raise ValueError('--vault must be a directory')
    aliases, review = checked_aliases(names), Review(dates)
    requests, errors = [], []
    for root in REQUEST_ROOTS:
        for file in scoped_files(vault, root):
            path = relative_path(file.relative_to(vault).as_posix())
            fields, writing = frontmatter(file.read_text(encoding='utf-8'))
            kind = field(fields, 'type', 'prayer')
            if kind not in ('prayer', 'monument'):
                raise ValueError(f'{path}: unknown request type {kind}')
            parts = sections(writing)
            title = nfc(file.stem)
            identity = original_path(path, aliases)
            uid = source_uid(NAMESPACE, identity)
            if any(r['uid'] == uid for r in requests):
                raise ValueError(f'Two source files claim one request identity: {path}')
            status = 'answered' if kind == 'monument' else field(fields, 'status', 'active')
            category, priority = field(fields, 'category', 'personal'), field(fields, 'priority', 'normal')
            for key, value, options in (('status', status, ('active', 'resting', 'answered')),
                                        ('category', category, CATEGORIES), ('priority', priority, ('low', 'normal', 'high'))):
                if value not in options:
                    errors.append(f'{path}: unsupported {key}: {value}')
            answer_dates = re.findall(r'\*\*Answered (\d{4}-\d{2}-\d{2})\*\*', parts['answer'])
            request = dict(path=path, identityPath=identity, uid=uid, name=name_candidate(title),
                           # Ebenezer lets a request be its title alone; the app requires writing,
                           # and for such a request the prayer's words are the title.
                           label=title, body=parts['body'] if parts['body'].strip() else title,
                           category=category, priority=priority,
                           prayOn=review.day(path, 'pray_on', fields.get('pray_on', []), schedule=True),
                           created=review.day(path, 'created', fields.get('created', [])), status=status,
                           answeredOn=review.day(path, 'answered', fields.get('answered', []) + answer_dates),
                           answer=parts['answer'], isMonument=kind == 'monument', dealKey=PurePosixPath(identity).stem,
                           lastPrayed=review.day(path, 'last_prayed', fields.get('last_prayed', [])), updates=[])
            day_ordinals = Counter()
            for i, update in enumerate(updates(parts['updates']), 1):
                on = review.day(path, f'update/{i:04d}/on', [update['rawDate'] or update['text']], required=True)
                day_ordinals[on] += 1
                request['updates'].append(dict(on=on, text=update['text'], key=f'update/{on}/{day_ordinals[on]:04d}'))
            requests.append(request)
    names_out, pending_names = reviewed_names(requests, names, aliases)
    paths, basenames = {}, defaultdict(set)
    for request in requests:
        for path in {request['path'], request['identityPath']} | {p for p in aliases if original_path(p, aliases) == request['identityPath']}:
            paths[path] = request['uid']
            basenames[PurePosixPath(path).stem].add(request['uid'])
    days, block_errors = {}, []
    for file in scoped_files(vault, 'Journals'):
        path = relative_path(file.relative_to(vault).as_posix())
        selected = []
        try:
            for block, text in prayer_fences(file):
                try:
                    parsed = hand_block(text)
                except PrayerBlockError as error:
                    block_errors.append(dict(sourcePath=path, block=block, line=error.line, reason=error.reason))
                    continue
                if parsed is not None:
                    selected.append((block, text, *parsed))
        except PrayerBlockError as error:
            block_errors.append(dict(sourcePath=path, block=error.block, line=error.line, reason=error.reason))
        if not selected:
            continue
        title = nfc(file.stem)
        stamp = re.match(r'^(\d{4}-\d{2}-\d{2})(?:$|\s)', title)
        on = review.day(path, 'journalDay', [stamp[1] if stamp else title], required=True)
        if not on:
            continue
        day = days.setdefault(on, dict(on=on, path=path, entries=[], rawEntries=[], blocks=[]))
        for block, text, folder, lists in selected:
            day['blocks'].append(dict(sourcePath=path, block=block, text=text))
            for li, items in enumerate(lists, 1):
                for position, title in enumerate(items, 1):
                    title = nfc(title)
                    uid = resolve_entry(title, folder, paths, basenames)
                    day['rawEntries'].append(dict(prayerUID=uid, label=title, sourcePath=path,
                                                  block=block, list=li, position=position, folder=folder))
                    if not any((e['prayerUID'] == uid if uid else e['prayerUID'] is None and e['label'] == title)
                               for e in day['entries']):
                        day['entries'].append(dict(prayerUID=uid, label=title))
    counts = dict(requests=len(requests), byStatus=dict(Counter(r['status'] for r in requests)),
                  byCategory=dict(Counter(r['category'] for r in requests)),
                  monuments=sum(r['isMonument'] for r in requests), updates=sum(len(r['updates']) for r in requests),
                  answers=sum(bool(r['answer']) for r in requests),
                  journalDays=len(days), handItems=sum(len(d['rawEntries']) for d in days.values()),
                  displayItems=sum(len(d['entries']) for d in days.values()),
                  unresolvedItems=sum(e['prayerUID'] is None for d in days.values() for e in d['rawEntries']),
                  oldFolderItems=sum(old_folder_entry(e) for d in days.values() for e in d['rawEntries']),
                  oldFolderRequests=sum(r['path'].startswith(REQUEST_ROOTS[1] + '/') for r in requests),
                  unresolvedBlocks=len(block_errors))
    block_lists = [hand_block(b['text'])[1] for d in days.values() for b in d['blocks']]
    counts.update(handBlocks=len(block_lists), repeatedHandBlocks=sum(len(lists) > 1 for lists in block_lists),
                  emptyHandBlocks=sum(not any(lists) for lists in block_lists))
    duplicates = [sorted(p for p in paths if PurePosixPath(p).stem == name) for name, uids in basenames.items() if len(uids) > 1]
    errors.extend(f"{e['sourcePath']}: block {e['block']}, line {e['line']}: {e['reason']}" for e in block_errors)
    return dict(vault=vault, requests=requests, days=list(days.values()), names=names_out,
                dates=dict(version=1, dates=review.dates), pending=pending_names + review.pending + errors,
                counts=counts, duplicates=duplicates, blockErrors=block_errors)


def import_pair(op, path, key):
    op, path, key = identity_values(op), relative_path(path), nfc(key)
    content_hash = digest(op)
    source = dict(sourcePath=path, fragmentKey=key, contentHash=content_hash)
    return [dict(op, source=source), dict(op='recordImportItem', **source, recordUID=op['uid'])]


def planned_pairs(scanned):
    pairs = []
    for r in scanned['requests']:
        keys = ('uid', 'label', 'body', 'category', 'priority', 'prayOn', 'created', 'status',
                'answeredOn', 'answer', 'isMonument', 'dealKey', 'subject')
        pairs.append(import_pair(dict(op='importPrayer', **{k: r[k] for k in keys}), r['path'], 'request'))
    for r in scanned['requests']:
        for update in r['updates']:
            key = update['key']
            pairs.append(import_pair(dict(op='importPrayerUpdate', uid=source_uid(r['uid'], key),
                                           prayerUID=r['uid'], on=update['on'], text=update['text']), r['path'], key))
        if r['lastPrayed']:
            key = 'last_prayed/' + r['lastPrayed']
            pairs.append(import_pair(dict(op='importPrayerEvent', uid=f"prayed/{r['uid']}/{r['lastPrayed']}", prayerUID=r['uid'],
                                           on=r['lastPrayed'], evidence='imported'), r['path'], key))
    for day in scanned['days']:
        key = 'hand/' + day['on']
        uid = source_uid(source_uid(NAMESPACE, day['path']), key)
        # The reviewed journal hand is official at cut-over, even if a device
        # already dealt that day. This sorts before the dealer's UUID candidates.
        pairs.append(import_pair(dict(op='importPrayerHand', uid=uid, on=day['on'], candidateUID='0/imported/' + uid,
                                       sourceKind='imported', algorithmVersion=1, entries=day['entries'],
                                       rawEntries=day['rawEntries'], blocks=day['blocks']), day['path'], key))
    return pairs


def safe_output(vault, out):
    out = Path(out).expanduser().resolve()
    if out.is_relative_to(vault):
        raise ValueError('--out must be outside the vault; the importer never writes into it')
    out.mkdir(parents=True, exist_ok=True)
    return out


def load_json(path, default=None):
    path = Path(path)
    if path.is_symlink():
        raise ValueError(f'Review/receipt file must not be a symlink: {path.name}')
    return json.loads(path.read_text(encoding='utf-8')) if path.exists() else default


def write_json(path, value):
    write_text(path, json.dumps(value, ensure_ascii=False, indent=2) + '\n')


def write_text(path, text):
    if path.is_symlink():
        raise ValueError(f'Output file must not be a symlink: {path.name}')
    fd, hidden = tempfile.mkstemp(prefix='.' + path.name, dir=path.parent)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as stream:
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(hidden, path)
    finally:
        if os.path.exists(hidden):
            os.unlink(hidden)


def state_key(path, fragment):
    return nfc(path) + '\0' + nfc(fragment)


def receipt_state(out):
    state = load_json(out / 'receipts.json', dict(version=1, namespace=NAMESPACE, confirmed={}, items={}, records={}))
    if not isinstance(state, dict):
        raise ValueError('Malformed receipts')
    if state.get('version') != 1 or state.get('namespace') != NAMESPACE:
        raise ValueError('Wrong receipt version or import namespace')
    state.setdefault('records', {})
    state.setdefault('history', {})
    if any(not isinstance(state.get(k), dict) for k in ('confirmed', 'items', 'records', 'history')):
        raise ValueError('Malformed receipts')
    for collection in ('items', 'records'):
        normalized = {}
        for key, row in state[collection].items():
            key, row = nfc(key), identity_values(row)
            if key in normalized and normalized[key] != row:
                raise ValueError(f'Conflicting NFC receipt identity in {collection}')
            normalized[key] = row
        state[collection] = normalized
    return state


def accepted_versions(state, uid):
    rows = dict(state.get('history', {}).get(uid, {}))
    for row in list(state['items'].values()) + list(state['records'].values()):
        if row.get('recordUID') == uid:
            rows.setdefault(row['contentHash'], row)
    return rows


def reconcile_native_receipts(out, names, receipts):
    """The native store is the durable authority when a review closes or local state is lost.

    Alias repair is not a new acceptance: use the earliest receipt of each accepted hash.
    No study data is mutated, and only this explicitly selected review directory is written.
    """
    state = receipt_state(Path(out))
    groups = defaultdict(dict)
    for row in receipts:
        if not isinstance(row, dict) or not all(isinstance(row.get(k), str) for k in ('recordUID', 'sourcePath', 'fragmentKey', 'contentHash')) or type(row.get('acceptedAt')) not in (int, float):
            raise ValueError('Malformed native import receipt')
        uid, hash_ = row['recordUID'], row['contentHash']
        if hash_ not in groups[uid] or row['acceptedAt'] < groups[uid][hash_]['acceptedAt']:
            groups[uid][hash_] = row
    for uid, versions in groups.items():
        state['history'][uid] = versions
        current = max(versions.values(), key=lambda r: (r['acceptedAt'], r['contentHash']))
        state['records'][uid] = current
    for row in receipts:
        current = state['records'][row['recordUID']]
        identity = original_path(row['sourcePath'], names.get('requestPathAliases', {}))
        state['items'][state_key(identity, row['fragmentKey'])] = dict(current, sourcePath=row['sourcePath'])
    write_json(Path(out) / 'receipts.json', state)
    return state


def batches(scanned, state):
    pending, revisions, skipped = [], [], 0
    pairs, reconciliations = reconcile_update_pairs(planned_pairs(scanned), scanned, state)
    revisions.extend(reconciliations)
    for pair in pairs:
        if len(pair) == 1:
            if digest(pair[0]) not in state['confirmed']:
                pending.append(pair)
            continue
        record = pair[1]
        identity = original_path(record['sourcePath'], scanned['names']['requestPathAliases'])
        imported = state['items'].get(state_key(identity, record['fragmentKey']))
        previous = state['records'].get(record['recordUID']) or imported
        if previous and previous['contentHash'] != record['contentHash'] and record['contentHash'] in accepted_versions(state, record['recordUID']):
            skipped += 1
            continue
        if imported and previous['contentHash'] == imported['contentHash'] == record['contentHash']:
            skipped += 1
            continue
        if previous and previous['contentHash'] != record['contentHash']:
            revisions.append(dict(sourcePath=record['sourcePath'], fragmentKey=record['fragmentKey'],
                                  recordUID=record['recordUID'], previousHash=previous['contentHash'],
                                  contentHash=record['contentHash'], ops=pair))
            continue
        # A rename changes the op fingerprint but not an already accepted mutation.
        candidates = pair[1:] if previous else pair
        remaining = [op for op in candidates if digest(op) not in state['confirmed']]
        if remaining:
            pending.append(remaining)
        else:
            skipped += 1
    files, current = [], []
    for pair in pending:
        if len(current) + len(pair) > MOST:
            files.append(current)
            current = []
        current.extend(pair)
    if current:
        files.append(current)
    return files, revisions, skipped


def reconcile_update_pairs(pairs, scanned, state):
    """Match accepted payloads before assigning new ordinals within a day."""
    accepted = {r['recordUID']: r for r in state['items'].values()}
    accepted.update(state['records'])
    aliases = scanned['names']['requestPathAliases']
    groups = defaultdict(list)
    for pair in pairs:
        op = pair[0]
        if op['op'] == 'importPrayerUpdate':
            groups[(op['prayerUID'], op['on'])].append(pair)
    replacements, held, reviewed_ops = {}, [], []
    for request in scanned['requests']:
        for row in accepted.values():
            match = re.fullmatch(r'update/(\d{4}-\d{2}-\d{2})/\d{4,}', row.get('fragmentKey', ''))
            if match and original_path(row['sourcePath'], aliases) == original_path(request['path'], aliases):
                groups.setdefault((request['uid'], match[1]), [])
    for (parent, on), group in groups.items():
        path = group[0][1]['sourcePath'] if group else next(r['path'] for r in scanned['requests'] if r['uid'] == parent)
        identity = original_path(path, aliases)
        prefix = f'update/{on}/'
        previous = {r['fragmentKey']: r for r in accepted.values()
                    if r['fragmentKey'].startswith(prefix) and r['fragmentKey'][len(prefix):].isdigit()
                    and original_path(r['sourcePath'], aliases) == identity
                    and r['recordUID'] == source_uid(parent, r['fragmentKey'])}
        remaining, assigned = list(range(len(group))), {}
        for key, record in sorted(previous.items()):
            uid = record['recordUID']
            match = None
            # Hash the current writing with the accepted UID, ignoring its present position.
            for i in remaining:
                payload = {k: v for k, v in group[i][0].items() if k != 'source'}
                if digest(dict(payload, uid=uid)) in accepted_versions(state, uid):
                    match = i
                    break
            if match is not None:
                assigned[match] = key
                remaining.remove(match)
        if len(assigned) != len(previous):
            # An edit/removal cannot be distinguished safely from a new update.
            # Hold the entire day so an old update cannot be imported under a new UID.
            candidate = dict(sourcePath=path, fragmentKey=f'updates/{on}', recordUID=parent,
                             reason='reconcile-day-updates', on=on,
                             previousItems=[previous[k] for k in sorted(previous)],
                             updates=[dict(on=pair[0]['on'], text=pair[0]['text']) for pair in group])
            candidate['reviewHash'] = digest(candidate)
            decision = next((r for r in scanned.get('updateReview', []) if isinstance(r, dict) and
                             r.get('reviewHash') == candidate['reviewHash']), None)
            choices = decision.get('choices') if decision else None
            if not isinstance(choices, list) or {r.get('recordUID') for r in choices if isinstance(r, dict)} != {r['recordUID'] for r in previous.values()} or len(choices) != len(previous):
                held.append(candidate)
                for pair in group:
                    replacements[id(pair)] = None
                continue
            positions = [r.get('position') for r in choices if r.get('position') is not None]
            if any(type(p) is not int or not 1 <= p <= len(group) for p in positions) or len(set(positions)) != len(positions):
                raise ValueError('Every reviewed update occurrence needs a distinct current position or explicit removal')
            by_uid = {r['recordUID']: r for r in previous.values()}
            remaining = list(range(len(group)))
            assigned = {}
            for choice in choices:
                record = by_uid[choice['recordUID']]
                position = choice.get('position')
                if position is None:
                    reviewed_ops.append([dict(op='prayer', action='removeUpdate', prayer=parent,
                                              update=record.get('versionUID', record['recordUID']))])
                    continue
                i = position - 1
                assigned[i] = record['fragmentKey']
                remaining.remove(i)
                payload = {k: v for k, v in group[i][0].items() if k != 'source'}
                pair = import_pair(dict(payload, uid=record['recordUID']), path, record['fragmentKey'])
                if pair[1]['contentHash'] not in accepted_versions(state, record['recordUID']):
                    reviewed_ops.append([dict(op='acceptPrayerImport', payload=pair[0], previousHash=record['contentHash'])])
                    replacements[id(group[i])] = None
            # Reviewed unchanged occurrences flow through normal replay; edited ones have
            # explicit acceptance ops above. New occurrences are assigned after all old IDs.

        ordinal = max((int(k[len(prefix):]) for k in previous), default=0)
        for i in remaining:
            ordinal += 1
            assigned[i] = f'{prefix}{ordinal:04d}'
        for i, pair in enumerate(group):
            if id(pair) in replacements and replacements[id(pair)] is None:
                continue
            key = assigned[i]
            payload = {k: v for k, v in pair[0].items() if k != 'source'}
            replacements[id(pair)] = import_pair(dict(payload, uid=source_uid(parent, key)), path, key)
    return [replacements.get(id(pair), pair) for pair in pairs if replacements.get(id(pair), pair) is not None] + reviewed_ops, held


def report_text(scanned, revisions=(), skipped=0, batch_count=0):
    c = scanned['counts']
    lines = ['# Prayer import review', '', 'Read-only sources; no hand is evidence of praying.', '',
             f"- Requests: {c['requests']}", f"- Requests by status: {canonical(c['byStatus'])}",
             f"- Requests by category: {canonical(c['byCategory'])}"]
    for label, key in (('Monuments', 'monuments'), ('Updates', 'updates'), ('Answers (stories)', 'answers'),
                       ('Journal days', 'journalDays'), ('Hand items (raw occurrences)', 'handItems'),
                       ('Hand items (display)', 'displayItems'), ('Unresolved items', 'unresolvedItems'),
                       ('Old-folder items', 'oldFolderItems'), ('Old-folder requests', 'oldFolderRequests'),
                       ('Hand blocks', 'handBlocks'), ('Blocks with repeated hand lists', 'repeatedHandBlocks'),
                       ('Empty hand blocks', 'emptyHandBlocks'), ('Unresolved prayer blocks (skipped)', 'unresolvedBlocks')):
        lines.append(f'- {label}: {c[key]}')
    lines.extend([f'- Unchanged confirmed records skipped: {skipped}', f'- Changed records offered as revisions: {len(revisions)}',
                  f'- Ops batches: {batch_count}', '', '## Needs review', ''])
    lines.extend('- ' + p for p in scanned['pending'])
    if not scanned['pending']:
        lines.append('Names, dates and prayer blocks are resolved.')
    if scanned['duplicates']:
        lines.extend(['', '## Duplicate title candidates (not merged)', ''])
        lines.extend('- ' + ' | '.join(paths) for paths in scanned['duplicates'])
    unresolved = [(d['on'], e['label'], e['folder']) for d in scanned['days'] for e in d['rawEntries'] if e['prayerUID'] is None]
    if unresolved:
        lines.extend(['', '## Unresolved historical hand entries (kept as labels)', ''])
        lines.extend(f'- {on}: {title} ({folder})' for on, title, folder in unresolved)
    if revisions:
        lines.extend(['', 'Review changed sources in revisions.json; these are not applied automatically.'])
    return '\n'.join(lines) + '\n'


def prepare(vault, out, dry_run=False, names_path=None, dates_path=None):
    vault = Path(vault).expanduser().resolve(strict=True)
    out = safe_output(vault, out)
    names_path, dates_path = Path(names_path or out / 'names.json'), Path(dates_path or out / 'dates.json')
    if any(p.expanduser().resolve().is_relative_to(vault) for p in (names_path, dates_path)):
        raise ValueError('Review files must be outside the vault')
    scanned = scan(vault, load_json(names_path), load_json(dates_path))
    review = load_json(out / 'update-review.json', {'version': 1, 'days': []})
    if not isinstance(review, dict) or review.get('version') != 1 or not isinstance(review.get('days'), list):
        raise ValueError('Unsupported update occurrence review')
    scanned['updateReview'] = review['days']
    state = receipt_state(out)
    files, revisions, skipped = batches(scanned, state) if not scanned['pending'] else ([], [], 0)
    write_json(out / 'names.json', scanned['names'])
    write_json(out / 'dates.json', scanned['dates'])
    write_json(out / 'revisions.json', revisions)
    write_text(out / 'report.md', report_text(scanned, revisions, skipped, len(files)))
    # Remove stale generated batches, including after an unresolved new source appears.
    for file in out.glob('prayer-import-*.ops.json'):
        if file.is_symlink():
            raise ValueError('Generated batch must not be a symlink')
        file.unlink()
    paths = []
    earlier_uids = set()
    if not dry_run or not scanned['pending']:
        for i, ops in enumerate(files, 1):
            path = out / f'prayer-import-{i:02d}.ops.json'
            batch = dict(ops=ops)
            if i > 1:
                batch['assumeUIDs'] = sorted(earlier_uids)
            write_json(path, batch)
            paths.append(path)
            earlier_uids.update(op.get('uid') or op.get('payload', {}).get('uid') for op in ops if op.get('uid') or op.get('payload', {}).get('uid'))
    return dict(scanned=scanned, files=paths, state=state, revisions=revisions, skipped=skipped, out=out)


def verified_results(report, ops, dry_run):
    """Return confirmed contiguous prefix and completeness, distrust summary/exit status."""
    if not isinstance(report, dict) or report.get('dry_run') is not dry_run:
        return [], False
    if dry_run:
        if report.get('ran') is not False:
            return [], False
    elif report.get('ran') is not True:
        return [], False
    rows = report.get('results')
    if not isinstance(rows, list):
        return [], False
    indices = [r.get('index') for r in rows if isinstance(r, dict)]
    if len(indices) != len(rows) or any(type(i) is not int for i in indices) or len(set(indices)) != len(indices):
        return [], False
    if any(i < 1 or i > len(ops) for i in indices):
        return [], False
    by_index = {r['index']: r for r in rows}
    confirmed = []
    for i, op in enumerate(ops, 1):
        row = by_index.get(i)
        if not row or row.get('op') != op['op'] or row.get('status') not in (('would', 'skip') if dry_run else ('did', 'skip')):
            break
        confirmed.append(op)
    return confirmed, len(confirmed) == len(ops) and not report.get('problems')


def apply_batches(prepared, wol, dry_run=False, runner=None):
    """Check then apply each batch; persist only actual per-op confirmations, stop on failure."""
    if prepared['scanned']['pending']:
        raise ValueError('Resolve every item in report.md (names, dates and prayer blocks) before applying')
    runner = runner or subprocess.run
    out, state = prepared['out'], prepared['state']
    reports = out / 'receipts'
    if reports.is_symlink():
        raise ValueError('Receipts directory must not be a symlink')
    reports.mkdir(exist_ok=True)
    for number, path in enumerate(prepared['files'], 1):
        ops = load_json(path)['ops']
        for checking in ([True] if dry_run else [True, False]):
            command = [str(wol), 'ops', str(path), '--json']
            if checking:
                command.append('--dry-run')
            command.extend(['--author', 'the author', '--model', 'local-import', '--request', f'Import Obsidian prayer, batch {number}'])
            try:
                done = runner(command, capture_output=True, text=True, timeout=90)
                report = json.loads(done.stdout)
            except (OSError, subprocess.TimeoutExpired, ValueError) as error:
                return dict(status='stopped', batch=number, phase='check' if checking else 'apply', reason=type(error).__name__)
            confirmed, complete = verified_results(report, ops, checking)
            report_path = reports / f'{len(list(reports.glob("*.json"))) + 1:04d}-batch-{number:02d}-{"check" if checking else "apply"}.json'
            write_json(report_path, report)
            if not checking:
                confirm_native_report(out, prepared['scanned']['names'], path, report)
                state.clear(); state.update(receipt_state(out))
            if not complete or done.returncode != 0:
                return dict(status='stopped', batch=number, phase='check' if checking else 'apply',
                            confirmed=0 if checking else len(confirmed), reason='Batch lacks a fully successful JSON report')
    return dict(status='checked' if dry_run else 'done', batches=len(prepared['files']), revisions=len(prepared['revisions']))


def review_model(prepared):
    """Private native-review wire contract. Generated only for the explicitly chosen source."""
    scanned, state = prepared['scanned'], prepared['state']
    accepted = {row['recordUID']: row for row in state['items'].values()}
    accepted.update(state['records'])
    return dict(version=1, counts=scanned['counts'], pending=scanned['pending'], names=scanned['names'],
                dates=scanned['dates'], revisions=prepared['revisions'],
                unresolved=[dict(on=d['on'], label=e['label'], sourcePath=e['sourcePath'])
                            for d in scanned['days'] for e in d['rawEntries'] if e['prayerUID'] is None],
                exceptions=scanned['blockErrors'], expected=len(planned_pairs(scanned)),
                accepted=len(accepted), unchanged=prepared['skipped'],
                batches=[str(path) for path in prepared['files']])


def confirm_native_report(out, names, path, report):
    """Native review uses the same receipt verifier as CLI application, after a checked save."""
    out, path = Path(out), Path(path)
    if path.parent.resolve() != out.resolve() or not path.name.endswith('.ops.json'):
        raise ValueError('Only a generated batch in this review directory may be confirmed')
    ops, state = load_json(path)['ops'], receipt_state(out)
    confirmed, complete = verified_results(report, ops, False)
    results = {r['index']: r for r in report.get('results', []) if isinstance(r, dict) and type(r.get('index')) is int}
    for index, op in enumerate(confirmed, 1):
        state['confirmed'][digest(op)] = dict(report=report.get('id'))
        if op['op'] == 'recordImportItem':
            identity = original_path(op['sourcePath'], names.get('requestPathAliases', {}))
            current = state['records'].get(op['recordUID'])
            state['items'][state_key(identity, op['fragmentKey'])] = dict(current or op)
        elif op['op'] == 'acceptPrayerImport':
            payload = op['payload']
            # A native historical replay skips. It confirms the op but cannot roll back
            # the current source hash or replace its exact imported base with None.
            if results[index]['status'] == 'skip':
                continue
            versions = accepted_versions(state, payload['uid'])
            row = dict(payload['source'], recordUID=payload['uid'],
                lastImportedRevisionUID=results[index].get('made', {}).get('importedBase'),
                versionUID=payload['uid'] + '/import/' + payload['source']['contentHash'] if payload['op'] != 'importPrayer' else payload['uid'])
            versions[row['contentHash']] = row
            state['history'][payload['uid']] = versions
            state['records'][payload['uid']] = row
        elif 'source' in op:
            if results[index]['status'] == 'skip':
                continue
            state['records'][op['uid']] = dict(op['source'], recordUID=op['uid'],
                lastImportedRevisionUID=results[index].get('made', {}).get('importedBase'))
    write_json(out / 'receipts.json', state)
    return dict(complete=complete, confirmed=len(confirmed))


def reviewed_candidate(candidate, *, base=None, fields=('body',), expected=None):
    """An explicit selection becomes an acceptance op; no accept-all or automatic rebasing."""
    if candidate.get('reason') or not isinstance(candidate.get('ops'), list):
        raise ValueError('This fragment needs occurrence reconciliation before acceptance')
    payload = candidate['ops'][0]
    if payload.get('op') not in ('importPrayer', 'importPrayerUpdate', 'importPrayerHand'):
        raise ValueError('This immutable evidence cannot be replaced; review its target and day separately')
    result = dict(op='acceptPrayerImport', payload=payload, previousHash=candidate['previousHash'])
    if payload['op'] == 'importPrayer':
        if not isinstance(base, str) or not base.strip():
            raise ValueError('Supply the exact observed imported base, never the current WoL head')
        result.update(base=base, fields=list(fields))
        if expected:
            result['expected'] = expected
    return result

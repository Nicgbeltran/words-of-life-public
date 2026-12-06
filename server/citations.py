"""Everything on a passage, in one answer (`wol cited`, the MCP tool `cited_by`), as the Mac app's
Everything tab gathers it (native Model/Citations.swift): every work in the library citing or
explaining the verses, kind by kind (as the Library has them, lane reshelving) and work by work:
his own writing in the vault (Mine) first; the books, his vault's and the classic books; the church
fathers, writer by writer (their comments on the verses and the places in their works citing them,
together); the commentaries; the sermons, his vault's and Spurgeon's; the confessions and
catechisms; the dictionaries; the topical indexes. Read only. Each place carries
the `wol` command that opens it."""
import sqlite3

from server import books, catalog, library, sermons, vault

FATHERS_BOOK = 'early-church-fathers'
KINDS = catalog.load_kinds()
TOPIC_NAMES = {'nave': 'Nave’s Topical Bible', 'torrey': 'Torrey’s New Topical Textbook', 'thompson': 'Thompson Chain-Reference',
               'openbible': 'OpenBible.info Topical Bible', 'manser': 'Manser’s Dictionary of Bible Themes'}


def gather(study, home, data, reference, most=5):
    """[{id, name, total, entries: [{name, byline, count, items: [{title, detail, open}], open}]}],
    the groups with anything in them; `reference` is the passage as written, for the commands."""
    q = {k: data[k] for k in ('book', 'chapter', 'start', 'end')}
    in_vault = vault_entries(home, q, most)
    groups = [
        ('mine', 'Mine', in_vault.get('mine', [])),
        ('books', 'Books', in_vault.get('book', []) + book_entries(home, q, most)),
        ('fathers', 'Church fathers', father_entries(home, q, reference, most)),
        ('commentaries', 'Commentaries', commentary_entries(home, q, reference)),
        ('sermons', 'Sermons', in_vault.get('sermon', []) + sermon_entries(study, home, q, most)),
        ('confessions', 'Confessions and catechisms', confession_entries(home, q, most)),
        ('dictionary', 'Dictionaries', article_entries(study, home, q, most)),
        ('topics', 'Topics', topic_entries(study, home, q, most)),
    ]
    return [{'id': gid, 'name': name, 'total': sum(e['count'] for e in entries), 'entries': entries}
            for gid, name, entries in groups if entries]


def vault_entries(home, q, most):
    """By the vault's group ("mine", "book", "sermon"): his own writing kind by kind; his books and
    sermons collection by collection ("The Songs of Jesus (Keller)", "Example Bible Chapel")."""
    if not vault.installed(home):
        return {}
    by_group = {}
    for group in vault.for_passage(home, q, most=200)['groups']:
        entries = by_group.setdefault(group['id'], [])
        order, cards = [], {}
        for c in group['items']:
            key = vault.KIND_NAMES.get(c.get('kind'), c.get('kind') or '') if group['id'] == 'mine' else c['collection']
            if key not in cards:
                order.append(key)
                cards[key] = []
            cards[key].append(c)
        for key in order:
            name, byline = key, 'Mine' if group['id'] == 'mine' else group['name']
            if group['id'] == 'book':
                # A vault book as the app names it: its title, by its writer's full name.
                title, author = catalog.split_author(key)
                name, byline = title, catalog.full_author('vault:' + key, author, KINDS)
            entries.append({'name': name, 'byline': byline, 'count': len(cards[key]),
                            'items': [{'title': c['title'], 'detail': ' · '.join(x for x in [c.get('date'), f"on {c['label']}"] if x),
                                       'open': f"wol vault --doc {c['id']}"} for c in cards[key][:most]]})
    return by_group


def book_entries(home, q, most):
    """Calvin's Institutes, Hodge, Owen… book by book; the Fathers come by writer instead."""
    if not books.installed(home):
        return []
    return [{'name': b['title'], 'byline': b['author'], 'count': b['total'],
             'items': [{'title': s['title'], 'detail': ' › '.join(t for t in s['path'] if t != b['title']),
                        'open': f"wol books --section {s['id']}"} for s in b['sections']]}
            for b in books.for_passage(home, q['book'], q['chapter'], q['start'], q['end'], most=most) if b['book'] != FATHERS_BOOK]


def father_entries(home, q, reference, most):
    """Writer by writer, oldest first: his comments on the verses and the places in his works citing them."""
    by = {}
    if library.installed(home):
        found = library.fathers(home, dict(q, father='', offset=0, limit=1))
        for w in found.get('writers', []):
            by[w['name']] = {'name': w['name'], 'year': w.get('year'), 'comments': w['n'], 'sections': 0, 'items': []}
    for w in books.fathers(home, q['book'], q['chapter'], q['start'], q['end'], most=most) if books.installed(home) else []:
        e = by.setdefault(w['writer'], {'name': w['writer'], 'year': None, 'comments': 0, 'sections': 0, 'items': []})
        e['sections'] = w['total']
        e['items'] = [{'title': s['title'], 'detail': ' › '.join(s['path']), 'open': f"wol books --section {s['id']}"}
                      for s in w['sections']]
    if not by:
        return []
    years = writer_years(home, [n for n, e in by.items() if not e['year'] or e['year'] >= 9999])
    out = []
    for e in by.values():
        year = e['year'] if e['year'] and e['year'] < 9999 else years.get(e['name'])
        bits = [f'AD {year}' if year else '',
                ('a comment on the verse' if e['comments'] == 1 else f"{e['comments']} comments on the verses") if e['comments'] else '',
                ('cited in 1 place in his works' if e['sections'] == 1 else f"cited in {e['sections']} places in his works")
                if e['sections'] else '']
        out.append({'name': e['name'], 'year': year, 'byline': ' · '.join(b for b in bits if b), 'count': e['comments'] + e['sections'],
                    'items': e['items'], 'open': f'wol fathers "{reference}" --father "{e["name"]}"' if e['comments'] else None})
    out.sort(key=lambda e: (e['year'] or 9999, e['name']))
    return out


def writer_years(home, names):
    """When each writer flourished, as the church fathers by verse date them."""
    if not names or not library.installed(home):
        return {}
    db = library.connect(home)
    try:
        rows = db.execute(f"SELECT name, year FROM fathers WHERE name IN ({','.join('?' * len(names))})", names).fetchall()
    except sqlite3.Error:
        return {}
    finally:
        db.close()
    return {r[0]: r[1] for r in rows if r[1] is not None and r[1] < 9999}


def commentary_entries(home, q, reference):
    """Each commentary with something on the verses themselves (not only its nearest note before them)."""
    if not library.installed(home):
        return []
    found = sermons.add_to_commentary(library.commentary(home, dict(q, source='')), home, dict(q, source=''))
    out = []
    for c in found.get('commentaries', []):
        n = sum(1 for e in c['entries'] if not e.get('earlier'))
        if n:
            out.append({'name': c['name'], 'byline': '' if n == 1 else f'{n} comments', 'count': n, 'items': [],
                        'open': f'wol commentary "{reference}" --source {c["id"]}'})
    return out


def sermon_entries(study, home, q, most):
    if not sermons.installed(home):
        return []
    found = sermons.for_passage(study, home, dict(q, offset=0, limit=most))

    def items(cards):
        return [{'title': c['title'], 'detail': ' · '.join(x for x in [c.get('label'), (c.get('preached') or c.get('published') or '')[:4]] if x),
                 'open': f"wol sermons --id {c['id']}"} for c in cards[:most]]
    out = []
    if found['texts']:
        out.append({'name': 'Preached on these verses', 'byline': 'C. H. Spurgeon', 'count': found['texts_total'], 'items': items(found['texts'])})
    if found['expositions']:
        out.append({'name': 'His expositions', 'byline': 'C. H. Spurgeon', 'count': len(found['expositions']), 'items': items(found['expositions'])})
    if found['quoting_total']:
        out.append({'name': 'Sermons citing them', 'byline': 'C. H. Spurgeon', 'count': found['quoting_total'], 'items': items(found['quoting'])})
    return out


def confession_entries(home, q, most):
    """Document by document, the items proving their teaching from the verses."""
    if not library.installed(home):
        return []
    order, by = [], {}
    for i in library.confessions_for(home, q)['items']:
        if i['creed'] not in by:
            order.append(i['creed'])
            by[i['creed']] = []
        by[i['creed']].append(i)
    return [{'name': by[c][0]['document'], 'byline': by[c][0].get('year') or '', 'count': len(by[c]),
             'items': [{'title': ' '.join(x for x in [i['label'], i.get('question') or i.get('title') or ''] if x), 'detail': '',
                        'open': f"wol creed {c} --item {i['ord']}"} for i in by[c][:most]]} for c in order]


def article_entries(study, home, q, most):
    """Dictionary by dictionary, those the verses' words name first."""
    if not library.installed(home):
        return []
    names = source_names(home, 'dictionary')
    order, by = [], {}
    for a in library.articles_for(study, home, q)['articles']:
        if a['source'] not in by:
            order.append(a['source'])
            by[a['source']] = []
        by[a['source']].append(a)
    return [{'name': names.get(s, s), 'byline': '', 'count': len(by[s]),
             'items': [{'title': a['title'], 'detail': '', 'open': f"wol article {a['id']}"} for a in by[s][:most]]} for s in order]


def topic_entries(study, home, q, most):
    if not library.installed(home):
        return []
    order, by = [], {}
    for t in library.topics_for(home, q, study)['topics']:
        if t['source'] not in by:
            order.append(t['source'])
            by[t['source']] = []
        by[t['source']].append(t)
    names = {**source_names(home, 'topics'), **TOPIC_NAMES}
    return [{'name': names.get(s, s.capitalize()), 'byline': '', 'count': len(by[s]),
             'items': [{'title': t['name'], 'detail': '', 'open': f"wol topic {t['id']}"} for t in by[s][:most]]} for s in order]


def source_names(home, kind):
    db = library.connect(home)
    try:
        return {r[0]: r[1] for r in db.execute('SELECT id, name FROM sources WHERE kind=?', (kind,))}
    finally:
        db.close()


def as_text(reference, groups):
    """The answer as `wol cited` prints it."""
    if not groups:
        return f'Nothing in the library cites {reference}.'
    lines = [f'{reference}: ' + ', '.join(f"{g['name'].lower()} {len(g['entries'])}" for g in groups)]
    for g in groups:
        lines += ['', f"## {g['name']} ({len(g['entries'])})"]
        if g['id'] == 'commentaries':
            lines.append(', '.join(e['name'] + (f" ({e['count']})" if e['count'] > 1 else '') for e in g['entries']))
            lines.append(f"  (each: {g['entries'][0]['open'].rsplit(' --source', 1)[0]} --source ID)")
            continue
        for e in g['entries']:
            lines.append(f"{e['name']}" + (f" — {e['byline']}" if e['byline'] else '') + f" [{e['count']}]"
                         + (f"  ({e['open']})" if e.get('open') else ''))
            for i in e['items']:
                lines.append(f"  {i['title']}" + (f" — {i['detail']}" if i['detail'] else '') + f"  ({i['open']})")
            if e['count'] > len(e['items']) and e['items']:
                lines.append(f"  … {e['count'] - len(e['items'])} more")
    return '\n'.join(lines)


# ------------------------------------------------------------------------------------------ chapter and book

LONGEST = 30  # as native CitationSpread.longest: a longer range counts where it starts


def spread(home, book, chapter=None, most=12):
    """Where the classic books, Spurgeon's sermons and the vault cite a chapter (verse by verse)
    or, with no chapter, a whole book (chapter by chapter), and the works citing it most: the
    Everything group's Chapter and Book scopes (native Model/CitationSpread.swift), `wol cited-in`."""
    low, high = (chapter * 1000, chapter * 1000 + 999) if chapter else (0, 999999)
    rows = []  # (start, finish, place, work, name, open)

    def read(path, sql, make):
        if not path.exists():
            return
        db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
        try:
            for r in db.execute(sql, (book, high, low)):
                rows.append(make(r))
        finally:
            db.close()

    read(books.database(home), 'SELECT r.start,r.finish,r.section,b.id,b.title FROM section_refs r JOIN sections s ON s.id=r.section '
                               'JOIN books b ON b.id=s.book WHERE r.book=? AND r.start<=? AND r.finish>=?',
         lambda r: (r[0], r[1], f'section {r[2]}', f'book:{r[3]}', r[4], f'wol books --section {r[2]}'))
    for table in ('sermon_texts', 'sermon_refs'):
        read(sermons.database(home), f'SELECT r.start,r.finish,r.sermon FROM {table} r WHERE r.book=? AND r.start<=? AND r.finish>=?',
             lambda r: (r[0], r[1], f'sermon {r[2]}', 'sermons:spurgeon', 'Spurgeon’s sermons', f'wol sermons --id {r[2]}'))
    read(vault.database(home), 'SELECT r.start,r.finish,d.id,d.collection FROM refs r JOIN documents d ON d.id=r.doc '
                               'WHERE r.book=? AND r.start<=? AND r.finish>=?',
         lambda r: (r[0], r[1], f'vault {r[2]}', f'vault:{r[3]}', r[3], f'wol vault --doc {r[2]}'))
    rows.sort()
    at, whole, places, works = {}, set(), set(), {}
    for start, finish, place, work, name, opens in rows:
        places.add(place)
        w = works.setdefault(work, {'work': work, 'name': name, 'places': set(), 'first': opens})
        w['places'].add(place)
        if chapter:
            first = 1 if start // 1000 < chapter else start % 1000
            last = 999 if finish // 1000 > chapter else finish % 1000
            if first <= 1 and last >= 999:
                whole.add(place)
                continue
            end = last if last - first <= LONGEST else first
            for v in range(max(1, first), max(max(1, first), min(end, 400)) + 1):
                at.setdefault(v, set()).add(place)
        else:
            for c in range(start // 1000, max(start // 1000, finish // 1000) + 1):
                at.setdefault(c, set()).add(place)
    ranked = sorted(works.values(), key=lambda w: (-len(w['places']), w['name']))
    return {'book': book, 'chapter': chapter, 'places': len(places), 'whole': len(whole),
            'bars': {n: len(p) for n, p in sorted(at.items())},
            'works': [{'work': w['work'], 'name': w['name'], 'count': len(w['places']), 'first': w['first']} for w in ranked[:most]],
            'work_count': len(works)}


def spread_text(r):
    name = f"{'Psalm' if r['book'] == 'Psalms' else r['book']} {r['chapter']}" if r['chapter'] else r['book']
    if not r['places']:
        return f'Nothing in the library cites {name}.'
    unit = 'verse' if r['chapter'] else 'chapter'
    top = sorted(r['bars'].items(), key=lambda x: (-x[1], x[0]))[:10]
    lines = [f"{name} in the library: {r['places']:,} places in {r['work_count']} works"
             + (f"; {r['whole']} on the whole chapter" if r['whole'] else '') + '.',
             f'Cited most, by {unit}: ' + ', '.join(f"{(str(r['chapter']) + ':') if r['chapter'] else ''}{n} ({c})" for n, c in top), '',
             'The works citing it most:']
    lines += [f"  {w['name']}: {w['count']} places (first: {w['first']})" for w in r['works']]
    return '\n'.join(lines)

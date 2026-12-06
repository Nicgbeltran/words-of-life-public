"""Topic Guide: one page for a theme ("assurance", "forgiveness", "the Holy Spirit's work").

It gathers, for the theme, your own notes first, then the key passages (verses close in meaning,
and those the topical indexes, Tyndale's theme articles and the confessions list for it, ranked by
how many of them agree, each with its reasons), the topics, articles, confession sections and
church fathers on it. Everything comes from what is on this Mac: the meanings from Ollama
(server/meaning.py), the rest from the open library. Without Ollama it falls back to names alone.
"""
import re
from server import library, meaning

LIMIT_PASSAGES = 18
CLOSE = 0.3  # closeness below which a match shares little more than the subject of the Bible
NOTE_CLOSE = 0.38  # a note listed as about the theme must be clearly so (notes are short and alike)
NEAR_BEST = 0.07  # a library match must be this close to the best of its kind (and at least FAIR)
FAIR = 0.5
STOP = set("""about above after again against also among because been before being between both cannot could does doing
during each from further have having here into itself more most myself once only other ought ourselves over same should
some such than that their theirs them themselves then there these they this those through under until very were what
when where which while whom will with would your yours yourself the and for are but not you all any can had her him his
how its our out who god lord bible verse verses""".split())


def words(query):
    """The theme's words that can name a topic or an article."""
    return [w for w in re.findall(r"[A-Za-z][A-Za-z'’-]+", query) if len(w) >= 4 and w.lower() not in STOP]


def near_best(scored, floor=FAIR):
    """The matches within NEAR_BEST of the best one, none weaker than `floor`."""
    if not scored:
        return []
    best = scored[0][0]
    return [(s, k) for s, k in scored if s >= max(floor, best - NEAR_BEST)]


def fts_query(query):
    terms = [w.lower().replace('’', "'").strip("'") for w in words(query)]
    return ' OR '.join(f'"{t}"' for t in terms if t)


def clean(query):
    query = ' '.join(str(query or '').split())
    if not 2 <= len(query) <= 200:
        raise ValueError('Type a theme of a few words')
    return query


def guide(study, home, data):
    """The Topic Guide for a theme; see the module's description."""
    query = clean(data.get('q'))
    out = {'query': query, 'meaning': True, 'notes': [], 'passages': [], 'topics': [], 'articles': [],
           'confessions': [], 'fathers': [], 'library_indexed': False, 'verses_indexed': False}
    if not library.installed(home):
        out['installed'] = False
        return out
    out['installed'] = True
    ranked = {}
    try:
        with meaning._lock:
            with meaning._write_db(home) as db:
                meaning.refresh_notes(study, db)
        ranked = meaning.rank(home, query, limit=200)
    except meaning.Unavailable as e:
        out['meaning'], out['reason'] = False, str(e)
    out['verses_indexed'] = bool(ranked.get('verse'))
    out['library_indexed'] = bool(ranked.get('topic') or ranked.get('article'))
    lib = library.connect(home)
    try:
        topics = pick_topics(lib, home, query, ranked.get('topic', []))
        articles = pick_articles(lib, home, query, ranked.get('article', []))
        confessions = pick_confessions(lib, ranked.get('creed', []), query=query)
        out['topics'], out['articles'], out['confessions'] = topics, articles, confessions
        out['passages'] = key_passages(study, lib, ranked.get('verse', []), topics, articles, confessions)
    finally:
        lib.close()
    out['notes'] = your_notes(study, ranked.get('note', []), out['passages'], words=None if out['meaning'] else words(query))
    out['fathers'] = fathers_on(home, out['passages'][:4])
    return out


def pick_topics(lib, home, query, scored, most=10):
    """Topics named by the theme or one of its words, then those closest in meaning."""
    found, seen = [], set()
    named = library.find_topics(home, query, limit=4) if len(query) >= 4 else []
    for w in words(query):
        named += [dict(r) for r in lib.execute("""SELECT id,source,name,refs FROM topics WHERE name=? COLLATE NOCASE
            OR name LIKE ? OR name LIKE ? ORDER BY refs DESC LIMIT 2""", (w, f'{w} (%', f'{w}, %'))]
    for t in named:
        if t['id'] not in seen and len(found) < 6:
            found.append({**t, 'why': 'name', 'score': None})
            seen.add(t['id'])
    ids = {key: ident for ident, key in library.topic_keys(lib).items()}
    for score, key in near_best(scored):
        if len(found) >= most:
            break
        ident = ids.get(key)
        if ident is None or ident in seen:
            continue
        row = lib.execute('SELECT id,source,name,refs FROM topics WHERE id=?', (ident,)).fetchone()
        if row:
            found.append({**dict(row), 'why': 'meaning', 'score': round(score, 3)})
            seen.add(row['id'])
    keys = library.topic_keys(lib)
    for t in found:
        t['key'] = keys.get(t['id'])
        t['headings'] = [h[0] for h in lib.execute('''SELECT heading FROM topic_refs WHERE topic=? AND heading<>''
            GROUP BY heading ORDER BY MIN(ord) LIMIT 3''', (t['id'],))]
    return found


ARTICLE_ORDER = {'tyndale-themes': 0, 'tyndale-profiles': 1, 'tyndale-dictionary': 2, 'isbe': 3, 'smith': 4}


def pick_articles(lib, home, query, scored, most=12):
    """Theme articles and dictionary entries named by the theme or its words, then closest in
    meaning, then (a few, or all when meaning is off) by their words; Tyndale's first."""
    found, seen = [], set()
    named = library.find_articles(home, query, exact=True)[:4]
    for w in words(query):
        named += library.find_articles(home, w, exact=True)[:3]
    for a in named:
        if a['id'] not in seen and len(found) < 6:
            found.append({**a, 'why': 'name', 'score': None})
            seen.add(a['id'])
    for score, key in near_best(scored, 0.52):
        if len(found) >= most:
            break
        source, _, name = key.partition('|')
        row = lib.execute('SELECT id,source,title,refs FROM articles WHERE source=? AND key=?', (source, name)).fetchone()
        if row and row['id'] not in seen:
            found.append({**dict(row), 'why': 'meaning', 'score': round(score, 3)})
            seen.add(row['id'])
    match = fts_query(query)
    if match and has_table(lib, 'articles_fts'):
        extra = 3 if scored else most
        said = [w.lower() for w in words(query)]
        for r in lib.execute("""SELECT a.id,a.source,a.title,a.refs,a.text FROM articles_fts f JOIN articles a ON a.id=f.rowid
                WHERE articles_fts MATCH ? ORDER BY bm25(articles_fts, 10.0, 1.0) LIMIT 30""", (match,)):
            if extra <= 0 or len(found) >= most:
                break
            # The stemmer joins words that only look alike ("assurance" and Assur); keep articles using the word itself,
            # in the title when meaning has already found the closest (a passing mention adds little).
            text = r['title'].lower() if scored else f"{r['title']} {r['text'][:3000]}".lower()
            if r['id'] not in seen and any(w in text for w in said):
                found.append({'id': r['id'], 'source': r['source'], 'title': r['title'], 'refs': r['refs'], 'why': 'words', 'score': None})
                seen.add(r['id'])
                extra -= 1
    for a in found:
        a['snippet'] = library.snippet(lib, a['id'], 180)
        a['key'] = lib.execute('SELECT key FROM articles WHERE id=?', (a['id'],)).fetchone()[0]
    order = {'name': 0, 'meaning': 1, 'words': 2}
    return sorted(found, key=lambda a: (order[a['why']], ARTICLE_ORDER.get(a['source'], 5), -(a['score'] or 1)))


def has_table(db, name):
    return bool(db.execute('SELECT 1 FROM sqlite_master WHERE name=?', (name,)).fetchone())


def pick_confessions(lib, scored, most=6, query=''):
    """Confession sections closest in meaning to the theme, or by its words when meaning is off."""
    pairs = [(s, i) for s, i in near_best(scored, 0.5)]
    match = fts_query(query)
    if not pairs and match and has_table(lib, 'creeds_fts'):
        pairs = [(None, f"{r[0]}|{r[1]}") for r in lib.execute(
            'SELECT creed,ord FROM creeds_fts WHERE creeds_fts MATCH ? ORDER BY bm25(creeds_fts) LIMIT ?', (match, most))]
    found = []
    for score, ident in pairs:
        if len(found) >= most:
            break
        creed, order = ident.split('|')
        row = lib.execute('''SELECT c.id AS creed,c.title AS document,c.year,i.ord,i.label,i.title,i.question,i.text
            FROM creed_items i JOIN creeds c ON c.id=i.creed WHERE i.creed=? AND i.ord=?''', (creed, int(order))).fetchone()
        if row:
            item = dict(row)
            found.append({**item, 'score': round(score, 3) if score is not None else None})
    return found


def key_passages(study, lib, verses, topics, articles, confessions):
    """Verses close in meaning and verses the guide's topics, theme articles and confessions list,
    each scored by its closeness plus a share for every source that agrees, then joined into
    passages where neighbours both made the cut."""
    candidates = {}  # (book, chapter, verse) -> {'score': meaning score, 'reasons': [...]}

    def add(book, chapter, verse, reason, kind):
        c = candidates.setdefault((book, chapter, verse), {'score': 0.0, 'reasons': []})
        if not any(r['label'] == reason['label'] for r in c['reasons']):
            c['reasons'].append({**reason, 'kind': kind})

    for score, key in verses[:200]:
        book, chapter, verse = key.split('|')
        c = candidates.setdefault((book, int(chapter), int(verse)), {'score': 0.0, 'reasons': []})
        c['score'] = score

    def spread(book, start, finish, reason, kind):
        (c1, v1), (c2, v2) = library.unposition(start), library.unposition(finish)
        if c1 == c2 and 0 <= v2 - v1 <= 5:
            for v in range(max(1, v1), v2 + 1):
                add(book, c1, v, reason, kind)

    for t in topics[:6]:
        name = {'nave': "Nave's", 'torrey': "Torrey's", 'thompson': 'Thompson', 'openbible': 'OpenBible'}.get(t['source'], t['source'])
        for r in lib.execute('SELECT book,start,finish FROM topic_refs WHERE topic=?', (t['id'],)):
            spread(r['book'], r['start'], r['finish'], {'label': f"{name}: {t['name']}", 'id': t['id']}, 'topic')
    for a in articles:
        if a['source'] in ('tyndale-themes', 'tyndale-profiles'):
            for r in lib.execute('SELECT book,start,finish FROM article_refs WHERE article=?', (a['id'],)):
                spread(r['book'], r['start'], r['finish'], {'label': f"Tyndale: {a['title']}", 'id': a['id']}, 'article')
    for c in confessions[:5]:
        short = re.sub(r'^(The )?', '', c['document']).replace('Confession of Faith', 'Confession')
        for r in lib.execute('SELECT book,start,finish FROM creed_proofs WHERE creed=? AND item=?', (c['creed'], c['ord'])):
            spread(r['book'], r['start'], r['finish'], {'label': f"{short} {c['label']}", 'id': c['creed'], 'item': c['ord']}, 'creed')

    def value(c):
        sources = len(c['reasons'])
        closeness = c['score'] if c['score'] >= CLOSE else 0.0
        return closeness + 0.12 * min(sources, 4)

    # With meanings, a passage must be close in meaning or listed by several sources; without them
    # (Ollama off), the indexes' own passages are all there is, ranked by how many agree.
    cut = 0.42 if verses else 0.1
    ranked = sorted(((value(c), k, c) for k, c in candidates.items() if value(c) > cut), key=lambda t: -t[0])[:LIMIT_PASSAGES * 2]
    chosen = {k: (v, c) for v, k, c in ranked}
    passages, used = [], set()
    for v, key, c in ranked:
        if key in used:
            continue
        book, chapter, verse = key
        first = last = verse
        while (book, chapter, first - 1) in chosen and (book, chapter, first - 1) not in used:
            first -= 1
        while (book, chapter, last + 1) in chosen and (book, chapter, last + 1) not in used:
            last += 1
        reasons, best = [], 0.0
        for n in range(first, last + 1):
            used.add((book, chapter, n))
            score, item = chosen[(book, chapter, n)]
            best = max(best, item['score'])
            for r in item['reasons']:
                if not any(x['label'] == r['label'] for x in reasons):
                    reasons.append(r)
        shown = library.passage(study, book, library.position(chapter, first), library.position(chapter, last), most=6)
        if not shown['verses']:
            continue
        passages.append({**shown, 'closeness': round(best, 3) if best >= CLOSE else None, 'reasons': reasons, 'value': round(v, 3)})
        if len(passages) >= LIMIT_PASSAGES:
            break
    return passages


def your_notes(study, scored, passages, most=8, words=None):
    """Your notes close in meaning (or, with meaning off, those using every word of the theme),
    and any on the key passages."""
    found, seen = [], set()
    for score, ident in scored:
        if score < NOTE_CLOSE or len(found) >= most:
            break
        found.append((ident, round(score, 3), 'meaning'))
        seen.add(ident)
    if words:
        rows = study.execute('''SELECT n.id,n.quote,r.body FROM notes n JOIN revisions r ON r.id=n.revision
            WHERE n.deleted_at IS NULL ORDER BY r.created_at DESC''').fetchall()
        for n in rows:
            text = f"{n['body']} {n['quote'] or ''}".lower()
            if len(found) < most and all(re.search(r'\b' + re.escape(w.lower()), text) for w in words):
                found.append((n['id'], None, 'words'))
                seen.add(n['id'])
    for p in passages:
        for n in study.execute('''SELECT id FROM notes WHERE deleted_at IS NULL AND book=? AND chapter=? AND start<=? AND end>=?''',
                               (p['book'], p['chapter'], p['end'], p['start'])):
            if n['id'] not in seen and len(found) < most + 4:
                found.append((n['id'], None, 'passage'))
                seen.add(n['id'])
    out = []
    for ident, score, why in found:
        n = study.execute('''SELECT n.id,n.book,n.chapter,n.start,n.end,n.quote,n.highlight_id,r.body FROM notes n
            JOIN revisions r ON r.id=n.revision WHERE n.id=?''', (ident,)).fetchone()
        if n:
            out.append({**dict(n), 'score': score, 'why': why})
    return out


def fathers_on(home, passages, each=1):
    """The oldest church-father excerpt on each of the first key passages."""
    out = []
    for p in passages:
        found = library.fathers(home, {'book': p['book'], 'chapter': p['chapter'], 'start': p['start'], 'end': p['end'], 'limit': each})
        for e in found.get('entries', []):
            out.append({**e, 'passage': p['label'], 'book': p['book'], 'start': library.position(p['chapter'], p['start']),
                        'finish': library.position(p['chapter'], p['end']),
                        'text': e['text'][:2000] + ('…' if len(e['text']) > 2000 else '')})
    return out


def markdown(result):
    """The guide as a Markdown study (your NASB95 words, the sources named), for keeping or printing."""
    lines = [f"# {result['query'][:1].upper() + result['query'][1:]}", '', '*A Topic Guide from Words of Life.*', '']
    if result['notes']:
        lines += ['## Your notes', '']
        for n in result['notes']:
            ref = f"{n['book']} {n['chapter']}:{n['start']}" + (f"–{n['end']}" if n['end'] != n['start'] else '')
            lines += [f"- **{ref}** — {' '.join(n['body'].split())}"]
        lines.append('')
    if result['passages']:
        lines += ['## Key passages', '']
        for p in result['passages']:
            lines += [f"### {p['label']}", '', ' '.join(f"<sup>{v['verse']}</sup>{v['text']}" for v in p['verses']), '']
            reasons = [r['label'] for r in p['reasons']]
            if p['closeness']:
                reasons.insert(0, 'close in meaning')
            if reasons:
                lines += ['*' + '; '.join(reasons) + '*', '']
    for title, key, fmt in [('Topics', 'topics', lambda t: f"{t['name']} ({'Nave' if t['source'] == 'nave' else 'Torrey'})"),
                            ('Articles', 'articles', lambda a: f"{a['title']} ({a['source']}): {a['snippet']}"),
                            ('Confessions', 'confessions', lambda c: f"{c['document']} {c['label']}: {c['question'] or ''} {c['text']}"),
                            ('Church fathers', 'fathers', lambda f: f"{f['father']} on {f['passage']} ({f['title']}): {f['text']}")]:
        if result[key]:
            lines += [f'## {title}', ''] + [f'- {fmt(x)}' for x in result[key]] + ['']
    lines += ['---', 'Scripture: NASB95. Sources: Nave’s and Torrey’s topical Bibles; Tyndale Open Study Notes and Bible '
              'Dictionary (CC BY-SA 4.0); ISBE; Smith’s; Creeds.json; the Commentaries Database (public domain).']
    return '\n'.join(lines)

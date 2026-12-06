#!/usr/bin/env python3
"""Reads every commentary on every chapter through a running Words of Life server, the way the
commentary panel beside the text does, and checks what it would show:

- each chapter's list of commentaries counts what the commentary then returns;
- entries come in verse order, each on verses that exist (start ≤ end, within the chapter);
- no text is empty, and none carries leftover module markup (tags, [[…]] notes, &amp;),
  a module's placeholder, or the same text twice in one chapter;
- how long each answer takes.

    python3 scripts/check_commentary.py                      # the app at 127.0.0.1:4317
    python3 scripts/check_commentary.py --port 4391 --rounds 3 --source luther

It only sends GET requests, so it is safe against the real study. Exit status 1 when a check fails.
"""
import argparse
import collections
import concurrent.futures
import errno
import json
import re
import statistics
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

# Tags (a name, then attributes or the end), [[…]] notes and footnote numbers, and entities left escaped.
MARKUP = re.compile(r'</?[a-zA-Z][a-zA-Z0-9]*(?:\s+[a-zA-Z:-]+=|\s*/?>)|\[\[(?:\d|[A-Z])|&(?:amp|lt|gt|quot|#\d+);')
PLACEHOLDERS = ('No Commentary on these verses is yet included',)


def get(base, path, **query):
    url = f'{base}/api/{path}?{urllib.parse.urlencode(query)}' if query else f'{base}/api/{path}'
    for attempt in range(60):
        started = time.perf_counter()
        try:
            with urllib.request.urlopen(url, timeout=60) as response:
                data = json.load(response)
            return data, (time.perf_counter() - started) * 1000
        except urllib.error.URLError as error:
            # The app's server closes each connection, so thousands of requests can use up the
            # Mac's local ports for a few seconds ("Can't assign requested address"): wait for them.
            if getattr(error.reason, 'errno', None) != errno.EADDRNOTAVAIL or attempt == 59:
                raise
            time.sleep(0.25 + attempt * 0.1)


def check_chapter(base, book, chapter, verses, sources):
    """Problems (errors, warnings) and timings for every commentary on one chapter."""
    errors, warnings, timings = [], [], []
    where = f'{book} {chapter}'
    for s in sources:
        data, ms = get(base, 'chapter-commentary', book=book, chapter=chapter, source=s['id'])
        timings.append((ms, s['id'], where))
        c = data.get('commentary')
        if not c or c['id'] != s['id']:
            errors.append(f'{where} {s["id"]}: no commentary in the answer')
            continue
        entries = c['entries']
        if len(entries) != s['count']:
            errors.append(f'{where} {s["id"]}: listed {s["count"]}, returned {len(entries)}')
        # Verse order, except that vault notes on the chapter as a whole come after the verses.
        if entries != sorted(entries, key=lambda e: (e.get('whole', False), e['verse'], e['last'])):
            errors.append(f'{where} {s["id"]}: entries out of verse order')
        seen = set()
        for e in entries:
            label = f'{where}:{e["verse"]}–{e["last"]} {s["id"]}'
            if not 1 <= e['verse'] <= e['last']:
                errors.append(f'{label}: bad range')
            elif e['verse'] > verses:
                # Commentaries number verses as the KJV does; NASB95 sometimes ends a chapter sooner.
                warnings.append(f'{label}: after the chapter’s last verse ({verses})')
            text = e['text'] or ''
            if not text.strip():
                errors.append(f'{label}: empty')
            if MARKUP.search(text):
                errors.append(f'{label}: markup left in: {MARKUP.search(text)[0]!r}')
            if any(p in text for p in PLACEHOLDERS):
                errors.append(f'{label}: a module placeholder')
            # The same words twice, unless they are two different vault documents' (or one cited twice).
            key = (text, (e.get('doc') or {}).get('id'))
            if key in seen and not e.get('doc'):
                warnings.append(f'{label}: the same text twice in this chapter')
            seen.add(key)
        for name in ('overview',):
            if c.get(name) and MARKUP.search(c[name]):
                errors.append(f'{where} {s["id"]}: markup left in the {name}')
    return errors, warnings, timings


def main(argv=None):
    parser = argparse.ArgumentParser(description='Check every commentary on every chapter through a running server.')
    parser.add_argument('--port', type=int, default=4317)
    parser.add_argument('--rounds', type=int, default=1, help='go through everything this many times')
    parser.add_argument('--source', help='only this commentary (an id such as wesley)')
    parser.add_argument('--book', help='only this book')
    parser.add_argument('--workers', type=int, default=6)
    args = parser.parse_args(argv)
    base = f'http://127.0.0.1:{args.port}'
    books = [b for b in get(base, 'library')[0]['books'] if not args.book or b['book'] == args.book]
    chapters = [(b['book'], c) for b in books for c in range(1, b['chapters'] + 1)]
    if not chapters:
        sys.exit(f'No chapters (is the server at {base}?)')

    def verses_in(item):
        data, _ = get(base, 'chapter', book=item[0], chapter=item[1])
        return item, max((v['verse'] for v in data['verses']), default=0)

    with concurrent.futures.ThreadPoolExecutor(args.workers) as pool:
        verses = dict(pool.map(verses_in, chapters))
    failed = False
    for round_ in range(1, args.rounds + 1):
        errors, warnings, timings = [], [], []
        by_source = collections.Counter()

        def one(item):
            listing, ms = get(base, 'chapter-commentary', book=item[0], chapter=item[1])
            sources = [s for s in listing['sources'] if not args.source or s['id'] == args.source]
            return check_chapter(base, item[0], item[1], verses[item], sources), sources, ms

        started = time.perf_counter()
        with concurrent.futures.ThreadPoolExecutor(args.workers) as pool:
            for (e, w, t), sources, ms in pool.map(one, chapters):
                errors += e
                warnings += w
                timings += t + [(ms, 'listing', '')]
                by_source.update({s['id']: s['count'] for s in sources})
        took = time.perf_counter() - started
        ms = [t[0] for t in timings]
        print(f'Round {round_}: {len(chapters):,} chapters, {len(timings):,} answers in {took:.1f} s; '
              f'median {statistics.median(ms):.1f} ms, 95th {statistics.quantiles(ms, n=20)[-1]:.1f} ms, '
              f'slowest {max(timings)[0]:.0f} ms ({max(timings)[1]} {max(timings)[2]})')
        print('  entries: ' + ', '.join(f'{k} {v:,}' for k, v in by_source.most_common()))
        print(f'  {len(errors)} errors, {len(warnings)} warnings')
        for line in errors[:40]:
            print('  ERROR ' + line)
        for kind, n in collections.Counter(w.split(': ', 1)[1].split(' (')[0] for w in warnings).most_common():
            print(f'  warning ×{n}: {kind}')
        for line in warnings[:8]:
            print('    e.g. ' + line)
        failed = failed or bool(errors)
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Adds a YouTube video to the library as its own resource: the whole video as a cleaned transcript in the
Obsidian vault (06 Media/<channel>/<date> — <title>.md), every Scripture reference linked, at the moment it
comes up, and checked against NASB95, read into Words of Life with the other sermons (README › Your Obsidian
vault). The procedure, and how to clean a transcript, is the add-youtube-video skill
(.claude/skills/add-youtube-video/SKILL.md); this script does its mechanical steps:

    python3 scripts/yt_library.py fetch URL                # captions + whisper into .local/yt/<id>/, and work.md
    python3 scripts/yt_library.py listen ID 31:40 [32:10]  # whisper a stretch again, for a word neither caught
    python3 scripts/yt_library.py build ID                 # clean.txt -> note.md, with every check
    python3 scripts/yt_library.py install ID               # into the vault, then the vault and meaning indexes

The work folder keeps the captions, whisper's transcript, the cleaned text and the note (the audio only until
install), so a note can be rebuilt later. Transcripts are copyrighted: they stay on this Mac (.local is ignored).

clean.txt, written by hand from work.md: one paragraph per block, each opening with its moment, blocks
separated by a blank line (clean-*.txt files are read too, so parts can be cleaned separately):

    @94
    And you can only see that when you understand what the psalm is describing: {Psalm 82:1}, …

    {Psalm 82:1}            a reference the speaker names, linked where it is said
    {Isaiah 47:10|47:10}    the same, shown as the speaker said it (a verse only)
    {+Job 1:6; Job 2:1}     passages read or described without being named, added in parentheses
"""
import argparse
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from server import library, spoken, vault  # noqa: E402
from server.references import parse_reference  # noqa: E402
from server.store import DEFAULT_HOME  # noqa: E402

WORK = ROOT / '.local/yt'
MODELS = Path.home() / '.cache/whisper-cpp/models'
MEDIA = '06 Media'
ONE_CHAPTER = {'Obadiah', 'Philemon', '2 John', '3 John', 'Jude'}
PARAGRAPH = (45, 80)  # seconds: a paragraph ends at the first sentence end after 45 s, or at 80 s
SPARE = 10**9  # bytes to leave free on the disk; an hour's audio and its WAV take about 170 MB
MARKER = re.compile(r'\{(\+?)([^{}]+)\}')
# Words whisper mishears without a hint ("alohin" for Elohim, 2026-10-05), and how references are written.
GLOSSARY = ('Yahweh, Elohim, Septuagint, Masoretic, Pentecost, Nephilim, Melchizedek, Gethsemane, Ecclesiastes, '
            'Habakkuk, Zephaniah. Romans 8:28, Psalm 23:1, 1 Corinthians 13.')


# ---------------------------------------------------------------------------- small helpers

def clock(s):
    s = int(s)
    return f'{s // 3600}:{s % 3600 // 60:02d}:{s % 60:02d}' if s >= 3600 else f'{s // 60}:{s % 60:02d}'


def seconds(stamp):
    total = 0
    for part in str(stamp).split(':'):
        total = total * 60 + int(part)
    return total


def safe(name):
    return re.sub(r'[\\/:*?"<>|#^\[\]]', ' ', name).replace('  ', ' ').strip(' .')[:150]


def video_id(text):
    m = re.search(r'(?:v=|youtu\.be/|shorts/|live/|embed/)([\w-]{11})', text) or re.fullmatch(r'([\w-]{11})', text.strip())
    if not m:
        sys.exit(f'Not a YouTube link or video ID: {text}')
    return m[1]


def workdir(text):
    d = WORK / video_id(text)
    if not (d / 'meta.json').exists():
        sys.exit(f'No work folder for {text}: run fetch first')
    return d


def load(d, name):
    return json.loads((d / name).read_text(encoding='utf-8'))


def save(d, name, data):
    (d / name).write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding='utf-8')


def vault_dir(args):
    return Path(args.vault or os.environ.get('WORDS_OF_LIFE_VAULT') or vault.DEFAULT_VAULT).expanduser()


def ytdlp():
    """The newest yt-dlp through uv (Homebrew's older one got HTTP 403 on audio, 2026-10-05), else the one on PATH."""
    uvx = shutil.which('uvx') or str(Path.home() / '.local/bin/uvx')
    if Path(uvx).exists():
        return [uvx, '--from', 'yt-dlp[default]@latest', 'yt-dlp']
    if shutil.which('yt-dlp'):
        return ['yt-dlp', '--no-update']
    sys.exit('Needs yt-dlp: uv (~/.local/bin/uvx) or Homebrew yt-dlp')


def run_ytdlp(*args, tries=3):
    """yt-dlp's output. YouTube refuses a download now and then (HTTP 403) and lets the next one through, so
    it tries again; the last error is shown if every try fails."""
    for n in range(tries):
        done = subprocess.run([*ytdlp(), *args], capture_output=True, text=True)
        if done.returncode == 0:
            return done.stdout
        if n + 1 < tries:
            print(f'  yt-dlp failed; trying again ({n + 2} of {tries})', flush=True)
            time.sleep(5 * (n + 1))
    sys.exit('yt-dlp failed:\n' + '\n'.join(done.stderr.strip().splitlines()[-6:]))


def existing(vlt, vid, besides=None):
    """Notes in the vault's media folder for this video already (a raw yt-ingest transcript, say)."""
    hits = []
    for path in sorted((vlt / MEDIA).rglob('*.md')):
        with open(path, encoding='utf-8', errors='replace') as f:
            if vid in f.read(2000) and path != besides:
                hits.append(path)
    return hits


def note_path(vlt, meta):
    return vlt / MEDIA / safe(meta['folder']) / f"{meta['date']} — {safe(meta['title'])}.md"


# ---------------------------------------------------------------------------- transcripts

def caption_words(path):
    """[(seconds, word or phrase)] from a json3 caption file (automatic captions carry each word's moment)."""
    words = []
    for ev in json.loads(path.read_text(encoding='utf-8')).get('events', []):
        for sg in ev.get('segs', []):
            text = ' '.join(sg.get('utf8', '').split())
            if text and text != '[Music]':
                words.append(((ev['tStartMs'] + sg.get('tOffsetMs', 0)) / 1000, text))
    return words


def caption_segments(words, span=5):
    """Caption words gathered into segments of about `span` seconds, for the reference detector."""
    out, cur, began = [], [], None
    for t, w in words:
        if began is None:
            began = t
        cur.append(w)
        if t - began >= span:
            out.append((began, t, ' '.join(cur)))
            cur, began = [], None
    if cur:
        out.append((began, words[-1][0], ' '.join(cur)))
    return out


def whisper_segments(path):
    """[(start, end, text)] a sentence each, from whisper's word timings (its own segments can stop mid-sentence
    every few seconds); without them, whisper's segments."""
    data = json.loads(path.read_text(encoding='utf-8', errors='replace'))
    out, words, began, last = [], [], None, 0
    for s in data.get('transcription', []):
        tokens = [t for t in s.get('tokens') or [] if not re.fullmatch(r'\[_[A-Z_]+_?\d*\]', t['text'].strip())]
        if not tokens:
            if s.get('text', '').strip():
                out.append((s['offsets']['from'] / 1000, s['offsets']['to'] / 1000, ' '.join(s['text'].split())))
            continue
        for t in tokens:
            if began is None:
                began = t['offsets']['from'] / 1000
            words.append(t['text'])
            last = t['offsets']['to'] / 1000
            if t['text'].strip().rstrip('"”’)').endswith(('.', '?', '!')):
                out.append((began, last, ' '.join(''.join(words).split())))
                words, began = [], None
    if words:
        out.append((began, last, ' '.join(''.join(words).split())))
    return [(a, b, t) for a, b, t in out if t]


def model_path(name):
    if name:
        path = MODELS / f'ggml-{name}.bin'
        if not path.exists():
            sys.exit(f'No whisper model {name} in {MODELS}')
        return path
    for name in ('large-v3-turbo', 'medium.en', 'small.en'):
        if (MODELS / f'ggml-{name}.bin').exists():
            return MODELS / f'ggml-{name}.bin'
    sys.exit(f'No whisper model in {MODELS}')


def whisper(audio, out_prefix, model, prompt, start=None, end=None):
    """Runs whisper.cpp on the audio (or a stretch of it) and writes <out_prefix>.json."""
    with tempfile.TemporaryDirectory() as tmp:
        wav = Path(tmp) / 'audio.wav'
        cut = (['-ss', str(start)] if start is not None else []) + (['-to', str(end)] if end is not None else [])
        subprocess.run(['ffmpeg', '-nostdin', '-loglevel', 'error', *cut, '-i', str(audio), '-ar', '16000', '-ac', '1', str(wav)], check=True)
        command = ['whisper-cli', '-m', str(model), '-f', str(wav), '-t', str(max(2, (os.cpu_count() or 4) - 2)),
                   '-ojf', '-of', str(out_prefix), '-np']
        if prompt:
            command += ['--prompt', prompt]
        subprocess.run(command, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def windows(segments, chapters):
    """Paragraphs to clean: [(start, end)], each ending at a sentence's end (PARAGRAPH), and starting
    afresh at each of the video's own chapters."""
    low, high = PARAGRAPH
    starts = sorted(c['start'] for c in chapters if c['start'] > 1)
    out, began, last = [], None, 0
    for a, b, t in segments:
        if began is not None and any(began + 3 < c <= a for c in starts):  # a chapter starts here
            out.append((began, last))
            began = None
        if began is None:
            began = a
        last = b
        if (b - began >= low and t.rstrip('"”’').endswith(('.', '?', '!'))) or b - began >= high:
            out.append((began, b))
            began = None
    if began is not None:
        out.append((began, last))
    return out


def detected(d, counts, texts):
    """What server/spoken.py hears in whisper's transcript and in the captions:
    [(book, chapter, verse or None, seconds, last verse or None, source)]."""
    verses = lambda b, c: texts.get((b, c))  # noqa: E731
    found = []
    if (d / 'whisper.json').exists():
        found += [(*r, 'whisper') for r in spoken.references(whisper_segments(d / 'whisper.json'), counts, None, None, verses)]
    if (d / 'captions.json3').exists():
        found += [(*r, 'captions') for r in spoken.references(caption_segments(caption_words(d / 'captions.json3')), counts, None, None, verses)]
    return found


def ref_text(b, c, v, last):
    name = 'Psalm' if b == 'Psalms' else b
    return f'{name} {c}' + (f':{v}' if v else '') + (f'–{last}' if last else '')


# ---------------------------------------------------------------------------- fetch

def fetch(args):
    vid = video_id(args.url)
    url = f'https://www.youtube.com/watch?v={vid}'
    vlt = vault_dir(args)
    dupes = existing(vlt, vid)
    if dupes and not args.anyway:
        print('This video is in the vault already:')
        for p in dupes:
            print(f'  {p.relative_to(vlt)}')
        sys.exit('Read it first. To make a cleaned transcript in its place anyway (the author\'s call), fetch again with --anyway.')
    d = WORK / vid
    d.mkdir(parents=True, exist_ok=True)
    print(f'Work folder: {d.relative_to(ROOT)}', flush=True)

    info = json.loads(run_ytdlp('-J', '--skip-download', url))
    day = info.get('upload_date') or ''
    meta = {'title': info.get('title') or vid, 'channel': info.get('channel') or info.get('uploader') or 'YouTube',
            'speaker': info.get('channel') or info.get('uploader') or '',
            'date': f'{day[:4]}-{day[4:6]}-{day[6:]}' if len(day) == 8 else 'undated',
            'duration': clock(info.get('duration') or 0), 'url': url, 'video_id': vid,
            'folder': info.get('channel') or info.get('uploader') or 'YouTube',
            'topics': [], 'translation': '', 'cleaned_by': 'Claude',
            'chapters': [{'start': int(c['start_time']), 'title': c['title']} for c in info.get('chapters') or []],
            'description': info.get('description') or ''}
    # A channel already in the vault keeps its folder ("Gospel in Life"), whatever its name's spelling now.
    folders = {p.name.lower(): p.name for p in (vlt / MEDIA).iterdir() if p.is_dir()} if (vlt / MEDIA).is_dir() else {}
    meta['folder'] = folders.get(meta['folder'].lower(), meta['folder'])
    if (d / 'meta.json').exists():  # keep what was set by hand (speaker, topics, translation) on a second fetch
        old = load(d, 'meta.json')
        meta.update({k: old[k] for k in ('speaker', 'topics', 'translation', 'cleaned_by', 'folder', 'title') if old.get(k)})

    subs, auto = info.get('subtitles') or {}, info.get('automatic_captions') or {}
    manual = next((k for k in ('en', 'en-US', 'en-GB', 'en-CA', *subs) if k in subs and k.startswith('en')), None)
    lang = manual or next((k for k in ('en-orig', 'en') if k in auto), None)
    meta['captions'] = 'manual' if manual else 'auto' if lang else 'none'
    if lang:
        for old in d.glob('captions*.json3'):
            old.unlink()
        run_ytdlp('--skip-download', '--write-subs' if manual else '--write-auto-subs', '--sub-langs', lang,
                  '--sub-format', 'json3', '-o', str(d / 'captions'), url)
        got = next(d.glob('captions*.json3'), None)
        if got:
            got.rename(d / 'captions.json3')
        print(f"Captions: {'the channel’s own subtitles' if manual else 'YouTube’s automatic captions'} ({lang})", flush=True)
    else:
        print('Captions: none on YouTube; whisper only', flush=True)

    meta['whisper'] = ''
    if not args.no_whisper:
        if shutil.disk_usage(d).free < SPARE:
            sys.exit(f'Less than {SPARE // 10**9} GB free on the disk: free some space, or fetch with --no-whisper')
        audio = next((a for a in d.glob('audio.*') if a.suffix != '.part'), None)
        if not audio:
            run_ytdlp('-f', 'bestaudio', '-o', str(d / 'audio.%(ext)s'), url)
            audio = next((a for a in d.glob('audio.*') if a.suffix != '.part'), None)
            if not audio:
                sys.exit('yt-dlp said it was done, but there is no audio file')
        model = model_path(args.model)
        first_line = next((l for l in meta['description'].splitlines() if l.strip() and 'http' not in l), '')
        prompt = ' '.join(filter(None, [f"{meta['title']}.", first_line[:200], args.prompt, GLOSSARY]))
        print(f'Transcribing with whisper ({model.stem[5:]}): about a tenth of the video’s length…', flush=True)
        whisper(audio, d / 'whisper', model, prompt)
        meta['whisper'] = model.stem[5:]
    save(d, 'meta.json', meta)
    write_work(d, meta, vlt)


def write_work(d, meta, vlt=vault.DEFAULT_VAULT):
    """work.md: each paragraph's whisper and caption text side by side, to clean from."""
    words = caption_words(d / 'captions.json3') if (d / 'captions.json3').exists() else []
    if (d / 'whisper.json').exists():
        segments = whisper_segments(d / 'whisper.json')
    else:
        segments = caption_segments(words, span=0)
    if not segments:
        sys.exit('Nothing to clean: no captions and no whisper transcript')
    cuts = windows(segments, meta['chapters'])
    chapters = {c['start']: c['title'] for c in meta['chapters']}
    lines = [f"# {meta['title']}: work file", '',
             'Clean each paragraph into clean.txt, opening it with its @ line (see the add-youtube-video skill).',
             'W is whisper, YT the captions; where they differ, the one that makes sense in context is usually right.', '']
    raw = 0
    for n, (a, b) in enumerate(cuts):
        nxt = cuts[n + 1][0] if n + 1 < len(cuts) else 10**6
        for start, title in chapters.items():
            if a - 1 <= start < nxt - 1:
                lines += [f'## Chapter: {title}', '']
        w = ' '.join(t for s, e, t in segments if a <= s < nxt) if (d / 'whisper.json').exists() else ''
        yt = ' '.join(t for s, t in words if a - 0.5 <= s < nxt - 0.5)
        raw += len((w or yt).split())
        lines += [f'### {n} · {clock(a)} · @{int(a)}'] + ([f'W: {w}'] if w else []) + ([f'YT: {yt}'] if yt else []) + ['']
    (d / 'work.md').write_text('\n'.join(lines), encoding='utf-8')
    save(d, 'windows.json', [[int(a), int(b)] for a, b in cuts])

    counts, texts = spoken.verse_counts(DEFAULT_HOME), spoken.verse_texts(DEFAULT_HOME)
    heard = {}
    for b, c, v, at, last, source in detected(d, counts, texts):
        heard.setdefault((b, c, v, last), []).append((at, source))
    print(f"\n{meta['title']} — {meta['channel']} · {meta['date']} · {meta['duration']}")
    print(f'{len(cuts)} paragraphs, about {raw:,} words: {(d / "work.md").relative_to(ROOT)}')
    if meta['chapters']:
        print(f"{len(meta['chapters'])} chapters: " + '; '.join(c['title'] for c in meta['chapters']))
    print(f'\nThe detector heard {len(heard)} references (a start, not the list):')
    for (b, c, v, last), hits in sorted(heard.items(), key=lambda h: min(at for at, _ in h[1])):
        print(f"  {clock(min(at for at, _ in hits)):>7}  {ref_text(b, c, v, last):24} {'/'.join(sorted({s for _, s in hits}))}")
    hubs = sorted(p.stem for p in (vlt / '00 Index/Topics').glob('*.md'))
    print('\nTopic hubs for meta.json "topics": ' + ', '.join(hubs))
    print(f"\nDescription:\n{meta['description'][:1500]}")


# ---------------------------------------------------------------------------- listen

def listen(args):
    d = workdir(args.video)
    audio = next((a for a in d.glob('audio.*') if a.suffix != '.part'), None)
    if not audio:
        sys.exit('The audio is gone (install deletes it): fetch again for it')
    start = seconds(args.start)
    end = seconds(args.end) if args.end else start + 30
    with tempfile.TemporaryDirectory() as tmp:
        for model in [model_path(args.model)] + ([MODELS / 'ggml-small.en.bin'] if args.both and not args.model else []):
            whisper(audio, Path(tmp) / 'clip', model, args.prompt, start, end)
            print(f'{model.stem[5:]}:')
            for a, b, t in whisper_segments(Path(tmp) / 'clip.json'):
                print(f'  {clock(start + a):>7}  {t}')
    words = caption_words(d / 'captions.json3') if (d / 'captions.json3').exists() else []
    print('captions:\n  ' + ' '.join(t for s, t in words if start <= s < end))


# ---------------------------------------------------------------------------- build

class Problems:
    def __init__(self):
        self.errors, self.warnings, self.notes = [], [], []


def parse_clean(d):
    """[(seconds, text)] from clean.txt and any clean-*.txt, in time order."""
    files = sorted(d.glob('clean*.txt'))
    if not files:
        sys.exit(f'No clean.txt in {d.relative_to(ROOT)}: clean work.md into it first')
    paras = []
    for path in files:
        for block in re.split(r'\n\s*\n', path.read_text(encoding='utf-8').strip()):
            head, _, text = block.strip().partition('\n')
            m = re.fullmatch(r'@(\d+(?::\d\d){0,2})', head.strip())
            if not m:
                sys.exit(f'{path.name}: a paragraph without its @ line: {block[:80]}')
            paras.append((seconds(m[1]), ' '.join(text.split())))
    paras.sort()
    return paras


def build(args):
    d = workdir(args.video)
    meta = load(d, 'meta.json')
    url = meta['url']
    home = Path(args.data_home or DEFAULT_HOME)
    books = vault.bible_books(home)
    counts, texts = spoken.verse_counts(home), spoken.verse_texts(home)
    if not counts:
        sys.exit(f'No NASB95 study in {home} to check references against')
    p = Problems()
    paras = parse_clean(d)
    for (a, _), (b, _) in zip(paras, paras[1:]):
        if a == b:
            p.errors.append(f'two paragraphs open at {clock(a)}')

    def parse(ref):
        parsed = parse_reference(ref.replace('–', '-').replace('—', '-'), books)
        if not parsed or 'ref' not in parsed:
            p.errors.append(f'not a reference: {{{ref}}}')
            return None
        r = parsed['ref']
        b, c, v, ec, ev = r['book'], r['chapter'], r.get('verse'), r.get('endChapter', r['chapter']), r.get('endVerse')
        for ch in range(c, ec + 1):
            if not counts.get((b, ch)):
                p.errors.append(f'{{{ref}}}: NASB95 has no {b} {ch}')
                return None
        if v and max(v, ev or v) > counts[(b, c)]:
            p.errors.append(f'{{{ref}}}: NASB95’s {b} {c} has {counts[(b, c)]} verses')
            return None
        return b, c, v, ec, ev

    def label_of(b, c, v, ec, ev):
        name = 'Psalm' if b == 'Psalms' else b
        if v:
            return (f'{name} {v}' if b in ONE_CHAPTER else f'{name} {c}:{v}') + (f'–{ev}' if ev else '')
        return f'{name} {c}' + (f'–{ec}' if ec != c else '')

    def target(b, c, v):
        return (f'{b} {c:03d}' if b == 'Psalms' else f'{b} {c:02d}') + (f'#^v{v}' if v else '')

    words = caption_words(d / 'captions.json3') if (d / 'captions.json3').exists() else []
    found = []  # (seconds, key, added)
    heard = detected(d, counts, texts)
    out = []
    chapters = sorted(meta.get('chapters') or [], key=lambda c: c['start'])
    for n, (at, text) in enumerate(paras):
        end = paras[n + 1][0] if n + 1 < len(paras) else at + 90
        bare = MARKER.sub('', text)
        size = len(bare) or 1

        def spoken_at(pos):
            """When the sentence holding a reference starts (a quotation it follows starts its sentence), by its
            share of the paragraph's words: speech keeps a steady pace. Two seconds early, to hear it from the start."""
            before = text[:pos].rstrip()
            if before.endswith(('"', '”')):
                pos = max(text.rfind('"', 0, len(before) - 1), text.rfind('“', 0, len(before) - 1))
            start = max(text.rfind(s, 0, pos) for s in ('. ', '? ', '! ', '; ', ': '))
            start = 0 if start < 0 else start + 2
            return max(at, int(at + len(MARKER.sub('', text[:start])) / size * (end - at)) - 2)

        def moment(key, pos):
            b, c, v, ec, ev = key
            for hb, hc, hv, hat, _, _ in heard:  # the detector's moment, when it heard this one in this paragraph
                if (hb, hc, hv) == (b, c, v) and at - 2 <= hat < end:
                    return max(at, int(hat))
            return spoken_at(pos)

        def marker(m):
            if m[1] == '+':
                links = []
                for ref in m[2].split(';'):
                    key = parse(ref.strip())
                    if key:
                        found.append((spoken_at(m.start()), key, True))
                        links.append(f'[[{target(*key[:3])}|{label_of(*key)}]]')
                return '(' + '; '.join(links) + ')'
            ref, _, shown = m[2].partition('|')
            key = parse(ref.strip())
            if not key:
                return m[0]
            if shown.strip() and not key[2]:
                p.errors.append(f'{{{m[2]}}}: a label of its own only works on a verse (the app reads a chapter link by its label)')
            found.append((moment(key, m.start()), key, False))
            return f'[[{target(*key[:3])}|{shown.strip() or label_of(*key)}]]'

        linked = MARKER.sub(marker, text)
        if re.search(r'[{}]', linked):
            p.errors.append(f'{clock(at)}: a brace left over: {linked[:100]}')
        if (linked.count('"') + linked.count('“') + linked.count('”')) % 2:
            p.notes.append(f'{clock(at)}: an odd number of quotation marks (fine where a quotation runs on into the next paragraph)')
        said = [t for s, t in words if at - 0.5 <= s < end - 0.5]
        said_words = len(' '.join(said).split())
        if said_words >= 40:
            ratio = len(bare.split()) / said_words
            if not 0.8 <= ratio <= 1.15:
                p.warnings.append(f'{clock(at)}: {len(bare.split())} words cleaned from {said_words} in the captions ({ratio:.0%}): '
                                  f'{"something left out?" if ratio < 0.8 else "something added, or a paragraph opening at the wrong moment?"}')
        for c in chapters:
            if at - 1 <= c['start'] < end - 1:
                out.append(f"### {c['title']}\n")
        out.append(f'[**{clock(at)}**]({url}&t={at}) {linked}\n')
    cut = load(d, 'windows.json') if (d / 'windows.json').exists() else []
    starts = [a for a, _ in paras]
    if cut and starts[0] > cut[0][0] + 15:
        p.errors.append(f'the transcript starts at {clock(starts[0])}; work.md at {clock(cut[0][0])}')
    if cut and starts[-1] < cut[-1][0] - 15:
        p.errors.append(f'the transcript stops at {clock(starts[-1])}; work.md runs to {clock(cut[-1][1])}')
    for a, b in zip(starts, starts[1:]):
        if b - a > 120:
            p.warnings.append(f'{clock(a)}: one paragraph for {b - a} seconds: is a paragraph missing after it?')

    # Each passage once, at its first moment, in the order they come up.
    first = {}
    for at, key, added in found:
        if key not in first or at < first[key][0]:
            first[key] = (at, added)
    entries = sorted(first.items(), key=lambda e: (e[1][0], [x or 0 for x in e[0][1:]], e[0][0]))

    def covered(b, c, v):
        for (kb, kc, kv, kec, kev) in first:
            if kb != b or not kc <= c <= kec:
                continue
            if v is None or kv is None or (kc == c and kv <= v <= (kev or kv)):
                return True
        return False

    for b, c, v, at, last, source in heard:
        if not covered(b, c, v):
            p.warnings.append(f'{clock(at)}: the detector heard {ref_text(b, c, v, last)} ({source}), not marked: '
                              'mark it, or confirm it’s a mishearing')
    for at, text in paras:
        masked = MARKER.sub(lambda m: ' ' * len(m[0]), text)
        for m in re.finditer(r'(?<![\w])((?:[123] )?(?:' + '|'.join(re.escape(n) for n in vault.BOOK_NAMES if n[0].isalpha()) +
                             r'))\.? (\d{1,3})(?::(\d{1,3}))?\b', masked):
            parsed = parse_reference(m[0], books)
            if parsed and 'ref' in parsed:
                r = parsed['ref']
                if not covered(r['book'], r['chapter'], r.get('verse')):
                    p.warnings.append(f'{clock(at)}: “{m[0]}” is in the text but not marked')

    lines = [f'- [[{target(*key[:3])}|{label_of(*key)}]] (at [{clock(at)}]({url}&t={at}))' for key, (at, _) in entries]
    sources = ('the channel’s own subtitles' if meta.get('captions') == 'manual' else
               'YouTube’s captions' if meta.get('captions') == 'auto' else '')
    if meta.get('whisper'):
        sources = f'{sources} and a whisper transcription, checked against each other' if sources else 'a whisper transcription'
    fields = {'title': meta['title'], 'channel': meta['channel'], 'speaker': meta.get('speaker') or meta['channel'],
              'date': meta['date'], 'duration': meta['duration'], 'url': url, 'video_id': meta['video_id'],
              'topics': meta.get('topics') or [], 'captions': 'cleaned', 'type': 'video-transcript', 'status': 'cleaned',
              'cleaned_by': meta.get('cleaned_by') or 'Claude', 'cleaned': date.today().isoformat()}
    plain_fields = {'date', 'duration', 'url', 'video_id', 'cleaned'}
    note = ['---'] + [f'{k}: {v}' if k in plain_fields else f'{k}: {json.dumps(v, ensure_ascii=False)}' for k, v in fields.items()] + ['---']
    note += [f"# {meta['title']}", '',
             f"> **{meta['channel']}** · {meta['date']} · {meta['duration']}"
             + (f" · {fields['speaker']}" if fields['speaker'] != meta['channel'] else '') + f' · [Watch]({url})', '']
    if fields['topics']:
        note += ['**Topics:** ' + ' · '.join(f'[[{t}]]' for t in fields['topics']), '']
    translation = f" (mostly the {meta['translation']})" if meta.get('translation') else ''
    note += ['> [!note] Cleaned transcript',
             f'> The whole video, cleaned up by {fields["cleaned_by"]} from {sources}: punctuation, paragraphs, names and spellings '
             'fixed, filler words and false starts taken out; nothing summarised or left out. Scripture is quoted as the '
             f'speaker reads it{translation}. A reference in parentheses gives the passage the speaker reads or describes '
             'without naming it. Each paragraph opens the video at that moment.', '',
             f'## Scripture referenced ({len(lines)})', '', *lines, '', '## Transcript', '', *out]
    body = '\n'.join(note).rstrip() + '\n'

    # Read it as the app will, from a vault of its own: every listed reference, each with its moment, nothing else.
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / MEDIA / safe(meta['folder']) / 'note.md'
        path.parent.mkdir(parents=True)
        path.write_text(body, encoding='utf-8')
        doc, cited = vault.read_document(path, Path(tmp), 'sermon', 'sermon', vault.Refs(books, home))
        listed = {library.label(*vault.Refs(books).span(parse_reference(label_of(*key).replace('–', '-'), books)['ref'])) for key in first}
        extra = [f'{c[3]} at {clock(c[4])}' if c[4] is not None else c[3] for c in cited if c[3] not in listed]
        if extra:
            p.warnings.append(f'the app also hears {", ".join(extra)} in the text: mark it, or reword so it isn’t misheard')
        if any(c[4] is None for c in cited):
            p.errors.append('references without a moment: ' + ', '.join(c[3] for c in cited if c[4] is None))

    report = [f"{meta['title']}: {len(paras)} paragraphs, {sum(len(MARKER.sub('', t).split()) for _, t in paras):,} words, "
              f"{len(entries)} references ({sum(1 for _, (_, a) in entries if a)} added)", '',
              'Each reference with NASB95 (+ added: read each and confirm it is the passage meant):']
    for key, (at, added) in entries:
        b, c, v, ec, ev = key
        verse_text = ' '.join(texts.get((b, c), {}).get(x, '') for x in range(v, (ev or v) + 1)) if v else '(the chapter)'
        report.append(f"{'+' if added else ' '} {clock(at):>7}  {label_of(*key):24} {verse_text[:200]}")
    for title, items in (('ERRORS', p.errors), ('Check', p.warnings), ('Notes', p.notes)):
        if items:
            report += ['', f'{title} ({len(items)}):'] + [f'  {i}' for i in items]
    (d / 'check.txt').write_text('\n'.join(report) + '\n', encoding='utf-8')
    print('\n'.join(report))
    if p.errors:
        (d / 'note.md').unlink(missing_ok=True)
        sys.exit(f'\nNot built: fix the errors above in clean.txt (full report in {(d / "check.txt").relative_to(ROOT)})')
    (d / 'note.md').write_text(body, encoding='utf-8')
    print(f'\nBuilt {(d / "note.md").relative_to(ROOT)}' + (' (look at each Check item first)' if p.warnings else ''))


# ---------------------------------------------------------------------------- install

def install(args):
    d = workdir(args.video)
    meta = load(d, 'meta.json')
    note = d / 'note.md'
    if not note.exists() or any(f.stat().st_mtime > note.stat().st_mtime for f in [*d.glob('clean*.txt'), d / 'meta.json']):
        sys.exit('note.md is missing or older than clean.txt or meta.json: build first')
    vlt = vault_dir(args)
    target = note_path(vlt, meta)
    others = existing(vlt, meta['video_id'], besides=target)
    if (target.exists() or others) and not args.replace:
        for path in [target] * target.exists() + others:
            print(f'Already in the vault: {path.relative_to(vlt)}')
        sys.exit('Nothing written. Only with the author’s OK: install again with --replace (the old note is kept in the work folder).')
    for path in [target] * target.exists() + others:
        backup = d / 'replaced' / path.name
        backup.parent.mkdir(exist_ok=True)
        shutil.copy2(path, backup)
        if path != target:
            path.unlink()
        print(f'Replaced {path.relative_to(vlt)} (a copy is in {backup.relative_to(ROOT)})')
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + '.part')
    shutil.copyfile(note, temp)
    temp.replace(target)
    print(f'Wrote {target.relative_to(vlt)}', flush=True)
    for audio in d.glob('audio.*'):
        audio.unlink()
    if args.no_index:
        return
    env = {**os.environ, 'PYTHONPATH': str(ROOT)}
    vault_args = ['--vault', str(vlt)] if args.vault else []
    subprocess.run([sys.executable, '-m', 'server.vault', *vault_args], cwd=ROOT, env=env, check=True)
    print('Search by meaning: indexing the new passages (Ollama)…', flush=True)
    meaning = subprocess.run([sys.executable, '-m', 'server.meaning', '--vault'], cwd=ROOT, env=env, capture_output=True, text=True)
    print((meaning.stdout.strip().splitlines() or ['(no output)'])[-1] if meaning.returncode == 0
          else f'  not indexed ({meaning.stderr.strip()[-200:]}); the app does it in the background later')
    db = sqlite3.connect(f'file:{vault.database(DEFAULT_HOME)}?mode=ro', uri=True)
    try:
        row = db.execute('SELECT id, (SELECT COUNT(*) FROM refs WHERE doc=documents.id) FROM documents WHERE path=?',
                         (target.relative_to(vlt).as_posix(),)).fetchone()
    finally:
        db.close()
    if not row:
        sys.exit('The vault index doesn’t have it: run python3 -m server.vault and look at what it says')
    print(f"In the library: document {row[0]}, {row[1]} references. Mac app: Obsidian vault (⇧⌘O), or any verse it cites; "
          'iPhone and iPad once the Mac app has sent the new vault index (every 15 minutes while it runs).')


def main(argv=None):
    parser = argparse.ArgumentParser(description='Add a YouTube video to the library as a cleaned transcript (add-youtube-video skill).')
    parser.add_argument('--vault', help='the Obsidian vault (default ~/40 Notes 3.0 (obsidian), or WORDS_OF_LIFE_VAULT)')
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('fetch', help='captions, audio and whisper into .local/yt/<id>/, and work.md to clean from')
    p.add_argument('url')
    p.add_argument('--model', help='whisper model (default: the best in ~/.cache/whisper-cpp/models)')
    p.add_argument('--no-whisper', action='store_true', help='captions only (faster; no second transcript to check against)')
    p.add_argument('--prompt', default='', help='names whisper should expect, from the description or a first look ("Ugarit, Heiser")')
    p.add_argument('--anyway', action='store_true', help='fetch even though the vault has a note for this video')
    p = sub.add_parser('listen', help='whisper a stretch again, for a word neither transcript caught')
    p.add_argument('video')
    p.add_argument('start', help='m:ss or seconds')
    p.add_argument('end', nargs='?', help='default: 30 seconds on')
    p.add_argument('--model')
    p.add_argument('--prompt', default='', help='names or words to expect ("Elohim, Ugarit")')
    p.add_argument('--both', action='store_true', help='with small.en as well as the best model')
    p = sub.add_parser('build', help='clean.txt into note.md, with every check')
    p.add_argument('video')
    p.add_argument('--data-home', help='where the NASB95 study is (default: the app’s data home)')
    p = sub.add_parser('install', help='into the vault, then the vault and meaning indexes')
    p.add_argument('video')
    p.add_argument('--replace', action='store_true', help='replace a note for this video already in the vault (the author’s OK first)')
    p.add_argument('--no-index', action='store_true', help='write the note only')
    args = parser.parse_args(argv)
    {'fetch': fetch, 'listen': listen, 'build': build, 'install': install}[args.command](args)


if __name__ == '__main__':
    main()

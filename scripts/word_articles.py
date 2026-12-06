"""Write native/WordsOfLife/Model/WordArticles.swift: the Translation Words articles checked against a
word's usual meaning (lane word-study-learner, 2026-10-19).

The word study shows an article's opening as "What it's getting at" only from this table. A rule
proposed articles for each word used 20+ times (those whose title names the word's most used UBS
meaning, when one title did; every article with that title, since Translation Words splits some by
meaning). Each pair was then read against the meaning twice: a first pass, and after Codex's third
review a stricter one asking that the article fit every use the meaning covers. Only pairs both
approve are written, less any a third reading (after Codex's fourth review) found to explain less
than the meaning covers. A meaning is named by its UBS entry and number (lemma, ord); an article by its
title and how its opening begins.

    python3 scripts/word_articles.py <candidates2.json> <first-pass dir> <second-pass verdicts>... > native/WordsOfLife/Model/WordArticles.swift

candidates2.json: [{strong, lemma, sense, title, articles: [{id, opening}]}];
first-pass dir: tw_audit.json and tw_verdict_*.json (approve/reject by strong and title);
second-pass verdicts: [{strong, verdict, id}].
"""
import glob
import json
import os
import sys


def swift_string(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


# Pairs Codex's fourth review read as narrower than the meaning they'd explain (2026-10-19): G0032
# angels (the devil's too), H2617 hesed (between friends, not only kin), H3722 (cleansing a house),
# H5046 and G0518 (telling what will happen, announcing what to do, not only reporting).
# And H0894 (the article is on the tower of Babel; the word mostly names Babylon) and H8111 (the article
# is on the city of Samaria; the word often names the whole northern kingdom).
# Codex's fifth review: G0622 (ruin, not only cease to exist), G0975 (book, not only a scroll), G3162
# (a dagger too), G4678 and G4680 (the world's wisdom too), H5275 (shoes, not only sandals).
DROPPED = {'G0032', 'H2617', 'H3722', 'H5046', 'G0518', 'H0894', 'H8111',
           'G0622', 'G0975', 'G3162', 'G4678', 'G4680', 'H5275',
           # Codex's sixth: H4159 (a false prophet's signs too), H4196 (incense altars too), H8659
           # (Tarshish as a region too, not only a port).
           'H4159', 'H4196', 'H8659'}


def first_pass(folder):
    """The first reading's approvals, by word and article id."""
    approved = set()
    for path in glob.glob(os.path.join(folder, 'tw_verdict_*.json')):
        for v in json.load(open(path)):
            if v['verdict'] == 'approve':
                approved.add((v['strong'], v['id']))
    return approved


def opening(text, size=60):
    """How the article's opening begins as the app shows it (WordMeaning.lead drops the bullets)."""
    plain = ' '.join(part.strip() for part in text.strip().lstrip('•').split('•') if part.strip())
    return plain[:size].rstrip()


def later_pass(folder, prefix):
    """A later reading's keeps (tw3_, then tw4_): every pair it read must be kept by it, and every
    pair the table would hold must have been read, or the script stops (a missing file once
    restored every pair a reading had dropped)."""
    paths = sorted(glob.glob(os.path.join(folder, f'{prefix}_audit_*.json')))
    if not paths:
        sys.exit(f'no {prefix} readings in {folder}')
    read, kept = set(), set()
    for path in paths:
        verdicts = path.replace('_audit_', '_verdict_')
        if not os.path.exists(verdicts):
            sys.exit(f'{verdicts} is missing')
        items = json.load(open(path))
        answers = json.load(open(verdicts))
        if [i['strong'] for i in items] != [v['strong'] for v in answers]:
            sys.exit(f'{verdicts} doesn\'t answer {path} item for item')
        read |= {i['strong'] for i in items}
        kept |= {v['strong'] for v in answers if v['verdict'] == 'keep'}
    return read, kept


def main(argv):
    candidates = {c['strong']: c for c in json.load(open(argv[1]))}
    approved_first = first_pass(argv[2])
    # Both later readings are required, whole (a missing one once restored every pair it dropped).
    readings = [later_pass(argv[2], prefix) for prefix in ('tw3', 'tw4')]
    rows = {}
    for path in argv[3:]:
        for v in json.load(open(path)):
            c = candidates.get(v['strong'])
            if not c or v['verdict'] != 'approve' or v.get('id') is None:
                continue
            # Both readings approved this same article for this word.
            if (c['strong'], v['id']) not in approved_first or c['strong'] in DROPPED:
                continue
            # Each later reading, in turn, read the pairs the one before kept, and kept this one; a
            # pair one never saw stops the script.
            survives = True
            for read, kept in readings:
                if c['strong'] not in read:
                    sys.exit(f"{c['strong']} wasn't read by a later reading")
                if c['strong'] not in kept:
                    survives = False
                    break
            if not survives:
                continue
            article = next((a for a in c['articles'] if a['id'] == v['id']), None)
            if article:
                rows[c['strong']] = (c['lemma'], c['sense'], c['title'], opening(article['opening']))
    lines = [
        '// Generated by scripts/word_articles.py (lane word-study-learner); edit the checks, not this file.',
        '',
        '/// The Translation Words articles checked against a word\'s usual meaning: Strong\'s number → that',
        '/// meaning (its UBS entry and number: `senses.lemma`, `senses.ord`) and the article (its title and',
        '/// how its opening begins). WordMeaning.checkedArticle shows one only where that meaning applies.',
        'enum WordArticles {',
        '    struct Entry: Equatable {',
        '        var lemma: String',
        '        var sense: Int',
        '        var title: String',
        '        var opening: String',
        '    }',
        '',
        f'    /// {len(rows)} words, read four times, 2026-10-19.',
        '    static let checked: [String: Entry] = [',
    ]
    for strong in sorted(rows):
        lemma, sense, title, start = rows[strong]
        lines.append(f'        "{strong}": Entry(lemma: {swift_string(lemma)}, sense: {sense}, title: {swift_string(title)},')
        lines.append(f'                         opening: {swift_string(start)}),')
    lines += ['    ]', '}', '']
    sys.stdout.write('\n'.join(lines))


if __name__ == '__main__':
    main(sys.argv)

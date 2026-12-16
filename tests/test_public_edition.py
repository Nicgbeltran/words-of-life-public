"""The public edition's rules, as checks (lane public-edition, docs/lanes/public-edition.md).

- Only freely licensed works go in its library (scripts/public_library.py's classify()).
- Its study Bible's chapter files are in the format the app's ScriptureParser reads (scripts/bsb_chapters.py).
- The study Bible's name is one constant (StudyBible.id): no bare "NASB95" literal decides it.
- Its targets in native/project.yml never share the author's container, groups or Python, and the Mac one is sandboxed.
"""
from __future__ import annotations

import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / 'scripts'))

import public_library  # noqa: E402
import bsb_chapters  # noqa: E402

NATIVE = ROOT / 'native' / 'WordsOfLife'


class LicenceRules(unittest.TestCase):
    def test_restricted_sources_never_go_in(self):
        restricted = {
            'macarthur': 'Study helps from The MacArthur Study Bible © 1997 Thomas Nelson, Inc. All rights reserved.',
            'ivp': 'The IVP Bible Background Commentary © 2000 John H. Walton. All rights reserved.',
            'rhb': 'The Reformation Heritage KJV Study Bible © 2014 Reformation Heritage Books. All rights reserved.',
            'NIV': 'Scripture quotations taken from The Holy Bible, New International Version® NIV® Copyright © 2011 by Biblica, Inc. Used by permission. All rights reserved worldwide.',
            'ESV': 'Scripture quotations are from the ESV® Bible, copyright © 2001 by Crossway. All rights reserved.',
            'lasb': 'Notes from the Life Application Study Bible © 2019 by Tyndale House Publishers. All rights reserved.',
            'quest': 'Notes from the NIV Quest Study Bible © 2011 by Zondervan. All rights reserved.',
            'keller-romans': 'the author’s own copies of The Good Book Company’s e-books',
            'beale-carson': 'the author’s own copy, a calibre print of the Baker Academic e-book',
            'nkjv-notes': 'Study notes and helps from The NKJV Study Bible (Thomas Nelson; all rights reserved): the author’s PDF, for his own study',
            'macdonald-bbc': 'the author’s own copy of the e-book (© 1989–1995 William MacDonald; edited by Arthur Farstad; Thomas Nelson; all rights reserved)',
            'garland': 'Anyone may reproduce and distribute unmodified copies',
            'tgc': 'TGC gives you permission to reproduce this work in its entirety, without any changes',
            'kingcomments': '© Ger de Koning, free non-commercial distribution',
            'koechlin': 'STEM Publishing’s English edition, free for personal study; not published',
            'gaebelein': 'Public domain (1913–1922); SermonIndex.net module',
            'pink': 'Public domain in Canada (Pink died in 1952); SermonIndex.net module',
            'darby-stem': 'Public domain (the author died in 1882); STEM Publishing’s edition, free for personal study, not to be republished',
            'vine': 'Public domain (1940, published without copyright); Xiphos module',
            'hamilton-smith': 'Public domain (Smith died in 1943); SermonIndex.net module',
            'on-the-wing': 'Public domain original (1648); a modernized edition, free for personal use, not to be sold or modified',
            'bible.org': '© its author, by permission for the author’s own app',
            'unknown': '',
        }
        for source, licence in restricted.items():
            ok, why = public_library.classify(source, licence)
            self.assertFalse(ok, f'{source} must stay out ({why})')

    def test_open_sources_go_in(self):
        open_ = {
            'BSB': 'Public domain (berean.bible, dedicated 2023)',
            'KJV': 'Public domain (outside the UK, where the Crown’s patent applies); eBible.org (eng-kjv), from CrossWire',
            'scofield': 'Public domain (1917); CrossWire module',
            'tyndale': 'Tyndale House Publishers, CC BY-SA 4.0',
            'translation-notes': 'CC BY-SA 4.0. Adapted from the original work by unfoldingWord',
            'SR': 'CC BY 4.0, © 2022–2024 Alan Bunning',
            # Free to share and never to sell (the author, 2026-12-15: every book allowed goes in).
            'spurgeon': 'Public domain (1865); CCEL edition',
            'calvin-ccel': 'Public domain; CCEL’s edition',
            'groves-memoir': 'Public domain; archive.org’s scan, digitized by Google for personal, non-commercial use',
            'macdonald-ot-digest': 'his, with his permission (October 2004), licensed CC BY-NC-SA 4.0',
            'bhsa': 'CC BY-NC 4.0 (non-commercial use, with attribution)',
            'kretzmann': 'Public domain (1921–1924); the Kretzmann Project’s edition, free to copy unaltered',
        }
        # The classic commentaries read from SermonIndex's pages: public-domain books its footer lets anyone
        # copy, never sold.
        from server import sermonindex_commentaries
        self.assertEqual(len(sermonindex_commentaries.COMMENTARIES), 7)
        open_.update({cid: licence for cid, (_, _, licence) in sermonindex_commentaries.COMMENTARIES.items()})
        for source, licence in open_.items():
            ok, why = public_library.classify(source, licence)
            self.assertTrue(ok, f'{source} is open ({why})')

    def test_what_a_site_asks_travels_with_its_texts(self):
        for licence, said in (('Public domain (1865); CCEL edition', 'ccel.org'),
                              ('Public domain (1706); SermonIndex.net module', 'never sold'),
                              ('Public domain; archive.org’s OCR of Google’s scan', 'non-commercially')):
            shown = public_library.with_terms(licence)
            self.assertIn(said, shown)
            self.assertEqual(public_library.with_terms(shown), shown, 'said once')
        self.assertNotIn('personal', public_library.with_terms('Public domain (1650); CCEL’s edition, free for personal use. Words only.'))
        plain = 'Public domain (1917); CrossWire module'
        self.assertEqual(public_library.with_terms(plain), plain)

    def test_only_hymns_free_in_full_go_in(self):
        self.assertTrue(public_library.hymn_is_free('public domain.'))
        for line in ('', None, 'Copyright 1999. This may be reproduced for worship.', 'public domain words; music © 2004',
                     'Music under the CPDL license; words public domain'):
            self.assertFalse(public_library.hymn_is_free(line), line)

    def test_a_fathers_excerpt_needs_its_words_in_a_free_translation(self):
        free = 'one two three four five six seven eight nine ten eleven twelve thirteen fourteen'
        modern = 'another wording of the very same passage made by some later translator for a newer series'
        mixed = 'one two three four five six seven eight ' + modern
        self.assertEqual(public_library.proven_excerpts([(1, 'Three four five, six seven eight nine ten.'), (2, modern),
                                                         (3, mixed), (4, 'too short')], [free]), {1})

    def test_collections_go_in_only_in_part(self):
        import sqlite3
        db = sqlite3.connect(':memory:')
        db.row_factory = sqlite3.Row
        db.executescript('''
            CREATE TABLE sources(id, licence);
            CREATE TABLE comments(source, book, text);
            CREATE TABLE intros(source, book, text);
            CREATE TABLE creeds(id); CREATE TABLE creed_items(creed, ord, question, text); CREATE TABLE creed_proofs(creed);
            CREATE VIRTUAL TABLE creeds_fts USING fts5(creed UNINDEXED, ord UNINDEXED, question, text);
            CREATE TABLE hymns(id, collection, copyright); CREATE TABLE hymn_refs(hymn);''')
        keep = {'robertson', 'darby', 'numerical-bible', 'creeds', 'open-hymnal'}
        db.executemany('INSERT INTO sources VALUES(?, ?)', [(k, 'x') for k in keep])
        db.executemany('INSERT INTO comments VALUES(?, ?, ?)', [
            ('robertson', 'Acts', ''), ('robertson', 'Romans', ''), ('darby', 'Genesis', ''), ('darby', 'John', ''),
            ('numerical-bible', 'Ezekiel', ''), ('numerical-bible', 'Psalms', '')])
        for creed in ('heidelberg_catechism', 'westminster'):
            db.execute('INSERT INTO creeds VALUES(?)', (creed,))
            db.execute("INSERT INTO creed_items VALUES(?, 1, '', 'comfort')", (creed,))
        db.executemany('INSERT INTO hymns VALUES(?, ?, ?)', [
            (1, 'open-hymnal', 'public domain.'), (2, 'open-hymnal', 'Copyright 1999'), (3, 'little-flock-1881', 'public domain.')])
        db.executemany('INSERT INTO hymn_refs VALUES(?)', [(1,), (2,), (3,)])
        public_library.partial_sources(db, keep, {})
        self.assertEqual({tuple(r) for r in db.execute('SELECT source, book FROM comments')},
                         {('robertson', 'Acts'), ('darby', 'John'), ('numerical-bible', 'Psalms')})
        self.assertEqual([r[0] for r in db.execute('SELECT id FROM creeds')], ['westminster'])
        self.assertEqual([r[0] for r in db.execute("SELECT creed FROM creeds_fts WHERE creeds_fts MATCH 'comfort'")], ['westminster'])
        self.assertEqual([r[0] for r in db.execute('SELECT id FROM hymns')], [1])
        self.assertEqual([r[0] for r in db.execute('SELECT hymn FROM hymn_refs')], [1])

    def test_the_check_names_every_override_left_out(self):
        for source, (ok, _why) in public_library.OVERRIDES.items():
            if not ok and not source.startswith('book:') and source not in ('garland-topics', 'utley-revelation-1996',
                                                                            'utley-topics'):
                self.assertTrue(any(source == n or source.startswith(n) for n in public_library.NEVER),
                                f'{source} is left out but --check would not catch it coming back')

    def test_private_files_are_never_carried(self):
        for name in ('vault', 'meaning', 'nasb95-notes', 'coverimages', 'study', 'renderings', 'nasb_align', 'sermonindex'):
            self.assertNotIn(name, public_library.FILES)


class StudyChapters(unittest.TestCase):
    LINE = re.compile(r'^(?P<book>.+) (?P<chapter>\d+):(?P<n>\d+) — (?P<text>.*) \^v(?P<anchor>\d+)$')
    MISSING = re.compile(r'^> \[!missing\] (?P<book>.+) (?P<chapter>\d+):(?P<n>\d+) — (?P<text>.*) \^v(?P<anchor>\d+)$')

    def test_chapter_file_reads_as_the_app_reads_it(self):
        body = bsb_chapters.chapter_file('Example', 2, 1, 4, {1: 'First  words.', 2: '', 4: 'Last\nwords.'})
        head, _, rest = body.partition('---\n')[2].partition('---\n')
        meta = dict(line.split(': ', 1) for line in head.strip().splitlines())
        self.assertEqual(meta, {'book': 'Example', 'chapter': '2', 'testament': 'OT', 'book_order': '1', 'verses': '4',
                                'translation': 'BSB', 'type': 'scripture'})
        verses = {}
        for line in rest.splitlines():
            m = self.LINE.match(line) or self.MISSING.match(line)
            if m:
                self.assertEqual(m['n'], m['anchor'])
                verses[int(m['n'])] = (m['text'], line.startswith('>'))
            else:
                self.assertNotIn('^v', line)
        self.assertEqual(verses[1], ('First words.', False))
        self.assertEqual(verses[2], (bsb_chapters.LEFT_OUT, True), 'left out, never filled')
        self.assertTrue(verses[3][1])
        self.assertEqual(verses[4], ('Last words.', False))

    def test_new_testament_books_are_marked(self):
        body = bsb_chapters.chapter_file('Matthew', 1, 40, 1, {1: 'x'})
        self.assertIn('testament: NT', body)
        self.assertIn('testament: OT', bsb_chapters.chapter_file('Malachi', 1, 39, 1, {1: 'x'}))


class FrozenText(unittest.TestCase):
    def test_testflight_refuses_a_changed_bible(self):
        manifest = (ROOT / 'shared' / 'public-bible-manifest.txt').read_text().strip()
        self.assertRegex(manifest, r'^[0-9a-f]{64}$')
        script = (ROOT / 'native' / 'tools' / 'testflight.sh').read_text()
        self.assertIn('shared/public-bible-manifest.txt', script)
        self.assertIn('--new-bible', script)
        self.assertRegex(script, r'if \[ "\$made" != "\$frozen" \]')

    def test_signed_apps_are_checked_before_any_upload(self):
        # The plain run uploads; its signed copies must pass check_signed first (it once ran only
        # with --export, so an upload went up unchecked).
        script = (ROOT / 'native' / 'tools' / 'testflight.sh').read_text()
        loop = script[script.index('for platform in'):]
        check = loop.index('check_signed "$(find "$tmp/Payload"')
        guard = loop.index('not uploaded: $scheme')
        upload = loop.index('ExportOptions-upload.plist')
        self.assertLess(loop.index('ExportOptions-export.plist'), check)
        self.assertLess(check, guard)
        self.assertLess(guard, upload)
        self.assertNotIn('ExportOptions.plist', script)


class SafeOutput(unittest.TestCase):
    def test_scripts_never_clear_private_folders(self):
        for module, marker in ((public_library, 'library.json'), (bsb_chapters, 'manifest.txt')):
            for place in (Path.home() / 'Library' / 'Application Support' / 'Words of Life',
                          Path.home() / 'Library' / 'Application Support' / 'Words of Life' / 'Native',
                          Path.home() / '40 Notes 3.0 (obsidian)', Path.home(), ROOT):
                with self.assertRaises(SystemExit, msg=f'{module.__name__} would clear {place}'):
                    module.clearable(place, marker)

    def test_only_its_own_output_is_cleared(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / 'out'
            public_library.clearable(out, 'library.json')  # missing: fine
            out.mkdir()
            public_library.clearable(out, 'library.json')  # empty: fine
            (out / 'notes.txt').write_text('mine')
            with self.assertRaises(SystemExit):
                public_library.clearable(out, 'library.json')
            (out / 'library.json').write_text('{}')
            public_library.clearable(out, 'library.json')

    def test_the_report_of_works_held_back_is_never_in_the_bundled_folder(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / 'public-library'
            out.mkdir()
            self.assertEqual(public_library.report_path(out).parent, out.parent)
            (out / 'report.json').write_text('{}')
            self.assertTrue(any('report.json' in p for p in public_library.check(out)))

    def test_the_build_record_names_only_the_books_that_are_in(self):
        whole = '[7, ["institutes", 10], ["a-private-book", 20]]'
        self.assertEqual(public_library.only_kept(whole, {'institutes'}), '[7, ["institutes", 10]]')

    def test_sqlites_own_samples_forget_what_was_held_back(self):
        import sqlite3
        db = sqlite3.connect(':memory:')
        db.execute('CREATE TABLE books(id TEXT PRIMARY KEY)')
        db.executemany('INSERT INTO books VALUES(?)', [('institutes',), ('a-private-book',)])
        db.execute('ANALYZE')
        db.execute("DELETE FROM books WHERE id='a-private-book'")
        self.assertEqual(public_library.old_samples(db), ['books'])
        public_library.sample_again(db)
        self.assertEqual(public_library.old_samples(db), [])


class OneStudyBible(unittest.TestCase):
    # Lines that name the NASB95 as such, not as the study Bible: reference parsing, the
    # rendering ring's own key, the Blue Letter Bible link (which opens the NASB95), the constant.
    ALLOWED = {
        'Model/StudyBible.swift', 'Model/Renderings.swift', 'Model/ReferenceScan.swift', 'Model/LinksOut.swift',
    }
    ALLOWED_LINES = (
        ('Model/PassageLinking.swift', 'v == "NASB95" || v == "NASB"'),
        ('Views/PassagePreview.swift', '["NASB95", "NASB", "NASB1995"]'),
    )

    def test_no_bare_study_bible_literal(self):
        found = []
        for path in sorted(NATIVE.rglob('*.swift')):
            rel = path.relative_to(NATIVE).as_posix()
            if rel in self.ALLOWED or path.name.startswith('DebugScene'):
                continue
            for n, line in enumerate(path.read_text().splitlines(), 1):
                code = line.split('//', 1)[0] if '"' not in line.split('//', 1)[0][-1:] else line
                if '"NASB95"' in code and not line.lstrip().startswith(('//', '*')):
                    if any(rel == f and snippet in line for f, snippet in self.ALLOWED_LINES):
                        continue
                    found.append(f'{rel}:{n}: {line.strip()[:100]}')
        self.assertEqual(found, [], 'use StudyBible.id: a note written under one name is never found under another')

    def test_escaped_and_interpolated_forms_too(self):
        # A pattern's \\(NASB95\\) or a path's /NASB95 decides the study Bible as surely as a literal.
        for path in sorted(NATIVE.rglob('*.swift')):
            rel = path.relative_to(NATIVE).as_posix()
            if rel in self.ALLOWED or path.name.startswith('DebugScene'):
                continue
            for n, line in enumerate(path.read_text().splitlines(), 1):
                code = line.split('//', 1)[0] if not line.lstrip().startswith('#') else line
                if line.lstrip().startswith(('//', '*')):
                    continue
                self.assertNotIn('\\(NASB95\\)', code, f'{rel}:{n}')

    def test_app_groups_go_through_one_door(self):
        for path in sorted(NATIVE.rglob('*.swift')):
            if path.name == 'PublicEdition.swift':
                continue
            text = path.read_text()
            self.assertNotIn('containerURL(forSecurityApplicationGroupIdentifier', text,
                             f'{path.name}: use PublicEdition.groupContainer (none in the public edition)')

    def test_predicates_take_a_local_copy(self):
        for path in sorted(NATIVE.rglob('*.swift')):
            for n, line in enumerate(path.read_text().splitlines(), 1):
                code = line.split('//', 1)[0]
                if '#Predicate' in code:
                    self.assertNotIn('StudyBible.id', code, f'{path.name}:{n}: #Predicate needs a local value')


class OwnFolders(unittest.TestCase):
    def test_support_folders_go_through_one_name(self):
        # An unsandboxed public build must never open "Words of Life" (his study, his library).
        for path in sorted(NATIVE.rglob('*.swift')):
            if path.name.startswith('DebugScene'):
                continue
            for n, line in enumerate(path.read_text().splitlines(), 1):
                code = line.split('//', 1)[0]
                if 'applicationSupportDirectory' in code and '"Words of Life' in code:
                    self.fail(f'{path.name}:{n}: use PublicEdition.supportFolder')
        text = (NATIVE / 'Model' / 'PublicEdition.swift').read_text()
        self.assertIn('static let supportFolder = "Words of Life (Public)"', text)


class PublicTargets(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        text = (ROOT / 'native' / 'project.yml').read_text()
        cls.targets = {}
        for m in re.finditer(r'^  (\w+):\n(.*?)(?=^  \w+:\n|\Z)', text.split('\ntargets:\n', 1)[1], re.S | re.M):
            # Comments (the next target's header among them) aren't the spec.
            cls.targets[m[1]] = '\n'.join(l for l in m[2].splitlines() if not l.lstrip().startswith('#'))

    def test_public_targets_are_their_own(self):
        for name in ('WordsOfLifePublic', 'WordsOfLifePublicMac'):
            spec = self.targets[name]
            self.assertIn('PUBLIC_EDITION', spec)
            # Its own bundle id and container, by name (native/Identity.xcconfig sets each once,
            # tests/test_identity.py checks the public ones differ from the author's own).
            self.assertIn('PRODUCT_BUNDLE_IDENTIFIER: $(WOL_BUNDLE_ID_PUBLIC)\n', spec)
            self.assertEqual(re.findall(r'container-identifiers: (.*)', spec), ['[$(WOL_ICLOUD_CONTAINER_PUBLIC)]'])
            self.assertNotIn('$(WOL_ICLOUD_CONTAINER)', spec, "never the author's own container")
            self.assertNotIn('$(WOL_BUNDLE_ID)', spec, "never the author's own bundle id")
            self.assertNotIn('APP_GROUP', spec, 'no app group: not the task tracker, not the widgets')
            self.assertNotIn('application-groups', spec, 'no app group: not the task tracker, not the widgets')
            self.assertNotRegex(spec, r'\b(iCloud|group)\.', 'a container or group written out')
            self.assertNotIn('prayer_import.py', spec)
            self.assertNotIn('package: Llama', spec)
            self.assertNotIn('icloud-container-environment: Development', spec, 'an App Store export chooses Production')
            self.assertIn('build/public-library', spec)
            self.assertIn('build/public-bible', spec, 'the study Bible ships inside the app')
            self.assertIn('ITSAppUsesNonExemptEncryption: false', spec)
        self.assertIn('com.apple.security.app-sandbox: true', self.targets['WordsOfLifePublicMac'])

    def test_extension_sources_use_nothing_of_the_app(self):
        # The widgets and share extensions compile a few app files on their own (lane public-edition's
        # first landing failed on PassageURL there): those files can't name the app's types.
        text = (ROOT / 'native' / 'project.yml').read_text()
        shared = set()
        for name, spec in self.targets.items():
            if name.startswith(('Prayer', 'TodayWidget')):
                shared.update(re.findall(r'- path: (WordsOfLife/Model/\w+\.swift)', spec))
        self.assertTrue(shared)
        for rel in sorted(shared):
            body = (ROOT / 'native' / rel).read_text()
            for name in ('PassageURL', 'StudyBible', 'PublicEdition'):
                self.assertNotIn(name, body, f'{rel} is compiled into an extension that has no {name}')

    def test_the_authors_targets_stay_his(self):
        for name in ('WordsOfLife', 'WordsOfLifeMac'):
            self.assertNotIn('PUBLIC_EDITION', self.targets[name])
            self.assertNotIn('public-library', self.targets[name])


if __name__ == '__main__':
    unittest.main()

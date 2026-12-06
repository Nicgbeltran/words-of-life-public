import json
import sqlite3
import tempfile
import unittest
from pathlib import Path

from server import word_parts

# Lexicon entries in TBESG's shape (headword line, then the derivation in brackets), cut down to what
# the parser reads; glosses are STEPBible's brief ones.
ENTRIES = {
    'G0505': ('ἀνυπόκριτος', 'genuine', '**ἀν-υπόκριτος**, -ον\n(ά- neg., ὑποκρίνομαι) [in LXX: Wis.5:18 * ;]\n**unfeigned**'),
    'G5271': ('ὑποκρίνω', 'to pretend', '**ὑπο-κρίνομαι **\n[in LXX: Sir.1:29 ;]\n**to pretend**'),
    'G2919': ('κρίνω', 'to judge', '**κρίνω**\n[in LXX chiefly for שָׁפַט ;]\n**to judge**'),
    'G5259G': ('ὑπό', 'by', '**ὑπό**, prep.\n**by, under**'),
    'G5272': ('ὑπόκρισις', 'hypocrisy', '**ὑπό-κρισις**, -εως, ἡ\n(ὑποκρίνομαι, which see) [in LXX ;]\n1. a reply'),
    'G1619': ('ἐκτενῶς', 'fervently', '**ἐκτενῶς **\n*adv.*, [in LXX: Jon.3.8 ;]\n**fervently**'),
    'G1618': ('ἐκτενής', 'fervent', '**ἐκτενής**, -ές\n(ἐκτείνω), [in LXX: 3Ma.3:10 ;]\nstretched'),
    'G1614': ('ἐκτείνω', 'to stretch out', '**ἐκ-τείνω **\n[in LXX for שָׁלַח ;]\n**to stretch out**'),
    'G9407': ('τείνω', 'to stretch out', '**τείνω**\nto stretch'),
    'G1537': ('ἐκ', 'out from', '**ἐκ**, prep.\n**out of**'),
    'G1577': ('ἐκκλησία', 'assembly', '**ἐκκλησία**, -ας, ἡ\n(ἐκ-καλέω), [in LXX chiefly for קָהָל ;]\n1. prop., **an assembly**'),
    'G2564G': ('καλέω', 'to call: call', '**καλέω**\n**to call**'),
    'G5257': ('ὑπηρέτης', 'servant', '**ὑπηρέτης**, -ου, ὁ\n(ὑπό + ἐρέτης, a rower) [in LXX: Pro.14:35 ;]\nprop., an under rower'),
    'G0215': ('ἀλάλητος', 'inexpressible', '**ἀ-λάλητος**, -ον\n(λαλέω),\n**inexpressible**'),
    'G2980': ('λαλέω', 'to speak', '**λαλέω**\n**to speak**'),
    'G0173': ('ἄκανθα', 'thorn', '**ἄκανθα**, -ης, ἡ\n(ἀκή, **a point**), [in LXX chiefly for קוֹץ ;]\n**a thorn**'),
    'G2184': ('ἐφήμερος', 'daily', '**ἐφήμερος**, -ον\n(ἐπί, ἡμέρα), 1. lasting for a day.'),
    'G1909': ('ἐπί', 'upon', '**ἐπί**, prep.\n**upon**'),
    'G2250': ('ἡμέρα', 'day', '**ἡμέρα**, -ας, ἡ\n**day**'),
    'G4008': ('πέραν', 'beyond', '**πέραν**\n(πέρα, beyond), [in LXX chiefly for עֵבֶר ;]\n**beyond**'),
    'G1845': ('ἐξορκιστής', 'exorcist', '**ἐξορκιστής**, -οῦ, ὁ\n(ἐξορκίζω), an exorcist'),
    'G1844': ('ἐξορκίζω', 'to adjure', '**ἐξ-ορκίζω**\n**to adjure**'),
    'G3726': ('ὁρκίζω', 'to adjure', '**ὁρκίζω**\n**to adjure**'),
    'G1803': ('ἕξ', 'six', '**ἕξ**\n**six**'),
    'G4922': ('συνοδεύω', 'to journey with', '**συν-οδεύω**\n**to journey with**'),
    'G3593': ('ὁδεύω', 'to journey', '**ὁδεύω**\n**to journey**'),
    'G4862': ('σύν', 'with', '**σύν**, prep.\n**with**'),
    'G3779': ('οὕτως', 'thus', '**οὕτως**\n(οὗτος), [in LXX chiefly for כֵּן ;] **thus**'),
    'G3778': ('οὗτος', 'this/he/she/it', '**οὗτος**\n**this**'),
    # Not derivations, or nothing in English to show: no row.
    'G1016': ('βοῦς', 'ox', '**βοῦς**, βοός\n(T, cl., -εία), ὁ, ἡ\n**an ox**'),
    'G2526': ('καθό', 'as', '**καθό**\n(= καθ᾽ ὅ), *adv.*, [in LXX: Lev.9:5 ;]'),
    'G2215': ('ζιζάνιον', 'darnel', '**ζιζάνιον**, -ου, τό\n(in Talmud זוּנִין), zizanium'),
    'G2897': ('κραιπάλη', 'drunkenness', '**κραιπάλη**\n(κρεπάλη, WH), -ης, ἡ\n**drunken nausea**'),
    'G1848': ('ἐξουθενέω', 'to despise', '**ἐξ-ουθενέω**, -ῶ\n(οὐθείς, which see), [in LXX ;]'),
    'G3891': ('παρανομέω', 'to break law', '**παρα-νομέω**, ῶ\n[in LXX for הָלַל ;]'),
    'G0026': ('ἀγάπη', 'love', '**ἀγάπη**, -ης, ἡ\n[in LXX for אַהֲבָה ;]\n**love**'),
    'G2900': ('κραταιός', 'mighty', '**κραταιός**\n(Att.., κρίβ-, but κλ- in Ion.), **mighty**'),
    'G3326': ('μετά', 'with', '**μετά**, prep.\n**with, after**'),
    'H0001': ('אָב', 'father', '(אָבָה) father'),
    'G1342': ('δίκαιος', 'righteous', '**δίκαιος**, -α, -ον\n(δίκη), [in LXX chiefly for צַדִּיק ;]\n**righteous**'),
    'G1349': ('δίκη', 'condemnation', '**δίκη**, -ης, ἡ\n[in LXX for נָקָם ;]\n1. **custom**.\n2. **right**.'),
    'G0080': ('ἀδελφός', 'brother', '**ἀδελφός**, -οῦ, ὁ\n(ἀ- copul., δελφύς, womb),\nin cl., **a brother**'),
    'G0321': ('ἀνάγω', 'to lead', '**ἀν-άγω **\n[in LXX chiefly for עָלָה hi. ;]\n**to lead up**'),
    'G0429': ('ἀνευρίσκω', 'to find', '**ἀνευρίσκω**\n(ἀ-, εὑρίσκω)\n**to find out**'),
    'G2573': ('καλῶς', 'well', '**καλῶς **\n*adv.* (καλός), [in LXX ;]\n**finely, rightly, well**'),
    'G2570G': ('καλός', 'good', '**καλός**, -ή, -όν\n[in LXX ;]\n**good**'),
    'G2563': ('κάλος', 'rope', '**κάλος**\n**a rope**'),
    'G0514': ('ἄξιος', 'worthy', '**ἄξιος**, -α, -ον\n(ἄγω, in sense, to weigh), [in LXX ;]\n**worthy**'),
    'G0094': ('ἄδικος', 'unjust', '**ἄδικος**, -ον\n(δίκη), [in LXX for שׁקר ;]\n1. **unjust**'),
    'G2673': ('καταργέω', 'to abolish', '**κατ-αργέω**, -ῶ\n(κατά, causative, ἀργός = ἀ-εργός), [in LXX ;]\n**to make idle**'),
    # The branch review's cases (Codex, round 1), as TBESG has them.
    'G0012': ('ἄβυσσος', 'abyss', '**ἄ-βυσσος**, -ον (Ion. βυσσός = βυθός),\n1. in cl., **boundless, bottomless**'),
    'G1040': ('βύσσος', 'linen', '**βύσσος**, -ου, ἡ\n**byssus, a fine linen**'),
    'G5515': ('χλωρός', 'green', '**χλωρός**, -ά, -όν\n(χλόη), [in LXX for יֶרֶק ;]\n(a) **pale green**'),
    'G5514': ('Χλόη', 'Chloe', '**Χλόη**, -ης, ἡ\n**Chloe**'),
    'G0164': ('αἰχμάλωτος', 'captive', '**αἰχμάλωτος**, -ον\n(αἰχμή, **a spear**, ἁλίσκομαι, **to be taken**), [in LXX ;]\n**captive**'),
    'G6226': ('ἁλίσκομαι', 'be taken', '**ἁλίσκομαι**\n**to be taken**'),
    'G1652': ('ἐλεεινός', 'pitiable', '**ἐλεεινός**, -ή, -όν\n(ἔλεος in Re, l.with, WH have the Attic poëtic form, ἐλεινός),\n**pitiable**'),
    'G1656': ('ἔλεος', 'mercy', '**ἔλεος**\n**mercy, pity**'),
    'G3560': ('νουθετέω', 'to admonish', '**νουθετέω**, -ῶ\n(νοῦς, τίθημι, hence, put in mind), [in LXX ;]\n**to admonish**'),
    'G3563': ('νοῦς', 'mind', '**νοῦς**\n**mind, understanding**'),
    'G5087': ('τίθημι', 'to put', '**τίθημι**\n1. **to place, lay**'),
    'G2852': ('κολαφίζω', 'to strike', '**κολαφίζω**\n(κόλαφος = Att.., κόνδυλοι, the knuckles, the closed fist)\n**to buffet**'),
    'G5452': ('φυτεύω', 'to plant', '**φυτεύω**\n(φυτόν, a plant, φύω), [in LXX chiefly for נָטַע ;]\n**to plant**'),
    'G5453': ('φύω', 'to grow', '**φύω**\n**to spring up, grow**'),
    'G0816': ('ἀτενίζω', 'to gaze', '**ἀτενίζω**\n(ἀτενής, strained, intent; τείνω), [in LXX ;]\n**to look fixedly**'),
    'G0459': ('ἄνομος', 'lawless', '**ἄ-νομος**, -ον\n(ἀ. neg., νόμος), [in LXX ;]\n1. **lawless, wicked**'),
    'G3551': ('νόμος', 'law', '**νόμος**, -ου, ὁ\n(νέμω, **to deal out, distribute**), [in LXX chiefly for תּוֹרָה ;]\nthat which is assigned, hence, **usage, custom**, then **law**'),
    # Round 2's Later items.
    'G0110': ('ἀθανασία', 'immortality', '**ἀθανασία**, -ας, ἡ\n(ἀ-θάνατος, **undying**; V. MM, *VGT*, see word), [in LXX ;]\n**immortality**'),
    'G2288': ('θάνατος', 'death', '**θάνατος**\n**death**'),
    'G0062': ('ἀγράμματος', 'unschooled', '**ἀγραυλέω**, -ῶ\n(ἀγραυλος, **dwelling in the field**; ἀγρός, αὐλή),\n**to live in the fields**'),
    'G0071': ('ἄγω', 'to bring', '**ἄγω**\n**to lead, bring**'),
}


def entries():
    return {s: dict(strong=s, lemma=lemma, gloss=gloss, definition=text) for s, (lemma, gloss, text) in ENTRIES.items()}


def flat(steps):
    return [[(p['part'], p['strong'], p['gloss']) for p in step] for step in steps]


class WordPartsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.parts = word_parts.word_parts(entries())

    def test_a_negative_and_a_word(self):
        # "Sincere" in 1 Peter 1:22: not + to pretend; the deponent's -ομαι finds the lexicon's -ω.
        self.assertEqual(flat(self.parts['G0505']), [[('ἀ-', None, 'not'), ('ὑποκρίνομαι', 'G5271', 'to pretend')]])

    def test_one_word_then_where_it_comes_from(self):
        # "Fervently": the adverb's adjective, then the verb the adjective is from.
        self.assertEqual(flat(self.parts['G1619']), [[('ἐκτενής', 'G1618', 'fervent')],
                                                     [('ἐκτείνω', 'G1614', 'to stretch out')]])
        self.assertEqual(flat(self.parts['G1614']), [[('ἐκ', 'G1537', 'out'), ('τείνω', 'G9407', 'to stretch out')]])

    def test_a_hyphened_derivation_and_a_meaning_level_number(self):
        self.assertEqual(flat(self.parts['G1577']), [[('ἐκ', 'G1537', 'out'), ('καλέω', 'G2564G', 'to call')]])

    def test_an_inline_gloss(self):
        self.assertEqual(flat(self.parts['G5257']), [[('ὑπό', 'G5259G', 'under'), ('ἐρέτης', None, 'a rower')]])
        self.assertEqual(flat(self.parts['G0173']), [[('ἀκή', None, 'a point')]])
        self.assertEqual(flat(self.parts['G4008']), [[('πέρα', None, 'beyond')]])

    def test_the_headword_prefix_joins_a_one_word_derivation(self):
        self.assertEqual(flat(self.parts['G0215']), [[('ἀ-', None, 'not'), ('λαλέω', 'G2980', 'to speak')]])
        # But not when the word named already has it: ὑπόκρισις is from ὑποκρίνομαι, not ὑπό + it.
        self.assertEqual(flat(self.parts['G5272'])[0], [('ὑποκρίνομαι', 'G5271', 'to pretend')])
        self.assertEqual(flat(self.parts['G5272'])[1], [('ὑπό', 'G5259G', 'under'), ('κρίνομαι', 'G2919', 'to judge')])

    def test_a_prefix_is_the_preposition_never_a_look_alike(self):
        # ἐξ- is ἐκ, not ἕξ ("six"), whose letters fold the same.
        self.assertEqual(flat(self.parts['G1845'])[1][0], ('ἐκ', 'G1537', 'out'))
        # A part split from a headword takes the lexicon's breathing and accents.
        self.assertEqual(flat(self.parts['G4922']), [[('σύν', 'G4862', 'with'), ('ὁδεύω', 'G3593', 'to journey')]])

    def test_simple_derivations(self):
        self.assertEqual(flat(self.parts['G2184']), [[('ἐπί', 'G1909', 'on'), ('ἡμέρα', 'G2250', 'day')]])
        # A part's gloss is its entry's first bold sense ("**this**"), not STEPBible's brief "this/he/she/it".
        self.assertEqual(flat(self.parts['G3779']), [[('οὗτος', 'G3778', 'this')]])

    def test_the_parts_own_sense_not_one_use_of_it(self):
        # δίκη's brief gloss is "condemnation"; Abbott-Smith's first sense is "custom".
        self.assertEqual(flat(self.parts['G1342']), [[('δίκη', 'G1349', 'custom')]])
        self.assertEqual(word_parts.short('to sacrifice by slaying a victim'), 'to sacrifice')
        self.assertEqual(word_parts.short('to stretch out'), 'to stretch out')

    def test_an_alpha_only_as_the_lexicon_names_it(self):
        self.assertEqual(flat(self.parts['G0080']), [[('ἀ-', None, 'together'), ('δελφύς', None, 'womb')]])
        # ἀν- before a vowel is as often ἀνά ("lead up"), and a bare ἀ- before one too: no row.
        self.assertNotIn('G0321', self.parts)
        # An ἀ- the derivation names without saying which kind: no row.
        self.assertNotIn('G0429', self.parts)

    def test_an_unstated_alpha_and_a_lone_prefix(self):
        # "ἄδικος (δίκη)": the word is ἀ- on the word named.
        self.assertEqual(flat(self.parts['G0094']), [[('ἀ-', None, 'not'), ('δίκη', 'G1349', 'custom')]])
        # "(κατά, causative, ἀργός = …)": a prefix with its word missing shows nothing.
        self.assertNotIn('G2673', self.parts)

    def test_a_look_alike_is_never_linked(self):
        # βυσσός (Ionic, "depth") isn't βύσσος ("linen"): accents are compared where they stand, so
        # the part isn't found, has no English, and the word gets no row rather than the wrong one.
        self.assertNotIn('G0012', self.parts)
        # χλόη (green grass) isn't Χλόη, the woman: a lower-case form never finds a name.
        self.assertNotIn('G5515', self.parts)

    def test_a_gloss_doesnt_end_the_derivation(self):
        self.assertEqual(flat(self.parts['G0164']), [[('αἰχμή', None, 'a spear'), ('ἁλίσκομαι', 'G6226', 'to be taken')]])

    def test_notes_and_equations_are_not_glosses(self):
        # "ἔλεος in Re, l.with…": a note about readings, so no gloss, and what follows is unclear: no row.
        self.assertNotIn('G1652', self.parts)
        # "hence, put in mind" ends the parts and keeps them.
        self.assertEqual(flat(self.parts['G3560']), [[('νοῦς', 'G3563', 'mind, understanding'), ('τίθημι', 'G5087', 'to place, lay')]])
        # "κόλαφος = Att.." is an equation, never "the gloss Att.".
        self.assertNotIn('G2852', self.parts)
        # A second sense joins the first ("νέμω, to deal out, distribute").
        self.assertEqual(flat(self.parts['G3551']), [[('νέμω', None, 'to deal out, distribute')]])

    def test_a_source_named_after_its_word_is_the_next_step(self):
        # "(φυτόν, a plant, φύω)": φύω is where φυτόν comes from, not a second part of φυτεύω.
        self.assertEqual(flat(self.parts['G5452'])[0], [('φυτόν', None, 'a plant')])
        # After a ";" comes a word further back: "(ἀτενής, strained, intent; τείνω)".
        self.assertEqual(flat(self.parts['G0816']), [[('ἀτενής', None, 'strained, intent')]])
        # "ἀ. neg." is the negative, its stop and all.
        self.assertEqual(flat(self.parts['G0459'])[0][0], ('ἀ-', None, 'not'))

    def test_a_glossed_hyphened_word_is_one_word(self):
        # "(ἀ-θάνατος, undying)": ἀθάνατος is "undying", never "not + undying".
        self.assertEqual(flat(self.parts['G0110']), [[('ἀθάνατος', None, 'undying')]])

    def test_an_entry_holding_another_words_text(self):
        # TBESG files ἀγραυλέω's entry under ἀγράμματος: nothing is said of ἀγράμματος.
        self.assertNotIn('G0062', self.parts)
        self.assertTrue(word_parts.same_word('ὑπο-κρίνομαι', 'ὑποκρίνω'))
        self.assertTrue(word_parts.same_word('συν-ζάω', 'συζάω'))
        self.assertTrue(word_parts.same_word('to say', 'γρύζω'))  # an entry opening with its gloss

    def test_words_spelled_alike_go_to_the_one_used_most(self):
        parts = word_parts.word_parts(entries(), uses={'G2570G': 100, 'G2563': 0})
        self.assertEqual(flat(parts['G2573']), [[('καλός', 'G2570G', 'good')]])

    def test_a_part_named_only_in_some_sense_of_it(self):
        self.assertNotIn('G0514', self.parts)

    def test_nothing_is_guessed(self):
        for strong in ['G1016', 'G2526', 'G2215', 'G2897', 'G1848', 'G3891', 'G0026', 'G2900', 'H0001',
                       'G2250', 'G1537']:
            self.assertNotIn(strong, self.parts, strong)


class CheckedTest(unittest.TestCase):
    def write(self, rows):
        path = Path(tempfile.mkdtemp()) / 'checked.json'
        path.write_text(json.dumps({'words': rows}), encoding='utf-8')
        return path

    def test_the_tables(self):
        path = self.write([{'strong': 'G0505', 'verdict': 'fit', 'reason': 'Used as unfeigned.', 'source': 'Abbott-Smith'}])
        db = sqlite3.connect(':memory:')
        counts = word_parts.write(db, entries(), path)
        self.assertEqual(counts['checked'], 1)
        rows = db.execute("SELECT step,ord,part,part_strong,gloss FROM word_parts WHERE strong='G1619' ORDER BY step,ord").fetchall()
        self.assertEqual(rows, [(0, 0, 'ἐκτενής', 'G1618', 'fervent'), (1, 0, 'ἐκτείνω', 'G1614', 'to stretch out')])
        self.assertEqual(db.execute('SELECT * FROM word_parts_checked').fetchall(),
                         [('G0505', 'fit', 'Used as unfeigned.', 'Abbott-Smith')])

    def test_a_checked_word_needs_parts_and_a_reason(self):
        # A verdict on a word shown without parts is left out and reported, never a tag with no row.
        db = sqlite3.connect(':memory:')
        built = word_parts.write(db, entries(), self.write([{'strong': 'G0026', 'verdict': 'fit', 'reason': 'x', 'source': 'y'}]))
        self.assertEqual(built['unshown'], ['G0026'])
        self.assertEqual(db.execute('SELECT count(*) FROM word_parts_checked').fetchone(), (0,))
        with self.assertRaises(ValueError):
            word_parts.checked(self.write([{'strong': 'G0505', 'verdict': 'maybe', 'reason': 'x', 'source': 'y'}]))
        with self.assertRaises(ValueError):
            word_parts.checked(self.write([{'strong': 'G0505', 'verdict': 'aid', 'reason': ' ', 'source': 'y'}]))

    def test_the_repository_list(self):
        # Every verdict in shared/word-parts-checked.json is well formed (that it has parts is checked
        # when the word study is built from the real lexicon).
        verdicts = word_parts.checked()
        self.assertGreater(len(verdicts), 100)
        self.assertEqual(verdicts['G0505'][0], 'fit')
        self.assertEqual(verdicts['G5257'][0], 'aid')
        self.assertEqual(verdicts['G1577'][0], 'aid')


if __name__ == '__main__':
    unittest.main()

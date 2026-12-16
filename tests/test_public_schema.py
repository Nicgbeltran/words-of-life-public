"""The public edition's CloudKit schema check (lane own-books, docs/testflight.md).

The public container's schema is deployed by hand; `native/tools/testflight.sh` refuses to upload a
build whose `StudySchema.models` differ from `shared/public-cloudkit-models.txt`, the list written
when it was last deployed. These tests keep the list honest and the refusal in place.
"""
import importlib.util
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODELS = ROOT / 'native' / 'WordsOfLife' / 'Model' / 'Models.swift'
DEPLOYED = ROOT / 'shared' / 'public-cloudkit-models.txt'
FIELDS = ROOT / 'native' / 'tools' / 'public-cloudkit-fields.txt'
NOTES = ROOT / 'scripts' / 'testflight_notes.py'
TESTFLIGHT = ROOT / 'native' / 'tools' / 'testflight.sh'


def study_models() -> list[str]:
    text = MODELS.read_text()
    block = text[text.index('static let models'):]
    block = block[:re.search(r'^\s*\]', block, re.M).end()]
    return sorted(re.findall(r'([A-Za-z0-9_]+)\.self', block))


class PublicSchemaTests(unittest.TestCase):
    def test_models_flag_prints_the_study_models(self):
        out = subprocess.run(['bash', str(TESTFLIGHT), '--models'], capture_output=True, text=True, check=True).stdout
        self.assertEqual(out.split(), study_models())

    def test_every_deployed_model_is_still_a_study_model(self):
        # Production's schema only grows: a model in the deployed list can never leave the study.
        deployed = DEPLOYED.read_text().split()
        self.assertTrue(deployed, 'shared/public-cloudkit-models.txt is empty')
        self.assertEqual(sorted(set(deployed) - set(study_models())), [])

    def test_testflight_refuses_a_build_with_undeployed_models(self):
        script = TESTFLIGHT.read_text()
        self.assertIn('public-cloudkit-models.txt', script)
        self.assertRegex(script, r'kinds of record differ by name from shared/public-cloudkit-models.txt')
        self.assertIn('exit 1', script[script.index('study_models()'):script.index('Building the free library')])


    def test_fields_flag_prints_every_study_models_stored_fields(self):
        out = subprocess.run(['bash', str(TESTFLIGHT), '--fields'], capture_output=True, text=True, check=True).stdout.split()
        self.assertEqual(out, sorted(out))
        self.assertEqual(sorted({line.split('.')[0] for line in out}), study_models(), 'every kind of record has its fields read')
        for field in ('PageWriting.side', 'StudyBoard.zonesJSON', 'WritingLeaf.chaptersJSON'):
            self.assertIn(field, out)

    def test_the_deployed_field_list_names_only_study_models(self):
        deployed = FIELDS.read_text().split()
        self.assertTrue(deployed, 'native/tools/public-cloudkit-fields.txt is empty')
        self.assertEqual(deployed, sorted(deployed))
        self.assertEqual(sorted({line.split('.')[0] for line in deployed} - set(study_models())), [])

    def test_testflight_refuses_a_build_with_undeployed_fields(self):
        script = TESTFLIGHT.read_text()
        check = script[script.index('study_models()'):script.index('Building the free library')]
        self.assertIn('public-cloudkit-fields.txt', check)
        self.assertIn('fields not in native/tools/public-cloudkit-fields.txt', check)
        self.assertNotIn("this check can't see it", script)


class StoredFieldsTests(unittest.TestCase):
    """How a kind of record's fields are read from Swift: stored properties of an @Model class only."""

    def test_stored_properties_only(self):
        spec = importlib.util.spec_from_file_location('testflight_notes', NOTES)
        tf = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(tf)
        swift = r'''import SwiftData

@Model
final class Board {
    #Index<Board>([\.uid])
    var uid: String = UUID().uuidString
    @Attribute(.allowsCloudEncryption) var zonesJSON: String = "[]"
    @Relationship(deleteRule: .cascade, inverse: \Card.board)
    var cards: [Card]? = []
    var title: String?
    var link: String = "https://example.com/{x}" // a brace in a string
    let made: Date = .now
    var count: Int { cards?.count ?? 0 }
    var size: Int {
        get { 1 }
    }
    @Transient var drawn = false
    @Transient
    var cached: [String] = []
    static var shared = 0
    private(set) var hidden: Int = 0
    enum Kind: String { case a; var label: String { "" } }
    init() {}
    func f() {
        var local = 1
        _ = local
    }
}

struct NotAModel { var x: Int = 0 }

@Model
final class Card
{
    var board: Board?
    @Attribute(.transformable(by: Plain.self)) var text = ""
}
'''
        self.assertEqual(tf.stored_fields(swift), {
            'Board': {'uid', 'zonesJSON', 'cards', 'title', 'link', 'made', 'hidden'},
            'Card': {'board', 'text'}})


class OwnBooksForWolTests(unittest.TestCase):
    """What server/native.py keeps of a book the person added (lane own-books): names and ids only."""

    def test_the_cache_keeps_names_never_pages_or_files(self):
        import json
        import tempfile
        from server import native
        with tempfile.TemporaryDirectory() as temp:
            home = Path(temp)
            native.write_book_study(home, {'own_books': [
                {'id': 'own-1111111111111111', 'title': 'Grace', 'author': 'A. Writer', 'content': 'eJzLSM3JyQcABiwCFQ==',
                 'file_sha': 'a' * 64, 'deleted_at': None}]})
            kept = json.loads((home / 'own_books.json').read_text())
            self.assertEqual(kept[0]['title'], 'Grace')
            self.assertNotIn('content', kept[0])
            self.assertNotIn('file_sha', kept[0])


if __name__ == '__main__':
    unittest.main()

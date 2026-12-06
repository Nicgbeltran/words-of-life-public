"""The public edition's CloudKit schema check (lane own-books, docs/testflight.md).

The public container's schema is deployed by hand; `native/tools/testflight.sh` refuses to upload a
build whose `StudySchema.models` differ from `shared/public-cloudkit-models.txt`, the list written
when it was last deployed. These tests keep the list honest and the refusal in place.
"""
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODELS = ROOT / 'native' / 'WordsOfLife' / 'Model' / 'Models.swift'
DEPLOYED = ROOT / 'shared' / 'public-cloudkit-models.txt'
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

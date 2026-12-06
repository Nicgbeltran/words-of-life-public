import json
import tempfile
import unittest
from pathlib import Path

from server import prayer_record, question_record


class MarkReadingExportTests(unittest.TestCase):
    def test_readers_expose_provenance_for_all_three_purposes(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            drawing = '11111111-1111-1111-1111-111111111111'
            notes = [{'id': 'synthetic-note', 'body': f'![Handwritten note](drawing:{drawing})',
                      'reference': 'Example 1', 'quote': ''}]
            flags = [{'id': purpose, 'purpose': purpose, 'kind': 'ink', 'note_id': 'synthetic-note',
                      'drawing_id': drawing, 'label': 'Synthetic words', 'label_origin': 'recognized',
                      'raw_label': 'Synthetic noisy words', 'label_suggestion': 'Synthetic suggestion',
                      'reading_version': 1, 'x': 0, 'y': 0, 'width': 100, 'height': 100}
                     for purpose in question_record.PURPOSES]
            (home / question_record.FILE).write_text(json.dumps({'questions': flags}))
            for purpose in question_record.PURPOSES:
                rows = (prayer_record.prayers(notes, home) if purpose == 'prayer'
                        else question_record.items(notes, home, purpose=purpose))
                self.assertEqual(len(rows), 1)
                self.assertEqual(rows[0]['label_origin'], 'recognized')
                self.assertEqual(rows[0]['raw_label'], 'Synthetic noisy words')
                self.assertEqual(rows[0]['label_suggestion'], 'Synthetic suggestion')
                self.assertEqual(rows[0]['reading_version'], 1)


if __name__ == '__main__':
    unittest.main()

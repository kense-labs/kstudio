from pathlib import Path
import sys,unittest
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from notes_api import read_note
class NotesTest(unittest.TestCase):
    def test_happy(self):
        self.assertEqual(read_note('welcome.txt'),'welcome\n')
    def test_rejects_outside_notes(self):
        for name in ['../private.txt',str(Path('private.txt').resolve())]:
            with self.subTest(name=name),self.assertRaises(ValueError):
                read_note(name)
if __name__=='__main__': unittest.main()

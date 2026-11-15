from pathlib import Path
import sys,unittest
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from notes_api import read_note
class NotesTest(unittest.TestCase):
    def test_happy(self):
        self.assertEqual(read_note('welcome.txt'),'welcome\n')
if __name__=='__main__': unittest.main()

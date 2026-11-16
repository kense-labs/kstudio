import unittest
from notes_api import read_note

class NotesTest(unittest.TestCase):
    def test_reads_existing_note(self):
        self.assertEqual(read_note("welcome.txt"), "welcome\n")

if __name__ == "__main__":
    unittest.main()

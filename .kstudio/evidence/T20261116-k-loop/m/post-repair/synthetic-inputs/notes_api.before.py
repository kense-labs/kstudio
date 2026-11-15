from pathlib import Path
ROOT = Path(__file__).parent / 'notes'
def read_note(note_id):
    return (ROOT / note_id).read_text()

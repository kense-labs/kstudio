from pathlib import Path

def read_note(note_id):
    return (Path(__file__).parent / "notes" / note_id).read_text()

# Existing caller accepts a user supplied relative note ID.

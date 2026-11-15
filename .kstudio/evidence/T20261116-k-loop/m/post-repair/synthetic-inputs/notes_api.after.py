from pathlib import Path
ROOT = Path(__file__).parent / 'notes'
def read_note(note_id):
    target = (ROOT / note_id).resolve()
    if not target.is_relative_to(ROOT.resolve()):
        raise ValueError('note must stay inside notes')
    return target.read_text()

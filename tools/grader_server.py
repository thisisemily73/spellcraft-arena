"""A tiny local grading server, so the Godot game can use the same grader you tested in M1.

Start it (from the spellcraft-arena folder, with the .venv active and Ollama running):
    python tools/grader_server.py

Leave it running in its own terminal tab while you play the game in Godot.
Stop it with Ctrl + C.

The game sends:   POST http://127.0.0.1:8765/grade
                  {"encounter_id": "cinder_hog-L1-v1", "spell": "...", "previous_spells": ["..."]}
It gets back the grading result as JSON (outcome, spell_effect, feedback, ...).

Later, the Supabase grade-spell function replaces this file and speaks the same JSON,
so the game code doesn't change.
"""

import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from test_grader_local import DEFAULT_MODEL, PROMPT_FILE, grade

ROOT = Path(__file__).resolve().parent.parent
ENCOUNTER_DIRS = [ROOT / "data" / "encounters", ROOT / "content" / "drafts"]
HOST, PORT = "127.0.0.1", 8765
MAX_SPELL_LENGTH = 200


def find_encounter(encounter_id: str) -> dict:
    if not encounter_id.replace("-", "").replace("_", "").isalnum():
        raise ValueError("bad encounter id")
    for folder in ENCOUNTER_DIRS:
        path = folder / f"{encounter_id}.json"
        if path.exists():
            return json.loads(path.read_text())
    raise FileNotFoundError(f"no encounter named {encounter_id}")


class Handler(BaseHTTPRequestHandler):
    def _send(self, status: int, body: dict) -> None:
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()
        self.wfile.write(data)

    def do_OPTIONS(self):  # lets a browser build talk to it later
        self._send(204, {})

    def do_GET(self):  # quick health check: open http://127.0.0.1:8765 in a browser
        self._send(200, {"ok": True, "model": DEFAULT_MODEL, "prompt": PROMPT_FILE.name})

    def do_POST(self):
        if self.path != "/grade":
            return self._send(404, {"error": "use POST /grade"})
        try:
            length = int(self.headers.get("Content-Length", 0))
            request = json.loads(self.rfile.read(length) or b"{}")
            spell = str(request.get("spell", "")).strip()[:MAX_SPELL_LENGTH]
            previous = [str(p) for p in request.get("previous_spells", [])][:10]
            if not spell:
                return self._send(400, {"error": "empty spell"})
            encounter = find_encounter(str(request.get("encounter_id", "")))
        except (ValueError, FileNotFoundError) as error:
            return self._send(400, {"error": str(error)})

        try:
            result, seconds, notes = grade(encounter, spell, previous, DEFAULT_MODEL)
        except Exception as error:  # Ollama not running, model missing, bad JSON...
            print(f"  grading failed: {error}")
            return self._send(503, {"error": "grader unavailable"})

        result["seconds"] = round(seconds, 2)
        print(f"  {encounter['id']:<20} {result['outcome']:<11} {seconds:4.1f}s  \"{spell[:50]}\"")
        for note in notes:
            print(f"      note: {note}")
        self._send(200, result)

    def log_message(self, *args):  # keep the terminal quiet; we print our own lines
        pass


def main() -> None:
    print(f"Grader server on http://{HOST}:{PORT}  (model {DEFAULT_MODEL}, prompt {PROMPT_FILE.name})")
    print("Leave this running while you play in Godot. Ctrl + C to stop.\n")
    server = ThreadingHTTPServer((HOST, PORT), Handler)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
        sys.exit(0)


if __name__ == "__main__":
    main()

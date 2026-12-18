"""Grade every answer in the test set and report how often the AI agrees with you.

Usage (from the spellcraft-arena folder, with the .venv active and Ollama running):
    python tools/run_test_set.py
    python tools/run_test_set.py --model qwen3.5:9b
    python tools/run_test_set.py --only lantern_thief-L2-v2      # one encounter only

The test set is content/scoring/test_set.csv. Columns:
    encounter_id  which encounter file the answer is for
    spell         the student's answer
    previous      earlier spells in the same battle, separated by " || " (usually blank)
    expected      YOUR outcome: full_hit, partial_hit or fizzle
    why           a short note on why you scored it that way

Every run is saved to content/scoring/results/ so you can compare prompt versions.
The Phase 0 gate is 85% agreement.
"""

import argparse
import csv
import json
import sys
import time
from collections import Counter
from pathlib import Path

from test_grader_local import DEFAULT_MODEL, PROMPT_FILE, grade

ROOT = Path(__file__).resolve().parent.parent
TEST_SET = ROOT / "content" / "scoring" / "test_set.csv"
RESULTS_DIR = ROOT / "content" / "scoring" / "results"
ENCOUNTER_DIRS = [ROOT / "content" / "drafts", ROOT / "data" / "encounters"]
GATE = 0.85


def load_encounter(encounter_id, cache):
    if encounter_id not in cache:
        for folder in ENCOUNTER_DIRS:
            path = folder / f"{encounter_id}.json"
            if path.exists():
                cache[encounter_id] = json.loads(path.read_text())
                break
        else:
            sys.exit(f"Can't find {encounter_id}.json in content/drafts or data/encounters.")
    return cache[encounter_id]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--only", help="only test this encounter id")
    args = parser.parse_args()

    rows = list(csv.DictReader(TEST_SET.open()))
    if args.only:
        rows = [r for r in rows if r["encounter_id"] == args.only]
    if not rows:
        sys.exit("No answers to test. Check content/scoring/test_set.csv.")

    print(f"Model: {args.model}   Prompt: {PROMPT_FILE.name}   Answers: {len(rows)}\n")
    encounters, results, misses, seconds_list = {}, [], [], []
    short = {"full_hit": "FULL", "partial_hit": "PART", "fizzle": "FIZZ"}

    for i, row in enumerate(rows, 1):
        encounter = load_encounter(row["encounter_id"], encounters)
        previous = [p.strip() for p in row["previous"].split("||") if p.strip()]
        try:
            result, seconds, _ = grade(encounter, row["spell"], previous, args.model)
            got = result["outcome"]
        except Exception as error:  # keep going if one answer breaks
            result, seconds, got = {"error": str(error)}, 0.0, "error"

        ok = got == row["expected"]
        seconds_list.append(seconds)
        mark = "ok  " if ok else "MISS"
        print(f"{i:>3}. {mark} you {short.get(row['expected'], row['expected']):<4}  ai {short.get(got, got):<5} "
              f"{seconds:4.1f}s  {row['encounter_id']:<20} {row['spell'][:55]}")
        results.append({**row, "got": got, "agree": ok, "seconds": round(seconds, 2),
                        "scores": f"{result.get('counters_weakness')}/{result.get('uses_passage')}/{result.get('complete_thought')}",
                        "is_repeat": result.get("is_repeat"), "clue_used": result.get("clue_used")})
        if not ok:
            misses.append(results[-1])

    agree = sum(r["agree"] for r in results) / len(results)
    avg = sum(seconds_list) / len(seconds_list)
    print("\n" + "=" * 70)
    print(f"Agreement: {agree:.0%} ({sum(r['agree'] for r in results)}/{len(results)})   "
          f"Gate: {GATE:.0%}   {'PASSED' if agree >= GATE else 'not yet'}")
    print(f"Average time: {avg:.1f}s per answer")

    if misses:
        print("\nWhere the AI disagreed with you:")
        pairs = Counter((m["expected"], m["got"]) for m in misses)
        for (want, got), n in pairs.most_common():
            print(f"  you said {want}, AI said {got}: {n}")
        print()
        for m in misses:
            print(f"  [{m['encounter_id']}] \"{m['spell']}\"")
            print(f"      you: {m['expected']} ({m['why']})   AI: {m['got']}  scores C/P/T {m['scores']}")
        print("\nFor each miss, decide who was right. If you were, fix the prompt or the passage, never just the score.")

    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    out = RESULTS_DIR / f"{time.strftime('%Y-%m-%d_%H%M')}_{PROMPT_FILE.stem}_{args.model.replace(':', '-')}.csv"
    with out.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(results[0].keys()))
        writer.writeheader()
        writer.writerows(results)
    print(f"\nSaved this run to {out.relative_to(ROOT)}")


if __name__ == "__main__":
    main()

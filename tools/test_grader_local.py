"""Grade one student spell against one encounter, using a FREE local model (Ollama).

Same prompt and encounter files as test_grader.py; only the AI connection is different.
Nothing leaves your computer, and there's no account or API key.

Usage (from the spellcraft-arena folder, with the .venv active and Ollama running):
    python tools/test_grader_local.py content/drafts/cinder_hog-L1-v1.json "I splash water on it because water puts out fire."

Pick a different model (default is qwen3.5:4b):
    python tools/test_grader_local.py --model qwen3.5:9b ENCOUNTER.json "SPELL"

Add earlier spells from the same battle to test the repeat check:
    python tools/test_grader_local.py ENCOUNTER.json "NEW SPELL" "EARLIER SPELL"
"""

import argparse
import json
import re
import sys
import time
from pathlib import Path

import ollama

ROOT = Path(__file__).resolve().parent.parent
PROMPT_FILE = ROOT / "tools" / "prompts" / "grade_v4.md"
DEFAULT_MODEL = "qwen3.5:4b"


def build_system_prompt(encounter: dict, previous: list[str]) -> str:
    """Fill the grading prompt's {{slots}} from the encounter file."""
    slots = {
        "passage": encounter["passage"],
        "task_prompt": encounter["task_prompt"],
        "accepted_counters": ", ".join(encounter["accepted_counters"]),
        "key_clues": " | ".join(encounter["key_clues"]),
        "ruled_out": ", ".join(encounter["ruled_out"]),
        "effects": ", ".join(available_effects(encounter)),
        "previous": "; ".join(previous) if previous else "none",
    }
    prompt = PROMPT_FILE.read_text()
    for name, value in slots.items():
        prompt = prompt.replace("{{" + name + "}}", value)
    return prompt


def available_effects(encounter: dict) -> list[str]:
    return sorted(set(encounter["spell_effect_map"].values())) + ["none"]


def result_schema(encounter: dict) -> dict:
    """The exact JSON shape the model must return. Ollama enforces it while the model writes."""
    score = {"type": "integer", "enum": [0, 1, 2]}
    return {
        "type": "object",
        "properties": {
            "counters_weakness": score,
            "uses_passage": score,
            "complete_thought": score,
            "total": {"type": "integer"},
            "outcome": {"type": "string", "enum": ["full_hit", "partial_hit", "fizzle"]},
            "clue_used": {"type": ["string", "null"]},
            "spell_effect": {"type": "string", "enum": available_effects(encounter)},
            "is_repeat": {"type": "boolean"},
            "auto_fizzle_reason": {"type": ["string", "null"]},
            "feedback": {"type": "string"},
            "mistakes": {
                "type": "array",
                "maxItems": 3,
                "items": {
                    "type": "object",
                    "properties": {"wrong": {"type": "string"}, "fix": {"type": "string"}},
                    "required": ["wrong", "fix"],
                },
            },
            "strength": {"type": "string"},
            "next_step": {"type": "string"},
        },
        "required": [
            "counters_weakness", "uses_passage", "complete_thought", "total", "outcome",
            "clue_used", "spell_effect", "is_repeat", "auto_fizzle_reason", "feedback",
            "mistakes", "strength", "next_step",
        ],
    }


def words(text: str) -> list:
    return re.findall(r"[a-z0-9']+", text.lower())


def copied_from_passage(spell: str, passage: str) -> bool:
    """True if the spell is just a sentence (or 6+ word chunk) lifted from the passage with nothing added."""
    spell_words = words(spell)
    if len(spell_words) < 4:
        return False
    passage_text = " " + " ".join(words(passage)) + " "
    return (" " + " ".join(spell_words) + " ") in passage_text


# Words kids use to give a reason, including common misspellings of "because".
REASON_WORDS = re.compile(
    r"\b(because|becuz|becuse|becaus|becase|beacuse|bcause|cause|cuz|coz|bc|b/c|since|so|says|said)\b"
    r"|\bthe (field )?guide\b",
    re.I,
)
SKIP_WORDS = set(
    "a an the it its it's is was were be to of in on at for and or but so as with from that this by "
    "i my me you your will would can could just only always never every all when then than one ran run runs "
    "cinder hog hogs frost gnawer lantern thief monster creature".split()
)


def stem(word: str) -> str:
    """Rough word root, so "puddles" matches "puddle" and "rained" matches "rain"."""
    for ending in ("ing", "ed", "es", "s"):
        if word.endswith(ending) and len(word) - len(ending) >= 3:
            word = word[: -len(ending)]
            break
    return word.rstrip("e")


def clue_roots(encounter: dict) -> set:
    roots = set()
    for clue in encounter["key_clues"]:
        for w in words(clue):
            if w not in SKIP_WORDS and len(w) > 2:
                roots.add(stem(w))
    return roots


def reason_rules(result: dict, encounter: dict, spell: str) -> list:
    """Two checks the small model gets wrong, done in code instead:
    1. A reason in the kid's own words that points at a clue ("because it doesn't like the puddles")
       counts as using the passage, even if the model only gave it a 1.
    Rule 2 runs after fix_math (see no_why_cap)."""
    notes = []
    match = REASON_WORDS.search(spell)
    if (match and result["counters_weakness"] == 2 and result["complete_thought"] == 2
            and result["uses_passage"] == 1):
        found = {stem(w) for w in words(spell[match.end():])} & clue_roots(encounter)
        if found:
            result["uses_passage"] = 2
            notes.append(f"reason points at a clue ({', '.join(sorted(found))}), so uses_passage raised to 2")
    return notes


def no_why_cap(result: dict, spell: str) -> list:
    """2. A full hit needs a reason word (because, cuz, so, the guide says...).
    The model sometimes gives full marks to "make it rain" or "oven heat spell"."""
    if result["outcome"] == "full_hit" and not REASON_WORDS.search(spell):
        result["outcome"] = "partial_hit"
        return ["no reason word (because, so, cuz...), so capped at partial_hit"]
    return []


def check_mistakes(result: dict, spell: str) -> list[str]:
    """Keep only mistakes the model really copied from the spell. Small models sometimes
    'find' a mistake that isn't there; the spellbook should never blame a kid for those."""
    notes = []
    kept = []
    spell_lower = spell.lower()
    for m in result.get("mistakes", []):
        wrong, fix = m.get("wrong", "").strip(), m.get("fix", "").strip()
        if not wrong or not fix or wrong.lower() == fix.lower():
            notes.append(f"dropped a mistake that isn't one: {m}")
        elif wrong.lower() not in spell_lower:
            notes.append(f"dropped a mistake that isn't in the spell: {m}")
        else:
            kept.append({"wrong": wrong, "fix": fix})
    result["mistakes"] = kept
    return notes


def fix_math(result: dict) -> list[str]:
    """Small models are shaky at arithmetic, so the code recomputes total and outcome.
    Returns notes about anything it corrected."""
    notes = []
    total = result["counters_weakness"] + result["uses_passage"] + result["complete_thought"]
    outcome = "full_hit" if total >= 5 else "partial_hit" if total >= 3 else "fizzle"
    # Game rules the AI can't override:
    # 1. A spell that doesn't counter the monster can't hurt it.
    if result["counters_weakness"] == 0 and outcome != "fizzle":
        outcome = "fizzle"
        notes.append("doesn't counter the weakness, so it fizzles")
    # 2. A full hit needs a "why"...
    if outcome == "full_hit" and result["complete_thought"] < 2:
        outcome = "partial_hit"
        notes.append("no 'why' in the spell, so capped at partial_hit")
    # 3. ...and that why must come from the passage (text evidence is the game's core skill).
    if outcome == "full_hit" and result["uses_passage"] < 2:
        outcome = "partial_hit"
        notes.append("reason isn't taken from the passage, so capped at partial_hit")
    if result.get("auto_fizzle_reason"):
        total, outcome = 0, "fizzle"
    if result["total"] != total:
        notes.append(f"model said total {result['total']}, corrected to {total}")
    if result["outcome"] != outcome:
        notes.append(f"model said {result['outcome']}, corrected to {outcome}")
    result["total"], result["outcome"] = total, outcome
    if outcome == "fizzle":
        result["spell_effect"] = "none"
    return notes


def grade(encounter: dict, spell: str, previous: list[str], model: str) -> tuple[dict, float, list[str]]:
    """Send one spell to the local model. Returns (result, seconds taken, correction notes)."""
    request = dict(
        model=model,
        messages=[
            {"role": "system", "content": build_system_prompt(encounter, previous)},
            {"role": "user", "content": f"STUDENT SPELL:\n{spell}"},
        ],
        format=result_schema(encounter),
        options={"temperature": 0},
    )
    start = time.perf_counter()
    try:
        response = ollama.chat(**request, think=False)  # skip "thinking" on models that do it: much faster
    except ollama.ResponseError:
        response = ollama.chat(**request)  # model doesn't support the think switch; ask normally
    seconds = time.perf_counter() - start

    result = json.loads(response.message.content)
    if copied_from_passage(spell, encounter["passage"]) and not result.get("auto_fizzle_reason"):
        result["auto_fizzle_reason"] = "copied from the passage"
    notes = reason_rules(result, encounter, spell)
    notes += fix_math(result)
    notes += no_why_cap(result, spell)
    notes += check_mistakes(result, spell)

    # A spell can only repeat an earlier one if there were earlier spells.
    if not previous and result["is_repeat"]:
        result["is_repeat"] = False
        notes.append("model said is_repeat with no earlier spells, corrected to false")

    # On a fizzle, never trust the model's feedback (it can give away the answer or be wrong).
    # Show the hand-written hints instead: first fizzle gets hint 1, later fizzles get hint 2.
    if result["outcome"] == "fizzle" and encounter.get("hints"):
        hint = encounter["hints"][min(len(previous), len(encounter["hints"]) - 1)]
        notes.append(f"fizzle feedback replaced with your hint (model wrote: \"{result['feedback']}\")")
        result["feedback"] = hint

    return result, seconds, notes


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("encounter", help="path to an encounter .json file")
    parser.add_argument("spell", help="the student's spell, in quotes")
    parser.add_argument("previous", nargs="*", help="earlier spells from the same battle")
    parser.add_argument("--model", default=DEFAULT_MODEL, help=f"Ollama model to use (default {DEFAULT_MODEL})")
    args = parser.parse_args()

    encounter = json.loads(Path(args.encounter).read_text())
    print(f"Model:     {args.model}")
    print(f"Encounter: {encounter['id']}  (level {encounter['level']}, {encounter['focus_skill']})")
    print(f"Spell:     {args.spell}\n")

    try:
        result, seconds, notes = grade(encounter, args.spell, args.previous, args.model)
    except ollama.ResponseError as error:
        print(f"Ollama error: {error}")
        print(f"If it says the model isn't found, run:  ollama pull {args.model}")
        sys.exit(1)
    except ConnectionError:
        print("Can't reach Ollama. Open the Ollama app (or run 'ollama serve') and try again.")
        sys.exit(1)

    print(json.dumps(result, indent=2))
    for note in notes:
        print(f"Note: {note}")
    print(f"\nTook {seconds:.2f} s")
    if seconds >= 3:
        print("(Slower than the game's 3-second target. Fine for testing; the online model will be faster.)")


if __name__ == "__main__":
    main()

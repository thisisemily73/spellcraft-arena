extends Node
## Sends a spell to the grader and returns its result.
##
## Right now the grader is tools/grader_server.py running on this Mac.
## Later it becomes the Supabase grade-spell function: only GRADE_URL changes.
## If the grader can't be reached, a simple offline check keeps the battle going.

const GRADE_URL := "http://127.0.0.1:8765/grade"
const TIMEOUT_SECONDS := 20.0  # the local model is slow the first time it loads


func grade(encounter: Dictionary, spell: String, previous: Array) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = TIMEOUT_SECONDS
	add_child(http)
	var body := JSON.stringify({
		"encounter_id": encounter["id"],
		"spell": spell,
		"previous_spells": previous,
	})
	var error := http.request(GRADE_URL, ["Content-Type: application/json"], HTTPClient.METHOD_POST, body)
	if error != OK:
		http.queue_free()
		return offline_grade(encounter, spell, previous)

	var response: Array = await http.request_completed  # [result, status code, headers, body]
	http.queue_free()
	if response[0] != HTTPRequest.RESULT_SUCCESS:
		push_warning("GraderClient: can't reach the grader (is tools/grader_server.py running?), using offline check")
		return offline_grade(encounter, spell, previous)
	if response[1] != 200:
		push_warning("GraderClient: grader said no (code %d: %s), using offline check"
			% [response[1], (response[3] as PackedByteArray).get_string_from_utf8()])
		return offline_grade(encounter, spell, previous)
	var data = JSON.parse_string((response[3] as PackedByteArray).get_string_from_utf8())
	if not data is Dictionary:
		push_warning("GraderClient: grader sent something that isn't JSON, using offline check")
		return offline_grade(encounter, spell, previous)
	return data


## A rough backup when the grader is down: ruled-out word -> fizzle,
## accepted counter -> partial hit, anything else -> fizzle with a hint.
func offline_grade(encounter: Dictionary, spell: String, previous: Array) -> Dictionary:
	var text := spell.to_lower()
	var hints: Array = encounter.get("hints", [])
	var hint: String = hints[mini(previous.size(), hints.size() - 1)] if not hints.is_empty() else "Read the Field Guide again."
	var fizzle := {"outcome": "fizzle", "spell_effect": "none", "is_repeat": false, "feedback": hint, "offline": true,
		"mistakes": [], "strength": "", "next_step": ""}
	for word in encounter.get("ruled_out", []):
		if _has_word(text, str(word)):
			return fizzle
	for word in encounter.get("accepted_counters", []):
		if _has_word(text, str(word)):
			return {
				"outcome": "partial_hit",
				"spell_effect": encounter.get("spell_effect_map", {}).get(word, "none"),
				"is_repeat": false,
				"feedback": "Your spell partly worked! (Offline check: start the grader server for full grading.)",
				"offline": true,
				"mistakes": [],
				"strength": "",
				"next_step": "Start the grader server to get writing notes for this spell.",
			}
	return fizzle


func _has_word(text: String, word: String) -> bool:
	var regex := RegEx.create_from_string("\\b" + word.to_lower() + "\\b")
	return regex.search(text) != null

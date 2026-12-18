extends Node
## Loads every encounter in res://data/encounters/ and hands one out for each battle.

const ENCOUNTER_DIR := "res://data/encounters/"

var encounters: Dictionary = {}  # encounter id -> encounter Dictionary


func _ready() -> void:
	load_all()


func load_all() -> void:
	encounters.clear()
	var dir := DirAccess.open(ENCOUNTER_DIR)
	if dir == null:
		push_error("EncounterBank: can't open %s" % ENCOUNTER_DIR)
		return
	for file_name in dir.get_files():
		if not file_name.ends_with(".json"):
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string(ENCOUNTER_DIR + file_name))
		if data is Dictionary and data.has("id"):
			encounters[data["id"]] = data
		else:
			push_warning("EncounterBank: skipped %s (not a valid encounter)" % file_name)
	print("EncounterBank: loaded %d encounters" % encounters.size())


func get_by_id(id: String) -> Dictionary:
	return encounters.get(id, {})


## Picks a random encounter for this monster at this reading level.
## Falls back to any level if there's none at the one asked for.
func pick(monster: String, level: int, allow_pattern_breakers := false) -> Dictionary:
	var for_monster: Array = encounters.values().filter(
		func(e): return e["monster"] == monster)
	if for_monster.is_empty():
		return {}
	var allowed: Array = for_monster.filter(
		func(e): return allow_pattern_breakers or not e.get("pattern_breaker", false))
	if allowed.is_empty():
		allowed = for_monster
	var at_level: Array = allowed.filter(func(e): return int(e["level"]) == level)
	return (at_level if not at_level.is_empty() else allowed).pick_random()

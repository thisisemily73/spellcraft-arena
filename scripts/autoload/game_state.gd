extends Node
## Everything about the player that lasts between scenes and play sessions.
## Saved to one file, so progress and the spellbook are still there after the game closes.

const SAVE_PATH := "user://spellbook.json"

var xp := 0
var healed_zones: Array[String] = []        # monster ids whose village area is healed
var spellbook: Array[Dictionary] = []       # every spell the player named and saved, oldest first
var injured := false                        # lost a battle: no fighting until the healer
var monster_levels: Dictionary = {}         # monster id -> reading level (drops after a loss)

## Passed between the village and the battle scene (not saved).
var pending_battle: Dictionary = {}         # {monster_id, reading_level} set by the village
var last_battle: Dictionary = {}            # {monster_id, result: "won"/"lost"} for the village to react to
var return_position = null                  # where the player stands when they come back (Vector3)


func _ready() -> void:
	load_game()


## entry holds: name, spell, monster, encounter_id, outcome, clue, mistakes,
## strength, next_step, polished. The date is added here.
func add_to_spellbook(entry: Dictionary) -> void:
	entry["date"] = Time.get_date_string_from_system()
	spellbook.append(entry)
	save_game()


func save_game() -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("GameState: couldn't save (%s)" % error_string(FileAccess.get_open_error()))
		return
	file.store_string(JSON.stringify({
		"xp": xp,
		"spellbook": spellbook,
		"healed_zones": healed_zones,
		"injured": injured,
		"monster_levels": monster_levels,
	}, "  "))


func load_game() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if not data is Dictionary:
		push_warning("GameState: the save file is damaged, starting a new one")
		return
	xp = int(data.get("xp", 0))
	spellbook.clear()
	for entry in data.get("spellbook", []):
		if entry is Dictionary:
			spellbook.append(entry)
	healed_zones.clear()
	for zone in data.get("healed_zones", []):
		healed_zones.append(str(zone))
	injured = bool(data.get("injured", false))
	monster_levels = data.get("monster_levels", {})


## Starts the village demo over. The spellbook and XP are kept.
func restart_demo() -> void:
	healed_zones.clear()
	injured = false
	monster_levels.clear()
	return_position = null
	last_battle = {}
	save_game()


# Old name, still used by the spellbook code.
func save_spellbook() -> void:
	save_game()

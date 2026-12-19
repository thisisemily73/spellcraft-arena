extends Node
## Everything about the player that lasts between battles.
## The spellbook is saved to a file, so it's still there after the game closes.

const MAX_HEARTS := 5
const SAVE_PATH := "user://spellbook.json"

var xp := 0
var healed_zones: Array[String] = []
var spellbook: Array[Dictionary] = []  # every spell the player named and saved, oldest first


func _ready() -> void:
	load_spellbook()


## entry holds: name, spell, monster, encounter_id, outcome, clue, mistakes,
## strength, next_step, polished. The date is added here.
func add_to_spellbook(entry: Dictionary) -> void:
	entry["date"] = Time.get_date_string_from_system()
	spellbook.append(entry)
	save_spellbook()


func save_spellbook() -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("GameState: couldn't save the spellbook (%s)" % error_string(FileAccess.get_open_error()))
		return
	file.store_string(JSON.stringify({"xp": xp, "spellbook": spellbook}, "  "))


func load_spellbook() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if not data is Dictionary:
		push_warning("GameState: the spellbook file is damaged, starting a new one")
		return
	xp = int(data.get("xp", 0))
	spellbook.clear()
	for entry in data.get("spellbook", []):
		if entry is Dictionary:
			spellbook.append(entry)

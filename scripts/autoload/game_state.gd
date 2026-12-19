extends Node
## Everything about the player that lasts between scenes and play sessions.
## Saved to one file, so progress and the spellbook are still there after the game closes.

const SAVE_PATH := "user://spellbook.json"
const START_PAGES := 8
const BIG_BOOK_PAGES := 12      # earned by saving the village
const MAX_SPELL_LEVEL := 5
const GUESS_ELEMENT := {"cinder_hog": "water", "frost_gnawer": "fire", "lantern_thief": "light"}

var xp := 0
var healed_zones: Array[String] = []        # monster ids whose village area is healed
var spellbook: Array[Dictionary] = []       # the spells the player chose to keep, one per page
var pages := START_PAGES                    # how many spells the book can hold
var writing_log: Array = []                 # every spell ever written, for teachers (players never see it)
var injured := false                        # lost a battle: no fighting until the healer
var monster_levels: Dictionary = {}         # monster id -> reading level (drops after a loss)

## Passed between the village and the battle scene (not saved).
var pending_battle: Dictionary = {}         # {monster_id, reading_level} set by the village
var last_battle: Dictionary = {}            # {monster_id, result: "won"/"lost"} for the village to react to
var return_position = null                  # where the player stands when they come back (Vector3)


func _ready() -> void:
	load_game()


## entry holds: name, spell, element, monster, monster_name, encounter_id, outcome, clue,
## mistakes, strength, next_step, polished. Level and date are added here.
func add_to_spellbook(entry: Dictionary) -> void:
	entry["level"] = 1
	entry["date"] = Time.get_date_string_from_system()
	spellbook.append(entry)
	save_game()


func has_free_page() -> bool:
	return spellbook.size() < pages


## How strong a piece of writing is: partial 1, full 2, plus 1 if it had no mistakes.
func spell_power(outcome: String, polished: bool) -> int:
	return (2 if outcome == "full_hit" else 1) + (1 if polished else 0)


func entry_power(entry: Dictionary) -> int:
	return spell_power(str(entry.get("outcome", "")), bool(entry.get("polished", false)))


## Can new writing upgrade the spell on this page? It must be stronger (full instead of
## partial, or no mistakes), or just as strong but using a clue this spell hasn't used yet.
## Returns "" if yes, or the reason it can't.
func upgrade_blocker(index: int, power: int, clue) -> String:
	var old: Dictionary = spellbook[index]
	if int(old.get("level", 1)) >= MAX_SPELL_LEVEL:
		return "already max level"
	var old_power := entry_power(old)
	if power > old_power:
		return ""
	if power == old_power and clue != null and not _spell_clues(old).has(str(clue)):
		return ""
	if power < old_power:
		return "your new spell is weaker"
	return "needs a stronger spell or a new clue"


func _spell_clues(entry: Dictionary) -> Array:
	var clues: Array = entry.get("clues", [])
	if clues.is_empty() and entry.get("clue") != null:
		clues = [str(entry["clue"])]
	return clues


## Puts new writing on a page and raises its level. The name stays.
func upgrade_spell(index: int, new_writing: Dictionary) -> void:
	var entry: Dictionary = spellbook[index]
	var level := mini(int(entry.get("level", 1)) + 1, MAX_SPELL_LEVEL)
	var clues := _spell_clues(entry)
	if new_writing.get("clue") != null and not clues.has(str(new_writing["clue"])):
		clues.append(str(new_writing["clue"]))
	entry["clues"] = clues
	for key in new_writing:
		if key != "name":
			entry[key] = new_writing[key]
	entry["level"] = level
	entry["date"] = Time.get_date_string_from_system()
	save_game()


func replace_spell(index: int, entry: Dictionary) -> void:
	entry["level"] = 1
	entry["date"] = Time.get_date_string_from_system()
	spellbook[index] = entry
	save_game()


## Records every spell written (hits, fizzles, rewrites). Hidden from players.
func log_writing(record: Dictionary) -> void:
	record["date"] = Time.get_datetime_string_from_system()
	writing_log.append(record)
	save_game()


func save_game() -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("GameState: couldn't save (%s)" % error_string(FileAccess.get_open_error()))
		return
	file.store_string(JSON.stringify({
		"xp": xp,
		"spellbook": spellbook,
		"pages": pages,
		"writing_log": writing_log,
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
	pages = int(data.get("pages", START_PAGES))
	writing_log = data.get("writing_log", [])
	spellbook.clear()
	for entry in data.get("spellbook", []):
		if entry is Dictionary:
			if not entry.has("level"):
				entry["level"] = 1
			if str(entry.get("element", "none")) in ["", "none"]:
				entry["element"] = GUESS_ELEMENT.get(entry.get("monster", ""), "none")
			spellbook.append(entry)
	# Saves from before pages existed can hold too many spells: keep the newest,
	# move the rest to the writing log so nothing is lost.
	while spellbook.size() > pages:
		var extra: Dictionary = spellbook.pop_front()
		extra["moved_from_spellbook"] = true
		writing_log.append(extra)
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

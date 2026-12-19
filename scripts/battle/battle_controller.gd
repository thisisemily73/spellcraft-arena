extends Node3D
## One battle: a monster, a Field Guide passage, and turns until someone runs out of HP.
## Gray-box version (milestone M2): simple shapes stand in for the art.
##
## A turn:
##   1. Clue Hunt (optional): tap the sentence that shows the weakness to charge your next spell.
##   2. Spell: write it and cast it. The grader decides full hit, partial hit or fizzle.
##   3. Name it: after a hit, the player names the spell and it's saved to their Spellbook.
##   4. Monster's turn: it attacks, and a Shield question appears. Answer right to block it.
##
## From the village: the monster you bumped into is read from GameState.pending_battle.
## For testing on its own: pick the monster and level in the Inspector (click the Battle node), then press F6.

signal shield_answered(correct: bool)
signal spell_named(spell_name: String)
signal save_chosen(choice: Dictionary)   # {"kind": "new"/"upgrade"/"replace"/"skip", "index": page}

@export var monster_id := "cinder_hog"
@export_range(1, 3) var reading_level := 1
## For testing one passage: type its id (like lantern_thief-L2-v2). Leave blank for a random one.
@export var encounter_override := ""

## Battle rules. Tune these after playtests and log changes in the dev book.
const MONSTER_MAX_HP := 5
const DAMAGE := {"full_hit": 2, "partial_hit": 1, "fizzle": 0}
const CHARGE_BONUS := 1            # extra damage from a successful Clue Hunt
const SHIELD_SECONDS := 15.0       # time to answer a Shield question
const PLAYER_MAX_HP := 100
const ATTACK_DAMAGE := 30          # monster hits you: wrong Shield answer or too slow
const BLOCKED_DAMAGE := 10         # a blocked attack still stings a little
const ENRAGED_MULTIPLIER := 1.5    # after you fizzle, the monster's next attack is stronger
const LOW_HP := 30                 # the HP bar turns red below this
const XP_PER_FULL_HIT := 10
const XP_CRITICAL_BONUS := 10
const XP_PER_STREAK_STEP := 5
const XP_POLISHED_BONUS := 5       # a hit with no spelling or grammar mistakes
const MAX_NAME_LENGTH := 30
const VILLAGE_SCENE := "res://scenes/village/village.tscn"
const MAX_SPELL_LENGTH := 200

const MONSTER_NAMES := {"cinder_hog": "Cinder Hog", "frost_gnawer": "Frost Gnawer", "lantern_thief": "Lantern Thief"}
const MONSTER_COLORS := {
	"cinder_hog": Color(0.85, 0.32, 0.12),
	"frost_gnawer": Color(0.55, 0.8, 1.0),
	"lantern_thief": Color(0.3, 0.18, 0.45),
}
const EFFECT_COLORS := {"fire": Color(1.0, 0.45, 0.1), "light": Color(1.0, 0.95, 0.5), "water": Color(0.25, 0.55, 1.0)}

## Word banks for the "Name your spell!" suggestions.
const NAME_STARTS := {
	"water": ["Tidal", "Rainstorm", "Torrent", "Splash", "Bubble", "Downpour", "Riptide"],
	"fire": ["Ember", "Blaze", "Inferno", "Flame", "Scorch", "Sunfire", "Kindle"],
	"light": ["Radiant", "Sunbeam", "Glimmer", "Dazzle", "Starlight", "Lumen", "Beacon"],
	"none": ["Mystic", "Arcane", "Wild", "Brave", "Clever"],
}
const NAME_ENDS := ["Surge", "Blast", "Burst", "Strike", "Spiral", "Barrage", "Nova", "Charm", "Shield", "Wave", "Flare", "Bolt"]

enum State { READING, GRADING, RESOLVING, NAMING, DEFENDING, WON, LOST }

var state := State.READING
var encounter: Dictionary = {}
var monster_hp := MONSTER_MAX_HP
var player_hp := PLAYER_MAX_HP
var enraged := false             # you fizzled, so the next attack is stronger
var turn_hint := ""              # a fizzle hint to keep showing after the monster's turn
var previous_spells: Array = []
var used_clues: Array[int] = []  # key clues (by number) that already landed a full hit this battle
var fizzles := 0
var streak := 0                  # full hits in a row

var sentences: PackedStringArray = []
var hunting := false             # sentences are tappable right now
var hunt_used := false           # one Clue Hunt per turn
var charged := false             # next spell gets CHARGE_BONUS
var found_sentence := -1         # sentence highlighted after a good hunt

var from_village := false         # started by bumping into a monster in the village

var shield_queue: Array = []
var shield_correct_text := ""
var shield_prefix := ""          # "Too slow!" when time ran out
var shield_time_left := 0.0

@onready var camera: Camera3D = $Camera3D
@onready var player: MeshInstance3D = $Player
@onready var monster: MeshInstance3D = $Monster
@onready var player_hp_label: Label = %PlayerHPLabel
@onready var player_hp_bar: ProgressBar = %PlayerHP
@onready var monster_name_label: Label = %MonsterName
@onready var monster_hp_bar: ProgressBar = %MonsterHP
@onready var streak_label: Label = %StreakLabel
@onready var charge_label: Label = %ChargeLabel
@onready var passage_text: RichTextLabel = %PassageText
@onready var task_text: Label = %TaskText
@onready var read_aloud_button: Button = %ReadAloudButton
@onready var clue_hunt_button: Button = %ClueHuntButton
@onready var spell_input: TextEdit = %SpellInput
@onready var cast_button: Button = %CastButton
@onready var feedback_label: Label = %FeedbackLabel
@onready var shield_panel: PanelContainer = %ShieldPanel
@onready var shield_title: Label = %ShieldTitle
@onready var shield_question: Label = %ShieldQuestion
@onready var shield_timer_bar: ProgressBar = %ShieldTimer
@onready var choice_buttons: Array[Button] = [%ChoiceA, %ChoiceB, %ChoiceC]
@onready var crit_label: Label = %CritLabel
@onready var end_panel: PanelContainer = %EndPanel
@onready var end_label: Label = %EndLabel
@onready var again_button: Button = %AgainButton
@onready var spellbook_button: Button = %SpellbookButton
@onready var end_spellbook_button: Button = %EndSpellbookButton
@onready var clue_count_label: Label = %ClueCountLabel
@onready var name_panel: PanelContainer = %NamePanel
@onready var name_polished: Label = %NamePolished
@onready var name_choice_buttons: Array[Button] = [%NameChoice1, %NameChoice2, %NameChoice3]
@onready var name_input: LineEdit = %NameInput
@onready var save_name_button: Button = %SaveNameButton
@onready var name_title: Label = %NameTitle
@onready var save_info: Label = %SaveInfo
@onready var save_choices: VBoxContainer = %SaveChoices
@onready var naming_widgets: Array[Control] = [%NamePolished, %Hint, %NameChoice1, %NameChoice2, %NameChoice3, %CustomRow]
@onready var spellbook: PanelContainer = %Spellbook

var _hp_fill: StyleBoxFlat        # the player's HP bar color (green, red when low)
var _monster_start: Vector3
var _camera_start: Vector3


func _ready() -> void:
	_monster_start = monster.position
	_camera_start = camera.position
	cast_button.pressed.connect(cast)
	read_aloud_button.pressed.connect(read_aloud)
	clue_hunt_button.pressed.connect(start_clue_hunt)
	passage_text.meta_clicked.connect(_on_sentence_clicked)
	again_button.pressed.connect(_on_again_pressed)
	spell_input.gui_input.connect(_on_spell_input_gui_input)
	spell_input.text_changed.connect(_limit_spell_length)
	for button in choice_buttons:
		button.pressed.connect(_on_choice_pressed.bind(button))
	for button in name_choice_buttons:
		button.pressed.connect(func(): _finish_naming(button.text))
	name_input.max_length = MAX_NAME_LENGTH
	name_input.text_submitted.connect(_finish_naming)
	name_input.text_changed.connect(func(t): save_name_button.disabled = t.strip_edges().is_empty())
	save_name_button.pressed.connect(func(): _finish_naming(name_input.text))
	spellbook_button.pressed.connect(open_spellbook)
	end_spellbook_button.pressed.connect(open_spellbook)
	spellbook.closed.connect(_on_spellbook_closed)
	if not GameState.pending_battle.is_empty():
		from_village = true
		monster_id = GameState.pending_battle["monster_id"]
		reading_level = int(GameState.pending_battle.get("reading_level", reading_level))
		encounter_override = ""
	start_battle()


func _process(delta: float) -> void:
	if state != State.DEFENDING:
		return
	shield_time_left -= delta
	shield_timer_bar.value = maxf(shield_time_left, 0.0)
	if shield_time_left <= 0.0:
		_finish_shield(false, "Too slow!")


# ---------------------------------------------------------------- battle flow

func start_battle() -> void:
	if encounter_override != "":
		encounter = EncounterBank.get_by_id(encounter_override)
		monster_id = encounter.get("monster", monster_id)
	else:
		encounter = EncounterBank.pick(monster_id, reading_level)
	if encounter.is_empty():
		feedback_label.text = "No encounters found for \"%s\". Check data/encounters/." % monster_id
		cast_button.disabled = true
		return
	print("Battle: ", encounter["id"])

	monster_hp = MONSTER_MAX_HP
	player_hp = PLAYER_MAX_HP
	enraged = false
	turn_hint = ""
	previous_spells.clear()
	used_clues.clear()
	fizzles = 0
	streak = 0
	charged = false
	found_sentence = -1
	shield_queue = encounter.get("shield_questions", []).duplicate()
	shield_queue.shuffle()

	var look := StandardMaterial3D.new()
	look.albedo_color = MONSTER_COLORS.get(monster_id, Color.GRAY)
	monster.material_override = look
	monster.position = _monster_start
	monster.scale = Vector3.ONE
	monster.show()

	monster_name_label.text = MONSTER_NAMES.get(monster_id, monster_id)
	sentences = _split_sentences(encounter["passage"])
	task_text.text = encounter["task_prompt"]
	spell_input.text = ""
	spell_input.placeholder_text = "Write your spell: what it does and why it works."
	feedback_label.text = "Read the Field Guide, then write your spell. Tip: use Clue Hunt to charge it!"
	shield_panel.hide()
	name_panel.hide()
	spellbook.hide()
	crit_label.hide()
	end_panel.hide()
	_start_turn()


func _start_turn() -> void:
	hunt_used = false
	hunting = false
	_render_passage()
	_update_hud()
	_set_state(State.READING)
	spell_input.grab_focus()


func cast() -> void:
	if state != State.READING:
		return
	var spell := spell_input.text.strip_edges()
	if spell.is_empty():
		feedback_label.text = "Write a spell first!"
		return
	if _is_repeat(spell):
		feedback_label.text = "The %s already blocked that spell! Find another clue in the Field Guide." % monster_name_label.text
		spell_input.text = ""
		await _shake(player, 0.1)
		return

	hunting = false
	_render_passage()
	_set_state(State.GRADING)
	feedback_label.text = "Casting..."
	var charging := _pulse(player)
	var result: Dictionary = await GraderClient.grade(encounter, spell, previous_spells)
	charging.kill()
	player.scale = Vector3.ONE
	previous_spells.append(spell)
	GameState.log_writing({
		"spell": spell,
		"monster": monster_id,
		"encounter_id": encounter.get("id", ""),
		"outcome": result.get("outcome", ""),
		"scores": [result.get("counters_weakness"), result.get("uses_passage"), result.get("complete_thought")],
		"mistakes": result.get("mistakes", []),
		"offline": result.get("offline", false),
	})
	await _resolve(result, spell)


func _resolve(result: Dictionary, spell: String) -> void:
	_set_state(State.RESOLVING)
	var outcome: String = result.get("outcome", "fizzle")
	var message: String = result.get("feedback", "")

	# Rule: a full hit needs a clue you haven't used yet (unless you've used them all).
	var clue = result.get("clue_used")
	var new_clue := false
	var clue_index := _key_clue_index(str(clue)) if clue != null else -1
	if outcome == "full_hit" and _clue_already_used(clue_index):
		outcome = "partial_hit"
		message = "You already used that clue! There's another clue %s of the Field Guide." % _where_is_unused_clue()
	elif outcome == "full_hit":
		new_clue = true
		if clue_index >= 0 and not used_clues.has(clue_index):
			used_clues.append(clue_index)

	var damage: int = DAMAGE.get(outcome, 0)
	var critical := false
	var polished := false
	if outcome != "fizzle" and charged:
		damage += CHARGE_BONUS
		critical = outcome == "full_hit" and new_clue
	charged = false

	if outcome == "fizzle":
		fizzles += 1
		streak = 0
		var hints: Array = encounter.get("hints", [])
		if not hints.is_empty():
			message = hints[mini(fizzles - 1, hints.size() - 1)]
		enraged = true
		turn_hint = message
		if fizzles >= 2:
			spell_input.placeholder_text = encounter.get("sentence_starter", "My spell uses ___ because the Field Guide says ___.")
		feedback_label.text = message
		await _fizzle_animation()
	else:
		if outcome == "full_hit":
			streak += 1
			GameState.xp += XP_PER_FULL_HIT + XP_PER_STREAK_STEP * (streak - 1)
		else:
			streak = 0
		if critical:
			GameState.xp += XP_CRITICAL_BONUS
			message = "CRITICAL HIT! " + message
		# Mistakes never lower damage. A spell with none earns a bonus instead.
		polished = result.has("mistakes") and result["mistakes"].is_empty() and not result.get("offline", false)
		if polished:
			GameState.xp += XP_POLISHED_BONUS
			message += " Polished! +%d XP" % XP_POLISHED_BONUS
		feedback_label.text = message
		await _cast_animation(result.get("spell_effect", "none"), critical or polished)
		monster_hp = maxi(monster_hp - damage, 0)
		_update_hud()
		if critical:
			await _critical_animation()
		elif damage > 0:
			await _shake(monster, 0.15)

	spell_input.text = ""
	_update_hud()
	if outcome != "fizzle":
		await _save_spell(result, spell, outcome, clue, polished)
	if monster_hp <= 0:
		await _win()
		return
	await _monster_turn()
	if player_hp <= 0:
		_lose()
	else:
		_start_turn()


func _win() -> void:
	_set_state(State.WON)
	var vanish := create_tween()
	vanish.tween_property(monster, "scale", Vector3.ZERO, 0.6)
	await vanish.finished
	monster.hide()
	feedback_label.text = "Victory! The village is safe from the %s." % monster_name_label.text
	end_label.text = "You defeated the %s!\nXP: %d" % [monster_name_label.text, GameState.xp]
	if from_village:
		if not GameState.healed_zones.has(monster_id):
			GameState.healed_zones.append(monster_id)
		GameState.last_battle = {"monster_id": monster_id, "result": "won"}
		again_button.text = "Back to the village"
	else:
		again_button.text = "Battle again"
	GameState.save_game()
	end_panel.show()


func _lose() -> void:
	_set_state(State.LOST)
	feedback_label.text = "The %s was too strong this time." % monster_name_label.text
	reading_level = maxi(reading_level - 1, 1)  # rematch with an easier passage
	if from_village:
		end_label.text = "You got away, but you're seriously injured!\nVisit the healer before you fight again."
		again_button.text = "Back to the village"
		GameState.injured = true
		GameState.monster_levels[monster_id] = reading_level
		GameState.last_battle = {"monster_id": monster_id, "result": "lost"}
		GameState.save_game()
	else:
		end_label.text = "Out of energy!\nYou head home to recharge."
		again_button.text = "Try again"
	end_panel.show()


func _on_again_pressed() -> void:
	if from_village:
		GameState.pending_battle = {}
		get_tree().change_scene_to_file(VILLAGE_SCENE)
	else:
		start_battle()


# ---------------------------------------------------------------- clue hunt

func start_clue_hunt() -> void:
	if state != State.READING or hunt_used or charged:
		return
	hunting = true
	feedback_label.text = "Clue Hunt: tap the sentence that shows how to beat the %s." % monster_name_label.text
	_render_passage()


func _on_sentence_clicked(meta) -> void:
	if not hunting or state != State.READING:
		return
	var index := int(str(meta))
	if used_clues.has(_key_clue_index(sentences[index])):
		feedback_label.text = "You already used that clue! Tap a different one."
		return  # doesn't use up the Clue Hunt
	hunting = false
	hunt_used = true
	if _is_key_clue(sentences[index]):
		charged = true
		found_sentence = index
		feedback_label.text = "Great find! Your next spell is CHARGED. Use that clue in your spell."
		_pulse_once(player)
	else:
		feedback_label.text = "Not that one. That sentence doesn't show how to beat it. Try again next turn!"
	_render_passage()
	_update_hud()
	spell_input.grab_focus()


func _render_passage() -> void:
	passage_text.meta_underlined = hunting
	var parts: PackedStringArray = []
	for i in sentences.size():
		var s := sentences[i]
		if hunting:
			parts.append("[url=%d]%s[/url]" % [i, s])
		elif used_clues.has(_key_clue_index(s)):
			parts.append("[bgcolor=#cfe8c4]%s[/bgcolor]" % s)
		elif i == found_sentence:
			parts.append("[bgcolor=#ffe28a]%s[/bgcolor]" % s)
		else:
			parts.append(s)
	passage_text.text = " ".join(parts)
	clue_hunt_button.disabled = state != State.READING or hunt_used or charged
	clue_hunt_button.text = "Hunting..." if hunting else "Clue Hunt"


func _split_sentences(passage: String) -> PackedStringArray:
	var found: PackedStringArray = []
	var regex := RegEx.create_from_string("[^.!?]+[.!?]+")
	for m in regex.search_all(passage):
		found.append(m.get_string().strip_edges())
	return found


func _is_key_clue(sentence: String) -> bool:
	return _key_clue_index(sentence) >= 0


## Which key clue (0, 1, 2...) this text is, or -1 if it isn't one.
func _key_clue_index(text: String) -> int:
	var t := _normalize(text)
	if t.is_empty():
		return -1
	var key_clues: Array = encounter.get("key_clues", [])
	for i in key_clues.size():
		var c := _normalize(str(key_clues[i]))
		if t == c or t.contains(c) or c.contains(t):
			return i
	return -1


## "near the beginning", "in the middle" or "near the end": where an unused key clue is.
func _where_is_unused_clue() -> String:
	for i in sentences.size():
		var k := _key_clue_index(sentences[i])
		if k >= 0 and not used_clues.has(k):
			var spot := float(i) / maxi(sentences.size() - 1, 1)
			if spot < 0.34:
				return "near the beginning"
			elif spot < 0.67:
				return "in the middle"
			return "near the end"
	return "somewhere"


# ---------------------------------------------------------------- monster turn and shield

func _monster_turn() -> void:
	if shield_queue.is_empty():
		shield_queue = encounter.get("shield_questions", []).duplicate()
		shield_queue.shuffle()
	if shield_queue.is_empty():
		return  # an encounter without shield questions: the monster skips its turn

	var question: Dictionary = shield_queue.pop_back()
	var windup := create_tween()
	windup.tween_property(monster, "scale", Vector3.ONE * 1.2, 0.25)
	await windup.finished

	var choices: Array = []
	for i in question["choices"].size():
		choices.append({"text": question["choices"][i], "correct": i == int(question["answer"])})
	choices.shuffle()
	for i in choice_buttons.size():
		var button := choice_buttons[i]
		button.visible = i < choices.size()
		if button.visible:
			button.text = choices[i]["text"]
			button.set_meta("correct", choices[i]["correct"])
			button.disabled = false
	shield_correct_text = question["choices"][int(question["answer"])]
	if enraged:
		shield_title.text = "Your fizzle made the %s ENRAGED! Answer to raise your shield!" % monster_name_label.text
	else:
		shield_title.text = "The %s attacks! Answer to raise your shield!" % monster_name_label.text
	shield_question.text = question["question"]
	shield_timer_bar.max_value = SHIELD_SECONDS
	shield_time_left = SHIELD_SECONDS
	shield_panel.show()
	_set_state(State.DEFENDING)

	var blocked: bool = await shield_answered
	shield_panel.hide()
	var hurt := BLOCKED_DAMAGE if blocked else ATTACK_DAMAGE
	if enraged:
		hurt = int(round(hurt * ENRAGED_MULTIPLIER))
	enraged = false
	if blocked:
		feedback_label.text = "Blocked! The attack only did %d damage." % hurt
	else:
		feedback_label.text = ("%s Ouch! -%d HP. The answer was: %s" % [shield_prefix, hurt, shield_correct_text]).strip_edges()
	if turn_hint != "":
		feedback_label.text += "\nHint: " + turn_hint
		turn_hint = ""
	await _monster_attack(blocked)
	player_hp = maxi(player_hp - hurt, 0)
	_update_hud()
	monster.scale = Vector3.ONE


func _on_choice_pressed(button: Button) -> void:
	if state != State.DEFENDING:
		return
	_finish_shield(button.get_meta("correct"), "")


func _finish_shield(correct: bool, prefix: String) -> void:
	if state != State.DEFENDING:
		return
	_set_state(State.RESOLVING)
	for b in choice_buttons:
		b.disabled = true
	shield_prefix = prefix
	shield_answered.emit(correct)


# ---------------------------------------------------------------- reading aloud, state, HUD

func read_aloud() -> void:
	var voices := DisplayServer.tts_get_voices_for_language("en")
	if voices.is_empty():
		feedback_label.text = "Read-aloud is off: turn on Audio > General > Text To Speech in Project Settings."
		return
	DisplayServer.tts_stop()
	var words: String = shield_question.text if state == State.DEFENDING else encounter.get("passage", "")
	DisplayServer.tts_speak(words, voices[0])


func _set_state(new_state: State) -> void:
	state = new_state
	var reading := state == State.READING
	spell_input.editable = reading
	cast_button.disabled = not reading
	cast_button.text = "Casting..." if state == State.GRADING else "Cast"
	clue_hunt_button.disabled = not reading or hunt_used or charged
	spellbook_button.disabled = state not in [State.READING, State.WON, State.LOST]


func _update_hud() -> void:
	player_hp_label.text = "You %d" % player_hp
	player_hp_bar.max_value = PLAYER_MAX_HP
	player_hp_bar.value = player_hp
	if _hp_fill == null:
		_hp_fill = player_hp_bar.get_theme_stylebox("fill").duplicate()
		player_hp_bar.add_theme_stylebox_override("fill", _hp_fill)
	_hp_fill.bg_color = Color(0.85, 0.22, 0.2) if player_hp < LOW_HP else Color(0.3, 0.75, 0.35)
	monster_hp_bar.max_value = MONSTER_MAX_HP
	monster_hp_bar.value = monster_hp
	streak_label.visible = streak >= 2
	streak_label.text = "Streak x%d" % streak
	charge_label.visible = charged
	clue_count_label.text = "Clues used: %d / %d" % [used_clues.size(), encounter.get("key_clues", []).size()]


# ---------------------------------------------------------------- rules: repeats and clues

## A spell that's nearly the same words as an earlier one does nothing.
## Checked here in code, not by the AI, so it's instant and always the same.
func _is_repeat(spell: String) -> bool:
	var words := _word_set(spell)
	for earlier in previous_spells:
		var other := _word_set(earlier)
		var shared := 0
		for w in words:
			if other.has(w):
				shared += 1
		var total := words.size() + other.size() - shared
		if total > 0 and float(shared) / total >= 0.8:
			return true
	return false


## A full hit needs a clue you haven't used yet, unless you've used them all.
func _clue_already_used(clue_index: int) -> bool:
	if clue_index < 0 or used_clues.is_empty():
		return false
	if used_clues.size() >= encounter.get("key_clues", []).size():
		return false
	return used_clues.has(clue_index)


func _normalize(text: String) -> String:
	var regex := RegEx.create_from_string("[^a-z0-9 ]")
	return " ".join(regex.sub(text.to_lower(), " ", true).split(" ", false))


func _word_set(text: String) -> Dictionary:
	var found := {}
	for w in _normalize(text).split(" ", false):
		found[w] = true
	return found


# ---------------------------------------------------------------- naming spells and the spellbook

## After a hit: keep the spell on a new page, upgrade a spell of the same element,
## replace a page when the book is full, or don't save it.
func _save_spell(result: Dictionary, spell: String, outcome: String, clue, polished: bool) -> void:
	var result_message := feedback_label.text
	var element := str(result.get("spell_effect", "none"))
	if element == "none":
		element = GameState.GUESS_ELEMENT.get(monster_id, "none")
	var writing := {
		"spell": spell,
		"element": element,
		"monster": monster_id,
		"monster_name": monster_name_label.text,
		"encounter_id": encounter.get("id", ""),
		"outcome": outcome,
		"clue": clue,
		"mistakes": result.get("mistakes", []),
		"strength": result.get("strength", ""),
		"next_step": result.get("next_step", ""),
		"polished": polished,
	}
	var power := GameState.spell_power(outcome, polished)

	_set_state(State.NAMING)
	name_panel.show()
	var choice := await _ask_save_choice(element, power, clue)
	var message := ""
	match choice["kind"]:
		"upgrade":
			var entry: Dictionary = GameState.spellbook[choice["index"]]
			GameState.upgrade_spell(choice["index"], writing)
			message = "%s leveled up to Lv %d!" % [entry["name"], entry["level"]]
		"new", "replace":
			var spell_name := await _ask_name(spell, element, polished)
			writing["name"] = spell_name
			if choice["kind"] == "new":
				GameState.add_to_spellbook(writing)
			else:
				GameState.replace_spell(choice["index"], writing)
			message = "Saved \"%s\" to your Spellbook!" % spell_name
		_:
			message = "Spell not saved."
	name_panel.hide()
	feedback_label.text = "%s %s" % [message, result_message]
	_set_state(State.RESOLVING)


## Shows the save options as buttons and waits for one.
func _ask_save_choice(element: String, power: int, clue, replacing := false) -> Dictionary:
	for child in save_choices.get_children():
		child.queue_free()
	for w in naming_widgets:
		w.hide()
	save_choices.show()
	save_info.show()
	var book := GameState.spellbook
	save_info.text = "Pages used: %d / %d" % [book.size(), GameState.pages]

	if replacing:
		name_title.text = "Which page do you want to replace?"
		for i in book.size():
			_add_choice("%s (Lv %d)" % [book[i]["name"], int(book[i].get("level", 1))], {"kind": "replace", "index": i})
		_add_choice("Back", {"kind": "back"})
	else:
		name_title.text = "Save your spell?"
		if GameState.has_free_page():
			_add_choice("New page", {"kind": "new"})
		for i in book.size():
			if str(book[i].get("element", "")) != element:
				continue
			var level := int(book[i].get("level", 1))
			var blocker := GameState.upgrade_blocker(i, power, clue)
			if blocker == "":
				_add_choice("Upgrade %s (Lv %d to Lv %d)" % [book[i]["name"], level, level + 1], {"kind": "upgrade", "index": i})
			else:
				_add_choice("%s (Lv %d): %s" % [book[i]["name"], level, blocker], {}, true)
		if not GameState.has_free_page():
			_add_choice("Replace a page...", {"kind": "pick_replace"})
		_add_choice("Don't save", {"kind": "skip"})

	var choice: Dictionary = await save_chosen
	if choice["kind"] == "pick_replace":
		return await _ask_save_choice(element, power, clue, true)
	if choice["kind"] == "back":
		return await _ask_save_choice(element, power, clue, false)
	return choice


func _add_choice(text: String, choice: Dictionary, disabled := false) -> void:
	var button := Button.new()
	button.text = text
	button.disabled = disabled
	button.add_theme_font_size_override("font_size", 20)
	button.pressed.connect(func(): save_chosen.emit(choice))
	save_choices.add_child(button)


func _ask_name(spell: String, element: String, polished: bool) -> String:
	save_choices.hide()
	save_info.hide()
	name_title.text = "Name your spell!"
	for w in naming_widgets:
		w.show()
	%NamePolished.visible = polished
	var names := _suggest_names(spell, element)
	for i in name_choice_buttons.size():
		name_choice_buttons[i].text = names[i]
	name_input.text = ""
	save_name_button.disabled = true
	name_choice_buttons[0].grab_focus()
	return await spell_named


func _finish_naming(spell_name: String) -> void:
	spell_name = spell_name.strip_edges().left(MAX_NAME_LENGTH)
	if state != State.NAMING or spell_name.is_empty():
		return
	spell_named.emit(spell_name)


## Three made-up names. One uses a counter word from the spell itself, like "Stream Surge".
func _suggest_names(spell: String, effect: String) -> Array:
	var starts: Array = NAME_STARTS.get(effect, NAME_STARTS["none"]).duplicate()
	starts.shuffle()
	var ends: Array = NAME_ENDS.duplicate()
	ends.shuffle()
	var spell_words := _word_set(spell)
	for word in encounter.get("accepted_counters", []):
		if spell_words.has(str(word)):
			starts.push_front(str(word).capitalize())
			break
	var names: Array = []
	for start in starts:
		var end: String = ends[names.size()]
		if start.to_lower().contains(end.to_lower()):
			end = ends[ends.size() - 1 - names.size()]
		var spell_name := "%s %s" % [start, end]
		if not names.has(spell_name):
			names.append(spell_name)
		if names.size() == 3:
			break
	return names


func open_spellbook() -> void:
	if state not in [State.READING, State.WON, State.LOST]:
		return
	spellbook.open()


func _on_spellbook_closed() -> void:
	if state == State.READING:
		spell_input.grab_focus()


# ---------------------------------------------------------------- input

func _on_spell_input_gui_input(event: InputEvent) -> void:
	# Enter casts the spell (Shift + Enter still makes a new line).
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode in [KEY_ENTER, KEY_KP_ENTER] and not event.shift_pressed:
		spell_input.accept_event()
		cast()


func _limit_spell_length() -> void:
	if spell_input.text.length() > MAX_SPELL_LENGTH:
		spell_input.text = spell_input.text.left(MAX_SPELL_LENGTH)
		spell_input.set_caret_column(MAX_SPELL_LENGTH)


# ---------------------------------------------------------------- gray-box animations (real art comes in M4)

func _pulse(node: Node3D) -> Tween:
	var tween := create_tween().set_loops()
	tween.tween_property(node, "scale", Vector3.ONE * 1.12, 0.3)
	tween.tween_property(node, "scale", Vector3.ONE, 0.3)
	return tween


func _pulse_once(node: Node3D) -> void:
	var tween := create_tween()
	tween.tween_property(node, "scale", Vector3.ONE * 1.25, 0.15)
	tween.tween_property(node, "scale", Vector3.ONE, 0.2)


func _make_orb(color: Color, size := 1.0) -> MeshInstance3D:
	var orb := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = 0.25 * size
	ball.height = 0.5 * size
	orb.mesh = ball
	var glow := StandardMaterial3D.new()
	glow.albedo_color = color
	glow.emission_enabled = true
	glow.emission = color
	orb.material_override = glow
	add_child(orb)
	orb.global_position = player.global_position + Vector3(0.6, 0.4, 0)
	return orb


func _cast_animation(effect: String, critical := false) -> void:
	var orb := _make_orb(EFFECT_COLORS.get(effect, Color.WHITE), 2.0 if critical else 1.0)
	var fly := create_tween()
	fly.tween_property(orb, "global_position", monster.global_position, 0.45)
	await fly.finished
	orb.queue_free()


func _fizzle_animation() -> void:
	var orb := _make_orb(Color(0.6, 0.6, 0.6))
	var puff := create_tween()
	puff.tween_property(orb, "scale", Vector3.ZERO, 0.4)
	await puff.finished
	orb.queue_free()


func _critical_animation() -> void:
	crit_label.show()
	crit_label.pivot_offset = crit_label.size / 2
	crit_label.scale = Vector2.ONE * 0.3
	var pop := create_tween().set_parallel()
	pop.tween_property(crit_label, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var quake := create_tween()
	for i in 8:
		var offset := Vector3(randf_range(-0.2, 0.2), randf_range(-0.15, 0.15), 0)
		quake.tween_property(camera, "position", _camera_start + offset, 0.04)
	quake.tween_property(camera, "position", _camera_start, 0.05)
	_shake(monster, 0.3)  # runs alongside the camera quake, which lasts longer
	await quake.finished
	await get_tree().create_timer(0.5).timeout
	crit_label.hide()


func _shake(node: Node3D, amount: float) -> void:
	var start := node.position
	var shake := create_tween()
	for i in 4:
		shake.tween_property(node, "position", start + Vector3(amount if i % 2 == 0 else -amount, 0, 0), 0.05)
	shake.tween_property(node, "position", start, 0.05)
	await shake.finished


func _monster_attack(blocked: bool) -> void:
	var lunge := create_tween()
	var toward_player := _monster_start.lerp(player.position, 0.5 if blocked else 0.7)
	lunge.tween_property(monster, "position", toward_player, 0.18)
	lunge.tween_property(monster, "position", _monster_start, 0.25)
	if blocked:
		var bubble := _make_orb(Color(0.4, 0.75, 1.0, 0.35), 4.0)
		var see_through := bubble.material_override as StandardMaterial3D
		see_through.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		bubble.global_position = player.global_position
		var fade := create_tween()
		fade.tween_property(bubble, "scale", Vector3.ONE * 1.2, 0.4)
		fade.tween_callback(bubble.queue_free)
	else:
		# Shake the player as the hit lands, without pausing the lunge.
		get_tree().create_timer(0.18).timeout.connect(func(): _shake(player, 0.15))
	await lunge.finished
	await get_tree().create_timer(0.1).timeout

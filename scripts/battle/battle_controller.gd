extends Node3D
## One battle: a monster, a Field Guide passage, and spells until someone runs out of HP.
## Gray-box version (milestone M2): simple shapes stand in for the art.
##
## Pick the monster and level in the Inspector (click the Battle node), then press F6.

@export var monster_id := "cinder_hog"
@export_range(1, 3) var reading_level := 1

## Battle rules from chapter 3 of the dev book. Tune these after playtests.
const MONSTER_MAX_HP := 4
const DAMAGE := {"full_hit": 2, "partial_hit": 1, "fizzle": 0}
const XP_PER_FULL_HIT := 10
const MAX_SPELL_LENGTH := 200

const MONSTER_NAMES := {"cinder_hog": "Cinder Hog", "frost_gnawer": "Frost Gnawer", "lantern_thief": "Lantern Thief"}
const MONSTER_COLORS := {
	"cinder_hog": Color(0.85, 0.32, 0.12),
	"frost_gnawer": Color(0.55, 0.8, 1.0),
	"lantern_thief": Color(0.3, 0.18, 0.45),
}
const EFFECT_COLORS := {"fire": Color(1.0, 0.45, 0.1), "light": Color(1.0, 0.95, 0.5), "water": Color(0.25, 0.55, 1.0)}

enum State { READING, GRADING, RESOLVING, WON, LOST }

var state := State.READING
var encounter: Dictionary = {}
var monster_hp := MONSTER_MAX_HP
var hearts := GameState.MAX_HEARTS
var previous_spells: Array = []
var fizzles := 0

@onready var player: MeshInstance3D = $Player
@onready var monster: MeshInstance3D = $Monster
@onready var hearts_label: Label = %HeartsLabel
@onready var monster_name_label: Label = %MonsterName
@onready var monster_hp_bar: ProgressBar = %MonsterHP
@onready var passage_text: RichTextLabel = %PassageText
@onready var task_text: Label = %TaskText
@onready var read_aloud_button: Button = %ReadAloudButton
@onready var spell_input: TextEdit = %SpellInput
@onready var cast_button: Button = %CastButton
@onready var feedback_label: Label = %FeedbackLabel
@onready var end_panel: PanelContainer = %EndPanel
@onready var end_label: Label = %EndLabel
@onready var again_button: Button = %AgainButton

var _monster_start: Vector3


func _ready() -> void:
	_monster_start = monster.position
	cast_button.pressed.connect(cast)
	read_aloud_button.pressed.connect(read_aloud)
	again_button.pressed.connect(start_battle)
	spell_input.gui_input.connect(_on_spell_input_gui_input)
	spell_input.text_changed.connect(_limit_spell_length)
	start_battle()


func start_battle() -> void:
	encounter = EncounterBank.pick(monster_id, reading_level)
	if encounter.is_empty():
		feedback_label.text = "No encounters found for \"%s\". Check data/encounters/." % monster_id
		cast_button.disabled = true
		return
	print("Battle: ", encounter["id"])

	monster_hp = MONSTER_MAX_HP
	hearts = GameState.MAX_HEARTS
	previous_spells.clear()
	fizzles = 0

	var look := StandardMaterial3D.new()
	look.albedo_color = MONSTER_COLORS.get(monster_id, Color.GRAY)
	monster.material_override = look
	monster.position = _monster_start
	monster.scale = Vector3.ONE
	monster.show()

	monster_name_label.text = MONSTER_NAMES.get(monster_id, monster_id)
	passage_text.text = encounter["passage"]
	task_text.text = encounter["task_prompt"]
	spell_input.text = ""
	spell_input.placeholder_text = "Write your spell: what it does and why it works."
	feedback_label.text = "Read the Field Guide, then write your spell."
	end_panel.hide()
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

	_set_state(State.GRADING)
	feedback_label.text = "Casting..."
	var charging := _pulse(player)
	var result: Dictionary = await GraderClient.grade(encounter, spell, previous_spells)
	charging.kill()
	player.scale = Vector3.ONE
	previous_spells.append(spell)
	await _resolve(result, spell)


func _resolve(result: Dictionary, spell: String) -> void:
	_set_state(State.RESOLVING)
	var outcome: String = result.get("outcome", "fizzle")
	var damage: int = DAMAGE.get(outcome, 0)
	var message: String = result.get("feedback", "")
	if result.get("is_repeat", false) and damage > 0:
		damage = int(damage / 2.0)
		message = "The %s has seen that spell before and dodges some of it! %s" % [monster_name_label.text, message]
	feedback_label.text = message

	if outcome == "fizzle":
		fizzles += 1
		# Hints go by how many times THIS player has fizzled: first fizzle, first hint.
		var hints: Array = encounter.get("hints", [])
		if not hints.is_empty():
			feedback_label.text = hints[mini(fizzles - 1, hints.size() - 1)]
		await _fizzle_animation()
		await _monster_attack()
		hearts -= 1
		if fizzles >= 2:
			spell_input.placeholder_text = encounter.get("sentence_starter", "My spell uses ___ because the Field Guide says ___.")
	else:
		await _cast_animation(result.get("spell_effect", "none"))
		monster_hp = maxi(monster_hp - damage, 0)
		if damage > 0:
			await _hit_animation()
		if outcome == "full_hit":
			GameState.xp += XP_PER_FULL_HIT
			GameState.add_to_spellbook(spell, monster_id, result.get("clue_used"))

	spell_input.text = ""
	_update_hud()
	if monster_hp <= 0:
		await _win()
	elif hearts <= 0:
		_lose()
	else:
		_set_state(State.READING)
		spell_input.grab_focus()


func _win() -> void:
	_set_state(State.WON)
	var vanish := create_tween()
	vanish.tween_property(monster, "scale", Vector3.ZERO, 0.6)
	await vanish.finished
	monster.hide()
	end_label.text = "You defeated the %s!\nXP: %d" % [monster_name_label.text, GameState.xp]
	again_button.text = "Battle again"
	end_panel.show()


func _lose() -> void:
	_set_state(State.LOST)
	end_label.text = "Out of energy!\nYou head home to recharge."
	again_button.text = "Try again"
	reading_level = maxi(reading_level - 1, 1)  # rematch with an easier passage
	end_panel.show()


func read_aloud() -> void:
	var voices := DisplayServer.tts_get_voices_for_language("en")
	if voices.is_empty():
		feedback_label.text = "Read-aloud is off: turn on Audio > General > Text To Speech in Project Settings."
		return
	DisplayServer.tts_stop()
	DisplayServer.tts_speak(encounter.get("passage", ""), voices[0])


func _set_state(new_state: State) -> void:
	state = new_state
	var reading := state == State.READING
	spell_input.editable = reading
	cast_button.disabled = not reading
	cast_button.text = "Casting..." if state == State.GRADING else "Cast"


func _update_hud() -> void:
	hearts_label.text = "Hearts: %d / %d" % [hearts, GameState.MAX_HEARTS]
	monster_hp_bar.max_value = MONSTER_MAX_HP
	monster_hp_bar.value = monster_hp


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


# ---- Gray-box animations: placeholders until the real art arrives in M4 ----

func _pulse(node: Node3D) -> Tween:
	var tween := create_tween().set_loops()
	tween.tween_property(node, "scale", Vector3.ONE * 1.12, 0.3)
	tween.tween_property(node, "scale", Vector3.ONE, 0.3)
	return tween


func _make_orb(color: Color) -> MeshInstance3D:
	var orb := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = 0.25
	ball.height = 0.5
	orb.mesh = ball
	var glow := StandardMaterial3D.new()
	glow.albedo_color = color
	glow.emission_enabled = true
	glow.emission = color
	orb.material_override = glow
	add_child(orb)
	orb.global_position = player.global_position + Vector3(0.6, 0.4, 0)
	return orb


func _cast_animation(effect: String) -> void:
	var orb := _make_orb(EFFECT_COLORS.get(effect, Color.WHITE))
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


func _hit_animation() -> void:
	var shake := create_tween()
	for i in 4:
		var offset := Vector3(0.15 if i % 2 == 0 else -0.15, 0, 0)
		shake.tween_property(monster, "position", _monster_start + offset, 0.05)
	shake.tween_property(monster, "position", _monster_start, 0.05)
	await shake.finished


func _monster_attack() -> void:
	var lunge := create_tween()
	var toward_player := _monster_start.lerp(player.position, 0.5)
	lunge.tween_property(monster, "position", toward_player, 0.18)
	lunge.tween_property(monster, "position", _monster_start, 0.25)
	await lunge.finished

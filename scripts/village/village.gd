extends Node3D
## The village demo: walk around, bump into monsters to battle them, heal each area of the village.
## Losing a battle leaves you injured until you visit the healer and read with her.

const BATTLE_SCENE := "res://scenes/battle/battle.tscn"
const HEALING_DIR := "res://data/healing/"
const CAMERA_OFFSET := Vector3(0, 15, 12.6)   # above and behind the player
const CAMERA_FOLLOW := 5.0
const HEALED_COLOR := Color(0.45, 0.72, 0.4)
const HEALED_GROUND := Color(0.55, 0.75, 0.48)

@onready var player: CharacterBody3D = $Player
@onready var camera: Camera3D = $Camera3D
@onready var monsters: Node3D = $Monsters
@onready var zones: Node3D = $Zones
@onready var ground_mesh: MeshInstance3D = $Ground/Mesh
@onready var healer_spot: Area3D = $HealerSpot

@onready var xp_label: Label = %XPLabel
@onready var status_label: Label = %StatusLabel
@onready var message_label: Label = %MessageLabel
@onready var spellbook_button: Button = %SpellbookButton
@onready var spellbook: PanelContainer = %Spellbook

@onready var healer_panel: PanelContainer = %HealerPanel
@onready var healer_title: Label = %HealerTitle
@onready var healer_passage: Label = %HealerPassage
@onready var healer_question: Label = %HealerQuestion
@onready var healer_choices: Array[Button] = [%HealerChoiceA, %HealerChoiceB, %HealerChoiceC]
@onready var healer_feedback: Label = %HealerFeedback
@onready var healer_close: Button = %HealerClose
@onready var healer_read_aloud: Button = %HealerReadAloud

@onready var saved_panel: PanelContainer = %SavedPanel
@onready var keep_button: Button = %KeepButton
@onready var restart_button: Button = %RestartButton

var busy := false              # a panel is open or a battle is starting
var grace := 1.0               # seconds after arriving when bumps are ignored
var message_time := 0.0
var healing: Dictionary = {}   # the healer's passage being read
var question_index := 0


func _ready() -> void:
	player.add_to_group("player")
	for monster in monsters.get_children():
		if GameState.healed_zones.has(monster.monster_id):
			monster.queue_free()
		else:
			monster.reading_level = int(GameState.monster_levels.get(monster.monster_id, monster.reading_level))
			monster.bumped.connect(_on_monster_bumped)
	_paint_zones()

	if GameState.return_position != null:
		player.global_position = GameState.return_position
	camera.global_position = player.global_position + CAMERA_OFFSET

	healer_spot.body_entered.connect(_on_healer_spot_entered)
	spellbook_button.pressed.connect(_open_spellbook)
	spellbook.closed.connect(func(): busy = false)
	for button in healer_choices:
		button.pressed.connect(_on_healer_choice.bind(button))
	healer_close.pressed.connect(_close_healer)
	healer_read_aloud.pressed.connect(_read_healer_aloud)
	keep_button.pressed.connect(_keep_exploring)
	restart_button.pressed.connect(_restart_demo)

	_react_to_last_battle()
	_update_hud()


func _process(delta: float) -> void:
	var goal := player.global_position + CAMERA_OFFSET
	camera.global_position = camera.global_position.lerp(goal, minf(CAMERA_FOLLOW * delta, 1.0))
	grace = maxf(grace - delta, 0.0)
	if message_time > 0.0:
		message_time -= delta
		if message_time <= 0.0:
			message_label.text = ""
	player.set_physics_process(not busy)


func _unhandled_input(event: InputEvent) -> void:
	if busy:
		return
	var clicked: bool = event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT
	if not clicked:
		return
	var from := camera.project_ray_origin(event.position)
	var spot = Plane(Vector3.UP, 0).intersects_ray(from, camera.project_ray_normal(event.position))
	if spot != null:
		player.walk_to(spot)


# ---------------------------------------------------------------- monsters and battles

func _on_monster_bumped(monster: Node3D) -> void:
	if busy or grace > 0.0:
		return
	var away: Vector3 = player.global_position - monster.global_position
	away.y = 0
	away = away.normalized() if away.length() > 0.01 else Vector3.BACK
	if GameState.injured:
		player.stop()
		player.global_position += away * 1.5
		show_message("You're too hurt to fight! Go to the Healer's hut first.")
		return

	busy = true
	player.stop()
	GameState.return_position = player.global_position + away * 2.5
	GameState.pending_battle = {"monster_id": monster.monster_id, "reading_level": monster.reading_level}
	show_message("A wild %s blocks your way!" % monster.get_node("NameLabel").text)
	var grow := create_tween()
	grow.tween_property(monster, "scale", Vector3.ONE * 1.4, 0.35)
	await grow.finished
	await get_tree().create_timer(0.4).timeout
	get_tree().change_scene_to_file(BATTLE_SCENE)


func _react_to_last_battle() -> void:
	var last := GameState.last_battle
	GameState.last_battle = {}
	if last.is_empty():
		if GameState.injured:
			show_message("You're injured! Walk to the Healer's hut to heal.", 6.0)
		return
	if last["result"] == "won":
		var place := "the village"
		for monster in monsters.get_children():
			if monster.monster_id == last["monster_id"]:
				place = monster.place_name
		show_message("You saved %s! Its colors are coming back." % place, 5.0)
		if _monsters_left() == 0:
			_show_village_saved()
	else:
		show_message("You're injured! Walk to the Healer's hut to heal. You'll walk slower until then.", 7.0)


func _monsters_left() -> int:
	var left := 0
	for monster in monsters.get_children():
		if not GameState.healed_zones.has(monster.monster_id):
			left += 1
	return left


func _paint_zones() -> void:
	for zone in zones.get_children():
		if GameState.healed_zones.has(zone.name):
			var look := StandardMaterial3D.new()
			look.albedo_color = HEALED_COLOR
			zone.material_override = look
	if _monsters_left() == 0:
		var green := StandardMaterial3D.new()
		green.albedo_color = HEALED_GROUND
		ground_mesh.material_override = green


func _show_village_saved() -> void:
	busy = true
	var reward := ""
	if GameState.pages < GameState.BIG_BOOK_PAGES:
		GameState.pages = GameState.BIG_BOOK_PAGES
		GameState.save_game()
		reward = "\nReward: your Spellbook grew to %d pages!" % GameState.pages
	%SavedLabel.text = "The village is saved!\nAll three monsters are gone and the colors are back.\nXP: %d   Spells in your Spellbook: %d%s" % [GameState.xp, GameState.spellbook.size(), reward]
	saved_panel.show()


func _keep_exploring() -> void:
	saved_panel.hide()
	busy = false


func _restart_demo() -> void:
	GameState.restart_demo()
	get_tree().reload_current_scene()


# ---------------------------------------------------------------- the healer

func _on_healer_spot_entered(body: Node3D) -> void:
	if not body.is_in_group("player") or busy:
		return
	if not GameState.injured:
		show_message("The healer waves at you: \"You look healthy! Come back if you get hurt.\"")
		return
	_open_healer()


func _open_healer() -> void:
	var passages := _load_healing_passages()
	if passages.is_empty():
		push_warning("Village: no healing passages in %s, healing right away" % HEALING_DIR)
		_heal()
		return
	busy = true
	player.stop()
	healing = passages.pick_random()
	question_index = 0
	healer_title.text = "The Healer's Hut: " + str(healing.get("title", ""))
	healer_passage.text = healing["passage"]
	healer_feedback.text = ""
	healer_close.hide()
	message_label.text = ""
	_show_healer_question()
	healer_panel.show()


func _show_healer_question() -> void:
	var question: Dictionary = healing["questions"][question_index]
	healer_question.text = "%d of %d: %s" % [question_index + 1, healing["questions"].size(), question["question"]]
	var choices: Array = []
	for i in question["choices"].size():
		choices.append({"text": question["choices"][i], "correct": i == int(question["answer"])})
	choices.shuffle()
	for i in healer_choices.size():
		var button := healer_choices[i]
		button.visible = i < choices.size()
		if button.visible:
			button.text = choices[i]["text"]
			button.set_meta("correct", choices[i]["correct"])
			button.disabled = false


func _on_healer_choice(button: Button) -> void:
	if not button.get_meta("correct"):
		button.disabled = true
		healer_feedback.text = "Not quite. Look at the story again and try another answer."
		return
	question_index += 1
	if question_index < healing["questions"].size():
		healer_feedback.text = "Yes! Next question."
		_show_healer_question()
	else:
		for b in healer_choices:
			b.hide()
		healer_question.text = ""
		healer_feedback.text = "You feel warm and strong again. You're ready to fight!"
		healer_close.show()
		healer_close.grab_focus()
		_heal()


func _heal() -> void:
	GameState.injured = false
	GameState.save_game()
	_update_hud()


func _close_healer() -> void:
	DisplayServer.tts_stop()
	healer_panel.hide()
	busy = false
	show_message("All healed! Go save the village.")


func _read_healer_aloud() -> void:
	var voices := DisplayServer.tts_get_voices_for_language("en")
	if voices.is_empty():
		return
	DisplayServer.tts_stop()
	DisplayServer.tts_speak(healer_passage.text + " " + healer_question.text, voices[0])


func _load_healing_passages() -> Array:
	var found: Array = []
	var dir := DirAccess.open(HEALING_DIR)
	if dir == null:
		return found
	for file_name in dir.get_files():
		if file_name.ends_with(".json"):
			var data = JSON.parse_string(FileAccess.get_file_as_string(HEALING_DIR + file_name))
			if data is Dictionary and data.has("passage") and data.has("questions"):
				found.append(data)
	return found


# ---------------------------------------------------------------- HUD

func show_message(text: String, seconds := 4.0) -> void:
	message_label.text = text
	message_time = seconds


func _open_spellbook() -> void:
	if busy:
		return
	busy = true
	player.stop()
	spellbook.open()


func _update_hud() -> void:
	xp_label.text = "XP: %d" % GameState.xp
	if GameState.injured:
		status_label.text = "Injured: visit the healer"
		status_label.add_theme_color_override("font_color", Color(1, 0.45, 0.4))
	else:
		status_label.text = "Monsters left: %d" % _monsters_left()
		status_label.add_theme_color_override("font_color", Color(1, 1, 1))

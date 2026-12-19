extends PanelContainer
## The player's Spellbook: every spell they named, what they wrote, and notes on their writing.
## Open it with open(). It reads GameState.spellbook, so it works from any scene.

signal closed

const OUTCOME_NAMES := {"full_hit": "Full hit", "partial_hit": "Partial hit"}

@onready var spell_list: ItemList = %SpellList
@onready var detail: RichTextLabel = %Detail
@onready var close_button: Button = %CloseButton

var _entries: Array = []  # newest first, same order as the list


func _ready() -> void:
	close_button.pressed.connect(close)
	spell_list.item_selected.connect(_show_entry)


func open() -> void:
	_entries = GameState.spellbook.duplicate()
	_entries.reverse()
	spell_list.clear()
	for entry in _entries:
		spell_list.add_item(str(entry.get("name", "Unnamed spell")))
	show()
	if _entries.is_empty():
		detail.text = "[i]No spells yet![/i]\n\nLand a hit in battle and name your spell to save it here."
	else:
		spell_list.select(0)
		_show_entry(0)
	close_button.grab_focus()


func close() -> void:
	hide()
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()


func _show_entry(index: int) -> void:
	var e: Dictionary = _entries[index]
	var mistakes: Array = e.get("mistakes", [])
	var lines: PackedStringArray = []

	lines.append("[font_size=30][b]%s[/b][/font_size]" % _safe(str(e.get("name", "Unnamed spell"))))
	lines.append("[color=#8a7a9a]%s  ·  %s  ·  %s[/color]" % [
		_safe(str(e.get("monster_name", e.get("monster", "")))),
		OUTCOME_NAMES.get(e.get("outcome", ""), "Hit"),
		str(e.get("date", "")),
	])
	if e.get("polished", false):
		lines.append("[color=#c99a00][b]Polished! No mistakes found.[/b][/color]")

	lines.append("\n[b]What you wrote[/b]")
	lines.append("[indent]%s[/indent]" % _mark_mistakes(str(e.get("spell", "")), mistakes))

	if not mistakes.is_empty():
		lines.append("\n[b]Fixes[/b]")
		for m in mistakes:
			lines.append("[indent][color=#c0392b][s]%s[/s][/color]  should be  [color=#1e8449]%s[/color][/indent]"
				% [_safe(str(m.get("wrong", ""))), _safe(str(m.get("fix", "")))])

	if str(e.get("strength", "")) != "":
		lines.append("\n[b]Strength[/b]")
		lines.append("[indent]%s[/indent]" % _safe(str(e["strength"])))
	if str(e.get("next_step", "")) != "":
		lines.append("\n[b]Try next time[/b]")
		lines.append("[indent]%s[/indent]" % _safe(str(e["next_step"])))
	if e.get("clue") != null and str(e.get("clue")) != "":
		lines.append("\n[b]Clue you used[/b]")
		lines.append("[indent][i]\"%s\"[/i][/indent]" % _safe(str(e["clue"])))

	detail.text = "\n".join(lines)
	# Wait until the new text is laid out, then jump back to the top (the name and outcome).
	await get_tree().process_frame
	detail.get_v_scroll_bar().value = 0


## Underlines each mistake in red inside the player's own words.
func _mark_mistakes(spell: String, mistakes: Array) -> String:
	var text := _safe(spell)
	for m in mistakes:
		var wrong := _safe(str(m.get("wrong", "")))
		if wrong.is_empty():
			continue
		var at := text.findn(wrong)
		if at >= 0:
			var original := text.substr(at, wrong.length())
			text = text.left(at) + "[color=#c0392b][u]" + original + "[/u][/color]" + text.substr(at + wrong.length())
	return text


## Kids' text could contain [ ], which BBCode would read as tags.
func _safe(text: String) -> String:
	return text.replace("[", "[lb]")

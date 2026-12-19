extends PanelContainer
## The player's Spellbook: one spell per page, with what they wrote and notes on their writing.
## A spell can be rewritten: if the new version is stronger, the spell levels up.
## Open it with open(). It reads GameState.spellbook, so it works from any scene.

signal closed

const OUTCOME_NAMES := {"full_hit": "Full hit", "partial_hit": "Partial hit"}
const ELEMENT_NAMES := {"water": "Water", "fire": "Fire", "light": "Light"}

@onready var spell_list: ItemList = %SpellList
@onready var detail: RichTextLabel = %Detail
@onready var close_button: Button = %CloseButton
@onready var pages_label: Label = %PagesLabel
@onready var rewrite_button: Button = %RewriteButton
@onready var rewrite_box: VBoxContainer = %RewriteBox
@onready var rewrite_input: TextEdit = %RewriteInput
@onready var rewrite_cast: Button = %RewriteCast
@onready var rewrite_cancel: Button = %RewriteCancel
@onready var rewrite_feedback: Label = %RewriteFeedback

var _order: Array[int] = []   # list row -> page number in GameState.spellbook (newest first)
var _page := -1               # the page being shown
var _checking := false


func _ready() -> void:
	close_button.pressed.connect(close)
	spell_list.item_selected.connect(func(row): _show_page(_order[row]))
	rewrite_button.pressed.connect(_start_rewrite)
	rewrite_cancel.pressed.connect(_end_rewrite)
	rewrite_cast.pressed.connect(_check_rewrite)


func open() -> void:
	_fill_list()
	show()
	if _order.is_empty():
		_page = -1
		detail.text = "[i]No spells yet![/i]\n\nLand a hit in battle and save your spell to fill your first page."
		rewrite_button.hide()
	else:
		spell_list.select(0)
		_show_page(_order[0])
	close_button.grab_focus()


func close() -> void:
	if _checking:
		return
	_end_rewrite()
	hide()
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()


func _fill_list() -> void:
	var book := GameState.spellbook
	pages_label.text = "Pages: %d / %d" % [book.size(), GameState.pages]
	spell_list.clear()
	_order.clear()
	for i in range(book.size() - 1, -1, -1):
		_order.append(i)
		spell_list.add_item("%s  Lv %d" % [book[i].get("name", "Unnamed spell"), int(book[i].get("level", 1))])


func _show_page(page: int) -> void:
	_page = page
	_end_rewrite()
	var e: Dictionary = GameState.spellbook[page]
	var mistakes: Array = e.get("mistakes", [])
	var lines: PackedStringArray = []

	lines.append("[font_size=30][b]%s[/b][/font_size]  [color=#6b3fa0][b]Lv %d[/b][/color]" % [_safe(str(e.get("name", "Unnamed spell"))), int(e.get("level", 1))])
	lines.append("[color=#8a7a9a]%s spell  ·  %s  ·  %s  ·  %s[/color]" % [
		ELEMENT_NAMES.get(e.get("element", ""), "Magic"),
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
	var max_level := int(e.get("level", 1)) >= GameState.MAX_SPELL_LEVEL
	rewrite_button.show()
	rewrite_button.disabled = max_level
	rewrite_button.text = "Max level!" if max_level else "Rewrite to upgrade"
	# Wait until the new text is laid out, then jump back to the top (the name and level).
	await get_tree().process_frame
	detail.get_v_scroll_bar().value = 0


# ---------------------------------------------------------------- rewriting

func _start_rewrite() -> void:
	if _page < 0:
		return
	rewrite_input.text = str(GameState.spellbook[_page].get("spell", ""))
	rewrite_feedback.text = ""
	rewrite_button.hide()
	rewrite_box.show()
	rewrite_input.grab_focus()


func _end_rewrite() -> void:
	rewrite_box.hide()
	if _page >= 0:
		rewrite_button.show()


func _check_rewrite() -> void:
	var entry: Dictionary = GameState.spellbook[_page]
	var text := rewrite_input.text.strip_edges().left(200)
	if text.is_empty():
		rewrite_feedback.text = "Write your spell first!"
		return
	if text.to_lower() == str(entry.get("spell", "")).to_lower():
		rewrite_feedback.text = "That's the same as before. Change something to make it stronger!"
		return
	var encounter := EncounterBank.get_by_id(str(entry.get("encounter_id", "")))
	if encounter.is_empty():
		rewrite_feedback.text = "This spell's Field Guide page is missing, so it can't be checked."
		return

	_checking = true
	rewrite_cast.disabled = true
	rewrite_cancel.disabled = true
	rewrite_feedback.text = "Checking your rewrite..."
	var result: Dictionary = await GraderClient.grade(encounter, text, [])
	_checking = false
	rewrite_cast.disabled = false
	rewrite_cancel.disabled = false

	var outcome := str(result.get("outcome", "fizzle"))
	var mistakes: Array = result.get("mistakes", [])
	var polished: bool = result.has("mistakes") and mistakes.is_empty() and not result.get("offline", false)
	GameState.log_writing({
		"spell": text,
		"monster": entry.get("monster", ""),
		"encounter_id": encounter.get("id", ""),
		"outcome": outcome,
		"mistakes": mistakes,
		"rewrite_of": entry.get("name", ""),
		"offline": result.get("offline", false),
	})
	if outcome == "fizzle":
		rewrite_feedback.text = "That version fizzles. " + str(result.get("feedback", "Check the Field Guide again."))
		return

	var power := GameState.spell_power(outcome, polished)
	if GameState.upgrade_blocker(_page, power, result.get("clue_used")) != "":
		var tips := []
		for m in mistakes:
			tips.append("\"%s\" should be \"%s\"" % [m.get("wrong", ""), m.get("fix", "")])
		var why := ("Still to fix: " + ", ".join(tips)) if not tips.is_empty() else str(result.get("next_step", ""))
		rewrite_feedback.text = "Not stronger yet. " + (why if why != "" else "Try using a different clue from the Field Guide.")
		return

	GameState.upgrade_spell(_page, {
		"spell": text,
		"outcome": outcome,
		"polished": polished,
		"mistakes": mistakes,
		"strength": result.get("strength", ""),
		"next_step": result.get("next_step", ""),
		"clue": result.get("clue_used"),
	})
	var page := _page
	_fill_list()
	spell_list.select(_order.find(page))
	await _show_page(page)
	detail.text = "[color=#1e8449][b]Your rewrite worked! %s leveled up to Lv %d![/b][/color]\n\n" % [_safe(str(entry["name"])), int(entry["level"])] + detail.text


# ---------------------------------------------------------------- text helpers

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

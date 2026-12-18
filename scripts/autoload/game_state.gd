extends Node
## Everything about the player that lasts between battles.

const MAX_HEARTS := 5

var xp := 0
var healed_zones: Array[String] = []
var spellbook: Array[Dictionary] = []  # every full-hit spell the player has written


func add_to_spellbook(spell: String, monster: String, clue) -> void:
	spellbook.append({"spell": spell, "monster": monster, "clue": clue})

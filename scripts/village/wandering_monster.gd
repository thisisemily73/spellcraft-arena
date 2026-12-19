extends Node3D
## A monster wandering near its spot in the village. Bumping into it starts a battle.
## Set monster_id and reading_level in the Inspector for each monster.

signal bumped(monster: Node3D)

@export var monster_id := "cinder_hog"
@export_range(1, 3) var reading_level := 1
@export var place_name := "the flower shop"   # used in messages: "The area around the flower shop is healed!"
@export var wander_radius := 3.0
@export var speed := 1.6

var home: Vector3
var goal: Vector3
var pause_left := 0.0

@onready var touch_area: Area3D = $TouchArea


func _ready() -> void:
	home = global_position
	goal = home
	touch_area.body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	# Bob up and down a little so it looks alive.
	$Body.position.y = 0.7 + sin(Time.get_ticks_msec() / 250.0) * 0.08
	if pause_left > 0.0:
		pause_left -= delta
		return
	var to_goal := goal - global_position
	to_goal.y = 0
	if to_goal.length() < 0.1:
		pause_left = randf_range(0.5, 2.0)
		var angle := randf() * TAU
		goal = home + Vector3(cos(angle), 0, sin(angle)) * randf() * wander_radius
		return
	global_position += to_goal.normalized() * minf(speed * delta, to_goal.length())
	look_at(Vector3(goal.x, global_position.y, goal.z), Vector3.UP, true)


func _on_body_entered(body: Node3D) -> void:
	if body.is_in_group("player"):
		bumped.emit(self)

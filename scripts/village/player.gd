extends CharacterBody3D
## The player in the village. Move with WASD or the arrow keys,
## or click / tap the ground to walk there (the village sends the spot with walk_to()).

const SPEED := 6.0
const INJURED_SPEED := 2.5   # hurt players limp until they see the healer
const TURN_SPEED := 10.0

var target = null            # Vector3 to walk to, or null


func _physics_process(delta: float) -> void:
	var direction := _keyboard_direction()
	if direction != Vector3.ZERO:
		target = null  # the keyboard takes over from click-to-move
	elif target != null:
		var to_target: Vector3 = target - global_position
		to_target.y = 0
		if to_target.length() < 0.2:
			target = null
		else:
			direction = to_target.normalized()

	var speed := INJURED_SPEED if GameState.injured else SPEED
	velocity.x = direction.x * speed
	velocity.z = direction.z * speed
	velocity.y = 0.0 if is_on_floor() else velocity.y - 20.0 * delta
	move_and_slide()

	if direction != Vector3.ZERO:
		var facing := atan2(direction.x, direction.z)
		rotation.y = lerp_angle(rotation.y, facing, TURN_SPEED * delta)


func walk_to(spot: Vector3) -> void:
	target = spot


func stop() -> void:
	target = null
	velocity = Vector3.ZERO


## Physical keys, so WASD works on any keyboard layout.
func _keyboard_direction() -> Vector3:
	var x := 0.0
	var z := 0.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		x -= 1
	if Input.is_physical_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		x += 1
	if Input.is_physical_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		z -= 1
	if Input.is_physical_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		z += 1
	return Vector3(x, 0, z).normalized()

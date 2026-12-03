extends XROrigin3D
## Optional tracked rig. Parent moves the cart; this script never animates the HMD.

signal depart_requested
signal route_step_requested(step: int)
signal speed_adjust_requested(step: int)
signal pump_requested
signal brake_requested(amount: float)
signal swing_requested(from: Vector3, to: Vector3)
signal mine_requested
signal choice_requested(index: int)
signal select_requested(ray_origin: Vector3, ray_direction: Vector3)

@export var comfort_keep_world_heading := true
@export var pointer_distance := 7.0
@export var delivery_distance := 0.8
@export var stick_threshold := 0.65

@onready var head: XRCamera3D = $Head
@onready var left_hand: XRController3D = $LeftHand
@onready var right_hand: XRController3D = $RightHand

var active := false
var _heading := 0.0
var _targets: Array[Node3D] = []
var _delivery_target: Node3D
var _sticks_armed := {"left": true, "right": true}
var _held: Node3D
var _holding_hand: XRController3D
var _held_transform := Transform3D.IDENTITY
var _pump_handle: MeshInstance3D
var _brake_handle: MeshInstance3D
var _control_origin := Vector3.ZERO
var _control_basis := Basis.IDENTITY
var _controls_placed := false
var _vehicle_enabled := false
var _mining_enabled := false
var _control_hand: XRController3D
var _control_is_brake := false
var _control_start := Vector3.ZERO
var _pump_low := 0.0
var _drive_held := { "left": false, "right": false }
var _seat_follow := false
var _seat_base := Vector3.ZERO
var _seat_reference := Vector3.ZERO
var _seat_correction := Vector3.ZERO
var mining_tip: Node3D
var _previous_tip := Vector3.ZERO
var _previous_tip_valid := false
var _swing_cooldown := 0.0
var _pending_inputs: Array[Dictionary] = []

func _ready() -> void:
	process_priority = 20
	for hand in [left_hand, right_hand]:
		hand.button_pressed.connect(_on_button_pressed.bind(hand))
		hand.button_released.connect(_on_button_released.bind(hand))
		_make_pointer(hand)
	set_process(false)
	set_physics_process(false)

func try_initialize() -> bool:
	if active:
		return true
	if DisplayServer.get_name() == "headless" or "--desktop" in OS.get_cmdline_user_args() or "--desktop" in OS.get_cmdline_args():
		return false
	var interface := XRServer.find_interface("OpenXR")
	if interface == null:
		return false
	if not interface.is_initialized() and not interface.initialize():
		return false
	active = true
	_heading = global_rotation.y
	get_viewport().use_xr = true
	head.make_current()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	set_process(true)
	set_physics_process(true)
	return true

func get_view_camera() -> Camera3D:
	return head

func set_trial_targets(targets: Array[Node3D]) -> void:
	_restore_held()
	_targets = targets.duplicate()

func set_delivery_target(target: Node3D) -> void:
	_delivery_target = target

func set_game_interactions(vehicle_enabled: bool, mining_enabled: bool) -> void:
	_vehicle_enabled = vehicle_enabled
	_mining_enabled = mining_enabled
	if not vehicle_enabled and is_instance_valid(_control_hand):
		_release_control()
	if is_instance_valid(_pump_handle):
		_pump_handle.visible = vehicle_enabled
		_brake_handle.visible = vehicle_enabled

func set_seat_follow(enabled: bool) -> void:
	_seat_follow = enabled

func _stabilize_seat(delta: float) -> void:
	if not _seat_follow or not _controls_placed:
		return
	var offset := head.position - _seat_reference
	offset.y = 0.0
	# Keep natural head movement inside the cart. Compensate only room-scale drift.
	var correction := -offset.limit_length(maxf(0.0, offset.length() - 0.28))
	_seat_correction = _seat_correction.move_toward(correction, delta * 0.65)
	position = _seat_base + _seat_correction.rotated(Vector3.UP, rotation.y)

func controls_placed() -> bool:
	return _controls_placed

func mining_pose() -> Transform3D:
	return global_transform * Transform3D(_control_basis, _control_origin)

func _place_controls() -> void:
	var flat_forward := -head.basis.z
	flat_forward.y = 0.0
	if flat_forward.length_squared() < 0.05:
		return
	_control_basis = Basis.looking_at(flat_forward)
	var initial_offset := Vector3(head.position.x, 0.0, head.position.z)
	_seat_base = position - initial_offset.rotated(Vector3.UP, rotation.y)
	position = _seat_base
	_seat_reference = head.position
	_control_origin = head.position
	_pump_handle = _make_handle("PumpHandle", Vector3(0.0, -0.36, -0.39), Vector3(0.38, 0.065, 0.07), Color("e0af63"))
	_brake_handle = _make_handle("BrakeHandle", Vector3(-0.32, -0.35, -0.43), Vector3(0.13, 0.07, 0.10), Color("e3584d"))
	_add_control_label(_pump_handle, "ХОД")
	_add_control_label(_brake_handle, "ТОРМОЗ")
	_controls_placed = true
	set_game_interactions(_vehicle_enabled, _mining_enabled)

func _add_control_label(handle: Node3D, caption: String) -> void:
	var label := Label3D.new()
	label.text = caption
	label.pixel_size = 0.0012
	label.font_size = 26
	label.position = Vector3(0, 0.065, 0.015)
	handle.add_child(label)

func _make_handle(handle_name: String, offset: Vector3, dimensions: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = handle_name
	var box := BoxMesh.new()
	box.size = dimensions
	node.mesh = box
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color * 0.28
	node.material_override = material
	add_child(node)
	node.transform = Transform3D(_control_basis, _control_origin + _control_basis * offset)
	node.set_meta("rest_position", node.position)
	return node

func _release_control() -> void:
	if is_instance_valid(_control_hand) and _control_is_brake:
		brake_requested.emit(0.0)
	_control_hand = null
	if is_instance_valid(_pump_handle):
		_pump_handle.position = _pump_handle.get_meta("rest_position")
		_brake_handle.position = _brake_handle.get_meta("rest_position")

func _try_grab_control(hand: XRController3D) -> bool:
	if not _vehicle_enabled or not _controls_placed or is_instance_valid(_control_hand):
		return false
	var pump_axis := _control_basis.x * 0.19
	var pump_touch := Geometry3D.get_closest_point_to_segment(hand.position, _pump_handle.position - pump_axis, _pump_handle.position + pump_axis)
	var pump_distance := hand.position.distance_to(pump_touch)
	var brake_distance := hand.position.distance_to(_brake_handle.position)
	if minf(pump_distance, brake_distance) > 0.20:
		return false
	_control_hand = hand
	_control_is_brake = brake_distance < pump_distance
	_control_start = hand.position
	_pump_low = 0.0
	return true

func _update_control() -> void:
	if not is_instance_valid(_control_hand):
		return
	if not _control_hand.get_is_active():
		_release_control()
		return
	var motion := _control_basis.inverse() * (_control_hand.position - _control_start)
	_apply_control_motion(motion)

func _apply_control_motion(motion: Vector3) -> void:
	if _control_is_brake:
		var amount := clampf((motion.z - 0.02) / 0.10, 0, 1)
		var rest: Vector3 = _brake_handle.get_meta("rest_position")
		_brake_handle.position = rest + _control_basis.z * amount * 0.12
		brake_requested.emit(amount)
	else:
		var rest: Vector3 = _pump_handle.get_meta("rest_position")
		_pump_handle.position = rest + Vector3.UP * clampf(motion.y, -0.17, 0.10)
		_pump_low = minf(_pump_low, motion.y)
		if _pump_low <= -0.075 and motion.y - _pump_low >= 0.055:
			_pump_low = 0.0
			_control_start = _control_hand.position if is_instance_valid(_control_hand) else _control_start
			pump_requested.emit()

func _update_drive_grab(hand: XRController3D, key: String) -> void:
	var grip := hand.get_float("drive_grip")
	var held: bool = _drive_held[key]
	if grip > 0.55 and not held:
		_drive_held[key] = true
		_try_grab_control(hand)
	elif grip < 0.30 and held:
		_drive_held[key] = false
		if hand == _control_hand:
			_release_control()
	elif held and not is_instance_valid(_control_hand):
		_try_grab_control(hand)

func _update_swing(delta: float) -> void:
	_swing_cooldown = maxf(0.0, _swing_cooldown - delta)
	if not _mining_enabled or not right_hand.get_is_active() or right_hand == _control_hand or not is_instance_valid(mining_tip):
		_previous_tip_valid = false
		return
	var tip := to_local(mining_tip.global_position)
	_sample_mining_tip(tip)

func _sample_mining_tip(tip: Vector3) -> void:
	if _previous_tip_valid and _swing_cooldown == 0.0:
		if _previous_tip.distance_squared_to(tip) <= 0.000001:
			return
		swing_requested.emit(to_global(_previous_tip), to_global(tip))
	_previous_tip = tip
	_previous_tip_valid = true

func play_hit_feedback() -> void:
	_swing_cooldown = 0.32
	if right_hand.get_is_active():
		right_hand.trigger_haptic_pulse("haptic", 0.0, 0.65, 0.12, 0.0)

func _process(delta: float) -> void:
	if comfort_keep_world_heading:
		# Counter only the vehicle yaw, never the tracked local HMD pose.
		rotation.y = _heading - get_parent_node_3d().global_rotation.y
	if not _controls_placed and (left_hand.get_is_active() or right_hand.get_is_active()):
		_place_controls()
	_stabilize_seat(delta)
	_update_control()
	_update_swing(delta)
	for hand in [left_hand, right_hand]:
		hand.visible = hand.get_is_active()
		hand.get_node("TrialPointer").visible = not _targets.is_empty()
		if not hand.get_is_active():
			if hand == _holding_hand:
				_restore_held()
			continue
		var key := "left" if hand == left_hand else "right"
		_update_drive_grab(hand, key)
		var stick: Vector2 = hand.get_vector2("primary")
		_handle_stick(key, stick)
	if is_instance_valid(_held) and is_instance_valid(_holding_hand):
		_held.global_position = _holding_hand.global_position - _holding_hand.global_basis.z * 0.18

func _handle_stick(key: String, stick: Vector2) -> void:
	if stick.length() < 0.25:
		_sticks_armed[key] = true
	elif _sticks_armed[key]:
		# Keep route choice priority for diagonals and require centering per step.
		if absf(stick.x) > stick_threshold:
			_sticks_armed[key] = false
			route_step_requested.emit(1 if stick.x > 0.0 else -1)
		elif absf(stick.y) > stick_threshold:
			_sticks_armed[key] = false
			speed_adjust_requested.emit(1 if stick.y > 0.0 else -1)

func _physics_process(_delta: float) -> void:
	# Controller signals can arrive outside the physics tick. Defer space queries.
	var pending := _pending_inputs.duplicate()
	_pending_inputs.clear()
	for input in pending:
		var hand: XRController3D = input["hand"]
		if not hand.get_is_active():
			continue
		if input["grab"]:
			if not _try_grab_control(hand):
				_grab(hand)
		else:
			_select(hand)

func _on_button_pressed(action: String, hand: XRController3D) -> void:
	if not active:
		return
	match action:
		"ax_button":
			depart_requested.emit()
		"by_button":
			mine_requested.emit()
		"trigger_click", "select_button":
			_pending_inputs.append({"hand": hand, "grab": false})
		"grip_click":
			_pending_inputs.append({"hand": hand, "grab": true})

func _on_button_released(action: String, hand: XRController3D) -> void:
	if action != "grip_click":
		return
	# A fast press/release can both arrive before the next physics tick.
	_pending_inputs = _pending_inputs.filter(func(input: Dictionary): return input["hand"] != hand or not input["grab"])
	if hand == _control_hand:
		_release_control()
		return
	if hand != _holding_hand or not is_instance_valid(_held):
		return
	var index := int(_held.get_meta("guardian_choice", -1))
	var delivered := is_instance_valid(_delivery_target) and _held.global_position.distance_to(_delivery_target.global_position) <= delivery_distance
	_restore_held()
	if delivered and index >= 0:
		choice_requested.emit(index)

func _select(hand: XRController3D) -> void:
	var ray_origin := hand.global_position
	var ray_direction := -hand.global_basis.z.normalized()
	select_requested.emit(ray_origin, ray_direction)
	var target := _pointed_target(hand)
	if is_instance_valid(target):
		choice_requested.emit(int(target.get_meta("guardian_choice")))

func _pointed_target(hand: XRController3D) -> Node3D:
	var query := PhysicsRayQueryParameters3D.create(hand.global_position, hand.global_position - hand.global_basis.z * pointer_distance)
	query.collide_with_areas = true
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var node := hit["collider"] as Node
	while is_instance_valid(node):
		if node is Node3D and node in _targets and node.has_meta("guardian_choice"):
			return node as Node3D
		node = node.get_parent()
	return null

func _grab(hand: XRController3D) -> void:
	if is_instance_valid(_held):
		return
	var target := _pointed_target(hand)
	if target == null:
		for candidate in _targets:
			if is_instance_valid(candidate) and candidate.has_meta("guardian_choice") and candidate.global_position.distance_to(hand.global_position) < 0.3:
				target = candidate
				break
	if target != null:
		_held = target
		_held_transform = target.global_transform
		_holding_hand = hand

func _restore_held() -> void:
	if is_instance_valid(_held):
		_held.global_transform = _held_transform
	_held = null
	_holding_hand = null

func _make_pointer(hand: XRController3D) -> void:
	var beam := MeshInstance3D.new()
	beam.name = "TrialPointer"
	beam.hide()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.003
	mesh.bottom_radius = 0.003
	mesh.height = pointer_distance
	beam.mesh = mesh
	beam.rotation.x = PI / 2.0
	beam.position.z = -pointer_distance / 2.0
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.35, 0.9, 1.0)
	beam.material_override = material
	hand.add_child(beam)

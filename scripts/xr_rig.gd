extends XROrigin3D
## Optional tracked rig. Parent moves the cart; this script never animates the HMD.

signal depart_requested
signal route_step_requested(step: int)
signal speed_adjust_requested(step: int)
signal mine_requested
signal choice_requested(index: int)
signal pickup_requested(at: Vector3)
signal select_requested(ray_origin: Vector3, ray_direction: Vector3)

@export var comfort_keep_world_heading := true
@export var pointer_distance := 7.0
@export var delivery_distance := 0.24
@export var stick_threshold := 0.65

@onready var head: XRCamera3D = $Head
@onready var left_hand: XRController3D = $LeftHand
@onready var right_hand: XRController3D = $RightHand

const SEAT := Vector3(0, 1.54, 0.52)
const SEAT_RANGE := Vector3(0.34, 0.26, 0.26)
var cart_controls: Node3D
var menu: Node3D
var gameplay_paused := false
var physical_interactions := false
var _seat_initialized := false
var _manual_centering := false
var _seated_tracking_origin := Vector3.ZERO
var _seat_correction := Vector3.ZERO
var _grip_poses := {}
var active := false
var _heading := 0.0
var _targets: Array[Node3D] = []
var _delivery_target: Node3D
var _sticks_armed := {"left": true, "right": true}
var _held: Node3D
var _holding_hand: XRController3D
var _held_transform := Transform3D.IDENTITY
var _pending_inputs: Array[Dictionary] = []

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 20
	for hand in [left_hand, right_hand]:
		hand.button_pressed.connect(_on_button_pressed.bind(hand))
		hand.button_released.connect(_on_button_released.bind(hand))
		_make_pointer(hand)
		var grip_pose := XRController3D.new()
		grip_pose.tracker = hand.tracker
		grip_pose.pose = &"default"
		add_child(grip_pose)
		_grip_poses[hand] = grip_pose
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

func set_trial_targets(targets: Array[Node3D] = []) -> void:
	_restore_held()
	_targets = targets.duplicate()

func set_delivery_target(target: Node3D) -> void:
	_delivery_target = target

func set_gameplay_paused(value: bool) -> void:
	gameplay_paused = value
	_pending_inputs.clear()
	_sticks_armed = {"left": false, "right": false}
	if is_instance_valid(cart_controls):
		cart_controls.release()

func _grip_position(hand: XRController3D) -> Vector3:
	var grip_pose: XRController3D = _grip_poses[hand]
	return grip_pose.global_position if grip_pose.get_is_active() else hand.global_position

func get_tool_hand() -> XRController3D:
	return _grip_poses[right_hand]

func can_swing() -> bool:
	return not _manual_centering and get_tool_hand().get_is_active() and (not is_instance_valid(cart_controls) or cart_controls.hand != right_hand) and _holding_hand != right_hand

func center_player() -> void:
	_restore_held()
	if is_instance_valid(cart_controls) and cart_controls.held >= 0:
		cart_controls.release()
	_seated_tracking_origin = head.position
	var centered := SEAT - basis * _seated_tracking_origin
	if _seat_initialized:
		_seat_correction = position - centered
		_manual_centering = true
	else:
		position = centered
		_seat_initialized = true

func _stabilize_seat(delta: float) -> void:
	# Counter-rotate about the seated tracking position, even when the room
	# origin is far away. Keep comfort correction separate from calibration.
	var offset := basis * (head.position - _seated_tracking_origin)
	var bounded := offset.clamp(-SEAT_RANGE, SEAT_RANGE)
	_seat_correction = _seat_correction.lerp(bounded - offset, 1.0 - exp(-delta * 9.0))
	position = SEAT - basis * _seated_tracking_origin + _seat_correction
	if _seat_correction.distance_squared_to(bounded - offset) < 0.0004:
		_manual_centering = false

func _held_position() -> Vector3:
	return _grip_position(_holding_hand) - _holding_hand.global_basis.z * 0.12

func _process(delta: float) -> void:
	if comfort_keep_world_heading:
		# Counter only the vehicle yaw, never the tracked local HMD pose.
		rotation.y = _heading - get_parent_node_3d().global_rotation.y
	if active and XRServer.get_hmd_transform().origin.length_squared() > 0.0001:
		if not _seat_initialized:
			center_player()
		_stabilize_seat(delta)
	for hand in [left_hand, right_hand]:
		hand.visible = hand.get_is_active()
		if not hand.get_is_active():
			if is_instance_valid(cart_controls) and hand == cart_controls.hand:
				cart_controls.release()
			if hand == _holding_hand:
				_restore_held()
			continue
		var key := "left" if hand == left_hand else "right"
		var stick: Vector2 = hand.get_vector2("primary")
		if not gameplay_paused:
			if is_instance_valid(cart_controls) and hand == cart_controls.hand:
				_sticks_armed[key] = false
				cart_controls.move_grip(_grip_position(hand), delta)
			elif not physical_interactions:
				_handle_stick(key, stick)
	if physical_interactions:
		get_tool_hand().visible = get_tool_hand().get_is_active() and _holding_hand != right_hand and (not is_instance_valid(cart_controls) or cart_controls.hand != right_hand)
	if is_instance_valid(menu):
		menu.update_hover(left_hand, right_hand, pointer_distance)
	if not gameplay_paused and is_instance_valid(_held) and is_instance_valid(_holding_hand):
		_held.global_position = _held_position()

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
			if not gameplay_paused:
				_grab(hand)
		else:
			_select(hand)

func _on_button_pressed(action: String, hand: XRController3D) -> void:
	if not active:
		return
	if action in ["trigger_click", "select_button"]:
		if is_instance_valid(menu) and menu.click(hand.global_position, -hand.global_basis.z, pointer_distance):
			return
		if not gameplay_paused and not physical_interactions:
			_pending_inputs.append({"hand": hand, "grab": false})
		return
	if gameplay_paused:
		return
	if physical_interactions and action != "grip_click":
		return
	match action:
		"ax_button":
			depart_requested.emit()
		"route_straight":
			route_step_requested.emit(0)
		"by_button":
			mine_requested.emit()
		"grip_click":
			_pending_inputs.append({"hand": hand, "grab": true})

func _on_button_released(action: String, hand: XRController3D) -> void:
	if action != "grip_click":
		return
	# A fast press/release can both arrive before the next physics tick.
	_pending_inputs = _pending_inputs.filter(func(input: Dictionary): return input["hand"] != hand or not input["grab"])
	if is_instance_valid(cart_controls) and hand == cart_controls.hand:
		cart_controls.release()
	if hand != _holding_hand or not is_instance_valid(_held):
		return
	var index := int(_held.get_meta("guardian_choice", -1))
	var delivered := not gameplay_paused and is_instance_valid(_delivery_target) and (_held_position() + Vector3.UP * 0.13).distance_to(_delivery_target.global_position) <= delivery_distance
	_restore_held()
	if delivered and index >= 0:
		choice_requested.emit(index)

func _select(hand: XRController3D) -> void:
	if gameplay_paused or is_instance_valid(_held):
		return
	var ray_origin := hand.global_position
	var ray_direction := -hand.global_basis.z.normalized()
	select_requested.emit(ray_origin, ray_direction)
	var target := _pointed_target(hand)
	if is_instance_valid(target):
		choice_requested.emit(int(target.get_meta("guardian_choice")))

func _pointed_target(hand: XRController3D) -> Node3D:
	var query := PhysicsRayQueryParameters3D.create(hand.global_position, hand.global_position - hand.global_basis.z * pointer_distance)
	# The guardian's player guard encloses the seated player and blocks its own AI only.
	query.collision_mask &= ~32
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
	if _targets.is_empty() and is_instance_valid(cart_controls) and cart_controls.try_grab(hand, _grip_position(hand)):
		return
	var target: Node3D
	if not physical_interactions:
		target = _pointed_target(hand)
	if target == null:
		var nearest := 0.20 if physical_interactions else 0.28
		for candidate in _targets:
			if not is_instance_valid(candidate) or not candidate.has_meta("guardian_choice"):
				continue
			var distance := candidate.to_global(Vector3.UP * (0.10 if physical_interactions else 0.17)).distance_to(_grip_position(hand))
			if distance < nearest:
				target = candidate
				nearest = distance
	if target != null:
		_held = target
		_held_transform = target.transform
		_holding_hand = hand
		_held.global_position = _held_position()
	elif _targets.is_empty():
		pickup_requested.emit(_grip_position(hand))

func _restore_held() -> void:
	if is_instance_valid(_held):
		_held.transform = _held_transform
	_held = null
	_holding_hand = null

func _make_pointer(hand: XRController3D) -> void:
	var beam := MeshInstance3D.new()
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

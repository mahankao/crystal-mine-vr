extends XROrigin3D
## Optional tracked rig. Parent moves the cart; this script never animates the HMD.

signal depart_requested
signal route_step_requested(step: int)
signal speed_adjust_requested(step: int)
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

func _process(_delta: float) -> void:
	if comfort_keep_world_heading:
		# Counter only the vehicle yaw, never the tracked local HMD pose.
		rotation.y = _heading - get_parent_node_3d().global_rotation.y
	for hand in [left_hand, right_hand]:
		hand.visible = hand.get_is_active()
		if not hand.get_is_active():
			if hand == _holding_hand:
				_restore_held()
			continue
		var key := "left" if hand == left_hand else "right"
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
			_grab(hand)
		else:
			_select(hand)

func _on_button_pressed(action: String, hand: XRController3D) -> void:
	if not active:
		return
	match action:
		"ax_button":
			depart_requested.emit()
		"route_straight":
			route_step_requested.emit(0)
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

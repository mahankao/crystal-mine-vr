extends SceneTree
## Run: godot --headless --xr-mode off --path . --script tests/test_xr_rig.gd

var failures := 0
var choices: Array[int] = []

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var map := load("res://openxr_action_map.tres") as OpenXRActionMap
	check(map != null, "Action map loads")
	var profile := map.find_interaction_profile("/interaction_profiles/oculus/touch_controller")
	check(profile != null, "Touch controller bindings exist")
	var bound_actions := {}
	for binding in profile.bindings:
		bound_actions[binding.binding_path] = binding.action.resource_name
	for hand in ["left", "right"]:
		var prefix := "/user/hand/%s/input/" % hand
		var face_buttons := ["x", "y"] if hand == "left" else ["a", "b"]
		var expected := {
			"thumbstick": "primary",
			"grip/pose": "default_pose",
			"aim/pose": "aim_pose",
			"thumbstick/click": "route_straight",
			"trigger/value": "trigger_click",
			"squeeze/value": "grip_click",
			face_buttons[0] + "/click": "ax_button",
			face_buttons[1] + "/click": "by_button",
		}
		for path in expected:
			check(bound_actions.get(prefix + path) == expected[path], "Touch binding: " + prefix + path)
	check(bound_actions.get("/user/hand/right/output/haptic") == "haptic", "Touch haptic output is bound")
	var world := Node3D.new()
	root.add_child(world)
	var rig = load("res://scenes/XRRig.tscn").instantiate()
	world.add_child(rig)
	check(not rig.try_initialize(), "Headless stays in desktop mode")
	check(not root.use_xr, "Headless viewport is not XR")
	check(rig.get_view_camera() is XRCamera3D, "Tracked view camera is exposed")
	check(rig.has_signal("speed_adjust_requested"), "Speed adjustment signal is available")
	check(rig.has_method("_handle_stick"), "Controller stick handling is available")
	if rig.has_signal("speed_adjust_requested") and rig.has_method("_handle_stick"):
		_test_stick_controls(rig)
	rig.head.rotation = Vector3(0.24, -0.5, 0.1)
	var local_head: Transform3D = rig.head.transform
	var world_heading: Basis = rig.head.global_basis
	world.rotation.y = PI * 0.5
	rig._process(0.016)
	check(rig.head.transform.is_equal_approx(local_head) and rig.head.global_basis.is_equal_approx(world_heading), "Vehicle yaw compensation leaves tracked head pose and heading independent")
	world.rotation.y = 0.0
	rig._process(0.016)
	rig.head.transform = Transform3D.IDENTITY
	rig.head.position = Vector3(1.0, 0.9, -0.5)
	var tracked_transform: Transform3D = rig.head.transform
	rig.center_player()
	check(world.to_local(rig.head.global_position).is_equal_approx(rig.SEAT), "Centering places the head at the seat")
	rig.center_player()
	check(rig.head.transform == tracked_transform and world.to_local(rig.head.global_position).is_equal_approx(rig.SEAT), "Repeated centering preserves the tracked pose")
	world.rotate_y(1.5)
	world.position += Vector3(3.0, 0.6, 2.0)
	rig._process(0.016)
	rig._stabilize_seat(1.0)
	var seated: Vector3 = world.to_local(rig.head.global_position)
	check(seated.is_equal_approx(rig.SEAT), "Yaw and elevation keep a calibrated player centered")
	rig.head.position += Vector3(1.0, 0, 0)
	rig._stabilize_seat(2.0)
	var seat_offset := (world.to_local(rig.head.global_position) - Vector3(rig.SEAT)).abs()
	check(seat_offset.is_equal_approx(seat_offset.min(rig.SEAT_RANGE + Vector3.ONE * 0.001)), "Room-scale drift is corrected inside the cart")
	var before_center: Vector3 = rig.head.global_position
	rig.center_player()
	check(rig.head.global_position.is_equal_approx(before_center), "Manual centering starts without a jump")
	rig._stabilize_seat(2.0)
	check(world.to_local(rig.head.global_position).is_equal_approx(rig.SEAT), "Manual centering settles at the seat")
	world.rotation.y = 0.0
	rig.position = Vector3.ZERO
	rig.rotation.y = 0.0
	rig.head.transform = Transform3D.IDENTITY
	var menu = load("res://scripts/cart_menu.gd").new()
	root.add_child(menu)
	var presses: Array[int] = []
	menu.pause_requested.connect(func(): presses.append(0))
	menu.center_requested.connect(func(): presses.append(1))
	check(menu.position.y < -0.39, "Menu controls appear below the gameplay HUD")
	for i in range(2):
		var aim: Vector3 = menu.buttons[i].global_position
		check(menu.click(Vector3.ZERO, aim.normalized(), 2.0), "Controller ray hits lower button")
	check(presses == [0, 1], "Both lower controls retain their original actions")
	menu.queue_free()
	var target := Node3D.new()
	target.set_meta("guardian_choice", 3)
	world.add_child(target)
	target.position = Vector3(0, 0, -2)
	var body := StaticBody3D.new()
	target.add_child(body)
	var collision := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = 0.25
	collision.shape = shape
	body.add_child(collision)
	var targets: Array[Node3D] = [target]
	rig.set_trial_targets(targets)
	var player_guard := StaticBody3D.new()
	player_guard.collision_layer = 32
	world.add_child(player_guard)
	player_guard.position.z = -1.0
	player_guard.add_child(collision.duplicate())
	rig.choice_requested.connect(func(index: int): choices.append(index))
	await physics_frame
	await physics_frame
	check(rig._pointed_target(rig.right_hand) == target, "Controller ray resolves child collision to registered crystal")
	rig._select(rig.right_hand)
	check(choices == [3], "Trigger selects physical crystal metadata")
	rig._grab(rig.right_hand)
	check(rig._held == target, "Squeeze grabs pointed crystal")
	var delivery := Node3D.new()
	world.add_child(delivery)
	delivery.global_position = rig._held_position() + Vector3.UP * 0.13
	rig.set_delivery_target(delivery)
	rig._on_button_released("grip_click", rig.right_hand)
	check(choices == [3, 3], "Release by offering target confirms crystal")
	check(rig._held == null and target.position == Vector3(0, 0, -2), "Release restores reusable crystal")
	rig._grab(rig.right_hand)
	delivery.position = Vector3(10, 0, 0)
	rig._on_button_released("grip_click", rig.right_hand)
	check(choices.size() == 2, "Release away from golem does not submit")
	var empty: Array[Node3D] = []
	rig.set_trial_targets(empty)
	check(rig._pointed_target(rig.right_hand) == null, "Unregistered collisions cannot select choices")
	world.queue_free()
	await process_frame
	print("XR_RIG_TESTS: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
	quit(0 if failures == 0 else 1)

func _test_stick_controls(rig) -> void:
	var speed_steps: Array[int] = []
	var route_steps: Array[int] = []
	var buttons: Array[String] = []
	rig.speed_adjust_requested.connect(func(step: int): speed_steps.append(step))
	rig.route_step_requested.connect(func(step: int): route_steps.append(step))
	rig.depart_requested.connect(func(): buttons.append("depart"))
	rig.mine_requested.connect(func(): buttons.append("mine"))
	rig._handle_stick("left", Vector2(0.1, 0.1))
	rig._handle_stick("left", Vector2(0, 0.5))
	check(speed_steps.is_empty(), "Stick drift and partial tilt do not change speed")
	rig._handle_stick("left", Vector2(0, 0.9))
	for tick in range(10):
		rig._handle_stick("left", Vector2(0, 0.9))
	check(speed_steps == [1], "Forward stick requests one acceleration step while held")
	rig._handle_stick("left", Vector2(0, -0.9))
	check(speed_steps == [1], "Direction reversal needs centering before another speed step")
	rig._handle_stick("left", Vector2.ZERO)
	rig._handle_stick("left", Vector2(0, -0.9))
	for tick in range(10):
		rig._handle_stick("left", Vector2(0, -0.9))
	check(speed_steps == [1, -1], "Backward stick requests one braking step while held")
	rig._handle_stick("right", Vector2(0, -0.9))
	check(speed_steps == [1, -1, -1], "Each controller has independent centering state")
	rig._handle_stick("left", Vector2.ZERO)
	rig._handle_stick("left", Vector2(0.9, 0.9))
	rig._handle_stick("left", Vector2(0.9, 0.9))
	rig._handle_stick("right", Vector2.ZERO)
	rig._handle_stick("right", Vector2(-0.9, 0))
	check(route_steps == [1, -1], "Horizontal route selection remains debounced with priority on diagonals")
	check(speed_steps == [1, -1, -1] and buttons.is_empty(), "Route tilt does not change speed; speed tilt does not also depart")
	rig.active = true
	rig._on_button_pressed("ax_button", rig.left_hand)
	rig._on_button_pressed("by_button", rig.right_hand)
	rig._on_button_pressed("route_straight", rig.right_hand)
	check(route_steps == [1, -1, 0], "Touch thumbstick click explicitly selects straight")
	rig.active = false
	check(buttons == ["depart", "mine"], "A/X still departs or resumes and B/Y still mines")

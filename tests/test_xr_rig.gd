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
	check(map.find_interaction_profile("/interaction_profiles/oculus/touch_controller") != null, "Touch controller bindings exist")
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
	rig._place_controls()
	rig.set_game_interactions(true, true)
	var pumps: Array[int] = []
	var brake: Array[float] = []
	var swings: Array[Vector3] = []
	rig.pump_requested.connect(func(): pumps.append(1))
	rig.brake_requested.connect(func(amount: float): brake.append(amount))
	rig.swing_requested.connect(func(_from: Vector3, to: Vector3): swings.append(to))
	rig.right_hand.position = rig._pump_handle.position + Vector3.RIGHT * 0.19
	check(rig._try_grab_control(rig.right_hand), "Pump can be grabbed by either end")
	rig._apply_control_motion(Vector3(0, -0.085, 0))
	check(pumps.is_empty(), "Half a stroke does not depart")
	rig._apply_control_motion(Vector3(0, -0.025, 0))
	check(pumps.size() == 1, "Short down-up stroke drives the cart without a button")
	rig._release_control()
	rig.left_hand.position = rig._brake_handle.position
	check(rig._try_grab_control(rig.left_hand), "Brake has a separate grab target")
	rig._apply_control_motion(Vector3(0, 0, 0.12))
	check(not brake.is_empty() and is_equal_approx(brake.back(), 1.0), "Pulling the red handle applies full brake")
	rig._release_control()
	rig._sample_mining_tip(Vector3(0, 0.30, 0))
	for step in range(1, 21):
		rig._sample_mining_tip(Vector3(0, 0.30 - step * 0.0003, 0))
	check(not swings.is_empty(), "Slow motion is accumulated and tested for crystal contact")
	rig.head.position = Vector3(0.6, 0.3, 0)
	rig.set_seat_follow(true)
	rig._stabilize_seat(1.0)
	check(absf(rig.position.x + rig.head.position.x) <= 0.29 and is_equal_approx(rig.head.position.y, 0.3), "Recentering limits lateral drift without moving the tracked head pose")
	rig.position = Vector3.ZERO
	rig.right_hand.position = Vector3.ZERO
	rig.left_hand.position = Vector3.ZERO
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
	delivery.position = target.position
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
	rig.active = false
	check(buttons == ["depart", "mine"], "A/X still departs or resumes and B/Y still mines")

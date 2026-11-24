extends SceneTree
## Run: godot --headless --path . --script tests/test_xr_rig.gd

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

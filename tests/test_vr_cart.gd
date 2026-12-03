extends SceneTree

var failures := 0

func check(condition: bool, message: String) -> void:
  if not condition:
    failures += 1
    push_error(message)

func _initialize() -> void:
  call_deferred("_run")

func _run() -> void:
  var game = load("res://main.tscn").instantiate()
  root.add_child(game)
  current_scene = game
  await physics_frame
  var rig = game.xr_rig
  var controls = game.cart_controls
  for strike in range(3):
    game._mine()
    game.pick_tween.custom_step(0.5)
  check(game.crystals == 1, "Entrance crystal is mined")
  check(controls.grips.size() == 2, "Cart has exactly two functional levers")
  var drive: Vector3 = controls.grips[0].global_position
  var brake: Vector3 = controls.grips[1].global_position
  check(drive.distance_to(game.cart.to_global(rig.SEAT)) < 0.7 and brake.distance_to(game.cart.to_global(rig.SEAT)) < 0.7, "Both grips are next to the seat")
  check(controls.try_grab(rig.right_hand, drive + Vector3.RIGHT * 0.15), "Grip volume extends past the metal handle")
  controls.move_grip(drive + Vector3.RIGHT * 0.15 - Vector3.UP * 0.16, 0.05)
  check(not game.moving, "A half stroke does not depart")
  controls.move_grip(drive + Vector3.RIGHT * 0.15, 0.05)
  check(game.moving and game.speed == 0.0, "Drive stroke requests movement without a speed jump")
  game._process(0.15)
  check(game.speed > 0.0 and game.speed < game.SPEED, "Cart accelerates smoothly")
  brake = controls.grips[1].global_position
  check(controls.try_grab(rig.left_hand, brake), "Brake overrides a drive lever still held by the other hand")
  if controls.hand == rig.left_hand:
    rig._on_button_released("grip_click", rig.right_hand)
    check(controls.hand == rig.left_hand, "Releasing the drive grip does not disengage the brake")
    controls.move_grip(brake + game.cart.global_basis.z * 0.19, 0.05)
    check(game.requested_speed == 0.0 and game.speed > 0.0, "Brake changes target speed smoothly")
  controls.release()
  game._depart()
  var menu = preload("res://scripts/cart_menu.gd").new()
  rig.head.add_child(menu)
  menu.pause_requested.connect(game._toggle_pause)
  menu.pause_requested.connect(func(): menu.set_paused(paused))
  menu.center_requested.connect(rig.center_player)
  var ray_origin: Vector3 = rig.head.global_position
  var direction: Vector3 = ray_origin.direction_to(menu.buttons[0].global_position)
  check(menu.click(ray_origin, direction, 7.0) and paused, "Controller opens menu during travel")
  var saved := Vector3(game.travel_distance, game.elapsed, game.speed)
  var guardian_time: float = game.guardian.state_elapsed
  for i in range(3):
    await process_frame
  check(saved == Vector3(game.travel_distance, game.elapsed, game.speed) and guardian_time == game.guardian.state_elapsed, "Pause freezes travel, speed and guardian time")
  direction = ray_origin.direction_to(menu.buttons[3].global_position)
  check(menu.click(ray_origin, direction, 7.0) and paused, "Centering is available inside pause")
  check(saved == Vector3(game.travel_distance, game.elapsed, game.speed), "Centering preserves game state")
  ray_origin = rig.head.global_position
  direction = ray_origin.direction_to(menu.buttons[2].global_position)
  check(menu.click(ray_origin, direction, 7.0) and not paused, "Controller closes pause menu")
  for i in range(3):
    await process_frame
  check(game.travel_distance > saved.x, "Movement resumes along the same route")
  game.set_process(false)
  game.xr_active = true
  game.xr_menu = menu
  game.xr_hud = Label3D.new()
  rig.head.add_child(game.xr_hud)
  game.guardian.early_requested = true
  game.guardian.begin_trial()
  var guardian = game.guardian
  var answer: int = guardian.memory.options().find(guardian.memory.history[0])
  var crystal: Node3D = guardian.choices[answer]
  rig.right_hand.global_position = crystal.to_global(Vector3.UP * 0.15)
  await physics_frame
  rig._grab(rig.right_hand)
  check(rig._held == crystal, "Near grip picks the correct trial crystal")
  if rig._held == crystal:
    rig.right_hand.global_position = guardian.delivery_zone.global_position + rig.right_hand.global_basis.z * 0.12 - Vector3.UP * 0.13
    game._toggle_pause()
    var trial_time: float = guardian.memory.time_remaining
    game._process(0.5)
    check(rig._held == crystal and guardian.memory.time_remaining == trial_time, "Pause preserves held crystal and trial timer")
    game._toggle_pause()
    rig._on_button_released("grip_click", rig.right_hand)
    rig._on_button_released("grip_click", rig.right_hand)
    check(guardian.state == "reward" and guardian.trial_label.text == "Кристалл принят", "Single release advances the trial and shows confirmation")
    guardian.advance(1.1)
    check(guardian.state == "retreating" and guardian.early_completed and game.crystals == 0, "One physical delivery is recorded and the golem retreats")
  guardian._fade_to(1.0)
  game._toggle_pause()
  var fade_material: StandardMaterial3D = guardian.vr_fade.material_override
  var panel_material: StandardMaterial3D = menu.panel.get_child(0).material_override
  var button_material: StandardMaterial3D = menu.buttons[2].get_child(0).material_override
  check(panel_material.render_priority > fade_material.render_priority and button_material.render_priority > panel_material.render_priority, "Pause menu renders above the opaque world fade")
  check(game.get_node("DesktopHUD").layer > guardian.fade.get_parent().layer, "Desktop pause menu renders above the world fade")
  game._toggle_pause()
  check(is_equal_approx(fade_material.albedo_color.a, 1.0), "Pause preserves fade opacity")
  game.crystals = game.crystal_goal
  guardian.final_resolved = true
  guardian._set_state("grace")
  game.current_node = game.layout.exit
  game._arrive()
  check(game.finished and guardian.state == "escaped", "Victory reaches the terminal state")
  game._xr_depart()
  for i in range(3):
    await process_frame
  check(is_instance_valid(current_scene) and not current_scene.finished and current_scene.crystals == 0, "A/X starts a new game after victory")
  if is_instance_valid(current_scene):
    current_scene.queue_free()
  await process_frame
  print("VR_CART_TESTS: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
  quit(0 if failures == 0 else 1)

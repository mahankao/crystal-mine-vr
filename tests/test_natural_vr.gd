extends SceneTree

var failures := 0

func check(condition: bool, message: String) -> void:
  if not condition:
    failures += 1
    push_error(message)

func _initialize() -> void:
  call_deferred("_run")

func test_tracked_mining(game: Node3D) -> void:
  var rig: XROrigin3D = game.xr_rig
  var tracker := XRControllerTracker.new()
  tracker.name = &"right_hand"
  XRServer.add_tracker(tracker)
  var grip: XRController3D = rig.get_tool_hand()
  game.pickaxe.reparent(grip, false)
  var crystal: Node3D = game.ore_nodes[game.layout.entrance].get_child(0)
  var center := crystal.to_global(Vector3.UP * 0.75)
  var head: Marker3D = game.pick_tips[3]
  var head_offset := grip.to_local(head.global_position)
  for height in [0.35, 0.02, 0.01, 0.0]:
    var hand_position := rig.to_local(center + Vector3.UP * float(height)) - head_offset
    tracker.set_pose(&"default", Transform3D(Basis.IDENTITY, hand_position), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
    await process_frame
    game._physics_process(0.016)
  check(game.ore_damage.get(game.layout.entrance, 0) == 1, "Tracked blade counts a sweep once across several contact frames")
  rig.active = true
  rig.right_hand.global_position = center + Vector3.BACK * 0.4
  rig.right_hand.look_at(center)
  game.last_strike_usec = 0
  rig._on_button_pressed("by_button", rig.right_hand)
  check(game.ore_damage.get(game.layout.entrance, 0) == 2, "Aimed fallback uses the same strike count")
  game.last_strike_usec = 0
  rig.right_hand.rotate_y(PI * 0.5)
  rig._on_button_pressed("by_button", rig.right_hand)
  check(game.crystals == 0, "Aimed fallback misses when pointed away")
  rig.right_hand.look_at(center)
  rig._on_button_pressed("by_button", rig.right_hand)
  check(game.crystals == 1 and not crystal.visible and game.guardian.memory.history.size() == 1, "The third hit awards the crystal through the XR fallback signal")
  rig.active = false
  XRServer.remove_tracker(tracker)
  game.last_strike_usec = 0

func _run() -> void:
  var game = load("res://main.tscn").instantiate()
  root.add_child(game)
  game.set_process(false)
  game.xr_active = true
  game.xr_rig.physical_interactions = true
  game.xr_hud = Label3D.new()
  game.xr_rig.head.add_child(game.xr_hud)
  var menu = preload("res://scripts/cart_menu.gd").new()
  game.xr_rig.head.add_child(menu)
  game.xr_menu = menu
  menu.pause_requested.connect(game._toggle_pause)
  game._begin_intro()
  check(game.intro_open and paused and menu.title.text == "Кристальная шахта", "Start shows a paused VR rules screen")
  var origin: Vector3 = game.xr_rig.head.global_position
  check(menu.click(origin, origin.direction_to(menu.buttons[2].global_position), 7.0), "Confirmation button responds to the VR ray")
  check(not paused and not game.intro_open and not menu.panel.visible, "Confirmation starts the tutorial")
  game._depart()
  check(not game.moving, "Drive stays locked until the tutorial crystal is mined")
  game._place_reachable_ore()
  game.set_physics_process(false)
  await test_tracked_mining(game)
  for id in game.layout.ore:
    if id == game.layout.entrance:
      continue
    game.current_node = id
    game._arrive()
    var deposit: Node3D = game.ore_nodes[id]
    var crystal: Node3D = deposit.get_child(0)
    var center := crystal.to_global(Vector3.UP * 0.55)
    var before := int(game.crystals)
    check(not game._strike_ore(center, center + Vector3.UP * 0.04, 0.01), "Motion already inside the ore does not hit")
    check(not game._strike_ore(center + Vector3.RIGHT, center + Vector3.RIGHT * 0.5, 0.01), "A quick swing beside the crystal misses")
    check(not game._strike_ore(center + Vector3.UP * 0.15, center + Vector3.UP * 0.14, 0.2), "Slow contact does not hit")
    var above := center + Vector3.UP * 0.37
    var below := center - Vector3.UP * 0.23
    check(game._strike_ore(above, below, 0.017), "Swept head catches a fast hit at deposit %d" % id)
    check(not game._strike_ore(above, below, 0.017), "Impact debounce prevents duplicate hits")
    var fixed_transform := crystal.global_transform
    check(crystal.visible and "1 / 3" in game.status.text, "First hit marks the intact crystal")
    game.last_strike_usec = 0
    check(game._strike_ore(above, below, 0.017), "Second strike lands on the same crystal")
    check(crystal.visible and crystal.global_transform == fixed_transform and game.crystals == before, "Crystal stays intact and fixed after two strikes")
    game.last_strike_usec = 0
    check(game._strike_ore(above, below, 0.02), "Third strike breaks crystal")
    check(not crystal.visible and game.crystals == before + 1 and game.remaining[id] == 0, "Third strike immediately records one crystal")
    check(deposit.get_child_count() == 1 and game.guardian.memory.history[-1].id == id, "No loose shard and one history entry")
    check(not game._strike_ore(above, below, 0.02), "Depleted ore cannot count again")
    game.last_strike_usec = 0
  game.current_node = game.layout.entrance
  game._arrive()
  game._depart()
  var destination: int = game.target_node
  var start: int = game.current_node
  game.travel_distance = game.travel_length - 6.0
  for direction in [-1, 1]:
    if not game.junction_routes.has(direction):
      check(false, "Entrance junction exposes both branches")
      continue
    var candidate: int = game.junction_routes[direction]
    var route: PackedVector3Array = game._route_between(destination, candidate)
    var look := (route[5] - route[0]).normalized()
    game._clear_gaze()
    game._update_gaze(look, game.turn_dwell * 0.5)
    game._update_gaze(Vector3.UP, 0.5)
    game._update_gaze(look, game.turn_dwell)
    check(game.queued_route == candidate, "Held gaze chooses branch %d" % direction)
  while game.travel_distances[game.travel_segment + 1] < game.travel_distance:
    game.travel_segment += 1
  var segment: int = game.travel_segment
  var from_distance: float = game.travel_distances[segment]
  var to_distance: float = game.travel_distances[segment + 1]
  var edge_start: Vector3 = game.travel_points[segment]
  var edge_end: Vector3 = game.travel_points[segment + 1]
  game.cart.position = edge_start.lerp(edge_end, inverse_lerp(from_distance, to_distance, game.travel_distance))
  var forward := (edge_end - edge_start).normalized()
  game.speed = 1.0
  game.xr_rig.head.look_at(game.xr_rig.head.global_position - forward)
  game._update_gaze(-forward, 0.1)
  check(not game.reverse_pending, "Brief rear glance does not reverse")
  game._update_gaze(-forward, game.reverse_dwell)
  check(game.reverse_pending and game.requested_speed == 0.0, "Held rear gaze requests a stop before reversing")
  var prior_position: Vector3 = game.cart.global_position
  var view_before: Basis = game.xr_rig.head.global_basis
  for i in range(25):
    game._process(0.05)
    game.xr_rig._process(0.05)
    check(game.cart.global_position.distance_to(prior_position) < 0.15, "Braking and reversing do not jump along the rail")
    prior_position = game.cart.global_position
    if not game.reverse_pending:
      break
  check(game.target_node == start and game.current_node == destination, "Reverse stays on the same rail in the opposite direction")
  check(game.xr_rig.head.global_basis.is_equal_approx(view_before), "Reversing preserves world view direction")
  game.guardian.begin_trial()
  var guardian = game.guardian
  var expected: Dictionary = guardian.memory.history[guardian.memory.question_indices[0]]
  var index: int = guardian.memory.options().find(expected)
  var answer: Node3D = guardian.choices[index]
  var rig = game.xr_rig
  rig.right_hand.global_position = answer.to_global(Vector3.UP * 0.10)
  rig.active = true
  var fallback_events := []
  rig.mine_requested.connect(func(): fallback_events.append(true))
  rig._on_button_pressed("by_button", rig.right_hand)
  check(fallback_events.size() == 1, "B/Y still requests a mining strike in natural VR mode")
  rig._on_button_pressed("trigger_click", rig.right_hand)
  check(rig._pending_inputs.is_empty(), "Trigger does not submit a trial answer in natural mode")
  rig.active = false
  rig._grab(rig.right_hand)
  check(rig._held == answer, "Physical grip selects the remembered crystal")
  if rig._held == answer:
    rig.right_hand.global_position = guardian.delivery_zone.global_position + rig.right_hand.global_basis.z * 0.12 - Vector3.UP * 0.13
    rig._on_button_released("grip_click", rig.right_hand)
    rig._on_button_released("grip_click", rig.right_hand)
    check(guardian.memory.current_round == 1 and guardian.transferring, "Offering is accepted only once")
  game.queue_free()
  await process_frame
  print("NATURAL_VR_TESTS: ", "PASS" if failures == 0 else "FAIL", " (", failures, " failures)")
  quit(0 if failures == 0 else 1)

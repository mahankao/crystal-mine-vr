extends SceneTree

var failures := 0

func check(ok: bool, message: String) -> void:
  if not ok:
    failures += 1
    push_error(message)

func _initialize() -> void:
  call_deferred("run")

func run() -> void:
  var game: Node3D = load("res://main.tscn").instantiate()
  root.add_child(game)
  game.set_process(false)
  game.guardian.set_physics_process(false)
  var speed_key := InputEventKey.new()
  speed_key.pressed = true
  speed_key.keycode = KEY_W
  game._unhandled_key_input(speed_key)
  check(game.moving, "Input Map W starts the existing route")
  speed_key.keycode = KEY_B
  game._unhandled_key_input(speed_key)
  check(game.requested_speed == 0.0, "Input Map B requests full smooth brake")
  speed_key.keycode = KEY_UP
  game._unhandled_key_input(speed_key)
  check(is_equal_approx(game.requested_speed, 0.7), "Up arrow raises speed from a stop")
  speed_key.keycode = KEY_DOWN
  game._unhandled_key_input(speed_key)
  check(game.requested_speed == 0.0, "Down arrow lowers speed")
  game.xr_rig.speed_adjust_requested.emit(1)
  check(is_equal_approx(game.requested_speed, 0.7), "Touch signal reaches the same cart throttle")
  game._depart()
  for i in range(30):
    game._process(0.1)
  game._adjust_speed(-4)
  for i in range(30):
    game._process(0.1)
  var stopped_at: float = game.travel_distance
  var trip_target: int = game.target_node
  check(game.moving and game.speed == 0.0 and stopped_at > 0 and stopped_at < game.travel_length, "Brake stops between stations without losing trip")
  game._process(1.0)
  check(is_equal_approx(game.travel_distance, stopped_at), "Paused cart stays still")
  game._adjust_speed(1)
  for i in range(10):
    game._process(0.1)
  check(game.travel_distance > stopped_at and game.target_node == trip_target, "Throttle resumes same route")
  stopped_at = game.travel_distance
  game._depart()
  check(game.travel_distance == stopped_at and game.target_node == trip_target, "A/X style resume does not restart trip")
  _reach_node(game, trip_target)
  check(game.current_node == trip_target and game.moving and game.speed > 0, "Resumed cart rolls through the first junction")
  _place_cart(game, game.layout.entrance)
  var obstruction := StaticBody3D.new()
  obstruction.collision_layer = 16
  obstruction.collision_mask = 0
  game.add_child(obstruction)
  obstruction.position = game.cart.position + Vector3(0, 1.25, -6)
  var obstruction_shape := CollisionShape3D.new()
  var box := BoxShape3D.new()
  box.size = Vector3(3, 3, 0.4)
  obstruction_shape.shape = box
  obstruction.add_child(obstruction_shape)
  game.support_bodies.append(obstruction)
  game._depart()
  for i in range(100):
    game._process(0.1)
  check(game.moving and game.speed == 0.0 and game.travel_distance < 5.0, "Programmatic cart stops before a real support box")
  var camera_pose: Transform3D = game.camera.transform
  game.camera.global_position = obstruction.global_position
  var tracked_pose: Vector3 = game.camera.global_position
  game._process(0.2)
  check(game.safety_opacity > 0 and game.camera.global_position.is_equal_approx(tracked_pose), "Head crossing a beam fades safely without moving camera")
  game.camera.transform = camera_pose
  obstruction.free()
  game._depart()
  _reach_node(game, trip_target)
  check(game.current_node == trip_target, "Removing obstruction permits continuation of the same trip")
  _test_switches(game)
  _place_cart(game, game.layout.entrance)
  for id in game.layout.ore:
    var mesh: MeshInstance3D = game.ore_nodes[id].get_child(0).get_child(0)
    var material: StandardMaterial3D = mesh.material_override
    var expected_color: Color = game.layout.ore[id][2]
    check(material.albedo_color.is_equal_approx(expected_color) and material.emission.is_equal_approx(expected_color), "Crystal material and emission use canonical layout color")
    var ore_light: OmniLight3D = game.get_node("OreLight_%d" % id)
    check(ore_light.light_color.is_equal_approx(expected_color), "Deposit lighting uses canonical layout color")
    for vertex_color in mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]:
      check(is_equal_approx(vertex_color.r, vertex_color.g) and is_equal_approx(vertex_color.g, vertex_color.b), "Facets must not multiply palette hue twice")
  if not game.get("layout") is Dictionary:
    check(false, "Game must use new modular layout and separate exit")
    game.queue_free()
    quit(1)
    return
  game.current_node = game.layout.exit
  game.crystals = 0
  game._arrive()
  check(not game.finished, "Reaching exit with insufficient crystals must not win")
  check(not game._options().is_empty(), "Player can leave exit to collect missing crystals")
  game.current_node = game.layout.entrance
  game.crystals = game.crystal_goal
  game._arrive()
  check(not game.finished, "Returning to entrance must not win")
  check(game.remaining.has(game.layout.entrance), "Tutorial is mineable at spawn")
  if not game.remaining.has(game.layout.entrance):
    game.queue_free()
    await process_frame
    quit(1)
    return
  game.crystals = 0
  game._arrive()
  check("E" in game.status.text and "Пробел" in game.status.text, "First interaction is explained at spawn")
  var tutorial: Node3D = game.ore_nodes[game.layout.entrance]
  check(tutorial.get_child_count() == 1, "One tutorial crystal is visible")
  var crystal: Node3D = tutorial.get_child(0)
  var original_transform := crystal.global_transform
  for strike in range(3):
    game._mine()
    game.pick_tween.custom_step(0.5)
    if strike < 2:
      check(game.crystals == 0 and crystal.visible and crystal.global_transform == original_transform, "Two desktop strikes leave ore in place")
      check(game.guardian.memory.history.is_empty(), "Partial mining is absent from memory")
  check(game.crystals == 1 and not crystal.visible and tutorial.get_child_count() == 1, "Third desktop strike collects immediately")
  game._mine()
  check(game.crystals == 1 and game._collected_counts().get("Учебный кристалл", 0) == 1, "Depleted ore is counted once")
  var pick_model: Node3D = game.pickaxe.get_node_or_null("CreativeTrioPickaxe")
  check(pick_model != null and pick_model.scene_file_path.ends_with("pickaxe.glb"), "Equipped pickaxe uses the downloaded model")
  var deposit_id: int = -1
  for id in game.layout.ore:
    if id != game.layout.entrance:
      deposit_id = id
      break
  game.current_node = deposit_id
  game.crystals = 0
  game._arrive()
  check(game._options().size() == 1, "Dead end permits exactly one return route")
  var deposit: Node3D = game.ore_nodes[deposit_id]
  check(deposit.get_child_count() == 1, "Side branch has one crystal, without a cluster")
  for strike in range(3):
    game._mine()
    game.pick_tween.custom_step(0.5)
  check(game.crystals == 1 and game.remaining[deposit_id] == 0, "Three hits collect the single available crystal")
  game._mine()
  check(game.crystals == 1, "Depleted deposit cannot award extra crystals")
  game._depart()
  var route: PackedVector3Array = game.travel_points
  check(route[0].is_equal_approx(game.layout.points[deposit_id]), "Reverse trip starts at the dead end")
  check(route[-1].is_equal_approx(game.layout.points[game.target_node]), "Reverse trip ends at its neighbor")
  var end_id: int = game.target_node
  _reach_node(game, end_id)
  check(game.moving and game.speed > 0 and game.current_node == end_id, "Cart returns from siding through the junction without stopping")
  check(game.cart.position.is_equal_approx(game.layout.points[end_id]), "Cart ends exactly on rails at station")
  # Exercise every actual path in both directions, including the long loops.
  var trips := 0
  for edge in game.layout.edges:
    for reverse in [false, true]:
      var start: int = edge[1] if reverse else edge[0]
      var destination: int = edge[0] if reverse else edge[1]
      _place_cart(game, start)
      game.selected_index = game._options().find(destination)
      game._depart()
      _reach_node(game, destination)
      check(game.current_node == destination, "Every route must complete in both directions")
      check(game.cart.position.is_equal_approx(game.layout.points[destination]), "Every trip ends on its station")
      trips += 1
  game.moving = false
  # The first junction is a T approached from the south: east is right, west left.
  game.current_node = 1
  game.cart.rotation.y = 0.0
  for neighbor in game._options():
    var direction: Vector3 = game._route_to(neighbor)[1] - game.layout.points[1]
    if direction.x > 0.1:
      check("НАПРАВО" in game._direction_name(neighbor), "East is right when facing north")
    elif direction.x < -0.1:
      check("НАЛЕВО" in game._direction_name(neighbor), "West is left when facing north")
  game.crystals = game.crystal_goal
  game.current_node = game.layout.exit
  game._arrive()
  check(not game.finished, "Five crystals without a final encounter do not open the exit")
  game.guardian.final_resolved = true
  game.guardian.grant_grace = true
  game.guardian._start_safe_retreat()
  check(game.finished, "Five crystals after the final encounter open the exit")
  if failures == 0:
    print("PASS: early exit, entrance, depleted ore, %d directed trips, direction labels and victory" % trips)
  game.queue_free()
  await process_frame
  quit(1 if failures else 0)

func _place_cart(game: Node3D, id: int) -> void:
  game.moving = false
  game.speed = 0.0
  game.current_node = id
  game._arrive()

func _reach_node(game: Node3D, id: int) -> void:
  for tick in range(1600):
    if game.current_node == id:
      return
    game._process(0.1)

func _test_switches(game: Node3D) -> void:
  for direction in [-1, 1]:
    _place_cart(game, game.layout.entrance)
    game._depart()
    var junction: int = game.target_node
    var chosen: int = game.junction_routes[direction]
    for tick in range(1600):
      if game.travel_length - game.travel_distance <= 10.0:
        break
      game._process(0.1)
    game.xr_rig.route_step_requested.emit(direction)
    check(game.queued_route == chosen, "Touch horizontal input queues the matching branch before the junction")
    for tick in range(1600):
      if game.travel_length - game.travel_distance <= 1.5:
        break
      game._process(0.1)
    game._select_route(-direction)
    check(game.queued_route == chosen, "Late command cannot change a locked switch")
    var before: float = game.speed
    _reach_node(game, junction)
    check(game.moving and game.target_node == chosen and game.speed >= game.TURN_SPEED and absf(game.speed - before) < game.ACCELERATION, "Selected branch rolls through with smooth speed reduction")
  var side_junction: int = game.neighbors[game.layout.ore.keys()[0]][0]
  var from: int = game.neighbors[side_junction].filter(func(id: int): return id not in game.layout.ore)[0]
  _place_cart(game, from)
  game.selected_index = game._options().find(side_junction)
  game._depart()
  var straight: int = game.junction_routes[0]
  check(game.queued_route == straight, "Straight track is the default at a through junction")
  var side: int = -1 if game.junction_routes.has(-1) else 1
  var deposit: int = game.junction_routes[side]
  for tick in range(1600):
    if game.travel_length - game.travel_distance <= 10.0:
      break
    game._process(0.1)
  game._select_route(side)
  check(game.queued_route == deposit, "Player can deliberately turn into the ore siding")
  var straight_key := InputEventKey.new()
  straight_key.keycode = KEY_Q
  straight_key.pressed = true
  game._unhandled_key_input(straight_key)
  check(game.queued_route == straight, "Desktop straight reselects the through track")
  _reach_node(game, side_junction)
  check(game.moving and game.speed > 0 and game.target_node == straight, "Cart rolls straight through the selected junction")
  _place_cart(game, from)
  game.selected_index = game._options().find(side_junction)
  game._depart()
  for tick in range(1600):
    if game.travel_length - game.travel_distance <= 10.0:
      break
    game._process(0.1)
  game.xr_rig.route_step_requested.emit(side)
  _reach_node(game, deposit)
  check(game.current_node == deposit and not game.moving and game.speed == 0.0, "Ore stop brakes and permits mining")

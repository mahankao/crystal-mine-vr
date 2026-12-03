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
  if not game.has_method("_adjust_speed"):
    check(false, "Cart needs controllable speed and pause/resume on the current route")
    game.queue_free()
    await process_frame
    quit(1)
    return
  var speed_key := InputEventKey.new()
  speed_key.pressed = true
  speed_key.keycode = KEY_W
  var start_position: Vector3 = game.cart.position
  var start_choice: int = game.selected_index
  game._unhandled_key_input(speed_key)
  speed_key.keycode = KEY_DOWN
  game._unhandled_key_input(speed_key)
  game.xr_rig.depart_requested.emit()
  game.xr_rig.speed_adjust_requested.emit(1)
  game.xr_rig.route_step_requested.emit(1)
  game._xr_pump()
  game._process(1.0)
  check(not game.moving and game.cart.position == start_position and game.selected_index == start_choice, "All routes and drives are locked during tutorial")
  var locked_station: int = game.layout.ore.keys()[0]
  game.current_node = locked_station
  game._mine()
  check(game.crystals == 0, "A side crystal cannot bypass the tutorial")
  game.current_node = game.layout.entrance
  game._arrive()
  check("E" in game.status.text and "Пробел" in game.status.text, "First interaction is explained at spawn")
  var tutorial: Node3D = game.ore_nodes[game.layout.entrance]
  speed_key.keycode = KEY_E
  game._unhandled_key_input(speed_key)
  check(game.tutorial_done and game.crystals == 1 and not tutorial.get_child(0).visible, "Tutorial mining unlocks play")
  game.xr_rig.mine_requested.emit()
  check(game.crystals == 1, "Tutorial cannot be collected twice")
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
  check(game.requested_speed == -game.REVERSE_SPEED, "Down arrow requests limited reverse speed")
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
  speed_key.keycode = KEY_S
  game._unhandled_key_input(speed_key)
  for i in range(10):
    game._process(0.1)
  check(game.travel_distance < stopped_at and game.target_node == trip_target and game.speed >= -game.REVERSE_SPEED, "S backs up along the same path")
  stopped_at = game.travel_distance
  game._depart()
  for i in range(30):
    game._process(0.1)
  check(game.travel_distance > stopped_at and game.target_node == trip_target, "Throttle resumes same route")
  stopped_at = game.travel_distance
  game._depart()
  check(game.travel_distance == stopped_at and game.target_node == trip_target, "A/X style resume does not restart trip")
  var resume_steps := 0
  while game.moving and resume_steps < 5000:
    game._process(0.1)
    resume_steps += 1
  check(not game.moving, "Resumed route reaches its original destination")
  game.current_node = game.layout.entrance
  game._arrive()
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
  resume_steps = 0
  while game.moving and resume_steps < 5000:
    game._process(0.1)
    resume_steps += 1
  check(not game.moving, "Removing obstruction permits continuation of the same trip")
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
  game.crystals = 9
  game._arrive()
  check(not game.finished, "Returning to entrance must not win")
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
  var count_at_deposit: int = game.layout.ore[deposit_id][1]
  check(count_at_deposit == 2 and deposit.get_child(0).position.distance_to(deposit.get_child(1).position) >= 0.56, "Expanded deposit has two separated crystals")
  game.xr_arranged_station = deposit_id
  var target_center: Vector3 = deposit.get_child(0).to_global(Vector3.UP * 0.45)
  game._xr_swing(target_center + Vector3.UP * 0.25, target_center - Vector3.UP * 0.25)
  game._mine(0)
  check(game.crystals == 1 and deposit.get_child(1).visible, "First target awards exactly once and leaves its neighbor intact")
  game._mine(1)
  game._mine(1)
  check(game.crystals == 2 and game.remaining[deposit_id] == 0, "Second target awards exactly once")
  check(game.guardian.memory.history[-2].crystal_index == 0 and game.guardian.memory.history[-1].crystal_index == 1, "History preserves the exact mining sequence")
  game._depart()
  var route: PackedVector3Array = game.travel_points
  check(route[0].is_equal_approx(game.layout.points[deposit_id]), "Reverse trip starts at the dead end")
  check(route[-1].is_equal_approx(game.layout.points[game.target_node]), "Reverse trip ends at its neighbor")
  var end_id: int = game.target_node
  var count := 0
  while game.moving and count < 5000:
    game._process(0.1)
    count += 1
  check(not game.moving and game.current_node == end_id, "Cart completes a real trip at its destination")
  check(game.cart.position.is_equal_approx(game.layout.points[end_id]), "Cart ends exactly on rails at station")
  # Exercise every actual path in both directions, including the long loops.
  var trips := 0
  for edge in game.layout.edges:
    for reverse in [false, true]:
      var start: int = edge[1] if reverse else edge[0]
      var destination: int = edge[0] if reverse else edge[1]
      game.current_node = start
      game._arrive()
      game.selected_index = game._options().find(destination)
      game._depart()
      count = 0
      while game.moving and count < 5000:
        game._process(0.1)
        count += 1
      check(not game.moving and game.current_node == destination, "Every route must complete in both directions")
      check(game.cart.position.is_equal_approx(game.layout.points[destination]), "Every trip ends on its station")
      trips += 1
  var last_station: int = game.current_node
  var reverse_destination: int = game.route_history.back()
  game._move_backward()
  count = 0
  while game.moving and count < 5000:
    game._process(0.1)
    count += 1
  check(not game.moving and game.current_node == reverse_destination and game.current_node != last_station, "Reverse from a station returns to the actual previous station")
  for child in game.get_node("ModularMine").get_children():
    if child is Label3D:
      check(child.billboard == BaseMaterial3D.BILLBOARD_DISABLED and is_equal_approx(child.pixel_size, 0.002) and child.width > 0, "Wall text uses a bounded fixed plane")
  # The first junction is a T approached from the south: east is right, west left.
  game.current_node = 1
  game.cart.rotation.y = 0.0
  for neighbor in game._options():
    var direction: Vector3 = game._route_to(neighbor)[1] - game.layout.points[1]
    if direction.x > 0.1:
      check("НАПРАВО" in game._direction_name(neighbor), "East is right when facing north")
    elif direction.x < -0.1:
      check("НАЛЕВО" in game._direction_name(neighbor), "West is left when facing north")
  game.crystals = 9
  game.current_node = game.layout.exit
  game._arrive()
  check(game.finished, "Nine crystals plus separate exit wins")
  await verify_sign_clearance(game)
  await verify_all_crystals()
  if failures == 0:
    print("PASS: early exit, entrance, depleted ore, %d directed trips, direction labels and victory" % trips)
  game.queue_free()
  await process_frame
  quit(1 if failures else 0)


func verify_sign_clearance(game: Node3D) -> void:
  game.guardian._install_cave_collision()
  await physics_frame
  await physics_frame
  var state := game.get_world_3d().direct_space_state
  for child in game.get_node("ModularMine").get_children():
    if not child is Label3D:
      continue
    var label := child as Label3D
    var closest := Vector3.ZERO
    var distance := INF
    for point: Vector3 in game.layout.points.values():
      if point.distance_squared_to(label.position) < distance:
        closest = point
        distance = point.distance_squared_to(label.position)
    var viewpoint := game.to_global(closest + Vector3.UP * 1.65)
    check(label.global_basis.z.dot(viewpoint - label.global_position) > 0, "Wall label faces the rail at " + str(closest))
    for x in [-0.48, 0.0, 0.48]:
      for y in [-0.18, 0.0, 0.18]:
        var point := label.to_global(Vector3(x, y, 0))
        var trace := PhysicsRayQueryParameters3D.create(viewpoint, point, 2)
        check(state.intersect_ray(trace).is_empty(), "Stone clips a wall label at " + str(closest))

func verify_all_crystals() -> void:
  var game: Node3D = load("res://main.tscn").instantiate()
  root.add_child(game)
  game.set_process(false)
  game.guardian.encounter_enabled = false
  game.xr_rig._place_controls()
  game._update_vr_interactions(0.1)
  var tutorial_deposit: Node3D = game.ore_nodes[game.layout.entrance]
  var first_pose := tutorial_deposit.global_transform
  game.moving = true
  game._update_vr_interactions(0.1)
  game.moving = false
  game.xr_rig.position.x += 0.5
  game._update_vr_interactions(0.1)
  check(tutorial_deposit.global_transform.is_equal_approx(first_pose), "Revisiting does not move a placed crystal")
  game._mine(0)
  for id in game.layout.ore:
    game.current_node = id
    for index in range(int(game.layout.ore[id][1])):
      game._mine(index)
      game._mine(index)
    check(game.remaining[id] == 0, "Every deposit can be depleted")
  check(game.crystals == 13 and game.guardian.memory.history.size() == 13, "All thirteen crystals award exactly once")
  game.queue_free()
  await process_frame

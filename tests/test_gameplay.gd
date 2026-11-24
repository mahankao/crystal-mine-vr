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
  game._mine()
  check(game.crystals == 1 and not tutorial.get_child(0).visible, "First hit collects tutorial crystal")
  game._mine()
  check(game.crystals == 1, "Tutorial cannot be collected twice")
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
  game._mine()
  check(game.crystals == 1 and game.remaining[deposit_id] == 0, "One hit collects the single available crystal")
  game._mine()
  check(game.crystals == 1, "Depleted deposit cannot award extra crystals")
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
  if failures == 0:
    print("PASS: early exit, entrance, depleted ore, %d directed trips, direction labels and victory" % trips)
  game.queue_free()
  await process_frame
  quit(1 if failures else 0)

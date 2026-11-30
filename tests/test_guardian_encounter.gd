extends SceneTree

const STEP := 8.0 / 60.0
var failures := 0

func check(ok: bool, message: String) -> void:
  if not ok:
    failures += 1
    push_error(message)

func _initialize() -> void:
  Engine.time_scale = 8.0
  call_deferred("run")

func make_game() -> Node3D:
  var game: Node3D = load("res://main.tscn").instantiate()
  root.add_child(game)
  game.set_process(false)
  game.guardian.set_physics_process(false)
  return game

func tick(game: Node3D, move_cart := false) -> void:
  await physics_frame
  if move_cart:
    game._process(STEP)
  else:
    game.guardian.advance(STEP)
  game.guardian._physics_process(STEP)

func place_cart_on_edge(game: Node3D, from: int, to: int, sample: int) -> void:
  game.current_node = from
  game._start_route(to)
  game.moving = true
  game.speed = 0.0
  game.requested_speed = 0.0
  game.travel_segment = sample
  game.travel_distance = game.travel_distances[sample]
  game.cart.position = game.travel_points[sample]

func test_patrol_and_refuge() -> void:
  var game := make_game()
  var guardian: Node3D = game.guardian
  await physics_frame
  await physics_frame
  check(guardian.state == "patrol" and guardian.body.visible, "Golem patrols from scene start")
  var first_position: Vector3 = guardian.body.global_position
  var previous := first_position
  var initial_goal: int = guardian.patrol_goal
  var visited_other_goal := false
  for step in range(440):
    await tick(game)
    var position: Vector3 = guardian.body.global_position
    check(position.distance_to(previous) < 0.8 and position.y > -0.8, "Patrol moves continuously on the mine floor")
    visited_other_goal = visited_other_goal or guardian.patrol_goal != initial_goal
    previous = position
  check(first_position.distance_to(previous) > 3.0 and visited_other_goal, "Patrol navigates to another station without knowledge of player")
  check(guardian.last_seen == Vector3.ZERO, "Patrol does not track distant cart")
  var deposit: int = game.layout.ore.keys()[0]
  var mouth: int = game.neighbors[deposit][0]
  game.current_node = deposit
  game._arrive()
  var before_mining: Vector3 = guardian.body.global_position
  game._mine()
  check(guardian.memory.history.size() == 1 and guardian.state == "patrol" and guardian.body.global_position == before_mining, "Mining records ore without spawning or redirecting golem")
  place_cart_on_edge(game, mouth, deposit, 22)
  check(guardian._in_refuge(), "Cart on inbound siding is hidden at depth")
  var inbound: Vector3 = game.cart.position
  place_cart_on_edge(game, deposit, mouth, game.travel_points.size() - 1 - 22)
  check(game.cart.position.is_equal_approx(inbound) and guardian._in_refuge(), "Same refuge is hidden while returning")
  var connections: Array = guardian.patrol_neighbors[mouth]
  var through_path: PackedVector3Array = game._route_between(mouth, connections[0])
  guardian.body.global_position = through_path[15]
  guardian._repath(game.layout.points[connections[1]])
  var near_refuge: Vector3 = guardian.body.global_position
  check(near_refuge.distance_to(game.cart.position) < guardian.NOTICE_RANGE, "Patrol is within detection radius while passing the siding")
  for step in range(75):
    await tick(game)
    check(guardian.state == "patrol" and guardian.last_seen == Vector3.ZERO, "Patrol passes refuge without detecting its occupant")
  check(guardian.body.global_position.distance_to(near_refuge) > 6.0, "Guardian keeps moving past refuge")
  place_cart_on_edge(game, mouth, deposit, 1)
  check(not guardian._in_refuge(), "Cart is exposed again near the junction")
  game.queue_free()
  await process_frame

func test_detection_and_search() -> void:
  var game := make_game()
  var guardian: Node3D = game.guardian
  var entry: int = game.layout.entrance
  var junction: int = game.neighbors[entry][0]
  place_cart_on_edge(game, entry, junction, 61)
  var lateral: int = guardian.patrol_neighbors[junction][0]
  var side: PackedVector3Array = game._route_between(junction, lateral)
  guardian.body.global_position = side[24]
  await physics_frame
  await physics_frame
  check(guardian.body.global_position.distance_to(game.cart.position) < guardian.NOTICE_RANGE, "Wall scenario is within sensory range")
  check(not guardian._has_line_of_sight(), "Existing tunnel wall blocks a ray across the corner")
  guardian.repath_clock = guardian.repath_interval
  await tick(game)
  check(guardian.state == "patrol" and not guardian.player_visible, "Golem does not detect through walls")
  guardian.body.global_position = game.cart.position + Vector3.BACK * 15.0
  guardian.repath_clock = guardian.repath_interval
  await tick(game)
  check(guardian.state == "suspicious" and guardian.player_visible, "Visible cart first raises suspicion")
  var initial_volume: float = guardian.tension.volume_db
  var caught_up := false
  for step in range(32):
    await tick(game)
    if guardian.state == "chasing":
      caught_up = true
      break
  check(caught_up and guardian.tension.playing and guardian.tension.volume_db > initial_volume, "Closing on visible cart raises spatial sound and starts pursuit")
  var seen: Vector3 = guardian.last_seen
  var deposit: int = game.layout.ore.keys()[0]
  var mouth: int = game.neighbors[deposit][0]
  place_cart_on_edge(game, mouth, deposit, 22)
  await tick(game)
  check(guardian.state == "searching" and not guardian.player_visible and guardian.last_seen == seen, "Hiding breaks chase and leaves only last seen coordinates")
  for step in range(35):
    await tick(game)
  check(guardian.state == "patrol" and not guardian.tension.playing, "Search expires and patrol moves away")
  game.queue_free()
  await process_frame

func test_capture(correct: bool, timeout := false) -> void:
  var game := make_game()
  var guardian: Node3D = game.guardian
  game._mine()
  var entry: int = game.layout.entrance
  var junction: int = game.neighbors[entry][0]
  place_cart_on_edge(game, entry, junction, 42)
  game.speed = game.SPEED
  game.requested_speed = game.SPEED
  guardian.body.global_position = game.cart.position + Vector3.FORWARD * 10.0
  await physics_frame
  await physics_frame
  var prior: Vector3 = guardian.body.global_position
  var captured := false
  for step in range(220):
    await tick(game, true)
    var position: Vector3 = guardian.body.global_position
    check(position.distance_to(prior) < 0.8, "Pursuit and approach do not teleport")
    var separation := Vector2(position.x - game.cart.position.x, position.z - game.cart.position.z)
    check(separation.length() >= 1.60, "Head-on capture reserves braking room")
    prior = position
    if guardian.state == "trial":
      captured = true
      break
  check(captured and game.speed < 0.02 and guardian.choices.size() == 5, "Physical capture brakes and opens the existing trial")
  if not captured:
    game.queue_free()
    await process_frame
    return
  var trial_direction: Vector3 = guardian.trial_root.global_position - game.camera.global_position
  check(trial_direction.dot(-game.camera.global_basis.z) > 0.8, "Trial remains in front of viewer")
  var answer: int = guardian.memory.options().find(guardian.memory.history[0])
  check(answer >= 0 and guardian.memory.question_indices.size() == 1, "Early trial presents the crystal the player actually mined")
  if timeout:
    guardian.advance(30.1)
  else:
    game.xr_rig.choice_requested.emit(answer if correct else (answer + 1) % 5)
  if correct:
    guardian.advance(1.1)
    check(guardian.state == "patrol" and not guardian.blocks_controls() and not guardian.last_chance, "Correct answer releases the cart and restores patrol")
    check(game.crystals == 1 and game.requested_speed == game.SPEED, "Success preserves ore and resumes with normal acceleration")
  else:
    check(guardian.last_chance and not guardian.blocks_controls() and not game.finished, "Wrong answer or timeout grants last chance")
    check(not game.exit_distances.is_empty(), "Last chance plans junction defaults toward exit")
    if timeout:
      for step in range(3500):
        if game.finished:
          break
        game._process(STEP)
        if not game.moving:
          game._depart()
      check(game.current_node == game.layout.exit and game.finished and guardian.state == "escaped", "Default junctions guide the last chance cart to an actual exit stop")
    else:
      for step in range(42):
        await tick(game)
      check(guardian.release_remaining == 0.0, "Player gets time to leave after release")
      guardian.body.global_position = game.cart.position + Vector3.FORWARD * 7.0
      for step in range(180):
        await tick(game)
        if guardian.state == "defeat":
          break
      check(game.finished and guardian.state == "defeat" and guardian.defeat_label.visible, "Second physical capture after a wrong answer loses the game")
  game.queue_free()
  await process_frame

func run() -> void:
  await test_patrol_and_refuge()
  await test_detection_and_search()
  await test_capture(true)
  await test_capture(false)
  await test_capture(false, true)
  if failures == 0:
    print("PASS: physical patrol, refuge, line of sight, audio, search, capture, memory, release and last chance")
  quit(1 if failures else 0)

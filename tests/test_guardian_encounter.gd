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

func mine_crystal(game: Node3D) -> void:
  for strike in range(3):
    game._mine()
    game.pick_tween.custom_step(0.5)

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
  mine_crystal(game)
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
  mine_crystal(game)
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
    check(guardian.early_requested and guardian.early_completed, "Early handoff sets the persistent flags")
    check(game.crystals == 0, "Exactly one crystal is donated")
    guardian.advance(1.1)
  check(guardian.state == "retreating" and guardian.release_remaining == 0.0, "Early interaction ends with physical retreat")
  for step in range(160):
    if guardian.state == "patrol":
      break
    await tick(game)
  check(guardian.state == "patrol" and not guardian.blocks_controls(), "Guardian clears the rails to release the cart")
  for step in range(48):
    await tick(game)
  check(guardian.state == "patrol" and not guardian.player_visible, "Early encounter cannot repeat even near the cart")
  game.queue_free()
  await process_frame

func test_ruby_passage() -> void:
  var game := make_game()
  var guardian: Node3D = game.guardian
  var ruby := -1
  for id in game.layout.ore:
    if game.layout.ore[id][0] == "Рубин":
      ruby = id
  check(ruby >= 0, "Ruby deposit exists")
  if ruby < 0:
    game.queue_free()
    return
  var mouth: int = game.neighbors[ruby][0]
  var towards: int = guardian.patrol_neighbors[mouth][0]
  var route: PackedVector3Array = game._route_between(mouth, towards)
  var start: Vector3 = route[9]
  var end: Vector3 = route[24]
  var axis := (end - start).normalized()
  var side := Vector3.UP.cross(axis)
  var rock := StaticBody3D.new()
  rock.collision_layer = 16
  game.add_child(rock)
  rock.position = start + axis * 2.5 + side * 0.62 + Vector3.UP
  var collision := CollisionShape3D.new()
  var shape := BoxShape3D.new()
  shape.size = Vector3(0.65, 2.0, 0.65)
  collision.shape = shape
  rock.add_child(collision)
  guardian.body.global_position = start
  guardian.early_requested = true
  guardian.early_completed = true
  guardian._repath(end)
  await physics_frame
  await physics_frame
  var previous: Vector3 = guardian.body.global_position
  var went_around := false
  for step in range(150):
    await tick(game)
    var actual: Vector3 = guardian.body.global_position
    check(actual.distance_to(previous) < 0.8, "Obstacle avoidance never teleports")
    previous = actual
    if (actual - start).dot(axis) > 4.0:
      went_around = true
      break
  check(went_around, "Capsule passes a physical obstacle near the ruby junction: " + str([start, end, guardian.body.global_position, guardian.patrol_goal]))
  guardian._set_state("final_chase")
  guardian.watched_waypoint = guardian.chase_path[guardian.path_index]
  guardian.best_waypoint_distance = 0.0
  guardian.path_finished = false
  guardian._recover_if_stalled(guardian.STUCK_SECONDS + 0.05)
  check(guardian.recovery_hold > 0.0, "Lack of progress enables a detour before periodic chase repathing")
  game.queue_free()
  await process_frame

func test_final(pump_interval: float) -> void:
  var game := make_game()
  var guardian: Node3D = game.guardian
  check(game.crystal_goal == 5 and not guardian.early_requested and not guardian.final_unlocked and guardian.release_remaining == 0.0, "New session resets both encounters")
  mine_crystal(game)
  guardian.early_requested = true
  guardian.early_completed = true
  game.donate_crystal(guardian.memory.history[0].name)
  for id in game.layout.ore:
    if id == game.layout.entrance:
      continue
    game.current_node = id
    game._arrive()
    mine_crystal(game)
    if game.crystals < game.crystal_goal:
      check(not guardian.final_unlocked, "Final remains locked before five retained crystals")
    else:
      break
  check(game.crystals == 5 and guardian.memory.history.size() == 6 and guardian.final_unlocked, "Five retained crystals activate the final after one donation")
  var entry: int = game.layout.entrance
  var junction: int = game.neighbors[entry][0]
  place_cart_on_edge(game, entry, junction, 42)
  guardian.body.global_position = game.cart.position + Vector3.FORWARD * 5.0
  await physics_frame
  await physics_frame
  guardian._set_state("chasing")
  guardian.capture()
  for step in range(160):
    await tick(game, true)
    if guardian.state == "trial":
      break
  check(guardian.state == "trial" and guardian.final_trial and guardian.memory.question_indices.size() == 3, "Final challenge starts independently of the early encounter")
  if guardian.state != "trial":
    game.queue_free()
    await process_frame
    return
  # Face down the rails so the opposite gaze direction has a clear retreat.
  var retreat_start: Vector3 = guardian.body.global_position
  var camera_forward: Vector3 = game.cart.global_position - retreat_start
  camera_forward.y = 0.0
  game.camera.look_at(game.camera.global_position + camera_forward.normalized())
  var opposite_view: Vector3 = game.camera.global_basis.z
  for round_index in range(3):
    var correct: Dictionary = guardian.memory.history[guardian.memory.question_indices[guardian.memory.current_round]]
    guardian.submit_answer(guardian.memory.options().find(correct))
    if round_index < 2:
      guardian.advance(0.6)
  check(guardian.state == "grace" and guardian.release_remaining >= 30.0 and not guardian.blocks_controls(), "Last correct answer immediately grants at least 30 seconds with free controls")
  check(guardian.body.global_position == retreat_start, "Successful answer does not teleport the guardian")
  var retreat: PackedVector3Array = guardian.chase_path
  check(not retreat.is_empty() and (retreat[-1] - retreat_start).dot(opposite_view) > 0.0, "Retreat follows the rails opposite the view")
  var full_grace: float = guardian.release_remaining
  game._set_paused(true)
  guardian.advance(5.0)
  check(is_equal_approx(guardian.release_remaining, full_grace), "Pause preserves final grace")
  game._set_paused(false)
  guardian.capture()
  guardian.fail("Synthetic failure after success")
  guardian._defeat("Synthetic attack during grace")
  check(guardian.state == "grace" and not game.finished and game.crystals == 5, "Success preserves crystals and rejects capture, failure and defeat")
  var origin: Vector3 = game.cart.global_position
  var pump_clock := pump_interval
  for step in range(3500):
    pump_clock += STEP
    if pump_clock >= pump_interval:
      game._apply_lever_drive()
      pump_clock = 0.0
    await tick(game, true)
    if step == 50:
      check(game.cart.global_position.distance_to(origin) > 3.0, "Repeated lever commands accelerate the cart during grace")
    if guardian.state == "released" or game.finished:
      break
  check(guardian.state == "released" and guardian.golem.current_state == "idle", "Protection expires into a safe idle state")
  guardian._start_final_chase()
  guardian.capture()
  check(guardian.state == "released" and not game.finished, "Expired protection cannot restart the completed encounter")
  for step in range(5900):
    if game.finished:
      break
    pump_clock += STEP
    if pump_clock >= pump_interval:
      game._apply_lever_drive()
      pump_clock = 0.0
    await tick(game, true)
  check(game.finished and guardian.state == "escaped" and game.current_node == game.layout.exit, "Cart can reach the exit with lever cadence " + str(pump_interval))
  game.queue_free()
  await process_frame

func run() -> void:
  await test_patrol_and_refuge()
  await test_detection_and_search()
  await test_capture(true)
  await test_capture(false)
  await test_capture(false, true)
  await test_ruby_passage()
  await test_final(0.7)
  await test_final(1.2)
  if failures == 0:
    print("PASS: patrol, first delivery, retreat, final grace, pause and two escape cadences")
  quit(1 if failures else 0)

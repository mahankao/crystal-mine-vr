extends SceneTree

var failures := 0
const STEP := 8.0 / 60.0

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

func seed_memory(game: Node3D) -> void:
  for id in game.layout.ore.keys().slice(0, 6):
    var ore: Array = game.layout.ore[id]
    game.guardian.memory.record({"id": id, "name": ore[0], "color": ore[2]})

func run() -> void:
  var game := make_game()
  var guardian: Node3D = game.guardian
  guardian.initial_distance = 65.0
  await physics_frame
  await physics_frame
  var timber: StaticBody3D = game.support_bodies[60]
  var probe_origin := timber.global_position + Vector3(3, 0, 0)
  probe_origin.y = game.cart.global_position.y
  var hit := KinematicCollision3D.new()
  var touches_timber: bool = guardian.body.test_move(Transform3D(Basis.IDENTITY, probe_origin), Vector3(-6, 0, 0), hit)
  check(touches_timber and hit.get_collider().collision_layer & 16, "Actual golem capsule is physically blocked by timber")
  check(guardian.state == "sleeping" and not guardian.body.visible, "Golem starts hidden")
  game._mine()
  var ids: Array = game.layout.ore.keys()
  for i in range(5):
    game.current_node = ids[i + 1]
    game._arrive()
    guardian.trail = guardian.navigator.find_path(game.layout.points[game.layout.entrance], game.cart.position)
    game._mine()
    if i < 4:
      check(guardian.state == "sleeping", "Five crystals do not awaken the guardian")
  check(guardian.state == "awakening" and guardian.body.visible, "Sixth crystal awakens exact golem")
  check(guardian.golem.animation_player.current_animation == "Roar", "Real Roar clip plays")
  guardian.advance(2.7)
  check(guardian.state == "chasing", "Awakening transitions to pursuit")
  var initial: Vector3 = guardian.body.global_position
  var previous: Vector3 = initial
  var ticks := 0
  while guardian.state != "trial" and ticks < 900:
    await physics_frame
    guardian.advance(STEP)
    guardian._physics_process(STEP)
    var position: Vector3 = guardian.body.global_position
    check(position.distance_to(previous) < 0.8, "Pursuer moves continuously without teleporting")
    check(position.y > -0.8, "Golem remains supported by the mine floor")
    var relative: Vector3 = position - game.cart.global_position
    check(Vector2(relative.x, relative.z).length() >= 1.70, "Golem never crosses the seated player's exclusion volume")
    previous = position
    ticks += 1
  check(initial.distance_to(guardian.body.global_position) > 3.0, "Golem physically follows routes")
  check(guardian.state == "trial", "Chase, capture, braking and approach reach the trial")
  var front: Vector3 = -game.cart.global_basis.z
  var safely_nearby: Vector3 = guardian.body.global_position - game.cart.global_position
  check((safely_nearby.dot(front) > 1.0) or (Vector2(safely_nearby.x, safely_nearby.z).length() >= 1.70 and guardian.approach_attempt == 1), "Golem reaches front or conducts trial from safe side when both passages are blocked")
  check((guardian.trial_root.global_position - game.camera.global_position).dot(-game.camera.global_basis.z) > 0.8, "Trial remains in view even if safe passage to the front is unavailable")
  check(guardian.body.collision_mask & 16 and guardian.body.collision_mask & 32, "Golem sees support and player exclusion layers")
  check(guardian.choices.size() == 5, "Trial has five physical choices")
  for i in range(guardian.choices.size()):
    var option: Dictionary = guardian.memory.options()[i]
    var expected_color: Color = game.layout.ore[option.id][2]
    var material: StandardMaterial3D = guardian.choices[i].get_child(0).material_override
    check(option.name == game.layout.ore[option.id][0] and option.color.is_equal_approx(expected_color), "Question type/name/color come from the same layout entry")
    check(material.albedo_color.is_equal_approx(expected_color) and material.emission.is_equal_approx(expected_color), "Trial crystal renders the same color as the mined crystal")
  for collected in guardian.memory.history:
    check(collected.color.is_equal_approx(game.layout.ore[collected.id][2]), "Actual mining history retains source color")
  check(guardian.golem.animation_player.current_animation == "Idle", "Trial uses actual Idle clip")
  var before_crystals: int = game.crystals
  if guardian.state == "trial":
    for round_index in range(3):
      var expected_id: int = guardian.memory.history[guardian.memory.question_indices[round_index]].id
      var answer := -1
      var options: Array = guardian.memory.options()
      for i in range(options.size()):
        if options[i].id == expected_id:
          answer = i
      guardian.submit_answer(answer)
      guardian.advance(0.6)
      await process_frame
    check(guardian.has_rune, "Three correct answers grant protective rune")
    guardian.advance(1.6)
    guardian.advance(1.2)
    check(guardian.state == "banished" and not guardian.blocks_controls(), "Success releases the cart permanently")
    check(game.crystals == before_crystals, "Trial does not make exit goal impossible by consuming crystals")
    guardian.record_crystal(ids[6])
    check(guardian.state == "banished", "Rune prevents future pursuit")
  game.queue_free()
  await process_frame
  for timeout in [false, true]:
    game = make_game()
    guardian = game.guardian
    seed_memory(game)
    guardian.body.show()
    guardian.begin_trial()
    if timeout:
      guardian.advance(30.1)
    else:
      var expected_id: int = guardian.memory.history[guardian.memory.question_indices[0]].id
      var wrong := 0
      if guardian.memory.options()[wrong].id == expected_id:
        wrong = 1
      guardian.submit_answer(wrong)
    check(guardian.state == "attacking" and game.finished, "Mistake and timeout stop the game")
    check(guardian.golem.animation_player.current_animation == "Attack", "Defeat plays real Attack clip")
    guardian.advance(2.0)
    check(guardian.state == "defeat" and guardian.fade.color.a == 1.0, "Defeat fades smoothly to black")
    check(guardian.defeat_label.visible, "Defeat screen is displayed")
    game.queue_free()
    await process_frame
  game = make_game()
  guardian = game.guardian
  guardian._install_cave_collision()
  game.cart.rotation.y = PI * 0.5
  game.camera.global_rotation = Vector3.ZERO
  await physics_frame
  var tracked_forward: Vector3 = -game.camera.global_basis.z
  var front_position: Vector3 = guardian._viewer_front_position()
  check((front_position - game.cart.global_position).dot(tracked_forward) > 0.9, "Trial stands in front of tracked viewer after cart yaw changes")
  game.queue_free()
  await process_frame
  game = make_game()
  guardian = game.guardian
  game._mine()
  game._depart()
  game.travel_distance = 15.0
  game.speed = game.SPEED
  game._process(0.01)
  seed_memory(game)
  guardian.initial_distance = 10.0
  guardian.trail = guardian.navigator.find_path(game.layout.points[game.layout.entrance], game.cart.position)
  guardian.awaken()
  guardian.advance(2.7)
  var old_gap: float = guardian.Navigator.length(guardian.navigator.find_path(guardian.body.global_position, game.cart.position))
  for i in range(24):
    await physics_frame
    game._process(STEP)
    guardian._physics_process(STEP)
  var new_gap: float = guardian.Navigator.length(guardian.navigator.find_path(guardian.body.global_position, game.cart.position))
  check(new_gap > old_gap + 0.5 and guardian.state == "chasing", "Cruising cart can increase its lead and escape capture")
  game.queue_free()
  await process_frame
  game = make_game()
  game.crystals = 9
  # Meeting head-on must reserve the cart's full smooth braking distance.
  guardian = game.guardian
  game.crystals = 0
  game._mine()
  game._depart()
  game.speed = game.SPEED
  seed_memory(game)
  guardian._install_cave_collision()
  guardian.body.global_position = game.cart.global_position + Vector3.FORWARD * 8.0
  guardian.body.show()
  guardian._set_state("chasing")
  guardian._repath(game.cart.global_position)
  for i in range(40):
    await physics_frame
    game._process(STEP)
    guardian._physics_process(STEP)
    var separation: Vector3 = guardian.body.global_position - game.cart.global_position
    check(Vector2(separation.x, separation.z).length() >= 1.70, "Head-on capture brakes before cart and golem overlap")
    if guardian.state == "trial":
      break
  check(guardian.blocks_controls(), "Head-on meeting enters existing capture/trial flow")
  game.queue_free()
  await process_frame
  game = make_game()
  game.crystals = 9
  game.current_node = game.layout.exit
  game._arrive()
  check(game.finished and game.guardian.state == "escaped", "Normal exit victory cancels the encounter")
  game.queue_free()
  await process_frame
  Engine.time_scale = 1.0
  if failures == 0:
    print("PASS: sixth-crystal awakening, real physical pursuit, capture, trial, rune, mistake, timeout, fade and exit")
  quit(1 if failures else 0)

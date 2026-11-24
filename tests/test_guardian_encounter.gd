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
  check(guardian.state == "sleeping" and not guardian.body.visible, "Golem starts hidden")
  var ids: Array = game.layout.ore.keys()
  for i in range(6):
    game.current_node = ids[i]
    game._arrive()
    guardian.trail = guardian.navigator.find_path(game.layout.points[game.layout.entrance], game.cart.position)
    game._mine()
    if i < 5:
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
    previous = position
    ticks += 1
  check(initial.distance_to(guardian.body.global_position) > 3.0, "Golem physically follows routes")
  check(guardian.state == "trial", "Chase, capture, braking and approach reach the trial")
  var front: Vector3 = -game.cart.global_basis.z
  check((guardian.body.global_position - game.cart.global_position).dot(front) > 1.0, "Caught guardian walks into position in front of the player")
  check(guardian.choices.size() == 5, "Trial has five physical choices")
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
  game.current_node = game.layout.exit
  game._arrive()
  check(game.finished and game.guardian.state == "escaped", "Normal exit victory cancels the encounter")
  game.queue_free()
  await process_frame
  Engine.time_scale = 1.0
  if failures == 0:
    print("PASS: sixth-crystal awakening, real physical pursuit, capture, trial, rune, mistake, timeout, fade and exit")
  quit(1 if failures else 0)

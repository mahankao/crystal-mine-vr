extends SceneTree

func _initialize() -> void:
  call_deferred("capture")

func save_view(name_value: String, frames := 12) -> void:
  for i in range(frames):
    await process_frame
  await RenderingServer.frame_post_draw
  root.get_texture().get_image().save_png("res://artifacts/guardian_%s.png" % name_value)
  print("RENDERED guardian_", name_value)

func capture() -> void:
  root.size = Vector2i(1280, 800)
  var game: Node3D = load("res://main.tscn").instantiate()
  root.add_child(game)
  game.set_process(false)
  var guardian: Node3D = game.guardian
  guardian.set_physics_process(false)
  guardian.body.global_position = game.cart.global_position + Vector3(0, -0.2, -3.6)
  guardian.body.show()
  for deposit in game.ore_nodes.values():
    deposit.hide()
  game.crystals = 6
  game._set_status("Хранитель патрулирует штольни.")
  game._update_ui()
  guardian.golem.play_state("idle")
  await save_view("appearance")
  for id in game.layout.ore.keys().slice(0, 6):
    var ore: Array = game.layout.ore[id]
    guardian.memory.record({"id": id, "name": ore[0], "color": ore[2]})
  guardian.begin_trial()
  game._update_ui()
  await save_view("trial")
  for round_index in range(3):
    var expected_id: int = guardian.memory.history[guardian.memory.question_indices[round_index]].id
    var options: Array = guardian.memory.options()
    for i in range(options.size()):
      if options[i].id == expected_id:
        guardian.submit_answer(i)
        break
    guardian.advance(0.6)
    await process_frame
  guardian.advance(1.1)
  await save_view("release")
  guardian.begin_trial()
  guardian.fail("Неверный кристалл")
  guardian._set_state("chasing")
  guardian.capture()
  guardian._physics_process(0.016)
  guardian.advance(2.0)
  await save_view("defeat")
  game.queue_free()
  await process_frame
  quit()

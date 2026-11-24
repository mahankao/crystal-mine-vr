extends SceneTree

func _initialize() -> void:
  call_deferred("capture")

func capture() -> void:
  var game: Node3D = load("res://main.tscn").instantiate()
  root.add_child(game)
  game.set_process(false)
  root.size = Vector2i(1280, 800)
  var views := [
    ["entrance", game.layout.entrance, 0.0],
    ["junction", 1, 0.0],
    ["crystals", game.layout.ore.keys()[0], 0.0],
    ["exit", game.layout.exit, 0.0],
  ]
  for view in views:
    game.current_node = view[1]
    game.cart.rotation.y = view[2]
    if view[0] == "crystals":
      var cell: Vector2i = game.layout.station_cells[view[1]]
      var neighbor: Vector2i = game.layout.cells[cell][0]
      var direction: Vector3 = (game.Layout.world(cell) - game.Layout.world(neighbor)).normalized()
      game.cart.rotation.y = atan2(-direction.x, -direction.z)
    game._arrive()
    if view[0] == "junction":
      game.camera.rotation.y = -0.75
    else:
      game.camera.rotation = Vector3.ZERO
    game._update_ui()
    for frame in range(5):
      await process_frame
    await RenderingServer.frame_post_draw
    var path := "res://.godot/preview_%s.png" % view[0]
    root.get_texture().get_image().save_png(path)
    print("RENDERED ", path)
  game.queue_free()
  await process_frame
  quit()

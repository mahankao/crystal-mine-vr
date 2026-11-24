extends SceneTree

func _initialize() -> void:
  call_deferred("profile")

func profile() -> void:
  root.size = Vector2i(1280, 800)
  DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
  var game: Node3D = load("res://main.tscn").instantiate()
  root.add_child(game)
  game.set_process(false)
  game.guardian.set_physics_process(false)
  game.guardian.body.global_position = game.cart.global_position + Vector3(0, -0.2, -3.6)
  game.guardian.body.show()
  game.guardian.golem.set_chasing(true)
  for i in range(40):
    await process_frame
  var samples: Array[float] = []
  var previous := Time.get_ticks_usec()
  for i in range(120):
    await process_frame
    var now := Time.get_ticks_usec()
    samples.append((now - previous) / 1000.0)
    previous = now
  samples.sort()
  var result := {
    "scope": "Desktop OpenGL 1280x800, animated golem and original mine; NOT a Quest benchmark",
    "engine": Engine.get_version_info().string,
    "device": RenderingServer.get_video_adapter_name(),
    "median_frame_ms": samples[60],
    "p95_frame_ms": samples[114],
    "draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
    "visible_primitives": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
    "static_memory_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
  }
  var file := FileAccess.open("res://artifacts/guardian_desktop_profile.json", FileAccess.WRITE)
  file.store_string(JSON.stringify(result, "  "))
  file.close()
  print(JSON.stringify(result))
  game.queue_free()
  await process_frame
  quit()

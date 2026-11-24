extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	assert(ResourceLoader.exists("res://scenes/StoneGolem.tscn"), "StoneGolem asset scene must exist")
	var golem = load("res://scenes/StoneGolem.tscn").instantiate()
	root.add_child(golem)
	await process_frame
	var start: Vector3 = golem.position
	assert(golem.get_animation_names().size() >= 6, "All six source clips must be available")
	for state in ["idle", "awaken", "chase", "trial", "attack"]:
		golem.play_state(state)
		await process_frame
		assert(golem.animation_player.is_playing(), "State must play an imported animation")
	assert(golem.position == start, "Visual component never moves gameplay root")
	var shape = golem.get_node("Collision/CollisionShape3D").shape
	assert(shape.radius <= 1.2 and shape.height >= 2.7 and shape.height <= 3.0)
	golem.set_chasing(true)
	golem.set_footsteps_enabled(false)
	golem.play_roar()
	golem.vanish(0.01)
	await create_timer(0.1).timeout
	assert(not golem.visible, "Vanish hides the golem")
	golem.queue_free()
	print("STONE_GOLEM_ASSET_PASS")
	quit()

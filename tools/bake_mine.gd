extends SceneTree

# Re-run after editing the layout or builder to update the editable scenery.
func _initialize() -> void:
  var layout = load("res://scripts/mine_layout.gd").build()
  var builder = load("res://scripts/mine_builder.gd").new()
  var environment: Node3D = builder.build(layout)
  for child in environment.find_children("*", "", true, false):
    child.owner = environment
  var packed := PackedScene.new()
  var error := packed.pack(environment)
  if error == OK:
    DirAccess.make_dir_recursive_absolute("res://scenes")
    error = ResourceSaver.save(packed, "res://scenes/mine_environment.tscn")
  environment.free()
  if error != OK:
    push_error("Could not bake cave scenery: %s" % error_string(error))
    quit(1)
    return
  print("PASS: saved editable scenery to scenes/mine_environment.tscn")
  quit()

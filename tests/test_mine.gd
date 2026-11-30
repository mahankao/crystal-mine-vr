extends SceneTree

var failures := 0

func check(ok: bool, message: String) -> void:
  if not ok:
    failures += 1
    push_error(message)

func _initialize() -> void:
  call_deferred("run")

func run() -> void:
  var script = load("res://scripts/mine_layout.gd")
  if script == null:
    check(false, "Long modular mine layout has not been implemented")
    quit(1)
    return
  var layout: Dictionary = script.build()
  var cells: Dictionary = layout.cells
  var points: Dictionary = layout.points
  check(cells.size() >= 150, "Mine must be substantially longer than the original")
  check(layout.entrance != layout.exit, "Exit must differ from entrance")
  var forks := 0
  var dead_ends := 0
  var total_length := 0.0
  var adjacency := {}
  for id in points:
    adjacency[id] = []
  for cell in cells:
    var ports: Array = cells[cell]
    if ports.size() >= 3:
      forks += 1
    if ports.size() == 1:
      dead_ends += 1
    for next in ports:
      check(cells.has(next) and cell in cells[next], "Every corridor connection must be reciprocal")
  for edge in layout.edges:
    adjacency[edge[0]].append(edge[1])
    adjacency[edge[1]].append(edge[0])
    var route: PackedVector3Array = layout.routes[script.edge_key(edge[0], edge[1])]
    check(route[0].is_equal_approx(points[edge[0]]), "Rail starts at departure station")
    check(route[-1].is_equal_approx(points[edge[1]]), "Rail ends at destination station")
    for i in range(1, route.size()):
      var distance := route[i].distance_to(route[i - 1])
      total_length += distance
      check(distance > 0.001 and distance <= 0.5, "Cart path must have dense nonzero samples")
  var visited := {layout.entrance: true}
  var queue: Array = [layout.entrance]
  while not queue.is_empty():
    var id = queue.pop_front()
    for next in adjacency[id]:
      if not visited.has(next):
        visited[next] = true
        queue.append(next)
  check(visited.size() == points.size(), "All stations and exit must be reachable")
  check(forks >= 10, "At least ten meaningful junctions")
  check(dead_ends >= 8, "Several mineable side branches and returnable dead ends")
  check(layout.edges.size() - points.size() + 1 >= 3, "At least three independent loops")
  check(total_length >= 850.0, "At least 850 metres of distinct track")
  var crystals := 0
  check(layout.ore.has(layout.entrance), "Tutorial crystal must be available before the first trip")
  for id in layout.ore:
    check(visited.has(id), "Every crystal deposit must be reachable")
    check(layout.ore[id][1] == 1, "Each location contains exactly one collectible crystal")
    crystals += layout.ore[id][1]
  check(crystals >= 10, "Tutorial plus side branches must still allow the nine-crystal goal")
  print("LAYOUT: %d cells, %d stations, %d forks, %d dead ends, %.0f m track, %d crystals" % [cells.size(), points.size(), forks, dead_ends, total_length, crystals])
  await _test_support_collisions(layout)
  if failures == 0:
    print("PASS: connected modular labyrinth and traversable rail routes")
  quit(1 if failures else 0)

func _test_support_collisions(layout: Dictionary) -> void:
  var builder_script = load("res://scripts/mine_builder.gd")
  if not builder_script.has_method("ensure_support_collisions"):
    check(false, "MineBuilder must expose support collision repair for existing baked scenery")
    return
  var builder = builder_script.new()
  var generated: Node3D = builder.build(layout)
  var baked: Node3D = load("res://scenes/mine_environment.tscn").instantiate()
  for mine in [generated, baked]:
    root.add_child(mine)
    var bodies: Array = builder_script.ensure_support_collisions(mine)
    check(bodies.size() > 40, "Generated and saved mine timber supports must have colliders")
    var repeated: Array = builder_script.ensure_support_collisions(mine)
    check(repeated.size() == bodies.size(), "Repair must not duplicate support colliders")
    var candidate_count := 0
    for node in mine.find_children("*", "MeshInstance3D", true, false):
      if node.mesh and node.mesh.get_surface_count() == 1:
        var material: Material = node.mesh.surface_get_material(0)
        if material and material.resource_name in ["Wood", "Bark"]:
          candidate_count += 1
    check(bodies.size() == candidate_count, "Exactly the original single-surface timber meshes receive collisions")
    for body in bodies:
      check(body.collision_layer == 16 and body.collision_mask == 0, "Support colliders use dedicated layer five only")
      var mesh: MeshInstance3D = body.get_parent()
      var collider: CollisionShape3D = body.get_node("CollisionShape3D")
      var bounds: AABB = mesh.mesh.get_aabb()
      check(collider.shape is BoxShape3D, "Timber uses an inexpensive box shape")
      for corner in range(8):
        var sign_corner := Vector3(1 if corner & 1 else -1, 1 if corner & 2 else -1, 1 if corner & 4 else -1)
        var visual_corner: Vector3 = mesh.global_transform * (bounds.get_center() + bounds.size * sign_corner * 0.5)
        var physics_corner: Vector3 = collider.global_transform * (collider.shape.size * sign_corner * 0.5)
        check(visual_corner.is_equal_approx(physics_corner), "Collider corners follow the actual scaled and rotated support AABB")
    # A saved user edit must survive repair and remain aligned with its collision.
    var edited_mesh: MeshInstance3D = bodies[0].get_parent()
    var original_transform := edited_mesh.transform
    edited_mesh.position += Vector3(0.4, 0.2, -0.3)
    edited_mesh.rotate_y(0.23)
    builder_script.ensure_support_collisions(mine)
    check(not edited_mesh.transform.is_equal_approx(original_transform), "Repair preserves user support transforms")
    edited_mesh.transform = original_transform
    await physics_frame
    await physics_frame
    var space := root.world_3d.direct_space_state
    for body in bodies:
      var shape_node: CollisionShape3D = body.get_node("CollisionShape3D")
      var point_query := PhysicsPointQueryParameters3D.new()
      point_query.position = shape_node.global_position
      point_query.collision_mask = 16
      var center_hits := space.intersect_point(point_query)
      check(center_hits.any(func(hit: Dictionary) -> bool: return hit.collider == body), "Every support box must participate in actual physics at its visual center")
    var first_shape: CollisionShape3D = bodies[0].get_node("CollisionShape3D")
    var center := first_shape.global_position
    var ray := PhysicsRayQueryParameters3D.create(center + Vector3(0, 10, 0), center - Vector3(0, 10, 0), 16)
    check(not space.intersect_ray(ray).is_empty(), "Physics rays actually hit timber colliders")
    # Test every dense route sample, including rounded turns, at the seated player's envelope.
    var envelope := BoxShape3D.new()
    envelope.size = Vector3(2.0, 2.1, 2.6)
    var query := PhysicsShapeQueryParameters3D.new()
    query.shape = envelope
    query.collision_mask = 16
    query.margin = 0.02
    var obstructions := 0
    var head_shape := SphereShape3D.new()
    head_shape.radius = 0.2
    var head_query := PhysicsShapeQueryParameters3D.new()
    head_query.shape = head_shape
    head_query.collision_mask = 16
    head_query.margin = 0.02
    var head_obstructions := 0
    for route in layout.routes.values():
      for index in range(route.size()):
        var next: int = mini(index + 1, route.size() - 1)
        var previous: int = maxi(index - 1, 0)
        var direction: Vector3 = route[next] - route[previous]
        var yaw := atan2(-direction.x, -direction.z)
        query.transform = Transform3D(Basis(Vector3.UP, yaw), route[index] + Vector3.UP * 1.25)
        var hits := space.intersect_shape(query, 1)
        if not hits.is_empty():
          obstructions += 1
          print("BLOCKED SUPPORT: route %s sample %d at %s; support %s transform %s" % [str(route[0]) + " -> " + str(route[-1]), index, route[index], hits[0].collider.get_parent().get_path(), hits[0].collider.get_parent().global_transform])
        head_query.transform = Transform3D(Basis.IDENTITY, route[index] + Vector3.UP * 1.8)
        if not space.intersect_shape(head_query, 1).is_empty():
          head_obstructions += 1
    check(obstructions == 0, "Support boxes must leave every seated route sample and turn clear (%d blocked)" % obstructions)
    check(head_obstructions == 0, "Support boxes must leave the seated head sphere clear on all routes (%d blocked)" % head_obstructions)
    print("SUPPORTS: %s, %d exact timber boxes; %d blocked route samples" % ["generated" if mine == generated else "baked", bodies.size(), obstructions])
    mine.free()

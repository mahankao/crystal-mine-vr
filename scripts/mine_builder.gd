class_name MineBuilder
extends RefCounted

const Layout = preload("res://scripts/mine_layout.gd")
const MODULES := "res://assets/gataki_cave/cave_modules.glb"
const EAST := Vector2i(1, 0)
const SOUTH := Vector2i(0, 1)
const WEST := Vector2i(-1, 0)
const NORTH := Vector2i(0, -1)
const SUPPORT_COLLISION_LAYER := 16

var meshes := {}
var root: Node3D
var batches := {}
var steel: StandardMaterial3D
var timber: Material
var light_material: StandardMaterial3D

# Base ports were measured against the actual model triangles, not names.
static func module_for_ports(ports: Array) -> Dictionary:
  var choices := [
    ["Cave_002", [EAST, WEST]],
    ["Cave_003", [EAST, SOUTH, WEST, NORTH]],
    ["Cave_005", [EAST, WEST, SOUTH]],
    ["Cave_008", [EAST, SOUTH]],
    ["Cave_041", [EAST]],
  ]
  for choice in choices:
    if choice[1].size() != ports.size():
      continue
    for quarter in range(4):
      var rotated: Array = []
      for direction in choice[1]:
        var p: Vector2i = direction
        for turn in range(quarter):
          p = Vector2i(p.y, -p.x)
        rotated.append(p)
      if rotated.all(func(p: Vector2i) -> bool: return p in ports):
        return {"mesh": choice[0], "rotation": quarter * PI * 0.5}
  push_error("No cave module for ports: %s" % [ports])
  return {}

func load_library() -> void:
  if not meshes.is_empty():
    return
  var library: Node3D = load(MODULES).instantiate()
  for child in library.find_children("*", "MeshInstance3D", true, false):
    meshes[String(child.name).replace(".", "_")] = child.mesh
  library.free()

func build(layout: Dictionary) -> Node3D:
  root = Node3D.new()
  root.name = "ModularMine"
  load_library()
  steel = _material(Color("858c92"), 0.65)
  steel.roughness = 0.38
  timber = meshes["Wood"].surface_get_material(0)
  light_material = _material(Color("ffca7c"))
  light_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
  light_material.emission_enabled = true
  light_material.emission = Color("ffbb63")
  light_material.emission_energy_multiplier = 2.0
  var cells: Dictionary = layout.cells
  var index := 0
  for cell in cells:
    var ports: Array = []
    for neighbor in cells[cell]:
      ports.append(neighbor - cell)
    var module := module_for_ports(ports)
    var instance := MeshInstance3D.new()
    instance.name = "Cave_%d_%d" % [cell.x, cell.y]
    instance.mesh = meshes[module.mesh]
    instance.position = Layout.world(cell) + Vector3.UP * (3.0 - Layout.TRACK_HEIGHT)
    instance.rotation.y = module.rotation
    instance.scale = Vector3.ONE * 2.0
    root.add_child(instance)
    if cells[cell].size() == 2 and (ports[0] + ports[1]) == Vector2i.ZERO:
      if index % 3 == 0:
        var direction := Vector3(ports[0].x, 0, ports[0].y)
        _support(Layout.world(cell), atan2(-direction.x, -direction.z))
      if index % 3 == 1:
        _lantern(Layout.world(cell) + Vector3(0, 4.2, 0), _zone_color(cell), 1.7)
    index += 1
  for edge in layout.edges:
    _track(layout.routes[Layout.edge_key(edge[0], edge[1])])
  for id in layout.points:
    var p: Vector3 = layout.points[id]
    var cell: Vector2i = layout.station_cells[id]
    var closed := _closed_side(cell, cells)
    var color := _zone_color(cell)
    if id in layout.ore:
      color = layout.ore[id][2]
    if id == layout.exit:
      color = Color("a5e4d5")
    _lantern(p + Vector3(0, 4.3, 0), color, 2.2)
    var sign_position := p + Vector3(closed.x, 0, closed.y) * 2.45 + Vector3.UP * 2.5
    var zone := "ВХОДНЫЕ ВЫРАБОТКИ" if cell.y > -11 else ("СТАРЫЕ ШТОЛЬНИ" if cell.y > -23 else "ГЛУБОКИЙ ГОРИЗОНТ")
    var text: String = "%s\nРАЗВИЛКА %02d" % [zone, id]
    if id == layout.entrance:
      text = "КРИСТАЛЬНАЯ ШАХТА\nВХОД · НАЙДИТЕ ДАЛЬНИЙ ВЫХОД"
    elif id == layout.exit:
      text = "ВЫХОД НА ПОВЕРХНОСТЬ\n9 КРИСТАЛЛОВ ДЛЯ ПОДЪЁМА"
    elif id in layout.ore:
      text = String(layout.ore[id][0]).to_upper() + "\nТУПИК · МОЖНО ВЕРНУТЬСЯ"
    _sign(sign_position, text, color)
    # Small rubble at closed walls, clear of the 2 m wide cart corridor.
    _rubble(p, closed, id)
  _exit_landmark(layout)
  _flush_batches()
  fit_signs(root, layout)
  ensure_support_collisions(root)
  return root

## Repair both generated scenery and the existing editable baked scene without
## rebuilding it. Baked support meshes have generic node names, so identify the
## original single-surface Wood/Bark geometry rather than matching node names.
## Shapes stay under each mesh, preserving its actual AABB and inherited edits.
static func ensure_support_collisions(mine: Node3D) -> Array[StaticBody3D]:
  var library: Node3D = load(MODULES).instantiate()
  var support_meshes: Array[Mesh] = []
  for node in library.find_children("*", "MeshInstance3D", true, false):
    if String(node.name) in ["Wood", "Bark"]:
      support_meshes.append(node.mesh)
  var result: Array[StaticBody3D] = []
  for node in mine.find_children("*", "MeshInstance3D", true, false):
    var instance: MeshInstance3D = node
    if not _is_support_mesh(instance.mesh, support_meshes):
      continue
    var body: StaticBody3D = instance.get_node_or_null("SupportCollision")
    if body == null:
      body = StaticBody3D.new()
      body.name = "SupportCollision"
      instance.add_child(body)
    body.transform = Transform3D.IDENTITY
    body.collision_layer = SUPPORT_COLLISION_LAYER
    body.collision_mask = 0
    var collider: CollisionShape3D = body.get_node_or_null("CollisionShape3D")
    if collider == null:
      collider = CollisionShape3D.new()
      collider.name = "CollisionShape3D"
      body.add_child(collider)
    var bounds := instance.mesh.get_aabb()
    var shape := BoxShape3D.new()
    shape.size = bounds.size
    collider.shape = shape
    collider.transform = Transform3D(Basis.IDENTITY, bounds.get_center())
    body.owner = mine
    collider.owner = mine
    result.append(body)
  library.free()
  return result

static func _is_support_mesh(mesh: Mesh, references: Array[Mesh]) -> bool:
  if mesh == null or mesh.get_surface_count() != 1:
    return false
  var material := mesh.surface_get_material(0)
  if material == null:
    return false
  for reference in references:
    if mesh == reference:
      return true
    var source_material := reference.surface_get_material(0)
    if source_material == null or material.resource_name != source_material.resource_name:
      continue
    if not mesh.get_aabb().is_equal_approx(reference.get_aabb()):
      continue
    # Cave modules can use the same wood material among their surfaces. The
    # single-surface topology and bounds distinguish the original support parts.
    if mesh.surface_get_array_len(0) == reference.surface_get_array_len(0) and mesh.surface_get_array_index_len(0) == reference.surface_get_array_index_len(0):
      return true
  return false

func _zone_color(cell: Vector2i) -> Color:
  if cell.y > -11:
    return Color("ffbd75")
  if cell.y > -23:
    return Color("91b8d2")
  return Color("83c3ba")

func _closed_side(cell: Vector2i, cells: Dictionary) -> Vector2i:
  for direction in [NORTH, EAST, WEST, SOUTH]:
    if (cell + direction) not in cells[cell]:
      return direction
  return NORTH

func _track(route: PackedVector3Array) -> void:
  var distance := 0.0
  var next_sleeper := 0.0
  for i in range(route.size() - 1):
    var a := route[i]
    var b := route[i + 1]
    var heading := (b - a).normalized()
    var right := Vector3(-heading.z, 0, heading.x)
    var yaw := atan2(-heading.x, -heading.z)
    var length := a.distance_to(b)
    var region := "%d_%d" % [floori(a.x / 24), floori(a.z / 24)]
    for side in [-1.0, 1.0]:
      var p: Vector3 = (a + b) * 0.5 + right * side * 0.73 + Vector3.UP * 0.22
      _box_batch("Rail_" + region, p, Vector3(0.11, 0.17, length + 0.035), yaw, steel)
    if distance + length >= next_sleeper:
      var p := a + heading * clampf(next_sleeper - distance, 0, length)
      _box_batch("Sleeper_" + region, p + Vector3.UP * 0.075, Vector3(2.15, 0.15, 0.25), yaw, timber)
      next_sleeper += 0.95
    distance += length

func _support(p: Vector3, yaw: float) -> void:
  # Textured timber from the pack, shared meshes/materials.
  for side in [-1.0, 1.0]:
    var post := MeshInstance3D.new()
    post.mesh = meshes["Bark"]
    post.position = p + Vector3(side * 2.48, 0, 0).rotated(Vector3.UP, yaw) + Vector3.UP * 2.25
    post.scale = Vector3(1.0, 1.8, 1.0)
    root.add_child(post)
  var beam := MeshInstance3D.new()
  beam.mesh = meshes["Wood"]
  beam.position = p + Vector3.UP * 4.88
  beam.rotation.y = yaw + PI * 0.5
  beam.scale = Vector3(1.6, 2.0, 1.8)
  root.add_child(beam)

func _lantern(p: Vector3, color: Color, energy: float) -> void:
  _box_batch("LampBodies", p, Vector3(0.25, 0.35, 0.25), 0, steel)
  _box_batch("LampGlass", p - Vector3.UP * 0.03, Vector3(0.29, 0.17, 0.29), 0, light_material)
  var light := OmniLight3D.new()
  light.name = "MineLamp"
  light.position = p - Vector3.UP * 0.4
  light.light_color = color
  light.light_energy = energy
  light.omni_range = 13.0
  light.omni_attenuation = 1.35
  light.shadow_enabled = false
  root.add_child(light)

static func fit_signs(mine: Node3D, layout: Dictionary) -> void:
  for child in mine.get_children():
    if not child is Label3D:
      continue
    var label := child as Label3D
    var nearest := Vector3.ZERO
    var nearest_distance := INF
    for point: Vector3 in layout.points.values():
      var distance := label.position.distance_squared_to(point)
      if distance < nearest_distance:
        nearest = point
        nearest_distance = distance
    var outward := label.position - nearest
    outward.y = 0.0
    if outward.length_squared() < 0.01:
      continue
    outward = outward.normalized()
    label.position = nearest + outward * 1.75 + Vector3.UP * 2.2
    label.rotation.y = atan2(-outward.x, -outward.z)
    label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
    label.font_size = 36
    label.pixel_size = 0.002
    label.width = 520
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

func _sign(p: Vector3, text: String, color: Color) -> void:
  var label := Label3D.new()
  label.name = "MineSign"
  label.text = text
  label.position = p
  label.font_size = 44
  label.pixel_size = 0.004
  label.modulate = color.lightened(0.3)
  label.outline_modulate = Color("181b20")
  label.outline_size = 10
  label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
  root.add_child(label)

func _rubble(p: Vector3, closed: Vector2i, seed_value: int) -> void:
  var rock_material: Material = meshes["Cave_002"].surface_get_material(0)
  var mesh := SphereMesh.new()
  mesh.radial_segments = 9
  mesh.rings = 5
  mesh.material = rock_material
  var side := Vector3(closed.x, 0, closed.y)
  var tangent := Vector3(-side.z, 0, side.x)
  for i in range(3):
    var stone := MeshInstance3D.new()
    stone.mesh = mesh
    stone.position = p + side * 2.45 + tangent * (i - 1) * 0.55 + Vector3.UP * 0.2
    stone.scale = Vector3(0.65 + i * 0.1, 0.4 + i * 0.08, 0.6)
    stone.rotation.y = seed_value * 0.7 + i * 1.3
    root.add_child(stone)

func _exit_landmark(layout: Dictionary) -> void:
  var p: Vector3 = layout.points[layout.exit]
  var light := SpotLight3D.new()
  light.name = "SurfaceLight"
  light.position = p + Vector3(0, 4.0, -2.3)
  light.rotation_degrees.x = -25
  light.rotation_degrees.y = 180
  light.light_color = Color("b7e8f7")
  light.light_energy = 5.0
  light.spot_range = 22.0
  light.spot_angle = 65
  root.add_child(light)
  _support(p + Vector3(0, 0, -1.6), 0)
  var glow := _material(Color("1e4c55"))
  glow.emission_enabled = true
  glow.emission = Color("3d8191")
  glow.emission_energy_multiplier = 0.55
  _box_batch("ExitGlow", p + Vector3(0, 2.3, -2.8), Vector3(2.8, 3.6, 0.05), 0, glow)
  for x in [-1.4, -0.9, -0.45, 0.0, 0.45, 0.9, 1.4]:
    _box_batch("LiftGate", p + Vector3(x, 2.1, -2.6), Vector3(0.055, 3.4, 0.08), 0, steel)
  for y in [0.45, 3.8]:
    _box_batch("LiftGate", p + Vector3(0, y, -2.6), Vector3(2.9, 0.09, 0.1), 0, steel)

func _box_batch(key: String, p: Vector3, size: Vector3, yaw: float, material: Material) -> void:
  if not batches.has(key):
    batches[key] = {"transforms": [], "material": material}
  batches[key].transforms.append(Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(size), p))

func _flush_batches() -> void:
  for key in batches:
    var data: Dictionary = batches[key]
    var box := BoxMesh.new()
    box.size = Vector3.ONE
    box.material = data.material
    var multimesh := MultiMesh.new()
    multimesh.transform_format = MultiMesh.TRANSFORM_3D
    multimesh.mesh = box
    multimesh.instance_count = data.transforms.size()
    for i in range(data.transforms.size()):
      multimesh.set_instance_transform(i, data.transforms[i])
    var instance := MultiMeshInstance3D.new()
    instance.name = key
    instance.multimesh = multimesh
    root.add_child(instance)
  batches.clear()

func _material(color: Color, metal := 0.0) -> StandardMaterial3D:
  var material := StandardMaterial3D.new()
  material.albedo_color = color
  material.roughness = 0.9
  material.metallic = metal
  return material

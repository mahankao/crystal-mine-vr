extends Node3D
## Coordinates the encounter without changing the authored labyrinth or rails.

signal state_changed(state: String)

@export_range(0.5, 5.0, 0.05) var chase_speed := 2.4
@export_range(6.0, 50.0, 1.0) var initial_distance := 18.0
@export_range(2.5, 6.0, 0.1) var capture_distance := 3.5
@export_range(0.2, 2.0, 0.1) var repath_interval := 0.6
@export var encounter_enabled := true
@export_range(30.0, 90.0, 1.0) var scenery_visibility_distance := 44.0

const Navigator = preload("res://scripts/rail_navigator.gd")
const Memory = preload("res://scripts/guardian_memory.gd")
const GolemScene = preload("res://scenes/StoneGolem.tscn")

var game: Node3D
var navigator = Navigator.new()
var memory = Memory.new()
var state := "sleeping"
var state_elapsed := 0.0
var has_rune := false
var body: CharacterBody3D
var golem: Node3D
var offering: Marker3D
var tension: AudioStreamPlayer
var trail := PackedVector3Array()
var chase_path := PackedVector3Array()
var path_index := 0
var path_distance := INF
var repath_clock := 0.0
var blocked_clock := 0.0
var approach_target := Vector3.ZERO
var approach_offset := 1.4
var approach_attempt := 0
var trial_root: Node3D
var trial_label: Label3D
var choices: Array[Node3D] = []
var selected_choice := 0
var transferring := false
var transfer_clock := 0.0
var lights: Array[OmniLight3D] = []
var light_energy: Array[float] = []
var fade: ColorRect
var defeat_label: Label
var vr_fade: MeshInstance3D
var vr_defeat: Label3D
var pending_mouse := false
var mouse_position := Vector2.ZERO
var scenery: Array[Dictionary] = []
var culling_clock := 0.0
var player_guard: AnimatableBody3D
var head_guard: AnimatableBody3D

func configure(owner_game: Node3D) -> void:
  game = owner_game
  navigator.configure(game.layout)
  trail.append(game.cart.position)
  body = CharacterBody3D.new()
  body.name = "GuardianBody"
  body.collision_layer = 8
  body.collision_mask = 2 | 16 | 32
  body.floor_snap_length = 0.5
  body.safe_margin = 0.02
  add_child(body)
  player_guard = AnimatableBody3D.new()
  player_guard.name = "SeatedPlayerExclusion"
  player_guard.collision_layer = 32
  player_guard.collision_mask = 0
  player_guard.sync_to_physics = false
  add_child(player_guard)
  var guard_shape := CollisionShape3D.new()
  var guard_capsule := CapsuleShape3D.new()
  guard_capsule.radius = 0.95
  guard_capsule.height = 2.6
  guard_shape.shape = guard_capsule
  guard_shape.position.y = 1.3
  player_guard.add_child(guard_shape)
  head_guard = AnimatableBody3D.new()
  head_guard.name = "TrackedHeadExclusion"
  head_guard.collision_layer = 32
  head_guard.collision_mask = 0
  head_guard.sync_to_physics = false
  add_child(head_guard)
  var head_shape := CollisionShape3D.new()
  var head_sphere := SphereShape3D.new()
  head_sphere.radius = 0.24
  head_shape.shape = head_sphere
  head_guard.add_child(head_shape)
  player_guard.global_position = game.cart.global_position
  head_guard.global_position = game.get_view_camera().global_position
  var shape := CollisionShape3D.new()
  var capsule := CapsuleShape3D.new()
  capsule.radius = 0.8
  capsule.height = 2.75
  shape.shape = capsule
  shape.position.y = 1.375
  body.add_child(shape)
  golem = GolemScene.instantiate()
  body.add_child(golem)
  body.hide()
  offering = Marker3D.new()
  offering.name = "OfferingTarget"
  offering.position = Vector3(0, 1.5, 0.7)
  body.add_child(offering)
  tension = AudioStreamPlayer.new()
  tension.stream = load("res://assets/audio/guardian_tension.wav")
  tension.volume_db = -18
  add_child(tension)
  for node in game.get_node("ModularMine").find_children("*", "OmniLight3D", true, false):
    lights.append(node)
    light_energy.append(node.light_energy)
  for node in game.get_node("ModularMine").get_children():
    if node is MeshInstance3D or node is MultiMeshInstance3D:
      var bounds: AABB = node.get_aabb()
      scenery.append({"node": node, "center": node.to_global(bounds.get_center()), "radius": bounds.size.length() * 0.5 * node.global_basis.get_scale().length(), "enabled": node.visible})
  _update_culling()
  _make_fade()

func _install_cave_collision() -> void:
  if has_node("CaveCollision"):
    return
  var collision_root := Node3D.new()
  collision_root.name = "CaveCollision"
  add_child(collision_root)
  var shapes := {}
  for node in game.get_node("ModularMine").get_children():
    if not node is MeshInstance3D or not String(node.name).begins_with("Cave_"):
      continue
    var key: int = node.mesh.get_instance_id()
    if not shapes.has(key):
      shapes[key] = node.mesh.create_trimesh_shape()
    var wall := StaticBody3D.new()
    wall.collision_layer = 2
    wall.collision_mask = 0
    collision_root.add_child(wall)
    wall.global_transform = node.global_transform
    var shape := CollisionShape3D.new()
    shape.shape = shapes[key]
    wall.add_child(shape)

func record_crystal(id: int, crystal_index := 0) -> void:
  var ore: Array = game.layout.ore[id]
  memory.record({"id": id, "name": ore[0], "color": ore[2], "crystal_index": crystal_index})
  if encounter_enabled and state == "sleeping" and memory.history.size() == 6:
    awaken()

func awaken() -> void:
  if state != "sleeping" or has_rune:
    return
  _install_cave_collision()
  # Initial placement is hidden until awakening. All later chase motion uses
  # move_and_slide and the same dense rail graph as the player's cart.
  body.global_position = Navigator.behind(trail, initial_distance)
  body.rotation.y = _yaw_to(game.cart.global_position - body.global_position)
  body.show()
  golem.play_roar()
  tension.play()
  _set_state("awakening")
  game._set_status("Шестой кристалл пробудил Хранителя! Слышите шаги? Езжайте — вагонетка быстрее него.")

func advance(delta: float) -> void:
  if game == null:
    return
  culling_clock += delta
  if culling_clock >= 0.5:
    culling_clock = 0.0
    _update_culling()
  if state == "sleeping":
    if trail[-1].distance_to(game.cart.position) >= 0.35:
      trail.append(game.cart.position)
    return
  state_elapsed += delta
  if state == "awakening":
    for i in range(lights.size()):
      # Shallow, slow dimming rather than harsh VR flashes.
      lights[i].light_energy = light_energy[i] * (0.78 + 0.22 * sin(state_elapsed * 7.0 + i * 0.8))
    if state_elapsed >= 2.6:
      _restore_lights()
      golem.set_chasing(true)
      _set_state("chasing")
      repath_clock = repath_interval
  elif state == "chasing":
    repath_clock += delta
    if repath_clock >= repath_interval:
      repath_clock = 0.0
      _repath(game.cart.global_position)
    var catch_radius := _capture_radius()
    if path_distance <= catch_radius and body.global_position.distance_to(game.cart.global_position) <= catch_radius + 0.5:
      capture()
  elif state == "braking":
    pass # Position queries and approach planning run on the physics tick.
  elif state == "trial":
    memory.tick(delta)
    if memory.failed:
      fail("Время истекло")
      return
    if transferring:
      transfer_clock -= delta
      if transfer_clock <= 0:
        transferring = false
        _show_options()
    _update_trial_label()
  elif state == "reward":
    if state_elapsed >= 1.5:
      _clear_choices()
      golem.vanish(1.0)
      _set_state("banishing")
  elif state == "banishing":
    if state_elapsed >= 1.1:
      body.hide()
      _set_state("banished")
      game._set_status("Защитная руна получена. Хранитель больше не преследует вас. Продолжайте к выходу.")
  elif state == "attacking":
    var opacity := clampf((state_elapsed - 0.55) / 1.2, 0.0, 1.0)
    _fade_to(opacity)
    if state_elapsed >= 1.85:
      _set_state("defeat")
      defeat_label.show()
      vr_defeat.show()

func _physics_process(delta: float) -> void:
  if game == null or state not in ["awakening", "chasing", "braking", "approaching", "trial", "reward", "attacking"]:
    return
  player_guard.global_position = game.cart.global_position
  head_guard.global_position = game.get_view_camera().global_position
  if pending_mouse:
    pending_mouse = false
    _perform_mouse_pick(mouse_position)
  if state == "braking" and (not game.moving or absf(game.speed) < 0.02):
    _prepare_approach()
  var desired := Vector3.ZERO
  if state in ["chasing", "approaching"] and path_index < chase_path.size():
    var next := chase_path[path_index]
    var offset := next - body.global_position
    offset.y = 0
    while offset.length() < 0.18 and path_index < chase_path.size() - 1:
      path_index += 1
      next = chase_path[path_index]
      offset = next - body.global_position
      offset.y = 0
    var movement_speed := chase_speed if state == "chasing" else 1.5
    desired = offset.normalized() * minf(movement_speed, offset.length() / maxf(delta, 0.001))
    if offset.length() > 0.04:
      body.rotation.y = lerp_angle(body.rotation.y, _yaw_to(offset), minf(1.0, delta * 6.0))
  var old := body.global_position
  var blocked_by_player := false
  if state == "chasing" and _motion_near_player(old, old + desired * delta, _capture_radius()):
    var eye := Vector3.UP * 1.4
    var sight := PhysicsRayQueryParameters3D.create(old + eye, game.cart.global_position + eye, 2 | 16)
    if get_world_3d().direct_space_state.intersect_ray(sight).is_empty():
      capture()
      desired = Vector3.ZERO
  elif state == "approaching" and _motion_near_player(old, old + desired * delta, 1.75):
    blocked_by_player = true
    desired = Vector3.ZERO
  body.velocity = Vector3(desired.x, body.velocity.y - 9.8 * delta, desired.z)
  body.move_and_slide()
  var travelled := Vector2(body.position.x - old.x, body.position.z - old.z).length()
  path_distance = maxf(0.0, path_distance - travelled)
  golem.set_footsteps_enabled(travelled > 0.001 and state in ["chasing", "approaching"])
  if state in ["trial", "reward", "attacking"]:
    var toward_player: Vector3 = game.get_view_camera().global_position - body.global_position
    body.rotation.y = lerp_angle(body.rotation.y, _yaw_to(toward_player), minf(1.0, delta * 4.0))
  if state == "approaching":
    var remaining := body.global_position - approach_target
    remaining.y = 0
    if remaining.length() < 0.3:
      begin_trial()
    elif (desired.length() > 0.1 or blocked_by_player) and travelled < 0.002:
      blocked_clock += delta
      if blocked_clock > 0.7:
        # Never fall back through the seated player. Try the other side,
        # then conduct the same trial from the last safe nearby position.
        if approach_attempt == 0:
          approach_attempt = 1
          approach_offset = -1.9
          _repath(approach_target)
        else:
          begin_trial()
        blocked_clock = 0.0
    else:
      blocked_clock = 0.0

func _repath(destination: Vector3) -> void:
  chase_path = navigator.find_path(body.global_position, destination)
  if state == "approaching":
    var base_path := chase_path.duplicate()
    for i in range(chase_path.size()):
      var before := base_path[maxi(0, i - 1)]
      var after := base_path[mini(base_path.size() - 1, i + 1)]
      var direction := (after - before).normalized()
      var side := Vector3(-direction.z, 0, direction.x)
      var passed: float = (chase_path[i] - game.cart.global_position).dot((destination - game.cart.global_position).normalized())
      var lateral := sqrt(maxf(0.0, approach_offset * approach_offset - passed * passed))
      chase_path[i] += side * signf(approach_offset) * lateral
    chase_path.append(destination)
  path_index = 0
  if chase_path.size() > 1 and body.global_position.distance_to(chase_path[0]) < 0.65:
    path_index = 1
  path_distance = Navigator.length(chase_path)

func capture() -> void:
  if state != "chasing":
    return
  golem.set_chasing(false)
  _set_state("braking")
  game._set_status("Хранитель догнал вагонетку. Плавная остановка… Приготовьтесь вспомнить порядок кристаллов.")

func _prepare_approach() -> void:
  approach_target = _viewer_front_position()
  approach_offset = 1.9
  approach_attempt = 0
  golem.play_state("walk")
  _set_state("approaching")
  _repath(approach_target)

func _viewer_front_position() -> Vector3:
  var forward: Vector3 = -game.get_view_camera().global_basis.z
  forward.y = 0
  if forward.length_squared() < 0.0001:
    forward = Vector3.UP.cross(game.get_view_camera().global_basis.x)
    forward.y = 0
  forward = forward.normalized()
  var clearance := CapsuleShape3D.new()
  clearance.radius = 1.05
  clearance.height = 2.75
  var query := PhysicsShapeQueryParameters3D.new()
  query.shape = clearance
  query.collision_mask = 2 | 16
  for angle in [0.0, -0.26, 0.26, -0.52, 0.52, -0.78, 0.78]:
    var direction := forward.rotated(Vector3.UP, angle)
    for gap in [1.8, 1.5, 1.2, 1.0]:
      var candidate: Vector3 = game.cart.global_position + direction * gap
      query.transform = Transform3D(Basis.IDENTITY, candidate + Vector3.UP * 1.4)
      if get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty():
        var ray := PhysicsRayQueryParameters3D.create(game.cart.global_position + Vector3.UP * 1.4, candidate + Vector3.UP * 1.4, 2 | 16)
        if get_world_3d().direct_space_state.intersect_ray(ray).is_empty():
          return candidate
  # A final short stand-off remains inside the cart's current open corridor.
  return game.cart.global_position + forward * 0.8

func begin_trial() -> void:
  golem.set_chasing(false)
  golem.play_state("trial")
  var palette: Array = []
  for id in game.layout.ore:
    var ore: Array = game.layout.ore[id]
    palette.append({"id": id, "name": ore[0], "color": ore[2]})
  memory.start_trial(palette)
  _set_state("trial")
  _show_options()
  game._set_status("Наведите контроллер на кристалл с ответом и нажмите курок." if game.xr_active else "Испытание памяти: 1–5 / ЛКМ — выбрать, E / Пробел — передать.")

func _show_options() -> void:
  _clear_choices()
  game.pickaxe.hide()
  trial_root = Node3D.new()
  trial_root.name = "MemoryTrial"
  add_child(trial_root)
  var camera: Camera3D = game.get_view_camera()
  var forward := -camera.global_basis.z
  forward.y = 0
  forward = forward.normalized()
  trial_root.global_position = camera.global_position + forward * 1.15 - Vector3.UP * 0.25
  trial_root.rotation.y = atan2(-forward.x, -forward.z)
  trial_label = _label("", Vector3(0, 0.85, 0), 0.0018)
  trial_root.add_child(trial_label)
  var options: Array = memory.options()
  for i in range(options.size()):
    var choice := Node3D.new()
    choice.name = "Choice_%d" % (i + 1)
    choice.set_meta("guardian_choice", i)
    choice.position = Vector3((i - 2) * 0.37, 0, 0)
    trial_root.add_child(choice)
    game._crystal_mesh(choice, Vector3.ZERO, 0.12, 0.36, options[i].color)
    choice.get_child(0).material_override.no_depth_test = true
    var collision := Area3D.new()
    collision.collision_layer = 4
    collision.collision_mask = 0
    var shape := CollisionShape3D.new()
    var sphere := SphereShape3D.new()
    sphere.radius = 0.18
    shape.shape = sphere
    shape.position.y = 0.18
    collision.add_child(shape)
    choice.add_child(collision)
    var caption := _label("%d\n%s" % [i + 1, options[i].name], Vector3(0, -0.13, 0), 0.0011)
    caption.width = 260
    caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    caption.no_depth_test = true
    choice.add_child(caption)
    choices.append(choice)
  selected_choice = 0
  select_choice(0)
  if game.xr_active:
    game.xr_rig.set_trial_targets(choices)
    game.xr_rig.set_delivery_target(offering)
  _update_trial_label()

func select_choice(index: int) -> void:
  if state != "trial" or transferring or index < 0 or index >= choices.size():
    return
  selected_choice = index
  for i in range(choices.size()):
    choices[i].scale = Vector3.ONE * (1.2 if i == index else 1.0)

func submit_answer(index: int) -> void:
  if state != "trial" or transferring:
    return
  var offered: Node3D = choices[index] if index >= 0 and index < choices.size() else null
  if not memory.answer(index):
    fail("Неверный кристалл")
    return
  if game.xr_active:
    game.xr_rig.set_trial_targets([])
  transferring = true
  transfer_clock = 0.55
  if is_instance_valid(offered):
    create_tween().tween_property(offered, "global_position", offering.global_position, 0.45)
  if memory.completed:
    reward()

func reward() -> void:
  has_rune = true
  _set_state("reward")
  tension.stop()
  _clear_choices()
  game.pickaxe.show()
  var rune := Node3D.new()
  rune.name = "ProtectiveRune"
  game.get_view_camera().add_child(rune)
  rune.position = Vector3(-0.29, -0.18, -0.65)
  var ring := MeshInstance3D.new()
  var mesh := TorusMesh.new()
  mesh.inner_radius = 0.035
  mesh.outer_radius = 0.055
  mesh.rings = 12
  mesh.ring_segments = 8
  ring.mesh = mesh
  ring.rotation.x = PI * 0.5
  ring.material_override = game._mat(Color("87edce"), 0.1, true)
  rune.add_child(ring)
  rune.add_child(_label("ᚱ", Vector3(0, 0, 0.01), 0.0015))
  game._set_status("Все три ответа верны. Хранитель дарит защитную руну и возвращает ваши кристаллы.")

func fail(reason: String) -> void:
  if state in ["attacking", "defeat", "banished", "escaped"]:
    return
  _clear_choices()
  tension.stop()
  golem.set_chasing(false)
  golem.play_state("attack")
  game.finished = true
  defeat_label.text = "ПОРАЖЕНИЕ\n%s\nR — начать заново" % reason
  vr_defeat.text = "ПОРАЖЕНИЕ\n%s\nA справа или X слева — начать заново" % reason
  _set_state("attacking")

func escape() -> void:
  _clear_choices()
  _restore_lights()
  tension.stop()
  golem.set_footsteps_enabled(false)
  body.hide()
  _set_state("escaped")

func blocks_controls() -> bool:
  return state in ["braking", "approaching", "trial", "reward", "banishing", "attacking", "defeat"]

func freezes_cart() -> bool:
  return blocks_controls() and state != "braking"

func handle_key(event: InputEventKey) -> bool:
  if state != "trial":
    return blocks_controls() and event.keycode != KEY_R
  if event.keycode >= KEY_1 and event.keycode <= KEY_5:
    select_choice(event.keycode - KEY_1)
  elif event.keycode in [KEY_E, KEY_SPACE]:
    submit_answer(selected_choice)
  return event.keycode != KEY_R

func select_with_mouse(position: Vector2) -> void:
  mouse_position = position
  pending_mouse = true

func _perform_mouse_pick(position: Vector2) -> void:
  if state != "trial" or transferring:
    return
  var camera: Camera3D = game.get_view_camera()
  var origin := camera.project_ray_origin(position)
  var query := PhysicsRayQueryParameters3D.create(origin, origin + camera.project_ray_normal(position) * 8, 4)
  query.collide_with_areas = true
  var hit := get_world_3d().direct_space_state.intersect_ray(query)
  if not hit.is_empty():
    var node: Node = hit.collider
    while node != null:
      if node.has_meta("guardian_choice"):
        select_choice(node.get_meta("guardian_choice"))
        break
      node = node.get_parent()

func _clear_choices() -> void:
  if game != null and game.xr_active:
    game.xr_rig.set_trial_targets([])
  choices.clear()
  if is_instance_valid(trial_root):
    trial_root.queue_free()
  trial_root = null

func _update_trial_label() -> void:
  if is_instance_valid(trial_label) and not memory.completed:
    var instructions := "Наведите контроллер и нажмите курок" if game.xr_active else "Выберите и передайте"
    trial_label.text = "ХРАНИТЕЛЬ ШАХТЫ · %d / 3\nОтдай кристалл, добытый %d-м\nОсталось %.0f с\n%s" % [memory.current_round + 1, memory.ordinal(), ceilf(memory.time_remaining), instructions]

func _make_fade() -> void:
  var layer := CanvasLayer.new()
  layer.layer = 100
  add_child(layer)
  fade = ColorRect.new()
  fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
  fade.color = Color(0, 0, 0, 0)
  fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
  layer.add_child(fade)
  defeat_label = Label.new()
  defeat_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
  defeat_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
  defeat_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
  defeat_label.add_theme_font_size_override("font_size", 30)
  defeat_label.hide()
  layer.add_child(defeat_label)
  vr_fade = MeshInstance3D.new()
  var quad := QuadMesh.new()
  quad.size = Vector2(2, 2)
  vr_fade.mesh = quad
  var material := StandardMaterial3D.new()
  material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
  material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
  material.no_depth_test = true
  material.render_priority = 100
  material.albedo_color = Color(0, 0, 0, 0)
  vr_fade.material_override = material
  vr_fade.position.z = -0.15
  game.get_view_camera().add_child(vr_fade)
  vr_defeat = _label("", Vector3(0, 0, -0.35), 0.0005)
  vr_defeat.no_depth_test = true
  vr_defeat.render_priority = 127
  vr_defeat.hide()
  game.get_view_camera().add_child(vr_defeat)

func _fade_to(opacity: float) -> void:
  fade.color.a = opacity
  vr_fade.material_override.albedo_color.a = opacity

func set_safety_occlusion(opacity: float) -> void:
  if state not in ["attacking", "defeat"]:
    _fade_to(opacity)

func _motion_near_player(from: Vector3, to: Vector3, radius: float) -> bool:
  var a := Vector2(from.x, from.z)
  var b := Vector2(to.x, to.z)
  var cart_position: Vector3 = game.cart.global_position
  var player := Vector2(cart_position.x, cart_position.z)
  if Geometry2D.get_closest_point_to_segment(player, a, b).distance_to(player) < radius:
    return true
  # The tracked headset may be leaned away from the rail centre. This is
  # an exclusion trigger only: it never pushes or repositions the HMD.
  var head: Vector3 = game.get_view_camera().global_position
  var head_xz := Vector2(head.x, head.z)
  return Geometry2D.get_closest_point_to_segment(head_xz, a, b).distance_to(head_xz) < minf(radius, 1.1)

func _capture_radius() -> float:
  if not game.moving or game.travel_points.size() < 2:
    return capture_distance
  var direction: Vector3 = game.travel_points[game.travel_segment + 1] - game.travel_points[game.travel_segment]
  var toward: Vector3 = body.global_position - game.cart.global_position
  if game.speed < 0.0:
    direction = -direction
  direction.y = 0
  toward.y = 0
  if direction.normalized().dot(toward.normalized()) > 0.25:
    # A player returning toward the golem needs braking room as well as
    # the exclusion radius; a fixed 3.5 m catch alone is too late at cruise.
    return maxf(capture_distance, game.speed * game.speed / (2.0 * game.ACCELERATION) + 2.2)
  return capture_distance

func _restore_lights() -> void:
  for i in range(lights.size()):
    lights[i].light_energy = light_energy[i]

func _update_culling() -> void:
  var viewer: Vector3 = game.get_view_camera().global_position
  for entry in scenery:
    entry.node.visible = entry.enabled and viewer.distance_to(entry.center) < scenery_visibility_distance + entry.radius
  for light in lights:
    light.visible = viewer.distance_to(light.global_position) < scenery_visibility_distance + light.omni_range

func _label(text: String, position_value: Vector3, pixels: float) -> Label3D:
  var label := Label3D.new()
  label.text = text
  label.position = position_value
  label.font_size = 40
  label.pixel_size = pixels
  label.outline_size = 8
  label.outline_modulate = Color("10191e")
  label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
  return label

func _yaw_to(direction: Vector3) -> float:
  return atan2(direction.x, direction.z)

func _set_state(value: String) -> void:
  state = value
  state_elapsed = 0.0
  state_changed.emit(value)

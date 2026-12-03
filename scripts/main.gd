extends Node3D

const Layout = preload("res://scripts/mine_layout.gd")
const Navigator = preload("res://scripts/rail_navigator.gd")
const Builder = preload("res://scripts/mine_builder.gd")
const PICKAXE_MODEL = preload("res://assets/creative_trio/pickaxe.glb")
const SPEED := 2.8
const ACCELERATION := 1.2
const SWITCH_WINDOW := 12.0
const SWITCH_LOCK := 2.0
const STRAIGHT_ANGLE := 0.6
const TURN_SPEED := 1.8
const CART_HALF_EXTENTS := Vector3(0.88, 1.0, 1.16)
const CART_SWEEP_CENTER := Vector3.UP * 1.20
const ORE_SCALE := 0.34
const ORE_RADIUS := 0.42
const ORE_HEIGHT := 1.35
const STRIKES_TO_BREAK := 3
const PICK_REST := Vector3(0.56, -0.35, -0.9)
const PICK_REST_ROTATION := Vector3(-25, -15, -25)

@export_group("VR Mining")
@export_range(0.10, 2.0) var strike_speed := 0.40
@export_range(0.015, 0.12) var pick_head_radius := 0.055
@export_range(0.10, 0.45) var strike_interval := 0.20
@export_group("VR Levers")
@export_range(0.08, 0.30) var lever_grab_radius := 0.19
@export_range(0.08, 0.32) var lever_stroke_length := 0.17
@export_group("VR Steering")
@export_range(0.10, 1.0) var turn_dwell := 0.32
@export_range(0.40, 2.0) var reverse_dwell := 0.90
@export_range(10.0, 55.0) var gaze_cone_degrees := 33.0
@export_range(10.0, 45.0) var rear_cone_degrees := 28.0

var intro_open := false
var previous_pick_tips := PackedVector3Array()
var pick_tips: Array[Marker3D] = []
var ore_damage := {}
var pick_head_in_ore := false
var ore_planes: Array[Plane] = []
var impact_audio: AudioStreamPlayer3D
var gaze_candidate := -1
var gaze_clock := 0.0
var rear_clock := 0.0
var rear_armed := true
var reverse_pending := false
var reverse_speed := 0.0
var last_strike_usec := 0

var layout: Dictionary
var neighbors := {}
var current_node := 0
var selected_index := 0
var target_node := -1
var junction_routes := {}
var queued_route := -1
var queued_turn := 0.0
var junction_heading := 0.0
var exit_distances := {}
var moving := false
var travel_points := PackedVector3Array()
var travel_distances := PackedFloat32Array()
var travel_length := 1.0
var travel_distance := 0.0
var travel_segment := 0
var speed := 0.0
var requested_speed := SPEED
var total_distance := 0.0
var elapsed := 0.0
var crystals := 0
var crystal_goal := 5
var donated_crystal := ""
var remaining := {}
var visited := {}
var cart: Node3D
var camera: Camera3D
var pickaxe: Node3D
var pick_tween: Tween
var hud: Label
var info: Label
var status: Label
var ore_nodes := {}
var finished := false
var lamp: OmniLight3D
var marker: MeshInstance3D
var mat_dark: StandardMaterial3D
var mat_wood: StandardMaterial3D
var mat_metal: StandardMaterial3D
var mat_gold: StandardMaterial3D
var guardian: Node3D
var xr_rig: XROrigin3D
var xr_active := false
var xr_hud: Label3D
var inventory: RichTextLabel
var hud_panel: PanelContainer
var desktop_menu: VBoxContainer
var desktop_menu_button: Button
var desktop_resume: Button
var xr_menu: Node3D
var cart_controls: Node3D
var support_bodies: Array[StaticBody3D] = []
var safety_opacity := 0.0

func _ready() -> void:
  crystal_goal = int(ProjectSettings.get_setting("gameplay/crystal_goal", 5))
  layout = Layout.build()
  current_node = layout.entrance
  for id in layout.points:
    neighbors[id] = []
  for edge in layout.edges:
    neighbors[edge[0]].append(edge[1])
    neighbors[edge[1]].append(edge[0])
  for id in layout.ore:
    remaining[id] = layout.ore[id][1]
  mat_dark = _mat(Color("1d2025"))
  mat_wood = _mat(Color("594533"))
  mat_metal = _mat(Color("74808a"), 0.55)
  mat_gold = _mat(Color("c89850"), 0.3)
  _make_environment()
  var builder := Builder.new()
  builder.load_library()
  if not has_node("ModularMine"):
    add_child(builder.build(layout))
  support_bodies = Builder.ensure_support_collisions($ModularMine)
  mat_wood = builder.meshes["Wood"].surface_get_material(0).duplicate()
  mat_wood.albedo_color = Color("7b6b58")
  _make_cart()
  _make_ore()
  _make_ui()
  marker = MeshInstance3D.new()
  marker.name = "SelectedTrackMarker"
  var arrow := PrismMesh.new()
  arrow.size = Vector3(0.5, 0.06, 0.85)
  marker.mesh = arrow
  marker.material_override = _mat(Color("f8c47c"), 0.1, true)
  add_child(marker)
  _make_xr_rig()
  if xr_active:
    _place_reachable_ore()
  guardian = $GuardianEncounter
  guardian.configure(self)
  _arrive()
  if DisplayServer.get_name() != "headless":
    _begin_intro()

func _process(delta: float) -> void:
  if get_tree().paused:
    return
  if is_instance_valid(guardian):
    guardian.advance(delta)
  if not finished:
    elapsed += delta
  if xr_active and xr_rig.physical_interactions:
    if guardian.blocks_controls() or finished:
      reverse_pending = false
      _clear_gaze()
    else:
      _update_gaze(-get_view_camera().global_basis.z, delta)
      if reverse_pending and speed <= 0.01:
        _reverse_route()
  if moving and not guardian.freezes_cart():
    if speed > 0.01:
      var look_distance := minf(travel_length, travel_distance + speed * speed / (2.0 * ACCELERATION) + 0.25)
      var look_segment := travel_segment
      while look_segment < travel_points.size() - 2 and travel_distances[look_segment + 1] < look_distance:
        look_segment += 1
      var look_fraction := clampf((look_distance - travel_distances[look_segment]) / (travel_distances[look_segment + 1] - travel_distances[look_segment]), 0, 1)
      var look_position := travel_points[look_segment].lerp(travel_points[look_segment + 1], look_fraction)
      var look_direction := travel_points[look_segment + 1] - travel_points[look_segment]
      var look_pose := global_transform * Transform3D(Basis(Vector3.UP, atan2(-look_direction.x, -look_direction.z)), look_position)
      if _support_sweep(cart.global_transform, look_pose, CART_HALF_EXTENTS, CART_SWEEP_CENTER):
        requested_speed = 0.0
        _set_status("Впереди крепь: плавное торможение перед препятствием.")
    var braking_speed := SPEED
    if junction_routes.is_empty():
      braking_speed = sqrt(maxf(0.0, 2.0 * ACCELERATION * (travel_length - travel_distance)))
    elif absf(queued_turn) >= STRAIGHT_ANGLE:
      braking_speed = sqrt(TURN_SPEED * TURN_SPEED + 2.0 * ACCELERATION * (travel_length - travel_distance))
    if guardian.state == "braking":
      braking_speed = 0.0
    speed = move_toward(speed, minf(requested_speed, braking_speed), ACCELERATION * delta)
    var step := minf(speed * delta, travel_length - travel_distance)
    var next_distance := travel_distance + step
    var next_segment := travel_segment
    while next_segment < travel_points.size() - 2 and travel_distances[next_segment + 1] < next_distance:
      next_segment += 1
    var segment_length := travel_distances[next_segment + 1] - travel_distances[next_segment]
    var fraction := clampf((next_distance - travel_distances[next_segment]) / segment_length, 0, 1)
    var next_position := travel_points[next_segment].lerp(travel_points[next_segment + 1], fraction)
    var ahead := (travel_points[next_segment + 1] - travel_points[next_segment]).normalized()
    var heading := _track_yaw(ahead)
    if queued_route >= 0:
      var turn_weight := (1.0 - smoothstep(0.0, SWITCH_LOCK, travel_length - next_distance)) * 0.5
      heading += queued_turn * turn_weight
    var next_yaw := lerp_angle(cart.rotation.y, heading, 1.0 - exp(-delta * 3.0))
    var next_pose := global_transform * Transform3D(Basis(Vector3.UP, next_yaw), next_position)
    var view := get_view_camera()
    var next_head := next_pose * cart.global_transform.affine_inverse() * view.global_transform
    if xr_active and xr_rig.comfort_keep_world_heading:
      next_head = view.global_transform
      next_head.origin += next_pose * xr_rig.SEAT - cart.to_global(xr_rig.SEAT)
    if _support_sweep(cart.global_transform, next_pose, CART_HALF_EXTENTS, CART_SWEEP_CENTER) or _support_sweep(view.global_transform, next_head, Vector3.ONE * 0.2):
      speed = 0.0
      requested_speed = 0.0
      _set_status("Крепь перекрывает проезд. Вагонетка остановлена; отведите голову от балки перед продолжением.")
    else:
      travel_distance = next_distance
      total_distance += step
      travel_segment = next_segment
      cart.position = next_position
      cart.rotation.y = next_yaw
    if travel_length - travel_distance <= 0.001 and guardian.state != "braking" and not reverse_pending:
      current_node = target_node
      if queued_route >= 0:
        visited[current_node] = true
        _start_route(queued_route)
      else:
        moving = false
        speed = 0.0
        _arrive()
  marker.visible = not moving and not finished and not guardian.blocks_controls()
  if xr_active and xr_rig.physical_interactions and moving and queued_route >= 0 and not reverse_pending and not guardian.blocks_controls() and travel_length - travel_distance <= SWITCH_WINDOW:
    var branch := _route_between(target_node, queued_route)
    var waypoint := mini(6, branch.size() - 2)
    marker.position = branch[waypoint] + Vector3.UP * 0.34
    marker.rotation.y = _track_yaw(branch[waypoint + 1] - branch[waypoint])
    marker.show()
  var head := get_view_camera().global_transform
  safety_opacity = move_toward(safety_opacity, 1.0 if _support_sweep(head, head, Vector3.ONE * 0.16) else 0.0, delta * 3.0)
  guardian.set_safety_occlusion(safety_opacity)
  _update_ui()

func _unhandled_key_input(event: InputEvent) -> void:
  if not event is InputEventKey or not event.pressed or event.echo:
    return
  if guardian.handle_key(event):
    return
  if event.is_action_pressed("cart_accelerate"):
    _adjust_speed(1)
    return
  if event.is_action_pressed("cart_decelerate"):
    _adjust_speed(-1)
    return
  if event.is_action_pressed("cart_brake"):
    _adjust_speed(-4)
    return
  match event.keycode:
    KEY_A, KEY_LEFT:
      _select_route(-1)
    KEY_D, KEY_RIGHT:
      _select_route(1)
    KEY_Q:
      _select_route(0)
    KEY_E, KEY_SPACE:
      if not moving and not finished:
        _mine()
    KEY_R:
      get_tree().reload_current_scene()
    KEY_F:
      if not xr_active:
        camera.rotation = Vector3.ZERO

func _unhandled_input(event: InputEvent) -> void:
  if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
    guardian.select_with_mouse(event.position)
  if not xr_active and event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
    camera.rotation.y = clampf(camera.rotation.y - event.relative.x * 0.003, -PI * 0.85, PI * 0.85)
    camera.rotation.x = clampf(camera.rotation.x - event.relative.y * 0.003, -0.65, 0.65)

func _options() -> Array:
  var choices: Array = neighbors[current_node].duplicate()
  choices.sort_custom(func(a: int, b: int) -> bool: return _relative_angle(a) < _relative_angle(b))
  return choices

func _route_to(id: int) -> PackedVector3Array:
  return _route_between(current_node, id)

func _route_between(from: int, to: int) -> PackedVector3Array:
  var route: PackedVector3Array = layout.routes[Layout.edge_key(from, to)].duplicate()
  if from > to:
    route.reverse()
  return route

func _relative_angle(id: int) -> float:
  var route := _route_to(id)
  var direction := route[mini(5, route.size() - 1)] - route[0]
  return wrapf(cart.rotation.y - _track_yaw(direction), -PI, PI)

func _track_yaw(direction: Vector3) -> float:
  return atan2(-direction.x, -direction.z)

func _switch_direction(angle: float) -> int:
  return 0 if absf(angle) < STRAIGHT_ANGLE else int(signf(angle))

func _select_route(direction: int) -> void:
  if finished or guardian.blocks_controls():
    return
  if moving:
    var distance := travel_length - travel_distance
    if distance <= SWITCH_WINDOW and distance > SWITCH_LOCK and junction_routes.has(direction):
      _queue_route(junction_routes[direction])
    return
  var choices := _options()
  if direction == 0:
    for i in range(choices.size()):
      if absf(_relative_angle(choices[i])) < STRAIGHT_ANGLE:
        selected_index = i
        break
  elif not choices.is_empty():
    selected_index = posmod(selected_index + direction, choices.size())
  _update_marker()

func _plan_junction() -> void:
  junction_routes.clear()
  queued_route = -1
  queued_turn = 0.0
  if target_node == layout.entrance or target_node == layout.exit or target_node in layout.ore:
    return
  junction_heading = _track_yaw(travel_points[-1] - travel_points[-2])
  var angles := {}
  var best_score := INF
  for next in neighbors[target_node]:
    if next == current_node:
      continue
    var route := _route_between(target_node, next)
    var angle := wrapf(junction_heading - _track_yaw(route[1] - route[0]), -PI, PI)
    var direction := _switch_direction(angle)
    if not angles.has(direction) or absf(angle) < angles[direction]:
      angles[direction] = absf(angle)
      junction_routes[direction] = next
    # Prefer straight, then a through tunnel when the track ends at a T.
    var score := absf(angle) + (TAU if direction != 0 and next in layout.ore else 0.0)
    if not exit_distances.is_empty():
      score = Navigator.length(route) + exit_distances[next]
    if score < best_score or (is_equal_approx(score, best_score) and next < queued_route):
      best_score = score
      _queue_route(next)

func _queue_route(destination: int) -> void:
  var route := _route_between(target_node, destination)
  queued_route = destination
  queued_turn = wrapf(_track_yaw(route[1] - route[0]) - junction_heading, -PI, PI)

func _plan_escape() -> void:
  for id in layout.points:
    exit_distances[id] = Navigator.length(guardian.navigator.find_path(layout.points[id], layout.points[layout.exit]))
  if moving and travel_length - travel_distance > SWITCH_LOCK:
    _plan_junction()

func _junction_hint() -> String:
  var labels := PackedStringArray()
  for direction in [-1, 0, 1]:
    if junction_routes.has(direction):
      var label: String = {-1: "←", 0: "↑", 1: "→"}[direction]
      var route: int = junction_routes[direction]
      if route in layout.ore:
        label += " " + layout.ore[route][0]
      labels.append("[%s]" % label if route == queued_route else label)
  if travel_length - travel_distance <= SWITCH_LOCK:
    return "Путь выбран · " + "  ".join(labels)
  return ("Направление" if xr_active else "A ← / Q ↑ / D →") + "   " + "  ".join(labels)

func _direction_name(id: int) -> String:
  var angle := _relative_angle(id)
  if absf(angle) > 2.3:
    return "↶ НАЗАД"
  if absf(angle) < STRAIGHT_ANGLE:
    return "↑ ПРЯМО"
  return "← НАЛЕВО" if angle < 0 else "НАПРАВО →"

func _depart() -> void:
  if finished or guardian.blocks_controls():
    return
  if xr_active and xr_rig.physical_interactions and remaining[layout.entrance] > 0:
    return
  if moving:
    requested_speed = SPEED
    return
  var choices := _options()
  if choices.is_empty():
    return
  speed = 0.0
  requested_speed = SPEED
  moving = true
  marker.visible = false
  _start_route(choices[selected_index])
  _set_status(_ride_controls())

func _start_route(destination: int) -> void:
  target_node = destination
  travel_points = _route_to(target_node)
  travel_distances = PackedFloat32Array([0.0])
  travel_length = 0.0
  for i in range(1, travel_points.size()):
    travel_length += travel_points[i - 1].distance_to(travel_points[i])
    travel_distances.append(travel_length)
  travel_distance = 0.0
  travel_segment = 0
  _plan_junction()

func _ride_controls() -> String:
  if xr_active:
    return "Смотрите в нужный тоннель"
  return "W / S — скорость · B — стоп · A / Q / D — путь · E — добыть"

func _adjust_speed(step: int) -> void:
  if finished or guardian.blocks_controls():
    return
  if not moving:
    if step > 0:
      _depart()
    return
  requested_speed = clampf(requested_speed + step * (SPEED / 4.0), 0.0, SPEED)

func _apply_lever_drive() -> void:
  if reverse_pending:
    return
  if moving:
    _adjust_speed(1)
  else:
    _depart()
    if moving:
      requested_speed = SPEED / 4.0

func _apply_lever_brake(amount: float) -> void:
  if not finished and moving and not guardian.blocks_controls():
    requested_speed = minf(requested_speed, SPEED * (1.0 - amount))

func _support_sweep(from: Transform3D, to: Transform3D, half_size: Vector3, center := Vector3.ZERO) -> bool:
  var start := from * center
  var end := to * center
  for body in support_bodies:
    if not is_instance_valid(body):
      continue
    var shape: CollisionShape3D = body.get_child(0)
    var radius: float = body.get_meta("sweep_radius", 0.0)
    if radius == 0.0:
      radius = (shape.shape.size * shape.global_basis.get_scale()).length() * 0.5
      body.set_meta("sweep_radius", radius)
    var reach := radius + half_size.length() + start.distance_to(end) + 0.02
    if shape.global_position.distance_squared_to(start) > reach * reach:
      continue
    var inverse := shape.global_transform.affine_inverse()
    var from_basis := inverse.basis * from.basis
    var to_basis := inverse.basis * to.basis
    var extent_a := from_basis.x.abs() * half_size.x + from_basis.y.abs() * half_size.y + from_basis.z.abs() * half_size.z
    var extent_b := to_basis.x.abs() * half_size.x + to_basis.y.abs() * half_size.y + to_basis.z.abs() * half_size.z
    var extent := extent_a.max(extent_b) + Vector3.ONE * 0.01
    var size: Vector3 = shape.shape.size
    var bounds := AABB(-size * 0.5 - extent, size + extent * 2.0)
    var a: Vector3 = inverse * start
    var b: Vector3 = inverse * end
    if bounds.has_point(a) or bounds.has_point(b) or bounds.intersects_segment(a, b) != null:
      return true
  return false

func _arrive() -> void:
  cart.position = layout.points[current_node]
  previous_pick_tips.clear()
  _clear_gaze()
  pick_head_in_ore = false
  visited[current_node] = true
  var choices := _options()
  selected_index = 0
  var smallest_angle := INF
  for i in range(choices.size()):
    var angle := absf(_relative_angle(choices[i]))
    if not exit_distances.is_empty():
      angle = Navigator.length(_route_to(choices[i])) + exit_distances[choices[i]]
    if angle < smallest_angle:
      smallest_angle = angle
      selected_index = i
  if current_node == layout.exit:
    if crystals >= crystal_goal and guardian.exit_unlocked():
      finished = true
      guardian.escape()
      var restart := "Новая поездка доступна в меню" if xr_active else "R — новая поездка"
      _set_status("ВЫ ПОКИНУЛИ ШАХТУ! Добыто %d кристаллов · путь %.0f м\n%s" % [crystals, total_distance, restart])
    elif crystals >= crystal_goal:
      _set_status("Выход найден. Завершите финальную встречу с Хранителем.")
    else:
      _set_status("Вы нашли выход! Для подъёма нужно ещё %d кристаллов. Можно вернуться в штольни." % (crystal_goal - crystals))
  elif current_node in layout.ore:
    var mine := "кирка / B / Y" if xr_active else "E / Пробел"
    var depart := "рычаг «Ход»" if xr_active else "W"
    if remaining[current_node] > 0:
      _set_status("%s · %d / %d удара · %s — ударить · %s — ехать" % [
        layout.ore[current_node][0], ore_damage.get(current_node, 0), STRIKES_TO_BREAK, mine, depart])
    else:
      _set_status("Кристалл собран · %s — ехать" % depart)
  else:
    _set_status(_ride_controls())
  _update_marker()

func _update_marker() -> void:
  marker.visible = not moving and not finished
  var choices := _options()
  if choices.is_empty():
    return
  var route := _route_to(choices[selected_index])
  var direction := (route[mini(6, route.size() - 1)] - route[0]).normalized()
  marker.position = cart.position + direction * 2.15 + Vector3.UP * 0.34
  marker.rotation.y = atan2(-direction.x, -direction.z)

func _mine() -> void:
  if not _can_mine():
    return
  var crystal := _active_crystal()
  if crystal == null:
    _set_status("Здесь нет доступного кристалла. " + _ride_controls())
    return
  if pick_tween and pick_tween.is_running():
    return
  # The keyboard swing is aimed at the active deposit. Resolve the hit when
  # the visible head reaches it, and cancel it if the cart has left.
  var head := pick_tips[3]
  var contact := crystal.to_global(Vector3.UP * ORE_HEIGHT * 0.69)
  var start := head.global_position
  var impact_position := pickaxe.position + camera.to_local(contact) - camera.to_local(start)
  pick_tween = create_tween().set_trans(Tween.TRANS_SINE)
  pick_tween.tween_property(pickaxe, "position", impact_position, 0.14)
  pick_tween.tween_callback(func():
    if _can_mine() and crystal == _active_crystal() and _ore_contact(crystal, start, head.global_position, 0.0):
      _hit_ore(crystal)
  )
  pick_tween.tween_property(pickaxe, "position", PICK_REST, 0.25)

func _can_mine() -> bool:
  return not get_tree().paused and not moving and not finished and not guardian.blocks_controls()

func _active_crystal() -> Node3D:
  var count: int = remaining.get(current_node, 0)
  return ore_nodes[current_node].get_child(count - 1) if count > 0 else null

func _hit_ore(crystal: Node3D) -> void:
  var damage: int = ore_damage.get(current_node, 0) + 1
  if is_instance_valid(impact_audio):
    impact_audio.global_position = crystal.global_position
    impact_audio.pitch_scale = 1.0 + damage * 0.12
    impact_audio.play()
    var controller: XRController3D = xr_rig.get_tool_hand()
    if controller.get_is_active():
      controller.trigger_haptic_pulse("haptic", 0.0, 0.55, 0.075, 0.0)
  if damage < STRIKES_TO_BREAK:
    ore_damage[current_node] = damage
    var mesh: MeshInstance3D = crystal.get_child(0)
    mesh.material_override.emission_energy_multiplier = 0.25 + damage * 0.65
    _set_status("%s · %d / %d удара" % [layout.ore[current_node][0], damage, STRIKES_TO_BREAK])
    return
  ore_damage.erase(current_node)
  crystal.hide()
  remaining[current_node] -= 1
  crystals += 1
  guardian.record_crystal(current_node)
  if current_node == layout.entrance:
    _set_status("Первый кристалл собран. Цель: %d кристаллов. %s" % [crystal_goal, _ride_controls()])
    return
  _set_status("+1 %s · %d / %d. %s" % [layout.ore[current_node][0], crystals, crystal_goal, "Теперь найдите дальний выход!" if crystals >= crystal_goal else "Исследуйте другие забои."])

func _make_environment() -> void:
  var world := WorldEnvironment.new()
  world.name = "MineAtmosphere"
  var env := Environment.new()
  env.background_mode = Environment.BG_COLOR
  env.background_color = Color("080b10")
  env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
  env.ambient_light_color = Color("93a6b7")
  env.ambient_light_energy = 0.38
  env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
  env.fog_enabled = true
  env.fog_light_color = Color("151b22")
  env.fog_density = 0.012
  world.environment = env
  add_child(world)

func _make_ore() -> void:
  for id in layout.ore:
    var cell: Vector2i = layout.station_cells[id]
    var neighbor: Vector2i = layout.cells[cell][0]
    var into_wall := (Layout.world(cell) - Layout.world(neighbor)).normalized()
    var deposit := Node3D.new()
    deposit.name = "Deposit_%d" % id
    deposit.position = layout.points[id] + into_wall * 2.0
    if id == layout.entrance:
      into_wall = Vector3.FORWARD
      deposit.position = layout.points[id] + Vector3(1.6, 0, -2.0)
    deposit.rotation.y = atan2(-into_wall.x, -into_wall.z)
    add_child(deposit)
    ore_nodes[id] = deposit
    var color: Color = layout.ore[id][2]
    for i in range(int(layout.ore[id][1])):
      var crystal := Node3D.new()
      crystal.name = "Crystal_%d" % i
      crystal.position = Vector3(0, 0.9, 0)
      deposit.add_child(crystal)
      _crystal_mesh(crystal, Vector3.ZERO, ORE_RADIUS, ORE_HEIGHT, color, ore_planes.is_empty())
    var light := OmniLight3D.new()
    light.name = "OreLight_%d" % id
    light.position = deposit.position + Vector3.UP * 1.4 - into_wall
    light.light_color = color
    light.light_energy = 2.2
    light.omni_range = 12.0
    add_child(light)

func _make_ui() -> void:
  var layer := CanvasLayer.new()
  layer.name = "DesktopHUD"
  layer.process_mode = Node.PROCESS_MODE_ALWAYS
  add_child(layer)
  var panel := PanelContainer.new()
  hud_panel = panel
  panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
  panel.offset_top = -178
  panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
  var style := StyleBoxFlat.new()
  style.bg_color = Color(0.025, 0.035, 0.045, 0.9)
  style.border_color = Color("b48a51")
  style.border_width_top = 2
  style.content_margin_top = 10
  style.content_margin_left = 20
  style.content_margin_right = 20
  panel.add_theme_stylebox_override("panel", style)
  layer.add_child(panel)
  var stack := VBoxContainer.new()
  stack.add_theme_constant_override("separation", 7)
  panel.add_child(stack)
  hud = Label.new()
  hud.add_theme_color_override("font_color", Color("e9c896"))
  hud.add_theme_font_size_override("font_size", 20)
  stack.add_child(hud)
  inventory = RichTextLabel.new()
  inventory.bbcode_enabled = true
  inventory.fit_content = true
  inventory.scroll_active = false
  inventory.add_theme_font_size_override("normal_font_size", 13)
  inventory.mouse_filter = Control.MOUSE_FILTER_IGNORE
  stack.add_child(inventory)
  info = Label.new()
  info.add_theme_font_size_override("font_size", 16)
  info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
  stack.add_child(info)
  status = Label.new()
  status.add_theme_color_override("font_color", Color("b9c9cd"))
  status.add_theme_font_size_override("font_size", 15)
  status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
  stack.add_child(status)
  var legend := Label.new()
  legend.text = "W / ↑ — быстрее   S / ↓ — медленнее   B — стоп   A / Q / D — путь   E — кирка   ПКМ — взгляд   R — заново"
  legend.add_theme_font_size_override("font_size", 14)
  legend.add_theme_color_override("font_color", Color("829397"))
  stack.add_child(legend)
  desktop_menu_button = Button.new()
  desktop_menu_button.text = "Меню"
  desktop_menu_button.pressed.connect(_toggle_pause)
  stack.add_child(desktop_menu_button)
  desktop_menu = VBoxContainer.new()
  stack.add_child(desktop_menu)
  desktop_menu.hide()
  var instructions := Label.new()
  instructions.text = "Соберите %d кристаллов и найдите выход.\nW / S — скорость, B — тормоз, A / Q / D — выбор пути.\nE — добыть на остановке. У Хранителя выберите кристалл и нажмите E." % crystal_goal
  desktop_menu.add_child(instructions)
  var resume := Button.new()
  desktop_resume = resume
  resume.text = "Продолжить игру"
  resume.pressed.connect(_toggle_pause)
  desktop_menu.add_child(resume)
  var center := Button.new()
  center.text = "Центрирование"
  center.pressed.connect(_center_player)
  desktop_menu.add_child(center)

func _begin_intro() -> void:
  intro_open = true
  _set_paused(true)
  desktop_resume.text = "Понятно"
  if xr_active:
    xr_menu.set_intro(true)

func _toggle_pause() -> void:
  if intro_open:
    intro_open = false
    desktop_resume.text = "Продолжить игру"
    if xr_active:
      xr_menu.set_intro(false)
  _set_paused(not get_tree().paused)

func _set_paused(paused: bool) -> void:
  previous_pick_tips.clear()
  _clear_gaze()
  get_tree().paused = paused
  xr_rig.set_gameplay_paused(paused)
  desktop_menu.visible = paused
  desktop_menu_button.visible = not paused
  $DesktopHUD.layer = 101 if paused else 1
  guardian.vr_defeat.visible = not paused and guardian.state == "defeat"
  if xr_active:
    xr_menu.set_paused(paused)
    xr_hud.visible = not paused and guardian.state not in ["trial", "attacking", "defeat"]
  hud_panel.offset_top = -maxf(178.0, hud_panel.get_child(0).get_combined_minimum_size().y + 20.0)

func _center_player() -> void:
  if xr_active:
    xr_rig.center_player()
  else:
    camera.rotation = Vector3.ZERO

func _update_ui() -> void:
  hud.text = "КРИСТАЛЬНАЯ ШАХТА     %d / %d кристаллов     %.0f м     %02d:%02d" % [crystals, crystal_goal, total_distance, int(elapsed) / 60, int(elapsed) % 60]
  inventory.text = _inventory_text(true)
  if guardian.blocks_controls():
    info.text = "Хранитель шахты · %s" % {"braking": "плавная остановка", "approaching": "приближается", "trial": "испытание памяти — %.0f с" % ceilf(guardian.memory.time_remaining), "reward": "испытание пройдено", "attacking": "неверный ответ", "defeat": "поражение"}.get(guardian.state, "")
  elif moving:
    info.text = "%s · %.0f м · %.1f м/с" % ["Стоп" if speed < 0.01 and requested_speed == 0 else "В пути", travel_length - travel_distance, speed]
    if not junction_routes.is_empty() and travel_length - travel_distance <= SWITCH_WINDOW:
      info.text += "   " + _junction_hint()
  elif finished:
    info.text = "Поверхность · исследовано %d из %d остановок" % [visited.size(), layout.points.size()]
  else:
    var choices := _options()
    var labels := PackedStringArray()
    for i in range(choices.size()):
      var id: int = choices[i]
      var known := " · знакомый путь" if visited.has(id) else " · не исследован"
      var text := _direction_name(id) + known
      labels.append("[ %s ]" % text if i == selected_index else text)
    info.text = "%s   |   %s" % [layout.names[current_node], "     ".join(labels)]
  if guardian.state == "grace":
    info.text = "Побег · защита ещё %.0f с · %s" % [ceilf(guardian.release_remaining), _ride_controls()]
  if guardian.final_resolved and not finished and not guardian.blocks_controls():
    info.text += "   Путь к выходу открыт" if guardian.grant_grace else "   Последний шанс · к выходу"
  if xr_active:
    xr_menu.set_finished(finished and guardian.state in ["defeat", "escaped"])
    xr_hud.visible = guardian.state not in ["trial", "attacking", "defeat"]
    xr_hud.text = "%d / %d кристаллов\n%s" % [crystals, crystal_goal, status.text if not moving or finished else info.text]
  hud_panel.offset_top = -maxf(178.0, hud_panel.get_child(0).get_combined_minimum_size().y + 20.0)

func _collected_counts() -> Dictionary:
  var counts := {}
  for crystal in guardian.memory.history:
    counts[crystal.name] = counts.get(crystal.name, 0) + 1
  if not donated_crystal.is_empty():
    counts[donated_crystal] = maxi(0, counts.get(donated_crystal, 0) - 1)
  return counts

func donate_crystal(ore_name: String) -> void:
  if donated_crystal.is_empty() and crystals > 0:
    donated_crystal = ore_name
    crystals -= 1

func _inventory_text(colored: bool) -> String:
  var counts := _collected_counts()
  var labels := PackedStringArray()
  for id in layout.ore:
    var ore: Array = layout.ore[id]
    var name_value: String = ore[0]
    if counts.get(name_value, 0) <= 0:
      continue
    var text := "%s ×%d" % [name_value, counts[name_value]]
    labels.append("[color=#%s]● %s[/color]" % [ore[2].to_html(false), text] if colored else text)
  return " · ".join(labels) if not labels.is_empty() else "Типы кристаллов появятся после добычи"

func get_view_camera() -> Camera3D:
  return xr_rig.get_view_camera() if xr_active else camera

func _make_xr_rig() -> void:
  xr_rig = preload("res://scenes/XRRig.tscn").instantiate()
  xr_rig.position = Vector3(0, 0.45, 0.63)
  cart.add_child(xr_rig)
  xr_rig.cart_controls = cart_controls
  xr_active = xr_rig.try_initialize()
  xr_rig.depart_requested.connect(_xr_depart)
  xr_rig.route_step_requested.connect(_select_route)
  xr_rig.speed_adjust_requested.connect(_adjust_speed)
  xr_rig.mine_requested.connect(_xr_mine)
  xr_rig.choice_requested.connect(func(index: int): guardian.submit_answer(index))
  if xr_active:
    xr_rig.physical_interactions = true
    $DesktopHUD.hide()
    pickaxe.reparent(xr_rig.get_tool_hand(), false)
    pickaxe.position = Vector3(0, -0.05, -0.18)
    pickaxe.rotation_degrees = Vector3(-20, 0, 0)
    var model := pickaxe.get_node("CreativeTrioPickaxe") as Node3D
    model.scale = Vector3.ONE * 0.42
    model.position.y = 0.35
    impact_audio = AudioStreamPlayer3D.new()
    cart.add_child(impact_audio)
    impact_audio.stream = _make_impact_sound()
    xr_hud = Label3D.new()
    xr_hud.pixel_size = 0.0008
    xr_hud.font_size = 26
    xr_hud.width = 850
    xr_hud.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    xr_hud.position = Vector3(0, -0.39, -0.95)
    get_view_camera().add_child(xr_hud)
    xr_menu = preload("res://scripts/cart_menu.gd").new()
    xr_menu.crystal_goal = crystal_goal
    get_view_camera().add_child(xr_menu)
    xr_menu.pause_requested.connect(_toggle_pause)
    xr_menu.center_requested.connect(_center_player)
    xr_menu.restart_requested.connect(_xr_depart)
    xr_rig.menu = xr_menu

func _xr_depart() -> void:
  if finished and guardian.state in ["defeat", "escaped"]:
    get_tree().reload_current_scene()
  elif not finished and not guardian.blocks_controls():
    _depart()

func _xr_mine() -> void:
  if not _can_mine():
    return
  var crystal := _active_crystal()
  if crystal == null or not xr_rig.can_swing():
    return
  var hand: XRController3D = xr_rig.right_hand
  var origin := hand.global_position
  var target := origin - hand.global_basis.z * 1.15
  if _ore_contact(crystal, origin, target, 0.0) and _accept_xr_strike():
    pick_head_in_ore = true
    _hit_ore(crystal)

func _set_status(message: String) -> void:
  if status:
    status.text = message


func _make_cart() -> void:
  cart = Node3D.new()
  cart.name = "Minecart"
  cart.position = layout.points[layout.entrance]
  add_child(cart)
  _box(cart, Vector3(0, 0.55, 0), Vector3(1.43, 0.22, 2.19), mat_metal)
  _box(cart, Vector3(0, 0.84, 0.99), Vector3(1.51, 0.62, 0.16), mat_wood)
  for x in [-0.72, 0.72]:
    _box(cart, Vector3(x, 0.88, 0), Vector3(0.15, 0.62, 2.12), mat_wood)
  _box(cart, Vector3(0, 0.85, -1.02), Vector3(1.51, 0.61, 0.16), mat_wood)
  for x in [-0.79, 0.79]:
    for z in [-0.76, 0.76]:
      var wheel := MeshInstance3D.new()
      var cylinder := CylinderMesh.new()
      cylinder.top_radius = 0.3
      cylinder.bottom_radius = 0.3
      cylinder.height = 0.17
      cylinder.radial_segments = 12
      wheel.mesh = cylinder
      wheel.material_override = mat_dark
      wheel.rotation.z = PI / 2.0
      wheel.position = Vector3(x, 0.52, z)
      cart.add_child(wheel)
  _box(cart, Vector3(0, 0.79, 0.3), Vector3(1.10, 0.12, 0.68), mat_wood)
  cart_controls = preload("res://scripts/cart_controls.gd").new()
  cart_controls.name = "CartLevers"
  cart_controls.grab_radius = lever_grab_radius
  cart_controls.stroke_length = lever_stroke_length
  cart.add_child(cart_controls)
  cart_controls.drive_requested.connect(_apply_lever_drive)
  cart_controls.brake_requested.connect(_apply_lever_brake)
  camera = Camera3D.new()
  camera.name = "DesktopCamera"
  camera.position = preload("res://scripts/xr_rig.gd").SEAT
  camera.current = true
  camera.fov = 95.0
  cart.add_child(camera)
  pickaxe = Node3D.new()
  pickaxe.name = "Pickaxe"
  pickaxe.position = PICK_REST
  pickaxe.scale = Vector3.ONE * 0.72
  pickaxe.rotation_degrees = PICK_REST_ROTATION
  camera.add_child(pickaxe)
  var model: Node3D = PICKAXE_MODEL.instantiate()
  model.name = "CreativeTrioPickaxe"
  # The supplied model's handle points along +Z; stand it up and place
  # its grip at the existing animated pivot. Preserve its source materials.
  model.rotation_degrees.x = 90.0
  model.scale = Vector3.ONE * 0.55
  model.position.y = 0.46
  pickaxe.add_child(model)
  # Head samples use the GLB model coordinates, so grip and model adjustments
  # move both the visible blade and its swept contact points together.
  for x in [-0.60, -0.40, -0.20, 0.0, 0.20, 0.40, 0.60]:
    var tip := Marker3D.new()
    tip.position = Vector3(x, 0.0, -0.18)
    model.add_child(tip)
    pick_tips.append(tip)
  lamp = OmniLight3D.new()
  lamp.position = Vector3(0, 1.9, -0.4)
  lamp.light_color = Color("e9e2cd")
  lamp.light_energy = 1.5
  lamp.omni_range = 16
  cart.add_child(lamp)

func _crystal_mesh(parent: Node3D, at: Vector3, radius: float, height: float, color: Color, store_planes := false) -> void:
  var surface := SurfaceTool.new()
  surface.begin(Mesh.PRIMITIVE_TRIANGLES)
  var sides := 6
  var bottom := at + Vector3(0, 0.04, 0)
  var middle := at + Vector3(0, height * 0.69, 0)
  var top := at + Vector3(0, height, 0)
  for j in range(sides):
    var a := TAU * float(j) / float(sides)
    var b := TAU * float(j + 1) / float(sides)
    var va := middle + Vector3(cos(a) * radius, 0, sin(a) * radius)
    var vb := middle + Vector3(cos(b) * radius, 0, sin(b) * radius)
    for tri in [[bottom, vb, va], [va, vb, top]]:
      if store_planes:
        var plane := Plane(tri[0], tri[1], tri[2])
        if plane.is_point_over(middle):
          plane = -plane
        ore_planes.append(plane)
      for v in tri:
        surface.set_color(Color.WHITE if j % 3 == 0 else Color("dddddd") if j % 3 == 1 else Color("eeeeee"))
        surface.add_vertex(v)
  surface.generate_normals()
  var mesh_instance := MeshInstance3D.new()
  mesh_instance.mesh = surface.commit()
  var material := _mat(color, 0.05, true)
  material.vertex_color_use_as_albedo = true
  material.emission_energy_multiplier = 0.25
  material.cull_mode = BaseMaterial3D.CULL_DISABLED
  mesh_instance.material_override = material
  parent.add_child(mesh_instance)

func _box(parent: Node3D, p: Vector3, dimensions: Vector3, material: Material) -> MeshInstance3D:
  var instance := MeshInstance3D.new()
  var mesh := BoxMesh.new()
  mesh.size = dimensions
  instance.mesh = mesh
  instance.position = p
  instance.material_override = material
  parent.add_child(instance)
  return instance

func _mat(color: Color, metallic := 0.0, glow := false) -> StandardMaterial3D:
  var material := StandardMaterial3D.new()
  material.albedo_color = color
  material.roughness = 0.78
  material.metallic = metallic
  if glow:
    material.emission_enabled = true
    material.emission = color
    material.emission_energy_multiplier = 1.4
  return material

func _clear_gaze() -> void:
  gaze_candidate = -1
  gaze_clock = 0.0
  rear_clock = 0.0

func _update_gaze(view_direction: Vector3, delta: float) -> void:
  view_direction.y = 0.0
  if view_direction.length_squared() < 0.12:
    _clear_gaze()
    return
  var look := view_direction.normalized()
  var travel_forward: Vector3 = -cart.global_basis.z
  if moving:
    travel_forward = global_basis * (travel_points[travel_segment + 1] - travel_points[travel_segment])
    travel_forward.y = 0.0
    travel_forward = travel_forward.normalized()
    var alignment := look.dot(travel_forward)
    if alignment > 0.45:
      rear_armed = true
    if not reverse_pending and rear_armed and alignment <= -cos(deg_to_rad(rear_cone_degrees)):
      rear_clock += delta
      if rear_clock >= reverse_dwell:
        reverse_pending = true
        reverse_speed = requested_speed
        requested_speed = 0.0
        rear_armed = false
      gaze_candidate = -1
      gaze_clock = 0.0
      return
  rear_clock = 0.0
  if reverse_pending:
    return
  var options: Array
  var station := current_node
  if moving:
    if travel_length - travel_distance > SWITCH_WINDOW or travel_length - travel_distance <= SWITCH_LOCK:
      gaze_candidate = -1
      gaze_clock = 0.0
      return
    station = target_node
    options = junction_routes.values()
  else:
    options = _options()
  var best := cos(deg_to_rad(gaze_cone_degrees))
  var candidate := -1
  for id in options:
    var route := _route_between(station, id)
    var direction := global_basis * (route[mini(6, route.size() - 1)] - route[0])
    direction.y = 0.0
    var alignment := look.dot(direction.normalized())
    if alignment > best:
      best = alignment
      candidate = id
  if candidate != gaze_candidate:
    gaze_candidate = candidate
    gaze_clock = 0.0
  if candidate < 0:
    return
  gaze_clock += delta
  var confirm_time := reverse_dwell if look.dot(travel_forward) < -0.7 else turn_dwell
  if gaze_clock - delta >= confirm_time or gaze_clock < confirm_time:
    return
  if moving:
    _queue_route(candidate)
  else:
    selected_index = options.find(candidate)
    _update_marker()

func _reverse_route() -> void:
  reverse_pending = false
  speed = 0.0
  var previous_origin := current_node
  var distance_from_target := travel_length - travel_distance
  current_node = target_node
  _start_route(previous_origin)
  travel_distance = clampf(distance_from_target, 0.0, travel_length)
  while travel_segment < travel_points.size() - 2 and travel_distances[travel_segment + 1] < travel_distance:
    travel_segment += 1
  requested_speed = reverse_speed
  _clear_gaze()

func _physics_process(delta: float) -> void:
  if not xr_active:
    return
  var crystal := _active_crystal()
  if not _can_mine() or crystal == null or not xr_rig.can_swing():
    previous_pick_tips.clear()
    return
  var tips := PackedVector3Array()
  var touching := false
  var struck := false
  for i in range(pick_tips.size()):
    var world_tip := pick_tips[i].global_position
    tips.append(cart.to_local(world_tip))
    touching = touching or _ore_contact(crystal, world_tip, world_tip, pick_head_radius)
    if not pick_head_in_ore and not struck and i < previous_pick_tips.size():
      struck = _strike_ore(cart.to_global(previous_pick_tips[i]), world_tip, delta)
  if struck or touching:
    pick_head_in_ore = true
  else:
    # Rearm only after the entire head has cleared the crystal for a tick.
    pick_head_in_ore = false
  previous_pick_tips = tips

func _place_reachable_ore() -> void:
  for id in ore_nodes:
    var deposit: Node3D = ore_nodes[id]
    var yaw := 0.0
    if id != layout.entrance:
      var route := _route_between(neighbors[id][0], id)
      yaw = _track_yaw(route[-1] - route[-2])
    deposit.rotation.y = yaw
    deposit.position = layout.points[id] + Basis(Vector3.UP, yaw) * Vector3(0.58, 0.91, 0.12)
    for crystal in deposit.get_children():
      crystal.position = Vector3.ZERO
      crystal.scale = Vector3.ONE * ORE_SCALE

func _strike_ore(from: Vector3, to: Vector3, delta: float) -> bool:
  if not _can_mine() or delta <= 0.0:
    return false
  var distance := from.distance_to(to)
  if distance < strike_speed * delta or distance > 0.65:
    return false
  var crystal := _active_crystal()
  if crystal == null or _ore_contact(crystal, from, from, pick_head_radius):
    return false
  if not _ore_contact(crystal, from, to, pick_head_radius) or not _accept_xr_strike():
    return false
  _hit_ore(crystal)
  return true

func _accept_xr_strike() -> bool:
  var now := Time.get_ticks_usec()
  if last_strike_usec > 0 and now - last_strike_usec < strike_interval * 1000000.0:
    return false
  last_strike_usec = now
  return true

func _ore_contact(crystal: Node3D, from: Vector3, to: Vector3, radius: float) -> bool:
  # Clip the swept head segment against the same facets used by the crystal mesh.
  var start := crystal.to_local(from)
  var end := crystal.to_local(to)
  var padding := radius / crystal.global_basis.get_scale().x
  var entry := 0.0
  var exit := 1.0
  for plane in ore_planes:
    var start_distance := plane.distance_to(start) - padding
    var end_distance := plane.distance_to(end) - padding
    if start_distance > 0.0 and end_distance > 0.0:
      return false
    if start_distance > 0.0:
      entry = maxf(entry, start_distance / (start_distance - end_distance))
    elif end_distance > 0.0:
      exit = minf(exit, start_distance / (start_distance - end_distance))
    if entry > exit:
      return false
  return true

func _make_impact_sound() -> AudioStreamWAV:
  var sound := AudioStreamWAV.new()
  sound.format = AudioStreamWAV.FORMAT_16_BITS
  sound.mix_rate = 22050
  var audio := PackedByteArray()
  audio.resize(3960 * 2)
  for i in range(3960):
    var t := float(i) / sound.mix_rate
    var tone := sin(TAU * 900.0 * t) + 0.55 * sin(TAU * 2137.0 * t) + 0.35 * sin(TAU * 3671.0 * t)
    audio.encode_s16(i * 2, int(tone * 11000.0 * exp(-t * 44.0)))
  sound.data = audio
  return sound

extends Node3D

const Layout = preload("res://scripts/mine_layout.gd")
const Navigator = preload("res://scripts/rail_navigator.gd")
const Builder = preload("res://scripts/mine_builder.gd")
const PICKAXE_MODEL = preload("res://assets/creative_trio/pickaxe.glb")
const SPEED := 2.8
const ACCELERATION := 1.2
const CRYSTAL_GOAL := 9
const SWITCH_WINDOW := 12.0
const SWITCH_LOCK := 2.0
const STRAIGHT_ANGLE := 0.6
const TURN_SPEED := 1.8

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
var xr_menu: Node3D
var cart_controls: Node3D
var support_bodies: Array[StaticBody3D] = []
var safety_opacity := 0.0

func _ready() -> void:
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
  guardian = $GuardianEncounter
  guardian.configure(self)
  _arrive()

func _process(delta: float) -> void:
  if get_tree().paused:
    return
  if is_instance_valid(guardian):
    guardian.advance(delta)
  if not finished:
    elapsed += delta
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
      if _support_sweep(cart.global_transform, look_pose, Vector3(1.0, 1.05, 1.3), Vector3.UP * 1.25):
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
    if _support_sweep(cart.global_transform, next_pose, Vector3(1.0, 1.05, 1.3), Vector3.UP * 1.25) or _support_sweep(view.global_transform, next_head, Vector3.ONE * 0.2):
      speed = 0.0
      requested_speed = 0.0
      _set_status("Крепь перекрывает проезд. Вагонетка остановлена; отведите голову от балки перед продолжением.")
    else:
      travel_distance = next_distance
      total_distance += step
      travel_segment = next_segment
      cart.position = next_position
      cart.rotation.y = next_yaw
    if travel_length - travel_distance <= 0.001 and guardian.state != "braking":
      current_node = target_node
      if queued_route >= 0:
        visited[current_node] = true
        _start_route(queued_route)
      else:
        moving = false
        speed = 0.0
        _arrive()
  marker.visible = not moving and not finished and not guardian.blocks_controls()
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
  return ("Стик ← / → · клик ↑" if xr_active else "A ← / Q ↑ / D →") + "   " + "  ".join(labels)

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
    return "Рычаги «Ход» и «Тормоз» · стик — скорость и путь · B/Y — добыть"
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
    if crystals >= CRYSTAL_GOAL or guardian.last_chance:
      finished = true
      guardian.escape()
      var restart := "A / X — новая поездка" if xr_active else "R — новая поездка"
      _set_status("ВЫ ПОКИНУЛИ ШАХТУ! Добыто %d кристаллов · путь %.0f м\n%s" % [crystals, total_distance, restart])
    else:
      _set_status("Вы нашли выход! Для подъёма нужно ещё %d кристаллов. Можно вернуться в штольни." % (CRYSTAL_GOAL - crystals))
  elif current_node in layout.ore:
    var mine := "B/Y" if xr_active else "E / Пробел"
    var depart := "A/X" if xr_active else "W"
    if remaining[current_node] > 0:
      _set_status("%s · %s — добыть · %s — ехать" % [layout.ore[current_node][0], mine, depart])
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
  if moving or finished or guardian.blocks_controls():
    return
  if current_node not in layout.ore:
    _set_status("Здесь нет залежи. Ищите боковые забои с цветными отблесками.")
    return
  if remaining[current_node] <= 0:
    _set_status("Этот кристалл уже собран. " + _ride_controls())
    return
  remaining[current_node] -= 1
  crystals += 1
  guardian.record_crystal(current_node)
  var deposit: Node3D = ore_nodes[current_node]
  deposit.get_child(remaining[current_node]).visible = false
  if pick_tween and pick_tween.is_running():
    pick_tween.kill()
  pickaxe.rotation_degrees = Vector3(-25, -15, -25)
  pick_tween = create_tween()
  pick_tween.tween_property(pickaxe, "rotation_degrees", Vector3(35, -15, 18), 0.14)
  pick_tween.tween_property(pickaxe, "rotation_degrees", Vector3(-25, -15, -25), 0.25)
  if current_node == layout.entrance:
    _set_status("Первый кристалл собран. Для выхода нужно 9 кристаллов. " + _ride_controls())
    return
  _set_status("+1 %s · %d / %d. %s" % [layout.ore[current_node][0], crystals, CRYSTAL_GOAL, "Теперь найдите дальний выход!" if crystals >= CRYSTAL_GOAL else "Исследуйте другие забои."])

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
      _crystal_mesh(crystal, Vector3.ZERO, 0.42, 1.35, color)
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
  instructions.text = "Соберите 9 кристаллов и найдите выход.\nW / S — скорость, B — тормоз, A / Q / D — выбор пути.\nE — добыть на остановке. У Хранителя выберите кристалл и нажмите E."
  desktop_menu.add_child(instructions)
  var resume := Button.new()
  resume.text = "Продолжить игру"
  resume.pressed.connect(_toggle_pause)
  desktop_menu.add_child(resume)
  var center := Button.new()
  center.text = "Центрирование"
  center.pressed.connect(_center_player)
  desktop_menu.add_child(center)

func _toggle_pause() -> void:
  var paused := not get_tree().paused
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
  hud.text = "КРИСТАЛЬНАЯ ШАХТА     %d / %d кристаллов     %.0f м     %02d:%02d" % [crystals, CRYSTAL_GOAL, total_distance, int(elapsed) / 60, int(elapsed) % 60]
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
  if guardian.last_chance and not finished and not guardian.blocks_controls():
    info.text += "   Последний шанс · к выходу"
  if xr_active:
    xr_hud.visible = guardian.state not in ["trial", "attacking", "defeat"]
    xr_hud.text = "%d / %d кристаллов\n%s\n%s\n%s" % [crystals, CRYSTAL_GOAL, _inventory_text(false), info.text, status.text]
  hud_panel.offset_top = -maxf(178.0, hud_panel.get_child(0).get_combined_minimum_size().y + 20.0)

func _collected_counts() -> Dictionary:
  var counts := {}
  for crystal in guardian.memory.history:
    counts[crystal.name] = counts.get(crystal.name, 0) + 1
  return counts

func _inventory_text(colored: bool) -> String:
  var counts := _collected_counts()
  var labels := PackedStringArray()
  for id in layout.ore:
    var ore: Array = layout.ore[id]
    var name_value: String = ore[0]
    if not counts.has(name_value):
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
    $DesktopHUD.hide()
    pickaxe.reparent(xr_rig.right_hand, false)
    pickaxe.position = Vector3(0, -0.05, -0.1)
    xr_hud = Label3D.new()
    xr_hud.pixel_size = 0.0008
    xr_hud.font_size = 26
    xr_hud.width = 850
    xr_hud.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    xr_hud.position = Vector3(0, -0.39, -0.95)
    get_view_camera().add_child(xr_hud)
    xr_menu = preload("res://scripts/cart_menu.gd").new()
    get_view_camera().add_child(xr_menu)
    xr_menu.pause_requested.connect(_toggle_pause)
    xr_menu.center_requested.connect(_center_player)
    xr_rig.menu = xr_menu

func _xr_depart() -> void:
  if finished and guardian.state in ["defeat", "escaped"]:
    get_tree().reload_current_scene()
  elif not finished and not guardian.blocks_controls():
    _depart()

func _xr_mine() -> void:
  if not moving and not finished and not guardian.blocks_controls():
    _mine()

func _set_status(message: String) -> void:
  if status:
    status.text = message


func _make_cart() -> void:
  cart = Node3D.new()
  cart.name = "Minecart"
  cart.position = layout.points[layout.entrance]
  add_child(cart)
  _box(cart, Vector3(0, 0.55, 0), Vector3(1.65, 0.24, 2.45), mat_metal)
  _box(cart, Vector3(0, 0.91, 1.1), Vector3(1.75, 0.76, 0.18), mat_wood)
  for x in [-0.83, 0.83]:
    _box(cart, Vector3(x, 0.88, 0), Vector3(0.16, 0.75, 2.4), mat_wood)
  _box(cart, Vector3(0, 0.95, -1.15), Vector3(1.75, 0.7, 0.16), mat_wood)
  for x in [-0.9, 0.9]:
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
  _box(cart, Vector3(0, 0.79, 0.3), Vector3(1.25, 0.12, 0.75), mat_wood)
  cart_controls = preload("res://scripts/cart_controls.gd").new()
  cart_controls.name = "CartLevers"
  cart.add_child(cart_controls)
  cart_controls.drive_requested.connect(_apply_lever_drive)
  cart_controls.brake_requested.connect(_apply_lever_brake)
  camera = Camera3D.new()
  camera.name = "DesktopCamera"
  camera.position = Vector3(0, 1.63, 0.63)
  camera.current = true
  camera.fov = 95.0
  cart.add_child(camera)
  pickaxe = Node3D.new()
  pickaxe.name = "Pickaxe"
  pickaxe.position = Vector3(0.56, -0.35, -0.9)
  pickaxe.scale = Vector3.ONE * 0.72
  pickaxe.rotation_degrees = Vector3(-25, -15, -25)
  camera.add_child(pickaxe)
  var model: Node3D = PICKAXE_MODEL.instantiate()
  model.name = "CreativeTrioPickaxe"
  # The supplied model's handle points along +Z; stand it up and place
  # its grip at the existing animated pivot. Preserve its source materials.
  model.rotation_degrees.x = 90.0
  model.scale = Vector3.ONE * 0.55
  model.position.y = 0.46
  pickaxe.add_child(model)
  lamp = OmniLight3D.new()
  lamp.position = Vector3(0, 1.9, -0.4)
  lamp.light_color = Color("e9e2cd")
  lamp.light_energy = 1.5
  lamp.omni_range = 16
  cart.add_child(lamp)

func _crystal_mesh(parent: Node3D, at: Vector3, radius: float, height: float, color: Color) -> void:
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

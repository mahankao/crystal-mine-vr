extends Node3D

const Layout = preload("res://scripts/mine_layout.gd")
const Builder = preload("res://scripts/mine_builder.gd")
const PICKAXE_MODEL = preload("res://assets/creative_trio/pickaxe.glb")
const SPEED := 2.8
const REVERSE_SPEED := 1.1
const ACCELERATION := 1.2
const CRYSTAL_GOAL := 9

var layout: Dictionary
var neighbors := {}
var current_node := 0
var previous_node := -1
var route_history: Array[int] = []
var tutorial_done := false
var selected_index := 0
var target_node := -1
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
var crystal_sound: AudioStreamWAV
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
var xr_arranged_station := -1
var xr_placed_deposits := {}
var xr_brake_reference := -1.0
var gaze_override := 0.0
var inventory: RichTextLabel
var hud_panel: PanelContainer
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
  Builder.fit_signs($ModularMine, layout)
  support_bodies = Builder.ensure_support_collisions($ModularMine)
  mat_wood = builder.meshes["Wood"].surface_get_material(0).duplicate()
  mat_wood.albedo_color = Color("7b6b58")
  _make_cart()
  _make_ore()
  crystal_sound = _make_crystal_sound()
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
  if is_instance_valid(guardian):
    guardian.advance(delta)
  if not finished:
    elapsed += delta
  if moving and not guardian.freezes_cart():
    if absf(speed) > 0.01:
      var look_distance := clampf(travel_distance + signf(speed) * (speed * speed / (2.0 * ACCELERATION) + 0.25), 0, travel_length)
      var look_segment := _segment_at(look_distance)
      var look_position := _position_at(look_distance, look_segment)
      var look_pose := global_transform * Transform3D(cart.basis, look_position)
      if _support_sweep(cart.global_transform, look_pose, Vector3(1.0, 1.05, 1.3), Vector3.UP * 1.25):
        requested_speed = 0.0
        _set_status("Крепь на пути: вагонетка тормозит.")
    var end_distance := travel_distance if requested_speed < 0 else travel_length - travel_distance
    var limit := sqrt(maxf(0.0, 2.0 * ACCELERATION * end_distance))
    var desired := signf(requested_speed) * minf(absf(requested_speed), limit)
    if guardian.state == "braking":
      desired = 0.0
    speed = move_toward(speed, desired, ACCELERATION * delta)
    var next_distance := clampf(travel_distance + speed * delta, 0, travel_length)
    var step := absf(next_distance - travel_distance)
    var next_segment := _segment_at(next_distance)
    var next_position := _position_at(next_distance, next_segment)
    var ahead := (travel_points[next_segment + 1] - travel_points[next_segment]).normalized()
    var next_yaw := lerp_angle(cart.rotation.y, atan2(-ahead.x, -ahead.z), minf(1.0, delta * 3.0))
    var next_pose := global_transform * Transform3D(Basis(Vector3.UP, next_yaw), next_position)
    var view := get_view_camera()
    var next_head := next_pose * cart.global_transform.affine_inverse() * view.global_transform
    if xr_active and xr_rig.comfort_keep_world_heading:
      next_head = view.global_transform
      next_head.origin += next_pose.origin - cart.global_position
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
    if travel_length - travel_distance < 0.015 and requested_speed > 0.0 and speed >= 0.0:
      route_history.append(current_node)
      previous_node = current_node
      current_node = target_node
      _finish_trip()
    elif travel_distance < 0.015 and requested_speed < 0.0 and speed <= 0.0:
      previous_node = route_history.back() if not route_history.is_empty() else -1
      _finish_trip()
  if xr_active:
    _update_vr_interactions(delta)
  marker.visible = tutorial_done and not moving and not finished and not guardian.blocks_controls()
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
  if event.is_action_pressed("move_backward"):
    _move_backward()
    return
  if event.is_action_pressed("cart_brake"):
    _adjust_speed(-4)
    return
  match event.keycode:
    KEY_A, KEY_LEFT:
      _xr_route_step(-1)
    KEY_D, KEY_RIGHT:
      _xr_route_step(1)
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
  var route: PackedVector3Array = layout.routes[Layout.edge_key(current_node, id)].duplicate()
  if current_node > id:
    route.reverse()
  return route

func _relative_angle(id: int) -> float:
  var route := _route_to(id)
  var direction := route[mini(5, route.size() - 1)] - route[0]
  return wrapf(cart.rotation.y - atan2(-direction.x, -direction.z), -PI, PI)

func _direction_name(id: int) -> String:
  var angle := _relative_angle(id)
  if absf(angle) > 2.3:
    return "↶ НАЗАД"
  if absf(angle) < 0.6:
    return "↑ ПРЯМО"
  return "← НАЛЕВО" if angle < 0 else "НАПРАВО →"

func _controls_available() -> bool:
  return tutorial_done and not finished and not guardian.blocks_controls()

func _depart() -> void:
  if not _controls_available():
    return
  if not moving:
    var choices := _options()
    if choices.is_empty():
      return
    _start_route(choices[selected_index])
  requested_speed = SPEED
  _set_status("Красная рукоять слева — тормоз. Возьмитесь за неё и потяните к себе." if xr_active else "W / ↑ — вперёд · S / ↓ — назад · B — тормоз")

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
  speed = 0.0
  moving = true
  marker.hide()

func _segment_at(distance: float) -> int:
  var segment := travel_segment
  while segment > 0 and distance < travel_distances[segment]:
    segment -= 1
  while segment < travel_points.size() - 2 and distance > travel_distances[segment + 1]:
    segment += 1
  return segment

func _position_at(distance: float, segment: int) -> Vector3:
  var length := travel_distances[segment + 1] - travel_distances[segment]
  return travel_points[segment].lerp(travel_points[segment + 1], (distance - travel_distances[segment]) / length)

func _finish_trip() -> void:
  moving = false
  speed = 0.0
  _arrive()

func _move_backward() -> void:
  if not _controls_available():
    return
  if not moving:
    if route_history.is_empty():
      return
    var destination: int = route_history.pop_back()
    var origin := current_node
    current_node = destination
    _start_route(origin)
    travel_distance = travel_length
    travel_segment = travel_points.size() - 2
  requested_speed = -REVERSE_SPEED
  _set_status("Стик вверх или качок — вперёд" if xr_active else "Назад по прежнему пути · W / ↑ — вперёд · B — тормоз")

func _adjust_speed(step: int) -> void:
  if not _controls_available():
    return
  if not moving:
    if step > 0:
      _depart()
    return
  requested_speed = clampf(maxf(0.0, requested_speed) + step * (SPEED / 4.0), 0.0, SPEED)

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
    if angle < smallest_angle:
      smallest_angle = angle
      selected_index = i
  if current_node == layout.exit:
    if crystals >= CRYSTAL_GOAL:
      finished = true
      guardian.escape()
      var summary := "ВЫ ПОКИНУЛИ ШАХТУ! Добыто %d кристаллов · путь %.0f м" % [crystals, total_distance]
      _set_status(summary + ("\nA справа или X слева — начать заново" if xr_active else " · R — новая поездка"))
    else:
      _set_status("Вы нашли выход! Для подъёма нужно ещё %d кристаллов. Можно вернуться в штольни." % (CRYSTAL_GOAL - crystals))
  elif current_node == layout.entrance:
    if remaining[current_node] > 0:
      _set_status("Ударьте по кристаллу киркой в правой руке. Можно нажать B справа или Y слева." if xr_active else "Первый кристалл впереди справа! E / Пробел — добыть.")
    else:
      _set_status("Качните рычаг, чтобы ехать." if xr_active else "W / ↑ — вперёд. Для выхода нужно 9 кристаллов.")
  elif current_node in layout.ore:
    _set_status(("Ударьте киркой по кристаллу · %s" if xr_active else "%s · E / Пробел — добыть · S / ↓ — назад") % layout.ore[current_node][0] if remaining[current_node] > 0 else ("Кристаллы собраны · стик вниз — назад" if xr_active else "Кристаллы собраны · S / ↓ — назад"))
  else:
    _set_status("Посмотрите в нужный тоннель, затем качните золотую рукоять или нажмите A справа." if xr_active else "Развилка · A / D — выбрать путь · W — вперёд · S / ↓ — назад")
  _update_marker()

func _update_marker() -> void:
  marker.visible = tutorial_done and not moving and not finished
  var choices := _options()
  if choices.is_empty():
    return
  var route := _route_to(choices[selected_index])
  var direction := (route[mini(6, route.size() - 1)] - route[0]).normalized()
  marker.position = cart.position + direction * 2.15 + Vector3.UP * 0.34
  marker.rotation.y = atan2(-direction.x, -direction.z)

func _mine(crystal_index := -1) -> void:
  if moving or finished or guardian.blocks_controls():
    return
  if not tutorial_done and current_node != layout.entrance:
    return
  if current_node not in layout.ore:
    _set_status("Здесь нет залежи. Ищите боковые забои с цветными отблесками.")
    return
  if remaining[current_node] <= 0:
    _set_status("Кристаллы здесь уже собраны.")
    return
  var deposit: Node3D = ore_nodes[current_node]
  if crystal_index < 0:
    for i in range(int(layout.ore[current_node][1]) - 1, -1, -1):
      if deposit.get_child(i).visible:
        crystal_index = i
        break
  if crystal_index < 0 or crystal_index >= int(layout.ore[current_node][1]):
    return
  var crystal: Node3D = deposit.get_child(crystal_index)
  if not crystal.visible:
    return
  crystal.hide()
  _play_crystal_break(crystal)
  remaining[current_node] -= 1
  crystals += 1
  guardian.record_crystal(current_node, crystal_index)
  if not tutorial_done:
    tutorial_done = true
    deposit.get_node("TutorialLabel").hide()
    _update_marker()
  if not xr_active:
    _animate_pickaxe()
  if guardian.state == "awakening":
    return
  if current_node == layout.entrance:
    _set_status("Поднесите руку к золотой рукояти. Удерживайте хват и качните вниз-вверх." if xr_active else "Первый кристалл добыт. W / ↑ — вперёд. Для выхода нужно 9.")
    return
  _set_status("+1 %s · %d / %d" % [layout.ore[current_node][0], crystals, CRYSTAL_GOAL])

func _make_crystal_sound() -> AudioStreamWAV:
  var sound := AudioStreamWAV.new()
  sound.format = AudioStreamWAV.FORMAT_16_BITS
  sound.mix_rate = 22050
  var data := PackedByteArray()
  data.resize(4400 * 2)
  for i in range(4400):
    var t := float(i) / sound.mix_rate
    var ring := sin(TAU * 1650.0 * t) + 0.45 * sin(TAU * 2390.0 * t)
    var envelope := minf(t * 500.0, 1.0) * exp(-27.0 * t)
    data.encode_s16(i * 2, int(ring * envelope * 6200.0))
  sound.data = data
  return sound

func _play_crystal_break(crystal: Node3D) -> void:
  var sound := AudioStreamPlayer3D.new()
  sound.stream = crystal_sound
  add_child(sound)
  sound.global_position = crystal.global_position
  sound.finished.connect(sound.queue_free)
  sound.play()
  var model := crystal.get_child(0) as MeshInstance3D
  for i in range(3):
    var fragment := MeshInstance3D.new()
    fragment.mesh = model.mesh
    fragment.material_override = model.material_override
    add_child(fragment)
    fragment.global_transform = model.global_transform
    fragment.position.y += model.global_basis.get_scale().y * 0.45
    fragment.scale *= 0.22
    var angle := i * TAU / 3.0
    var offset := Vector3(cos(angle) * 0.25, 0.18, sin(angle) * 0.25)
    var tween := create_tween().set_parallel()
    tween.tween_property(fragment, "position", fragment.position + offset, 0.24)
    tween.tween_property(fragment, "scale", Vector3.ZERO, 0.25)
    tween.chain().tween_callback(fragment.queue_free)

func _animate_pickaxe() -> void:
  if pick_tween and pick_tween.is_running():
    pick_tween.kill()
  pickaxe.rotation_degrees = Vector3(-25, -15, -25)
  pick_tween = create_tween()
  pick_tween.tween_property(pickaxe, "rotation_degrees", Vector3(35, -15, 18), 0.14)
  pick_tween.tween_property(pickaxe, "rotation_degrees", Vector3(-25, -15, -25), 0.25)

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
      crystal.position = Vector3((i - (int(layout.ore[id][1]) - 1) * 0.5) * 0.75, 0.9, 0)
      deposit.add_child(crystal)
      _crystal_mesh(crystal, Vector3.ZERO, 0.28, 0.85, color)
    if id == layout.entrance:
      var tutorial_label := Label3D.new()
      tutorial_label.name = "TutorialLabel"
      tutorial_label.text = "Первый кристалл\nУдарьте киркой сверху вниз" if xr_active else "Первый кристалл\nE / Пробел — добыть"
      tutorial_label.font_size = 32
      tutorial_label.pixel_size = 0.003
      tutorial_label.position.y = 1.65
      tutorial_label.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
      deposit.add_child(tutorial_label)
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
  legend.text = "W / ↑ — быстрее   S / ↓ — медленнее   B — стоп   A / D — путь   E — кирка   ПКМ — взгляд   R — заново"
  legend.add_theme_font_size_override("font_size", 14)
  legend.add_theme_color_override("font_color", Color("829397"))
  stack.add_child(legend)

func _update_ui() -> void:
  hud.text = "КРИСТАЛЬНАЯ ШАХТА     %d / %d кристаллов     %.0f м     %02d:%02d" % [crystals, CRYSTAL_GOAL, total_distance, int(elapsed) / 60, int(elapsed) % 60]
  inventory.text = _inventory_text(true)
  if guardian.blocks_controls():
    info.text = "Хранитель шахты · %s" % {"braking": "плавная остановка", "approaching": "приближается", "trial": "испытание памяти — %.0f с" % ceilf(guardian.memory.time_remaining), "reward": "защитная руна", "banishing": "испытание пройдено", "attacking": "неверный ответ", "defeat": "поражение"}.get(guardian.state, "")
  elif not tutorial_done:
    info.text = "Обучение · добудьте первый кристалл"
  elif moving:
    info.text = "%s · ещё %.0f м · %.1f / %.1f м/с" % ["Остановка на рельсах" if speed < 0.01 and requested_speed == 0 else "В пути", travel_distance if requested_speed < 0 else travel_length - travel_distance, absf(speed), absf(requested_speed)]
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
  if xr_active:
    xr_hud.visible = guardian.state not in ["trial", "attacking", "defeat"]
    var route_status := ""
    var options := _options()
    if _controls_available() and not moving and options.size() > 1:
      var destination: int = options[selected_index]
      route_status = "\n%s%s" % [_direction_name(destination), " · знакомый путь" if visited.has(destination) else ""]
    xr_hud.text = "%d / %d кристаллов%s\n%s" % [crystals, CRYSTAL_GOAL, route_status, status.text]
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
  xr_active = xr_rig.try_initialize()
  xr_rig.depart_requested.connect(_xr_depart)
  xr_rig.route_step_requested.connect(_xr_route_step)
  xr_rig.speed_adjust_requested.connect(_xr_speed_step)
  xr_rig.mine_requested.connect(_xr_mine)
  xr_rig.choice_requested.connect(func(index: int): guardian.submit_answer(index))
  if xr_active:
    for deposit: Node3D in ore_nodes.values():
      deposit.hide()
    (ore_nodes[layout.entrance].get_node("TutorialLabel") as Label3D).text = "Первый кристалл\nУдарьте киркой сверху вниз"
    xr_rig.pump_requested.connect(_xr_pump)
    xr_rig.brake_requested.connect(_xr_brake)
    xr_rig.swing_requested.connect(_xr_swing)
    $DesktopHUD.hide()
    pickaxe.reparent(xr_rig.right_hand, false)
    pickaxe.position = Vector3(0, -0.02, -0.08)
    pickaxe.rotation = Vector3(-0.65, 0, 0)
    var mining_tip := Marker3D.new()
    mining_tip.position.y = 0.46
    pickaxe.add_child(mining_tip)
    xr_rig.mining_tip = mining_tip
    xr_hud = Label3D.new()
    xr_hud.pixel_size = 0.0008
    xr_hud.font_size = 26
    xr_hud.width = 700
    xr_hud.no_depth_test = true
    xr_hud.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    xr_hud.position = Vector3(0, -0.28, -1.05)
    get_view_camera().add_child(xr_hud)

func _update_vr_interactions(delta: float) -> void:
  var available: bool = not finished and not guardian.blocks_controls()
  var can_mine: bool = available and not moving and remaining.get(current_node, 0) > 0
  xr_rig.set_game_interactions(available and tutorial_done, can_mine)
  pickaxe.visible = can_mine
  xr_rig.set_seat_follow(available and (moving or tutorial_done and not can_mine))
  if can_mine and xr_rig.controls_placed() and not xr_placed_deposits.has(current_node):
    xr_placed_deposits[current_node] = true
    xr_arranged_station = current_node
    var pose: Transform3D = xr_rig.mining_pose()
    var deposit: Node3D = ore_nodes[current_node]
    deposit.global_transform = pose.translated_local(Vector3(0.14, -0.46, -0.54))
    var count: int = layout.ore[current_node][1]
    for i in range(count):
      var crystal: Node3D = deposit.get_child(i)
      crystal.position = Vector3((i - (count - 1) * 0.5) * 0.38, 0, 0)
      crystal.scale = Vector3.ONE * 0.45
    if current_node == layout.entrance:
      deposit.get_node("TutorialLabel").position.y = 0.56
    deposit.show()
  if can_mine and xr_placed_deposits.has(current_node):
    xr_arranged_station = current_node
  gaze_override = maxf(0.0, gaze_override - delta)
  if _controls_available() and not moving and gaze_override == 0.0:
    _select_gazed_route()

func _select_gazed_route() -> void:
  var forward := -get_view_camera().global_basis.z
  forward.y = 0.0
  forward = forward.normalized()
  var choices := _options()
  var best_dot := 0.72
  var candidate := selected_index
  for i in range(choices.size()):
    var route := _route_to(choices[i])
    var tangent := (global_basis * (route[mini(6, route.size() - 1)] - route[0])).normalized()
    var alignment := forward.dot(tangent)
    if alignment > best_dot:
      best_dot = alignment
      candidate = i
  if candidate != selected_index:
    selected_index = candidate
    _update_marker()

func _xr_pump() -> void:
  if not _controls_available():
    return
  if not moving:
    if gaze_override == 0.0:
      _select_gazed_route()
    _depart()
    requested_speed = SPEED * 0.5
  else:
    _adjust_speed(1)

func _xr_brake(amount: float) -> void:
  if amount <= 0.0 or not moving:
    xr_brake_reference = -1.0
    return
  if _controls_available():
    if xr_brake_reference < 0.0:
      xr_brake_reference = absf(requested_speed)
    var cap := xr_brake_reference * (1.0 - amount)
    requested_speed = clampf(requested_speed, -cap, cap)

func _xr_speed_step(step: int) -> void:
  if step < 0 and (not moving or requested_speed <= 0.0):
    _move_backward()
  else:
    _adjust_speed(step)

func _xr_swing(from: Vector3, to: Vector3) -> void:
  if moving or finished or guardian.blocks_controls() or xr_arranged_station != current_node:
    return
  var deposit: Node3D = ore_nodes.get(current_node)
  if not is_instance_valid(deposit):
    return
  var closest := -1
  var distance := INF
  for i in range(int(layout.ore[current_node][1])):
    var crystal: Node3D = deposit.get_child(i)
    if not crystal.visible:
      continue
    var inv := crystal.global_transform.affine_inverse()
    var bounds := AABB(Vector3(-0.29, 0.0, -0.29), Vector3(0.58, 0.88, 0.58))
    var contact: Variant = bounds.intersects_segment(inv * from, inv * to)
    if contact == null:
      continue
    var separation := from.distance_squared_to(crystal.to_global(contact))
    if separation < distance:
      distance = separation
      closest = i
  if closest >= 0:
    _mine(closest)
    xr_rig.play_hit_feedback()

func _xr_depart() -> void:
  if guardian.state == "defeat" or (xr_active and finished):
    get_tree().reload_current_scene()
  elif not finished and not guardian.blocks_controls():
    _depart()

func _xr_route_step(step: int) -> void:
  if _controls_available() and not moving and not _options().is_empty():
    gaze_override = 1.5
    selected_index = posmod(selected_index + step, _options().size())
    _update_marker()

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
  var handle := _box(cart, Vector3(-0.38, 1.2, -0.55), Vector3(0.1, 0.68, 0.12), mat_metal)
  handle.rotation.x = 0.4
  _box(cart, Vector3(-0.38, 1.53, -0.64), Vector3(0.48, 0.12, 0.14), mat_gold)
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

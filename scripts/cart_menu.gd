extends Node3D
## Camera-mounted VR screen. Hit testing uses the same local rectangles as rendering.

signal pause_requested
signal center_requested
signal restart_requested

const BUTTON_SIZE := Vector2(0.27, 0.064)
const BUTTON_COLOR := Color("614932")
const HOVER_COLOR := Color("906b40")
var buttons: Array[Node3D] = []
var panel: Node3D
var paused := false
var intro := false
var title: Label3D
var finished := false
var crystal_goal := 5

func _ready() -> void:
  position = Vector3(0, -0.49, -0.85)
  _button(self, "Меню", Vector3(-0.15, 0, 0))
  _button(self, "Центрирование", Vector3(0.15, 0, 0))
  panel = Node3D.new()
  add_child(panel)
  panel.position.y = 0.49
  _background(panel, Vector2(0.74, 0.52), Color("1d2025"), 110)
  title = _label(panel, "Пауза", Vector3(0, 0.209, 0.008), 36)
  _label(panel, "Соберите %d кристаллов и найдите выход.\nКачайте рычаг «Ход» вниз и вверх.\nПотяните «Тормоз» на себя.\nНа развилке задержите взгляд на тоннеле.\nЧтобы развернуться, задержите взгляд назад.\nТри удара киркой по кристаллу. Можно навести и нажать B / Y.\nХранителю передайте нужный кристалл." % crystal_goal, Vector3(0, 0.015, 0.008), 25)
  _button(panel, "Продолжить игру", Vector3(-0.16, -0.205, 0.009))
  _button(panel, "Центрирование", Vector3(0.16, -0.205, 0.009))
  set_paused(false)

func set_intro(value: bool) -> void:
  intro = value
  title.text = "Кристальная шахта" if value else "Пауза"
  set_paused(value)

func set_finished(value: bool) -> void:
  finished = value
  buttons[0].get_child(1).text = "Новая поездка" if value else "Меню"

func set_paused(value: bool) -> void:
  paused = value
  panel.visible = value
  buttons[0].visible = not value
  buttons[1].visible = not value
  buttons[2].get_child(1).text = "Понятно" if intro else "Продолжить игру"
  buttons[3].visible = not intro

func update_hover(left: XRController3D, right: XRController3D, distance: float) -> void:
  var left_button := _button_at(left.global_position, -left.global_basis.z, distance) if left.get_is_active() else -1
  var right_button := _button_at(right.global_position, -right.global_basis.z, distance) if right.get_is_active() else -1
  for i in range(buttons.size()):
    var surface: MeshInstance3D = buttons[i].get_child(0)
    surface.material_override.albedo_color = HOVER_COLOR if i in [left_button, right_button] else BUTTON_COLOR

func click(from: Vector3, direction: Vector3, distance: float) -> bool:
  var button := _button_at(from, direction, distance)
  if button < 0:
    return false
  if button == 0 and finished:
    restart_requested.emit()
  elif button % 2 == 0:
    pause_requested.emit()
  else:
    center_requested.emit()
  return true

func _button_at(from: Vector3, direction: Vector3, distance: float) -> int:
  for i in range(2 if paused else 0, 4 if paused else 2):
    var button := buttons[i]
    if not button.is_visible_in_tree():
      continue
    var start := button.to_local(from)
    var end := button.to_local(from + direction * distance)
    if start.z <= 0.0 or end.z >= 0.0:
      continue
    var hit := start.lerp(end, start.z / (start.z - end.z))
    if absf(hit.x) <= BUTTON_SIZE.x * 0.5 and absf(hit.y) <= BUTTON_SIZE.y * 0.5:
      return i
  return -1

func _button(parent: Node3D, caption: String, at: Vector3) -> void:
  var button := Node3D.new()
  parent.add_child(button)
  button.position = at
  buttons.append(button)
  _background(button, BUTTON_SIZE, BUTTON_COLOR, 111)
  _label(button, caption, Vector3(0, 0, 0.004), 26)

func _background(parent: Node3D, size: Vector2, color: Color, priority: int) -> void:
  var surface := MeshInstance3D.new()
  var quad := QuadMesh.new()
  quad.size = size
  surface.mesh = quad
  var material := StandardMaterial3D.new()
  material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
  material.albedo_color = color
  material.no_depth_test = true
  material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
  material.render_priority = priority
  surface.material_override = material
  parent.add_child(surface)

func _label(parent: Node3D, content: String, at: Vector3, size: int) -> Label3D:
  var label := Label3D.new()
  label.text = content
  label.font_size = size
  label.pixel_size = 0.00105
  label.no_depth_test = true
  label.render_priority = 112
  parent.add_child(label)
  label.position = at
  return label

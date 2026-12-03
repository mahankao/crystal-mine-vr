extends Node3D
## Mechanical controls mounted in cart coordinates.

signal drive_requested
signal brake_requested(amount: float)

const GRAB_RADIUS := 0.19
const STROKE := 0.18
var levers: Array[Node3D] = []
var grips: Array[MeshInstance3D] = []
var held := -1
var hand: XRController3D
var grab_position := Vector3.ZERO
var stroke_ready := true
var return_tweens: Dictionary = {}

func _ready() -> void:
  _make_lever("Ход", Vector3(0.39, 0.84, 0.40), Color("c89850"))
  _make_lever("Тормоз", Vector3(-0.39, 0.84, 0.40), Color("a6473b"))

func _make_lever(caption: String, mount: Vector3, color: Color) -> void:
  var steel := Color("555b61")
  _cylinder(self, mount, 0.12, 0.08, steel)
  var pivot := Node3D.new()
  add_child(pivot)
  pivot.position = mount + Vector3.UP * 0.04
  pivot.rotation.x = -0.22
  levers.append(pivot)
  _cylinder(pivot, Vector3.UP * 0.16, 0.026, 0.32, steel)
  var grip := _cylinder(pivot, Vector3.UP * 0.34, 0.043, 0.22, color)
  grip.rotation.z = PI / 2.0
  grips.append(grip)
  var label := Label3D.new()
  label.text = caption
  label.font_size = 34
  label.pixel_size = 0.0016
  label.position = mount + Vector3(0, 0.48, -0.08)
  add_child(label)

func _cylinder(parent: Node3D, at: Vector3, radius: float, length: float, color: Color) -> MeshInstance3D:
  var part := MeshInstance3D.new()
  var mesh := CylinderMesh.new()
  mesh.top_radius = radius
  mesh.bottom_radius = radius
  mesh.height = length
  part.mesh = mesh
  var material := StandardMaterial3D.new()
  material.albedo_color = color
  material.metallic = 0.45
  part.material_override = material
  parent.add_child(part)
  part.position = at
  return part

func try_grab(controller: XRController3D, at: Vector3) -> bool:
  if held == 1 or hand == controller:
    return false
  var best := GRAB_RADIUS
  var candidate := -1
  # The other hand can take over with the brake while the drive is held.
  for i in range(1 if held == 0 else 0, grips.size()):
    var grip := grips[i]
    var closest := Geometry3D.get_closest_point_to_segment(at, grip.to_global(Vector3.DOWN * 0.11), grip.to_global(Vector3.UP * 0.11))
    var distance := at.distance_to(closest)
    if distance < best:
      candidate = i
      best = distance
  if candidate < 0:
    return false
  release()
  held = candidate
  if return_tweens.has(held):
    return_tweens[held].kill()
  hand = controller
  grab_position = to_local(at)
  stroke_ready = true
  return true

func move_grip(at: Vector3, delta: float) -> void:
  var motion := to_local(at) - grab_position
  var pull := -motion.z if held == 0 else motion.z
  var amount := clampf(inverse_lerp(0.02, STROKE, pull), 0.0, 1.0)
  var angle := -0.22 + (-1.0 if held == 0 else 1.0) * amount * 0.55
  levers[held].rotation.x = lerpf(levers[held].rotation.x, angle, 1.0 - exp(-delta * 20.0))
  if held == 0:
    if stroke_ready and amount >= 0.72:
      stroke_ready = false
      drive_requested.emit()
    elif amount < 0.25:
      stroke_ready = true
  else:
    brake_requested.emit(amount)

func release() -> void:
  if held >= 0:
    var pivot := levers[held]
    var tween := create_tween()
    return_tweens[held] = tween
    tween.tween_property(pivot, "rotation:x", -0.22, 0.15)
  held = -1
  hand = null

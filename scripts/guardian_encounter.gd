extends Node3D
## Coordinates the encounter without changing the authored labyrinth or rails.

signal state_changed(state: String)

@export_range(0.5, 5.0, 0.05) var chase_speed := 2.4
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
const NOTICE_RANGE := 18.0
const CONFIRM_RANGE := 13.0
const REFUGE_DEPTH := 6.0
const PATROL_SPEED := 1.45
const SEARCH_TIME := 4.0
const RETREAT_CLEARANCE := 3.6
const STUCK_SECONDS := 0.85
const MIN_PROGRESS := 0.12

var state := "inactive"
var state_elapsed := 0.0
var release_remaining := 0.0
var early_requested := false
var early_completed := false
var final_unlocked := false
var final_trial := false
var final_resolved := false
var grace_duration := 30.0
var grant_grace := false
var retreat_origin := Vector3.ZERO
var retreat_player := Vector3.ZERO
var retreat_direction := Vector3.ZERO
var route_destination := Vector3.ZERO
var watched_waypoint := Vector3.INF
var best_waypoint_distance := INF
var recovery_tries := 0
var avoidance_side := 1.0
var recovery_hold := 0.0
var patrol_neighbors := {}
var patrol_goal := -1
var patrol_previous := -1
var patrol_recovering := false
var last_seen := Vector3.ZERO
var player_visible := false
var path_finished := true
var body: CharacterBody3D
var golem: Node3D
var offering: Marker3D
var delivery_zone: MeshInstance3D
var tension: AudioStreamPlayer3D
var chase_path := PackedVector3Array()
var path_index := 0
var repath_clock := 0.0
var blocked_clock := 0.0
var approach_target := Vector3.ZERO
var approach_attempt := 0
var trial_root: Node3D
var trial_label: Label3D
var choices: Array[Node3D] = []
var selected_choice := 0
var transferring := false
var transfer_clock := 0.0
var lights: Array[OmniLight3D] = []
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
  grace_duration = maxf(30.0, float(ProjectSettings.get_setting("gameplay/final_grace_seconds", 30.0)))
  navigator.configure(game.layout)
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
  tension = AudioStreamPlayer3D.new()
  tension.stream = load("res://assets/audio/guardian_tension.wav")
  tension.position.y = 1.4
  tension.unit_size = 5.0
  tension.max_distance = 28.0
  tension.volume_db = -40.0
  body.add_child(tension)
  for node in game.get_node("ModularMine").find_children("*", "OmniLight3D", true, false):
    lights.append(node)
  for node in game.get_node("ModularMine").get_children():
    if node is MeshInstance3D or node is MultiMeshInstance3D:
      var bounds: AABB = node.get_aabb()
      scenery.append({"node": node, "center": node.to_global(bounds.get_center()), "radius": bounds.size.length() * 0.5 * node.global_basis.get_scale().length(), "enabled": node.visible})
  _update_culling()
  _make_fade()
  if encounter_enabled:
    _install_cave_collision()
    for id in game.neighbors:
      if _is_terminal(id):
        continue
      var through: Array = game.neighbors[id].filter(func(other: int) -> bool: return not _is_terminal(other))
      patrol_neighbors[id] = through
    # Start beyond the first junction on the patrol network.
    var first_junction: int = game.neighbors[game.layout.entrance][0]
    patrol_previous = first_junction
    patrol_goal = patrol_neighbors[first_junction][0]
    body.global_position = _station_position(patrol_goal)
    body.show()
    _return_to_patrol()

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

func record_crystal(id: int) -> void:
  var ore: Array = game.layout.ore[id]
  memory.record({"id": id, "name": ore[0], "color": ore[2]})
  if encounter_enabled and game.crystals >= game.crystal_goal:
    final_unlocked = true

func exit_unlocked() -> bool:
  return not encounter_enabled or final_resolved and state != "retreating"

func _passive() -> bool:
  return early_requested and not final_unlocked

func _is_terminal(id: int) -> bool:
  return game.neighbors[id].size() == 1

func _station_position(id: int) -> Vector3:
  return game.to_global(game.layout.points[id])

func _refuge_branch() -> int:
  var from: int = game.current_node
  var to: int = game.target_node if game.moving else from
  for id in [from, to]:
    if id == game.layout.entrance or id not in game.layout.ore or not _is_terminal(id):
      continue
    return id
  return -1

func _in_refuge() -> bool:
  var branch := _refuge_branch()
  if branch < 0:
    return false
  if not game.moving:
    return game.cart.global_position.distance_to(_station_position(game.neighbors[branch][0])) >= REFUGE_DEPTH
  var depth: float = game.travel_distance if branch == game.target_node else game.travel_length - game.travel_distance
  return depth >= REFUGE_DEPTH

func _has_line_of_sight() -> bool:
  var eye := body.global_position + Vector3.UP * 1.45
  var target: Vector3 = game.cart.global_position + Vector3.UP * 1.4
  var ray := PhysicsRayQueryParameters3D.create(eye, target, 2 | 16)
  return get_world_3d().direct_space_state.intersect_ray(ray).is_empty()

func _return_to_patrol() -> void:
  player_visible = false
  golem.set_chasing(false)
  golem.play_state("walk")
  _set_state("patrol")
  _next_patrol_route()

func _next_patrol_route() -> void:
  var nearest := -1
  var nearest_distance := INF
  if path_finished and not patrol_recovering and patrol_goal >= 0 and body.global_position.distance_to(_station_position(patrol_goal)) < 0.6:
    nearest = patrol_goal
  else:
    for id in patrol_neighbors:
      var distance := body.global_position.distance_squared_to(_station_position(id))
      if distance < nearest_distance:
        nearest = id
        nearest_distance = distance
  if nearest < 0:
    return
  var options: Array = patrol_neighbors[nearest].duplicate()
  if options.is_empty():
    return
  if options.size() > 1:
    options.erase(patrol_goal if patrol_recovering else patrol_previous)
  patrol_previous = nearest
  patrol_goal = options.pick_random()
  patrol_recovering = false
  _repath(_station_position(patrol_goal))

func _retreat() -> void:
  _set_state("retreating")
  golem.set_chasing(false)
  golem.play_state("walk")
  var origin := body.global_position
  var cart_position: Vector3 = game.cart.global_position
  var best := -INF
  var target := origin
  for id in patrol_neighbors:
    var candidate := _station_position(id)
    var path: PackedVector3Array = navigator.find_path(game.to_local(origin), game.to_local(candidate))
    var length := Navigator.length(path)
    if length < RETREAT_CLEARANCE:
      continue
    var first_step: Vector3 = game.to_global(path[mini(5, path.size() - 1)])
    var cleared := first_step.distance_to(cart_position) - origin.distance_to(cart_position)
    var score := cleared * 6.0 - length * 0.12
    if score > best:
      best = score
      target = candidate
  _repath(target)

func _finish_retreat() -> void:
  if final_resolved:
    _start_final_chase()
    if not game.moving and game.current_node == game.layout.exit:
      game._arrive()
  else:
    _return_to_patrol()
    game._set_status("Хранитель ушёл. Продолжайте добычу.")

func _start_safe_retreat() -> void:
  retreat_origin = body.global_position
  retreat_player = game.cart.global_position
  retreat_direction = game.get_view_camera().global_basis.z
  retreat_direction.y = 0.0
  if retreat_direction.is_zero_approx():
    retreat_direction = game.cart.global_basis.z
  retreat_direction = retreat_direction.normalized()
  var best := -INF
  chase_path.clear()
  path_index = 0
  for id in patrol_neighbors:
    var path: PackedVector3Array = navigator.find_path(game.to_local(retreat_origin), game.to_local(_station_position(id)))
    var candidate := PackedVector3Array()
    var previous := retreat_origin
    for point in path:
      var waypoint: Vector3 = game.to_global(point)
      if candidate.is_empty() and waypoint.distance_to(retreat_origin) < 0.65:
        continue
      if not _safe_retreat_step(previous, waypoint, retreat_player):
        break
      candidate.append(waypoint)
      previous = waypoint
      var offset := waypoint - retreat_origin
      var progress := offset.dot(retreat_direction)
      var first_step := (candidate[0] - retreat_origin).dot(retreat_direction)
      # Prefer an outward route that immediately heads opposite the view.
      # A closed corridor can leave only an outward route on the other side.
      var score := (100.0 if progress > 0.0 else 0.0) + (20.0 if first_step >= 0.0 else 0.0) + progress
      if score > best:
        best = score
        chase_path = candidate.duplicate()
      if offset.length() >= RETREAT_CLEARANCE * 2.0:
        break
  path_finished = chase_path.is_empty()
  golem.play_state("idle" if path_finished else "walk")
  release_remaining = grace_duration
  _set_state("grace")
  game._set_status("Путь свободен. У вас %.0f с защиты." % release_remaining)
  if not game.moving and game.current_node == game.layout.exit:
    game._arrive()

func _safe_retreat_step(from: Vector3, to: Vector3, player: Vector3) -> bool:
  var offset := from - player
  var step := to - from
  offset.y = 0.0
  step.y = 0.0
  return offset.dot(step) >= -0.001

func _stop_safe_retreat() -> void:
  chase_path.clear()
  path_finished = true
  golem.set_footsteps_enabled(false)
  golem.play_state("idle")

func _start_final_chase() -> void:
  if grant_grace:
    return
  _set_state("final_chase")
  golem.set_chasing(true)
  _repath(game.cart.global_position)
  game._set_status("Хранитель начал погоню. К выходу!")

func advance(delta: float) -> void:
  if game == null or get_tree().paused:
    return
  culling_clock += delta
  if culling_clock >= 0.5:
    culling_clock = 0.0
    _update_culling()
  state_elapsed += delta
  if tension.playing:
    var distance := body.global_position.distance_to(game.cart.global_position)
    var proximity := 1.0 - smoothstep(3.0, NOTICE_RANGE, distance)
    tension.volume_db = move_toward(tension.volume_db, lerpf(-42.0, -12.0, proximity), delta * 30.0)
  if state == "grace":
    release_remaining = maxf(0.0, release_remaining - delta)
    if release_remaining <= 0.0:
      _stop_safe_retreat()
      _set_state("released")
  elif state == "trial":
    if transferring:
      transfer_clock -= delta
      if transfer_clock <= 0.0:
        transferring = false
        _show_options()
      return
    memory.tick(delta)
    if memory.failed:
      fail("Время истекло")
      return
    _update_trial_label()
  elif state == "reward" and state_elapsed >= 1.0:
    _release_player()
  elif state == "attacking":
    var opacity := clampf((state_elapsed - 0.55) / 1.2, 0.0, 1.0)
    _fade_to(opacity)
    if state_elapsed >= 1.85:
      _set_state("defeat")
      defeat_label.show()
      vr_defeat.show()

func _physics_process(delta: float) -> void:
  if game == null or get_tree().paused or state in ["inactive", "escaped", "defeat", "released"]:
    return
  player_guard.global_position = game.cart.global_position
  head_guard.global_position = game.get_view_camera().global_position
  if pending_mouse:
    pending_mouse = false
    _perform_mouse_pick(mouse_position)
  if state in ["patrol", "suspicious", "chasing", "searching"]:
    _update_hunt(delta)
  if state == "braking" and (not game.moving or game.speed < 0.02):
    if final_resolved:
      _defeat("Хранитель догнал вас у выхода")
    else:
      _prepare_approach()
  var desired := Vector3.ZERO
  var navigating := state in ["patrol", "suspicious", "chasing", "searching", "approaching", "retreating", "grace", "final_chase"]
  if navigating and path_index < chase_path.size():
    var next := chase_path[path_index]
    var offset := next - body.global_position
    offset.y = 0
    while offset.length() < 0.18 and path_index < chase_path.size() - 1:
      path_index += 1
      next = chase_path[path_index]
      offset = next - body.global_position
      offset.y = 0
    path_finished = path_index == chase_path.size() - 1 and offset.length() < 0.18
    var movement_speed := chase_speed if state in ["chasing", "final_chase"] else PATROL_SPEED
    desired = offset.normalized() * minf(movement_speed, offset.length() / maxf(delta, 0.001))
    if offset.length() > 0.04:
      body.rotation.y = lerp_angle(body.rotation.y, _yaw_to(offset), minf(1.0, delta * 6.0))
  recovery_hold = maxf(0.0, recovery_hold - delta)
  if state == "final_chase" and recovery_hold == 0.0:
    repath_clock += delta
    if repath_clock >= repath_interval:
      repath_clock = 0.0
      _repath(game.cart.global_position)
  var old := body.global_position
  var blocked_by_player := false
  if (state == "final_chase" or state == "chasing" and player_visible and not _in_refuge()) and not memory.history.is_empty():
    if _motion_near_player(old, old + desired * delta, _capture_radius()) and _has_line_of_sight():
      capture()
      desired = Vector3.ZERO
  elif state == "approaching" and _motion_near_player(old, old + desired * delta, 1.75):
    blocked_by_player = true
    desired = Vector3.ZERO
  if state == "grace" and not path_finished:
    var next_position := old + desired * delta
    if not _safe_retreat_step(old, next_position, retreat_player) or not _safe_retreat_step(old, next_position, game.cart.global_position):
      desired = Vector3.ZERO
      _stop_safe_retreat()
  if navigating and not desired.is_zero_approx() and blocked_clock > 0.25 and state != "grace":
    desired = _steer(desired, delta)
  body.velocity = Vector3(desired.x, body.velocity.y - 9.8 * delta, desired.z)
  body.move_and_slide()
  var displacement := body.global_position - old
  var travelled := Vector2(displacement.x, displacement.z).length()
  golem.set_footsteps_enabled(travelled > 0.001 and navigating)
  if state == "grace" and (path_finished or (not desired.is_zero_approx() and travelled < 0.001)):
    _stop_safe_retreat()
  if navigating and state not in ["approaching", "grace"]:
    _recover_if_stalled(delta)
  if state == "retreating" and body.global_position.distance_to(game.cart.global_position) >= RETREAT_CLEARANCE:
    _finish_retreat()
  if state in ["trial", "reward", "attacking"]:
    var toward_player: Vector3 = game.get_view_camera().global_position - body.global_position
    body.rotation.y = lerp_angle(body.rotation.y, _yaw_to(toward_player), minf(1.0, delta * 4.0))
  if state == "approaching":
    var remaining := body.global_position - approach_target
    remaining.y = 0
    if remaining.length() < 0.3:
      begin_trial()
    elif (desired.length() > 0.1 or blocked_by_player or path_finished) and travelled < 0.002:
      blocked_clock += delta
      if blocked_clock > 0.7:
        # Never fall back through the seated player. Try the other side,
        # then conduct the same trial from the last safe nearby position.
        if approach_attempt == 0:
          approach_attempt = 1
          approach_target = _viewer_front_position()
          _repath(approach_target, chase_path[path_index] if path_index < chase_path.size() else approach_target)
        else:
          begin_trial()
        blocked_clock = 0.0
    else:
      blocked_clock = 0.0

func _steer(desired: Vector3, delta: float) -> Vector3:
  var probe := desired.normalized() * maxf(0.16, desired.length() * delta)
  var collision := KinematicCollision3D.new()
  if not body.test_move(body.global_transform, probe, collision, 0.002) or absf(collision.get_normal().y) > 0.55:
    return desired
  for angle in [0.55, 1.05, 1.48, -0.55, -1.05, -1.48]:
    var alternative := desired.rotated(Vector3.UP, angle * avoidance_side)
    if not body.test_move(body.global_transform, alternative.normalized() * probe.length(), null, 0.002):
      return alternative
  return desired # Let the character body slide along the collision surface.

func _try_local_bypass() -> bool:
  if path_index >= chase_path.size() - 3:
    return false
  var start := body.global_position
  var next := chase_path[path_index]
  var ahead := next - start
  ahead.y = 0.0
  if ahead.length() < 0.05:
    return false

  var end_index := path_index + 1
  while end_index < chase_path.size() - 1 and start.distance_to(chase_path[end_index]) < 2.8:
    end_index += 1
  var end := chase_path[end_index]
  end.y = start.y
  var tangent := end - next
  tangent.y = 0.0
  var side := Vector3.UP.cross(tangent.normalized())
  for width in [0.65, 0.85, 1.10, 1.40, 1.75]:
    for direction in [avoidance_side, -avoidance_side]:
      var offset: Vector3 = side * float(width) * float(direction)
      var corner := start + offset
      var parallel := end + offset
      if not _segment_clear(start, corner) or not _segment_clear(corner, parallel) or not _segment_clear(parallel, end):
        continue
      var rest := chase_path.slice(end_index)
      chase_path = PackedVector3Array([corner, parallel])
      chase_path.append_array(rest)
      path_index = 0
      path_finished = false
      return true
  return false

func _segment_clear(from: Vector3, to: Vector3) -> bool:
  var pose := body.global_transform
  pose.origin = from + Vector3.UP * 0.18
  return not body.test_move(pose, to - from, null, 0.002)

func _recover_if_stalled(delta: float) -> void:
  var waypoint: Vector3 = chase_path[path_index] if path_index < chase_path.size() else route_destination
  var offset := waypoint - body.global_position
  offset.y = 0.0
  var distance := offset.length()
  if not waypoint.is_equal_approx(watched_waypoint) or distance < best_waypoint_distance - MIN_PROGRESS:
    watched_waypoint = waypoint
    best_waypoint_distance = distance
    blocked_clock = 0.0
    return
  if path_finished and state not in ["retreating", "final_chase"]:
    return
  blocked_clock += delta
  if blocked_clock < STUCK_SECONDS:
    return
  blocked_clock = 0.0
  recovery_tries += 1
  avoidance_side *= -1.0
  recovery_hold = 1.25
  if _try_local_bypass():
    recovery_hold = 3.0
    return
  if state in ["patrol", "grace"] or state == "searching" and recovery_tries > 1:
    patrol_recovering = true
    _next_patrol_route()
  else:
    var obstruction: Vector3 = chase_path[path_index] if path_index < chase_path.size() else route_destination
    _repath(route_destination, obstruction)
    if chase_path.is_empty() and state == "retreating":
      _retreat()

func _update_hunt(delta: float) -> void:
  if _passive():
    if state != "patrol":
      _return_to_patrol()
    elif path_finished:
      _next_patrol_route()
    return
  if recovery_hold > 0.0:
    return
  var hidden := _in_refuge()
  if hidden and state in ["suspicious", "chasing"]:
    _start_search()
  if path_finished and (state == "patrol" or (state == "searching" and hidden)):
    _next_patrol_route()
  if state == "searching" and state_elapsed >= SEARCH_TIME:
    tension.stop()
    _return_to_patrol()
    return
  repath_clock += delta
  if repath_clock < repath_interval:
    return
  repath_clock = 0.0
  var distance := body.global_position.distance_to(game.cart.global_position)
  if final_unlocked and not final_resolved and game.current_node == game.layout.exit and not game.moving:
    player_visible = _has_line_of_sight()
    _set_state("chasing")
    _repath(game.cart.global_position)
    return
  player_visible = distance <= NOTICE_RANGE and not hidden and _has_line_of_sight()
  if not player_visible:
    if state in ["suspicious", "chasing"]:
      _start_search()
    return
  if state in ["patrol", "searching"]:
    _set_state("suspicious")
    if not tension.playing:
      tension.volume_db = -42.0
      tension.play()
  elif state == "suspicious" and distance <= CONFIRM_RANGE:
    _set_state("chasing")
    golem.set_chasing(true)
    golem.play_roar()
    if not tension.playing:
      tension.play()
  last_seen = game.cart.global_position
  var branch := _refuge_branch()
  if branch >= 0:
    # At the mouth the cart can still be seen. Do not follow it down the siding.
    last_seen = _station_position(game.neighbors[branch][0])
  _repath(last_seen)

func _start_search() -> void:
  player_visible = false
  golem.set_chasing(false)
  golem.play_state("walk")
  _set_state("searching")
  _repath(last_seen)

func _repath(destination: Vector3, obstruction := Vector3.INF) -> void:
  route_destination = destination
  var from: Vector3 = game.to_local(body.global_position)
  var to: Vector3 = game.to_local(destination)
  chase_path = navigator.find_path(from, to) if obstruction == Vector3.INF else navigator.detour(from, to, game.to_local(obstruction))
  for i in range(chase_path.size()):
    chase_path[i] = game.to_global(chase_path[i])
  path_index = 0
  if chase_path.size() > 1 and body.global_position.distance_to(chase_path[0]) < 0.65:
    path_index = 1
  path_finished = chase_path.is_empty()

func capture() -> void:
  if grant_grace or state not in ["chasing", "final_chase"] or _passive():
    return
  if not final_resolved:
    final_trial = final_unlocked
    if not final_trial:
      early_requested = true
  golem.stop_sounds()
  golem.set_chasing(false)
  tension.stop()
  _set_state("braking")
  game._set_status("Хранитель снова догнал вас. Плавная остановка…" if final_resolved else "Хранитель догнал вагонетку. Приготовьтесь вспомнить порядок кристаллов.")

func _prepare_approach() -> void:
  approach_target = _viewer_front_position()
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
  if grant_grace:
    return
  golem.set_chasing(false)
  golem.play_state("trial")
  var palette: Array = []
  for id in game.layout.ore:
    var ore: Array = game.layout.ore[id]
    palette.append({"id": id, "name": ore[0], "color": ore[2]})
  memory.start_trial(palette, -1, 3 if final_trial else 1)
  _set_state("trial")
  _show_options()
  game._set_status("Хват — взять кристалл · отпустите над светящимся кольцом" if game.xr_active else "1–5 / ЛКМ — выбрать · E / Пробел — ответить")

func _show_options() -> void:
  _clear_choices()
  game.pickaxe.hide()
  trial_root = Node3D.new()
  trial_root.name = "MemoryTrial"
  add_child(trial_root)
  var camera: Camera3D = game.get_view_camera()
  var forward := -camera.global_basis.z
  forward.y = 0
  if forward.length_squared() < 0.12:
    forward = -game.cart.global_basis.z
  forward = forward.normalized()
  var physical: bool = game.xr_active and game.xr_rig.physical_interactions
  var reach := 0.62 if physical else 1.15
  var height := 0.37 if physical else 0.25
  trial_root.global_position = camera.global_position + forward * reach - Vector3.UP * height
  trial_root.rotation.y = atan2(-forward.x, -forward.z)
  trial_label = _label("", Vector3(0, 0.46 if physical else 0.60, 0), 0.0008 if physical else 0.0015)
  trial_root.add_child(trial_label)
  var options: Array = memory.options()
  for i in range(options.size()):
    var choice := Node3D.new()
    choice.name = "Choice_%d" % (i + 1)
    choice.set_meta("guardian_choice", i)
    choice.position = Vector3((i - 2) * (0.18 if physical else 0.37), 0, 0)
    trial_root.add_child(choice)
    game._crystal_mesh(choice, Vector3.ZERO, 0.067 if physical else 0.12, 0.20 if physical else 0.36, options[i].color)
    choice.get_child(0).material_override.no_depth_test = true
    var collision := Area3D.new()
    collision.collision_layer = 4
    collision.collision_mask = 0
    var shape := CollisionShape3D.new()
    var sphere := SphereShape3D.new()
    sphere.radius = 0.10 if physical else 0.18
    shape.shape = sphere
    shape.position.y = 0.10 if physical else 0.18
    collision.add_child(shape)
    choice.add_child(collision)
    var caption_text: String = options[i].name if physical else "%d\n%s" % [i + 1, options[i].name]
    var caption := _label(caption_text, Vector3(0, -0.09 if physical else -0.13, 0), 0.00075 if physical else 0.0011)
    caption.width = 220 if physical else 260
    caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    caption.no_depth_test = true
    choice.add_child(caption)
    choices.append(choice)
  selected_choice = 0
  if not physical:
    select_choice(0)
  if game.xr_active:
    game.xr_rig.set_trial_targets(choices)
    # The golem's body can remain across the rails. Its receiving ring stays
    # within reach of the seated player even when the approach was obstructed.
    delivery_zone = MeshInstance3D.new()
    var ring := TorusMesh.new()
    ring.inner_radius = 0.14
    ring.outer_radius = 0.19
    delivery_zone.mesh = ring
    delivery_zone.material_override = game._mat(Color("e9b86b"), 0.15, true)
    trial_root.add_child(delivery_zone)
    delivery_zone.position = Vector3(0, -0.15, 0.28) if physical else Vector3(0, -0.02, 0.67)
    var prompt := _label("Передать", Vector3(0, -0.11, 0), 0.0009)
    delivery_zone.add_child(prompt)
    game.xr_rig.set_delivery_target(delivery_zone)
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
  if not is_instance_valid(offered):
    return
  if not memory.answer(index):
    fail("Неверный кристалл")
    return
  if game.xr_active:
    game.xr_rig.set_trial_targets()
  transferring = true
  transfer_clock = 0.55
  if not (final_trial and memory.completed):
    create_tween().tween_property(offered, "global_position", offering.global_position, 0.45)
  if is_instance_valid(delivery_zone):
    delivery_zone.material_override = game._mat(Color("83ed9b"), 0.15, true)
  trial_label.text = "Кристалл принят"
  if memory.completed:
    if final_trial:
      final_resolved = true
      grant_grace = true
    elif not early_completed:
      early_completed = true
      game.donate_crystal(memory.current_options[index].name)
    reward()

func reward() -> void:
  if grant_grace:
    _release_player()
  else:
    _set_state("reward")
    game._set_status("Ответы верны. Хранитель отпускает вас.")

func fail(reason: String) -> void:
  if state != "trial" or memory.completed or grant_grace:
    return
  if final_trial:
    final_resolved = true
    grant_grace = false
  game._set_status(reason + ". Хранитель отходит.")
  _release_player()

func _release_player() -> void:
  _clear_choices()
  game.pickaxe.show()
  tension.stop()
  transferring = false
  player_visible = false
  last_seen = game.cart.global_position
  if final_resolved:
    game._plan_escape()
  if grant_grace:
    golem.stop_sounds()
    golem.set_chasing(false)
    _start_safe_retreat()
  else:
    _retreat()
    if game.moving:
      game.requested_speed = 0.0

func _defeat(reason: String) -> void:
  if grant_grace or state != "braking" or not final_resolved:
    return
  _clear_choices()
  tension.stop()
  golem.set_chasing(false)
  golem.play_state("attack")
  game.finished = true
  defeat_label.text = "ПОРАЖЕНИЕ\n%s\nR — начать заново" % reason
  vr_defeat.text = "ПОРАЖЕНИЕ\n%s\nНовая поездка доступна на экранчике" % reason
  _set_state("attacking")

func escape() -> void:
  _clear_choices()
  tension.stop()
  golem.stop_sounds()
  body.hide()
  _set_state("escaped")

func blocks_controls() -> bool:
  return state in ["braking", "approaching", "trial", "reward", "attacking", "defeat"] or state == "retreating"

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
  pending_mouse = false
  if game != null and game.xr_active:
    game.xr_rig.set_trial_targets()
    game.xr_rig.set_delivery_target(null)
  delivery_zone = null
  choices.clear()
  if is_instance_valid(trial_root):
    trial_root.hide()
    trial_root.queue_free()
  trial_root = null

func _update_trial_label() -> void:
  if is_instance_valid(trial_label) and not memory.completed:
    trial_label.text = "ХРАНИТЕЛЬ ШАХТЫ · %d / %d\nОтдай кристалл, добытый %d-м\nОсталось %.0f с · выберите и передайте" % [memory.current_round + 1, memory.question_indices.size(), memory.ordinal(), ceilf(memory.time_remaining)]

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
  direction.y = 0
  toward.y = 0
  if direction.normalized().dot(toward.normalized()) > 0.25:
    # A player returning toward the golem needs braking room as well as
    # the exclusion radius; a fixed 3.5 m catch alone is too late at cruise.
    return maxf(capture_distance, game.speed * game.speed / (2.0 * game.ACCELERATION) + 2.2)
  return capture_distance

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

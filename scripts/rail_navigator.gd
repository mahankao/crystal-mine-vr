extends RefCounted

var graph := AStar3D.new()
var point_ids := {}

func configure(layout: Dictionary) -> void:
  graph.clear()
  point_ids.clear()
  for route in layout.routes.values():
    var previous := -1
    for position in route:
      var key: Vector3 = position.snapped(Vector3.ONE * 0.001)
      var id: int
      if point_ids.has(key):
        id = point_ids[key]
      else:
        id = graph.get_available_point_id()
        point_ids[key] = id
        graph.add_point(id, position)
      if previous != -1 and previous != id and not graph.are_points_connected(previous, id):
        graph.connect_points(previous, id)
      previous = id

func find_path(from: Vector3, to: Vector3) -> PackedVector3Array:
  if graph.get_point_count() == 0:
    return PackedVector3Array()
  return graph.get_point_path(graph.get_closest_point(from), graph.get_closest_point(to))

func detour(from: Vector3, to: Vector3, obstruction: Vector3) -> PackedVector3Array:
  var start := graph.get_closest_point(from)
  var blocked := graph.get_closest_point(obstruction)
  if start < 0 or blocked < 0:
    return PackedVector3Array()
  if start != blocked and graph.are_points_connected(start, blocked):
    graph.disconnect_points(start, blocked)
    var alternative := find_path(from, to)
    graph.connect_points(start, blocked)
    if not alternative.is_empty():
      return alternative
  var neighbors := graph.get_point_connections(start)
  for neighbor in neighbors:
    if neighbor != blocked:
      return PackedVector3Array([graph.get_point_position(neighbor)])
  return find_path(from, to)

static func length(path: PackedVector3Array) -> float:
  var result := 0.0
  for i in range(1, path.size()):
    result += path[i - 1].distance_to(path[i])
  return result

static func behind(trail: PackedVector3Array, gap: float) -> Vector3:
  if trail.is_empty():
    return Vector3.ZERO
  for i in range(trail.size() - 1, 0, -1):
    var distance := trail[i].distance_to(trail[i - 1])
    if distance >= gap:
      return trail[i].lerp(trail[i - 1], gap / maxf(distance, 0.001))
    gap -= distance
  return trail[0]

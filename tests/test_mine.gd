extends SceneTree

var failures := 0

func check(ok: bool, message: String) -> void:
  if not ok:
    failures += 1
    push_error(message)

func _initialize() -> void:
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
  if failures == 0:
    print("PASS: connected modular labyrinth and traversable rail routes")
  quit(1 if failures else 0)

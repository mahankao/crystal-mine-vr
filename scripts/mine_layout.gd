class_name MineLayout
extends RefCounted

const TILE := 6.0
const TRACK_HEIGHT := 0.45
const ENTRANCE := Vector2i(0, 2)
const EXIT := Vector2i(0, -34)
const BRANCH_ENDS := [Vector2i(-8, -7), Vector2i(9, -7), Vector2i(-14, -13), Vector2i(6, -13), Vector2i(-1, -19), Vector2i(12, -19), Vector2i(-14, -25), Vector2i(8, -25), Vector2i(-5, -31)]

static func edge_key(a: int, b: int) -> String:
  return "%d-%d" % [mini(a, b), maxi(a, b)]

static func world(cell: Vector2i) -> Vector3:
  return Vector3(cell.x * TILE, TRACK_HEIGHT, cell.y * TILE)

static func build() -> Dictionary:
  var cells := {}
  # An authored main shaft, four reconnecting loops, nine side workings.
  var corridors := [
    [Vector2i(0, 2), Vector2i(0, -4), Vector2i(-4, -4), Vector2i(-4, -10), Vector2i(2, -10), Vector2i(2, -16), Vector2i(-4, -16), Vector2i(-4, -22), Vector2i(4, -22), Vector2i(4, -28), Vector2i(0, -28), Vector2i(0, -34)],
    [Vector2i(0, -4), Vector2i(5, -4), Vector2i(5, -10), Vector2i(2, -10)],
    [Vector2i(-4, -10), Vector2i(-10, -10), Vector2i(-10, -16), Vector2i(-4, -16)],
    [Vector2i(2, -16), Vector2i(8, -16), Vector2i(8, -22), Vector2i(4, -22)],
    [Vector2i(-4, -22), Vector2i(-10, -22), Vector2i(-10, -28), Vector2i(0, -28)],
    [Vector2i(-4, -7), Vector2i(-8, -7)],
    [Vector2i(5, -7), Vector2i(9, -7)],
    [Vector2i(-10, -13), Vector2i(-14, -13)],
    [Vector2i(2, -13), Vector2i(6, -13)],
    [Vector2i(-1, -16), Vector2i(-1, -19)],
    [Vector2i(8, -19), Vector2i(12, -19)],
    [Vector2i(-10, -25), Vector2i(-14, -25)],
    [Vector2i(4, -25), Vector2i(8, -25)],
    [Vector2i(0, -31), Vector2i(-5, -31)],
  ]
  for line in corridors:
    for i in range(line.size() - 1):
      var a: Vector2i = line[i]
      var b: Vector2i = line[i + 1]
      var step := Vector2i(signi(b.x - a.x), signi(b.y - a.y))
      while a != b:
        var next := a + step
        if not cells.has(a):
          cells[a] = []
        if not cells.has(next):
          cells[next] = []
        if next not in cells[a]:
          cells[a].append(next)
          cells[next].append(a)
        a = next
  var station_cells: Array = []
  for cell in cells:
    if cells[cell].size() != 2 or cell == ENTRANCE or cell == EXIT:
      station_cells.append(cell)
  station_cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y > b.y if a.y != b.y else a.x < b.x)
  var station_ids := {}
  var points := {}
  var names := {}
  var ore := {}
  var ore_names := ["Аметист", "Сапфир", "Изумруд", "Рубин", "Цитрин", "Аквамарин", "Флюорит", "Топаз", "Горный хрусталь"]
  var ore_colors := [Color("a777ff"), Color("48a9ff"), Color("48e5a5"), Color("ff6274"), Color("ffc75b"), Color("62e0f1"), Color("df83ff"), Color("ffab60"), Color("c8eaff")]
  for i in range(station_cells.size()):
    var cell: Vector2i = station_cells[i]
    station_ids[cell] = i
    points[i] = world(cell)
    var zone := "Входные выработки" if cell.y > -11 else ("Старые штольни" if cell.y > -23 else "Глубокий горизонт")
    names[i] = "%s · %02d" % [zone, i]
    var index := BRANCH_ENDS.find(cell)
    if index != -1:
      ore[i] = [ore_names[index], 2 if index in [0, 3, 6] else 1, ore_colors[index]]
      names[i] = "Забой: %s" % ore_names[index]
  names[station_ids[ENTRANCE]] = "Вход в шахту"
  names[station_ids[EXIT]] = "Выход на поверхность"
  ore[station_ids[ENTRANCE]] = ["Учебный кристалл", 1, Color("78dfff")]
  var edges: Array = []
  var routes := {}
  for a in range(station_cells.size()):
    var start: Vector2i = station_cells[a]
    for neighbor in cells[start]:
      var path: Array[Vector3] = [world(start)]
      var previous := start
      var cursor: Vector2i = neighbor
      while true:
        path.append(world(cursor))
        if station_ids.has(cursor):
          break
        var options: Array = cells[cursor]
        var next: Vector2i = options[0] if options[0] != previous else options[1]
        previous = cursor
        cursor = next
      var b: int = station_ids[cursor]
      if a < b:
        edges.append([a, b])
        routes[edge_key(a, b)] = rounded_route(path)
  return {"cells": cells, "station_cells": station_cells, "points": points, "edges": edges, "routes": routes, "ore": ore, "names": names, "entrance": station_ids[ENTRANCE], "exit": station_ids[EXIT]}

static func rounded_route(path: Array[Vector3]) -> PackedVector3Array:
  var result := PackedVector3Array([path[0]])
  for i in range(1, path.size() - 1):
    var p := path[i]
    var incoming := (p - path[i - 1]).normalized()
    var outgoing := (path[i + 1] - p).normalized()
    if incoming.dot(outgoing) > 0.99:
      _line(result, p)
      continue
    var entry := p - incoming * 2.15
    var leave := p + outgoing * 2.15
    _line(result, entry)
    for j in range(1, 17):
      var t := float(j) / 16.0
      result.append(entry.lerp(p, t).lerp(p.lerp(leave, t), t))
  _line(result, path[-1])
  return result

static func _line(result: PackedVector3Array, end: Vector3) -> void:
  var start := result[-1]
  var count := maxi(1, ceili(start.distance_to(end) / 0.4))
  for i in range(1, count + 1):
    result.append(start.lerp(end, float(i) / count))

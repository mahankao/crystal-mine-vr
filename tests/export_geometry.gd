extends SceneTree

func _initialize() -> void:
  var layout = load("res://scripts/mine_layout.gd").build()
  var builder = load("res://scripts/mine_builder.gd")
  var cells: Array = []
  var routes: Array = []
  for cell in layout.cells:
    var ports: Array = []
    for other in layout.cells[cell]:
      ports.append(other - cell)
    var module: Dictionary = builder.module_for_ports(ports)
    cells.append({"x": cell.x, "z": cell.y, "mesh": module.mesh.replace("_", "."), "rotation": module.rotation})
  for route in layout.routes.values():
    var points: Array = []
    for p in route:
      points.append([p.x, p.y, p.z])
    routes.append(points)
  var file := FileAccess.open("res://.godot/mine_geometry.json", FileAccess.WRITE)
  file.store_string(JSON.stringify({"cells": cells, "routes": routes}))
  file.close()
  print("Exported real production layout for triangle clearance checks")
  quit()

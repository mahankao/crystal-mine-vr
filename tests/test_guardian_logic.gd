extends SceneTree

var failures := 0

func check(ok: bool, message: String) -> void:
  if not ok:
    failures += 1
    push_error(message)

func _initialize() -> void:
  var navigator_script = load("res://scripts/rail_navigator.gd")
  var memory_script = load("res://scripts/guardian_memory.gd")
  if navigator_script == null or memory_script == null:
    check(false, "Guardian rail navigation and memory trial are not implemented")
    quit(1)
    return
  var layout = load("res://scripts/mine_layout.gd").build()
  var navigator = navigator_script.new()
  navigator.configure(layout)
  for edge in layout.edges:
    var a: Vector3 = layout.points[edge[0]]
    var b: Vector3 = layout.points[edge[1]]
    var path: PackedVector3Array = navigator.find_path(a, b)
    check(path.size() > 2, "Connected stations have a physical pursuit route")
    check(path[0].distance_to(a) < 0.5 and path[-1].distance_to(b) < 0.5, "Pursuit path endpoints match rails")
    for i in range(1, path.size()):
      check(path[i].distance_to(path[i - 1]) <= 0.55, "Pursuit cannot cut through a wall between route samples")
  var memory = memory_script.new()
  var palette: Array = []
  for id in layout.ore:
    palette.append({"id": id, "name": layout.ore[id][0], "color": layout.ore[id][2]})
  for i in range(6):
    memory.record(palette[i])
  memory.start_trial(palette, 123)
  check(memory.question_indices.size() == 3, "Exactly three questions")
  check(memory.question_indices[0] != memory.question_indices[1], "Questions refer to distinct collected positions")
  for round_index in range(3):
    var options: Array = memory.options()
    check(options.size() == 5, "Each question offers five crystals")
    var expected_id: int = palette[memory.question_indices[round_index]].id
    var answer := -1
    var ids := {}
    for i in range(options.size()):
      ids[options[i].id] = true
      if options[i].id == expected_id:
        answer = i
    check(ids.size() == 5 and answer >= 0, "Options differ and include the actual historical crystal")
    check(memory.answer(answer), "Correct historical crystal is accepted")
  check(memory.completed and not memory.failed, "Three correct answers succeed")
  memory.start_trial(palette, 123)
  var wrong := 0
  if memory.options()[wrong].id == palette[memory.question_indices[0]].id:
    wrong = 1
  check(not memory.answer(wrong) and memory.failed, "Incorrect answer fails immediately")
  memory.start_trial(palette, 123)
  memory.tick(30.1)
  check(memory.failed and not memory.completed, "Thirty seconds expires the entire trial")
  var early = memory_script.new()
  early.record(palette[0])
  early.start_trial(palette, 123)
  check(early.question_indices == [0] and not early.failed, "Early capture asks only about the one actually mined crystal")
  var first_answer: int = early.options().find(palette[0])
  check(early.answer(first_answer) and early.completed, "One real crystal can resolve an early trial")
  if failures == 0:
    print("PASS: rail-constrained paths, recorded crystal order, five choices, success, mistake and timeout")
  quit(1 if failures else 0)

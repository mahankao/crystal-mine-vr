extends RefCounted

var history: Array[Dictionary] = []
var question_indices: Array[int] = []
var current_round := 0
var time_remaining := 30.0
var completed := false
var failed := false
var palette: Array = []
var current_options: Array = []
var rng := RandomNumberGenerator.new()

func record(crystal: Dictionary) -> void:
  history.append(crystal.duplicate())

func start_trial(available: Array, seed_value := -1, rounds := 3) -> void:
  palette = available.duplicate(true)
  if seed_value < 0:
    rng.randomize()
  else:
    rng.seed = seed_value
  question_indices.clear()
  current_round = 0
  time_remaining = 30.0
  completed = false
  current_options.clear()
  failed = history.is_empty() or palette.size() < 5
  if failed:
    return
  var pool: Array = range(history.size())
  _shuffle(pool)
  for i in range(mini(rounds, pool.size())):
    question_indices.append(pool[i])
  _make_options()

func options() -> Array:
  return current_options

func ordinal() -> int:
  return question_indices[current_round] + 1

func answer(index: int) -> bool:
  if failed or completed:
    return false
  if index < 0 or index >= current_options.size():
    failed = true
    return false
  if current_options[index].id != history[question_indices[current_round]].id:
    failed = true
    return false
  current_round += 1
  completed = current_round == question_indices.size()
  if not completed:
    _make_options()
  return true

func tick(delta: float) -> void:
  if failed or completed:
    return
  time_remaining = maxf(0.0, time_remaining - delta)
  if time_remaining <= 0:
    failed = true

func _make_options() -> void:
  var correct: Dictionary = history[question_indices[current_round]]
  var other: Array = []
  for crystal in palette:
    if crystal.id != correct.id:
      other.append(crystal)
  _shuffle(other)
  current_options = [correct]
  for i in range(4):
    current_options.append(other[i])
  _shuffle(current_options)

func _shuffle(values: Array) -> void:
  for i in range(values.size() - 1, 0, -1):
    var j := rng.randi_range(0, i)
    var old = values[i]
    values[i] = values[j]
    values[j] = old

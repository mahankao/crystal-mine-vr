extends Node3D
## Appearance and sound only. Gameplay moves/rotates the containing body.
## The original vinish.dev model faces +Z; its textures/materials remain intact.

@export var animation_speed: float = 1.0
@export var footsteps_enabled: bool = true

var animation_player: AnimationPlayer
var current_state: String = "idle"
var _chasing := false
var _step_clock := 0.0
var _vanishing := false

const STATE_CLIPS := {
	"idle": "Idle", "awaken": "Roar", "chase": "Run",
	"trial": "Idle", "attack": "Attack", "walk": "Walk", "die": "Die"
}

func _ready() -> void:
	animation_player = _find_animation_player($Visual)
	if animation_player:
		# Duplicate animation resources before modifying looping flags per instance.
		for library_name in animation_player.get_animation_library_list():
			var library := animation_player.get_animation_library(library_name).duplicate(true)
			animation_player.remove_animation_library(library_name)
			animation_player.add_animation_library(library_name, library)
		for clip in get_animation_names():
			var animation := animation_player.get_animation(clip)
			animation.loop_mode = Animation.LOOP_LINEAR if str(clip) in ["Idle", "Walk", "Run"] else Animation.LOOP_NONE
		animation_player.animation_finished.connect(_on_animation_finished)
	play_state("idle")

func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node
	for child in node.get_children():
		var found := _find_animation_player(child)
		if found:
			return found
	return null

func get_animation_names() -> PackedStringArray:
	return animation_player.get_animation_list() if animation_player else PackedStringArray()

func play_state(state: String) -> void:
	if _vanishing:
		return
	current_state = state
	if not animation_player:
		return
	var clip: String = STATE_CLIPS.get(state, "Idle")
	if animation_player.has_animation(clip):
		animation_player.speed_scale = animation_speed
		if animation_player.current_animation != clip or not animation_player.is_playing():
			animation_player.play(clip, 0.18)

func _on_animation_finished(clip: StringName) -> void:
	if clip in [&"Roar", &"Attack"]:
		play_state("chase" if _chasing else "idle")

func set_chasing(enabled: bool) -> void:
	_chasing = enabled
	_step_clock = 0.0
	play_state("chase" if enabled else "idle")

func set_footsteps_enabled(enabled: bool) -> void:
	footsteps_enabled = enabled
	if not enabled:
		$Footstep.stop()

func stop_sounds() -> void:
	set_footsteps_enabled(false)
	$Roar.stop()

func play_roar() -> void:
	if not _vanishing:
		$Roar.play()
		play_state("awaken")

func _process(delta: float) -> void:
	if _vanishing or not footsteps_enabled or current_state not in ["chase", "walk"]:
		return
	_step_clock += delta * animation_speed
	var interval := 0.475 if current_state == "chase" else 0.85
	if _step_clock >= interval:
		_step_clock = fmod(_step_clock, interval)
		$Footstep.play()

func vanish(duration: float = 1.0) -> void:
	if _vanishing:
		return
	_vanishing = true
	_chasing = false
	$Footstep.stop()
	$Roar.stop()
	if animation_player:
		animation_player.stop()
	# Scale the visual only, preserving root transform and gameplay collision.
	var tween := create_tween().set_parallel(true)
	tween.tween_property($Visual, "scale", Vector3(0.001, 0.001, 0.001), maxf(duration, 0.01)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tween.chain().tween_callback(hide)

class_name GSShotPlayer
extends Node

## Plays a [GSShotDef] as layers: attack, body and the room's tail from the close set, the far set crossfaded in by
## distance, all delayed by the speed of sound, with small pitch and gain jitter and never the same variant twice in a
## row. The tail is a crossfade of the classes by [member enclosure]'s measured room. Call [method fire]; layers are played from [method advance].

var rules: GSShotRules = GSShotRules.new()
## Optional: its [member GSAudioEnclosure.tail_class] picks the tail; without one the tail is outdoor.
var enclosure: GSAudioEnclosure = null
var manager: GSAudioManager = null
## Pitch varies by plus or minus this fraction, gain by this many dB.
@export_range(0.0, 0.2, 0.001) var pitch_jitter := 0.03
@export_range(0.0, 6.0, 0.1) var gain_jitter_db := 1.5
## Layers lighter than this are not played.
@export_range(0.0, 0.5, 0.01) var floor_weight := 0.03

var _shots: Dictionary = {}
var _rng := RandomNumberGenerator.new()


const _Native := preload("res://addons/gs_audio/core/gs_audio_native.gd")
const NATIVE_CLASS := &"GSSimShotPlayer"

## gs-sim's player, bound by the first [method register]: it then has the queue, the clock, the last variants and the
## tail voices. Null without the library: no layer plays.
var _native: Object = null
var _native_busy := false


func _bind_native() -> void:
	if _native == null:
		_native = _Native.make(NATIVE_CLASS, &"fire", 196)
		if _native != null:
			_native.call("bind", self, _rng)


## Seeds the jitter and variant choice, for a reproducible mix.
func seed_rolls(value: int) -> void:
	_rng.seed = value


## Every shot registered from here on has at least this [member GSShotDef.lift_db] (swings and throws, which end
## within 100 m, keep theirs): a player for the local gun alone stands it over everybody else's.
var min_lift_db := 0.0


## Adds [param shot]'s files to the manager's catalogue. The reverb bus is created when an enclosure is set.
func register(shot: GSShotDef) -> GSResult:
	if manager == null or manager.catalogue == null:
		return GSResult.fail(GSError.CODE_STATE, "the shot player has no manager with a catalogue")
	var ok := shot.validate()
	if not ok.ok:
		return ok.wrap("registering shot '%s'" % shot.id)
	var tail_bus := GSAudioEnclosure.BUS if enclosure != null else &"SFX"
	if enclosure != null:
		var made := enclosure.ensure_bus()
		if not made.ok:
			return made
	if shot.max_distance > 100.0:
		shot.lift_db = maxf(shot.lift_db, min_lift_db)
	for d in shot.defs(tail_bus):
		var _added := manager.catalogue.add(d)
	_shots[shot.id] = shot
	_bind_native()
	if _native != null:
		var counts := {}
		for layer in shot.layer_names():
			counts[layer] = shot.layer(layer).size()
		_native.call("add_shot", shot.id, counts)
	return GSResult.success(shot.id)


func has_shot(id: StringName) -> bool:
	return _shots.has(id)


## What [method fire] would play for a shot from [param at] heard at [member GSAudioManager.listener_position]:
## `{layer, def_id, delay, volume, pitch}` per layer. Picks (and so remembers) the variants.
func plan(id: StringName, at: Vector3, suppressed := false, volume_scale := 1.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []  # perf-lint: allow alloc the caller is given a list of its own
	if _native != null:
		out.assign(_native.call("plan", id, at, suppressed, volume_scale))  # perf-lint: allow dynamic_call the library has no script type
	return out


## Plays a shot: returns the number of layers started or queued, failing when layers are off or the shot unknown.
func fire(id: StringName, at: Vector3, suppressed := false, volume_scale := 1.0) -> GSResult:
	if not rules.layers:
		return GSResult.fail(GSError.CODE_UNSUPPORTED, "layered shots are off", "snd_shot_layers 0")
	if not _shots.has(id) or manager == null:
		return GSResult.fail(GSError.CODE_INVALID, "unknown shot '%s'" % id)
	if _native == null:
		return GSResult.fail(GSError.CODE_UNSUPPORTED, "layered shots need the GameSpice Sim library")
	return GSResult.success(_native_fire(id, at, suppressed, volume_scale))


# native-twin: GSSimShotPlayer.fire
func _native_fire(id: StringName, at: Vector3, suppressed: bool, volume_scale: float) -> int:
	_wake()
	return _native.call("fire", id, at, suppressed, volume_scale)  # perf-lint: allow dynamic_call the library has no script type


# native-twin: GSSimShotPlayer.advance
## Plays the layers whose delay is up.
func advance(delta: float) -> void:
	if _native != null:
		_native_busy = _native.call("advance", delta)  # perf-lint: allow dynamic_call the library has no script type


func _process(delta: float) -> void:
	advance(delta)
	if not _warm_paths.is_empty():
		_warm_slice()
	# An extension may count on its own [method advance] every frame, so only the plain player sleeps.
	if not _native_busy and _warm_paths.is_empty() and get_script() == GSShotPlayer:
		_asleep = true
		set_process(false)


## Whether the player stopped its own frame for want of anything to do; a game's own `set_process(false)` is left as it is.
var _asleep := false


## Resumes the frame this player stopped for want of work.
func _wake() -> void:
	if _asleep:
		_asleep = false
		set_process(true)


## Files of shots queued by [method warm_shot], loaded a slice per frame.
var _warm_paths: Array[String] = []
var _warm_one: Array[String] = [""]
## Milliseconds of loading one frame may spend on [member _warm_paths].
var warm_msec := 3.0


## Queues every layer file of [param shot] to be loaded and decoded ahead of its first fire (a first
## remote shot loaded its files in one frame: hundreds of ms on the web), a few milliseconds a frame.
## Call it after [method register]. Returns how many files were queued.
func warm_shot(shot: GSShotDef) -> int:
	if manager == null or manager.sink == null or shot == null:
		return 0
	var queued_now := 0
	for name in shot.layer_names():
		for path in shot.layer(name):
			if not _warm_paths.has(path):
				_warm_paths.append(path)
				queued_now += 1
	if queued_now > 0:
		_wake()
	return queued_now


func _warm_slice() -> void:
	if manager == null or manager.sink == null:
		_warm_paths.clear()
		return
	var until := Time.get_ticks_usec() + int(warm_msec * 1000.0)
	while not _warm_paths.is_empty() and Time.get_ticks_usec() < until:
		_warm_one[0] = _warm_paths.pop_front()
		var _n := manager.sink.warm(_warm_one)


## Files still waiting to be loaded by [method warm_shot].
func warm_pending() -> int:
	return _warm_paths.size()


# native-twin: GSSimShotPlayer.tail_voices
## Tail voices still sounding at the player's clock, for tests and [method describe].
func tail_voices() -> int:
	return _native.call("tail_voices") if _native != null else 0  # perf-lint: allow dynamic_call the library has no script type


# native-twin: GSSimShotPlayer.queued
func queued() -> int:
	return _native.call("queued") if _native != null else 0  # perf-lint: allow dynamic_call the library has no script type


func describe() -> Dictionary:
	return {"shots": _shots.size(), "queued": queued(), "layers": rules.layers,
			"tail": enclosure.tail_class if enclosure != null else &"outdoor"}

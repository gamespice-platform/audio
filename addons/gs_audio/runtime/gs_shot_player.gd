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
var _last: Dictionary = {}
var _queue: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()
var _clock := 0.0
var _tail_ends: Array[float] = []


const NATIVE_CLASS := &"GSSimShotPlayer"
## A subclass with one of these runs the script.
const HOOKS: PackedStringArray = ["plan", "advance", "_add", "_pick", "_play", "_take_tail_voice"]

## gs-sim's player, bound by the first [method register]: it then has the queue, the clock, the last variants and the
## tail voices. Null without the library.
var _native: Object = null
var _native_busy := false


func _bind_native() -> void:
	if _native == null and ClassDB.class_exists(NATIVE_CLASS) \
			and not GSNativeHooks.overridden(self, GSShotPlayer, HOOKS, "layered shots"):
		_native = ClassDB.instantiate(NATIVE_CLASS)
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
	var out: Array[Dictionary] = []
	if _native != null:
		return _native_plan(id, at, suppressed, volume_scale)
	var shot: GSShotDef = _shots.get(id)
	if shot == null:
		return out
	var metres := (manager.listener_position if manager != null else Vector3.ZERO).distance_to(at)
	var w := rules.weights(metres)
	var in_room := enclosure != null and rules.enclosure
	var tail_w: Dictionary = enclosure.weights() if in_room else {&"outdoor": 1.0}
	var tight := enclosure.tight() if in_room else 0.0
	# A shooter in a tight space hears it louder, with the body lower in the mid range and the tail up against the attack.
	var loud := volume_scale * db_to_linear(GSAudioEnclosure.TIGHT_LOUD_DB * tight)
	var body_pitch := lerpf(1.0, GSAudioEnclosure.TIGHT_BODY_PITCH, tight)
	var tail_gain := 1.0 + GSAudioEnclosure.TIGHT_TAIL_GAIN * tight
	var delay := rules.delay_for(metres)
	var near_layers: Array[Array] = []
	if suppressed and not shot.suppressed_body.is_empty():
		near_layers = [[GSShotDef.SUPPRESSED_BODY, w.x, body_pitch]]
		for cls: StringName in tail_w:
			near_layers.append([StringName("tail_%s" % cls), w.x * 0.35 * float(tail_w[cls]) * tail_gain, 1.0])
	else:
		near_layers = [[GSShotDef.ATTACK, w.x * w.x, 1.0], [GSShotDef.BODY, w.x, body_pitch]]
		for cls: StringName in tail_w:
			near_layers.append([StringName("tail_%s" % cls), w.x * float(tail_w[cls]) * tail_gain, 1.0])
	for entry in near_layers:
		_add(out, shot, entry[0], entry[1], delay, loud, entry[2])
	var far_layer := GSShotDef.SUPPRESSED_FAR if suppressed and not shot.suppressed_far.is_empty() else GSShotDef.FAR
	_add(out, shot, far_layer, w.y, delay, loud)
	return out


## Plays a shot: returns the number of layers started or queued, failing when layers are off or the shot unknown.
func fire(id: StringName, at: Vector3, suppressed := false, volume_scale := 1.0) -> GSResult:
	if not rules.layers:
		return GSResult.fail(GSError.CODE_UNSUPPORTED, "layered shots are off", "snd_shot_layers 0")
	if not _shots.has(id) or manager == null:
		return GSResult.fail(GSError.CODE_INVALID, "unknown shot '%s'" % id)
	if _native != null:
		return GSResult.success(_native_fire(id, at, suppressed, volume_scale))
	var started := 0
	for item in plan(id, at, suppressed, volume_scale):
		if String(item["layer"]).begins_with("tail_") and not _take_tail_voice(item):
			continue
		started += 1
		item["at"] = at
		if float(item["delay"]) <= 0.001:
			_play(item)
		else:
			item["due"] = _clock + float(item["delay"])
			_queue.append(item)
	_wake()
	return GSResult.success(started)


# native-twin: GSSimShotPlayer.plan
func _native_plan(id: StringName, at: Vector3, suppressed: bool, volume_scale: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []  # perf-lint: allow alloc the caller is given a list of its own, as the script's plan gives
	out.assign(_native.call("plan", id, at, suppressed, volume_scale))  # perf-lint: allow dynamic_call the optional library has no script type
	return out


# native-twin: GSSimShotPlayer.fire
func _native_fire(id: StringName, at: Vector3, suppressed: bool, volume_scale: float) -> int:
	_wake()
	return _native.call("fire", id, at, suppressed, volume_scale)  # perf-lint: allow dynamic_call the optional library has no script type


# native-twin: GSSimShotPlayer.advance
func _tick(delta: float) -> void:
	if _native != null:
		_native_busy = _native.call("advance", delta)  # perf-lint: allow dynamic_call the optional library has no script type
	else:
		_clock += delta


## Plays the layers whose delay is up.
func advance(delta: float) -> void:
	_tick(delta)
	var i := 0
	while i < _queue.size():
		if float(_queue[i]["due"]) <= _clock:
			_play(_queue[i])
			_queue.remove_at(i)
		else:
			i += 1


func _process(delta: float) -> void:
	advance(delta)
	if not _warm_paths.is_empty():
		_warm_slice()
	# An extension may count on its own [method advance] every frame, so only the plain player sleeps.
	if _queue.is_empty() and not _native_busy and _warm_paths.is_empty() and _tails_over() and get_script() == GSShotPlayer:
		_asleep = true
		set_process(false)


## Whether the player stopped its own frame for want of anything to do; a game's own `set_process(false)` is left as it is.
var _asleep := false


## Resumes the frame this player stopped for want of work.
func _wake() -> void:
	if _asleep:
		_asleep = false
		set_process(true)


## Whether no tail voice is left at the player's clock. The clock stands still while the player sleeps, so it sleeps only then.
func _tails_over() -> bool:
	for t in _tail_ends:
		if t > _clock:
			return false
	return true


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
	if _native != null:
		return _native.call("tail_voices")  # perf-lint: allow dynamic_call the optional library has no script type
	return _tail_ends.filter(func(t: float) -> bool: return t > _clock).size()


# native-twin: GSSimShotPlayer.queued
func queued() -> int:
	if _native != null:
		return _native.call("queued")  # perf-lint: allow dynamic_call the optional library has no script type
	return _queue.size()


func describe() -> Dictionary:
	return {"shots": _shots.size(), "queued": queued(), "layers": rules.layers,
			"tail": enclosure.tail_class if enclosure != null else &"outdoor"}


## A tail is dropped when [member GSShotRules.tail_voices] are already sounding, and tails are spaced by their length over
## that cap, so a rapid-fire weapon gets an even wash of tails rather than a burst, and the crack and body always play.
func _take_tail_voice(item: Dictionary) -> bool:
	var cap := rules.tail_voices
	if cap <= 0:
		return true
	var due := _clock + float(item["delay"])
	var length: float = GSShotRules.TAIL_SECONDS.get(StringName(String(item["layer"]).trim_prefix("tail_")), 1.5)
	_tail_ends = _tail_ends.filter(func(t: float) -> bool: return t > _clock)
	if _tail_ends.size() >= cap:
		return false
	if not _tail_ends.is_empty() and due < _tail_ends.max() - length * (cap - 1.0) / cap:
		return false
	_tail_ends.append(due + length)
	return true


func _add(out: Array[Dictionary], shot: GSShotDef, layer: StringName, weight: float, delay: float, volume_scale: float, pitch_scale := 1.0) -> void:
	var paths := shot.layer(layer)
	if paths.is_empty() or weight < floor_weight:
		return
	var index := _pick(shot.id, layer, paths.size())
	var jitter_db := _rng.randf_range(-gain_jitter_db, gain_jitter_db)
	out.append({
		"layer": layer,
		"def_id": shot.def_id(layer, index),
		"delay": delay,
		"volume": weight * volume_scale * db_to_linear(jitter_db),
		"pitch": pitch_scale * (1.0 + _rng.randf_range(-pitch_jitter, pitch_jitter)),
	})


## A variant index that differs from the last one picked for this layer, when there is a choice.
func _pick(id: StringName, layer: StringName, count: int) -> int:
	if count <= 1:
		return 0
	var key := "%s/%s" % [id, layer]
	var last := int(_last.get(key, -1))
	var index := _rng.randi_range(0, count - 1) if last < 0 else _rng.randi_range(0, count - 2)
	if last >= 0 and index >= last:
		index += 1
	_last[key] = index
	return index


func _play(item: Dictionary) -> void:
	var _handle := manager.play_at(item["def_id"], item["at"], item["volume"], item["pitch"])


class_name GSAmbience
extends GSSimAmbienceNode

## A creepy-ambience layer: a mood is a set of looping beds plus sparse random one-shots, crossfaded when
## the mood changes. Quiet by default. Use: `amb.manager = m; amb.add_set_dir(dir); amb.set_mood(&"cave")`.
## Driven by [method advance] (a test steps time without frames), placed through the manager, config read live.

const CHANNEL := "audio.ambience"
const ID_PREFIX := "ambience/"
const RETRY_SECONDS := 2.0
## GameSpice Sim's frame of a layer: level, fades, voices and timers in one call. It asks [method _apply_mood] and
## [method _tick_oneshots] when there is something for them to do. Without the library the layer is silent.
const NATIVE_CLASS := &"GSSimAmbience"

signal mood_changed(from_id: StringName, to_id: StringName)
signal oneshot_played(mood_id: StringName, file: String, position: Vector3)

var manager: GSAudioManager = null
var config: GSAmbienceConfig = GSAmbienceConfig.new()

## Whose position the one-shots are placed round. Empty uses the manager's listener_position.
var listener: Node3D = null

## Mood played when the game asks for none, or for one that is not allowed.
var default_mood: StringName = &""

## Bus the layer plays on.
var bus: StringName = &"Ambience"

## Mood that plays while [method set_indoors] is true; empty keeps the requested mood indoors too.
var indoor_mood: StringName = &""

var _moods: Dictionary = {}
var _indoors := false
var _requested: StringName = &""
var _current: StringName = &""
var _rng := RandomNumberGenerator.new()
# Bed voices: handle -> {id, gain, target, volume}.
var _voices: Dictionary = {}
var _timers: Array[Dictionary] = []
var _level := 0.0
var _clock := 0.0
var _holders := {"pause": {}, "duck": {}, "hush": {}}
var _played := 0
var _last_shot := {}
var _registered := {}
# When a mood whose beds all failed to start may try again, so a missing catalogue is not retried every frame.
var _retry_at := 0.0
var _native: Object = ClassDB.instantiate(NATIVE_CLASS)


func _init() -> void:
	_rng.randomize()


## Fixes the random stream, for a reproducible run.
func seed_random(value: int) -> void:
	_rng.seed = value


## Adds the moods of [param dir]; a mood of the same name replaces the earlier one.
func add_set_dir(dir: String) -> GSResult:
	var loaded := GSAmbienceSet.load_dir(dir)
	if not loaded.ok:
		return loaded.wrap("ambience set")
	var set: GSAmbienceSet = loaded.value
	for id: StringName in set.moods:
		add_mood(set.moods[id])
	return GSResult.success(set.moods.size())


func add_mood(m: GSAmbienceMood) -> void:
	_moods[m.name] = m
	_registered.erase(m.name)
	if m.name == _current:
		_start_mood(m.name)


## Reads [member GSAmbienceConfig.sound_dir] (the owner's own sounds) over the built-in moods.
func load_custom() -> GSResult:
	if config.sound_dir == "":
		return GSResult.success(0)
	return add_set_dir(config.sound_dir)


## The mood named [param id], or null.
func mood_def(id: StringName) -> GSAmbienceMood:
	return _moods.get(id) as GSAmbienceMood


## Tells the layer the listener is under a roof (see [GSAmbienceRoof]); it crosses over to
## [member indoor_mood] at the config's crossfade, and back. Ignored when [member GSAmbienceConfig.follow_indoors] is off.
func set_indoors(inside: bool) -> void:
	_indoors = inside


func indoors() -> bool:
	return _indoors


func mood_names() -> PackedStringArray:
	var out := PackedStringArray()
	for k: StringName in _moods:
		out.append(String(k))
	out.sort()
	return out


## What the game wants playing. Refused (state unchanged) for an unknown mood; the config can still
## put another in its place ([method effective_mood]).
func set_mood(id: StringName) -> GSResult:
	if id != &"" and not _moods.has(id):
		return GSResult.fail(GSError.CODE_INVALID, "no ambience mood '%s'" % id)
	_requested = id
	_apply_mood()
	return GSResult.success(effective_mood())


## The mood the config lets play: its override, else the request if allowed, else the default.
func effective_mood() -> StringName:
	var forced := StringName(config.mood)
	if forced != &"" and _moods.has(forced):
		return forced
	var allowed := config.allowed()
	if _indoors and config.follow_indoors and indoor_mood != &"" and _moods.has(indoor_mood) and (allowed.is_empty() or String(indoor_mood) in allowed):
		return indoor_mood
	if _requested != &"" and (allowed.is_empty() or String(_requested) in allowed):
		return _requested
	if default_mood != &"" and _moods.has(default_mood) and (allowed.is_empty() or String(default_mood) in allowed):
		return default_mood
	for a in allowed:
		if _moods.has(StringName(a)):
			return StringName(a)
	return &""


func mood() -> StringName:
	return _current


## Everything fades out and one-shots stop while any holder pauses. Reference-counted per holder.
func pause(holder: StringName) -> void:
	_holders["pause"][holder] = 0.0


func resume(holder: StringName) -> void:
	_holders["pause"].erase(holder)


## Beds drop to [param scale] of their level while any holder ducks (the lowest scale wins); one-shots
## are hushed below 0.35.
func duck(holder: StringName, scale: float = 0.3) -> void:
	_holders["duck"][holder] = clampf(scale, 0.0, 1.0)


func unduck(holder: StringName) -> void:
	_holders["duck"].erase(holder)


## No new one-shot starts while any holder hushes; beds carry on.
func hush(holder: StringName) -> void:
	_holders["hush"][holder] = 0.0


func unhush(holder: StringName) -> void:
	_holders["hush"].erase(holder)


## The level beds are heading for: config volume times the duck, zero if off or paused.
func target_level() -> float:
	if not config.enabled or not _holders["pause"].is_empty():
		return 0.0
	var scale := 1.0
	for s: float in _holders["duck"].values():
		scale = minf(scale, s)
	return config.volume * scale


func _exit_tree() -> void:
	if manager != null and is_instance_valid(manager):
		for h: int in _voices.keys():
			manager.stop(h)
	_voices.clear()
	_timers.clear()


## Steps the layer by [param delta] seconds.
# native-twin: GSSimAmbience.mood_step
func advance(delta: float) -> void:
	if manager == null:
		manager = GSRegistry.get_node_service(GSAudioManager.SERVICE) as GSAudioManager
	if manager != null and _native != null:
		_native.mood_step(self, delta) # perf-lint: allow dynamic_call the library has no script type


func describe() -> Dictionary:
	var shots := []
	for t: Dictionary in _timers:
		shots.append(snappedf(float(t["next"]) - _clock, 0.1))
	return {
		"enabled": config.enabled, "mood": String(_current), "requested": String(_requested),
		"override": config.mood, "indoors": _indoors, "indoor_mood": String(indoor_mood), "allowed": config.allowed_moods, "moods": mood_names(),
		"volume": config.volume, "level": snappedf(_level, 0.001), "frequency": config.frequency,
		"beds": _voices.size(), "paused": _holders["pause"].keys(), "ducked": _holders["duck"].keys(),
		"hushed": _holders["hush"].keys(), "oneshots_played": _played, "next_oneshot_in": shots, "last": _last_shot,
	}


func describe_lines() -> PackedStringArray:
	var d := describe()
	return PackedStringArray([
		"gs-audio ambience  %s%s, %d beds, level %s (volume %s, frequency %s), %d one-shots heard, next in %s" % [
			d["mood"] if d["mood"] != "" else "-", " (override)" if config.mood != "" else "", d["beds"],
			d["level"], d["volume"], d["frequency"], d["oneshots_played"], d["next_oneshot_in"]],
	])

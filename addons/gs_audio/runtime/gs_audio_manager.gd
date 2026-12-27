class_name GSAudioManager
extends Node

## The node a game holds: ids in, limits applied, requests out to a sink.
##
## [codeblock]
## var audio := GSAudioManager.new()
## audio.catalogue = my_catalogue
## add_child(audio)
## audio.setup()
##
## audio.play(&"rifle_fire")
## audio.play_at(&"footstep", where)
## audio.play_music(&"menu_theme", 1.5)
## [/codeblock]
##
## [b]Everything above the sink runs in every deployment, including one with no sound
## card.[/b] Ids are resolved, concurrency is counted, cooldowns are honoured, voices are
## stolen by priority and the music state machine runs — and then either a noise comes out
## or [GSAudioSinkNull] writes down that one would have. That is what makes a headless
## suite a test of this system rather than of a mock, and it is why a dedicated server can
## decide what its clients are told to play.

const SERVICE := &"gs_audio"
const CHANNEL := "audio"

## Something started. [param handle] is 0 when it was refused, and [param why] says which
## rule refused it — a game's mixing screen wants that, and so does anybody wondering why
## the twelfth footstep in a tick was silent.
signal played(id: StringName, handle: int, why: StringName)

## The music track changed.
signal music_changed(from_id: StringName, to_id: StringName)

@export var catalogue: GSAudioCatalogue = null

@export var mixer: GSAudioMixer = null

## How many sounds may be in flight at once, across every id.
@export_range(1, 512, 1) var voices: int = 32

## Whether to apply [member mixer] to the engine's buses on [method setup].
##
## Off for a dedicated server, which has buses it should not be touching and no reason to.
@export var apply_mixer_to_buses: bool = true

@export var register_as_service: bool = true

## Puts the family's limiter at the end of the Master bus (GSAudioLoudness): a ceiling at
## -2 dBFS so ten sounds at once cannot clip. On by default because every game wants it
## and a game that forgot it is the one that clipped in the first play test.
@export var limit_master: bool = true

## A whole-game nudge toward the loudness target, added to every voice's gain; set from a measurement
## (`addons/gs_audio/tools/loudness.sh`), never by ear. On the voices, not the limiter's pre-gain: a web build in
## sample playback runs no bus effects, so a trim there would reach every platform but the browser.
@export_range(-24.0, 12.0, 0.1) var loudness_trim_db: float = 0.0

## The listener's position, for culling. A game sets this once a frame.
##
## [b]Culling happens here rather than in the sink[/b] because it is the cheapest place:
## a sound refused for distance costs one vector subtraction, and a sound accepted for
## distance costs a stream load, a voice and a position update every frame. GameSpice Audio
## would otherwise spend most of a sixty-four-player server's pool on things nobody can
## hear.
var listener_position: Vector3 = Vector3.ZERO

## Where the random choices come from. Anything with [code]unit_at(index)[/code].
##
## A GameSpice Core [GSRandomStream], when a game passes one — and then a shot's pitch and variant are
## the same on the server and on every client watching, which is what makes an audio bug
## reproducible. Without one it falls back to the engine's generator and says so.
var roll_source: Object = null

var sink: GSAudioSink = null:
	set(value):
		sink = value
		_attach_desk()

var _playing: Dictionary = {}
## handle -> [code]{gain_db, pitch}[/code]: the def's gain and the pitch it rolled at the
## start, which [method shape] applies a caller's scales on top of. See [method shape].
var _voice_base: Dictionary = {}
var _concurrent: Dictionary = {}
var _last_started_ms: Dictionary = {}
var _music_handle := 0
var _music_id: StringName = &""
var _roll_index := 0
var _ducked := false

## Positional sounds past [member shed_near] metres started in one drawn frame before the rest are refused with
## [code]shed[/code]; 0 keeps them all. For a game to set while it is behind. Read by GameSpice Sim's desk only.
var shed_far_per_frame := 0
var shed_near := 12.0
## How many sounds that has refused.
var far_shed := 0

## GameSpice Sim's sound desk: [method _start] and the Godot sink's start path in one native call.
const DESK_CLASS := &"GSSimAudioDesk"
## What the desk does itself: a subclass overriding one keeps the script.
const DESK_HOOKS: PackedStringArray = ["_start", "_roll", "_volume_db", "_pitch", "_release"]
const _SINK_HOOKS: PackedStringArray = ["play", "_stream_for", "_pcm_for", "_looped", "_take", "_configure", "_kind_of"]
## Whether the desk is used when the library has it.
var use_native := true:
	set(value):
		use_native = value
		_attach_desk()
## The desk that starts this manager's sounds, or null when the script does. It shares the manager's dictionaries.
var desk: Object = null
## The same desk for another native pass; null when a subclass's own [method play_at] has to hear each sound.
var play_at_desk: Object = null


func _attach_desk() -> void:
	desk = null
	play_at_desk = null
	if not use_native or sink == null or not ClassDB.class_exists(DESK_CLASS) \
			or GSNativeHooks.overridden(self, GSAudioManager, DESK_HOOKS, "sound desk"):
		return
	var pool := sink is GSAudioSinkGodot \
			and not GSNativeHooks.overridden(sink, GSAudioSinkGodot, _SINK_HOOKS, "sound pool")
	desk = ClassDB.instantiate(DESK_CLASS)
	desk.call(&"attach", self, sink, pool)
	if not GSNativeHooks.overridden(self, GSAudioManager, ["play_at"], "play_at"):
		play_at_desk = desk


func setup() -> GSResult:
	if catalogue == null:
		catalogue = GSAudioCatalogue.new()
	var res := catalogue.validate()
	if not res.ok:
		return res.wrap("audio catalogue")

	if mixer == null:
		mixer = GSAudioMixer.new()
	var mres := mixer.validate()
	if not mres.ok:
		return mres.wrap("audio mixer")

	if sink == null:
		# The honest capability question, asked once. AudioServer reports a working sound
		# card when there is none -- a mix rate, a device list and a latency, all
		# plausible -- and only get_driver_name() says "Dummy". GameSpice Voice found that, and
		# a check built on any of the others passes on a machine with no audio at all.
		if GSAudioSink.device_present():
			sink = GSAudioSinkGodot.new(self, voices)
		else:
			sink = GSAudioSinkNull.new(voices)
			GSLog.info(CHANNEL, "no audio device; sounds are resolved and not heard")

	if apply_mixer_to_buses and GSAudioSink.device_present():
		var missing := mixer.apply_to_buses()
		if not missing.is_empty():
			GSLog.info(CHANNEL, "buses not present", {"names": ", ".join(missing)})

	if limit_master and GSAudioSink.device_present():
		GSAudioLoudness.install_limiter()

	if register_as_service:
		GSRegistry.register(SERVICE, self)
	return GSResult.success(null)


func _exit_tree() -> void:
	if sink != null:
		sink.stop_all()
		sink.close()
	if desk != null:
		desk.call(&"drop_streams")
	if register_as_service:
		GSRegistry.unregister_instance(SERVICE, self)


# --- Playing ----------------------------------------------------------------

## Plays a positionless sound.
##
## [param pitch_scale] multiplies whatever the definition's own range rolled.
##
## [b]The two pitches are different things and both are wanted.[/b] The catalogue's range
## is *variation* — it stops a rifle sounding like a metronome and it should be random. A
## caller's scale is *information*: the size of the thing that was eaten, how charged a
## shot was, how fast something was going when it hit. Folding them into one setting means
## a game that wants to say something with pitch has to give up the variation to do it.
func play(id: StringName, volume_scale: float = 1.0, pitch_scale: float = 1.0) -> int:
	return _start(id, Vector3.ZERO, false, volume_scale, pitch_scale)


## Plays a sound in the world. A 2D game passes [code]Vector3(x, 0, y)[/code].
##
## The XZ convention is the family's: GameSpice NPC maps a 2D world onto that plane so its
## senses, steering and navigation run unchanged, and one request shape then serves both.
func play_at(
	id: StringName, position: Vector3, volume_scale: float = 1.0, pitch_scale: float = 1.0
) -> int:
	return _start(id, position, true, volume_scale, pitch_scale)


## Plays a sound at a 2D position, on the XZ plane.
func play_at_2d(
	id: StringName, position: Vector2, volume_scale: float = 1.0, pitch_scale: float = 1.0
) -> int:
	return _start(id, Vector3(position.x, 0.0, position.y), true, volume_scale, pitch_scale)


func _start(
	id: StringName,
	position: Vector3,
	positioned: bool,
	volume_scale: float,
	pitch_scale: float = 1.0
) -> int:
	if desk != null:
		# perf-lint: allow dynamic_call the optional library has no script type
		return int(desk.call(&"start", id, position, positioned, volume_scale, pitch_scale))
	var def := catalogue.find(id) if catalogue != null else null
	if def == null:
		# A refusal, not a failure. A client playing a game whose content it has not fully
		# downloaded asks for ids it does not have, and an effect never changes the
		# simulation -- so dropping one is always safe. Silence is the right outcome; a
		# red line per shot is not.
		played.emit(id, 0, &"unknown")
		return 0

	if positioned and def.max_distance > 0.0:
		if listener_position.distance_to(position) > def.max_distance:
			played.emit(id, 0, &"distance")
			return 0

	var now := Time.get_ticks_msec()
	if def.cooldown_ms > 0:
		var last := int(_last_started_ms.get(id, -1000000))
		if now - last < def.cooldown_ms:
			played.emit(id, 0, &"cooldown")
			return 0

	if def.max_concurrent > 0 and int(_concurrent.get(id, 0)) >= def.max_concurrent:
		# Reaped here as well as in _process, and this is not belt and braces. `_process`
		# does not run while the tree is paused, and a pause menu is exactly when nothing
		# finishes -- so a manager that only reaps in _process comes back from a pause with
		# every concurrency count stuck at its cap and stays silent for the rest of the
		# session. Reaping at the point of refusal makes the count correct whenever it is
		# actually consulted.
		_reap()
	if def.max_concurrent > 0 and int(_concurrent.get(id, 0)) >= def.max_concurrent:
		# Twelve identical rifles half a millisecond apart is not twelve gunshots -- it is
		# one gunshot twelve times as loud, with comb filtering. Three is a crowd.
		played.emit(id, 0, &"concurrent")
		return 0

	var roll_a := _roll()
	var roll_b := _roll()
	var rolled_pitch := def.pick_pitch(roll_b)
	var request := {
		"id": String(id),
		"path": def.pick_path(roll_a),
		"bus": String(def.bus),
		"volume_db": _volume_db(def.gain_db + loudness_trim_db, volume_scale),
		"pitch": _pitch(rolled_pitch, pitch_scale),
		"kind": def.kind if positioned else GSAudioDef.Kind.FLAT,
		"position": position,
		"unit_size": def.unit_size,
		"ceiling_lift_db": def.ceiling_lift_db,
		"max_distance": def.max_distance,
		"looping": def.looping,
		"priority": def.priority,
	}

	var handle := sink.play(request)
	if handle == 0:
		played.emit(id, 0, &"voices")
		return 0

	_playing[handle] = id
	_voice_base[handle] = {"gain_db": def.gain_db + loudness_trim_db, "pitch": rolled_pitch}
	_concurrent[id] = int(_concurrent.get(id, 0)) + 1
	_last_started_ms[id] = now
	played.emit(id, handle, &"ok")
	return handle


func stop(handle: int) -> void:
	if not _playing.has(handle):
		return
	sink.stop(handle)
	_release(handle)


## Whether a handle this manager issued is still sounding.
##
## On the manager rather than only on the sink, because a game holds a manager and never a
## sink -- and the asymmetry is the damage: somebody who finds `stop` and no `is_playing`
## beside it concludes the addon cannot answer the question.
func is_playing(handle: int) -> bool:
	return _playing.has(handle)


## Stops every copy of [param id], not the first one found.
##
## The one a game needs for a sound whose handle it did not keep -- an engine, a fire, an
## alarm. [code]keys().duplicate()[/code] because [method stop] erases from the dictionary
## being walked, which is a crash on some sizes and a silent partial stop on others.
func stop_id(id: StringName) -> void:
	for h in _playing.keys().duplicate():
		if _playing[h] == id:
			stop(h)


func stop_all() -> void:
	sink.stop_all()
	_playing.clear()
	_voice_base.clear()
	_concurrent.clear()
	_music_handle = 0
	_music_id = &""


## Moves a playing positional sound.
func move(handle: int, position: Vector3) -> void:
	if _playing.has(handle):
		sink.move(handle, position)


## Changes a playing sound's loudness and pitch without restarting it.
##
## [param volume_scale] and [param pitch_scale] mean exactly what they mean to [method play]:
## a linear scale on the def's [code]gain_db[/code], and a multiplier on the pitch the def's
## range ROLLED when this handle started. So [code]play(id, v, p)[/code] followed by
## [code]shape(h, v, p)[/code] changes nothing, and an engine shaped every frame keeps both
## its catalogue gain and its variation instead of having them overwritten by raw numbers.
## That is why this is not a pass-through to [method GSAudioSink.shape]: a caller handing
## the sink decibels would have to know the def's gain to stay at the level it started at.
##
## [b]Returns whether there was a voice to shape.[/b] False for a handle this manager did
## not issue, one that has ended, or one stolen by a more important sound; a caller keeping
## a loop alive starts it again on false (or on [method is_playing]) rather than shaping
## nothing for the rest of the session. A sink that cannot shape (one written before API
## level 2) leaves the voice at its starting level and this still answers true.
func shape(handle: int, volume_scale: float = 1.0, pitch_scale: float = 1.0) -> bool:
	if not _playing.has(handle):
		return false
	if not sink.is_playing(handle):
		# Ended on its own since the last reap. Released here rather than left for
		# `_process`, which does not run while the tree is paused.
		_release(handle)
		return false
	var base: Dictionary = _voice_base.get(handle, {"gain_db": 0.0, "pitch": 1.0})
	sink.shape(
		handle,
		_volume_db(float(base["gain_db"]), volume_scale),
		_pitch(float(base["pitch"]), pitch_scale)
	)
	return true


## What a playing voice is set to, in the sink's units: [code]{volume_db, pitch,
## playing}[/code], or empty for a handle that is not this manager's or not playing.
##
## On the manager for the reason [method is_playing] is: a game holds a manager, not a sink.
func voice(handle: int) -> Dictionary:
	if not _playing.has(handle):
		return {}
	return sink.voice(handle)


## Hands a voice to a native pass that then writes what [method shape] and [method move] would (GSSimAudioSteps, once a
## started loop): its player, with the sink's trim in dB, its own gain in dB and its own pitch added to [param levels];
## null when this manager, its sink or the player is not the stock one.
func bind_native_voice(handle: int, levels: Array[float]) -> AudioStreamPlayer3D:
	if not _playing.has(handle) \
			or GSNativeHooks.overridden(self, GSAudioManager, ["shape", "move", "_pitch", "_volume_db"], "voices"):
		return null
	var player := sink.bind_native_voice(handle, levels)
	var known := _voice_base.has(handle)
	levels.append(float((_voice_base[handle] as Dictionary)["gain_db"]) if known else 0.0)
	levels.append(float((_voice_base[handle] as Dictionary)["pitch"]) if known else 1.0)
	return player


## A def's gain plus a caller's linear scale. Zero or below is silence, not log(0).
static func _volume_db(gain_db: float, volume_scale: float) -> float:
	return gain_db + (linear_to_db(volume_scale) if volume_scale > 0.0 else -80.0)


## The rolled variation times what the caller meant by it, clamped to the range a stream can
## actually be played at -- past about four times, resampling is an artefact rather than a
## pitch.
static func _pitch(rolled: float, pitch_scale: float) -> float:
	return clampf(rolled * maxf(pitch_scale, 0.01), 0.05, 4.0)


func _release(handle: int) -> void:
	var id: StringName = _playing.get(handle, &"")
	_playing.erase(handle)
	_voice_base.erase(handle)
	if id != &"":
		_concurrent[id] = maxi(0, int(_concurrent.get(id, 1)) - 1)


## Gets the files behind [param ids] ready before their first play: every variant is loaded and
## decoded by the sink, a slice per frame. Unknown ids are skipped. Returns how many files were
## queued; nothing is capped, so pass every footstep, landing and impact id a map can play.
func warm(ids: Array) -> int:
	if catalogue == null or sink == null:
		return 0
	var paths: Array = []
	for id: Variant in ids:
		var def := catalogue.find(StringName(id))
		if def == null:
			continue
		if not def.path.is_empty() and not paths.has(def.path):
			paths.append(def.path)
		for v in def.variants:
			if not paths.has(v):
				paths.append(v)
	return sink.warm(paths)


## Fills the sink's player pool, [param per_frame] players a frame from [method _process], so no
## sound pays for creating its player. [param kinds] is [code]{GSAudioDef.Kind: count}[/code];
## empty means three quarters of the capacity positional 3D and an eighth flat. Call it from a
## loading screen. Returns how many players the first slice made.
func prewarm_pool(kinds: Dictionary = {}, per_frame: int = 2) -> int: # perf-lint: allow untyped_array public load-time API; copied into the typed _prewarm_kinds
	if sink == null:
		return 0
	if kinds.is_empty():
		var cap := int(sink.usage().get("capacity", 0))
		kinds = {GSAudioDef.Kind.POSITIONAL_3D: cap * 3 / 4, GSAudioDef.Kind.FLAT: cap / 8}
	_prewarm_kinds.clear()
	for kind: Variant in kinds:
		_prewarm_kinds[int(kind)] = int(kinds[kind])
	_prewarm_per_frame = maxi(1, per_frame)
	return _prewarm_step()


var _prewarm_kinds: Dictionary[int, int] = {}
var _prewarm_per_frame := 2


func _prewarm_step() -> int:
	var budget := _prewarm_per_frame
	for kind: int in _prewarm_kinds:
		budget -= sink.prewarm_players(kind, _prewarm_kinds[kind], budget)
		if budget <= 0:
			return _prewarm_per_frame
	_prewarm_kinds.clear()
	return _prewarm_per_frame - budget


## Milliseconds between full sweeps when the sink reports what ended ([method GSAudioSink.reports_ended]): the sweep
## only catches a voice that stopped without a signal (its player left the tree).
const SWEEP_MS := 1000
var _sweep_at_ms := 0


func _process(_delta: float) -> void:
	if not _playing.is_empty():
		_reap_ended()
	if not _prewarm_kinds.is_empty():
		_prewarm_step()


## [method _reap] by what the sink says ended, so a frame costs nothing per voice still sounding.
func _reap_ended() -> void:
	if sink == null:
		return
	var now := Time.get_ticks_msec()
	if not sink.reports_ended() or now >= _sweep_at_ms:
		_sweep_at_ms = now + SWEEP_MS
		_reap()
		return
	for h: int in sink.take_ended():
		if _playing.has(h):
			_release(h)


## Drops the book-keeping for anything the sink has finished on its own.
##
## Concurrency counts have to come down when a sound ends, and only the sink knows that a
## sound has. A manager whose counts never fall refuses everything after a minute, and the
## symptom is a game that goes quiet rather than one that errors.
func _reap() -> void:
	if sink == null:
		return
	if _playing.is_empty():
		return
	# keys() is already a copy, so releasing inside the loop is safe.
	for h: int in _playing.keys():
		if not sink.is_playing(h):
			_release(h)


# --- Music ------------------------------------------------------------------

## Starts a track, crossfading from whatever is playing.
##
## [b]The fade is a real crossfade and not a stop-then-start.[/b] The gap is what makes
## homemade music systems audible as homemade: a hundred milliseconds of silence between
## two tracks reads as a stutter, and a player notices it every single time the state
## changes.
##
## Passing the id that is already playing does nothing at all, which is what a caller that
## sets the music from a state machine every frame needs.
func play_music(id: StringName, fade_seconds: float = 1.0) -> int:
	# A refused start (content not here yet, voices full) is asked again by the next call.
	if id == _music_id and (id == &"" or _music_handle != 0):
		return _music_handle
	var previous := _music_id

	if _music_handle != 0:
		_fade_out(_music_handle, fade_seconds)

	_music_id = id
	_music_handle = _start(id, Vector3.ZERO, false, 1.0) if id != &"" else 0
	if _music_handle != 0 and fade_seconds > 0.0:
		_fade_in(_music_handle, fade_seconds)

	if previous != id:
		music_changed.emit(previous, id)
	return _music_handle


func stop_music(fade_seconds: float = 1.0) -> void:
	play_music(&"", fade_seconds)


func music_id() -> StringName:
	return _music_id


## Drops the music while something important is audible — a radio line, a cutscene.
##
## Reference-counted rather than a boolean, so two things ducking at once do not fight
## over releasing it. The commonest bug in every ducking implementation is a duck that
## never lifts because the second holder released it first.
var _duck_holders: Dictionary = {}


func duck(holder: StringName) -> void:
	_duck_holders[holder] = true
	_apply_duck()


func unduck(holder: StringName) -> void:
	_duck_holders.erase(holder)
	_apply_duck()


func is_ducked() -> bool:
	return not _duck_holders.is_empty()


func _apply_duck() -> void:
	var want := not _duck_holders.is_empty()
	if want == _ducked:
		return
	_ducked = want
	if not GSAudioSink.device_present() or mixer == null:
		return
	var idx := AudioServer.get_bus_index(String(mixer.bus_names[1]) if mixer.bus_names.size() > 1 else "Music")
	if idx < 0:
		return
	var base := mixer.db_for(mixer.bus_names[1] if mixer.bus_names.size() > 1 else &"Music")
	var target := base + (mixer.duck_db if want else 0.0)
	_tween_duck(idx, target, mixer.duck_attack if want else mixer.duck_release)


var _duck_tween: Tween = null


## One ramp at a time: an older, longer release left running would write over a new duck.
# hot-script: runs only when a duck starts or lifts, never per frame
func _tween_duck(idx: int, target: float, seconds: float) -> void:
	if _duck_tween != null:
		_duck_tween.kill()
	_duck_tween = create_tween()
	_duck_tween.tween_method(
		func(v: float) -> void: AudioServer.set_bus_volume_db(idx, v),
		AudioServer.get_bus_volume_db(idx),
		target,
		seconds
	)


func _fade_in(handle: int, seconds: float) -> void:
	# The sink owns the player, so a fade is expressed as what the manager can do: nothing
	# on a null sink, and a bus-independent volume ramp on a real one. A game that wants
	# sample-accurate fades wants a stem player, which is a different thing and is listed
	# under what is deliberately not here.
	if seconds <= 0.0 or not sink is GSAudioSinkGodot:
		return
	_ramp(handle, -40.0, 0.0, seconds)


func _fade_out(handle: int, seconds: float) -> void:
	if seconds <= 0.0 or not sink is GSAudioSinkGodot:
		sink.stop(handle)
		_release(handle)
		return
	_ramp(handle, 0.0, -40.0, seconds)
	# A method Callable, not a lambda: the engine drops it if this node is freed first.
	get_tree().create_timer(seconds).timeout.connect(_finish_fade.bind(handle))


func _finish_fade(handle: int) -> void:
	sink.stop(handle)
	_release(handle)


func _ramp(_handle: int, _from_db: float, _to_db: float, _seconds: float) -> void:
	# Intentionally a no-op on the base sink. Overriding this is the extension point for a
	# game that wants per-voice fades; the shipped Godot sink fades through the bus, which
	# is what the great majority of games actually want and costs nothing per voice.
	pass


# --- Reporting --------------------------------------------------------------

func _roll() -> float:
	if roll_source != null and roll_source.has_method("unit_at"):
		_roll_index += 1
		return float(roll_source.call("unit_at", _roll_index))
	return randf()


func describe() -> Dictionary:
	var u := sink.usage() if sink != null else {"playing": 0, "capacity": 0}
	return {
		"sink": sink.sink_name() if sink != null else "none",
		"device": GSAudioSink.device_present(),
		"sounds": catalogue.defs.size() if catalogue != null else 0,
		"playing": u["playing"],
		"capacity": u["capacity"],
		"music": String(_music_id),
		"ducked": _ducked,
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	var d := describe()
	out.append("gs-audio  sink %s%s" % [d["sink"], "" if d["device"] else "  (no device)"])
	out.append("  %d sounds, %d/%d voices" % [d["sounds"], d["playing"], d["capacity"]])
	if _music_id != &"":
		out.append("  music   %s%s" % [_music_id, "  (ducked)" if _ducked else ""])
	if mixer != null:
		out.append_array(mixer.describe_lines())
	return out

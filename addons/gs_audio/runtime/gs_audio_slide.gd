class_name GSAudioSlide
extends Node

## The scrape of a body sliding along the ground: one looping voice per sliding body, chosen by its
## surface (found as [GSAudioFootsteps] does; none set plays the generic scrape), louder and higher
## the faster it goes. Use `slide.keep(players, is_sliding_callable)`. Never on a server.

## A slide started or ended, with the surface it scrapes.
signal slide_started(body: Node3D, surface: StringName)
signal slide_stopped(body: Node3D)

var manager: GSAudioManager = null
## The map's ground for colliders that name no surface; empty plays the generic scrape.
var default_surface: StringName = &""
## The server's switch (a game binds its cvar to this).
var enabled: bool = true
## The player's slider (0..1), multiplied into every loop.
var volume: float = 1.0
## Speed (m/s) at which the loop is at full volume and unchanged pitch.
@export_range(1.0, 30.0, 0.5) var full_speed: float = 9.0
## Slower than this the scrape fades out to nothing.
@export_range(0.0, 10.0, 0.1) var quiet_speed: float = 1.0
@export_range(0.0, 1.0, 0.01) var min_pitch_drop: float = 0.25
@export_range(0.05, 5.0, 0.05) var ground_probe: float = 0.6
@export_flags_3d_physics var ground_mask: int = 0xFFFFFFFF
var surface_metas: Array[StringName] = [&"surface", &"gs_fps_surface"]
## Farther than this (m) from the listener a body's slide loop is stopped and only its position kept, so a 32-player
## client pays the ground ray for the few in earshot. Negative: the loop's max_distance plus [member reach_margin];
## 0: every body is asked wherever it is.
var reach: float = -1.0
## How far past the loop's max_distance a body is still asked (the listener moves between frames).
var reach_margin: float = 4.0

# body -> {last, handle, surface, sliding: Callable, opts}
var _bodies: Dictionary = {}
## The read-only empty state a missing body looks up as (no fresh dictionary per call).
const _NONE: Dictionary[String, Variant] = {}
## One ray query reused by [method surface_under], its exclude list rebuilt only when the body changes.
var _ground_query: PhysicsRayQueryParameters3D = null
var _ground_query_body: int = 0

## GameSpice Sim's native gate ([code]GSSimAudioSteps[/code]) settles out-of-reach, off, slow or non-sliding bodies natively,
## to the bit (examples/steps_native_parity); the rest advance here. Used when the extension is loaded, [member native_enabled]
## and [member use_native] are on and no subclass overrides one of [constant HOOKS]; otherwise (web, no library) the script runs.
const NATIVE_CLASS := &"GSSimAudioSteps"
## What the native gate decides itself: a subclass overriding one keeps the script. `_sound_for`, `_shape`, `surface_under`,
## `_stop` and the signals run on both paths.
const HOOKS: PackedStringArray = ["advance", "out_of_reach", "_worth_asking", "_advance", "_out_of_reach"]
## Overriding this one keeps the native gate; only the loops' level and pitch are asked of the script then.
const CURVE_HOOKS: PackedStringArray = ["_shape"]
## Overriding one of these keeps the native gate; a running loop is then shaped and carried by the script every tick.
const VOICE_HOOKS: PackedStringArray = ["_ride", "surface_under"]
## Whether the native gate is used when present. On by default: the packed native passes hold the bodies' state
## and make about four engine calls a body, measured about twice as fast as this script for footsteps and surf
## (examples/steps_native_parity prints both).
static var native_enabled: bool = true
## This node's own switch beside [member native_enabled].
var use_native: bool = true
static var _native_known: int = -1
var _native: Object = null
# The class whose own [constant VOICE_HOOKS] the native gate stands for, and the one surface its loops have (empty: the
# ground is asked every tick). Set in _init: a script that is its own member's default value is never freed.
var _voice_script: Script
var _voice_surface: StringName = &""
# Whether the native gate holds every body's `last` instead of [member _bodies] (loaded once by
# [method _native_load], kept until the tracked set changes: [method _native_release]). It follows `on` by its own
# answers; [member _native_on] corrects it only where the script decided otherwise.
var _native_owns: bool = false
var _native_keys: Array = []
var _native_on := PackedInt32Array()
var _native_args := PackedFloat64Array()
# What `slide_step` shapes loops with ([method _native_curve]); empty while the script's [method _shape] is asked.
var _native_shape := PackedFloat64Array()
var _native_shapes: int = -1
# Whether this node's script overrides a hook (-1: not asked yet); asked once, a script's methods do not change.
var _hooked: int = -1

## Physics ticks [method _physics_process] keeps an answer of [method reach_squared] when the reach comes from the
## catalogue (a lookup per loop); 1 asks every tick. A change of [member reach], [member reach_margin], [member manager]
## or its catalogue is seen at once, a loop's edited max_distance within this many ticks.
var reach_every: int = 30
var _reach_left: int = 0
var _reach_sq: float = 0.0
var _reach_for := Vector2.INF
var _reach_catalogue: GSAudioCatalogue = null
var _reach_defs: int = -1


func _init() -> void:
	_voice_script = GSAudioSlide


## Whether gs-sim's native audio tick is loaded and enabled. A library older than `slide_step` runs the script.
static func native_available() -> bool:
	if _native_known < 0:
		_native_known = 1 if ClassDB.class_exists(NATIVE_CLASS) and ClassDB.class_has_method(NATIVE_CLASS, &"slide_step") else 0
	return native_enabled and _native_known == 1


## Starts following a body. [param sliding] returns whether it slides now.
func track(body: Node3D, sliding: Callable, opts: Dictionary = {}) -> void:
	if body == null or _bodies.has(body):
		return
	_native_release()
	var st: Dictionary[String, Variant] = {
		"last": body.global_position if body.is_inside_tree() else Vector3.ZERO,
		"handle": 0, "surface": &"", "sliding": sliding, "opts": opts,
	}
	_bodies[body] = st


## Follows exactly these bodies (dropping the rest), once a frame, like [method GSAudioFootsteps.keep].
func keep(bodies: Array, sliding_of: Callable) -> void:
	if GSAudioFootsteps.follows_exactly(bodies, _bodies):
		return
	var seen := {}
	for b: Variant in bodies:
		if b is Node3D and is_instance_valid(b):
			seen[b] = true
			if not _bodies.has(b):
				track(b, sliding_of.bind(b))
	for b: Variant in _bodies.keys():
		if seen.has(b):
			continue
		if is_instance_valid(b):
			untrack(b)
		else:
			_drop_freed(b)


## A freed owner can't ride the typed [signal slide_stopped], so its loop stops and no signal fires.
func _drop_freed(body: Variant) -> void:
	_native_release()
	var st: Dictionary = _bodies.get(body, _NONE)
	if manager != null and int(st.get("handle", 0)) != 0:
		manager.stop(int(st["handle"]))
	_bodies.erase(body)


func untrack(body: Node3D) -> void:
	_native_release()
	_stop(body)
	_bodies.erase(body)


func is_sliding(body: Node3D) -> bool:
	return bool(_bodies.get(body, _NONE).get("on", false))


# hot-script: hands the bodies to _native_pass; the loop below is its fallback
func _physics_process(delta: float) -> void:
	if _bodies.is_empty():
		return
	if manager == null:
		manager = GSRegistry.get_node_service(GSAudioManager.SERVICE) as GSAudioManager
	var since := GSFrameCost.now()
	var reach_sq := _reach_kept()
	var ear := manager.listener_position if manager != null else Vector3.ZERO
	if use_native and native_available() and _native_ok():
		_native_pass(delta, reach_sq, ear)
		GSFrameCost.add(&"slide_sounds", since)
		return
	_native_release()
	for body: Variant in _bodies.keys():
		if not is_instance_valid(body):
			_drop_freed(body)
			continue
		var b := body as Node3D
		if not b.is_inside_tree():
			_bodies.erase(body)
			continue
		if reach_sq > 0.0 and b.global_position.distance_squared_to(ear) > reach_sq:
			_out_of_reach(b)
		else:
			_advance(b, delta, false)
	GSFrameCost.add(&"slide_sounds", since)


## Whether the native gate decides as this node would: no subclass overrides what it does itself.
# hot-script: asks the script's own overrides once, then returns the kept answer
func _native_ok() -> bool:
	if _hooked < 0:
		_hooked = 1 if GSNativeHooks.overridden(self, GSAudioSlide, HOOKS, "slide sounds") else 0
	return _hooked == 0


## The speed a body not yet playing must reach to be asked, for the native gate; negative asks every body.
func _native_quiet() -> float:
	return -1.0


## The surf probe the native gate asks for the bodies [method _native_surfer] marks (null: their callables are
## asked), [member _native_args] filled with its arguments; a subclass answers.
func _native_probe() -> Object:
	return null


## Whether [param sliding] is the stock question the native gate answers with [method _native_probe] itself.
func _native_surfer(_body: Node3D, _sliding: Callable) -> bool:
	return false


## The switch the native gate puts in front of the probe's answer.
func _native_surfing_on() -> bool:
	return true


## Fills [member _native_shape] with the numbers of [method _shape] (quiet and full speed, pitch drop, volume), or
## empties it when a subclass swaps the curve; that subclass's [method _shape] is asked then.
func _native_curve() -> void:
	if _native_shapes < 0:
		_native_shapes = 0 if GSNativeHooks.overridden(self, GSAudioSlide, CURVE_HOOKS, "slide curve") else 1
	_native_shape.resize(4 * _native_shapes)
	if _native_shapes == 1:
		_native_shape[0] = quiet_speed
		_native_shape[1] = full_speed
		_native_shape[2] = min_pitch_drop
		_native_shape[3] = volume


## Makes the native gate, once a node, and leaves it the running loops: it then reads [member manager], [member _bodies]
## (`handle`, `surface` and `opts` of each state), [member surface_metas], [member default_surface], [member ground_probe]
## and [member ground_mask] by name from here, so a rename needs gs-sim's too.
func _bind_native() -> void:
	_native = ClassDB.instantiate(NATIVE_CLASS)
	if ClassDB.class_has_method(NATIVE_CLASS, &"slide_voices") \
			and not GSNativeHooks.overridden(self, _voice_script, VOICE_HOOKS, "slide voices"):
		_native.call(&"slide_voices", self, GSAudioStock.surface_of, _voice_surface)


## [method _physics_process] with the native gate: what it leaves (a freed or out-of-tree body, a loop to stop out of
## reach, a sliding body with its speed, level and pitch, one to stop) is handled here, in order.
func _native_pass(delta: float, reach_sq: float, ear: Vector3) -> void:
	if _native == null:
		_bind_native()
	if not _native_owns:
		_native_load()
	var keys := _native_keys
	_native_curve()
	var rest: PackedFloat64Array = _native.call(&"slide_step", delta, reach_sq, ear, enabled, _native_quiet(),
		_native_probe(), _native_args, _native_surfing_on(), _native_shape)
	var curve := not _native_shape.is_empty()
	_native_on.clear()
	var dropped := false
	for j in range(0, rest.size(), 8):
		var i := int(rest[j])
		var code := int(rest[j + 1])
		var body: Variant = keys[i]
		if code == 0:
			dropped = true
			if not is_instance_valid(body):
				_drop_freed(body)
			else:
				_native_release()
				_bodies.erase(body)
			continue
		var st: Dictionary = _bodies.get(body, _NONE)
		if st.is_empty():
			continue
		var b := body as Node3D
		if code == 1:
			_out_of_reach(b)
		elif code == 4:
			_stop(b)
		else:
			_ride(b, st, Vector3(rest[j + 5], rest[j + 6], rest[j + 7]), rest[j + 2], curve, rest[j + 3], rest[j + 4])
		var on := bool(st.get("on", false))
		if on != (code == 3):
			_native_on.append(i * 2 + (1 if on else 0))
	if _native_owns and not dropped and not _native_on.is_empty():
		_native.call(&"slide_on", _native_on)


## Hands every body's `last`, `on` and question to the native gate.
func _native_load() -> void:
	for b: Variant in _bodies.keys():
		if not is_instance_valid(b):
			_drop_freed(b)
	_native_keys = _bodies.keys()
	var n := _native_keys.size()
	var last := PackedVector3Array()
	last.resize(n)
	var on := PackedByteArray()
	on.resize(n)
	var sliding := Array()
	sliding.resize(n)
	var surfer := PackedByteArray()
	surfer.resize(n)
	for i in n:
		var b: Variant = _native_keys[i]
		var st: Dictionary = _bodies[b]
		last[i] = st["last"]
		on[i] = 1 if bool(st.get("on", false)) else 0
		sliding[i] = st["sliding"]
		surfer[i] = 1 if (b is Node3D and _native_surfer(b, st["sliding"])) else 0
	_native.call(&"slide_load", _native_keys, last, on, sliding, surfer)
	_native_owns = true


## Writes the native gate's `last` positions back into [member _bodies] (it keeps holding them). A suite calls this
## before reading [member _bodies].
func native_sync() -> void:
	if not _native_owns or _native == null:
		return
	var last: PackedVector3Array = _native.call(&"slide_last")
	for i in mini(_native_keys.size(), last.size()):
		var st: Dictionary = _bodies.get(_native_keys[i], {})
		if not st.is_empty():
			st["last"] = last[i]


## Takes `last` back from the native gate before [member _bodies] changes; the next native pass loads again.
func _native_release() -> void:
	if not _native_owns:
		return
	native_sync()
	_native_owns = false
	_native_keys = []


## [method reach_squared] as [method _physics_process] uses it, kept for [member reach_every] ticks.
# hot-script: compares four kept values; reach_squared() may be overridden, so a script answers it
func _reach_kept() -> float:
	var catalogue: GSAudioCatalogue = manager.catalogue if manager != null else null
	var defs := catalogue.defs.size() if catalogue != null else 0
	var asked := Vector2(reach, reach_margin)
	_reach_left -= 1
	if _reach_left > 0 and catalogue == _reach_catalogue and defs == _reach_defs and asked == _reach_for:
		return _reach_sq
	_reach_left = reach_every
	_reach_catalogue = catalogue
	_reach_defs = defs
	_reach_for = asked
	_reach_sq = reach_squared()
	return _reach_sq


## [member reach] squared as this frame uses it; 0 when every body is asked (no manager, no catalogue,
## a loop with no max_distance, or [member reach] 0).
func reach_squared() -> float:
	if reach > 0.0:
		return reach * reach
	if reach == 0.0 or manager == null or manager.catalogue == null:
		return 0.0
	var far := 0.0
	for id: StringName in _sound_ids():
		var def := manager.catalogue.find(id)
		if def == null:
			continue
		if def.max_distance <= 0.0:
			return 0.0
		far = maxf(far, def.max_distance)
	if far <= 0.0:
		return 0.0
	return (far + reach_margin) * (far + reach_margin)


## A body out of earshot this frame: its loop stops, its position is kept so its speed is right when it
## comes back. Public so a suite can step it with no physics running.
func out_of_reach(body: Node3D) -> void:
	_native_release()
	_out_of_reach(body)


func _out_of_reach(body: Node3D) -> void:
	var st: Dictionary = _bodies.get(body, _NONE)
	if st.is_empty():
		return
	st["last"] = body.global_position
	if bool(st.get("on", false)):
		_stop(body)


## One body, one physics frame. Public so a suite can step it with no physics running.
func advance(body: Node3D, delta: float) -> void:
	_native_release()
	_advance(body, delta, false)


## [method advance]; [param asked]: the body was already asked this tick and slides.
func _advance(body: Node3D, delta: float, asked: bool) -> void:
	var st: Dictionary = _bodies.get(body, _NONE)
	if st.is_empty():
		return
	var pos := body.global_position
	var last: Vector3 = st["last"]
	st["last"] = pos
	var speed := Vector2(pos.x - last.x, pos.z - last.z).length() / maxf(delta, 0.0001)
	# A respawn or a correction is not a slide.
	if speed > 60.0:
		speed = 0.0
	var on: bool = st.get("on", false)
	var want: bool = asked or (enabled and _worth_asking(on, speed) and bool((st["sliding"] as Callable).call()))
	if not want:
		if on:
			_stop(body)
		return
	_ride(body, st, pos, speed, false, 0.0, 0.0)


## A sliding body's loop this tick: started, moved to another surface's, or shaped and carried along. With
## [param shaped_natively], [param level] (before the body's `loudness`) and [param pitch] stand for [method _shape].
func _ride(body: Node3D, st: Dictionary[String, Variant], pos: Vector3, speed: float, shaped_natively: bool, level: float,
		pitch: float) -> void:
	var on: bool = st.get("on", false)
	var opts: Dictionary = st["opts"]  # perf-lint: allow untyped_array the caller's own dictionary, read live as before
	var surface: StringName = opts.get("surface", &"")
	if surface == &"":
		surface = surface_under(body)
	if not on or surface != st["surface"]:
		var restart := on
		if restart and manager != null:
			manager.stop(int(st["handle"]))
		st["on"] = true
		st["surface"] = surface
		st["handle"] = 0
		if not restart:
			slide_started.emit(body, surface)
	if manager == null:
		return
	var loudness := float(opts.get("loudness", 1.0))
	var shaped := Vector2(level * loudness, pitch) if shaped_natively else _shape(speed, loudness)
	var vol: float = shaped.x
	var h: int = int(st["handle"])
	if h != 0 and manager.shape(h, vol, shaped.y):
		manager.move(h, pos)
		return
	if vol <= 0.0:
		return
	st["handle"] = manager.play_at(_sound_for(surface), pos, vol, shaped.y)


## Whether to ask the body's `sliding` callable this tick; false reads as "not sliding". A subclass skips the question
## when the answer cannot be heard (a body not yet playing, too slow to be audible).
func _worth_asking(_playing: bool, _speed: float) -> bool:
	return true


var _slide_ids: Array[StringName] = []


## Every loop [method _sound_for] can return, for [method reach_squared]; a subclass that swaps one swaps both.
func _sound_ids() -> Array[StringName]:
	if _slide_ids.is_empty():
		_slide_ids.append(GSAudioStock.slide_id(&""))
		for s: StringName in GSAudioStock.SURFACES:
			_slide_ids.append(GSAudioStock.slide_id(s))
	return _slide_ids


## The loop to play on [param surface]; a subclass swaps it.
func _sound_for(surface: StringName) -> StringName:
	return GSAudioStock.slide_id(surface)


## (volume, pitch) at [param speed] m/s; a subclass swaps the curve.
func _shape(speed: float, loudness: float) -> Vector2:
	var t := clampf((speed - quiet_speed) / maxf(full_speed - quiet_speed, 0.01), 0.0, 1.0)
	return Vector2(t * volume * loudness, lerpf(1.0 - min_pitch_drop, 1.0, t) + 0.1 * maxf(speed / full_speed - 1.0, 0.0))


func _stop(body: Node3D) -> void:
	var st: Dictionary = _bodies.get(body, _NONE)
	if st.is_empty() or not bool(st.get("on", false)):
		return
	if manager != null and int(st["handle"]) != 0:
		manager.stop(int(st["handle"]))
	st["handle"] = 0
	st["on"] = false
	slide_stopped.emit(body)


## The surface under a body: what the ground collider says, else [member default_surface].
func surface_under(body: Node3D) -> StringName:
	var world := body.get_world_3d()
	if world != null:
		if _ground_query == null:
			_ground_query = PhysicsRayQueryParameters3D.new()
		var q := _ground_query
		q.from = body.global_position + Vector3.UP * 0.3
		q.to = body.global_position + Vector3.DOWN * ground_probe
		q.collision_mask = ground_mask
		var id := body.get_instance_id()
		if _ground_query_body != id:
			_ground_query_body = id
			q.exclude = [(body as CollisionObject3D).get_rid()] if body is CollisionObject3D else []
		var hit := world.direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			var s := GSAudioFootsteps.surface_of_collider(hit.get("collider"), int(hit.get("shape", -1)), surface_metas)
			if s != &"":
				return s
	return GSAudioStock.surface_of(String(default_surface))


func describe() -> Dictionary:
	var n := 0
	for b: Variant in _bodies:
		if bool(_bodies[b].get("on", false)):
			n += 1
	return {"bodies": _bodies.size(), "sliding": n, "enabled": enabled, "volume": volume}

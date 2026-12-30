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

## GameSpice Sim's tick ([code]GSSimAudioSteps.slide_pass[/code]): it reads this node's settings by name, shapes and
## carries every running loop, and calls [method _on_slide] for what happened. Without the library no slide plays.
const NATIVE_CLASS := &"GSSimAudioSteps"
const _Native := preload("res://addons/gs_audio/core/gs_audio_native.gd")
## Overriding this one keeps the native tick; only the loops' level and pitch are asked of the script then.
const CURVE_HOOKS: PackedStringArray = ["_shape"]
## Overriding one of these keeps the native tick; a running loop is then shaped and carried by the script every tick.
const VOICE_HOOKS: PackedStringArray = ["_ride", "surface_under"]
var _native: Object = null
var _native_asked: bool = false
# The class whose own [constant VOICE_HOOKS] the native tick stands for, and the one surface its loops have (empty: the
# ground is asked every tick). Set in _init: a script that is its own member's default value is never freed.
var _voice_script: Script
var _voice_surface: StringName = &""
# Whether the native tick holds every body's `last` instead of [member _bodies] (loaded once by
# [method _native_load], kept until the tracked set changes: [method _native_release]).
var _native_owns: bool = false
var _native_keys: Array = []

## Physics ticks the native tick keeps an answer of [method reach_squared] when the reach comes from the
## catalogue (a lookup per loop); 1 asks every tick. A change of [member reach], [member reach_margin], [member manager]
## or its catalogue is seen at once, a loop's edited max_distance within this many ticks.
var reach_every: int = 30


func _init() -> void:
	_voice_script = GSAudioSlide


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
	if _follows(bodies):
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


# native-twin: GSSimAudioSteps.follows
## Whether [param bodies] are exactly the bodies followed now (a [method keep] call's usual frame).
func _follows(bodies: Array) -> bool:  # perf-lint: allow untyped_array keep() is handed an untyped Array of bodies
	if not _native_asked:
		_bind_native()
	return _native != null and _native.follows(bodies, _bodies)


## A freed owner can't ride the typed [signal slide_stopped], so its loop stops and no signal fires.
func _drop_freed(body: Variant) -> void:
	_native_release()
	var st: Dictionary = _bodies.get(body, _NONE)  # perf-lint: allow untyped_array the tracked body's state
	if manager != null and int(st.get("handle", 0)) != 0:
		manager.stop(int(st["handle"]))
	_bodies.erase(body)


func untrack(body: Node3D) -> void:
	_native_release()
	_stop(body)
	_bodies.erase(body)


func is_sliding(body: Node3D) -> bool:
	return bool(_bodies.get(body, _NONE).get("on", false))


# native-twin: GSSimAudioSteps.slide_pass
func _physics_process(delta: float) -> void:
	if _bodies.is_empty():
		return
	if manager == null:
		manager = GSRegistry.get_node_service(GSAudioManager.SERVICE) as GSAudioManager
	if not _native_asked:
		_bind_native()
	if _native == null:
		return
	if not _native_owns:
		_native_load()
	var since := GSFrameCost.now()
	_native.slide_pass(self, delta)
	GSFrameCost.add(&"slide_sounds", since)


## Whether [param sliding] is the stock question the native tick answers itself, from the probe [method _bind_curve] gave.
func _native_surfer(_body: Node3D, _sliding: Callable) -> bool:
	return false


## Tells the native tick whose numbers shape the loops: this node's (1), or [method _shape] (0) when a subclass swaps it.
func _bind_curve() -> void:
	var curve := 0 if GSNativeHooks.overridden(self, GSAudioSlide, CURVE_HOOKS, "slide curve") else 1
	_native.call(&"slide_setup", null, null, curve)


## Makes the native tick, once a node, and leaves it the running loops: it then reads this node's settings, [member manager],
## [member _bodies] (`handle`, `surface` and `opts` of each state) and [member _native_keys] by name, so a rename needs
## gs-sim's too.
func _bind_native() -> void:
	_native_asked = true
	_native = _Native.make(NATIVE_CLASS, &"slide_pass", 324)
	if _native == null:
		return
	_bind_curve()
	if not GSNativeHooks.overridden(self, _voice_script, VOICE_HOOKS, "slide voices"):
		_native.call(&"slide_voices", self, GSAudioStock.surface_of, _voice_surface)


## What happened to [param body], from the native tick: 0 freed or out of the tree, 1 out of reach, 3 it slides and its
## loop starts, moves to another surface or is shaped by an override, 4 it stopped. Returns whether it slides on.
func _on_slide(body: Variant, code: int, pos: Vector3, speed: float, curved: bool, level: float, pitch: float) -> bool:
	if not is_instance_valid(body):
		_drop_freed(body)
		return false
	var st: Dictionary = _bodies.get(body, _NONE)  # perf-lint: allow untyped_array the tracked body's state
	if st.is_empty():
		return false
	match code:
		0:
			_native_release()
			_bodies.erase(body)
			return false
		1:
			_out_of_reach(body)
		4:
			_stop(body)
		_:
			_ride(body, st, pos, speed, curved, level, pitch)
	return bool(st.get("on", false))


## Hands every body's `last`, `on` and question to the native tick.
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


## Writes the native tick's `last` positions back into [member _bodies] (it keeps holding them). A suite calls this
## before reading [member _bodies].
func native_sync() -> void:
	if not _native_owns or _native == null:
		return
	var last: PackedVector3Array = _native.call(&"slide_last")
	for i in mini(_native_keys.size(), last.size()):
		var st: Dictionary = _bodies.get(_native_keys[i], {})
		if not st.is_empty():
			st["last"] = last[i]


## Takes `last` back from the native tick before [member _bodies] changes; the next tick loads again.
func _native_release() -> void:
	if not _native_owns:
		return
	native_sync()
	_native_owns = false
	_native_keys = []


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


func _out_of_reach(body: Node3D) -> void:
	var st: Dictionary = _bodies.get(body, _NONE)  # perf-lint: allow untyped_array the tracked body's state
	if st.is_empty():
		return
	st["last"] = body.global_position
	if bool(st.get("on", false)):
		_stop(body)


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
	var st: Dictionary = _bodies.get(body, _NONE)  # perf-lint: allow untyped_array the tracked body's state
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

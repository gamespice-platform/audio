class_name GSAudioFootsteps
extends Node

## Footsteps and gear rustle for every body that walks: the player, other players, bots. One node per game.
##
## [codeblock]
## var steps := GSAudioFootsteps.attach(self, audio_manager, player_body, &"grass")
## steps.track(bot_body)                    # a CharacterBody3D, or any Node3D
## steps.set_gear(player_body, &"rifle")    # on a weapon switch; &"none" is silent
## [/codeblock]
##
## [b]A step is distance, not time.[/b] A step plays every [member stride_walk] to
## [member stride_run] metres travelled on the ground, so a body pushed by netcode
## interpolation, a bot steered by a navigation agent and a player all step at the rate
## they really move, and nothing needs an animation event.
##
## [b]Slow is silent.[/b] Under [member quiet_speed] nothing plays. Sneaking is a mechanic
## in a hiding game, and a footstep system with no quiet speed makes it impossible.
##
## [b]The surface comes from what is underfoot.[/b] A ray down from the body finds the
## collider; its `surface` or `gs_fps_surface` meta (or a parent's, three levels up), a `surface_<name>` group,
## or its node name ("Floor_Wood") names it, folded through [method GSAudioStock.surface_of];
## anything else is [member default_surface], which a game sets per map.
##
## [b]Never on a server.[/b] It only plays; [signal stepped] tells a game what was heard,
## which is how a bot that listens hears without a second footstep system.

## A step, with the surface and how loud it was (0..1 of a run).
signal stepped(body: Node3D, surface: StringName, loudness: float)

var manager: GSAudioManager = null

## The ground of the current map, for colliders that name no surface.
var default_surface: StringName = &"concrete"

## Below this speed (m/s) a body makes no sound.
@export_range(0.0, 10.0, 0.05) var quiet_speed: float = 1.4
## At and above this speed a step is at full loudness.
@export_range(0.5, 30.0, 0.1) var run_speed: float = 6.0
@export_range(0.3, 5.0, 0.05) var stride_walk: float = 1.5
@export_range(0.3, 5.0, 0.05) var stride_run: float = 2.3
## Loudness of a step at [member quiet_speed]; a run is 1.0.
@export_range(0.0, 1.0, 0.01) var walk_loudness: float = 0.45
## How far below a body's origin the ground can be and still count as underfoot.
@export_range(0.05, 5.0, 0.05) var ground_probe: float = 0.6
## Seconds in the air before touching down makes a landing.
@export_range(0.0, 2.0, 0.01) var landing_air_time: float = 0.3
## Meta keys a collider (or the hit shape) may name its surface under, first match wins.
## `gs_fps_surface` is GameSpice Player Controller's own, so a map that already tells the movement
## what it is made of tells the footsteps too.
var surface_metas: Array[StringName] = [&"surface", &"gs_fps_surface"]

## The gear of a body neither [method set_gear] nor its `gear` option names: a [constant GSAudioStock.GEAR_CLASSES]
## entry, or `none`.
var default_gear: StringName = &"none"
## The player's own body: its gear is never culled and is never refused for others'.
var local_body: Node3D = null
## Metres from the listener past which another body's gear is not played. 0 is no limit.
@export_range(0.0, 100.0, 0.5) var gear_distance: float = 10.0

## Optional `func(body: Node3D) -> StringName`, asked only when that body's step plays, so a game reads
## the held weapon then instead of following every switch. Empty answer: the usual rules.
var gear_of: Callable = Callable()

# body -> gear class set by set_gear.
var _gear: Dictionary[Variant, StringName] = {}
# surface -> [walk id, run id, landing id], worked out once.
var _ids: Dictionary[StringName, Array] = {} # values are Array[StringName]
# gear class -> Array[StringName] [others' id, own id].
var _gear_ids: Dictionary[StringName, Array] = {}
# True while the step being played is a landing.
var _landing: bool = false
## What the native tick reports instead of a loudness for a landing.
const _NATIVE_LANDING := -2.0
const _NO_IDS: Array[StringName] = []

## Metres from the manager's listener past which a body is not stepped at all: no ground
## ray, no [signal stepped], no play. 0 steps every body. Set it a little past the loudest
## step's `max_distance` in a game whose steps are only ever heard, never read by rules.
@export_range(0.0, 500.0, 0.5) var hear_distance: float = 0.0

## Physics layers the ground ray sees.
@export_flags_3d_physics var ground_mask: int = 0xFFFFFFFF

## The map's water, world boxes. A step in one is a wading step, and a tracked body going into one splashes.
var water: Array[AABB] = []
## How far below its origin a body is also looked for in [member water] (its feet).
@export_range(0.0, 3.0, 0.05) var water_reach: float = 0.8
## body -> was it in water, for the splash.
var _wet: Dictionary[Variant, bool] = {}

# body -> {last: Vector3, travelled: float, air: float, grounded: bool, surface: StringName, opts}
## When set, a body on a surf ramp makes no steps or landings ([GSAudioSurf] plays its glide).
var surf_rules: GSAudioSurfRules = null

var _bodies: Dictionary = {}
## The read-only empty state a missing body looks up as (no fresh dictionary per call).
const _NONE := {}
var _ground_query: PhysicsRayQueryParameters3D = null
var _ground_query_body: int = 0

## GameSpice Sim's native tick ([code]GSSimAudioSteps[/code]): the same steps to the bit (GameSpice Audio's examples/steps_native_parity),
## used when the extension is loaded, [member native_enabled] and [member use_native] are on and no subclass overrides one
## of [constant HOOKS]. On the web, or with no library, the script runs.
const NATIVE_CLASS := &"GSSimAudioSteps"
## What the native tick does itself: a subclass overriding one keeps the script. `surface_under`, `_step` and
## [signal stepped] run on both paths.
const HOOKS: PackedStringArray = ["advance", "_grounded", "_ground_hit", "splash_pass", "in_water"]
## What names the ground under a step: a subclass overriding one is asked per step, else the native tick answers it.
const GROUND_HOOKS: PackedStringArray = ["surface_under", "surface_of_collider"]
## What plays a due step: a subclass overriding one is handed each step, else the native tick plays them itself.
const PLAY_HOOKS: PackedStringArray = ["_step", "_land", "_gear_step", "_native_splash_pass"]
## Whether the native tick is used when present. On by default: the packed native passes hold the bodies' state
## and make about four engine calls a body, measured about twice as fast as this script for footsteps and surf
## (examples/steps_native_parity prints both).
static var native_enabled: bool = true
## This node's own switch beside [member native_enabled].
var use_native: bool = true
static var _native_known: int = -1
var _native: Object = null
var _native_tun := PackedFloat64Array()
var _native_surf_args := PackedFloat64Array()
# Whether the native tick holds the bodies' state (last, travelled, air, grounded) instead of [member _bodies]:
# loaded once ([method _native_load]) and kept there until the tracked set changes ([method _native_release]).
var _native_owns: bool = false
var _native_keys: Array = []
# Whether the loaded gs-sim runs the splash pass too (it then holds [member _wet] with the rest).
var _native_splash: bool = false
# Whether this node's script overrides a hook (-1: not asked yet); asked once, a script's methods do not change.
var _hooked: int = -1
## Whether the native tick names the ground (the library can and no [constant GROUND_HOOKS] is overridden).
var _native_names: bool = false
## Whether the native tick plays what is due (the library can and no [constant PLAY_HOOKS] is overridden).
var _native_plays: bool = false
## The surface that came with the step being played (a StringName); null asks [method surface_under].
var _ground: Variant = null


# hot-script: a cached class check
## Whether gs-sim's native audio tick is loaded and enabled.
static func native_available() -> bool:
	if _native_known < 0:
		# A library without the landing mark would play a landing as a run step.
		_native_known = 1 if ClassDB.class_exists(NATIVE_CLASS) \
			and ClassDB.class_has_method(NATIVE_CLASS, &"steps_marks_landings") else 0
	return native_enabled and _native_known == 1


## A steps node wired with the usual defaults: the stock sounds the manager's catalogue lacks are added, the
## local body is tracked with light gear, and the node is added under [param parent].
static func attach(
	parent: Node, audio: GSAudioManager, own_body: Node3D = null, surface: StringName = &"concrete"
) -> GSAudioFootsteps:
	var steps := GSAudioFootsteps.new()
	steps.name = "Footsteps"
	steps.manager = audio
	steps.default_surface = surface
	steps.default_gear = &"light"
	steps.local_body = own_body
	if audio != null:
		if audio.catalogue == null:
			audio.catalogue = GSAudioCatalogue.new()
		GSAudioStock.add_to(audio.catalogue, false)
	parent.add_child(steps)
	steps.track(own_body)
	return steps


# hot-script: called on a weapon switch
## The gear a body is heard carrying, until it is untracked; cheap enough for every weapon switch.
func set_gear(body: Node3D, kind: StringName) -> void:
	_gear[body] = kind


## Starts stepping for a body. [param opts]: `surface` (fixed surface for this body),
## `loudness` (scale), `grounded` (a Callable returning bool, for a body that is not a
## CharacterBody3D and knows better than a ray), `gear` (its class, unless [method set_gear] says).
func track(body: Node3D, opts: Dictionary = {}) -> void:
	if body == null:
		return
	_native_release()
	_bodies[body] = {
		"last": body.global_position if body.is_inside_tree() else Vector3.ZERO,
		"travelled": 0.0, "air": 0.0, "grounded": true, "opts": opts,
	}


# hot-script: called when the set of bodies changes
## Tracks exactly these bodies: starts the new ones and drops the rest. For a game that
## holds its players in a dictionary and calls this once a frame with its values.
func keep(bodies: Array, opts: Dictionary = {}) -> void:
	if follows_exactly(bodies, _bodies):
		return
	var seen := {}
	for b: Variant in bodies:
		if b is Node3D and is_instance_valid(b):
			seen[b] = true
			if not _bodies.has(b):
				track(b, opts)
	for b: Variant in _bodies.keys():
		if not seen.has(b):
			_native_release()
			_bodies.erase(b)
			_wet.erase(b)
			_gear.erase(b)


## Whether [param bodies] are exactly the keys of [param followed] (a keep() call's usual frame), so keep() has nothing to
## add or drop and builds no seen-set or key list. Equal sizes and every body followed is the same set when no body repeats.
static func follows_exactly(bodies: Array, followed: Dictionary) -> bool: # perf-lint: allow untyped_array keep() is handed an untyped Array of bodies and keys its Dictionary by them
	if bodies.size() != followed.size():
		return false
	for b: Variant in bodies:
		if not (b is Node3D and is_instance_valid(b) and followed.has(b)):
			return false
	return true


# hot-script: called when a body leaves
func untrack(body: Node3D) -> void:
	_native_release()
	_bodies.erase(body)
	_wet.erase(body)
	_gear.erase(body)


func is_tracking(body: Node3D) -> bool:
	return _bodies.has(body)


func tracked_count() -> int:
	return _bodies.size()


# hot-script: hands the bodies to _native_pass; the loop below is its fallback
func _physics_process(delta: float) -> void:
	if _bodies.is_empty():
		return
	if manager == null:
		manager = GSRegistry.get_node_service(GSAudioManager.SERVICE) as GSAudioManager
	var since := GSFrameCost.now()
	if use_native and native_available() and _native_ok():
		_native_pass(delta)
		GSFrameCost.add(&"footsteps", since)
		return
	_native_release()
	if not water.is_empty():
		splash_pass()
	for body: Variant in _bodies.keys():
		if not is_instance_valid(body) or not (body as Node3D).is_inside_tree():
			_bodies.erase(body)
			_gear.erase(body)
			continue
		advance(body, delta)
	GSFrameCost.add(&"footsteps", since)


## Whether the native tick steps as this node would: no subclass overrides what it does itself.
# hot-script: asks the script's own overrides once, then returns the kept answer
func _native_ok() -> bool:
	if _hooked < 0:
		_hooked = 1 if GSNativeHooks.overridden(self, GSAudioFootsteps, HOOKS, "footsteps") else 0
	return _hooked == 0


## Makes the native tick, once a node, and has it name the ground: it then reads [member surface_metas],
## [member default_surface], [member ground_probe] and [member ground_mask] by name from here.
func _bind_native() -> void:
	_native = ClassDB.instantiate(NATIVE_CLASS)
	_native_tun.resize(7)
	_native_tun[6] = 1.0
	_native_splash = ClassDB.class_has_method(NATIVE_CLASS, &"splash_tick")
	_native_names = ClassDB.class_has_method(NATIVE_CLASS, &"ground_names") \
			and not GSNativeHooks.overridden(self, GSAudioFootsteps, GROUND_HOOKS, "footstep ground")
	_native_plays = ClassDB.class_has_method(NATIVE_CLASS, &"steps_run") \
			and not GSNativeHooks.overridden(self, GSAudioFootsteps, PLAY_HOOKS, "footstep sounds")
	if _native_names:
		_native.call(&"ground_names", self, GSAudioStock.surface_of)


# hot-script: hands state to GSSimAudioSteps and plays only the step events it returns
## [method _physics_process] natively: the same advance over the bodies the native tick holds, the steps played here.
func _native_pass(delta: float) -> void:
	if _native == null:
		_bind_native()
	# An older library has no splash pass: the script's runs, over its own [member _wet].
	if not water.is_empty() and not _native_splash:
		splash_pass()
	if not _native_owns:
		_native_load()
		if _native_splash:
			_native_load_wet()
	_native_tun[0] = quiet_speed
	_native_tun[1] = run_speed
	_native_tun[2] = stride_walk
	_native_tun[3] = stride_run
	_native_tun[4] = walk_loudness
	_native_tun[5] = landing_air_time
	var surf: Variant = null
	if surf_rules != null and surf_rules.mute_steps:
		surf = surf_rules.native_probe()
		if surf == null:
			surf = surf_rules.is_surfing
		else:
			_native_surf_args = surf_rules.native_args(_native_surf_args)
	var hear := hear_distance if manager != null else 0.0
	if _native_plays:
		_native_run(delta, hear, surf)
		return
	if not water.is_empty() and _native_splash:
		_native_splash_pass()
	var steps: Array = _native.call(&"steps_tick", delta, _native_tun, manager.listener_position if manager != null else Vector3.ZERO, hear, surf,
		_native_surf_args, ground_probe, ground_mask)
	for i in range(0, steps.size(), 3 if _native_names else 2):
		var body: Variant = steps[i]
		var loudness := float(steps[i + 1])
		var landed := loudness == _NATIVE_LANDING
		if loudness < 0.0 and not landed:
			# Freed or out of the tree: the native tick dropped it already.
			_bodies.erase(body)
			_gear.erase(body)
			_native_keys.erase(body)
			continue
		var st: Dictionary = _bodies.get(body, _NONE)
		if not st.is_empty() and is_instance_valid(body):
			_ground = steps[i + 2] if _native_names else null
			if landed:
				_land(body, st)
			else:
				_step(body, st, loudness)
			_ground = null


# native-twin: GSSimAudioSteps.steps_run
## The whole pass in GameSpice Sim: it picks and starts every due step, landing, gear and splash sound itself.
func _native_run(delta: float, hear: float, surf: Variant) -> void:
	var desk: Object = manager.play_at_desk if manager != null else null
	_native.call(&"steps_run", self, desk, delta, _native_tun, hear, surf, _native_surf_args)  # perf-lint: allow dynamic_call the optional library has no script type


## Hands every body's state to the native tick (the `grounded` option is read here, once).
func _native_load() -> void:
	_native_keys = _bodies.keys()
	var state := PackedFloat64Array()
	state.resize(_native_keys.size() * 6)
	var grounded := Array()
	grounded.resize(_native_keys.size())
	for i in _native_keys.size():
		var st: Dictionary = _bodies[_native_keys[i]]
		var last: Vector3 = st["last"]
		state[i * 6] = last.x
		state[i * 6 + 1] = last.y
		state[i * 6 + 2] = last.z
		state[i * 6 + 3] = float(st["travelled"])
		state[i * 6 + 4] = float(st["air"])
		state[i * 6 + 5] = 1.0 if bool(st["grounded"]) else 0.0
		var g: Variant = (st["opts"] as Dictionary).get("grounded")
		grounded[i] = g if g is Callable else null
	_native.call(&"steps_load", _native_keys, state, grounded)
	_native_owns = true


# hot-script: hands [member _wet] to GSSimAudioSteps once per load, not per tick
func _native_load_wet() -> void:
	var wet := PackedByteArray()
	wet.resize(_native_keys.size())
	for i in _native_keys.size():
		if _wet.has(_native_keys[i]):
			wet[i] = 2 if _wet[_native_keys[i]] else 1
	_native.call(&"splash_load", wet)  # perf-lint: allow dynamic_call once per load, into Rust


# hot-script: one call into GSSimAudioSteps.splash_tick, plays only the splashes it returns
## [method splash_pass] natively: one call over the loaded bodies, the splashes played here.
func _native_splash_pass() -> void:
	var splashed: Array = _native.call(&"splash_tick", water, water_reach)  # perf-lint: allow all one call into Rust per tick, key and position pairs
	if manager == null:
		return
	for i in range(0, splashed.size(), 2):
		var st: Dictionary = _bodies.get(splashed[i], _NONE)  # perf-lint: allow untyped_array the tracked body's state
		if st.is_empty():
			continue
		var opts: Dictionary = st["opts"]  # perf-lint: allow untyped_array the caller's options
		manager.play_at(GSAudioStock.SPLASH_ID, splashed[i + 1], float(opts.get("loudness", 1.0)))


# hot-script: writes native state back only when the bodies change or a suite reads them
## Writes the native tick's state back into [member _bodies] (it keeps holding it). A suite calls this before
## reading [member _bodies].
func native_sync() -> void:
	if not _native_owns or _native == null:
		return
	var state: PackedFloat64Array = _native.call(&"steps_state")
	for i in mini(_native_keys.size(), state.size() / 6):
		var st: Dictionary = _bodies.get(_native_keys[i], {})
		if st.is_empty():
			continue
		st["last"] = Vector3(state[i * 6], state[i * 6 + 1], state[i * 6 + 2])
		st["travelled"] = state[i * 6 + 3]
		st["air"] = state[i * 6 + 4]
		st["grounded"] = state[i * 6 + 5] != 0.0
	if _native_splash:
		var wet: PackedByteArray = _native.call(&"splash_state")  # perf-lint: allow dynamic_call only on release or a suite read
		for i in mini(_native_keys.size(), wet.size()):
			if wet[i] != 0 and _bodies.has(_native_keys[i]):
				_wet[_native_keys[i]] = wet[i] == 2


## Takes the state back from the native tick before [member _bodies] changes; the next native pass loads it again.
func _native_release() -> void:
	if not _native_owns:
		return
	native_sync()
	_native_owns = false
	_native_keys = []


## Whether [param pos], or the ground [member water_reach] under it, is in [member water].
func in_water(pos: Vector3) -> bool:
	for box in water:
		if box.has_point(pos) or box.has_point(pos + Vector3.DOWN * water_reach):
			return true
	return false


# native-twin: GSSimAudioSteps.splash_tick
## A splash for every tracked body that was dry and now is not; a body first seen in water makes none. Public so a
## suite can run it with no physics running.
func splash_pass() -> void:
	if _native_splash:
		_native_release()
	for body: Variant in _bodies:
		if not is_instance_valid(body) or not (body as Node3D).is_inside_tree():
			continue
		var pos := (body as Node3D).global_position
		var now := in_water(pos)
		var was: bool = _wet.get(body, now)
		_wet[body] = now
		if now and not was and manager != null:
			var opts: Dictionary = _bodies[body]["opts"]  # perf-lint: allow untyped_array the caller's plain options dictionary
			manager.play_at(GSAudioStock.SPLASH_ID, pos, float(opts.get("loudness", 1.0)))


## One body, one physics frame. Public so a suite can step it with no physics running.
func advance(body: Node3D, delta: float) -> void:
	_native_release()
	var st: Dictionary = _bodies.get(body, _NONE)
	if st.is_empty():
		return
	var pos := body.global_position
	var last: Vector3 = st["last"]
	st["last"] = pos
	var moved := Vector2(pos.x - last.x, pos.z - last.z).length()
	# A respawn or a correction is not a walk.
	if moved > 4.0 or delta <= 0.0:
		st["travelled"] = 0.0
		return
	var out_of_earshot := hear_distance > 0.0 and manager != null \
		and manager.listener_position.distance_squared_to(pos) > hear_distance * hear_distance
	if out_of_earshot:
		st["travelled"] = 0.0
		st["air"] = 0.0
		st["grounded"] = true
		return
	if surf_rules != null and surf_rules.mute_steps and surf_rules.is_surfing(body):
		st["travelled"] = 0.0
		st["air"] = 0.0
		st["grounded"] = true
		return
	var grounded := _grounded(body, st)
	if not grounded:
		st["air"] = float(st["air"]) + delta
		st["grounded"] = false
		return
	if not bool(st["grounded"]):
		st["grounded"] = true
		if float(st["air"]) >= landing_air_time:
			_land(body, st)
			st["travelled"] = 0.0
		st["air"] = 0.0
	var speed := moved / delta
	if speed < quiet_speed:
		st["travelled"] = 0.0
		return
	var t := clampf((speed - quiet_speed) / maxf(run_speed - quiet_speed, 0.01), 0.0, 1.0)
	st["travelled"] = float(st["travelled"]) + moved
	if float(st["travelled"]) >= lerpf(stride_walk, stride_run, t):
		st["travelled"] = 0.0
		_step(body, st, lerpf(walk_loudness, 1.0, t))


func _grounded(body: Node3D, st: Dictionary) -> bool:
	var opts: Dictionary = st["opts"]
	if opts.get("grounded") is Callable:
		return bool((opts["grounded"] as Callable).call())
	# A CharacterBody3D that is not simulated here (a remote player placed from snapshots)
	# keeps a stale is_on_floor(), so a false one is asked again of the ground itself.
	if body is CharacterBody3D and (body as CharacterBody3D).is_on_floor():
		return true
	return _ground_hit(body).size() > 0


# hot-script: once per landing event
# A landing is a full step through [method _step], so an override of it hears landings too.
func _land(body: Node3D, st: Dictionary) -> void: # perf-lint: allow untyped_array the tracked body's mixed-value state, as in _step
	_landing = true
	_step(body, st, 1.0)
	_landing = false


# hot-script: once per step event, not per tick: the stride is GSSimAudioSteps
func _step(body: Node3D, st: Dictionary, loudness: float) -> void:
	var opts: Dictionary = st["opts"]
	var fast := loudness >= (walk_loudness + 1.0) * 0.5
	loudness *= float(opts.get("loudness", 1.0))
	var pos := body.global_position
	if not water.is_empty() and in_water(pos):
		stepped.emit(body, &"water", loudness)
		if manager != null:
			manager.play_at(GSAudioStock.WATER_RUN_ID if fast or _landing else GSAudioStock.WATER_STEP_ID, pos, loudness)
			_gear_step(body, opts, loudness)
		return
	var surface: StringName = opts.get("surface", &"")
	if surface == &"":
		surface = _ground if _ground != null else surface_under(body)
	var landing := _landing
	stepped.emit(body, surface, loudness)
	if manager != null:
		var ids: Array[StringName] = _ids.get(surface, _NO_IDS)
		if ids.is_empty():
			ids = _load_ids(surface)
		manager.play_at(ids[2 if landing else (1 if fast else 0)], pos, loudness)
		_gear_step(body, opts, loudness)


## [walk, run, landing] ids of a surface, worked out the first time it is stepped on.
func _load_ids(surface: StringName) -> Array[StringName]:
	var ids := GSAudioStock.surface_ids(surface, manager.catalogue)
	_ids[surface] = ids
	return ids


## [others', own] gear ids of a class, worked out the first time it is heard.
func _load_gear_ids(kind: StringName) -> Array[StringName]:
	var ids := GSAudioStock.gear_ids(kind)
	_gear_ids[kind] = ids
	return ids


# hot-script: once per step event, after a hard distance cull
## The rustle of what a body carries, on its step: nothing for `none`, or for another body past
## [member gear_distance].
func _gear_step(body: Node3D, opts: Dictionary, loudness: float) -> void: # perf-lint: allow untyped_array the tracked body's mixed-value state, as in _step
	var own := body == local_body
	var pos := body.global_position
	if not own and gear_distance > 0.0 \
			and manager.listener_position.distance_squared_to(pos) > gear_distance * gear_distance:
		return
	var kind: StringName = &""
	if gear_of.is_valid():
		kind = gear_of.call(body)  # perf-lint: allow dynamic_call once per audible step event
	if kind == &"":
		kind = _gear.get(body, opts.get("gear", default_gear))
	if kind == &"none" or kind == &"":
		return
	var ids: Array[StringName] = _gear_ids.get(kind, _NO_IDS)
	if ids.is_empty():
		ids = _load_gear_ids(kind)
	manager.play_at(ids[1 if own else 0], pos, loudness)


## The surface under a body: what the ground collider says, else [member default_surface].
func surface_under(body: Node3D) -> StringName:
	var hit := _ground_hit(body)
	if not hit.is_empty():
		var s := surface_of_collider(hit.get("collider"), int(hit.get("shape", -1)), surface_metas)
		if s != &"":
			return s
	return GSAudioStock.surface_of(String(default_surface))


## What a collider says it is made of: the hit shape's `surface` meta, then `surface` meta on
## it or up to three parents, a
## `surface_<name>` group, or a surface word in its or a parent's node name. Empty if none.
##
## [param shape_index] is the hit's shape: one static body built of many boxes (a map built
## from a document) names each box's surface on its [CollisionShape3D], which is asked first.
static func surface_of_collider(
	collider: Object, shape_index: int = -1, metas: Array[StringName] = [&"surface", &"gs_fps_surface"]
) -> StringName:
	if shape_index >= 0 and collider is CollisionObject3D:
		var body := collider as CollisionObject3D
		var owner_id := body.shape_find_owner(shape_index)
		var shape_node := body.shape_owner_get_owner(owner_id) as Node if owner_id >= 0 else null
		if shape_node != null:
			for key in metas:
				if shape_node.has_meta(key):
					var from_shape := GSAudioStock.surface_of(str(shape_node.get_meta(key)))
					if from_shape != &"":
						return from_shape
	var node := collider as Node
	var depth := 0
	while node != null and depth < 4:
		for key in metas:
			if node.has_meta(key):
				var s := GSAudioStock.surface_of(str(node.get_meta(key)))
				if s != &"":
					return s
		for g in node.get_groups():
			var gs := String(g)
			if gs.begins_with("surface_"):
				var s := GSAudioStock.surface_of(gs.trim_prefix("surface_"))
				if s != &"":
					return s
		var by_name := GSAudioStock.surface_of(String(node.name))
		if by_name != &"":
			return by_name
		node = node.get_parent()
		depth += 1
	return &""


func _ground_hit(body: Node3D) -> Dictionary:
	var world := body.get_world_3d()
	if world == null:
		return _NONE
	var pos := body.global_position
	# The surf probe's ray this frame starts at the same point and reaches further: its hit is this ray's.
	if surf_rules != null:
		var seen: Variant = surf_rules.frame_hit(body, pos, ground_probe, ground_mask)
		if seen != null:
			return seen as Dictionary
	# One query reused for every ray (a ray per body per tick otherwise allocates an object and an array each time).
	if _ground_query == null:
		_ground_query = PhysicsRayQueryParameters3D.new()
	var q := _ground_query
	q.from = pos + Vector3.UP * 0.3
	q.to = pos + Vector3.DOWN * ground_probe
	q.collision_mask = ground_mask
	var id := body.get_instance_id()
	if _ground_query_body != id:
		_ground_query_body = id
		q.exclude = [(body as CollisionObject3D).get_rid()] if body is CollisionObject3D else []
	return world.direct_space_state.intersect_ray(q)


func describe() -> Dictionary:
	return {"bodies": _bodies.size(), "default_surface": String(default_surface)}


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"gs-audio footsteps  %d bodies, ground %s, quiet under %.1f m/s" % [
			_bodies.size(), default_surface, quiet_speed],
	])

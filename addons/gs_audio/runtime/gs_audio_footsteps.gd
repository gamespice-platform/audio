class_name GSAudioFootsteps
extends GSSimBodyAudioNode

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

## Metres from the manager's listener past which a body is not stepped at all: no ground
## ray, no [signal stepped], no play. 0 steps every body. Set it a little past the loudest
## step's `max_distance` in a game whose steps are only ever heard, never read by rules.
@export_range(0.0, 500.0, 0.5) var hear_distance: float = 0.0

## How much settled snow lies on the map (0..1), from the game's weather. A step in the open then sounds as snow
## and leaves a boot print (GameSpice Sim 310). 0 lifts the prints.
var snow_depth: float = 0.0:
	set(value):
		snow_depth = value
		if value <= 0.0:
			clear_footprints()
## Whether a step in snow leaves a print.
var footprints: bool = true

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
var _bodies: Dictionary = {}

## GameSpice Sim's tick ([code]GSSimAudioSteps[/code]), which steps every body, names the ground and plays what is due,
## reading this node's settings, [member manager], [member _bodies] and the sound tables by name. A subclass's own
## [code]_step(body, state, loudness)[/code], [code]_land(body, state)[/code],
## [code]_gear_step(body, opts, loudness)[/code] or [code]_on_splash(body, pos)[/code] is called instead of the stock
## sound ([method stock_step] plays that one), and an override of [method surface_under] or
## [method surface_of_collider] is asked per step.
var _native: Object = null
var _native_asked: bool = false
# Whether the native tick holds the bodies' state (last, travelled, air, grounded) instead of [member _bodies]:
# loaded once and kept there until the tracked set changes ([method native_sync] writes it back to be read).
var _native_owns: bool = false
var _native_keys: Array = []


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


# hot-script: rules called when the weather clears or the map goes
## Removes every boot print.
func clear_footprints() -> void:
	var prints := get_node_or_null(^"Footprints")
	if prints != null:
		prints.free()


# hot-script: called on a weapon switch
## The gear a body is heard carrying, until it is untracked; cheap enough for every weapon switch.
func set_gear(body: Node3D, kind: StringName) -> void:
	_gear[body] = kind


## Starts stepping for a body. [param opts]: `surface` (fixed surface for this body),
## `loudness` (scale), `grounded` (a Callable returning bool, for a body that is not a
## CharacterBody3D and knows better than a ray), `gear` (its class, unless [method set_gear] says).
func track(body: Node3D, opts: Dictionary = {}) -> void:
	body_track(body, opts, {})


# hot-script: called when the set of bodies changes
## Tracks exactly these bodies: starts the new ones and drops the rest. For a game that
## holds its players in a dictionary and calls this once a frame with its values.
func keep(bodies: Array, opts: Dictionary = {}) -> void:
	body_keep(bodies, opts)


# hot-script: called when a body leaves
func untrack(body: Node3D) -> void:
	body_untrack(body)


func tracked_count() -> int:
	return _bodies.size()


## The surface under a body: what the ground collider says, else [member default_surface].
func surface_under(body: Node3D) -> StringName:
	return ground_under(body)


## What a collider says it is made of: the hit shape's `surface` meta, then `surface` meta on
## it or up to three parents, a
## `surface_<name>` group, or a surface word in its or a parent's node name. Empty if none.
##
## [param shape_index] is the hit's shape: one static body built of many boxes (a map built
## from a document) names each box's surface on its [CollisionShape3D], which is asked first.
# hot-script: rules runs once per collider; the native step keeps the answer. Per-tick work here: WRITE IT IN RUST.
static func surface_of_collider(
	collider: Object, shape_index: int = -1, metas: Array[StringName] = [&"surface", &"gs_fps_surface"]
) -> StringName:
	return GSSimBodyAudioNode.collider_surface(collider, shape_index, metas)


func describe() -> Dictionary:
	return {"bodies": _bodies.size(), "default_surface": String(default_surface)}


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"gs-audio footsteps  %d bodies, ground %s, quiet under %.1f m/s" % [
			_bodies.size(), default_surface, quiet_speed],
	])

class_name GSAudioSlide
extends GSSimBodyAudioNode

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

## GameSpice Sim's tick ([code]GSSimAudioSteps.slide_pass[/code]): it reads this node's settings, [member manager] and
## [member _bodies] by name and starts, shapes, carries and stops every loop. A subclass's own
## [code]_shape(speed, loudness)[/code] (volume and pitch), [code]_sound_for(surface)[/code] with
## [code]_sound_ids()[/code], [code]_ride[/code], [code]_stop[/code], [code]_on_slide[/code] or [method surface_under]
## is asked instead of the stock answer. Without the library no slide plays.
var _native: Object = null
var _native_asked: bool = false
# The one surface this class's loops have (empty: the ground is asked every tick). Set in _init.
var _voice_surface: StringName = &""
# Whether the native tick holds every body's `last` instead of [member _bodies] (loaded once, kept
# until the tracked set changes; [method native_sync] writes it back to be read).
var _native_owns: bool = false
var _native_keys: Array = []

## Physics ticks the native tick keeps an answer of [method reach_squared] when the reach comes from the
## catalogue (a lookup per loop); 1 asks every tick. A change of [member reach], [member reach_margin], [member manager]
## or its catalogue is seen at once, a loop's edited max_distance within this many ticks.
var reach_every: int = 30


## Starts following a body. [param sliding] returns whether it slides now.
func track(body: Node3D, sliding: Callable, opts: Dictionary = {}) -> void:
	body_track(body, sliding, opts)


## Follows exactly these bodies (dropping the rest), once a frame, like [method GSAudioFootsteps.keep].
func keep(bodies: Array, sliding_of: Callable) -> void:
	body_keep(bodies, sliding_of)


func untrack(body: Node3D) -> void:
	body_untrack(body)


func is_sliding(body: Node3D) -> bool:
	return bool(_bodies.get(body, _NONE).get("on", false))


## The surface under a body: what the ground collider says, else [member default_surface].
func surface_under(body: Node3D) -> StringName:
	return ground_under(body)


func describe() -> Dictionary:
	var n := 0
	for b: Variant in _bodies:
		if bool(_bodies[b].get("on", false)):
			n += 1
	return {"bodies": _bodies.size(), "sliding": n, "enabled": enabled, "volume": volume}

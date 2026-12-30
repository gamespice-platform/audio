class_name GSAmbienceRoof
extends RefCounted

## Whether the listener stands under a roof: a short upward ray a few times a second, with hysteresis
## so a doorway does not flap the mood. Call `step(delta, eye, space)` each frame and feed
## [method GSAmbience.set_indoors] with `roofed`.

## How far up a ceiling counts, in metres. A hangar's or a stadium's roof beyond it is the open air.
var height := 8.0

## Seconds between rays.
var interval := 0.25

## Physics layers the ray tests.
var mask := 1

## Consecutive rays that must agree before the state flips: going in is quicker than coming out.
var enter_hits := 2
var leave_misses := 4

var roofed := false

const _Native := preload("res://addons/gs_audio/core/gs_audio_native.gd")

static var _ear: Object = _Native.make(&"GSSimAudioEar", &"roof_step", 401)

var _query := PhysicsRayQueryParameters3D.new()
var _clock := 0.0
var _run := 0


## Steps by [param delta]; casts when the interval is up. True when [member roofed] changed.
# native-twin: GSSimAudioEar.roof_step
func step(delta: float, at: Vector3, space: PhysicsDirectSpaceState3D) -> bool:
	return _ear != null and _ear.roof_step(self, delta, at, space)


## One ray's answer ([param hit]: something overhead). True when [member roofed] changed.
# native-twin: GSSimAudioEar.roof_feed
func feed(hit: bool) -> bool:
	return _ear != null and _ear.roof_feed(self, hit)

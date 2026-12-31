class_name GSAudioEnclosure
extends Node

## Measures the room around the listener with a few rays a frame (a fibonacci sphere of 16-32): the mean hit distance
## is the room's size, the miss fraction its openness. Both are smoothed; they pick the tail class a shot plays and
## drive one reverb bus. The game calls [method step] each frame (or [method feed] with its own rays).

const CHANNEL := "audio.enclosure"
## The reverb bus the tail layers play on; sends to [member send_bus].
const BUS := &"ShotReverb"
## Where the reverb bus sends its output.
@export var send_bus: StringName = &"SFX"
var rules: GSShotRules = GSShotRules.new()
## A ray that reaches nothing within this many metres is a miss.
@export_range(5.0, 200.0, 1.0) var max_range := 40.0
@export_range(1, 16, 1) var rays_per_step := 4
## Physics layers the rays test.
@export var mask := 1
## How fast the measured room is followed, per second.
@export_range(0.1, 20.0, 0.1) var smoothing := 2.5
## Seconds between the rays and easing of [method step]; the calls between only add up their time. 0 works on every call.
@export_range(0.0, 0.5, 0.001) var step_seconds := 1.0 / 30.0

signal class_changed(from: StringName, to: StringName)

## The tail class to play now: small, medium, large, hall or outdoor.
var tail_class: StringName = &"outdoor"
## Smoothed mean hit distance in metres, and the smoothed miss fraction (0 closed, 1 open).
var size := 20.0
var openness := 1.0
var exclude: Array[RID] = []

var _dirs := PackedVector3Array()
var _cursor := 0
var _sum := 0.0
var _hits := 0
var _misses := 0
var _target_size := 20.0
var _target_open := 1.0
var _swept := false
var _reverb: AudioEffectReverb = null
var _comb: AudioEffectDelay = null
var _bus_index := -1

## GameSpice Sim's room rays: one call casts a step's rays, eases the room and writes the effects.
var _native := GSSimRoomRays.new()
# The native step works on this object's own properties, read and written by name: a rename needs gs-sim's too.
## Time [method step] has been given since it last worked; below 0 the next call works at once.
var _banked := -1.0
## The room (size, openness) and the [method reverb_params] the effects were last written for.
var _written := Vector2(INF, INF)
var _written_params := Vector3(INF, INF, INF)


## The unit directions of an n-point fibonacci sphere.
static func fibonacci(n: int) -> PackedVector3Array:
	return GSSimRoomRays.sphere(n)


## The tail class for a room of [param room_size] metres and [param open] (0-1); no hysteresis.
static func classify(room_size: float, open: float) -> StringName:
	return GSSimSoundAnswers.room_class(room_size, open)


const SPEED_OF_SOUND := 343.0
## Mean ray distance in metres at the middle of each tail class. The numbers are GameSpice Sim's (`gs-sim-audio`); this
## and the three below only name them for a tool or a test.
const CLASS_CENTRES := {&"small": 1.8, &"medium": 4.5, &"large": 10.0, &"hall": 24.0}
## Tail loudness, overall loudness (dB) and body pitch change at full tightness.
const TIGHT_TAIL_GAIN := 0.5
const TIGHT_LOUD_DB := 1.5
const TIGHT_BODY_PITCH := 0.90


## Equal-power weight per tail class (small, medium, large, hall, outdoor; squares sum to 1) for a room of
## [param room_size] metres (mean ray distance) and [param open] (miss fraction). The room classes crossfade in log size
## between neighbours; openness crossfades them all into the outdoor tail.
static func tail_weights(room_size: float, open: float) -> Dictionary:
	return GSSimSoundAnswers.room_tails(room_size, open)


## 1 for a closet or corridor (small and shut), 0 for a big or open space.
static func tightness(room_size: float, open: float) -> float:
	return GSSimSoundAnswers.room_tightness(room_size, open)


## Creates the reverb bus when missing. Safe to call twice.
func ensure_bus() -> GSResult:
	_bus_index = AudioServer.get_bus_index(BUS)
	if _bus_index < 0:
		AudioServer.add_bus()
		_bus_index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(_bus_index, BUS)
		AudioServer.set_bus_send(_bus_index, send_bus if AudioServer.get_bus_index(send_bus) >= 0 else &"Master")
	for i in AudioServer.get_bus_effect_count(_bus_index):
		var existing := AudioServer.get_bus_effect(_bus_index, i) as AudioEffectReverb
		if existing != null:
			_reverb = existing
			break
	for i in AudioServer.get_bus_effect_count(_bus_index):
		var existing_comb := AudioServer.get_bus_effect(_bus_index, i) as AudioEffectDelay
		if existing_comb != null:
			_comb = existing_comb
			break
	if _comb == null:
		_comb = AudioEffectDelay.new()
		_comb.dry = 1.0
		_comb.tap1_active = true
		_comb.tap2_active = false
		_comb.feedback_active = true
		_comb.feedback_lowpass = 5000.0
		AudioServer.add_bus_effect(_bus_index, _comb)
	if _reverb == null:
		_reverb = AudioEffectReverb.new()
		_reverb.dry = 1.0
		AudioServer.add_bus_effect(_bus_index, _reverb)
	_written = Vector2(INF, INF)
	_apply_reverb()
	return GSResult.success(_bus_index)


## Casts [member rays_per_step] rays from [param at] and moves the smoothing on by [param delta], at most once per
## [member step_seconds].
# native-twin: GSSimRoomRays.probe
func step(delta: float, at: Vector3, space: PhysicsDirectSpaceState3D) -> void:
	_native.probe(self, delta, space, at)


## One ray's answer: the hit distance in metres, or negative for a miss. A sweep ends after [member GSShotRules.rays] rays.
func feed(distance: float) -> void:
	GSSimRoomRays.feed(self, distance)


## Eases the measured room towards the last finished sweep and re-picks the class and reverb.
func advance(delta: float) -> void:
	GSSimRoomRays.ease(self, delta)


## Reverb parameters for the current room: room_size 0-1, damping 0-1, wet 0-1 (before [member GSShotRules.reverb]).
func reverb_params() -> Dictionary:
	return {
		"room_size": clampf(size / 30.0, 0.1, 1.0),
		"damping": clampf(0.35 + 0.4 * openness, 0.0, 1.0),
		"wet": clampf((0.30 - 0.26 * openness) * rules.reverb, 0.0, 1.0),
	}


## [method tail_weights] for the current smoothed room.
func weights() -> Dictionary:
	return tail_weights(size, openness)


## [method tightness] for the current smoothed room.
func tight() -> float:
	return tightness(size, openness)


## The comb's round-trip time in ms for the current room: sound crossing it and back.
func comb_delay_ms() -> float:
	return clampf(2.0 * size / SPEED_OF_SOUND * 1000.0, 3.0, 60.0)


func describe() -> Dictionary:
	var out := reverb_params()
	out["weights"] = weights()
	out["tight"] = tight()
	out["tail_class"] = tail_class
	out["size"] = size
	out["openness"] = openness
	return out


func _apply_reverb() -> void:
	# A write to an effect takes the audio server's lock, so a room that has settled is not written again.
	# The answer of reverb_params() is compared, not its inputs: a subclass may work it out from something else.
	var p := reverb_params()
	var params := Vector3(p["room_size"], p["damping"], p["wet"])
	var room := Vector2(size, openness)
	if room.is_equal_approx(_written) and params.is_equal_approx(_written_params):
		return
	_written = room
	_written_params = params
	if _comb != null:
		# The resonance of the room: a short echo at the wall-and-back time, fading out as the room opens.
		var t := tight()
		var ms := comb_delay_ms()
		_comb.tap1_delay_ms = ms
		_comb.tap1_level_db = linear_to_db(maxf(0.55 * t, 0.001))
		_comb.feedback_delay_ms = ms * 1.31
		_comb.feedback_level_db = linear_to_db(maxf(0.5 * t, 0.001))
	if _reverb == null:
		return
	_reverb.room_size = params.x
	_reverb.damping = params.y
	_reverb.wet = params.z

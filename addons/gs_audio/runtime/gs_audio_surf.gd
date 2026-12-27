class_name GSAudioSurf
extends GSAudioSlide

## The glide of a body surfing a ramp: one quiet looping voice per surfer, louder and higher the
## faster it goes (curve and switches in [member rules]). Call [method keep_surfers] each frame. Never on a server.

## [constant GSAudioSlide.HOOKS] and the surf question, which the native gate answers too.
const SURF_HOOKS: PackedStringArray = ["advance", "out_of_reach", "_worth_asking", "_advance", "_out_of_reach", "_is_surfer"]

## The rules' half of the curve, beside [constant GSAudioSlide.CURVE_HOOKS].
const RULES_CURVE_HOOKS: PackedStringArray = ["shape"]

var rules: GSAudioSurfRules = GSAudioSurfRules.new()


func _init() -> void:
	_voice_script = GSAudioSurf
	_voice_surface = &"surf"


## Follows exactly these bodies, each surfing by [method GSAudioSurfRules.is_surfing].
func keep_surfers(bodies: Array) -> void:
	keep(bodies, _is_surfer)


func _is_surfer(b: Node3D) -> bool:
	return rules.enabled and rules.is_surfing(b)


## A body not yet gliding and slower than the quiet speed would play nothing (volume 0), so its ray is saved; it is asked
## again the tick it passes that speed, and a gliding body is asked every tick.
func _worth_asking(playing: bool, speed: float) -> bool:
	return playing or speed >= rules.quiet_speed


# hot-script: asks the script's own overrides once, then returns the kept answer
func _native_ok() -> bool:
	if _hooked < 0:
		_hooked = 1 if GSNativeHooks.overridden(self, GSAudioSurf, SURF_HOOKS, "surf sounds") else 0
	return _hooked == 0


func _native_quiet() -> float:
	return rules.quiet_speed


func _native_probe() -> Object:
	var probe := rules.native_probe()
	if probe != null:
		_native_args = rules.native_args(_native_args)
	return probe


func _native_surfer(body: Node3D, sliding: Callable) -> bool:
	return sliding.get_object() == self and sliding.get_method() == &"_is_surfer" \
		and sliding.get_bound_arguments() == [body]


func _native_surfing_on() -> bool:
	return rules.enabled


# The rules [member _native_shapes] was worked out for: a game may swap [member rules].
var _curve_rules: GSAudioSurfRules = null


## Quiet and full speed, low and high pitch, the rules' volume and the slider; empty when a subclass swaps
## [method _shape] or the rules swap [method GSAudioSurfRules.shape].
func _native_curve() -> void:
	if _curve_rules != rules:
		_curve_rules = rules
		_native_shapes = 0 if GSNativeHooks.overridden(self, GSAudioSurf, CURVE_HOOKS, "surf curve") \
			or GSNativeHooks.overridden(rules, GSAudioSurfRules, RULES_CURVE_HOOKS, "surf rules curve") else 1
	_native_shape.resize(6 * _native_shapes)
	if _native_shapes == 1:
		_native_shape[0] = rules.quiet_speed
		_native_shape[1] = rules.full_speed
		_native_shape[2] = rules.pitch_low
		_native_shape[3] = rules.pitch_high
		_native_shape[4] = rules.volume
		_native_shape[5] = volume


var _glide_ids: Array[StringName] = [GSAudioStock.SURF_GLIDE_ID]


func _sound_ids() -> Array[StringName]:
	return _glide_ids


func _sound_for(_surface: StringName) -> StringName:
	return GSAudioStock.SURF_GLIDE_ID


func _shape(speed: float, loudness: float) -> Vector2:
	var s := rules.shape(speed)
	return Vector2(s.x * volume * loudness, s.y)


## Surf has one surface; the ray is skipped.
func surface_under(_body: Node3D) -> StringName:
	return &"surf"

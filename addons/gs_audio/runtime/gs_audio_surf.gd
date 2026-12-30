class_name GSAudioSurf
extends GSAudioSlide

## The glide of a body surfing a ramp: one quiet looping voice per surfer, louder and higher the
## faster it goes (curve and switches in [member rules]). Call [method keep_surfers] each frame. Never on a server.

## The rules' half of the curve, beside [constant GSAudioSlide.CURVE_HOOKS].
const RULES_CURVE_HOOKS: PackedStringArray = ["shape"]

## Overriding this one asks the override about every body instead of the native probe.
const ASK_HOOKS: PackedStringArray = ["_is_surfer"]

var rules: GSAudioSurfRules = GSAudioSurfRules.new():
	set(value):
		rules = value
		if _native != null:
			_bind_curve()
var _stock_question: bool = false


func _init() -> void:
	_voice_script = GSAudioSurf
	_voice_surface = &"surf"
	_stock_question = not GSNativeHooks.overridden(self, GSAudioSurf, ASK_HOOKS, "surf question")


## Follows exactly these bodies, each surfing by [method GSAudioSurfRules.is_surfing].
func keep_surfers(bodies: Array) -> void:
	keep(bodies, _is_surfer)


func _is_surfer(b: Node3D) -> bool:
	return rules.enabled and rules.is_surfing(b)


func _native_surfer(body: Node3D, sliding: Callable) -> bool:
	return _stock_question and sliding.get_object() == self and sliding.get_method() == &"_is_surfer" \
		and sliding.get_bound_arguments() == [body]


## The glide is asked and shaped with [member rules]: a body not yet gliding and slower than their quiet speed would play
## nothing, so it is not asked until it passes it. A subclass that swaps [method _shape], or rules that swap
## [method GSAudioSurfRules.shape], shape it themselves.
func _bind_curve() -> void:
	var own := GSNativeHooks.overridden(self, GSAudioSurf, CURVE_HOOKS, "surf curve") \
		or GSNativeHooks.overridden(rules, GSAudioSurfRules, RULES_CURVE_HOOKS, "surf rules curve")
	_native.call(&"slide_setup", rules, rules.native_probe(), 0 if own else 2)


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

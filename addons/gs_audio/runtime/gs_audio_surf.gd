class_name GSAudioSurf
extends GSAudioSlide

## The glide of a body surfing a ramp: one quiet looping voice per surfer, louder and higher the
## faster it goes (curve and switches in [member rules]). Call [method keep_surfers] each frame. Never on a server.
## GameSpice Sim asks and shapes every surfer from [member rules]; rules or a subclass that swap an answer are asked.

var rules: GSAudioSurfRules = GSAudioSurfRules.new():
	set(value):
		rules = value
		rebind_curve()


func _init() -> void:
	_voice_surface = &"surf"


## Follows exactly these bodies, each surfing by [method GSAudioSurfRules.is_surfing].
func keep_surfers(bodies: Array) -> void:
	body_keep_surfers(bodies)


# hot-script: hook the override point; the native tick answers it itself until a subclass overrides it. Per-tick work here: WRITE IT IN RUST.
func _is_surfer(b: Node3D) -> bool:
	return rules.enabled and rules.is_surfing(b)

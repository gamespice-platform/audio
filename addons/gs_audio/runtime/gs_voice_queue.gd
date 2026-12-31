class_name GSVoiceQueue
extends GSSimVoiceQueueNode

## One voice at a time for announcer and medal lines: `voice.setup(audio)`, then `voice.say(&"medal_headshot", 40)`. A line
## outranking the speaking one by [member interrupt_margin] cuts it off; others wait, by priority then order, never queued twice,
## lowest dropped past the cap and stale past [member max_wait]. The end of a line comes from [method GSAudioManager.is_playing].

const PLAYING := &"playing"
const INTERRUPTED := &"interrupted"
const QUEUED := &"queued"
const DUPLICATE := &"duplicate"
const DROPPED := &"dropped"

## How much more urgent a line must be to cut off the one speaking.
@export var interrupt_margin: int = 20
@export_range(1, 32, 1) var max_queued: int = 4
## Seconds a line may wait before it is stale and dropped.
@export var max_wait: float = 3.0
## Silence between two lines.
@export var gap: float = 0.12

var _manager: GSAudioManager = null
var _handle: int = 0
var _current_priority: int = 0
var _gap_left: float = 0.0
var _now: float = 0.0
## Each entry: {id, priority, volume, at}.
var _queue: Array = []


func setup(manager: GSAudioManager) -> void:
	_manager = manager


## Says [param id], or queues it. Returns what happened to it (PLAYING, INTERRUPTED, QUEUED,
## DUPLICATE or DROPPED).
func say(id: StringName, priority: int = 50, volume_scale: float = 1.0) -> StringName:
	return queue_voice(id, priority, volume_scale)


## The waiting lines in the order they will speak.
func queued_ids() -> Array:
	var rest := _queue.duplicate()
	var out: Array = []
	while not rest.is_empty():
		var best := 0
		for i in range(1, rest.size()):
			if int(rest[i]["priority"]) > int(rest[best]["priority"]):
				best = i
		out.append(rest[best]["id"])
		rest.remove_at(best)
	return out


func clear() -> void:
	_queue.clear()

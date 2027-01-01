extends GSSimSynthEntry

## One synth bank entry that is not baked yet. With [member GSAudioSynth.lazy] on (the web export by default)
## [method GSAudioSynth.bank] returns these instead of [AudioStreamWAV]s and bakes them here, a slice of samples per
## frame within [member GSAudioSynth.warm_usec], so building a game's stand-ins no longer freezes its first frame
## (1.3-1.7 s of one frame in ZZ, hide-n-seek and prop-hunt on the web). [GSAudioSinkGodot] finishes an entry on
## its first play when the frames have not reached it yet and keeps the stream in place of it.
## The bytes are the eager bake's to the bit: the oscillator phase carries across slices.
## Its own script, like gs_audio_pcm.gd: a static queue written by its own functions in a script that extends
## another kept a whole run alive at exit.
## The bake itself ([method resolve], [method is_baked] and the frame's slice) is GameSpice Sim's.

## Entries not finished yet, in bank order.
static var _queue: Array = []
static var _connected := false


func _init(kind: int, salt: int, stock: bool, recipe: Array) -> void:
	describe(GSAudioSynth._stock_path(kind, salt, stock), PackedFloat64Array(recipe), salt, GSAudioSynth.RATE)


## Queues [param entry] for the per-frame bake.
# hot-script: rules runs once per sound. Per-tick work here: WRITE IT IN RUST.
static func enqueue(entry: RefCounted) -> void:
	_queue.append(entry)
	if _connected:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.process_frame.connect(_tick)
		_connected = true


## Entries still to bake.
static func pending() -> int:
	return _queue.size()


## Bakes queued entries for at most [param usec] of this frame (-1: all of them).
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
static func step(usec: int) -> void:
	if GSSimSynth.bake_queue(_queue, usec):
		clear()


## Drops the queue (entries already handed out still bake on their first play).
# hot-script: rules runs once at load or setup: teardown. Per-tick work here: WRITE IT IN RUST.
static func clear() -> void:
	_queue.clear()
	if not _connected:
		return
	_connected = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_tick):
		tree.process_frame.disconnect(_tick)


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
static func _tick() -> void:
	step(GSAudioSynth.warm_usec)

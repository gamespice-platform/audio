extends RefCounted

## One synth bank entry that is not baked yet. With [member GSAudioSynth.lazy] on (the web export by default)
## [method GSAudioSynth.bank] returns these instead of [AudioStreamWAV]s and bakes them here, a slice of samples per
## frame within [member GSAudioSynth.warm_usec], so building a game's stand-ins no longer freezes its first frame
## (1.3-1.7 s of one frame in ZZ, hide-n-seek and prop-hunt on the web). [GSAudioSinkGodot] finishes an entry on
## its first play when the frames have not reached it yet and keeps the stream in place of it.
## The bytes are the eager bake's to the bit: the oscillator phase carries across slices.
## Its own script, like gs_audio_pcm.gd: a static queue written by its own functions in a script that extends
## another kept a whole run alive at exit.

## Samples baked between two clock reads.
const CHUNK := 512

var _kind: int
var _salt: int
var _stock: bool
var _recipe: Array
var _data := PackedByteArray()
var _frames := 0
var _done := 0
var _phase := 0.0
var _stream: AudioStream = null

## Entries not finished yet, in bank order; [member _head] is the next one.
static var _queue: Array = []
static var _head := 0
static var _connected := false


func _init(kind: int, salt: int, stock: bool, recipe: Array) -> void:
	_kind = kind
	_salt = salt
	_stock = stock
	_recipe = recipe


## The baked stream, finishing the bake now if the frames have not.
func resolve() -> AudioStream:
	while _stream == null:
		_advance(-1)
	return _stream


## True once baked.
func is_baked() -> bool:
	return _stream != null


## Bakes until done or until [param deadline_usec] (a [method Time.get_ticks_usec] value; -1 for no limit) has passed.
func _advance(deadline_usec: int) -> void:
	if _stream != null:
		return
	if _frames == 0:
		var stocked := GSAudioSynth._stock_file(_kind, _salt, _stock)
		if stocked != null:
			_stream = stocked
			return
		_frames = GSAudioSynth._frames_for(float(_recipe[2]))
		_data.resize(_frames * 2)
	while _done < _frames:
		var end := mini(_frames, _done + CHUNK)
		_phase = GSAudioSynth._fill(_data, _done, end, _phase, _frames, _recipe, _salt)
		_done = end
		if deadline_usec >= 0 and Time.get_ticks_usec() >= deadline_usec:
			break
	if _done >= _frames:
		_stream = GSAudioSynth._wav_of(_data)
		_data = PackedByteArray()


## Queues [param entry] for the per-frame bake.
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
	return _queue.size() - _head


## Bakes queued entries for at most [param usec] of this frame (-1: all of them).
static func step(usec: int) -> void:
	var deadline := -1 if usec < 0 else Time.get_ticks_usec() + usec
	while _head < _queue.size():
		var entry: RefCounted = _queue[_head]
		entry.call(&"_advance", deadline)
		if not bool(entry.call(&"is_baked")):
			return
		_queue[_head] = null
		_head += 1
		if deadline >= 0 and Time.get_ticks_usec() >= deadline:
			break
	if _head >= _queue.size():
		clear()


## Drops the queue (entries already handed out still bake on their first play).
static func clear() -> void:
	_queue.clear()
	_head = 0
	if not _connected:
		return
	_connected = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_tick):
		tree.process_frame.disconnect(_tick)


static func _tick() -> void:
	step(GSAudioSynth.warm_usec)

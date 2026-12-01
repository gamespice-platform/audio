class_name GSGameAudio
extends Node

## The audio node every Zee game's client builds and then repeats word for word: a
## [GSAudioManager] over the game's catalogue, footsteps for every body, the map's bed with
## indoor zones under its roofs, the shared mood director, the synthesised stand-ins baked
## only on a real sink, and the attached voices (a taunt follows the hider who made it).
##
## A game extends this, names its own ids in its catalogue and keeps its own `on_*` cues; the
## scaffolding and the def builders live here once. Never on a server, never deciding anything.
##
## [codeblock]
## func setup() -> GSResult:
##     var res := setup_manager(sound_catalogue(), 24, 15.0, "hideseek audio")
##     if not res.ok:
##         return res
##     setup_footsteps(&"concrete")
##     setup_beds(&"amb_outdoor")
##     setup_moods(HsAmbience.DEFAULT_MOOD, HsAmbience.make_rules(), &"amb_outdoor")
##     ambient.prefix_moods = HsAmbience.PREFIX_MOODS
##     var sink := godot_sink()
##     if sink != null:
##         sink.bank = GSAudioSynth.bank(manager.catalogue, sound_recipes())
##     return GSResult.success(null)
## [/codeblock]
##
## Attached voices are pooled: a finished one is taken off its body and kept for the next,
## so a taunt costs no node allocation after the first few. Streams are loaded once per path.

const GAME_AUDIO_CHANNEL := "gs.audio.game"

## The materials of a map document's boxes that count as a roof for [method build_roof_zones].
const ROOF_MATERIALS: PackedStringArray = ["ceiling", "roof"]

## How far below a roof box's top an indoor zone reaches, in metres.
const ROOF_DEPTH := 6.0

var manager: GSAudioManager = null
## Everybody's footsteps by what they stand on (gs-audio's stock).
var steps: GSAudioFootsteps = null
## One bed for the map and the zones that swap it.
var ambience: GSAudioAmbience = null
## Quiet moods under the map (gs-audio's stock set); the bed plays only when none loaded.
var ambient: GSAmbienceDirector = null

## path -> AudioStream (or null for a path that is missing), loaded once.
var _streams: Dictionary[String, AudioStream] = {}
## Attached voices that finished, off any body, ready for the next.
var _idle_voices: Array[AudioStreamPlayer3D] = []
## Every attached voice this node made, idle or not, so _exit_tree frees the idle ones.
var _all_voices: Array[AudioStreamPlayer3D] = []


## A sound heard the same everywhere, at `<dir>/<id>.ogg`.
static func make_flat_def(id: StringName, dir: String, bus: StringName, concurrent: int, priority: int) -> GSAudioDef:
	var def := GSAudioDef.new()
	def.id = id
	def.path = "%s/%s.ogg" % [dir, String(id)]
	def.bus = bus
	def.max_concurrent = concurrent
	def.priority = priority
	return def


## A sound heard where it happened, at `<dir>/<id>.ogg`, on the SFX bus.
static func make_placed_def(
	id: StringName, dir: String, max_distance: float, unit_size: float, concurrent: int, priority: int,
	pitch_min: float, pitch_max: float
) -> GSAudioDef:
	var def := GSAudioDef.new()
	def.id = id
	def.path = "%s/%s.ogg" % [dir, String(id)]
	def.kind = GSAudioDef.Kind.POSITIONAL_3D
	def.bus = &"SFX"
	def.max_distance = max_distance
	def.unit_size = unit_size
	def.max_concurrent = concurrent
	def.priority = priority
	def.pitch_min = pitch_min
	def.pitch_max = pitch_max
	return def


## Adds a stock row set as placed defs: gs-props' `GSPropBodySounds.rows()`, gs-player-char's
## `GSPlayerDeathSounds.rows()` or any rows of `{id, path, variants, gain_db, cooldown_ms,
## pitch_min, pitch_max}` (plus `distance` when [param max_distance] is 0 or less: each row
## then carries as far as it says). Returns how many were added.
static func add_rows(
	c: GSAudioCatalogue, rows: Array[Dictionary], max_distance: float, unit_size: float, concurrent: int, priority: int
) -> int:
	var added := 0
	for row: Dictionary in rows:
		var reach := max_distance if max_distance > 0.0 else float(row["distance"])
		var def := make_placed_def(StringName(row["id"]), "", reach, unit_size, concurrent, priority,
			float(row["pitch_min"]), float(row["pitch_max"]))
		def.path = row["path"]
		def.variants = row["variants"]
		def.gain_db = float(row["gain_db"])
		def.cooldown_ms = int(row["cooldown_ms"])
		c.add(def)
		added += 1
	return added


## Builds the manager over [param catalogue] as a child named "Audio", unpublished (a client
## and a server in one process would fight over the registry name). [param sink] is for a suite;
## null lets the manager ask whether there is a device. [param label] wraps a failure.
func setup_manager(
	catalogue: GSAudioCatalogue, voices: int, loudness_trim_db: float, label: String, sink: GSAudioSink = null
) -> GSResult:
	manager = GSAudioManager.new()
	manager.name = "Audio"
	manager.catalogue = catalogue
	manager.mixer = GSAudioMixer.new()
	manager.register_as_service = false
	manager.voices = voices
	manager.loudness_trim_db = loudness_trim_db
	if sink != null:
		manager.sink = sink
		manager.apply_mixer_to_buses = false
	add_child(manager)
	var res := manager.setup()
	if not res.ok:
		return res.wrap(label)
	return GSResult.success(null)


## Footsteps for every body; [param default_surface] empty keeps gs-audio's default.
func setup_footsteps(default_surface: StringName = &"") -> GSAudioFootsteps:
	steps = GSAudioFootsteps.new()
	steps.name = "Footsteps"
	steps.manager = manager
	if default_surface != &"":
		steps.default_surface = default_surface
	add_child(steps)
	return steps


## The bed layer, falling back to [param fallback_bed].
func setup_beds(fallback_bed: StringName) -> GSAudioAmbience:
	ambience = GSAudioAmbience.new()
	ambience.name = "Ambience"
	ambience.manager = manager
	ambience.fallback_bed = fallback_bed
	add_child(ambience)
	return ambience


## The mood director over the beds, following the settings. When no mood set loaded and
## [param bed_without_moods] is given, that bed plays instead. A game's map-prefix moods go on
## [member ambient] afterwards (`ambient.prefix_moods = ...`): they are read per map, not here.
func setup_moods(
	default_mood: StringName, rules: GSAmbienceRules, bed_without_moods: StringName = &""
) -> GSAmbienceDirector:
	ambient = GSAmbienceDirector.new()
	ambient.name = "Ambient"
	ambient.manager = manager
	ambient.default_mood = default_mood
	ambient.rules = rules
	ambient.beds = ambience
	add_child(ambient)
	var _moods := ambient.setup()
	ambient.follow_settings(null)
	if bed_without_moods != &"" and ambience != null and not ambient.has_moods():
		ambience.set_map_bed(bed_without_moods)
	return ambient


## The real device's sink, or null (headless, a suite's null sink): where a game bakes its
## synthesised stand-ins, `sink.bank = GSAudioSynth.bank(manager.catalogue, recipes)`, only when
## there is one, since a headless process has nothing to bake for.
func godot_sink() -> GSAudioSinkGodot:
	return null if manager == null else manager.sink as GSAudioSinkGodot


## Whether a mood set is driving the beds (then the map's own bed and zones stay out).
func has_moods() -> bool:
	return ambient != null and ambient.has_moods()


## A map arrived: its bed and its ground. Empty keeps what is playing.
func on_map(bed: StringName, surface: StringName = &"") -> void:
	if ambience != null and bed != &"" and not has_moods():
		ambience.set_map_bed(bed)
	if steps != null and surface != &"":
		steps.default_surface = surface


## A map document arrived: the moods hear it first, then its bed and ground (`"ambience"` and
## `"surface"` in the document win over [param bed] and [param surface]), then an indoor zone
## under every roof box (see [method build_roof_zones]) when no mood set is playing.
func on_map_document(  # perf-lint: allow untyped_array (a map's parsed JSON)
	id: StringName, doc: Dictionary, bed: StringName, surface: StringName,
	roof_materials: PackedStringArray = ROOF_MATERIALS
) -> void:
	if has_moods():
		ambient.on_map(id, doc)
	on_map(StringName(str(doc.get("ambience", bed))), StringName(str(doc.get("surface", surface))))
	if ambience == null or has_moods():
		return
	var _zones := build_roof_zones(doc, roof_materials, StringName(str(doc.get("ambience_indoor", "amb_indoor"))))


## Replaces the bed's zones with [param indoor] under every box of [param doc] whose `mat` is
## one of [param roof_materials]: the room tone plays where there is something over your
## head, which is what indoors means, and no map has to list its rooms twice. Returns the count.
func build_roof_zones(doc: Dictionary, roof_materials: PackedStringArray, indoor: StringName) -> int:  # perf-lint: allow untyped_array (a map's parsed JSON)
	if ambience == null:
		return 0
	ambience.clear_zones()
	var added := 0
	for box: Variant in doc.get("boxes", []):
		if not (box is Dictionary) or not roof_materials.has(str((box as Dictionary).get("mat", ""))):
			continue
		var at: Array = (box as Dictionary).get("at", [0, 0, 0])  # perf-lint: allow untyped_array (JSON)
		var size: Array = (box as Dictionary).get("size", [0, 0, 0])  # perf-lint: allow untyped_array (JSON)
		var top := float(at[1]) + float(size[1]) * 0.5
		var low := top - ROOF_DEPTH
		ambience.add_zone(AABB(Vector3(float(at[0]) - float(size[0]) * 0.5, low, float(at[2]) - float(size[2]) * 0.5),
			Vector3(float(size[0]), top - low, float(size[2]))), indoor)
		added += 1
	return added


## Where the ears are, once a frame.
func listen_from(at: Vector3) -> void:
	if manager != null:
		manager.listener_position = at


## A toy's sound (gs-props' toys) where it happened, louder the harder.
func on_toy(id: StringName, at: Vector3, strength: float) -> bool:
	return play_at_point(id, at, clampf(strength, 0.25, 1.0))


## A dead body's sound (gs-player-char's ragdolls), where it landed.
func on_body(id: StringName, at: Vector3, volume: float) -> bool:
	return play_at_point(id, at, clampf(volume, 0.3, 1.0))


## [param id] at [param at]; false when nothing started (no manager, culled, capped, missing).
func play_at_point(id: StringName, at: Vector3, volume: float = 1.0) -> bool:
	return manager != null and manager.play_at(id, at, volume) != 0


## [param id] heard flat; false when nothing started.
func play_flat(id: StringName) -> bool:
	return manager != null and manager.play(id) != 0


## The stream at [param path], loaded once; null (and one warning) when it is missing.
func cached_stream(path: String) -> AudioStream:
	if _streams.has(path):
		return _streams[path]
	return _load_stream(path)


func _load_stream(path: String) -> AudioStream:
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		stream = load(path) as AudioStream
	if stream == null:
		GSLog.warn(GAME_AUDIO_CHANNEL, "a sound is missing", {"path": path})
	_streams[path] = stream
	return stream


## Plays [param stream] from a voice attached to [param from], which it follows, carrying
## [param max_distance] metres. The voice comes from a pool and returns to it when it finishes.
## Returns the voice, or null when there was nothing to play.
func play_attached(
	from: Node3D, stream: AudioStream, max_distance: float, unit_size: float,
	offset: Vector3 = Vector3.ZERO, bus: StringName = &"SFX", voice_name: StringName = &"Voice"
) -> AudioStreamPlayer3D:
	if from == null or stream == null:
		return null
	var voice := _take_voice()
	voice.name = voice_name
	voice.stream = stream
	voice.bus = bus
	voice.max_distance = max_distance
	voice.unit_size = unit_size
	voice.position = offset
	from.add_child(voice, true)
	if voice.is_inside_tree():
		voice.play()
	return voice


## Attached voices idle in the pool, and made in all (for a suite).
func attached_counts() -> Vector2i:
	return Vector2i(_idle_voices.size(), _all_voices.size())


func _take_voice() -> AudioStreamPlayer3D:
	while not _idle_voices.is_empty():
		var idle: AudioStreamPlayer3D = _idle_voices.pop_back()
		if is_instance_valid(idle) and idle.get_parent() == null:
			return idle
	return _create_voice()


func _create_voice() -> AudioStreamPlayer3D:
	# A body freed with its voice on it freed the voice too: forget those before making one more.
	for i in range(_all_voices.size() - 1, -1, -1):
		if not is_instance_valid(_all_voices[i]):
			_all_voices.remove_at(i)
	var voice := AudioStreamPlayer3D.new()
	voice.finished.connect(_on_voice_finished.bind(voice))
	_all_voices.append(voice)
	return voice


func _on_voice_finished(voice: AudioStreamPlayer3D) -> void:
	# Deferred: the voice is inside its own notification.
	_park_voice.call_deferred(voice)


## Takes a finished voice off its body and keeps it for the next (the `finished` handler, deferred).
func _park_voice(voice: AudioStreamPlayer3D) -> void:
	if not is_instance_valid(voice) or voice.playing:
		return
	var parent := voice.get_parent()
	if parent != null:
		parent.remove_child(voice)
	voice.stream = null
	if not _idle_voices.has(voice):
		_idle_voices.append(voice)


func _exit_tree() -> void:
	for voice: AudioStreamPlayer3D in _all_voices:
		if is_instance_valid(voice) and voice.get_parent() == null:
			voice.free()
	_idle_voices.clear()
	_all_voices.clear()
	_streams.clear()


## What this node holds, for a game's describe().
func describe_base() -> Dictionary[String, Variant]:
	return {
		"device": manager != null and manager.sink is GSAudioSinkGodot,
		"streams_loaded": _streams.size(),
		"attached_voices": _all_voices.size(),
	}

extends "selftest/selftest_base.gd"

## GameSpice Sim's sound desk (GSSimAudioDesk) against the script, through the engine sink: one seeded run of plays given to a script manager and
## a native one; every answer, `played` signal and player must match. No library: skipped (GS_SIM_REQUIRE_NATIVE=1 fails).
## Run: godot --headless --path . res://examples/desk_native_parity.tscn

const PCM := preload("res://addons/gs_audio/sink/gs_audio_pcm.gd")
const ROUNDS := 60
const PLAYS := 12
const VOICES := 24
const SEED := 20261227
const STOCK := "res://addons/gs_audio/stock/weapons/"
const BANKED := "res://sounds/banked.ogg"
const MISSING := "res://sounds/not_shipped.ogg"
const IDS: Array[StringName] = [&"plain", &"varied", &"near_only", &"crowd", &"once", &"loop", &"banked", &"missing", &"flat", &"plane", &"unknown"]


## The variation, the same for both.
class Rolls extends RefCounted:
	func unit_at(i: int) -> float:
		return fmod(float(i) * 0.6180339887498949, 1.0)


var _heard: Array[Array] = [[], []]
var _whys := {}


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_line("gs-audio native sound desk parity")
	if not ClassDB.class_exists(&"GSSimAudioDesk"):
		var required := OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1"
		_line("gs-sim's library is not loaded: skipped")
		_check(not required and OS.has_environment("CI"), "gs-sim's library is loaded")
		_finish()
		return
	_section("%d rounds of %d plays, script against native" % [ROUNDS, PLAYS])
	var script := _rig(0)
	var native := _rig(1)
	_check(script.desk == null and native.desk != null and native.play_at_desk != null, "one manager runs the script, one the desk")
	# Decoded first: the PCM copy is 6 dB down with a trim that gives it back, and one ready between the two plays would differ.
	script.warm(IDS)
	native.warm(IDS)
	var tries := 0
	while PCM.warm_pending() > 0 and tries < 600:
		tries += 1
		await get_tree().process_frame
	PCM.collect(true)
	_check(PCM.warm_pending() == 0, "every sound is decoded before the first play")
	await _run(script, native)
	_finish()


func _run(script: GSAudioManager, native: GSAudioManager) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var answers := ""
	var players := ""
	var compared := 0
	for r in ROUNDS:
		for m: GSAudioManager in [script, native]:
			m.listener_position = Vector3(float(r % 7), 1.0, 0.0)
		var handles: Array[Vector2i] = []
		for p in PLAYS:
			var id := IDS[rng.randi() % IDS.size()]
			var at := Vector3(rng.randf_range(-40, 40), rng.randf_range(0, 5), rng.randf_range(-40, 40))
			var loud := rng.randf_range(0.0, 1.5)
			var pitch := rng.randf_range(0.8, 1.2)
			var flat := rng.randf() < 0.2
			var got: Array[int] = []
			for m: GSAudioManager in [script, native]:
				got.append(m.play(id, loud, pitch) if flat else m.play_at(id, at, loud, pitch))
			handles.append(Vector2i(got[0], got[1]))
			if got[0] != got[1] and answers.is_empty():
				answers = "round %d play %d %s: %d and %d" % [r, p, id, got[0], got[1]]
			if got[0] != 0 and got[1] != 0:
				compared += 1
				var a := _player(script, got[0])
				var b := _player(native, got[1])
				if a != b and players.is_empty():
					players = "round %d %s:\n      %s\n      %s" % [r, id, a, b]
		# Some end early, so handles, counts and pooled players are reused in both.
		for pair in handles:
			if rng.randf() < 0.6:
				script.stop(pair.x)
				native.stop(pair.y)
		# The loops outrank the rest and would fill the pool for good.
		if r % 4 == 3:
			script.stop_all()
			native.stop_all()
		await get_tree().process_frame
	_check(answers.is_empty(), "every play answers the same handle %s" % answers)
	_check(players.is_empty(), "every player is set the same %s" % players)
	_check(compared > ROUNDS * 3, "and enough were heard to mean it (%d)" % compared)
	_check(_heard[0] == _heard[1], "the played signals are the same, in order (%d)" % _heard[0].size())
	for why: StringName in [&"ok", &"unknown", &"distance", &"cooldown", &"concurrent", &"voices"]:
		_check(int(_whys.get(why, 0)) > 0, "\"%s\" occurs (%d)" % [why, int(_whys.get(why, 0))])


func _player(m: GSAudioManager, handle: int) -> Array:
	var sink := m.sink as GSAudioSinkGodot
	if not sink._busy.has(handle):
		return ["no player"]
	var entry: Dictionary = sink._busy[handle]
	var node: Node = entry["player"]
	var out := [node.get_class(), String(node.get(&"bus")), snappedf(float(node.get(&"volume_db")), 1e-4),
		snappedf(float(node.get(&"pitch_scale")), 1e-5), bool(node.call(&"is_playing"))]
	var stream: AudioStream = node.get(&"stream")
	out.append(snappedf(stream.get_length(), 0.1) if stream != null else -1.0)
	out.append(bool(stream.get(&"loop")) if stream is AudioStreamOggVorbis else false)
	if node is AudioStreamPlayer3D:
		var p3 := node as AudioStreamPlayer3D
		out.append_array([p3.global_position, p3.unit_size, p3.max_distance, snappedf(p3.max_db, 1e-4)])
	elif node is AudioStreamPlayer2D:
		out.append_array([(node as AudioStreamPlayer2D).global_position, (node as AudioStreamPlayer2D).max_distance])
	return out


func _rig(side: int) -> GSAudioManager:
	var m := GSAudioManager.new()
	m.register_as_service = false
	m.apply_mixer_to_buses = false
	m.limit_master = false
	m.voices = VOICES
	m.roll_source = Rolls.new()
	m.catalogue = _catalogue()
	m.use_native = side == 1
	var sink := GSAudioSinkGodot.new(m, VOICES)
	sink.bank = {BANKED: GSAudioSynth.bake(180.0, 60.0, 0.2)}
	m.sink = sink
	m.played.connect(func(id: StringName, handle: int, why: StringName) -> void:
		_heard[side].append([id, handle, why])
		_whys[why] = int(_whys.get(why, 0)) + 1)
	add_child(m)
	m.setup()
	return m


func _catalogue() -> GSAudioCatalogue:
	var c := GSAudioCatalogue.new()
	c.add(_def(&"plain", [STOCK + "bash_0.ogg"]))
	var varied := _def(&"varied", [STOCK + "arrow_pass_0.ogg", STOCK + "arrow_pass_1.ogg"])
	varied.pitch_min = 0.9
	varied.pitch_max = 1.1
	varied.gain_db = 4.0
	varied.ceiling_lift_db = 6.0
	c.add(varied)
	var near_only := _def(&"near_only", [STOCK + "bash_0.ogg"])
	near_only.max_distance = 15.0
	c.add(near_only)
	var crowd := _def(&"crowd", [STOCK + "bash_0.ogg"])
	crowd.max_concurrent = 1
	c.add(crowd)
	var once := _def(&"once", [STOCK + "bash_0.ogg"])
	once.cooldown_ms = 60000
	c.add(once)
	var loop := _def(&"loop", [STOCK + "bash_0.ogg"])
	loop.looping = true
	loop.priority = 80
	c.add(loop)
	c.add(_def(&"banked", [BANKED]))
	c.add(_def(&"missing", [MISSING]))
	var flat := _def(&"flat", [STOCK + "bash_0.ogg"])
	flat.kind = GSAudioDef.Kind.FLAT
	flat.priority = 10
	c.add(flat)
	var plane := _def(&"plane", [STOCK + "bash_0.ogg"])
	plane.kind = GSAudioDef.Kind.POSITIONAL_2D
	c.add(plane)
	return c


func _def(id: StringName, paths: Array[String]) -> GSAudioDef:
	var d := GSAudioDef.new()
	d.id = id
	d.path = paths[0]
	d.variants = PackedStringArray(paths) if paths.size() > 1 else PackedStringArray()
	d.kind = GSAudioDef.Kind.POSITIONAL_3D
	d.max_concurrent = 0
	return d


func _finish() -> void:
	for m: Node in get_children():
		if m is GSAudioManager:
			(m as GSAudioManager).stop_all()
		m.queue_free()
	await get_tree().process_frame
	GSAudioSinkGodot.clear_streams()
	_line("")
	_line("%d passed, %d failed" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)

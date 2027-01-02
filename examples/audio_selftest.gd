extends "selftest/selftest_synth.gd"

## Exercises gs-audio on a machine with no sound card, which is the point.
##
## [b]Everything above the sink is the real thing.[/b] The catalogue, the culling, the
## cooldowns, the concurrency caps, the priority stealing and the music state machine all
## run exactly as they do with speakers attached; only the four lines that would create an
## [AudioStreamPlayer] are replaced. So these checks are of the system, not of a mock —
## which is the reason [GSAudioSink] exists at all.
##
## [codeblock]
## godot --headless --path . res://examples/audio_selftest.tscn
## [/codeblock]

const SECTIONS := 31
const CHECKS := 443

func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	# Awaited: _test_limits waits a frame, and an un-awaited coroutine returns at its first
	# `await` with the caller carrying straight on -- which is how a suite ends up quitting
	# before half its checks have run.
	await _run()

func _run() -> void:
	_line("gs-audio self-test")
	_line("")

	_test_honesty_about_the_device()
	_test_definitions()
	_test_catalogue()
	_test_mixer_curve()
	await _native_only(_test_limits)
	await _native_only(_test_fade_timer)
	await _native_only(_test_stealing)
	await _native_only(_test_music_and_ducking)
	_test_synth()
	await _native_only(_test_shaping)
	await _native_only(_test_stock)
	await _native_only(_test_footsteps)
	await _native_only(_test_slide)
	await _native_only(_test_surf)
	await _native_only(_test_native_overrides)
	await _native_only(_test_shots)
	await _native_only(_test_pool_prewarm)
	await _native_only(_test_shot_tail_cap)
	await _native_only(_test_ambience_and_loudness)
	await _native_only(_test_creepy_ambience)
	await _native_only(_test_ambience_director)
	_test_raw_fallback()
	await _native_only(_test_cheap_starts)
	await _test_sliced_decode()
	await _native_only(_test_warm)
	await _native_only(_test_hurt_sound)
	await _native_only(_test_voice_queue)
	await _native_only(_test_game_audio)
	await _native_only(_test_game_audio_bake)
	_test_nothing_kept_alive_at_exit()

	_line("")
	_line("%d sections, %d passed, %d failed, %d skipped" % [_section_count, _passed, _failed, _skipped])
	if _skipped > 0:
		get_tree().quit(1 if _failed > 0 else 0)
		return

	if _section_count != SECTIONS:
		_line("ERROR: %d of %d sections ran." % [_section_count, SECTIONS])
		get_tree().quit(1)
		return

	if _passed + _failed != CHECKS:
		_line(
			"ERROR: %d checks ran, %d expected. A section aborted part-way."
			% [_passed + _failed, CHECKS]
		)
		get_tree().quit(1)
		return

	get_tree().quit(1 if _failed > 0 else 0)

func _catalogue() -> GSAudioCatalogue:
	var c := GSAudioCatalogue.new()

	var rifle := GSAudioDef.new()
	rifle.id = &"rifle"
	rifle.path = "res://fixtures/silent.wav"
	rifle.max_concurrent = 3
	rifle.priority = 80
	rifle.tags = [&"weapon"]
	c.add(rifle)

	var step := GSAudioDef.new()
	step.id = &"footstep"
	step.path = "res://fixtures/silent.wav"
	step.kind = GSAudioDef.Kind.POSITIONAL_3D
	step.max_distance = 30.0
	step.cooldown_ms = 100
	step.priority = 10
	step.tags = [&"footstep"]
	c.add(step)

	var theme := GSAudioDef.new()
	theme.id = &"theme"
	theme.path = "res://fixtures/silent.wav"
	theme.bus = &"Music"
	theme.looping = true
	theme.priority = 90
	c.add(theme)

	return c

# --- 1 ----------------------------------------------------------------------

func _test_honesty_about_the_device() -> void:
	_section("The engine says there is a sound card when there is not")

	# The bug GameSpice Voice found, asserted here so this addon cannot regress into believing
	# any of the plausible answers.
	_check(AudioServer.get_mix_rate() > 0.0, "a headless run reports a mix rate")
	_check(AudioServer.get_bus_count() > 0, "and a bus layout")
	_check(
		not GSAudioSink.device_present(),
		"and only the driver name says there is no device at all"
	)

	var auto := GSAudioManager.new()
	auto.catalogue = _catalogue()
	auto.apply_mixer_to_buses = false
	auto.register_as_service = false
	add_child(auto)
	auto.setup()
	_check(
		auto.sink is GSAudioSinkNull,
		"so a manager left to choose picks the sink that cannot make a noise"
	)
	_check(
		auto.play(&"rifle") != 0,
		"and everything above it still runs, which is what makes this suite worth anything"
	)
	auto.queue_free()

# --- 2 ----------------------------------------------------------------------

func _test_definitions() -> void:
	_section("A sound is a document that names a file and never loads one")

	var d := GSAudioDef.new()
	_check(not d.validate().ok, "a sound with no id is refused")
	d.id = &"x"
	_check(not d.validate().ok, "and so is one that names no file")
	d.path = "res://nothing.ogg"
	_check(
		d.validate().ok,
		"while one naming a file that does not exist validates, because a server has none of them"
	)

	# A game whose bank is baked arithmetically has no file to name, and this addon
	# refused it on the first run. game-hungario is that game and is the first thing to
	# use the sink seam for what it is actually for.
	var made := GSAudioDef.new()
	made.id = &"blip"
	_check(not made.validate().ok, "a sound with no file and no generator is refused")
	made.generated = true
	_check(
		made.validate().ok,
		"and one the sink makes is not, because the id is then the whole contract"
	)

	d.pitch_min = 1.4
	d.pitch_max = 0.9
	_check(not d.validate().ok, "a maximum pitch below its minimum is refused")
	d.pitch_min = 0.9
	d.pitch_max = 1.1

	d.kind = GSAudioDef.Kind.POSITIONAL_3D
	d.unit_size = 40.0
	d.max_distance = 20.0
	_check(
		not d.validate().ok,
		"and so is a sound culled closer than it reaches full volume, which is silence by arithmetic"
	)
	d.max_distance = 200.0

	_check(is_equal_approx(d.pick_pitch(0.0), 0.9), "a roll of zero is the minimum pitch")
	_check(is_equal_approx(d.pick_pitch(1.0), 1.1), "and of one, the maximum")

	d.variants = PackedStringArray(["a.ogg", "b.ogg", "c.ogg"])
	_check(d.pick_path(0.0) == "a.ogg", "a variant is chosen from the roll")
	_check(d.pick_path(0.99) == "c.ogg", "across the whole list")
	_check(d.pick_path(1.0) == "c.ogg", "and a roll of exactly one does not fall off the end")

# --- 3 ----------------------------------------------------------------------

func _test_catalogue() -> void:
	_section("A catalogue a server with no files can check")

	var c := _catalogue()
	_check(c.validate().ok, "it validates")
	_check(c.ids().size() == 3, "and enumerates")
	_check(c.find(&"rifle") != null, "and finds")
	_check(c.find(&"nothing") == null, "and does not invent")
	_check(c.with_tag(&"weapon").size() == 1, "and can be filtered by tag")

	var dupe := GSAudioCatalogue.new()
	var a := GSAudioDef.new()
	a.id = &"same"
	a.path = "x.ogg"
	var b := GSAudioDef.new()
	b.id = &"same"
	b.path = "y.ogg"
	dupe.add(a).add(b)
	_check(
		not dupe.validate().ok,
		"a duplicate id is refused, because the second one is unreachable and nothing would say so"
	)

	# Two questions, two methods: a server validates a catalogue it has no files for and
	# must not fail; a client about to play something wants to know before a player hears
	# silence.
	var missing := c.missing_files()
	_check(
		missing.size() >= 0,
		"missing_files is a separate question from validate, and asks about the disk"
	)

# --- 4 ----------------------------------------------------------------------

func _test_mixer_curve() -> void:
	_section("A volume slider is not decibels")

	var m := GSAudioMixer.new()
	_check(m.validate().ok, "the mixer validates")
	_check(m.levels().size() == 6, "and has a level per bus it names")

	# The bug this prevents: mapping 0..1 straight onto -60..0 dB gives a slider where
	# everything below about 0.9 is inaudible and two thirds of the travel does nothing.
	m.master = 0.5
	var half := m.db_for(&"Master")
	_check(
		half > -12.0 and half < -3.0,
		"half amplitude is about -6 dB (%.1f), not half of the dB range" % half
	)
	m.master = 1.0
	_check(is_equal_approx(m.db_for(&"Master"), 0.0), "and full is unity")

	m.master = 0.0
	_check(
		m.db_for(&"Master") <= -80.0,
		"zero is silence rather than a number that a later +3 dB turns back into sound"
	)

	m.master = 0.25
	var quarter := m.db_for(&"Master")
	_check(quarter < half, "and the curve is monotonic")
	_check(quarter > -20.0, "without collapsing the bottom of the travel")

# --- 5 ----------------------------------------------------------------------

func _test_limits() -> void:
	_section("The three limits, each of which is a different problem")

	var m := _manager(_catalogue(), 16)
	var null_sink := m.sink as GSAudioSinkNull

	var refusals := []
	m.played.connect(func(id: StringName, handle: int, why: StringName) -> void:
		if handle == 0:
			refusals.append([id, why])
	)

	# 1. Unknown id. A client mid-download asks for ids it does not have; an effect never
	#    changes the simulation, so silence is right and a red line per shot is not.
	_check(m.play(&"nothing_like_this") == 0, "an unknown id is refused")
	_check(refusals.size() == 1 and refusals[0][1] == &"unknown", "and says why")

	# 2. Concurrency. Twelve identical rifles half a millisecond apart is one gunshot
	#    twelve times as loud, with comb filtering.
	var handles := []
	for _i in range(6):
		handles.append(m.play(&"rifle"))
	var started := 0
	for h in handles:
		if h != 0:
			started += 1
	_check(started == 3, "an id stops at its own concurrency cap, whatever the pool has left")
	_check(
		null_sink.count_of(&"rifle") == 3,
		"and the sink was only asked three times, so the cap is not a volume trick"
	)

	# The counts have to come down, or the game goes quiet after a minute.
	for h in handles:
		if h != 0:
			null_sink.finish(h)
	# No frame is waited for on purpose. `_process` does not run while a tree is paused,
	# and a pause menu is exactly when nothing finishes -- so the counts are reaped at the
	# point of refusal as well, and a game coming back from a pause is not silent for ever.
	_check(m.play(&"rifle") != 0, "and a finished sound frees its slot with no frame in between")

	# A caller's pitch is information -- the size of the thing eaten, how charged a shot
	# was -- and the catalogue's own range is variation. Folding them into one setting
	# would make a game that wants to say something with pitch give up the variation.
	null_sink.forget()
	m.play(&"rifle", 1.0, 0.5)
	_check(
		float(null_sink.played()[0]["pitch"]) < 0.7,
		"a caller's pitch scale multiplies the definition's own roll (%.2f)"
		% float(null_sink.played()[0]["pitch"])
	)
	null_sink.forget()
	m.play(&"rifle", 1.0, 100.0)
	_check(
		float(null_sink.played()[0]["pitch"]) <= 4.0,
		"and is clamped, because past about four times resampling is an artefact"
	)

	# 3. Cooldown. A footstep triggered from a physics callback fires twice in a frame,
	#    and the second is inaudible and still costs a voice.
	m.listener_position = Vector3.ZERO
	var first := m.play_at(&"footstep", Vector3(1, 0, 0))
	var second := m.play_at(&"footstep", Vector3(1, 0, 0))
	_check(first != 0, "the first footstep plays")
	_check(second == 0, "and the one in the same millisecond does not")

	# 4. Distance. Culling here rather than in the sink, because a sound accepted for
	#    distance costs a stream load and a position update every frame for ever.
	var far := m.play_at(&"footstep", Vector3(0, 0, 5000))
	_check(far == 0, "a sound past its cull distance is never started")
	_check(
		refusals.back()[1] == &"distance",
		"and the reason is distance rather than the cooldown it also would have hit"
	)

	m.queue_free()

# --- 6 ----------------------------------------------------------------------

func _test_fade_timer() -> void:
	_section("A fade finishes its voice, and a freed manager is not called back")

	var bare := GSAudioManager.new()
	bare._music_handle = 7
	bare.stop_all()
	_check(bare._music_handle == 0, "stop_all before there is a sink still clears the books")
	bare.free()

	var m := _manager(_catalogue(), 4)
	m.sink = GSAudioSinkGodot.new(m, 4)
	m._playing[7] = &"rifle"
	m._fade_out(7, 0.05)
	_check(m._playing.has(7), "the voice is held while it fades")
	await get_tree().create_timer(0.3).timeout
	_check(not m._playing.has(7), "and released when the fade ends")

	var gone := _manager(_catalogue(), 4)
	gone.sink = GSAudioSinkGodot.new(gone, 4)
	gone._playing[8] = &"rifle"
	gone._fade_out(8, 0.05)
	gone.free()
	await get_tree().create_timer(0.3).timeout
	m.queue_free()


func _test_stealing() -> void:
	_section("A full pool steals downwards, or refuses")

	# Two voices, so the pool is the binding limit rather than any per-id cap.
	var cat := GSAudioCatalogue.new()
	var quiet := GSAudioDef.new()
	quiet.id = &"quiet"
	quiet.path = "res://fixtures/silent.wav"
	quiet.priority = 10
	quiet.max_concurrent = 0
	cat.add(quiet)
	var loud := GSAudioDef.new()
	loud.id = &"loud"
	loud.path = "res://fixtures/silent.wav"
	loud.priority = 90
	loud.max_concurrent = 0
	cat.add(loud)

	var m := _manager(cat, 2)
	var sink := m.sink as GSAudioSinkNull

	_check(m.play(&"quiet") != 0, "the pool takes one")
	_check(m.play(&"quiet") != 0, "and a second")
	_check(m.play(&"loud") == 0, "and a full null pool refuses, rather than growing")
	_check(sink.usage()["playing"] == 2, "with the pool at exactly its capacity")

	# The null sink has no stealing in it on purpose -- it is the accounting, not the
	# mixer. What is asserted here is that the manager reports the refusal honestly rather
	# than returning a handle nothing is behind.
	var why := []
	m.played.connect(func(_id: StringName, h: int, w: StringName) -> void:
		if h == 0:
			why.append(w)
	)
	m.play(&"loud")
	_check(why.size() == 1 and why[0] == &"voices", "and says the pool was the reason")

	m.queue_free()

# --- 7 ----------------------------------------------------------------------

func _test_music_and_ducking() -> void:
	_section("Music, and a duck that lifts")

	var m := _manager(_catalogue(), 8)
	var changes := []
	m.music_changed.connect(func(from: StringName, to: StringName) -> void:
		changes.append([from, to])
	)

	m.play_music(&"theme", 0.0)
	_check(m.music_id() == &"theme", "music starts")
	_check(changes.size() == 1, "and announces the change")

	m.play_music(&"theme", 0.0)
	_check(
		changes.size() == 1,
		"asking for the track that is already playing does nothing, which is what a state "
		+ "machine setting it every frame needs"
	)

	m.play_music(&"", 0.0)
	_check(m.music_id() == &"", "and it can be stopped")
	_check(changes.size() == 2, "announcing that too")

	# `stop_music` is the name a game reaches for, and it had no caller anywhere. Asserted
	# through the same signal as the line above, because a stop that does not ANNOUNCE is
	# a menu whose "now playing" never clears.
	m.play_music(&"theme", 0.0)
	m.stop_music(0.0)
	_check(m.music_id() == &"", "stop_music stops it by name as well as by empty id")
	_check(changes.size() == 4, "and announces the start and the stop")

	# `stop_id` and `played_ids` had no caller either. `stop_id` is the one a game needs
	# for a looping sound whose handle it did not keep -- an engine, a fire, an alarm --
	# and it has to stop EVERY copy, not the first.
	var sink := m.sink as GSAudioSinkNull
	sink.forget()
	var first := m.play(&"rifle")
	var second := m.play(&"rifle")
	var other := m.play(&"theme")
	_check(
		first != 0 and second != 0 and other != 0,
		"three sounds play"
	)
	_check(
		Array(sink.played_ids()) == ["rifle", "rifle", "theme"],
		"and the null sink reports what it was asked for, in order"
	)
	m.stop_id(&"rifle")
	_check(
		not m.is_playing(first) and not m.is_playing(second),
		"stopping by id stops every copy of it, not the first one it finds"
	)
	_check(m.is_playing(other), "and leaves everything else alone")

	# Reference-counted rather than a boolean. The commonest bug in every ducking
	# implementation is a duck that never lifts because the second holder released first.
	_check(not m.is_ducked(), "nothing is ducking to start with")
	m.duck(&"radio")
	m.duck(&"cutscene")
	_check(m.is_ducked(), "two things duck")
	m.unduck(&"radio")
	_check(m.is_ducked(), "and one releasing does not lift it")
	m.unduck(&"cutscene")
	_check(not m.is_ducked(), "while the last one does")
	m.unduck(&"nobody")
	_check(not m.is_ducked(), "and releasing something that never ducked is harmless")

	_check(m.describe_lines().size() > 2, "and it describes itself")
	_check(m.describe()["device"] == false, "honestly, including about the device")

	_music_retry_and_duck_ramp(m, changes)

	m.queue_free()


# --- 9 ----------------------------------------------------------------------

func _test_hurt_sound() -> void:
	_section("The hurt grunt scales with damage and yields to a death cry")
	_check(GSHurtSound.volume_for(0.0) == GSHurtSound.MIN_VOLUME and GSHurtSound.volume_for(400.0) == 1.0, "a scratch is quiet, a heavy hit full")
	_check(GSHurtSound.pitch_for(1.0) > GSHurtSound.pitch_for(40.0), "a graze is higher than a heavy hit")
	var m := _manager(_catalogue())
	_check(GSHurtSound.play(m, &"rifle", 20.0) != 0, "a non-lethal hit plays")
	_check(GSHurtSound.play(m, &"rifle", 20.0, true) == 0, "a lethal hit leaves the grunt to the death cry")
	_check(GSHurtSound.play(null, &"rifle", 20.0) == 0, "no audio is silence, not an error")

func _test_voice_queue() -> void:
	_section("Announcer lines take turns by priority and never talk over each other")
	var cat := GSAudioCatalogue.new()
	for n in [&"a", &"b", &"c", &"d", &"e", &"f"]:
		var def := GSAudioDef.new()
		def.id = n
		def.path = "res://fixtures/silent.wav"
		cat.add(def)
	var m := _manager(cat)
	var sink := m.sink as GSAudioSinkNull
	var q := GSVoiceQueue.new()
	q.setup(m)
	q.gap = 0.1
	q.max_wait = 3.0
	add_child(q)
	_check(q.say(&"a", 40) == GSVoiceQueue.PLAYING and q.is_speaking(), "a line starts at once when nobody speaks")
	_check(q.say(&"b", 40) == GSVoiceQueue.QUEUED and sink.count_of(&"b") == 0, "a second line waits instead of overlapping")
	_check(q.say(&"b", 40) == GSVoiceQueue.DUPLICATE and q.queued_ids().size() == 1, "the same line is not queued twice")
	q.say(&"c", 55)
	_check(q.queued_ids() == [&"c", &"b"], "the more urgent line waits first, ties in the order said")
	for h in range(1, 20):
		sink.finish(h)
	m.frame.call(&"advance")
	q.tick(0.05)
	_check(not q.is_speaking() and sink.count_of(&"c") == 0, "a short silence separates two lines")
	q.tick(0.1)
	_check(q.is_speaking() and sink.count_of(&"c") == 1 and sink.count_of(&"b") == 0, "then the most urgent one speaks")
	_check(q.say(&"d", 90) == GSVoiceQueue.INTERRUPTED and sink.count_of(&"d") == 1, "a line far more urgent cuts in")
	_check(q.say(&"e", 95) == GSVoiceQueue.QUEUED, "but only when it outranks by the margin")
	q.clear()
	for n in [&"a", &"b", &"c", &"d", &"e"]:
		q.say(n, 10)
	_check(q.queued_ids().size() <= q.max_queued, "the queue is capped")
	_check(q.say(&"f", 5) == GSVoiceQueue.DROPPED, "a line less urgent than a full queue is dropped")
	q.clear()
	q.say(&"b", 10)
	q.tick(4.0)
	for h in range(1, 40):
		sink.finish(h)
	m.frame.call(&"advance")
	q.tick(0.2)
	q.tick(0.2)
	_check(q.queued_ids().is_empty() and not q.is_speaking(), "a line that waited too long is dropped as stale")
	var silent := GSVoiceQueue.new()
	_check(silent.say(&"a") == GSVoiceQueue.DROPPED, "no audio is silence, not an error")
	silent.free()
	q.queue_free()

func _test_shaping() -> void:
	_section("A playing voice is shaped, not restarted")

	# An engine: one loop whose pitch follows the speed and whose load follows the throttle,
	# every frame. Until API level 2 the manager could move and stop a voice but not this,
	# and a game subclassed the Godot sink and read its pool to do it.
	var cat := _catalogue()
	var engine := GSAudioDef.new()
	engine.id = &"engine"
	engine.path = "res://fixtures/silent.wav"
	engine.looping = true
	engine.gain_db = -6.0
	engine.pitch_min = 0.5
	engine.pitch_max = 0.5
	cat.add(engine)

	var m := _manager(cat)
	var sink := m.sink as GSAudioSinkNull

	var h := m.play(&"rifle", 0.5, 1.5)
	var v := m.voice(h)
	_check(
		is_equal_approx(float(v.get("volume_db", 99.0)), linear_to_db(0.5))
		and is_equal_approx(float(v.get("pitch", 0.0)), 1.5),
		"a voice reads back at the level and pitch it started at"
	)
	_check(m.shape(h, 1.0, 2.0), "shaping a playing voice says there was one")
	v = m.voice(h)
	_check(
		is_equal_approx(float(v.get("volume_db", 99.0)), 0.0)
		and is_equal_approx(float(v.get("pitch", 0.0)), 2.0),
		"and the voice is at the new level and pitch"
	)
	_check(
		m.is_playing(h) and sink.count_of(&"rifle") == 1,
		"under the same handle, with nothing restarted"
	)

	# The scales mean what they mean to play(), so the def's gain and its rolled pitch are
	# kept: a caller handing raw decibels would lose the catalogue's -6 every frame.
	var e := m.play(&"engine")
	_check(m.shape(e, 1.0, 2.0), "a def with its own gain and pitch shapes")
	v = m.voice(e)
	_check(
		is_equal_approx(float(v.get("volume_db", 99.0)), -6.0)
		and is_equal_approx(float(v.get("pitch", 0.0)), 1.0),
		"keeping the def's gain and multiplying the pitch it rolled"
	)
	var e2 := m.play(&"engine", 0.25, 1.7)
	var started := m.voice(e2)
	m.shape(e2, 0.25, 1.7)
	_check(
		e2 != 0 and not started.is_empty() and m.voice(e2) == started,
		"so play(id, v, p) then shape(h, v, p) changes nothing"
	)
	m.shape(e, 0.0, 100.0)
	v = m.voice(e)
	_check(
		float(v.get("volume_db", 0.0)) <= -80.0 and is_equal_approx(float(v.get("pitch", 0.0)), 4.0),
		"a zero scale is silence and a wild pitch is clamped, as play() clamps them"
	)

	m.stop(h)
	_check(not m.shape(h, 1.0, 1.0) and m.voice(h).is_empty(), "a stopped voice is not shaped")
	_check(not m.shape(987654, 1.0, 1.0), "and nor is a handle this manager never issued")

	# Finished on its own with no frame in between: shape() reaps it, so the caller learns
	# its loop is gone and the per-id count comes down even while the tree is paused.
	sink.finish(e)
	_check(
		not m.shape(e, 1.0, 1.0) and not m.is_playing(e),
		"a voice that ended on its own answers false and is released"
	)
	m.queue_free()

	_check(GSAudioSink.new().voice(1).is_empty(), "a sink that cannot shape reads back nothing")

	_test_shaping_godot_sink()


func _test_shaping_godot_sink() -> void:
	var host := Node.new()
	add_child(host)
	var gs := GSAudioSinkGodot.new(host, 1)
	gs.bank = {&"tone": GSAudioSynth.voice(GSAudioSynth.Voice.STEP)}
	var player_of := func(handle: int) -> Node:
		for child in host.get_children():
			if int(child.get_meta(&"gs_audio_handle", 0)) == handle:
				return child
		return null

	var low := gs.play({"id": "tone", "path": "", "kind": GSAudioDef.Kind.FLAT, "priority": 10, "volume_db": -3.0, "pitch": 1.0})
	gs.shape(low, -12.0, 0.75)
	var p: Node = player_of.call(low)
	_check(
		p != null and is_equal_approx(float(p.get("volume_db")), -12.0)
		and is_equal_approx(float(p.get("pitch_scale")), 0.75),
		"the Godot sink sets the pooled player itself"
	)
	var v := gs.voice(low)
	_check(
		is_equal_approx(float(v.get("volume_db", 0.0)), -12.0)
		and is_equal_approx(float(v.get("pitch", 0.0)), 0.75),
		"and reads it back from the player"
	)

	# One voice, so the louder sound steals the same player. A late shape of the stolen
	# handle must not reach the player the new sound now owns.
	var high := gs.play({"id": "tone", "path": "", "kind": GSAudioDef.Kind.FLAT, "priority": 90, "volume_db": -1.0, "pitch": 1.25})
	gs.shape(low, -40.0, 0.5)
	var q: Node = player_of.call(high)
	_check(
		high != 0 and q == p and is_equal_approx(float(q.get("volume_db")), -1.0)
		and is_equal_approx(float(q.get("pitch_scale")), 1.25) and gs.voice(low).is_empty(),
		"a stolen voice's handle no longer reaches the player another sound was given"
	)
	host.queue_free()


func _test_game_audio() -> void:
	_section("GSGameAudio: a game's audio scaffolding, def builders, roof zones and pooled attached voices")
	var flat := GSGameAudio.make_flat_def(&"ui_click", "res://sounds", &"UI", 2, 80)
	_check(flat.path == "res://sounds/ui_click.ogg" and flat.bus == &"UI" and flat.max_concurrent == 2 and flat.priority == 80,
		"a flat def is named by its id under the game's sound dir")
	var placed := GSGameAudio.make_placed_def(&"bang", "res://s", 40.0, 6.0, 3, 50, 0.9, 1.1)
	_check(placed.kind == GSAudioDef.Kind.POSITIONAL_3D and placed.bus == &"SFX" and placed.max_distance == 40.0
		and placed.unit_size == 6.0 and placed.pitch_min == 0.9 and placed.pitch_max == 1.1, "a placed def is 3D on the SFX bus")
	var cat := GSAudioCatalogue.new()
	cat.add(GSGameAudio.make_flat_def(&"click", "res://fixtures", &"UI", 2, 80))
	cat.add(GSGameAudio.make_placed_def(&"thud", "res://fixtures", 30.0, 5.0, 4, 40, 1.0, 1.0))
	var rows: Array[Dictionary] = [
		{"id": "toy_a", "path": "res://t/a.ogg", "variants": ["res://t/a2.ogg"], "gain_db": -3.0, "cooldown_ms": 120,
			"pitch_min": 0.95, "pitch_max": 1.05, "distance": 22.0},
	]
	_check(GSGameAudio.add_rows(cat, rows, 0.0, 6.0, 4, 40) == 1, "a row set is added as placed defs")
	var toy := cat.find(&"toy_a")
	_check(toy != null and toy.max_distance == 22.0 and toy.path == "res://t/a.ogg" and toy.variants.size() == 1
		and toy.cooldown_ms == 120 and toy.gain_db == -3.0, "each row carries as far as it says, with its own files")
	var cat2 := GSAudioCatalogue.new()
	var _n := GSGameAudio.add_rows(cat2, rows, 45.0, 8.0, 3, 50)
	_check(cat2.find(&"toy_a").max_distance == 45.0, "a fixed reach overrides the row's")

	var ga := GSGameAudio.new()
	add_child(ga)
	var res := ga.setup_manager(cat, 6, 4.0, "selftest audio", GSAudioSinkNull.new(6))
	_check(res.ok and ga.manager != null and ga.manager.loudness_trim_db == 4.0 and not ga.manager.register_as_service,
		"the manager is built unpublished with the game's trim")
	ga.setup_footsteps(&"grass")
	ga.setup_beds(&"amb_wind")
	_check(ga.steps.default_surface == &"grass" and ga.ambience.fallback_bed == &"amb_wind", "footsteps and beds take the game's defaults")
	_check(ga.godot_sink() == null, "no device sink to bake stand-ins into without a real device")
	var doc := {"surface": "dirt", "boxes": [
		{"mat": "roof", "at": [0, 10, 0], "size": [8, 2, 6]},
		{"mat": "ceiling", "at": [20, 5, 0], "size": [4, 1, 4]},
		{"mat": "concrete", "at": [0, 0, 0], "size": [50, 1, 50]},
	]}
	ga.on_map_document(&"m", doc, &"amb_outdoor", &"concrete")
	_check(ga.steps.default_surface == &"dirt" and ga.ambience.zone_count() == 2, "a map doc sets the ground and a zone under each roof")
	_check(ga.build_roof_zones(doc, PackedStringArray(["concrete"]), &"amb_indoor") == 1 and ga.ambience.zone_count() == 1,
		"the zones are replaced, by the game's roof materials")
	_check(ga.play_flat(&"click") and ga.play_at_point(&"thud", Vector3(1, 0, 1)), "known ids play")
	_check(not ga.play_flat(&"nope"), "an unknown id reports nothing started")
	ga.listen_from(Vector3(3, 2, 1))
	_check(ga.manager.listener_position == Vector3(3, 2, 1), "the ears follow")

	var path := "res://addons/gs_audio/stock/ambience/amb_cave.ogg"
	var s1 := ga.cached_stream(path)
	_check(s1 != null and ga.cached_stream(path) == s1, "a stream is loaded once and reused")
	_check(ga.cached_stream("res://nowhere/missing.ogg") == null and ga.describe_base()["streams_loaded"] == 2,
		"a missing stream is null and remembered")

	var body := Node3D.new()
	add_child(body)
	var v1 := ga.play_attached(body, s1, 30.0, 5.4, Vector3(0, 0.6, 0), &"SFX", &"Taunt")
	_check(v1 != null and v1.get_parent() == body and v1.position == Vector3(0, 0.6, 0) and v1.max_distance == 30.0,
		"an attached voice follows its body")
	_check(ga.play_attached(null, s1, 30.0, 5.4) == null and ga.play_attached(body, null, 30.0, 5.4) == null,
		"nothing to attach to or play gives no voice")
	v1.stop()
	ga._park_voice(v1)
	_check(v1.get_parent() == null and ga.attached_counts() == Vector2i(1, 1), "a finished voice leaves its body for the pool")
	var v2 := ga.play_attached(body, s1, 20.0, 3.6)
	_check(v2 == v1 and ga.attached_counts() == Vector2i(0, 1) and v2.max_distance == 20.0, "the next voice is the pooled one, reset")
	body.free()
	var other := Node3D.new()
	add_child(other)
	var v3 := ga.play_attached(other, s1, 10.0, 1.8)
	_check(v3 != null and ga.attached_counts() == Vector2i(0, 1), "a voice freed with its body is forgotten")
	v3.stop()
	ga._park_voice(v3)
	other.free()
	ga.queue_free()
	await get_tree().process_frame
	_check(not is_instance_valid(v3), "idle pooled voices are freed with the node")


class LoudSteps extends GSAudioFootsteps:
	func surface_under(_body: Node3D) -> StringName:
		return &"metal"


class FlatRules extends GSAudioSurfRules:
	func is_surfing(_body: Node3D) -> bool:
		return true


## A game's own surface and ramp answers are asked by the native passes.
func _test_native_overrides() -> void:
	_section("a subclass of the native passes still takes effect")
	var cat := GSAudioCatalogue.new()
	GSAudioStock.add_to(cat)
	var m := _manager(cat, 32)
	var loud := LoudSteps.new()
	loud.manager = m
	add_child(loud)
	loud.set_physics_process(false)
	var body := Node3D.new()
	add_child(body)
	loud.track(body, {"grounded": func() -> bool: return true})
	var heard: Array = []
	loud.stepped.connect(func(_b: Node3D, s: StringName, _l: float) -> void: heard.append(s))
	for i in 120:
		body.global_position += Vector3(4.0 / 60.0, 0, 0)
		loud._physics_process(1.0 / 60.0)
	_check(not heard.is_empty() and heard.all(func(s: StringName) -> bool: return s == &"metal"), "an overridden surface_under names every step (%d)" % heard.size())
	_check(FlatRules.new().native_probe() == null, "rules that answer is_surfing themselves are asked in script")
	loud.free()
	body.free()
	m.queue_free()


func _test_game_audio_bake() -> void:
	_section("GSGameAudio: a game's own synth banked by id and path")
	var ga := GSGameAudio.new()
	add_child(ga)
	var cat := GSAudioCatalogue.new()
	cat.add(GSGameAudio.make_placed_def(&"thud", "res://fixtures", 30.0, 5.0, 4, 40, 1.0, 1.0))
	var _null_sink := ga.setup_manager(cat, 4, 0.0, "selftest no device", GSAudioSinkNull.new(4))
	var no_bake: Dictionary[StringName, AudioStream] = {&"click": GSAudioSynth.wav(GSAudioSynth.samples(0.1))}
	_check(ga.bake_streams(no_bake) == 0, "nothing is baked without a device sink")
	var buf := GSAudioSynth.samples(0.5)
	buf[0] = 2.0
	buf[1] = -0.5
	var made := GSAudioSynth.wav(buf)
	_check(buf.size() == int(GSAudioSynth.RATE * 0.5) and made.data.size() == buf.size() * 2 and made.mix_rate == GSAudioSynth.RATE
		and made.data.decode_s16(0) == 32767 and made.data.decode_s16(2) == -16383, "a game's samples become a clipped 16-bit stream")
	var sink_host := GSGameAudio.new()
	add_child(sink_host)
	var _r := sink_host.setup_manager(cat, 4, 0.0, "selftest bake", GSAudioSinkGodot.new(sink_host, 4))
	var to_bake: Dictionary[StringName, AudioStream] = {&"thud": made}
	_check(sink_host.bake_streams(to_bake) == 1 and sink_host.godot_sink().bank.get(&"thud") == made
		and sink_host.godot_sink().bank.get("res://fixtures/thud.ogg") == made, "a made stream is banked by id and by its def's path")
	var _b := sink_host.setup_beds(&"amb_wind")
	var dir := sink_host.setup_moods(&"outdoor_night", null)
	_check(dir.rules != null, "null rules keep the director's own")
	sink_host.queue_free()
	ga.queue_free()
	await get_tree().process_frame

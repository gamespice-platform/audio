extends "selftest/selftest_base.gd"

## The native footstep, slide and surf probes against the script, to the bit: one seeded world and seeded bodies, ticked by the script (rig A) and by
## GameSpice Sim's GSSimAudioSteps/GSSimSurfProbe (rig B); every step, slide, surf, sink request and body state must match each tick, then [method GSAudioSurfRules.is_surfing]
## over random input. No library: native half skipped (GS_SIM_REQUIRE_NATIVE=1 fails). Run: godot --headless --path . res://examples/steps_native_parity.tscn

const TICKS := 420
const BODIES := 32
const PROBES := 300
const PROBE_FRAMES := 8
const SEED := 20261113
const DELTAS: Array[float] = [1.0 / 66.0, 1.0 / 33.0, 1.0 / 22.0, 1.0 / 60.0]
const SPEEDS: Array[float] = [0.0, 0.8, 1.3, 2.0, 4.0, 7.0, 12.0, 20.0, 30.0]
const HEIGHTS: Array[float] = [0.05, 0.05, 0.05, 0.3, 0.7, 1.0, 3.0, 6.0, -1.0]
## Inside a 5 m cube with no opening.
const CLOSED_ROOM := Vector3(400.0, 20.0, 0.0)


## The manager's variation, the same in both rigs.
class Rolls extends RefCounted:
	func unit_at(i: int) -> float:
		return fmod(float(i) * 0.6180339887498949, 1.0)


var _rng := RandomNumberGenerator.new()
var _tick := 0
var _phase := 0
var _probe_frame := 0
var _native := false
var _rigs: Array[Dictionary] = []
var _bodies: Array = []  # one per index; null once freed
var _plan: Array[Dictionary] = []
var _probes: Array[Node3D] = []
var _diffs: Dictionary = {}
var _counts := {"step": 0, "slide": 0, "surf": 0, "play": 0, "surfing": 0, "flat": 0}
var _usec := [[[], [], []], [[], [], []]]  # per rig: footsteps, slide, surf, one time per tick
var _probe_answers: Array = [[], []]
var _was_wet := {}
var _splashed: int = 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_line("gs-audio native step, slide and surf parity")
	GSAudioFootsteps.native_enabled = true
	GSAudioSlide.native_enabled = true
	GSAudioSurfRules.native_enabled = true
	_native = ClassDB.class_exists(&"GSSimAudioSteps") and ClassDB.class_exists(&"GSSimSurfProbe")
	if not _native:
		var required := OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1"
		_line("gs-sim's library is not loaded: the native half is skipped")
		# CI has no gs-sim; anywhere else a missing library is a failure, not a skip.
		_check(not required and OS.has_environment("CI"), "gs-sim's library is loaded")
		_check(not GSAudioFootsteps.native_available(), "and the script says so (native_available false)")
		_finish()
		return
	_rng.seed = SEED
	_build_world()
	for r in 2:
		_rigs.append(_rig(r == 1))
	for i in BODIES:
		_spawn()
	_section("%d ticks, %d bodies, script rig against native rig" % [TICKS, BODIES])
	_drive()


# A scripted run, not a per-frame node: one tick per physics frame (the signal fires just before every
# _physics_process, as this did when it was one) until the probes are reported.
func _drive() -> void:
	while _phase < 2:
		await get_tree().physics_frame
		_advance()


func _advance() -> void:
	if _phase == 0:
		_step_world()
		_tick += 1
		if _tick >= TICKS:
			_report_run()
			_phase = 1
	elif _phase == 1:
		_probe_round()
		_probe_frame += 1
		if _probe_frame >= PROBE_FRAMES:
			_report_probes()
			_check_room()
			_check_slide_voices()
			_phase = 2
			_finish()


## A game's enclosure that reads every ray itself.
class HeardRoom extends GSAudioEnclosure:
	var heard := PackedFloat64Array()

	func feed(distance: float) -> void:
		heard.append(distance)
		super(distance)


## A room with its own feed() stays in script with the library on, and hears every ray.
func _check_room() -> void:
	_section("the enclosure's room rays")
	if not ClassDB.class_exists(GSAudioEnclosure.NATIVE_CLASS):
		_line("this library has no %s: skipped" % GSAudioEnclosure.NATIVE_CLASS)
		return
	var space := get_viewport().find_world_3d().direct_space_state
	var rooms: Array[HeardRoom] = [HeardRoom.new(), HeardRoom.new()]
	for i in 200:
		var at := Vector3(_rng.randf_range(-50.0, 50.0), _rng.randf_range(0.2, 9.0), _rng.randf_range(-50.0, 50.0))
		for r in 2:
			GSAudioEnclosure.native_enabled = r == 1
			rooms[r].step(0.05, at, space)
	GSAudioEnclosure.native_enabled = true
	var hits := 0
	for distance in rooms[0].heard:
		hits += int(distance >= 0.0)
	_check(rooms[1]._native_asked and rooms[1]._native == null, "an overridden feed keeps the room in script")
	_check(hits > 50 and rooms[0].heard.count(-1.0) > 50 and rooms[0].heard == rooms[1].heard,
		"%d rays (%d hits) answer the same" % [rooms[0].heard.size(), hits])
	_check(rooms[0].size == rooms[1].size and rooms[0].openness == rooms[1].openness, "and the same room is heard")
	_check(rooms[1].heard.size() == 200 * rooms[1].rays_per_step, "and the override gets every ray")
	for room in rooms:
		room.free()
	_check_whole_room(space)


## The stock room whole in the library: size, openness, class, signals and both effects each step, through every switch.
func _check_whole_room(space: PhysicsDirectSpaceState3D) -> void:
	if not ClassDB.class_has_method(GSAudioEnclosure.NATIVE_CLASS, &"step"):
		_line("this library steps no whole room: skipped")
		return
	var rooms: Array[GSAudioEnclosure] = [GSAudioEnclosure.new(), GSAudioEnclosure.new()]
	var logs: Array[Array] = [[], []]
	for r in 2:
		rooms[r]._reverb = AudioEffectReverb.new()
		rooms[r]._comb = AudioEffectDelay.new()
		rooms[r].class_changed.connect(func(from: StringName, to: StringName) -> void: logs[r].append([from, to]))
	var same := 0
	var held := 0
	for i in 600:
		var at := Vector3(_rng.randf_range(-50.0, 50.0), _rng.randf_range(0.2, 9.0), _rng.randf_range(-50.0, 50.0))
		if i % 100 >= 50:
			at = CLOSED_ROOM + Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0))
		var fed := _rng.randf_range(0.5, 30.0)
		for r in 2:
			var room := rooms[r]
			GSAudioEnclosure.native_enabled = r == 1
			room.rules.enclosure = not (i >= 200 and i < 230)
			room.rules.rays = 24 if i < 300 else 40
			room.rules.reverb = 1.0 if i < 400 else 0.5
			if i % 90 == 89:
				room.feed(fed)
			if i % 70 == 69:
				room.advance(0.1)
			room.step(DELTAS[i % DELTAS.size()] * 3.0, at, space)
		same += int(_room_state(rooms[0]) == _room_state(rooms[1]))
		held += int(rooms[1]._native != null)
	GSAudioEnclosure.native_enabled = true
	_check(held == 600 and rooms[0]._native == null, "the stock room is stepped whole by the library")
	_check(same == 600, "%d of 600 steps leave the same room, reverb and comb" % same)
	_check(logs[0].size() > 1 and logs[0] == logs[1], "%d class changes, the same in both" % logs[0].size())
	for room in rooms:
		room.free()


func _room_state(room: GSAudioEnclosure) -> Array:
	return [room.size, room.openness, room.tail_class, room._target_size, room._target_open, room._sum, room._hits,
		room._misses, room._cursor, room._swept, room._written, room._written_params, room._reverb.room_size, room._reverb.damping, room._reverb.wet,
		room._comb.tap1_delay_ms, room._comb.tap1_level_db]


## The stock manager, counting how often a loop is handed to the library.
class HandedVoices extends GSAudioManager:
	var handed := 0

	func bind_native_voice(handle: int, levels: Array[float]) -> AudioStreamPlayer3D:
		handed += 1
		return super(handle, levels)


## Slide loops on real players: level, pitch and place of each, every tick, over changing ground.
func _check_slide_voices() -> void:
	_section("slide loops carried on their players")
	if not ClassDB.class_has_method(GSAudioSlide.NATIVE_CLASS, &"slide_voices"):
		_line("this library carries no voices: skipped")
		return
	var managers: Array[HandedVoices] = []
	var slides: Array[GSAudioSlide] = []
	for r in 2:
		var cat := GSAudioCatalogue.new()
		GSAudioStock.add_to(cat, false)
		for id: StringName in cat.ids():
			cat.find(id).cooldown_ms = 0
		var m := HandedVoices.new()
		m.catalogue = cat
		m.voices = 32
		m.apply_mixer_to_buses = false
		m.register_as_service = false
		m.sink = GSAudioSinkGodot.new(m, 32)
		add_child(m)
		m.setup()
		m.roll_source = Rolls.new()
		managers.append(m)
		var slide := GSAudioSlide.new()
		slide.manager = m
		slide.use_native = r == 1
		add_child(slide)
		slide.set_physics_process(false)
		slides.append(slide)
	var movers: Array[Node3D] = []
	for i in 6:
		var b := Node3D.new()
		add_child(b)
		movers.append(b)
	var played := 0
	var same := 0
	for t in 240:
		for i in movers.size():
			movers[i].global_position = Vector3(-12.0 + i * 4.0 + t * 0.02, 0.05, 20.0 + t * (0.08 + 0.02 * i))
		for r in 2:
			managers[r].listener_position = Vector3(0.0, 1.0, 25.0)
			if t % 10 == 0:
				slides[r].keep(movers, func(b: Node3D) -> bool: return (t / 60 + movers.find(b)) % 4 != 3)
			slides[r]._physics_process(1.0 / 66.0)
		var heard: Array[Array] = [[], []]
		for r in 2:
			for b in movers:
				var st: Dictionary = slides[r]._bodies.get(b, {})
				var busy: Dictionary = (managers[r].sink as GSAudioSinkGodot)._busy.get(int(st.get("handle", 0)), {})
				var voice := busy.get("player") as AudioStreamPlayer3D
				heard[r].append([] if voice == null else [voice.volume_db, voice.pitch_scale, voice.global_position, st["surface"]])
		played += heard[0].filter(func(v: Array) -> bool: return not v.is_empty()).size()
		same += int(heard[0] == heard[1])
	_check(played > 600, "%d loop ticks were playing" % played)
	_check(same == 240, "%d of 240 ticks sound the same" % same)
	_check(managers[0].handed == 0 and managers[1].handed > 0 and managers[1].handed * 5 < played,
		"%d hand-overs carry them" % managers[1].handed)
	for r in 2:
		slides[r].free()
		managers[r].free()
	for b in movers:
		b.free()


func _finish() -> void:
	_line("")
	_line("%d passed, %d failed" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


# The world.

func _static(at: Vector3, size: Vector3, rot: Vector3, node_name: String) -> StaticBody3D:
	var b := StaticBody3D.new()
	b.name = node_name
	var s := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	s.shape = box
	b.add_child(s)
	add_child(b)
	b.global_position = at
	b.rotation_degrees = rot
	return b


func _build_world() -> void:
	var floor_body := _static(Vector3(0, -0.5, 0), Vector3(60, 1, 60), Vector3.ZERO, "Ground")
	floor_body.set_meta(&"surface", "wood")
	for axis in 3:
		for side: float in [-3.0, 3.0]:
			var off := Vector3.ZERO
			off[axis] = side
			var size := Vector3.ONE * 7.0
			size[axis] = 1.0
			_static(CLOSED_ROOM + off, size, Vector3.ZERO, "Wall")
	# x 30..40 is a gap.
	_static(Vector3(52, 5, 0), Vector3(22, 0.5, 30), Vector3(0, 0, 50), "Ramp_Metal")
	var slope := _static(Vector3(-48, 2, 0), Vector3(22, 0.5, 30), Vector3(0, 0, -25), "Slope")
	slope.add_to_group(&"surface_snow")
	_static(Vector3(0, 5, -45), Vector3(30, 0.5, 14), Vector3(85, 0, 0), "Wall")
	# One body of two boxes, each naming its own surface on the shape.
	var tiles := StaticBody3D.new()
	tiles.name = "Tiles"
	for k in 2:
		var s := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(15, 1, 20)
		s.shape = box
		s.position = Vector3(-7.5 + 15.0 * k, -0.5, 0)
		s.set_meta(&"surface", "grass" if k == 0 else "carpet")
		tiles.add_child(s)
	add_child(tiles)
	tiles.global_position = Vector3(0, 0, 45)


func _manager_for_rig() -> GSAudioManager:
	var cat := GSAudioCatalogue.new()
	GSAudioStock.add_to(cat, false)
	for id: StringName in cat.ids():
		cat.find(id).cooldown_ms = 0  # time-based; the two rigs run a few microseconds apart
	var m := _manager(cat, 64)
	m.roll_source = Rolls.new()
	return m


func _rig(native: bool) -> Dictionary:
	var m := _manager_for_rig()
	var rules := GSAudioSurfRules.new()
	rules.use_native = native
	var steps := GSAudioFootsteps.new()
	steps.manager = m
	steps.default_surface = &"concrete"
	steps.surf_rules = rules
	steps.default_gear = &"light"
	steps.use_native = native
	var slide := GSAudioSlide.new()
	slide.manager = m
	slide.use_native = native
	var surf := GSAudioSurf.new()
	surf.manager = m
	surf.rules = rules
	surf.use_native = native
	var log: Array = []
	for n: Node in [steps, slide, surf]:
		add_child(n)
		n.set_physics_process(false)
	steps.stepped.connect(func(b: Node3D, s: StringName, l: float) -> void:
		log.append(["step", _tick, b.get_meta(&"i"), s, l]))
	slide.slide_started.connect(func(b: Node3D, s: StringName) -> void: log.append(["slide+", _tick, b.get_meta(&"i"), s]))
	slide.slide_stopped.connect(func(b: Node3D) -> void: log.append(["slide-", _tick, b.get_meta(&"i")]))
	surf.slide_started.connect(func(b: Node3D, s: StringName) -> void: log.append(["surf+", _tick, b.get_meta(&"i"), s]))
	surf.slide_stopped.connect(func(b: Node3D) -> void: log.append(["surf-", _tick, b.get_meta(&"i")]))
	return {"m": m, "rules": rules, "steps": steps, "slide": slide, "surf": surf, "log": log, "seen": 0}


# The bodies.

func _spawn() -> void:
	var i := _bodies.size()
	var kind := i % 4
	var b: Node3D
	if kind == 1:
		var cb := CharacterBody3D.new()
		var s := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.4
		cap.height = 1.8
		s.shape = cap
		s.position = Vector3(0, 0.9, 0)
		cb.add_child(s)
		b = cb
	else:
		b = Node3D.new()
	b.set_meta(&"i", i)
	add_child(b)
	b.global_position = Vector3(_rng.randf_range(-65, 65), 0.05, _rng.randf_range(-60, 60))
	_bodies.append(b)
	_plan.append({"dir": Vector3.RIGHT, "speed": 0.0, "y": 0.05})
	var opts := {}
	if kind == 2:
		opts["grounded"] = func() -> bool: return (_tick / 13 + i) % 4 != 0
	elif kind == 3:
		opts["surface"] = &"metal" if i % 8 == 3 else &""
		opts["loudness"] = 0.7
	for rig in _rigs:
		(rig["steps"] as GSAudioFootsteps).track(b, opts)


func _sliding(b: Node3D) -> bool:
	return (int(b.get_meta(&"i")) * 7 + _tick / 9) % 3 != 0


func _live() -> Array:
	var out: Array = []
	for b: Variant in _bodies:
		if b != null:
			out.append(b)
	return out


func _move(i: int, dt: float) -> void:
	var b: Node3D = _bodies[i]
	if b == null or not b.is_inside_tree():
		return
	var p: Dictionary = _plan[i]
	if (_tick + i * 5) % 30 == 0:
		var a := _rng.randf() * TAU
		p["dir"] = Vector3(cos(a), 0, sin(a))
		p["speed"] = SPEEDS[_rng.randi() % SPEEDS.size()]
		var h: float = HEIGHTS[_rng.randi() % HEIGHTS.size()]
		p["y"] = _rng.randf_range(0.0, 12.0) if h < 0.0 else h
	var pos := b.global_position + (p["dir"] as Vector3) * float(p["speed"]) * dt
	pos.y = float(p["y"])
	if _rng.randi() % 150 == 0:
		pos.x += 10.0
	if absf(pos.x) > 70.0:
		pos.x = -signf(pos.x) * 65.0
	if absf(pos.z) > 70.0:
		pos.z = -signf(pos.z) * 65.0
	b.global_position = pos


# One tick.

func _configure(rig: Dictionary) -> void:
	var t := _tick
	var steps: GSAudioFootsteps = rig["steps"]
	var slide: GSAudioSlide = rig["slide"]
	var surf: GSAudioSurf = rig["surf"]
	var rules: GSAudioSurfRules = rig["rules"]
	(rig["m"] as GSAudioManager).listener_position = Vector3(cos(t * 0.02) * 25.0, 1.0, sin(t * 0.02) * 25.0)
	steps.hear_distance = 0.0 if t < 120 else (12.0 if t >= 240 and t < 300 else 36.0)
	steps.surf_rules = null if t >= 300 and t < 320 else rules
	rules.mute_steps = not (t >= 200 and t < 230)
	rules.enabled = not (t >= 260 and t < 280)
	rules.probe = 2.5 if t >= 140 and t < 160 else 1.2
	rules.mask = 0 if t >= 170 and t < 176 else 0xFFFFFFFF
	steps.ground_probe = 1.5 if t >= 330 and t < 360 else 0.6
	slide.enabled = not (t >= 150 and t < 170)
	slide.reach = 0.0 if t >= 100 and t < 140 else (15.0 if t >= 180 and t < 220 else -1.0)
	surf.reach = 20.0 if t >= 360 else -1.0
	surf.enabled = not (t >= 380 and t < 390)
	# Water after a while, so bodies already inside it make no splash and the rest splash going in.
	var water: Array[AABB] = []
	if t >= 40:
		water = [AABB(Vector3(-70, -1, -70), Vector3(65, 2.5, 140)), AABB(Vector3(10, -1, -70), Vector3(20, 9, 140))]
	steps.water = water
	steps.water_reach = 0.8 if t < 280 else 1.6


func _step_world() -> void:
	var dt: float = 0.0 if _tick % 97 == 96 else DELTAS[(_tick / 40) % DELTAS.size()]
	# Lives: freed, out of the tree and back, new, untracked.
	if _tick == 50 or _tick == 211:
		var i := 3 if _tick == 50 else 10
		(_bodies[i] as Node).free()
		_bodies[i] = null
	if _tick == 80:
		remove_child(_bodies[5])
	if _tick == 110:
		add_child(_bodies[5])
	if _tick == 90 or _tick == 250:
		_spawn()
	if _tick == 130:
		for rig in _rigs:
			(rig["steps"] as GSAudioFootsteps).untrack(_bodies[7])
	for i in _bodies.size():
		_move(i, maxf(dt, 1.0 / 66.0))
	var live := _live()
	for r: int in ([0, 1] if _tick % 2 == 0 else [1, 0]):  # neither rig always runs warm
		var rig := _rigs[r]
		_configure(rig)
		if _tick % 10 == 0:
			(rig["slide"] as GSAudioSlide).keep(live, _sliding)
			(rig["surf"] as GSAudioSurf).keep_surfers(live)
		var us: Array = _usec[r]
		var t0 := Time.get_ticks_usec()
		(rig["steps"] as GSAudioFootsteps)._physics_process(dt)
		var t1 := Time.get_ticks_usec()
		(rig["slide"] as GSAudioSlide)._physics_process(dt)
		var t2 := Time.get_ticks_usec()
		(rig["surf"] as GSAudioSurf)._physics_process(dt)
		var t3 := Time.get_ticks_usec()
		(us[0] as Array).append(t1 - t0)
		(us[1] as Array).append(t2 - t1)
		(us[2] as Array).append(t3 - t2)
	_compare()


func _diff(what: String, detail: String) -> void:
	if not _diffs.has(what):
		_diffs[what] = "tick %d: %s" % [_tick, detail]


func _same(a: Variant, b: Variant) -> bool:
	return typeof(a) == typeof(b) and a == b


func _compare() -> void:
	var a := _rigs[0]
	var b := _rigs[1]
	var la: Array = a["log"]
	var lb: Array = b["log"]
	if la.size() != lb.size():
		_diff("signals", "%d against %d" % [la.size(), lb.size()])
	for k in range(int(a["seen"]), mini(la.size(), lb.size())):
		var ea: Array = la[k]
		if not _same(ea, lb[k]):
			_diff("signals", "%s against %s" % [ea, lb[k]])
		var kind := String(ea[0]).trim_suffix("+").trim_suffix("-")
		_counts[kind] = int(_counts[kind]) + 1
	a["seen"] = la.size()
	b["seen"] = lb.size()
	var sa := (a["m"] as GSAudioManager).sink as GSAudioSinkNull
	var sb := (b["m"] as GSAudioManager).sink as GSAudioSinkNull
	var pa := sa.played()
	var pb := sb.played()
	if pa != pb:
		_diff("plays", "%s against %s" % [pa, pb])
	_counts["play"] = int(_counts["play"]) + pa.size()
	sa.forget()
	sb.forget()
	# The native tick holds the footstep state; written back here, outside the timed passes.
	(b["steps"] as GSAudioFootsteps).native_sync()
	var wet_b: Dictionary = (b["steps"] as GSAudioFootsteps)._wet
	if (a["steps"] as GSAudioFootsteps)._wet != wet_b:
		_diff("water state", "%s against %s" % [(a["steps"] as GSAudioFootsteps)._wet, wet_b])
	for key: Variant in wet_b:
		if wet_b[key] and _was_wet.get(key) == false:
			_splashed += 1
		_was_wet[key] = wet_b[key]
	_compare_state("footstep state", (a["steps"] as GSAudioFootsteps)._bodies, (b["steps"] as GSAudioFootsteps)._bodies,
		["last", "travelled", "air", "grounded"])
	for node in ["slide", "surf"]:
		(b[node] as GSAudioSlide).native_sync()
		_compare_state(node + " state", (a[node] as GSAudioSlide)._bodies, (b[node] as GSAudioSlide)._bodies,
			["last", "on", "handle", "surface"])
	# Every voice as it sounds now: level, pitch and position after the loops were shaped and moved.
	if sa._playing != sb._playing:
		_diff("voices", "%s against %s" % [sa._playing, sb._playing])


func _compare_state(what: String, da: Dictionary, db: Dictionary, fields: Array) -> void:
	if da.size() != db.size():
		_diff(what, "%d bodies against %d" % [da.size(), db.size()])
		return
	for key: Variant in da:
		if not db.has(key):
			_diff(what, "a body only the script tracks")
			return
		var sa: Dictionary = da[key]
		var sb: Dictionary = db[key]
		for f: String in fields:
			if sa.has(f) != sb.has(f) or (sa.has(f) and not _same(sa[f], sb[f])):
				_diff(what, "%s: %s against %s" % [f, sa.get(f), sb.get(f)])


func _report_run() -> void:
	for what in ["signals", "plays", "footstep state", "water state", "slide state", "surf state", "voices"]:
		_check(not _diffs.has(what), "%s equal after every tick %s" % [what, _diffs.get(what, "")])
	_check(int(_counts["step"]) > 50 and int(_counts["slide"]) > 20 and int(_counts["surf"]) > 2,
		"over a run that steps, slides and surfs (%d steps, %d slide and %d surf starts and stops, %d plays)" % [
			_counts["step"], _counts["slide"], _counts["surf"], _counts["play"]])
	var steps_b: GSAudioFootsteps = _rigs[1]["steps"]
	var slide_b: GSAudioSlide = _rigs[1]["slide"]
	var rules_b: GSAudioSurfRules = _rigs[1]["rules"]
	_check(steps_b._native != null and slide_b._native != null and rules_b._native != null,
		"and rig B really ran natively (footsteps, slide and surf probe)")
	_check((_rigs[0]["steps"] as GSAudioFootsteps)._native == null and (_rigs[0]["rules"] as GSAudioSurfRules)._native == null,
		"while rig A never did")
	_check(slide_b._native_shapes == 1 and (_rigs[1]["surf"] as GSAudioSlide)._native_shapes == 1,
		"and rig B's loops were shaped natively")
	if ClassDB.class_has_method(GSAudioFootsteps.NATIVE_CLASS, &"splash_tick"):
		_check(steps_b._native_splash and _splashed > 5, "and bodies splashed natively (%d went in)" % _splashed)
	_check_own_curve()
	for k in 3:
		_line("   time  %s: script %s, native %s us/tick (%d bodies)" % [
			["footsteps", "slide", "surf"][k], _spread(_usec[0][k]), _spread(_usec[1][k]), BODIES])
	_section("is_surfing asked directly, %d bodies over %d frames of random rules" % [PROBES, PROBE_FRAMES])
	for k in PROBES:
		var p: Node3D = CharacterBody3D.new() if k % 2 == 0 else Node3D.new()
		if k % 2 == 0:
			var s := CollisionShape3D.new()
			s.shape = SphereShape3D.new()
			p.add_child(s)
		add_child(p)
		_probes.append(p)


## A game's own loudness curve: the gate stays native and the level comes from the game's `_shape`.
class HalfSlide extends GSAudioSlide:
	var asked: int = 0
	func _shape(_speed: float, _loudness: float) -> Vector2:
		asked += 1
		return Vector2(0.5, 1.25)


class LowRules extends GSAudioSurfRules:
	func shape(_speed: float) -> Vector2:
		return Vector2(0.5, 0.5)


func _check_own_curve() -> void:
	var m := _manager_for_rig()
	var body := Node3D.new()
	add_child(body)
	var slide := HalfSlide.new()
	var surf := GSAudioSurf.new()
	surf.rules = LowRules.new()
	var pitches: Array[float] = []
	for n: GSAudioSlide in [slide, surf]:
		n.manager = m
		n.reach = 0.0
		add_child(n)
		n.set_physics_process(false)
		n.track(body, func() -> bool: return true)
		for k in 3:
			body.global_position.x += 0.1
			n._physics_process(1.0 / 60.0)
		var voice: Dictionary = (m.sink as GSAudioSinkNull)._playing.get(int(n._bodies[body]["handle"]), {})
		pitches.append(float(voice.get("pitch", 0.0)))
	_check(slide._native_owns and slide.asked == 3 and surf._native_owns and surf._native_shapes == 0,
		"a subclass's _shape and the rules' own shape are asked with the native gate on")
	_check(pitches[0] > pitches[1] * 2.0, "and their pitches are what plays %s" % [pitches])
	for n: Node in [slide, surf, body]:
		n.free()


func _probe_round() -> void:
	var probe: float = [0.3, 1.2, 2.5, 6.0][_rng.randi() % 4]
	var lo: float = [0.02, 0.0, 0.3, -1.0][_rng.randi() % 4]
	var hi: float = [0.707, 0.95, 0.5, 1.0][_rng.randi() % 4]
	var mask: int = [0xFFFFFFFF, 1, 2, 0][_rng.randi() % 4]
	for k in _probes.size():
		var p := _probes[k]
		if k % 3 == 0:
			# Just above the 50 degree ramp (centre 52, 5; half-thickness 0.25), surfing or not by the rules.
			var x := _rng.randf_range(46.0, 58.0)
			p.global_position = Vector3(x, 5.0 + (x - 52.0) * tan(deg_to_rad(50.0)) + 0.39 + _rng.randf_range(0.0, 1.5),
				_rng.randf_range(-14, 14))
		else:
			p.global_position = Vector3(_rng.randf_range(-70, 70), _rng.randf_range(-1, 14), _rng.randf_range(-60, 60))
	var order: Array = range(_probes.size())
	for k in order.size():
		order.append(order[_rng.randi() % order.size()])  # some asked twice: the frame cache
	for r in 2:
		var rules: GSAudioSurfRules = _rigs[r]["rules"]
		rules.probe = probe
		rules.min_normal_y = lo
		rules.max_normal_y = hi
		rules.mask = mask
		var out: Array = _probe_answers[r]
		for k: int in order:
			out.append(rules.is_surfing(_probes[k]))


func _report_probes() -> void:
	var a: Array = _probe_answers[0]
	var b: Array = _probe_answers[1]
	var first := -1
	var yes := 0
	for k in mini(a.size(), b.size()):
		if a[k] != b[k] and first < 0:
			first = k
		if a[k]:
			yes += 1
	_check(a.size() == b.size() and first < 0, "every answer equal (%d asked, first difference %d)" % [a.size(), first])
	_check(yes > 10 and yes < a.size() - 10, "and both answers occur (%d surfing of %d)" % [yes, a.size()])


## The median, the mean and the worst tick with its place: one stall (a first load) moves the mean alone.
func _spread(times: Array) -> String:
	var sorted := times.duplicate()
	sorted.sort()
	var sum := 0
	for t: int in times:
		sum += t
	var worst: int = sorted[-1]
	return "p50 %d mean %.1f max %d at %d" % [sorted[times.size() / 2], float(sum) / times.size(), worst, times.find(worst)]

extends "selftest_ambience.gd"

## The footstep, water and gear sections of audio_selftest.gd.


# Section 11

func _test_footsteps() -> void:
	_section("A step is distance travelled, and slow is silent")

	var cat := GSAudioCatalogue.new()
	GSAudioStock.add_to(cat)
	var m := _manager(cat, 32)
	var sink := m.sink as GSAudioSinkNull
	var steps := GSAudioFootsteps.new()
	steps.manager = m
	steps.default_surface = &"grass"
	add_child(steps)
	steps.set_physics_process(false)

	var body := Node3D.new()
	add_child(body)
	var on_ground := [true]
	steps.track(body, {"grounded": func() -> bool: return on_ground[0]})
	var heard: Array = []
	steps.stepped.connect(func(_b: Node3D, s: StringName, l: float) -> void: heard.append([s, l]))

	# Walking at 4 m/s for 3 s on a map whose ground says nothing: grass.
	for i in 180:
		body.global_position += Vector3(4.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	var walked := heard.size()
	_check(walked >= 5 and walked <= 9, "twelve metres at a walk is about six steps (%d)" % walked)
	_check(sink.count_of(&"footstep_grass") + sink.count_of(&"footstep_grass_run") == walked, "each one a grass step, on the map's ground")

	heard.clear()
	for i in 180:
		body.global_position += Vector3(1.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(heard.is_empty(), "creeping at 1 m/s makes no sound at all")

	heard.clear()
	for i in 60:
		body.global_position += Vector3(8.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(
		not heard.is_empty() and is_equal_approx(float(heard[0][1]), 1.0),
		"a run is full loudness"
	)

	heard.clear()
	on_ground[0] = false
	for i in 30:
		body.global_position += Vector3(4.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(heard.is_empty(), "nothing in the air")
	on_ground[0] = true
	steps._physics_process(1.0 / 60.0)
	_check(heard.size() == 1 and is_equal_approx(float(heard[0][1]), 1.0), "and a landing is one full step")

	heard.clear()
	body.global_position += Vector3(50, 0, 0)
	steps._physics_process(1.0 / 60.0)
	_check(heard.is_empty(), "a teleport is not a walk")

	_footsteps_hear_distance(steps, body, m, heard)
	_footsteps_water(steps, body, sink, heard)

	_check_surface_lookup(steps, body)
	_footsteps_gear(steps, body, m)
	body.queue_free()
	steps.queue_free()
	m.queue_free()


## Past hear_distance a body is neither stepped nor asked for its ground, and steps again once the listener comes near.
func _footsteps_hear_distance(steps: GSAudioFootsteps, body: Node3D, m: GSAudioManager, heard: Array) -> void:
	# The body is some 70 m from a listener at the origin by now.
	heard.clear()
	var asked := [0]
	steps.track(body, {"grounded": func() -> bool:
		asked[0] += 1
		return true})
	steps.hear_distance = 36.0
	for i in 120:
		body.global_position += Vector3(4.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(heard.is_empty() and asked[0] == 0, "past hear_distance a body is not stepped, nor its ground asked (%d steps, %d asks)" % [heard.size(), asked[0]])
	m.listener_position = body.global_position + Vector3(10, 0, 0)
	for i in 120:
		body.global_position += Vector3(4.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(heard.size() >= 3 and heard.size() <= 6, "and steps again once the listener is near (%d)" % heard.size())
	m.listener_position = Vector3.ZERO
	steps.hear_distance = 0.0

## In a map's water a step is a wading step, and going in splashes once.
func _footsteps_water(steps: GSAudioFootsteps, body: Node3D, sink: GSAudioSinkNull, heard: Array) -> void:
	steps.track(body, {"grounded": func() -> bool: return true})
	var at := body.global_position
	steps.water.append(AABB(at + Vector3(20, -2, -5), Vector3(200, 2.5, 10)))
	steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"splash") == 0 and not steps.in_water(at), "dry outside the water")
	body.global_position = at + Vector3(25, 0, 0)
	steps.manager.listener_position = body.global_position
	steps._physics_process(1.0 / 60.0)
	steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"splash") == 1, "going in splashes once (%d)" % sink.count_of(&"splash"))
	heard.clear()
	steps._physics_process(1.0 / 60.0)
	for i in 120:
		body.global_position += Vector3(4.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(not heard.is_empty() and heard.all(func(h: Array) -> bool: return h[0] == &"water"), "a step in it is a water step (%d)" % heard.size())
	_check(sink.count_of(&"footstep_water") + sink.count_of(&"footstep_water_run") == heard.size(), "and plays the wading sound")
	steps.water.clear()
	steps.manager.listener_position = Vector3.ZERO
	body.global_position = at


## Walk, run and landing sounds, the gear layer, surface words and the one-call wiring.
func _footsteps_gear(steps: GSAudioFootsteps, body: Node3D, m: GSAudioManager) -> void:
	for word: String in ["solidmetal", "metalgrate", "Vent_Floor01", "woodpanel", "mudslipperywater", "ceiling_tile"]:
		var want: StringName = {
			"solidmetal": &"metal", "metalgrate": &"grate", "Vent_Floor01": &"grate", "woodpanel": &"wood",
			"mudslipperywater": &"mud", "ceiling_tile": &"tile"}[word]
		_check(GSAudioStock.surface_of(word) == want, "%s is %s (%s)" % [word, want, GSAudioStock.surface_of(word)])
	for pair: Array in [["zz_lmg", "heavy"], ["machine_pistol", "pistol"], ["battle_rifle", "rifle"], ["zz_knife", "melee"], ["frag", ""]]:
		var got := GSAudioStock.gear_of_weapon(StringName(pair[0]))
		_check(got == StringName(pair[1]), "%s is carried as '%s' ('%s')" % [pair[0], pair[1], got])
	var sink := m.sink as GSAudioSinkNull
	var on := [true]
	steps.default_surface = &"sand"
	steps.track(body, {"grounded": func() -> bool: return on[0]})
	steps.set_gear(body, &"rifle")
	steps.local_body = null
	m.listener_position = body.global_position
	for id: StringName in m.catalogue.ids():
		m.catalogue.find(id).cooldown_ms = 0
	steps._physics_process(1.0 / 60.0)
	var walk := sink.count_of(&"footstep_sand")
	var run := sink.count_of(&"footstep_sand_run")
	var gear := sink.count_of(&"gear_rifle")
	for i in 90:
		body.global_position += Vector3(2.5 / 60.0, 0, 0)
		m.listener_position = body.global_position
		steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"footstep_sand") > walk and sink.count_of(&"footstep_sand_run") == run, "a walk plays walk steps")
	_check(sink.count_of(&"gear_rifle") == gear, "and the gear the body carries stays quiet on a walk")
	for i in 90:
		body.global_position += Vector3(7.0 / 60.0, 0, 0)
		m.listener_position = body.global_position
		steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"footstep_sand_run") > run, "a run plays run steps")
	_check(sink.count_of(&"gear_rifle") > gear, "and rattles the gear on some of them")
	on[0] = false
	for i in 30:
		steps._physics_process(1.0 / 60.0)
	on[0] = true
	steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"land_sand") == 1, "a landing plays the surface's landing")

	gear = sink.count_of(&"gear_rifle")
	m.listener_position = body.global_position + Vector3(steps.gear_distance + 5.0, 0, 0)
	for i in 90:
		body.global_position -= Vector3(7.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"gear_rifle") == gear, "another body's gear is not heard far off")
	steps.local_body = body
	var own := sink.count_of(&"gear_rifle_own")
	for i in 90:
		body.global_position += Vector3(7.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"gear_rifle_own") > own, "the player's own gear is")
	steps.set_gear(body, &"none")
	own = sink.count_of(&"gear_rifle_own")
	for i in 90:
		body.global_position += Vector3(7.0 / 60.0, 0, 0)
		steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"gear_rifle_own") == own, "none is silent")
	steps.manager.stop_all()
	steps.gear_of = func(_who: Node3D) -> StringName: return &"melee"
	for i in 90:
		body.global_position += Vector3(7.0 / 60.0, 0, 0)
		m.listener_position = body.global_position
		steps._physics_process(1.0 / 60.0)
	_check(sink.count_of(&"gear_melee_own") > 0, "gear_of answers over the set class")
	steps.gear_of = Callable()
	steps.local_body = null
	steps.default_surface = &"grass"
	m.listener_position = Vector3.ZERO

	var wired := _manager(GSAudioCatalogue.new(), 8)
	var made := GSAudioFootsteps.attach(self, wired, body, &"dirt")
	_check(made.is_tracking(body) and made.local_body == body and made.default_gear == &"light" and made.default_surface == &"dirt",
		"attach tracks the player with light gear on the map's ground")
	_check(wired.catalogue.has(&"footstep_dirt_run") and wired.catalogue.has(&"gear_light_own"), "and brings the stock sounds")
	made.queue_free()
	wired.queue_free()


## Surface lookup and track()/keep() bookkeeping, split out of _test_footsteps.
func _check_surface_lookup(steps: GSAudioFootsteps, body: Node3D) -> void:
	var floor := StaticBody3D.new()
	floor.name = "Ground"
	floor.set_meta(&"surface", "plank")
	var tile := Node3D.new()
	tile.name = "KitchenTiles"
	tile.add_to_group(&"surface_tile")
	var child := StaticBody3D.new()
	child.name = "Slab"
	tile.add_child(child)
	var box := CollisionShape3D.new()
	box.shape = BoxShape3D.new()
	box.set_meta(&"surface", "parquet")
	floor.add_child(box)
	add_child(floor)
	add_child(tile)
	_check(GSAudioFootsteps.surface_of_collider(floor) == &"wood", "a collider's surface meta names it")
	var fps_floor := StaticBody3D.new()
	fps_floor.name = "Box"
	fps_floor.set_meta(&"gs_fps_surface", &"ice")
	_check(GSAudioFootsteps.surface_of_collider(fps_floor) == &"snow", "so does gs-player-controller's gs_fps_surface")
	fps_floor.free()
	_check(GSAudioFootsteps.surface_of_collider(child) == &"tile", "a parent's surface group does too")
	_check(
		GSAudioFootsteps.surface_of_collider(floor, 0) == &"wood" and GSAudioStock.surface_of("sidewalk") == &"concrete",
		"and the hit shape's own meta comes first, for a body built of many boxes"
	)
	steps.track(floor, {"surface": &"metal"})
	_check(steps.tracked_count() == 2, "any number of bodies, each with its own options")
	steps.untrack(floor)
	steps.keep([body, floor])
	steps.keep([floor])
	_check(steps.is_tracking(floor) and not steps.is_tracking(body), "keep() tracks exactly the bodies it is handed")
	_check(steps._follows([floor]) and not steps._follows([body]),
		"a frame handing the same bodies again is seen as unchanged, and one swapped body is not")
	steps.keep([body])
	_check(steps.is_tracking(body) and not steps.is_tracking(floor), "keep() still swaps a body when the count stays the same")

	floor.queue_free()
	tile.queue_free()

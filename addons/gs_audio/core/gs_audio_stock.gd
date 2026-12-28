class_name GSAudioStock
extends RefCounted

## The family's stock footsteps and ambience beds, as [GSAudioDef]s a game adds to its own
## catalogue. Files in [code]stock/[/code] beside this addon, every one CC0 (stock/CREDITS.md). The steps and gear are cut from field
## recordings by tools/make_footsteps.py.
##
## [codeblock]
## GSAudioStock.add_to(catalogue)          # skips any id the game already defines
## [/codeblock]
##
## [b]Why an addon that "ships no audio" ships these.[/b] The rule is about the catalogue: a
## def names a path and never holds a stream, and that still holds. Footsteps and beds are
## the same files in every game, and a vendored copy per game is a level to fix per game. A game that wants its own defines the same id first and wins.

const FOOTSTEP_PREFIX := "footstep_"
const SLIDE_PREFIX := "slide_"

## The quiet glide of a body surfing a ramp (`stock/surf/`), in place of footsteps and landings.
const SURF_GLIDE_ID := &"surf_glide"

## The flashlight's switch click pair (`stock/flashlight/`).
const FLASHLIGHT_IDS: Array[StringName] = [&"flashlight_on", &"flashlight_off"]

## The landing thumps, light to hard (`stock/landing/`); see [method landing_id].
const LANDING_IDS: Array[StringName] = [&"landing_light", &"landing_medium", &"landing_hard"]

## Water: a wading step at a walk and at a run, and a body going in, in `stock/water/`. A game gives
## [GSAudioFootsteps] the volumes; a collider or material named water wades too.
const WATER_STEP_ID := &"footstep_water"
const WATER_RUN_ID := &"footstep_water_run"
const SPLASH_ID := &"splash"
const WATER_IDS: Array[StringName] = [WATER_STEP_ID, WATER_RUN_ID, SPLASH_ID]

## Canonical dry surfaces, each with walk, run and landing sounds.
const SURFACES: Array[StringName] = [
	&"concrete", &"wood", &"metal", &"grate", &"dirt", &"gravel",
	&"sand", &"grass", &"mud", &"snow", &"carpet", &"tile",
]

## The gear a body carries, each a rustle played with its step (`stock/gear/`). A game may define its own
## `gear_<name>` and `gear_<name>_own` defs for more.
const GEAR_CLASSES: Array[StringName] = [&"light", &"tactical", &"rifle", &"pistol", &"heavy", &"melee"]
## Class to [other bodies' id, the local player's id].
const GEAR_IDS := {
	&"light": [&"gear_light", &"gear_light_own"], &"tactical": [&"gear_tactical", &"gear_tactical_own"],
	&"rifle": [&"gear_rifle", &"gear_rifle_own"], &"pistol": [&"gear_pistol", &"gear_pistol_own"],
	&"heavy": [&"gear_heavy", &"gear_heavy_own"], &"melee": [&"gear_melee", &"gear_melee_own"],
}

## Words a map, a material, a texture path or an imported `$surfaceprop` is likely to use, folded onto a surface
## that has files. In priority order: the first word a longer name contains wins.
const ALIASES := {
	"water": &"water", "slosh": &"water", "wade": &"water",
	"grate": &"grate", "grating": &"grate", "chainlink": &"grate", "vent": &"grate", "duct": &"grate",
	"catwalk": &"grate",
	"sandstone": &"concrete",
	"snow": &"snow", "ice": &"snow",
	"carpet": &"carpet", "rug": &"carpet", "fabric": &"carpet", "cloth": &"carpet", "foam": &"carpet",
	"rubber": &"carpet", "linoleum": &"carpet", "mattress": &"carpet", "mat": &"carpet",
	"gravel": &"gravel", "pebble": &"gravel",
	"sand": &"sand",
	"mud": &"mud", "muck": &"mud", "slime": &"mud",
	"dirt": &"dirt", "earth": &"dirt", "soil": &"dirt",
	"grass": &"grass", "lawn": &"grass", "turf": &"grass", "leaves": &"grass", "foliage": &"grass",
	"moss": &"grass", "field": &"grass",
	"wood": &"wood", "plank": &"wood", "floorboard": &"wood", "parquet": &"wood", "deck": &"wood",
	"gym": &"wood", "stage": &"wood", "cardboard": &"wood",
	"metal": &"metal", "steel": &"metal", "iron": &"metal", "tin": &"metal", "computer": &"metal",
	"tile": &"tile", "ceramic": &"tile", "porcelain": &"tile", "glass": &"tile", "marble": &"tile",
	"concrete": &"concrete", "stone": &"concrete", "rock": &"concrete", "asphalt": &"concrete",
	"road": &"concrete", "brick": &"concrete", "cement": &"concrete", "pavement": &"concrete",
	"sidewalk": &"concrete", "kerb": &"concrete", "curb": &"concrete", "roof": &"concrete",
	"plaster": &"concrete",
}

# Short words that sit inside unrelated ones: these name a surface only as a word of their own, or as its start.
const _WHOLE_WORDS: Array[String] = ["mat", "tin", "rug", "gym", "water", "wade", "slosh"]
const _WORD_STARTS: Array[String] = ["ice", "vent", "duct", "mud"]

# Surfaces with no slide loop of their own.
const _SLIDE_AS := {
	&"grate": &"metal", &"dirt": &"grass", &"gravel": &"grass", &"sand": &"grass", &"mud": &"grass",
	&"tile": &"concrete", &"water": &"generic",
}
const _SLIDE_SURFACES: Array[StringName] = [&"concrete", &"wood", &"grass", &"snow", &"carpet", &"metal"]

## Ambience beds, each a seamless 32 s loop at -24 LUFS.
const BEDS: Array[StringName] = [
	&"amb_wind", &"amb_outdoor", &"amb_night", &"amb_city", &"amb_indoor",
	&"amb_eerie", &"amb_industrial", &"amb_cave", &"amb_rain",
]

# The files are level-matched and sit 5 dB under the mix (owner: steps were too loud); these keep a soft floor softer and a ringing one from cutting through.
const _FOOTSTEP_GAIN := {
	&"concrete": -7.0, &"wood": -7.0, &"metal": -8.0, &"grate": -7.0, &"dirt": -7.0, &"gravel": -7.0,
	&"sand": -8.0, &"grass": -8.0, &"mud": -7.0, &"snow": -7.0, &"carpet": -9.0, &"tile": -7.0,
}


## Folders (each laid out like `stock/`) the beds and the stock mood set are looked for in when this build lacks them.
## The client shell leaves `stock/ambience` and `stock/moods` out of its pck; a host adds the mounted audio pack's folder here.
static var fallback_roots: PackedStringArray = PackedStringArray()

## When set, [method directory] answers this instead: a suite stands in for a shell that lacks the stock files.
static var directory_override := ""


## [param rel] under `stock/`: here when this build carries it, else the first of [member fallback_roots] that does,
## else here (so a missing file fails at its own path). A `.ogg` counts as present by its import remap.
static func resolve(rel: String) -> String:
	var here := directory().path_join(rel)
	if _present(here) or fallback_roots.is_empty():
		return here
	for r in fallback_roots:
		var cand := r.trim_suffix("/").path_join(rel)
		if _present(cand):
			return cand
	return here


## True when [param rel] under stock/ exists here or in a fallback root.
static func has(rel: String) -> bool:
	return _present(resolve(rel))


## Logs, once per [param rel], that a stock file is in neither this build nor any fallback root: the sound is then silent.
static func warn_if_missing(rel: String) -> void:
	if has(rel) or _warned.has(rel):
		return
	_warned[rel] = true
	GSLog.warn("gs_audio", "stock sound missing: not in this build nor in fallback_roots", {"file": rel, "roots": fallback_roots.size()})


static var _warned := {}


static func _present(path: String) -> bool:
	return ResourceLoader.exists(path) or FileAccess.file_exists(path)


## Where the files are, found from this script so a delivered pack mounted under another
## root still finds them.
static func directory() -> String:
	if not directory_override.is_empty():
		return directory_override
	var here: String = (GSAudioStock as Script).resource_path
	return here.get_base_dir().get_base_dir().path_join("stock")


## The stock mood set for [GSAmbience] (`moods.json` and its files, CC0, `moods/CREDITS.md`).
static func moods_directory() -> String:
	return resolve("moods/moods.json").get_base_dir()


## Answers by name, so the per-step collider lookup stops rescanning every alias.
static var _surface_memo: Dictionary = {}


## A surface name from anything: a canonical one, an alias, or a longer name containing one
## ("Floor_Wood_02", "snowbank", "metal/metalgrate013a"). `water` for water. Empty when nothing matches.
static func surface_of(name: String) -> StringName:
	var hit: Variant = _surface_memo.get(name)
	if hit != null:
		return hit
	var found := _surface_scan(name)
	if _surface_memo.size() >= 4096:
		_surface_memo.clear()
	_surface_memo[name] = found
	return found


static func _surface_scan(name: String) -> StringName:
	var low := name.to_lower()
	if low.is_empty():
		return &""
	if ALIASES.has(low):
		return ALIASES[low]
	var words := _words(name)
	for k: String in ALIASES:
		if not low.contains(k):
			continue
		if _WHOLE_WORDS.has(k):
			if words.has(k):
				return ALIASES[k]
		elif _WORD_STARTS.has(k):
			for w in words:
				if w.begins_with(k):
					return ALIASES[k]
		else:
			return ALIASES[k]
	return &""


# "Metal/IceFloor_02" as ["metal", "ice", "floor"].
static func _words(name: String) -> PackedStringArray:
	var snake := name.to_snake_case()
	var spaced := ""
	for i in snake.length():
		var c := snake[i]
		spaced += c if c >= "a" and c <= "z" else " "
	return spaced.split(" ", false)


## The sound id for a surface at a walk; an unknown one walks on concrete.
static func footstep_id(surface: StringName) -> StringName:
	var s := surface_of(String(surface))
	return StringName(FOOTSTEP_PREFIX + String(s if s != &"" else &"concrete"))


## The slide loop for a surface; anything without its own is the generic ground scrape.
static func slide_id(surface: StringName) -> StringName:
	var s := surface_of(String(surface))
	s = _SLIDE_AS.get(s, s)
	return StringName(SLIDE_PREFIX + String(s if s != &"" else &"generic"))


## One looping def per surface plus `slide_generic` (CC0 scrapes, `stock/CREDITS.md`).
static func slide_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	var dir := directory().path_join("slides")
	var names: Array[StringName] = [&"generic"]
	names.append_array(_SLIDE_SURFACES)
	for s in names:
		var d := GSAudioDef.new()
		d.id = StringName(SLIDE_PREFIX + String(s))
		d.path = dir.path_join("slide_%s.ogg" % s)
		d.kind = GSAudioDef.Kind.POSITIONAL_3D
		d.bus = &"SFX"
		d.looping = true
		d.gain_db = 0.0
		d.priority = 25
		d.max_concurrent = 6
		d.unit_size = 3.0
		d.max_distance = 30.0
		d.tags = [&"slide"]
		out.append(d)
	return out


## The surf glide loop: quiet, positional, looping.
static func surf_defs() -> Array[GSAudioDef]:
	var d := GSAudioDef.new()
	d.id = SURF_GLIDE_ID
	d.path = directory().path_join("surf").path_join("surf_glide.ogg")
	d.kind = GSAudioDef.Kind.POSITIONAL_3D
	d.bus = &"SFX"
	d.looping = true
	d.gain_db = 0.0
	d.priority = 25
	d.max_concurrent = 6
	d.unit_size = 3.0
	d.max_distance = 30.0
	d.tags = [&"surf"]
	return [d]


## Per surface: `footstep_<s>` (walk), `footstep_<s>_run` and `land_<s>`.
static func footstep_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	var dir := directory().path_join("footsteps")
	for s in SURFACES:
		var gain := float(_FOOTSTEP_GAIN[s])
		for run: bool in [false, true]:
			var suffix := "_run" if run else ""
			# Low priority: a footstep is the first thing a full pool gives up, and a gunshot never loses to
			# one. Heard across a room and a little more: steps are information in a hiding game.
			var d := _varied(StringName(FOOTSTEP_PREFIX + String(s) + suffix),
				dir.path_join("footstep_%s%s" % [s, suffix]), 6, gain, 22 if run else 20, 8, &"footstep")
			d.pitch_min = 0.92 # two feet, never the same strike twice
			d.pitch_max = 1.08
			out.append(d)
		var land := _varied(StringName("land_%s" % s), directory().path_join("landing").path_join("land_%s" % s),
			3, -7.0, 30, 4, &"landing")
		land.pitch_min = 0.95
		land.pitch_max = 1.05
		out.append(land)
	return out


# A 3D def over `<stem>_0..<count-1>.ogg`.
static func _varied(
	id: StringName, stem: String, count: int, gain_db: float, priority: int, concurrent: int, tag: StringName
) -> GSAudioDef:
	var d := GSAudioDef.new()
	d.id = id
	d.kind = GSAudioDef.Kind.POSITIONAL_3D
	d.bus = &"SFX"
	var variants := PackedStringArray()
	for i in count:
		variants.append("%s_%d.ogg" % [stem, i])
	d.path = variants[0]
	d.variants = variants
	d.gain_db = gain_db
	d.priority = priority
	d.max_concurrent = concurrent
	d.unit_size = 3.0
	d.max_distance = 32.0
	d.tags = [tag]
	return d


## A surface's walk, run and landing ids; a catalogue without the run or landing def gets the walk step there.
static func surface_ids(surface: StringName, catalogue: GSAudioCatalogue) -> Array[StringName]:
	var walk := footstep_id(surface)
	var word := String(walk).trim_prefix(FOOTSTEP_PREFIX)
	var run := StringName("%s_run" % walk)
	var land := run if word == "water" else StringName("land_%s" % word)
	var ids: Array[StringName] = [walk, run, land]
	if catalogue != null:
		if not catalogue.has(run):
			ids[1] = walk
		if not catalogue.has(land):
			ids[2] = walk
	return ids


## A gear class's ids for another body and for the local one; a game's own class is gear_<class> and gear_<class>_own.
static func gear_ids(kind: StringName) -> Array[StringName]:
	var ids: Array[StringName] = [StringName("gear_%s" % kind), StringName("gear_%s_own" % kind)]
	return ids


# Words of a weapon id that name its gear class; "rifle" covers everything slung.
const _WEAPON_GEAR := {
	&"melee": "knife axe dagger hammer hatchet mallet pickaxe shiv spade shovel fists bat crowbar machete sword katana melee",
	&"pistol": "pistol revolver derringer deagle glock usp sidearm",
	&"heavy": "lmg minigun launcher m79 m249 rocket",
	&"rifle": "rifle carbine bullpup smg shotgun spas sniper marksman dmr m4 m4a1 ak ak47 vss awp mp5 p90 ump45 mac10 famas galil aug scout m3 xm1014 beamer",
}


## The gear class a weapon id is carried as (`zz_lmg` is heavy), or empty when its words name none, which
## [member GSAudioFootsteps.gear_of] reads as "the body's usual gear".
static func gear_of_weapon(id: StringName) -> StringName:
	var words := String(id).to_lower().split("_", false)
	for kind: StringName in _WEAPON_GEAR:
		var known: PackedStringArray = String(_WEAPON_GEAR[kind]).split(" ")
		for word in words:
			if known.has(word):
				return kind
	return &""


## Per gear class: `gear_<c>` for other bodies (short range, first to be given up, a few at once) and
## `gear_<c>_own` for the local player (never culled). Both about 10 dB under a step.
static func gear_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	var dir := directory().path_join("gear")
	for c in GEAR_CLASSES:
		var ids: Array = GEAR_IDS[c]
		for own: bool in [false, true]:
			var d := _varied(ids[1 if own else 0], dir.path_join("gear_%s" % c), 6, -10.0,
				35 if own else 10, 2 if own else 3, &"gear")
			d.pitch_min = 0.93
			d.pitch_max = 1.07
			d.unit_size = 2.0
			d.max_distance = 0.0 if own else 12.0
			out.append(d)
	return out


## The flashlight's switch clicks: 3D at the player, quieter than a footstep so a
## neighbour hears them and a room away does not.
static func flashlight_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	var dir := directory().path_join("flashlight")
	for s: StringName in FLASHLIGHT_IDS:
		var d := GSAudioDef.new()
		d.id = s
		d.path = dir.path_join(String(s) + ".ogg")
		d.kind = GSAudioDef.Kind.POSITIONAL_3D
		d.bus = &"SFX"
		d.gain_db = -9.0
		d.pitch_min = 0.96
		d.pitch_max = 1.04
		d.priority = 20
		d.max_concurrent = 4
		d.unit_size = 2.0
		d.max_distance = 18.0
		d.tags = [&"flashlight"]
		out.append(d)
	return out


## The landing thumps: 3D at the player, mild, a neighbour hears a hard one.
static func landing_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	var dir := directory().path_join("landing")
	for s: StringName in LANDING_IDS:
		var d := GSAudioDef.new()
		d.id = s
		d.path = dir.path_join(String(s) + ".ogg")
		d.kind = GSAudioDef.Kind.POSITIONAL_3D
		d.bus = &"SFX"
		d.gain_db = -8.0
		d.pitch_min = 0.95
		d.pitch_max = 1.05
		d.priority = 30
		d.max_concurrent = 4
		d.unit_size = 3.0
		d.max_distance = 28.0
		d.tags = [&"landing"]
		out.append(d)
	return out


## The wading steps and the splash: 3D at the body, heard about as far as a footstep and a landing.
static func water_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	var dir := directory().path_join("water")
	for s: StringName in WATER_IDS:
		var step := s != SPLASH_ID
		var d := _varied(s, dir.path_join(String(s)), 6 if step else 2, -3.0 if step else -5.0,
			20 if step else 30, 8 if step else 4, &"footstep" if step else &"splash")
		d.pitch_min = 0.93
		d.pitch_max = 1.07
		out.append(d)
	return out


## Which landing thump a landing at [param impact] m/s downward plays.
static func landing_id(impact: float) -> StringName:
	if impact >= 14.0:
		return &"landing_hard"
	if impact >= 8.0:
		return &"landing_medium"
	return &"landing_light"


static func ambience_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	for b in BEDS:
		var d := GSAudioDef.new()
		d.id = b
		d.path = resolve("ambience/%s.ogg" % b)
		d.kind = GSAudioDef.Kind.FLAT
		d.bus = &"Ambience"
		d.looping = true
		# A bed is never stolen: a silent stretch where the world was is worse than one
		# missing gunshot. Two at once is a crossfade.
		d.priority = 95
		d.max_concurrent = 2
		d.max_distance = 0.0
		d.tags = [&"ambience"]
		out.append(d)
	return out


## Every id [method add_to] installs (footsteps, beds, then the weapon sounds unless
## [param weapons] is false): for a game whose suite asserts its id list is whole.
static func ids(weapons: bool = true) -> Array[StringName]:
	var out: Array[StringName] = []
	for d in footstep_defs() + gear_defs() + slide_defs():
		out.append(d.id)
	out.append(SURF_GLIDE_ID)
	out.append_array(BEDS)
	out.append_array(FLASHLIGHT_IDS)
	out.append_array(LANDING_IDS)
	out.append_array(WATER_IDS)
	if weapons:
		for sound: StringName in GSAudioWeaponStock.COUNTS:
			out.append(GSAudioWeaponStock.id_of(sound))
	return out


## Adds every stock def whose id the catalogue does not already have, the weapon sounds
## ([GSAudioWeaponStock]) included unless [param weapons] is false, so every game that
## takes the stock has them. A surface whose step the game defines gets no stock run or landing
## beside it. Returns how many.
static func add_to(catalogue: GSAudioCatalogue, weapons: bool = true) -> int:
	var added := GSAudioWeaponStock.add_to(catalogue) if weapons else 0
	var own := {}
	for s in SURFACES:
		var walk := StringName(FOOTSTEP_PREFIX + String(s))
		if catalogue.has(walk) and not catalogue.find(walk).path.begins_with(directory()):
			own[StringName(FOOTSTEP_PREFIX + String(s) + "_run")] = true
			own[StringName("land_%s" % s)] = true
	for d in footstep_defs() + gear_defs() + slide_defs() + surf_defs() + ambience_defs() + flashlight_defs() + landing_defs() + water_defs():
		if catalogue.has(d.id) or own.has(d.id):
			continue
		catalogue.add(d)
		added += 1
	return added

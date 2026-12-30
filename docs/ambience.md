<p align="right"><a href="../README.md">← Back to README</a></p>

# The creepy-ambience layer (`GSAmbience`)

A mood is a named set of looping **beds** (they play together) and sparse random **one-shots** (a creak, a moan, a far door). The layer plays one mood, crossfades to the next when the game or the settings change it, and stays quiet: the default level is nominal for files normalised to a quiet bed (-30 LUFS beds, about -26 LUFS one-shots), so it is felt rather than listened to. It is separate from [`GSAudioAmbience`](loudness.md), the per-map bed and indoor zones; use either or both.

```gdscript
var amb := GSAmbience.new()
amb.manager = audio_manager            # or leave empty: the registered GSAudioManager service
add_child(amb)
amb.add_set_dir("res://sounds/ambience")   # moods.json + files; a game ships this
amb.load_custom()                          # config.sound_dir: the owner's own set, wins by mood name
amb.set_mood(&"cave_tunnel")               # GSResult; refused for an unknown mood
amb.duck(&"fight", 0.3); amb.unduck(&"fight")   # holders, reference-counted like the manager's duck
amb.hush(&"x") / amb.pause(&"menu")        # no new one-shots / everything fades out
print(amb.describe())
```

## Settings (`GSAmbienceConfig`, a `GSConfig`)

Defaults < JSON file < environment (`GS_AMBIENCE_*`) < command line (`--ambience-*`). All are read live each step.

| Key | Default | Meaning |
| --- | --- | --- |
| `enabled` | true | off fades everything out |
| `volume` | 0.25 | linear; 0.5 is the files' own level (the factor is 2 x volume), so the default is 6 dB under it; a map document's `"ambient": {"volume": n}` multiplies it (0 to 4) |
| `frequency` | 0.5 | one-shot rate: intervals are divided by it; 0 none |
| `mood` | empty | forces a mood over the game's request (ignored if it names no mood) |
| `allowed_moods` | empty | comma list; a request outside it gives way to the default or the first allowed mood |
| `sound_dir` | empty | extra sound set; its moods replace built-in ones of the same name |
| `crossfade_seconds` | 6 | a mood change, equal power |
| `follow_indoors` | true | `set_indoors(true)` switches to `indoor_mood`; off ignores it |

## A sound set

`moods.json` beside its files (paths relative to it; `.import` markers count as present, so it works exported and from a mounted pack):

```json
{"format": 1, "moods": {"cave_tunnel": {
  "volume": 1.0,
  "beds": [{"file": "cave/drone.ogg", "volume": 0.8}],
  "oneshots": [{"files": ["cave/drip.ogg", "cave/drip2.ogg"], "interval": [20, 60],
                "volume": 0.5, "pitch": [0.9, 1.1], "distance": [4, 25]}]}}}
```

`moods.json` is exported by a preset with `export_filter="all_resources"` (checked with `--export-pack` on 4.7.2: `.json` is packed, `.txt` is not), so no `include_filter` entry is needed. With no `moods.json`, each subfolder is a mood: files named `bed*` or `loop*` are beds, the rest one-shots (30 to 90 s apart, volume 0.6). A file a mood names and the disk lacks is dropped with one WARN; a mood left empty is dropped. Each one-shot has its own timer, is placed on a circle round the listener at a random angle and `distance`, and is played through the manager (pool, cull, null sink all apply). Make beds seamless before shipping (crossfade the end into the start) and match their loudness; a loop that clicks is the first thing a player hears.

## Map to mood

`GSAmbienceMoods.vote(names, fallback)` counts keyword hits (soundscape names, ambient sound file names and stand-ins from a converted map's `sounds` block, via `names_in`) for nine moods: `open_air` (daytime breeze), `outdoor_night`, `indoor_hall`, `industrial`, `cave_tunnel`, `snow_wind`, `swamp`, `city_ruins`, `interior_horror`. A tie goes to the earlier row (horror first). A game lets its own per-map field win over the vote.

## Indoors and outdoors

A game sets `ambience.indoor_mood` (the mood to use under a roof) and calls `set_indoors(bool)`; `effective_mood` then prefers `indoor_mood` while indoors, if `GSAmbienceConfig.follow_indoors` is on and the mood is allowed, and the usual crossfade does the rest. `indoors()` and `mood_def(id)` read the state back, and `describe()` shows both. `GSAmbienceRoof` finds the roof: `step(delta, at, space)` casts one reused upward ray (`height` 8 m, every `interval` 0.25 s) and returns true when `roofed` flips; it needs 2 hits in a row to go indoors and 4 misses to leave, so a doorway or a lamp post does not flap the mood. `GSAmbienceMood.with_oneshots_of(other, name)` builds a mood that adds another's one-shots to its own.

## The director (`GSAmbienceDirector`): what every game repeats

A game adopts the layer in a few lines: the stock set (`stock/moods/`, eight moods, CC0, `moods/CREDITS.md`) loads by itself, and the director does the map to mood choice (document `"ambient"`, then `map_moods`, then `prefix_moods`, then the name vote, then `default_mood`), the `extra` merge, the roof, and the multiplication of the server's `GSAmbienceRules` (cvars `<prefix>_ambient*`, `bind_cvars`/`follow_cvars`) with the player's `ambient`, `ambient_volume` and `ambient_frequency` settings. The layer plays on the `Ambience` bus, so the master and ambience sliders and a mute reach it. See the class comment for the call sequence; game-fatal-contact and game-zombie-zone are the two users.

## The whole game audio node (`GSGameAudio`, API 26, 27)

Hide-n-seek, murder-mystery and prop-hunt each built the same client node: a `GSAudioManager` over a catalogue, footsteps, beds, the director with a flat-bed fallback, roof zones from a map document, stand-in hooks (`on_toy`, `on_body`) and one-shot helpers. `GSGameAudio` is that node; a game extends it, fills its catalogue with `make_flat_def`/`make_placed_def`/`add_rows`, calls `setup_manager`, `setup_footsteps`, `setup_beds`, `setup_moods`, and keeps only its own cues. Streams load once (`cached_stream`, misses remembered), and `play_attached` plays a sound that follows a body (a taunt) from a pool of voices, so a busy round makes no new players. A game with its own synthesised machinery (deathrun's traps, wipeout's rams) fills `GSAudioSynth.samples(seconds)`, turns it into a stream with `GSAudioSynth.wav`, and banks the streams with `bake_streams({id: stream})` (API 27), which does nothing headless. `setup_moods` with null rules keeps the director's defaults. The selftest (`examples/audio_selftest.tscn`) covers it.

```gdscript
extends GSGameAudio

func setup() -> GSResult:
	var res := setup_manager(sound_catalogue(), 24, 15.0, "hideseek audio")
	if not res.ok:
		return res
	setup_footsteps(&"concrete")
	setup_beds(&"amb_outdoor")
	setup_moods(HsAmbience.DEFAULT_MOOD, HsAmbience.make_rules(), &"amb_outdoor")
	ambient.prefix_moods = HsAmbience.PREFIX_MOODS
	var sink := godot_sink()
	if sink != null:
		sink.bank = GSAudioSynth.bank(manager.catalogue, sound_recipes())
		bake_streams(my_machinery())  # optional: id -> GSAudioSynth.wav(...) of the game's own synth
	return GSResult.success(null)
```

Attached voices are pooled: a finished one is taken off its body and kept for the next, so a taunt costs no node allocation after the first few. Streams are loaded once per path.

## Birds and a louder bed belong to the map

By default no map plays the birdsong bed (`amb_outdoor` plays as `amb_wind`) and the bed layer sits at `GSAudioAmbience.level` 0.35. A map document asks for more: `"ambient": {"mood": "swamp", "lively": true, "level": 1.5}` (forest, swamp, park), while a city or interior writes `"ambient": {"mood": "city_ruins"}` and stays quiet. A bed that follows gameplay (wind with speed, a foot-bed off the wheel) sets `GSAudioAmbience.drive` (0 to 16, default 1, a multiplier on `level` x the profile, safe every frame), never `level`; a game then expresses its old absolute level as `drive = old / GSAudioAmbience.DEFAULT_LEVEL`. Give the director its `beds` node and it forwards `level` and `lively` on every `on_map`; without the director call `set_map_profile` or `set_map_bed(id, level, lively)`.

## Measuring the ambience bus headless

`godot --headless --path . --script res://addons/gs_audio/tools/ambience_levels.gd -- [--bed-level=0.3] [--map-level=1.5] [--lively] [--detail]`, from a game's root. The headless driver mixes nothing, so the tool decodes each stock file with ffmpeg (peak and RMS) and applies the chain a voice gets: the bed layer's `level` x map level x the mixer's Ambience bus (`ambience` x `sfx` x `master`), and for a mood its bed volumes x mood volume x 2 x the server rules' volume (the game's `res://game/*_ambience.gd` `make_rules()`, else the addon defaults). One-shots are reported as their peak at the mean distance (inverse distance, unit size 8) and as a rate per minute (60 x frequency / mean gap, all sets of a mood together). It exits 1 when a layer's RMS is over -30 dBFS (13 dB under the -17 LUFS game standard) or a mood fires more than 3 one-shots a minute. A game that sets `ambience.level` in code passes it as `--bed-level`. The tool reads only the stock set; a game's own `moods.json` is not in its table.

## Leaving the stock beds and moods out of a build

The client shell leaves `stock/ambience` and `stock/moods` out of its pck and mounts them from a gs-cloud pack. `GSAudioStock.fallback_roots` lists folders laid out like `stock/`; `resolve(rel)` returns the build's own path when it carries the file and otherwise the first fallback that does. The bed defs and `moods_directory()` (so the director's `setup()`) go through it. Add the mounted pack's folder before `setup()`. `examples/stock_pack_selftest` proves it with a synthetic PCKPacker pack (25 checks). The shot stock (`stock/shots`) and weapon stock (`stock/weapons`) resolve per file the same way, so an audio pack may carry those folders too; a file in neither this build nor a root logs `stock sound missing` once (`GSAudioStock.warn_if_missing`). `GSAudioStock.directory_override` is for suites that stand in for a shell without the files.

[![Audio - GameSpice addon](https://raw.githubusercontent.com/gamespice-platform/audio/main/docs/banner.png)](https://moddingcommunity.com/a/52-gs-audio)

Game audio for Godot 4.7+ that decides what is heard, how loud, how many sounds at once, and what happens when there is no sound card. Part of the [GameSpice](https://github.com/gamespice-platform) family. It needs only [GameSpice Core](https://github.com/gamespice-platform/core).

GameSpice Audio is an MIT licensed GameSpice addon, written with Claude Code, with a headless suite you run as `res://examples/audio_selftest.tscn`. Sound in the games of [Zee's Games](https://zeesgames.com) comes through it, and those games run on live servers.

## Install / Getting started

1. Copy `addons/gs_audio/` and `addons/gs_core/` into your project.
2. Enable gs-audio in *Project > Project Settings > Plugins*.

```bash
git clone https://github.com/gamespice-platform/audio
cp -r audio/addons/gs_audio your-project/addons/   # then enable the plugin (copy gs_core too)
```

## Quick start

```gdscript
var audio := GSAudioManager.new()
audio.catalogue = my_catalogue
add_child(audio)
audio.setup()                        # picks a sink by asking the driver's name

audio.listener_position = camera.global_position   # once a frame; culling needs it
audio.play(&"ui_click")
audio.play_at(&"rifle", muzzle.global_position)
audio.play_music(&"combat", 1.5)     # crossfade; asking for what is playing does nothing
audio.duck(&"radio")                 # reference-counted, so two ducks do not fight
```

Give it a seeded stream and a shot's pitch and variant match on the server and every client:

```gdscript
audio.roll_source = rng.stream(&"audio")
```

## Sounds are paths, not streams

A sound is an id plus a path, never a loaded `AudioStream`. A dedicated server can then validate the whole catalogue with no sound card and no files, and a game delivered as a content pack can mount its files at runtime. `GSAudioCatalogue.validate()` checks everything except whether the file exists. `missing_files()` answers that separately, on the client that needs them.

Without any files a game can still make noise. `GSAudioSynth` bakes short sounds deterministically (sine sweep, hash grit, envelope) and `GSAudioSinkGodot.bank` holds them behind the filesystem. As soon as a real file exists at the path a definition names, that file wins.

```gdscript
var bank := GSAudioSynth.bank(catalogue, {
    &"fire_rifle": GSAudioSynth.Voice.SHOT,
    &"hit_marker": GSAudioSynth.Voice.BLIP,
})
(audio.sink as GSAudioSinkGodot).bank = bank
```

## Headless and sinks

In a headless run Godot reports a 44100 Hz mix rate and a "Default" device, as if a sound card existed. Only `AudioServer.get_driver_name()` says `"Dummy"`. gs-audio therefore picks its sink by driver name. `GSAudioSinkNull` runs the real catalogue, culling, cooldowns, concurrency limits and music state machine, and replaces only the code that would create an `AudioStreamPlayer`. A dedicated server can use it to decide what clients should play.

## Volume

`GSAudioMixer` sliders carry a linear amplitude from 0 to 1, and `linear_to_db` converts it. Zero means a muted bus. It is a `GSConfig`, so GameSpice UI can generate a settings screen and GameSpice Settings can save it.

## Limits per sound

These are per-sound settings on `GSAudioDef`. The defaults are shown; every one is configurable.

| Setting | Default | Purpose |
| --- | --- | --- |
| `max_concurrent` | 4 | Stops many identical sounds stacking into one very loud one. |
| `cooldown_ms` | 0 (off) | Drops a repeat that arrives too soon, such as a double footstep in one frame. |
| `max_distance` | 200 (0 = no cull) | Culls a sound that is too far away to hear before it costs a voice. |
| `voices` (on the manager) | 32 | Size of the player pool. Players are created once and reused. |

When the pool is full the lowest-priority voice is stolen. If nothing has lower priority, the new sound is refused.

## What it does

| Feature | What it does |
| --- | --- |
| `GSAudioFootsteps` | One step per stride for the player, other players and bots, by surface (a collider's `surface` meta, a `surface_wood` group, or a name like `Floor_Wood`). Walk, run and landing sounds, plus the rustle of each body's gear (`set_gear`). Silent when creeping. |
| `GSAudioSlide` | A looping scrape by surface, louder and higher with speed. One positional voice per sliding body. |
| `GSAudioSurf` / `GSAudioSurfRules` | A glide loop on ramps too steep to stand on, and silenced steps there. Every value is an `sv_surf_*` cvar. |
| `GSAudioAmbience` | A crossfaded ambience bed per map, with zones that swap it. |
| `GSAmbience` | A mood layer of looping beds and sparse one-shots from random directions. See [docs/ambience.md](docs/ambience.md). Ships no sounds; a game supplies a `moods.json`. |
| `GSShotDef` / `GSShotPlayer` | Shots played as layers (attack, body, tail, far, suppressed), crossfaded and delayed by distance. |
| `GSAudioEnclosure` | Casts rays to estimate room size and openness, picks a tail class and drives one reverb bus. |
| `GSShotRules` | The `snd_shot_*` cvars for the shot system. |
| Loudness | Target of -17 LUFS integrated and -1 dBTP with a master limiter on by default. `addons/gs_audio/tools/loudness.sh` measures a game. See [docs/loudness.md](docs/loudness.md). |

## Stock sounds

`GSAudioStock.add_to(catalogue)` adds the bundled sounds as ordinary definitions. A game's own definition with the same id wins. Weapon sounds are added with `GSAudioWeaponStock.add_to(catalogue)`; see [docs/weapons.md](docs/weapons.md).

Full per-file credits are in [addons/gs_audio/stock/CREDITS.md](addons/gs_audio/stock/CREDITS.md). Everything in `stock/` is CC0.

| Sounds | Source | Licence |
| --- | --- | --- |
| Footsteps, landings, gear | [Freesound](https://freesound.org) recordings cut by `tools/make_footsteps.py` | CC0 |
| Wind and birdsong beds | Thimras, park recordings | CC0 |
| Other ambience beds, surf glide | Synthesised by `tools/make_ambience.py` | CC0 |
| Weapon sounds | CC0 recordings cut and layered by `tools/make_weapon_stock.py` | CC0 |
| Shot sources | The Free Firearm Sound Library; Gunshots by kurt and Eldritch Grim (OpenGameArt) | CC0 |

## Test

```bash
godot --headless --path . --import
godot --headless --path . res://examples/audio_selftest.tscn
```

## Used by

### Zee's Games

Zee's Games is a collection of games I made on GameSpice, for demonstration and for fun. They show what the platform can do, and they run on live servers you can join. Anybody can create games on GameSpice, and each addon is its own repository and can be used separately from the games and from the rest of GameSpice.

Every game in the collection vendors it:

- [Fatal Contact](https://zeesgames.com/fatal-contact)
- [Airdrift](https://zeesgames.com/airdrift)
- [Playlot](https://zeesgames.com/playlot)
- [Hungario](https://zeesgames.com/hungario)
- [Buses From Hell](https://zeesgames.com/buses-from-hell)
- [Smash Copter](https://zeesgames.com/smash-copter)
- [Zombie Zone](https://zeesgames.com/zombie-zone)
- [Hide n Seek](https://zeesgames.com/hide-n-seek)
- [Prop Hunt](https://zeesgames.com/prop-hunt)
- [Murder Mystery](https://zeesgames.com/murder-mystery)
- [Deathrun](https://zeesgames.com/deathrun)
- [Wipeout](https://zeesgames.com/wipeout)
- [Dangerous Delivery](https://zeesgames.com/dangerous-delivery)
- [Look At Me](https://zeesgames.com/look-at-me)

The whole collection is at [zeesgames.com](https://zeesgames.com).

## Documentation

- [`docs/design.md`](docs/design.md): design.
- [`docs/ambience.md`](docs/ambience.md): the mood layer.
- [`docs/loudness.md`](docs/loudness.md): loudness targets.
- [`docs/weapons.md`](docs/weapons.md): weapon sounds.
- [`docs/box-sounds.md`](docs/box-sounds.md): box sounds.
- [`docs/history.md`](docs/history.md): Bugs worth recognising if they come back.

## Status

GameSpice is still a big work in progress and in active development. A lot of it works, but it is not ready yet.

GameSpice and the games built on it are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time. It is developed by one person right now, [gamemann](https://github.com/gamemann).

Expect rough edges and breaking changes. No dates are promised. Report problems on the [issue tracker](https://github.com/gamespice-platform/audio/issues).

## Licence

MIT. See [LICENSE](LICENSE). Only the TMC back-end web infrastructure is not open source.

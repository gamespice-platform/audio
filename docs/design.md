# Design

Why gs-audio is shaped the way it is. The one-line rules are in [CLAUDE.md](../CLAUDE.md).

## Why it exists

The obvious implementation (`AudioStreamPlayer.new()`, `play()`, `queue_free()` on finished) works for one sound and falls apart at twenty, and the parts that stop it falling apart (a pool, priorities, concurrency caps, cooldowns, a cull distance, a real crossfade) are the same work in every game. This is that work, once.

## The sink is a seam, because the engine lies

**`AudioServer` reports a working sound card when there is none.** Headless, `get_mix_rate()` is 44100, `get_input_device_list()` is `["Default"]` and `get_output_latency()` is 0.0; only `get_driver_name()` says `"Dummy"`. gs-voice found that ([its design](../../gs-voice/docs/design.md#audioserver-lies-about-having-a-sound-card)), and the suite's first section asserts it so this addon cannot regress into believing a plausible answer.

`GSAudioSink.device_present()` is the only honest question, asked once in `GSAudioManager.setup()`. Below it:

- `GSAudioSinkGodot`: a fixed pool, priority stealing, real players.
- `GSAudioSinkNull`: writes down what it would have played. The server's sink and the suite's.

**The null sink is not a mock.** The catalogue, the distance cull, the cooldowns, the concurrency caps, the reaping and the music state machine are the real ones in both cases, which is what makes `audio_selftest` a test of this system and not of a stand-in.

## The pieces

| | |
| --- | --- |
| `GSAudioDef` | One sound, as a document. Names a file by path and never loads one. |
| `GSAudioCatalogue` | All of them. `validate()` asks about the document; `missing_files()` asks about the disk. |
| `GSAudioSink` | Where a sound goes, and the honest device check. |
| `GSAudioSinkGodot` | A fixed pool with priority stealing, looping, the synth `bank`. A short compressed stream is decoded to PCM on a worker thread after its first play (without threads, as on the web, in slices on the game thread) (`pcm_max_seconds`, `pcm_budget_bytes`), so a sound that fires many times a second does not set a decoder up each time. |
| `GSAudioSinkNull` | Records what it would have played. |
| `GSAudioMixer` | The sliders, and the `linear_to_db` curve. A `GSConfig`. |
| `GSAudioManager` | Ids in, limits applied, requests out; `move`, `shape` and `stop` a playing voice by handle. |
| `GSAudioSynth` | Sound made of arithmetic, for a deployment with no audio files yet. |

## Decisions

### A path, not a stream

`GSAudioDef.path` is a `String`. A mounted pack's `class_name` globals are not registered in the host (the reason GameSpice Props names a prop's script by path), so a catalogue that `preload`s cannot describe delivered content. It also lets a server validate a catalogue for files it does not have, which is most servers. A def with no file at all must set `generated`: the sink makes the sound (game-hungario's `HungrySoundSink` is why it exists).

### Culling is in the manager, not the sink

A sound refused for distance costs one vector subtraction. A sound accepted costs a stream load, a voice and a position update every frame for as long as it lasts; on a sixty-four-player server that is most of the pool spent on things nobody can hear. So the manager needs `listener_position`, which a game sets once a frame.

### Stealing goes downwards only

When the pool is full, the lowest-priority voice below the incoming one is stopped. If nothing is lower, the new sound is **refused**. Stealing the oldest is what every naive pool does, and it means a gunshot loses to a footstep that started first.

### Ducking is reference-counted

`duck(&"radio")` and `duck(&"cutscene")` both hold it, and it lifts when the last one releases. A boolean is the commonest ducking bug: two holders, the second releases first, and the music stays quiet for the rest of the session.

### Variation belongs in the document

`variants` is on the def rather than in the caller, because a caller that picks the variant has to hold the list, and then the list is in two places. Both the variant and the pitch come from a roll, so setting `roll_source` to gs-core's `GSRandomStream` (anything with `unit_at(index)`) makes them reproducible: the same shot sounds the same on the server and every client, and an audio bug that cannot be reproduced is one nobody fixes.

### A missing sound is silence, not an error

An unknown id, a file that is not there, a pack still downloading: all refusals, logged at debug, none of them errors. **Audio never changes the simulation**, which is what makes dropping it safe (GameSpice FX's rule too). A red line per shot on a client whose content is still arriving is how a real error stops being read.

### Looping copies the stream

`GSAudioManager` puts `def.looping` in every request, and the sink loops natively where the stream can (an `AudioStreamWAV` by its loop points, which every synth voice is; anything with a `loop` property such as Ogg or MP3), and otherwise restarts the player on `finished` under the same handle. **It loops a copy, never the stream** (`_looped`): `load()` returns the cached resource every caller of that path shares, and a bank entry is shared by every play of its id, so setting `loop_mode` in place would make the next one-shot of that sound loop for ever. One copy per source stream, kept.

### Reaping happens at the point of refusal

Concurrency counts drop when the sink reports a sound finished. `_process` does not run while the tree is paused, so reaping only there left a game silent after its pause menu ([history](history.md#a-pause-menu-silenced-the-game)). `_reap()` runs in `_process` and again where a count is consulted. A sink whose `reports_ended()` is true (the Godot sink) hands `_process` only the handles that ended (`take_ended()`), with a full `_reap()` once a second for a voice that stopped without a signal; any other sink is asked `is_playing` per voice every frame as before.

### The synthesiser is consulted after the filesystem, never before

`GSAudioSynth` bakes an `AudioStreamWAV` from a handful of numbers, and `GSAudioSinkGodot.bank` holds the result keyed by path and by id. The sink loads the def's path first and only falls through to the bank when there is no file. A stand-in that outranked a shipped asset would be a placeholder somebody has to remember to remove, which is how placeholders ship.

It does not break "ships no audio": that rule is about what a `GSAudioDef` may hold, and a synthesiser holds nothing. It is in the addon because it was about to be written in every game; the numbers worth arguing about (a shot against a footstep) are the same everywhere, so `Voice` names roles rather than sounds. Which voice stands in for which id stays with the **game**, in its own `sound_recipes()`, for the same reason the cull distances are the game's: an addon that inferred "rail sounds tonal" from an id called `fire_rail` would be guessing at vocabulary it does not own.

On the web the bank is lazy (`GSAudioSynth.lazy`, on by default only there): `bank()` hands out entries that are not baked yet (`core/gs_audio_synth_lazy.gd`) and a `process_frame` hook bakes them a 512-sample slice at a time within `warm_usec` (2 ms) per frame, the oscillator phase carried across slices so the bytes are the eager bake's. The sink finishes an entry on its first play when the frames have not reached it and keeps the stream in its place. The eager bake was 1.3-1.7 s of one frame after the cover dropped in ZZ, hide-n-seek and prop-hunt, the export being single-threaded; natively the bank stays `AudioStreamWAV`s, which the suites cast to. `warm_all()` bakes what is left at once.

### A playing voice is shaped in play()'s units

`GSAudioManager.shape(handle, volume_scale, pitch_scale)` changes a playing voice's loudness and pitch without restarting it, for a sound whose level is information every frame (an engine following speed and throttle). The scales mean what they mean to `play()`: a linear scale on the def's `gain_db` and a multiplier on the pitch the def rolled at the start, both remembered per handle, so `play(id, v, p)` then `shape(h, v, p)` changes nothing. A pass-through of raw decibels to the sink would make every caller re-add the catalogue's gain and drop its variation each frame. It returns false for a voice that has ended or been stolen, so a caller keeping a loop alive starts it again, and it reaps the ended one on the spot for the reason refusal does. The sink side is `GSAudioSink.shape(handle, volume_db, pitch)`, a no-op on the base class so a sink written before API level 2 still loads; `voice(handle)` reads a voice back (from the engine's own player on the Godot sink, which is what a probe under xvfb wants). Added after mg-dangerous-delivery had to subclass the Godot sink and read its private pool to do this.

### Extending the native passes

With GameSpice Sim loaded, footsteps, slides and surf run in Rust. A game's subclass still takes effect:

| Class | Runs on both paths | Overriding it selects the script |
| --- | --- | --- |
| `GSAudioFootsteps` | `stepped`, `surface_under`, `_step`, every property | `advance`, `_grounded`, `_ground_hit` |
| `GSAudioSlide` | `slide_started`, `slide_stopped`, `surface_under`, `_sound_for`, `_sound_ids`, `_shape`, `_stop` | `advance`, `out_of_reach`, `_worth_asking`, `_advance`, `_out_of_reach` |
| `GSAudioSurf` | the same | the same and `_is_surfer` |
| `GSAudioSurfRules` | `shape`, every property and cvar | `is_surfing`, `is_ramp_normal`, `frame_hit` |
| `GSAudioEnclosure` | `class_changed`, every property | `reverb_params`, `classify`, `tightness`, `advance` and the other `HOOKS`: the script then hears the library's rays through `feed` |

Overriding a loop's curve (`_shape`, or `shape` of the rules) keeps the native pass: Rust then leaves the level and pitch out of its answer and the script asks the override. An older GameSpice Sim without `slide_step` runs slides and surf in script.

### The sound desk (API level 39)

With GameSpice Sim 196 or newer, a start runs in Rust from the id to the player: the def, the cooldown and caps, the cull, the roll, the gain and pitch, stealing, and the Godot sink's own start. `GSAudioManager.desk` is that object. It shares the manager's dictionaries, so a caller reading `describe()`, `_playing` or a handle sees no difference.

| Overriding | Effect |
| --- | --- |
| `play_at` | the native passes (steps, shots, impacts) call your method for each sound instead of the desk |
| `_start`, `_roll`, `_volume_db`, `_pitch`, `_release` | the manager starts every sound in script |
| the Godot sink's `play`, `_stream_for`, `_pcm_for`, `_looped`, `_take`, `_configure`, `_kind_of`, or a sink of your own | the desk decides, your sink plays |

- `GSAudioFootsteps` hands its whole pass to `steps_run`: picking and starting each due step, landing, gear and splash sound happens there. `GSShotPlayer` plans and plays a layered shot the same way.
- `shed_far_per_frame` and `shed_near` let a game refuse distant sounds while it is behind; only the desk reads them, and `far_shed` counts what they refused.
- Without the library (a plain web export) the script starts sounds as before.

With GameSpice Sim API level 174 a playing slide or surf loop is carried in Rust as well: the ground's surface, the level, the pitch and the player's position. The script starts a loop, stops it and swaps it when the surface changes. Overriding `_ride` or `surface_under` of the loop, `shape`, `move`, `_pitch` or `_volume_db` of the manager, or `shape`, `move` or `is_playing` of the Godot sink keeps every tick in script, and so does a sink whose `bind_native_voice` answers null. Footsteps get their surface with the step unless `surface_under` is overridden.

The choice is logged once per script on the "native" channel. `use_native = false` on a node, or the class's `native_enabled = false`, selects the script by hand.

## Deliberately not here

- **Game audio.** A game's own sounds are the game's. The exceptions are the stock footsteps and ambience beds in `stock/`, which are the same files in every game ([loudness.md](loudness.md#the-stock-set)); `GSAudioSynth` is arithmetic and a stand-in, not an asset library: thirteen voices and no way to author a fourteenth from data, on purpose.
- **DSP and effect design.** Reverb zones, filters and sends are the engine's buses.
- **Per-voice fades.** The shipped fade goes through the bus, which is what almost every game wants and costs nothing per voice. A game that eases a voice itself calls `shape()` each frame; `_ramp` is the subclass point for sample-accurate stem control.
- **A music stem player.** Layered stems in phase need one stream and a mix, which is a different class. `play_music` crossfades whole tracks.
- **Voice chat.** GameSpice Voice: capture, codecs, jitter buffers and routing are a different problem.

## Voice queue (API level 16)

`GSVoiceQueue` keeps simultaneous announcer and medal lines from talking over each other. Idle: a line plays at once. Busy: a line that outranks the speaker by `interrupt_margin` (20) cuts it off; otherwise it waits, highest priority first and then first in. A queued id is not queued twice (it keeps the higher priority), the queue holds `max_queued` (4) and drops the lowest, a line older than `max_wait` (3 s) is dropped, and `gap` (0.12 s) separates lines. The end of a line is read from `GSAudioManager.is_playing`, which the manager's `_process` keeps current, so a suite using a null sink must call `manager._process(0.0)` after `sink.finish`. Nobody has listened to the priorities on a real build.

## Warming (API level 23)

A first play pays for the file load, the stream decode and, for a short compressed sound, the PCM copy. `GSAudioManager.warm(ids)` pays all three early: it resolves every path and variant of each id through the sink and queues the PCM copies in `GSAudioPcm.warm`, a slice per frame (`GSAudioPcm.warm_usec`, 1500 by default; 0 or less does one item per frame). Nothing is capped: when the decode workers or the slice queue are full the item waits its turn, and only a file the decoder refuses (too long, over the byte budget) is dropped. A second call for the same files queues nothing. Footsteps, landings and impacts are ids like any other, so a game warms them by passing `GSAudioStock.ids()` or the ones its map can play. `GSAudioPcm.warm_pending()` and `warm_stats()` say how far it is; `GSAudioPcm.clear()` drops the queue.

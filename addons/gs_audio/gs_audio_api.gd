extends RefCounted

## GameSpice Audio's API level. The rule for bumping it is on [GSAddonApi].
##
## LEVEL rises by one for anything a game could call that did not exist before. OLDEST is
## raised to LEVEL when something a game could have called is removed or changes meaning,
## because every pack built before that no longer compiles against this addon.

# 1: everything before this file existed (an absent file reads as 1).
# 2: shape() and voice() on GSAudioManager and GSAudioSink: a playing voice's volume and
#    pitch changed without restarting it, and read back.
# 3: GSAudioStock (stock footsteps and ambience beds), GSAudioFootsteps, GSAudioAmbience,
#    GSAudioLoudness and the manager's master limiter (limit_master, loudness_trim_db).
# 4: GSAudioSinkGodot.stream_at (a file with no imported output, as an addon pack brings
#    it, is decoded from its own bytes).
# 5: GSAmbience (moods of beds and random one-shots, crossfaded), GSAmbienceConfig,
#    GSAmbienceSet, GSAmbienceMood, GSAmbienceMoods.
# 6: GSAmbienceDirector, GSAmbienceRules, GSAudioStock.moods_directory (the stock mood set).
# 7: GSAudioSlide and the stock slide loops (GSAudioStock.slide_id, slide_defs).
# 8: GSBoxSounds (per-event box sounds, stock set, effect-end once).
# 10: GSShotDef, GSShotPlayer, GSShotRules, GSAudioEnclosure and GSAudioShotStock (layered shots, room-aware tails).
# 9: GSAudioSurf, GSAudioSurfRules and the stock surf glide (GSAudioStock.SURF_GLIDE_ID);
#    GSAudioFootsteps.surf_rules silences steps and landings on a ramp.
# 11: GSShotRules.tail_voices (snd_shot_tail_voices) and GSShotPlayer.tail_voices(): a cap on stacked room tails.
# 13: GSAudioSynth.bank(..., stock): the opt-in flag that swaps the sine-sweep voices for the self-synthesised stock/voices.
# 14: GSHurtSound (the damage-scaled hurt grunt that yields to a lethal hit's death cry).
# 15: GSAudioSink.close(); GSAudioSinkGodot.pcm_max_seconds and pcm_budget_bytes; GSAudioFootsteps.hear_distance (a short compressed
#     stream is decoded to PCM off the game thread after its first play, so starting it again is cheap).
# 16: GSVoiceQueue (one announcer or medal line at a time, by priority).
# 17: sink/gs_audio_pcm.gd copy_for/is_copy/collect/clear: the decoded copies kept once per process, for a voice pool outside the sink.
# 18: gs_audio_pcm.gd pump()/slice_usec: without threads (the web export) the decode is sliced on the game thread, not skipped.
# 19: GSAudioSlide.reach and reach_margin (GSAudioSurf inherits them): a body out of earshot of the listener is not asked.
# 20: GSAudioFootsteps, GSAudioSlide (and GSAudioSurf) and GSAudioSurfRules run GameSpice Sim's native tick and probe when
#     present: native_enabled (static), use_native, native_available(), native_sync();
#     GSAudioSurfRules.native_probe()/native_args().
# 21: GSAudioSurfRules.cvar_specs has no upper bound ("max" INF) on volume, speeds and pitches; apply_cvar refuses an out-of-range value with an error instead of clamping it.
# 22: GSShotRules.cvar_specs has no upper bound ("max" INF) on rays, near, far, reverb and tail_voices; set_cvar refuses an out-of-range value with an error instead of clamping it.
# 23: GSAudioPcm.warm, GSAudioSinkGodot.warm_streams, GSAudioSink.warm and GSAudioManager.warm(ids): load and decode the files behind ids before their first play, a slice per frame, nothing dropped.
# 24: GSAudioManager.prewarm_pool(kinds, per_frame) and GSAudioSink.prewarm_players: create the sink's idle players ahead of the first sounds, a few a frame.
# 25: GSShotPlayer.warm_shot(shot) and warm_pending(): load and decode a shot's layer files a few ms a frame before its first fire.
# 26: GSGameAudio, the audio node a game's client builds (manager, footsteps, beds, moods, stand-ins, roof zones from a map doc), its def builders and pooled attached voices with a stream cache.
# 27: GSAudioSynth.wav(samples) and samples(seconds) for a game's own synth; GSGameAudio.bake_streams(made) banks made streams by id and path; setup_moods takes null rules.
# 28: GSAudioSynth.lazy, warm_usec, warm_pending() and warm_all(): bank() hands out lazy entries baked a slice per frame (on by default on the web only); GSAudioSinkGodot finishes one on its first play.
# 29: GSAudioSink.reports_ended() and take_ended(): a sink that says which voices ended is no longer asked is_playing per voice per frame.
# 30: GSAudioFootsteps.HOOKS, GSAudioSlide.HOOKS, GSAudioSurf.SURF_HOOKS and GSAudioSurfRules.HOOKS: a subclass stays native unless it overrides one of them. Needs GameSpice Core 68.
# 31: GSAudioEnclosure.step_seconds: how often the room is measured (30 times a second; 0 = every frame).
# 32: stock metal footsteps and hits and the cave, rain and industrial beds are recordings; GSAudioStock.WATER_STEP_ID,
#     SPLASH_ID, water_defs(); GSAudioFootsteps.water, water_reach, in_water(), splash_pass().
# 33: GSAudioEnclosure casts its rays in one GameSpice Sim call when present (GSSimRoomRays; native_enabled, static);
#     GSAudioSlide.reach_every: ticks an answer of reach_squared() is kept.
# 34: field-recorded steps for twelve surfaces with run and landing sets; GSAudioStock.surface_of reads material and
#     $surfaceprop words; gear rustle (GSAudioStock.GEAR_CLASSES, gear_defs); GSAudioFootsteps.attach, set_gear,
#     default_gear, local_body, gear_distance.
# 35: GSAudioFootsteps.gear_of answers a body's gear class when its step plays; GSAudioStock.gear_of_weapon(id).
# 36: GSShotDef.lift_db and GSAudioDef.ceiling_lift_db: a sound louder than the rest close to the listener.
# 37: GSShotPlayer.min_lift_db.
# 38: bind_native_voice on GSAudioManager and the sinks (now inside GameSpice Sim's desk).
# 39: GSAudioManager.desk, play_at_desk, use_native, shed_far_per_frame, shed_near, far_shed;
#     GSAudioSinkGodot.load_native_stream(). Runs natively from GameSpice Sim 196.
# 40: sounds, steps, slides, surf, shots, rooms and ambience run in GameSpice Sim only (208 or newer): without it they are
#     silent and one error says so. Gone: native_enabled, use_native, native_available(), HOOKS, SURF_HOOKS, splash_pass(),
#     advance(body, delta) of the steps and slides, out_of_reach(), GSAudioSurfRules.is_ramp_normal() and frame_hit().
# 41: GSAudioFootsteps.snow_depth, footprints, clear_footprints(): snow underfoot sounds and prints (GameSpice Sim 310).
# 42: GSAudioManager.frame, _make_frame(): the drawn frame runs in a GameSpice Sim node (404); the manager has no _process.
# 43: Gone with the move into GameSpice Sim (needs 1129): GSAmbienceMood.assign_ids, GSAudioSurfRules.native_args and
#     bind_native_voice on the manager and the sinks.
const LEVEL := 43
const OLDEST := 43

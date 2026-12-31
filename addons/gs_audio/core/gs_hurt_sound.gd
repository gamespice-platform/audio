class_name GSHurtSound
extends RefCounted
## The grunt a player makes when hurt: louder and lower for a heavy hit, quieter and higher for a graze, and none when the hit is lethal (the death or down cry owns that moment, and the two stacked are one muddy noise).
## Pure numbers plus one call; a game passes its [GSAudioManager] (or anything with `play(id, volume, pitch)`).

## Volume of a scratch (damage near zero); a full hit is 1.
const MIN_VOLUME := 0.5


## 0..1: how hard the hit was, against 40 damage.
static func weight(amount: float) -> float:
	return GSSimSoundAnswers.hurt_weight(amount)


static func volume_for(amount: float) -> float:
	return GSSimSoundAnswers.hurt_volume(amount)


## 1.08 for a scratch down to 0.94 for a full hit.
static func pitch_for(amount: float) -> float:
	return GSSimSoundAnswers.hurt_pitch(amount)


## Plays [param id] on [param audio] scaled by [param amount], unless [param lethal]. Returns the handle, 0 when nothing played.
static func play(audio: Object, id: StringName, amount: float, lethal: bool = false) -> int:
	return GSSimSoundAnswers.hurt_play(audio, id, amount, lethal)

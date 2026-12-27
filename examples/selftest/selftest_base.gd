extends Node

## The counters, the section/check harness and the manager builder every selftest section uses.

var _passed := 0
var _failed := 0
var _section_count := 0
var _skipped := 0


func _manager(cat: GSAudioCatalogue, voice_count: int = 8) -> GSAudioManager:
	var m := GSAudioManager.new()
	m.catalogue = cat
	m.voices = voice_count
	m.apply_mixer_to_buses = false
	m.register_as_service = false
	m.sink = GSAudioSinkNull.new(voice_count)
	add_child(m)
	m.setup()
	return m



## True when gs-sim's sound desk is loaded: every sound starts there, so a section that plays one needs it.
static func has_desk() -> bool:
	return GSNativeParity.available(&"GSSimAudioDesk")


## Runs a section that needs the native library, or counts it as skipped (a failure under GS_NATIVE_REQUIRED=1).
func _native_only(test: Callable) -> void:
	if has_desk():
		@warning_ignore("redundant_await")
		await test.call()
		return
	_skipped += 1
	_line("")
	_line("-- SKIPPED %s: it needs the GameSpice Sim library" % test.get_method())
	if GSNativeParity.required():
		_check(false, "GS_NATIVE_REQUIRED is set and the library is missing")


func _section(title: String) -> void:
	_section_count += 1
	_line("")
	_line("-- %s" % title)


func _check(condition: bool, what: String) -> void:
	if condition:
		_passed += 1
		_line("   ok   %s" % what)
	else:
		_failed += 1
		_line("  FAIL  %s" % what)


func _line(text: String) -> void:
	print(text)


#!/gdscript
extends SceneTree
## smoke.gd — the headless smoke: the main scene loads and instantiates.
## The regression family's floor (the full suites grow from here).
func _init() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	if packed == null:
		push_error("SMOKE FAIL: the main scene did not load")
		quit(1)
		return
	var instance := packed.instantiate()
	if instance == null:
		push_error("SMOKE FAIL: the main scene did not instantiate")
		quit(1)
		return
	instance.free()
	print("SMOKE OK: the main scene loads and instantiates")
	quit(0)

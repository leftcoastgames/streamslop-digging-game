## smoke.gd
## Produces: the headless smoke verdict (SMOKE OK, or FAIL + exit 1)
## Consumes: res://scenes/main.tscn
extends SceneTree
func _init() -> void:
	## load, instantiate, free — the floor of the regression family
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

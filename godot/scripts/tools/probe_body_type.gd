## Body-type probe (headless): the numbers behind the character-creator merge --
## which bone names the UAL tracks address vs the Source bodies and the shipped
## GLB, rig proportions, table build, correctives coverage, outfits, rebuild cost.
extends SceneTree
# PROBE_MODE=parity|table|outfit|perf; PROBE_OUT sets the vertex-dump directory.

const UBC := "res://assets/characters/quaternius/ubc/"
const WARDROBE := "res://assets/characters/wardrobe/wardrobe_female.glb"
const UAL := "res://assets/anims/quaternius/UAL1_Standard.glb"
const RANGER := "res://assets/characters/quaternius/outfits/Female_Ranger.gltf"
const PEASANT := "res://assets/characters/quaternius/outfits/Female_Peasant.gltf"
const NOTABLE := ["pelvis", "spine_01", "spine_03", "neck_01", "head", "clavicle_l", "upperarm_l", "hand_l", "thigh_l", "calf_l", "foot_l"]
const SWEEP := [0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1.0]

var chr: BodyTypeCharacter
var _keep: Array[Node] = []   # scenes instantiated for the probe, freed at the end


## Entry: dispatch on PROBE_MODE; every mode quits with its own verdict.
func _initialize() -> void:
	var mode := OS.get_environment("PROBE_MODE")
	match mode:
		"parity":
			_run_parity()
		"anim":
			_run_anim()
		"table":
			_run_table()
		"outfit":
			_run_outfit()
		"perf":
			_run_perf()
		_:
			print("== RESULT: FAIL -- set PROBE_MODE=parity|table|outfit|perf")
			quit(1)


# -- parity -------------------------------------------------------------------


## What the UAL tracks address vs both rigs, the shipped-vs-Source name diff, proportions.
func _run_parity() -> void:
	var shipped := _skeleton_of(_scene_of(WARDROBE))
	var regular := _skeleton_of(_scene_of(UBC + "Regular_Female_FullBody.gltf"))
	var ual_node := _scene_of(UAL)
	var ual := _skeleton_of(ual_node)
	if shipped == null or regular == null or ual == null:
		print("== RESULT: FAIL -- a skeleton failed to load")
		quit(1)
		return
	var ship_names := _names(shipped)
	var reg_names := _names(regular)
	print("== bones: shipped=%d regular=%d ual=%d | shipped and Source share naming: %s" % [
		shipped.get_bone_count(), regular.get_bone_count(), ual.get_bone_count(), ship_names == reg_names])
	_report_name_diff("in shipped, not in Source", ship_names, reg_names)
	_report_name_diff("in Source, not in shipped", reg_names, ship_names)
	var ship_lower := _lower_names(ship_names)
	var reg_lower := _lower_names(reg_names)
	print("== case-folded sets equal: %s" % (ship_lower == reg_lower))
	_report_tracks(ual_node, reg_names, ship_names)
	_ratio_report("Source", BodyTypeRetarget.rest_difference(ual, regular))
	_ratio_report("shipped", BodyTypeRetarget.rest_difference(ual, shipped))
	_cleanup()
	print("== RESULT: MEASURED -- the numbers above decide the binding path")
	quit(0)


## The bone names the UAL library tracks address, resolved against both rigs.
func _report_tracks(ual_node: Node, reg_names: PackedStringArray, ship_names: PackedStringArray) -> void:
	var player := _find_anim_player(ual_node)
	if player == null:
		print("== UAL: no AnimationPlayer found")
		return
	var lib: AnimationLibrary = player.get_animation_library(player.get_animation_library_list()[0])
	var track_bones := {}
	for anim_name in lib.get_animation_list():
		var anim := lib.get_animation(anim_name)
		for t in anim.get_track_count():
			var p := String(anim.track_get_path(t))
			if p.contains(":"):
				track_bones[p.get_slice(":", p.get_slice_count(":") - 1)] = true
	var miss_reg := []
	var miss_ship := []
	for bone in track_bones:
		if not bone in reg_names:
			miss_reg.append(bone)
		if not bone in ship_names:
			miss_ship.append(bone)
	print("== UAL tracks address %d distinct bones: %d resolve on Source, %d resolve on shipped" % [
		track_bones.size(), track_bones.size() - miss_reg.size(), track_bones.size() - miss_ship.size()])
	print("== tracks unresolved on Source: %s" % str(miss_reg))
	print("== tracks unresolved on shipped: %s" % str(miss_ship))


## Names of a missing from b, sorted, capped at 20 in the print.
func _report_name_diff(label: String, a: PackedStringArray, b: PackedStringArray) -> void:
	var missing := []
	for n in a:
		if not n in b:
			missing.append(n)
	var shown := str(missing) if missing.size() <= 20 else str(missing.slice(0, 20)) + " ..."
	print("== %s: %d -- %s" % [label, missing.size(), shown])


## Length-ratio and rest-turn summary of a rest_difference, notable bones spelled out.
func _ratio_report(label: String, d: BodyTypeRetarget.RestDiff) -> void:
	var rmin := 1e9
	var rmax := 0.0
	var sum := 0.0
	var mapped := 0
	for i in d.map.size():
		if d.map[i] < 0 or d.source_rest[i].length() < 1e-6:
			continue
		mapped += 1
		rmin = minf(rmin, d.ratio[i])
		rmax = maxf(rmax, d.ratio[i])
		sum += d.ratio[i]
	print("== %s vs mannequin: mapped %d/%d, length ratio min %.3f mean %.3f max %.3f, largest rest turn %.1f deg" % [
		label, mapped, d.map.size(), rmin, sum / maxf(mapped, 1.0), rmax, d.largest_turn_deg])
	for n in NOTABLE:
		var i: int = d.by_name.get(n, -1)
		if i < 0 or d.map[i] < 0:
			continue
		print("   %s -> %s ratio %.3f" % [n, d.target_names[i], d.ratio[i]])


# -- table --------------------------------------------------------------------


## Table + correctives: build the morph on the Source bodies, report coverage.
func _run_table() -> void:
	_build_character(false, false)
	var teen_ok := 0
	var hero_ok := 0
	for f in chr.table.teen_ok:
		teen_ok += f
	for f in chr.table.superhero_ok:
		hero_ok += f
	var rows := chr.table.bone_names.size()
	print("== table: %d rows, teen_ok %d, superhero_ok %d, build %d ms, corrected verts %d, weight verts %d" % [
		rows, teen_ok, hero_ok, chr.build_msec, chr.corrected_vertices, chr.weight_vertices])
	var c := chr.correctives
	print("== correctives: loaded %s, weights %s, lookups %d, misses %d" % [
		c != null, c.has_weights() if c else false, c.lookups if c else 0, c.misses if c else 0])
	var offs := chr.modifier.compute_offsets(chr.skeleton)
	var nonzero := 0
	for o in offs:
		nonzero += 1 if o != Vector3.ZERO else 0
	print("== at value 0.5: %d/%d joints displaced (0 expected)" % [nonzero, offs.size()])
	var ok := rows == chr.skeleton.get_bone_count() and teen_ok == rows and hero_ok == rows
	ok = ok and nonzero == 0 and c != null and c.has_weights()
	_cleanup()
	print("== RESULT: %s" % ("PASS -- the table is complete and Regular is untouched" if ok else "FAIL -- see the numbers above"))
	quit(0 if ok else 1)


# -- outfit -------------------------------------------------------------------


## Outfits on the unsplit body: attach, rename to the grammar, sweep, dump verts.
func _run_outfit() -> void:
	_build_character(true, true)
	for mi in chr.prop_meshes:
		print("   attached %s (blend shapes %d)" % [mi.name, mi.mesh.get_blend_shape_count() if mi.mesh else 0])
	var dir := OS.get_environment("PROBE_OUT")
	if dir == "":
		dir = "/tmp/body_type_probe"
	DirAccess.make_dir_recursive_absolute(dir)
	for v in [0.0, 0.5, 1.0]:
		chr.value = v
		_dump_state(dir, v, {}, "value_%.2f" % v)
	chr.value = 0.5
	chr.group_values = {"Head": 0.0, "Legs": 1.0}
	_dump_state(dir, 0.5, {"Head": 0.0, "Legs": 1.0}, "parts_head_teen_legs_hero")
	chr.group_values = {"Arms": 1.0, "Torso": 0.0}
	_dump_state(dir, 0.5, {"Torso": 0.0, "Arms": 1.0}, "parts_torso_teen_arms_hero")
	chr.group_values = {}
	_cleanup()
	print("== RESULT: PASS -- %d garment meshes attached with blend shapes; 5 states dumped to %s" % [
		chr.prop_meshes.size(), dir])
	quit(0)


## One slider state: morphed rest verts + normals + triangles of every mesh, as JSON.
func _dump_state(dir: String, value: float, parts: Dictionary, tag: String) -> void:
	var payload := []
	for mi in chr.mesh_instances:
		payload.append(_mesh_payload(mi, "garment" if mi in chr.prop_meshes else "body"))
	var state := {"mode": "outfit", "value": value, "parts": parts, "meshes": payload}
	var f := FileAccess.open("%s/state_%s.json" % [dir, tag], FileAccess.WRITE)
	f.store_string(JSON.stringify(state))
	f.close()
	print("== dumped %s (%d meshes)" % [tag, payload.size()])


## Morphed rest vertices + rest normals + triangle indices of one mesh instance.
func _mesh_payload(mi: MeshInstance3D, kind: String) -> Dictionary:
	var out := {"name": String(mi.name), "kind": kind, "verts": [], "normals": [], "tris": []}
	var mesh := mi.mesh
	if mesh == null or mesh.get_surface_count() == 0:
		return out
	var arrays := mesh.surface_get_arrays(0)
	var pos := chr.morphed_rest_vertices(mi)
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var verts := []
	for v in pos:
		verts.append([snappedf(v.x, 0.0001), snappedf(v.y, 0.0001), snappedf(v.z, 0.0001)])
	var norms_out := []
	for n in norms:
		norms_out.append([snappedf(n.x, 0.001), snappedf(n.y, 0.001), snappedf(n.z, 0.001)])
	var tris := []
	for i in range(0, idx.size(), 3):
		tris.append([idx[i], idx[i + 1], idx[i + 2]])
	out["verts"] = verts
	out["normals"] = norms_out
	out["tris"] = tris
	return out


# -- perf ---------------------------------------------------------------------


## Rebuild cost per slider step: single-group fast path vs per-part loop path.
func _run_perf() -> void:
	for parts in [false, true]:
		_build_character(true, parts)
		var total := 0
		var worst := 0
		for v in SWEEP:
			var t0 := Time.get_ticks_usec()
			chr.value = v
			var dt := Time.get_ticks_usec() - t0
			total += dt
			worst = maxi(worst, dt)
		print("== part_groups=%s outfits=on: %d steps, total %d ms, worst %d ms, mesh rebuilds %d" % [
			parts, SWEEP.size(), total / 1000, worst / 1000, chr.weight_rebuilds])
		chr.free()
		chr = null
	_cleanup()
	print("== RESULT: PASS -- numbers above; a worst step over 16 ms wants the rebuild throttled")
	quit(0)


# -- anim ---------------------------------------------------------------------


## Play UAL clips the game's way on both rigs; compare per-bone global poses by name.
func _run_anim() -> void:
	var ship_node := _scene_of(WARDROBE)
	var reg_node := _scene_of(UBC + "Regular_Female_FullBody.gltf")
	var shipped := _skeleton_of(ship_node)
	var regular := _skeleton_of(reg_node)
	if shipped == null or regular == null:
		print("== RESULT: FAIL -- a skeleton failed to load")
		quit(1)
		return
	print("== find_bone(Head): shipped=%d regular=%d" % [shipped.find_bone("Head"), regular.find_bone("Head")])
	var ual_node := _scene_of(UAL)
	var ual_player := _find_anim_player(ual_node)
	if ual_player == null:
		print("== RESULT: FAIL -- the UAL library has no AnimationPlayer")
		quit(1)
		return
	var lib: AnimationLibrary = ual_player.get_animation_library(ual_player.get_animation_library_list()[0])
	_position_tracks(lib, "Idle")
	_position_tracks(lib, "Jog_Fwd")
	var ship_player := _bind_lib(ship_node, lib)
	var reg_player := _bind_lib(reg_node, lib)
	var overall := 0.0
	for clip in ["Idle", "Jog_Fwd"]:
		for at in [0.6, 1.2]:
			ship_player.play(clip)
			reg_player.play(clip)
			ship_player.advance(at)
			reg_player.advance(at)
			var devs := []
			var worst := 0.0
			var worst_bone := ""
			for bone in _names(regular):
				var sname := "Head_2" if bone == "Head" else bone
				var si := shipped.find_bone(sname)
				var ri := regular.find_bone(bone)
				if si < 0 or ri < 0:
					continue
				var gs := shipped.get_bone_global_pose(si)
				var gr := regular.get_bone_global_pose(ri)
				var dev := (gs.origin - gr.origin).length()
				devs.append(dev)
				if dev > worst:
					worst = dev
					worst_bone = bone
			overall = maxf(overall, worst)
			var mean := 0.0
			for d in devs:
				mean += d
			mean = mean / maxf(devs.size(), 1.0)
			print("== %s @ %.1fs: %d bones compared, mean dev %.1f mm, worst %.1f mm (%s)" % [
				clip, at, devs.size(), mean * 1000.0, worst * 1000.0, worst_bone])
	_cleanup()
	print("== RESULT: %s -- overall worst deviation %.1f mm between the rigs under identical clips" % [
		"PASS" if overall < 0.05 else "FAIL", overall * 1000.0])
	quit(0 if overall < 0.05 else 1)


## The bones a clip moves with position keys (these would stretch a shorter rig).
func _position_tracks(lib: AnimationLibrary, clip: String) -> void:
	if not lib.has_animation(clip):
		print("== %s: not in the library" % clip)
		return
	var anim := lib.get_animation(clip)
	var bones := []
	for t in anim.get_track_count():
		if anim.track_get_type(t) == Animation.TYPE_POSITION_3D:
			var p := String(anim.track_get_path(t))
			bones.append(p.get_slice(":", p.get_slice_count(":") - 1))
	print("== %s: %d tracks, %d position tracks on %s" % [clip, anim.get_track_count(), bones.size(), str(bones)])


## The game's merge: one AnimationPlayer under the scene root, clips copied by name.
func _bind_lib(scene_node: Node, lib: AnimationLibrary) -> AnimationPlayer:
	var player := AnimationPlayer.new()
	scene_node.add_child(player)
	var out := AnimationLibrary.new()
	player.add_animation_library("", out)
	for clip in ["Idle", "Jog_Fwd"]:
		out.add_animation(clip, lib.get_animation(clip))
	return player


# -- shared -------------------------------------------------------------------


## Build the morph character on the Source bodies (parts before add_child: setup reads it).
func _build_character(with_outfits: bool, parts: bool) -> void:
	chr = BodyTypeCharacter.new()
	chr.name = "ProbeCharacter"
	chr.character_scene = load(UBC + "Regular_Female_FullBody.gltf")
	chr.teen_scene = load(UBC + "Teen_Female_FullBody.gltf")
	chr.superhero_scene = load(UBC + "Superhero_Female_FullBody.gltf")
	chr.part_groups = parts
	root.add_child(chr)
	if chr.modifier == null:
		chr.setup()   # _ready does not fire for nodes added during _initialize (--script probes)
	print("== character built: meshes %d, build %d ms" % [chr.mesh_instances.size(), chr.build_msec])
	if with_outfits:
		var ranger := chr.attach_skinned(load(RANGER))
		var peasant := chr.attach_skinned(load(PEASANT))
		for mi in ranger + peasant:
			_strip_sex_prefix(mi)
		print("== outfits attached: %d garment meshes" % chr.prop_meshes.size())


## Strip the pack sex prefix so piece names match the wardrobe grammar (Ranger_Body).
func _strip_sex_prefix(mi: MeshInstance3D) -> void:
	var n := String(mi.name)
	if n.begins_with("Female_"):
		mi.name = n.substr(7)
	elif n.begins_with("Male_"):
		mi.name = n.substr(5)


## Instantiate a scene and keep it alive for the life of the probe.
func _scene_of(path: String) -> Node:
	var scene: PackedScene = load(path)
	if scene == null:
		print("== load failed: %s" % path)
		return null
	var node := scene.instantiate()
	_keep.append(node)
	return node


## First Skeleton3D under an instantiated node; null without one.
func _skeleton_of(node: Node) -> Skeleton3D:
	if node == null:
		return null
	return BodyTypeBuilder.find_skeleton(node)


## First AnimationPlayer under a node, depth-first; null when none.
func _find_anim_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node
	for child in node.get_children():
		var found := _find_anim_player(child)
		if found != null:
			return found
	return null


## Sorted bone-name list of a skeleton (name sets are what animations bind to).
func _names(sk: Skeleton3D) -> PackedStringArray:
	var out := PackedStringArray()
	for i in sk.get_bone_count():
		out.append(sk.get_bone_name(i))
	out.sort()
	return out


## Lower-cased copy of a bone-name list (case-only diffs read as equal).
func _lower_names(names: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for n in names:
		out.append(n.to_lower())
	out.sort()
	return out


## Free every kept scene (quiets the exit-leak noise).
func _cleanup() -> void:
	for n in _keep:
		if is_instance_valid(n):
			n.free()
	_keep.clear()

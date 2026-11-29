## BodyTypeRetarget -- converts an animation library authored on the mannequin
## rig to a character rig once per clip (basis change + length ratios) and
## aligns the lowest sole point of each animation to the floor.

class_name BodyTypeRetarget
extends RefCounted


class RestDiff:
	extends RefCounted
	# Mannequin bone -> bone of the character, -1 when it has no counterpart.
	var map := PackedInt32Array()
	var parent := PackedInt32Array()
	# Change of basis from the mannequin's bone to the character's at rest: inverse of the mannequin's world rest rotation times the character's.
	var to_char: Array[Quaternion] = []
	var source_rest := PackedVector3Array()
	# Length of the character's bone offset / length of the mannequin's (1 when one is zero).
	var ratio := PackedFloat32Array()
	var target_names := PackedStringArray()
	var source_names := PackedStringArray()
	# Rest offset of the character's bone, for each mannequin bone.
	var target_rest := PackedVector3Array()
	var by_name := {}
	var source_motion_scale := 1.0
	var target_motion_scale := 1.0
	# Largest angle between a mannequin bone and the character's at rest, in degrees.
	var largest_turn_deg := 0.0


# Samples per second at which the ground alignment measures an animation.
const ALIGN_FPS := 30.0

const SIDES := {"l": "Left", "r": "Right"}
const HUMANOID := {
	"root": "Root", "pelvis": "Hips", "spine_01": "Spine", "spine_02": "Chest", "spine_03": "UpperChest",
	"neck_01": "Neck", "head": "Head",
	"clavicle": "Shoulder", "upperarm": "UpperArm", "lowerarm": "LowerArm", "hand": "Hand",
	"index_01": "IndexProximal", "index_02": "IndexIntermediate", "index_03": "IndexDistal",
	"middle_01": "MiddleProximal", "middle_02": "MiddleIntermediate", "middle_03": "MiddleDistal",
	"pinky_01": "LittleProximal", "pinky_02": "LittleIntermediate", "pinky_03": "LittleDistal",
	"ring_01": "RingProximal", "ring_02": "RingIntermediate", "ring_03": "RingDistal",
	"thumb_01": "ThumbMetacarpal", "thumb_02": "ThumbProximal", "thumb_03": "ThumbDistal",
	"thigh": "UpperLeg", "calf": "LowerLeg", "foot": "Foot", "ball": "Toes",
}


## Godot's name for an Unreal-style bone name of the pack ("upperarm_l" ->
static func humanoid_name(unreal: String) -> String:
	var key := unreal.to_lower()
	if HUMANOID.has(key):
		return HUMANOID[key]
	var parts := unreal.rsplit("_", true, 1)
	if parts.size() == 2 and SIDES.has(parts[1].to_lower()) and HUMANOID.has(parts[0].to_lower()):
		return SIDES[parts[1].to_lower()] + HUMANOID[parts[0].to_lower()]
	return unreal


## Rest differences between the skeleton an animation library was made for and
static func rest_difference(source: Skeleton3D, target: Skeleton3D) -> RestDiff:
	var d := RestDiff.new()
	d.source_motion_scale = source.motion_scale if source.motion_scale > 0.0 else 1.0
	d.target_motion_scale = target.motion_scale if target.motion_scale > 0.0 else 1.0
	var n := source.get_bone_count()
	d.map.resize(n)
	d.parent.resize(n)
	d.source_rest.resize(n)
	d.ratio.resize(n)
	d.target_names.resize(n)
	d.source_names.resize(n)
	d.target_rest.resize(n)
	for i in n:
		d.parent[i] = source.get_bone_parent(i)
		d.source_rest[i] = source.get_bone_rest(i).origin
		d.source_names[i] = source.get_bone_name(i)
		d.by_name[d.source_names[i]] = i
		var j := target.find_bone(humanoid_name(d.source_names[i]))
		d.map[i] = j
		var k := Quaternion.IDENTITY
		if j >= 0:
			k = source.get_bone_global_rest(i).basis.orthonormalized().get_rotation_quaternion().inverse() \
					* target.get_bone_global_rest(j).basis.orthonormalized().get_rotation_quaternion()
			d.target_names[i] = target.get_bone_name(j)
			d.target_rest[i] = target.get_bone_rest(j).origin
			var len_source := d.source_rest[i].length()
			var len_target := d.target_rest[i].length()
			d.ratio[i] = len_target / len_source if len_source > 1e-6 and len_target > 1e-6 else 1.0
		else:
			d.ratio[i] = 1.0
		# q and -q are the same turn; keep the short one so that the angle reads right
		if k.w < 0.0:
			k = -k
		d.to_char.append(k)
		d.largest_turn_deg = maxf(d.largest_turn_deg, rad_to_deg(k.get_angle()))
	return d


## Add an AnimationPlayer to `model` that can play the animations of
static func setup(model: Node, sk: Skeleton3D, library_scene: PackedScene, prefix := "", ground_align := true, sole_meshes: Array[MeshInstance3D] = []) -> AnimationPlayer:
	var library: Node = library_scene.instantiate()
	var source_sk := BodyTypeBuilder.find_skeleton(library)
	var source_player: AnimationPlayer = _find_player(library)
	if source_sk == null or source_player == null:
		library.free()
		push_error("BodyTypeRetarget: '%s' has no Skeleton3D with an AnimationPlayer" % library_scene.resource_path)
		return null
	var diff := rest_difference(source_sk, sk)
	var source_lib: AnimationLibrary = source_player.get_animation_library(source_player.get_animation_library_list()[0])
	library.free()
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer" if prefix == "" else "AnimationPlayer_%s" % prefix
	model.add_child(player)
	var lib := AnimationLibrary.new()
	var pending := {}
	for name in source_lib.get_animation_list():
		lib.add_animation(name, Animation.new())
		pending[name] = true
	player.add_animation_library(prefix, lib)
	player.set_meta("body_type_source", source_lib)
	player.set_meta("body_type_diff", diff)
	player.set_meta("body_type_prefix", prefix)
	player.set_meta("body_type_skeleton_path", String(model.get_path_to(sk)))
	player.set_meta("body_type_pending", pending)
	player.set_meta("body_type_convert_msec", 0)
	player.set_meta("body_type_align_msec", 0)
	player.set_meta("body_type_skeleton", sk)
	player.set_meta("body_type_sole", sole_vertices(sole_meshes if not sole_meshes.is_empty() \
			else BodyTypeBuilder.find_skinned_meshes(model), sk, diff))
	player.set_meta("body_type_ground_align", ground_align)
	player.set_meta("body_type_ground_offsets", {})
	player.set_meta("body_type_floor", 0.0)
	return player


## The height (skeleton space) the ground alignment puts the lowest sole point
static func set_floor(player: AnimationPlayer, y: float) -> void:
	if player != null:
		player.set_meta("body_type_floor", y)


# The vertices of the sole region of the body meshes (enough weight on a foot bone, low in the rest pose): where they are tells where the lowest point of the feet is during an animation. They keep their real skin weights, because the sole bends where ankle and toes meet.
class Sole:
	extends RefCounted
	var points := PackedVector3Array()     # rest positions, space of the skeleton
	var weights := PackedFloat32Array()    # 4 per vertex
	var slot := PackedInt32Array()         # 4 per vertex: index into `used`
	var used := PackedInt32Array()         # skeleton bones the vertices hang on
	var meshes: Array[MeshInstance3D] = []  # the meshes the points were taken from
	var mesh := PackedInt32Array()         # per point: index into `meshes`
	var surface := PackedInt32Array()      # per point: surface of its mesh
	var vertex := PackedInt32Array()       # per point: its vertex in that surface
	var shape_cache := {}                  # "mesh:surface" -> blend-shape vertex arrays
	# Per mesh: for every skeleton bone the transform a rest point in the space of the skeleton is multiplied with before the bone's pose (the bone's bind pose in the mesh's skin, times the transform of the mesh; the inverse global rest where the skin has no bind for the bone). The binds change when they follow the slider (BodyTypeCharacter), hence refit_sole.
	var binds: Array = []


## Collect the sole-region vertices of the meshes (foot-bone weighted, low).
static func sole_vertices(meshes: Array[MeshInstance3D], sk: Skeleton3D, diff: RestDiff) -> Sole:
	var foot_bones := {}
	for unreal in ["foot_l", "foot_r", "ball_l", "ball_r", "ball_leaf_l", "ball_leaf_r"]:
		var i: int = diff.by_name.get(unreal, -1)
		if i >= 0 and diff.map[i] >= 0:
			foot_bones[diff.map[i]] = true
	var out := Sole.new()
	out.meshes = meshes
	var rest_points := PackedVector3Array()
	var rest_bones := PackedInt32Array()
	var rest_weights := PackedFloat32Array()
	var rest_index := PackedInt32Array()    # vertex in its surface
	var rest_surface := PackedInt32Array()
	var rest_mesh := PackedInt32Array()     # index into `meshes`
	var lowest := 1e9
	for m in meshes.size():
		var mi: MeshInstance3D = meshes[m]
		var to_sk := _relative_to(mi, sk)
		var bind_bone := BodyTypeBuilder.bind_to_bone(mi.skin, sk)
		for s in mi.mesh.get_surface_count():
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var binds: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			for v in verts.size():
				var on_foot := 0.0
				for k in 4:
					var bind := binds[v * 4 + k]
					if weights[v * 4 + k] > 0.0 and bind < bind_bone.size() and bind_bone[bind] >= 0 \
							and foot_bones.has(bind_bone[bind]):
						on_foot += weights[v * 4 + k]
				if on_foot < 0.5:
					continue
				var p: Vector3 = to_sk * verts[v]
				lowest = minf(lowest, p.y)
				rest_points.append(p)
				rest_index.append(v)
				rest_surface.append(s)
				rest_mesh.append(m)
				for k in 4:
					var bind := binds[v * 4 + k]
					rest_bones.append(bind_bone[bind] if bind < bind_bone.size() and bind_bone[bind] >= 0 else -1)
					rest_weights.append(weights[v * 4 + k] if rest_bones[rest_bones.size() - 1] >= 0 else 0.0)
	# only the low part of the feet can ever be the lowest point
	var slot_of := {}
	for v in rest_points.size():
		if rest_points[v].y > lowest + 0.04:
			continue
		out.points.append(rest_points[v])
		out.vertex.append(rest_index[v])
		out.surface.append(rest_surface[v])
		out.mesh.append(rest_mesh[v])
		for k in 4:
			var b: int = rest_bones[v * 4 + k]
			if b >= 0 and not slot_of.has(b):
				slot_of[b] = out.used.size()
				out.used.append(b)
			out.slot.append(slot_of.get(b, 0))
			out.weights.append(rest_weights[v * 4 + k])
	for mi in meshes:
		out.binds.append(_sole_binds(mi, sk))
	return out


## The skin transforms before the pose of one mesh, per skeleton bone (Sole.binds).
static func _sole_binds(mi: MeshInstance3D, sk: Skeleton3D) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for b in sk.get_bone_count():
		out.append(sk.get_bone_global_rest(b).affine_inverse())
	if mi.skin != null:
		var to_sk := _relative_to(mi, sk)
		var b2b := BodyTypeBuilder.bind_to_bone(mi.skin, sk)
		for k in mi.skin.get_bind_count():
			if b2b[k] >= 0:
				out[b2b[k]] = mi.skin.get_bind_pose(k) * to_sk
	return out


## Move the sole points with the blend shapes of their meshes as they are set
static func refit_sole(player: AnimationPlayer) -> void:
	if player == null or not player.has_meta("body_type_sole"):
		return
	var sole: Sole = player.get_meta("body_type_sole")
	if sole.points.is_empty():
		return
	var sk: Skeleton3D = player.get_meta("body_type_skeleton")
	# from the meshes as they are now: the character rebuilds them when the skin weights follow the slider, and their blend shapes change with that
	sole.shape_cache.clear()
	var cache := {}
	# the bones and weights of the points as the meshes have them now
	var slot_of := {}
	var used := PackedInt32Array()
	var slot := PackedInt32Array()
	var weights := PackedFloat32Array()
	for i in sole.points.size():
		var m: int = sole.mesh[i]
		var s: int = sole.surface[i]
		var mi: MeshInstance3D = sole.meshes[m]
		var key := "%d:%d" % [m, s]
		var data: Array = cache.get(key, [])
		if data.is_empty():
			if not sole.shape_cache.has(key):
				var per_shape: Array = BodyTypeMesh.shape_vertices(mi.mesh, s)
				sole.shape_cache[key] = per_shape
			var active: Array = []      # [blend shape, its vertices, current weight]
			var per_shape: Array = sole.shape_cache[key]
			for b in mi.get_blend_shape_count():
				var w: float = mi.get_blend_shape_value(b)
				if w != 0.0 and b < per_shape.size():
					active.append([b, per_shape[b], w])
			var surface: Array = mi.mesh.surface_get_arrays(s)
			data = [surface[Mesh.ARRAY_VERTEX], active, _relative_to(mi, sk), surface[Mesh.ARRAY_BONES],
				surface[Mesh.ARRAY_WEIGHTS], BodyTypeBuilder.bind_to_bone(mi.skin, sk)]
			cache[key] = data
		var v: int = sole.vertex[i]
		# typed locals: a cast would copy the whole array for every point
		var verts: PackedVector3Array = data[0]
		var to_sk: Transform3D = data[2]
		var p: Vector3 = verts[v]
		for a in data[1]:
			var dv: PackedVector3Array = a[1]
			p += dv[v] * float(a[2])
		sole.points[i] = to_sk * p
		var binds: PackedInt32Array = data[3]
		var mesh_weights: PackedFloat32Array = data[4]
		var bind_bone: PackedInt32Array = data[5]
		for k in 4:
			var bind: int = binds[v * 4 + k]
			var b: int = bind_bone[bind] if bind >= 0 and bind < bind_bone.size() else -1
			if b >= 0 and not slot_of.has(b):
				slot_of[b] = used.size()
				used.append(b)
			slot.append(slot_of.get(b, 0))
			weights.append(mesh_weights[v * 4 + k] if b >= 0 else 0.0)
	sole.used = used
	sole.slot = slot
	sole.weights = weights
	# the skin binds the meshes have now (they follow the slider on BodyTypeCharacter)
	sole.binds.clear()
	for mi in sole.meshes:
		sole.binds.append(_sole_binds(mi, sk))


## Height of the lowest sole point with the global poses `globals` the skin
static func sole_low(sole: Sole, globals: Array[Transform3D]) -> float:
	if sole == null or sole.points.is_empty():
		return 1e9
	var used: Array = []            # per mesh: the matrices of the bones in sole.used
	for m in sole.meshes.size():
		var mats: Array[Transform3D] = []
		for u in sole.used.size():
			var b: int = sole.used[u]
			mats.append(globals[b] * sole.binds[m][b])
		used.append(mats)
	var low := 1e9
	var n := sole.points.size()
	var points := sole.points
	var weights := sole.weights
	var slot := sole.slot
	var mesh := sole.mesh
	for v in n:
		var mats: Array[Transform3D] = used[mesh[v]]
		var rest: Vector3 = points[v]
		var p := Vector3.ZERO
		for k in 4:
			var w: float = weights[v * 4 + k]
			if w > 0.0:
				p += (mats[slot[v * 4 + k]] * rest) * w
		low = minf(low, p.y)
	return low


## Make the character that plays `name` (via play) hand its real skin poses to
static func set_pose_provider(player: AnimationPlayer, provider: Callable) -> void:
	if provider.is_valid():
		player.set_meta("body_type_pose_provider", provider)
	elif player.has_meta("body_type_pose_provider"):
		player.remove_meta("body_type_pose_provider")


## Forget the ground alignment (after the body type or the height changed, or
static func reset_ground(player: AnimationPlayer) -> void:
	if player == null or not player.has_meta("body_type_source"):
		return
	var prefix: String = player.get_meta("body_type_prefix")
	var lib: AnimationLibrary = player.get_animation_library(prefix)
	var diff: RestDiff = player.get_meta("body_type_diff")
	var root: int = diff.by_name.get("root", -1)
	for plain in lib.get_animation_list():
		var anim: Animation = lib.get_animation(plain)
		if root < 0 or not anim.has_meta("body_type_root_track"):
			continue
		var track: int = anim.get_meta("body_type_root_track")
		var keys: PackedVector3Array = anim.get_meta("body_type_root_keys")
		for k in keys.size():
			anim.track_set_key_value(track, k, keys[k])
	player.set_meta("body_type_ground_offsets", {})


## The ground offset an animation was given, in metres (0 when not aligned).
static func ground_offset(player: AnimationPlayer, name: String) -> float:
	if player == null or not player.has_meta("body_type_ground_offsets"):
		return 0.0
	var plain := name.trim_prefix(String(player.get_meta("body_type_prefix")) + "/")
	return float((player.get_meta("body_type_ground_offsets") as Dictionary).get(plain, 0.0))


## Shift an animation vertically so that the lowest point its feet reach is
static func align_to_ground(player: AnimationPlayer, name: String) -> float:
	var anim := ensure(player, name)
	if anim == null:
		return 0.0
	var plain := name.trim_prefix(String(player.get_meta("body_type_prefix")) + "/")
	var offsets: Dictionary = player.get_meta("body_type_ground_offsets")
	if offsets.has(plain):
		return offsets[plain]
	var sk: Skeleton3D = player.get_meta("body_type_skeleton")
	var sole: Sole = player.get_meta("body_type_sole")
	var diff: RestDiff = player.get_meta("body_type_diff")
	var root: int = diff.by_name.get("root", -1)
	var low := 1e9
	var t0 := Time.get_ticks_msec()
	if not sole.points.is_empty():
		var provider: Callable = player.get_meta("body_type_pose_provider") if player.has_meta("body_type_pose_provider") else Callable()
		var was: String = player.assigned_animation
		var was_at := player.current_animation_position if was != "" else 0.0
		var steps := int(ceil(anim.length * ALIGN_FPS))
		player.play(name)
		for s in steps + 1:
			player.seek(minf(anim.length * float(s) / float(steps), anim.length), true)
			sk.force_update_all_bone_transforms()
			if provider.is_valid():
				low = minf(low, sole_low(sole, provider.call(sk)))
			else:
				low = minf(low, sole_low(sole, _globals(sk)))
		player.pause()
		if was != "":
			player.play(was)
			player.seek(was_at, true)
			player.pause()
	player.set_meta("body_type_align_msec", int(player.get_meta("body_type_align_msec")) + Time.get_ticks_msec() - t0)
	if low >= 1e8 or root < 0 or not anim.has_meta("body_type_root_track"):
		return 0.0
	var offset := float(player.get_meta("body_type_floor")) - low
	var shift := Vector3(0.0, offset, 0.0) / diff.target_motion_scale
	var track: int = anim.get_meta("body_type_root_track")
	var keys: PackedVector3Array = anim.get_meta("body_type_root_keys")
	for k in keys.size():
		anim.track_set_key_value(track, k, keys[k] + shift)
	offsets[plain] = offset
	player.set_meta("body_type_ground_offsets", offsets)
	return offset


## Global poses of the source skeleton for one animation instant (sampling).
static func _globals(sk: Skeleton3D) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for b in sk.get_bone_count():
		out.append(sk.get_bone_global_pose(b))
	return out


## Names of the library's animations, as they are played ("<prefix>/<name>").
static func animation_list(player: AnimationPlayer) -> PackedStringArray:
	if player == null or not player.has_meta("body_type_source"):
		return PackedStringArray()
	var out: PackedStringArray = (player.get_meta("body_type_source") as AnimationLibrary).get_animation_list()
	var prefix: String = player.get_meta("body_type_prefix")
	if prefix != "":
		for i in out.size():
			out[i] = "%s/%s" % [prefix, out[i]]
	return out


## The retargeted animation `name` ("<prefix>/<name>"), converted now if this
static func ensure(player: AnimationPlayer, name: String) -> Animation:
	if player == null or not player.has_meta("body_type_source"):
		return null
	var prefix: String = player.get_meta("body_type_prefix")
	var lib: AnimationLibrary = player.get_animation_library(prefix)
	var plain := name.trim_prefix(prefix + "/")
	var pending: Dictionary = player.get_meta("body_type_pending")
	if pending.has(plain):
		var t0 := Time.get_ticks_msec()
		var converted := convert_animation((player.get_meta("body_type_source") as AnimationLibrary).get_animation(plain),
				player.get_meta("body_type_diff"), player.get_meta("body_type_skeleton_path"))
		converted.resource_name = plain
		lib.remove_animation(plain)
		lib.add_animation(plain, converted)
		pending.erase(plain)
		player.set_meta("body_type_convert_msec", int(player.get_meta("body_type_convert_msec")) + Time.get_ticks_msec() - t0)
	return lib.get_animation(plain)


## Play a library animation on `player` at `time` seconds (negative = from the
static func play(player: AnimationPlayer, name: String, time := -1.0, paused := false) -> void:
	var anim := ensure(player, name)
	if anim == null:
		push_warning("BodyTypeRetarget: no animation '%s'" % name)
		return
	if player.get_meta("body_type_ground_align"):
		align_to_ground(player, name)
	player.play(name)
	if time >= 0.0:
		player.seek(time, true)
	if paused:
		player.pause()


## Transform of one node relative to an ancestor in the same subtree.
static func _relative_to(node: Node3D, ancestor: Node) -> Transform3D:
	var out := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != ancestor:
		if n is Node3D:
			out = (n as Node3D).transform * out
		n = n.get_parent()
	return out


## Convert one animation of the library for the character described by `diff`.
static func convert_animation(anim: Animation, diff: RestDiff, sk_path: String) -> Animation:
	var out := Animation.new()
	out.length = anim.length
	out.step = anim.step
	out.loop_mode = anim.loop_mode
	var ms_source := diff.source_motion_scale
	var ms_target := diff.target_motion_scale
	var root_track := -1
	for t in anim.get_track_count():
		var type := anim.track_get_type(t)
		if type != Animation.TYPE_POSITION_3D and type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_SCALE_3D:
			continue
		var bone := String(anim.track_get_path(t).get_concatenated_subnames())
		var i: int = diff.by_name.get(bone, -1)
		if i < 0 or diff.map[i] < 0:
			continue
		var j := diff.map[i]
		var parent_k := Quaternion.IDENTITY
		var p := diff.parent[i]
		if p >= 0 and diff.map[p] >= 0:
			parent_k = diff.to_char[p]
		var parent_k_inv := parent_k.inverse()
		var nt := out.add_track(type)
		out.track_set_path(nt, NodePath("%s:%s" % [sk_path, diff.target_names[j]]))
		out.track_set_interpolation_type(nt, anim.track_get_interpolation_type(t))
		var rest_source: Vector3 = diff.source_rest[i]
		var rest_target: Vector3 = diff.target_rest[i]
		var count := anim.track_get_key_count(t)
		for k in count:
			var time := anim.track_get_key_time(t, k)
			match type:
				Animation.TYPE_ROTATION_3D:
					out.track_insert_key(nt, time, parent_k_inv * (anim.track_get_key_value(t, k) as Quaternion) * diff.to_char[i])
				Animation.TYPE_SCALE_3D:
					out.track_insert_key(nt, time, anim.track_get_key_value(t, k))
				_:
					var moved: Vector3 = (anim.track_get_key_value(t, k) as Vector3) * ms_source - rest_source
					out.track_insert_key(nt, time, (rest_target + parent_k_inv * moved * diff.ratio[i]) / ms_target)
			if i == diff.by_name.get("root", -2) and type == Animation.TYPE_POSITION_3D:
				root_track = nt
	# The root always gets a position track, with its rest position when the library does not move it. A bone without a track keeps the pose of the animation before, so switching animations would otherwise leave the ground offset of the last one in the root bone. The alignment writes its offset into this track; the unaligned keys are kept with the animation.
	var root: int = diff.by_name.get("root", -1)
	if root >= 0 and diff.map[root] >= 0:
		if root_track < 0:
			root_track = out.add_track(Animation.TYPE_POSITION_3D)
			out.track_set_path(root_track, NodePath("%s:%s" % [sk_path, diff.target_names[root]]))
			out.track_insert_key(root_track, 0.0, diff.target_rest[root])
		var keys := PackedVector3Array()
		for k in out.track_get_key_count(root_track):
			keys.append(out.track_get_key_value(root_track, k))
		out.set_meta("body_type_root_track", root_track)
		out.set_meta("body_type_root_keys", keys)
	return out


## First AnimationPlayer under a node, depth-first; null when none.
static func _find_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var p := _find_player(c)
		if p != null:
			return p
	return null

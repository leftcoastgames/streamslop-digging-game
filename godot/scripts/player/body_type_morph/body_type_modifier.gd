## BodyTypeModifier -- the rig layer: a SkeletonModifier3D that shifts each
## animated bone position toward the interpolated reference joint, scaled by
## how far the animation moved it, plus a uniform height scale about the floor.

@tool
class_name BodyTypeModifier
extends SkeletonModifier3D

# 0 = Teen, 0.5 = Regular (untouched), 1 = Superhero.
@export_range(0.0, 1.0, 0.001) var value: float = 0.5:
	set(v):
		value = clampf(v, 0.0, 1.0)
		_wake_skeleton()

@export var table: BodyTypeTable:
	set(v):
		table = v
		_cache_valid = false
		_wake_skeleton()

# Optional per-group values { group_name: float } that override `value` for the bones of that group (see BodyTypeTable.groups). Empty = one slider for all.
@export var group_values: Dictionary = {}:
	set(v):
		group_values = v
		_cache_valid = false
		_wake_skeleton()

# Uniform scale of the whole skeleton about the floor (1 = the size the reference rigs have).
@export_range(0.2, 5.0, 0.001) var height: float = 1.0:
	set(v):
		height = maxf(v, 0.01)
		_wake_skeleton()

# The point that stays fixed when `height` scales the skeleton.
@export var height_pivot := Vector3.ZERO:
	set(v):
		height_pivot = v
		_wake_skeleton()

# Extra translation of the root bone in skeleton space (metres). The character uses it to blend from one ground alignment to the next and to keep the soles on the floor; like everything the root carries, it is scaled by `height`.
@export var root_shift := Vector3.ZERO:
	set(v):
		root_shift = v
		_wake_skeleton()

# Final global poses written by the last modification (tests / debugging).
var last_global: Array[Transform3D] = []
# Time the last modification took, in microseconds (tests).
var last_cost_usec: int = 0

var _cache_valid := false
var _cached_skeleton: Skeleton3D
var _map: PackedInt32Array = PackedInt32Array()   # skeleton bone -> table row
var _rest_origin: PackedVector3Array = PackedVector3Array()
var _rows_of_group: Dictionary = {}                 # group name -> skeleton bone indices
var _target_local: PackedVector3Array = PackedVector3Array()
var _target_scale: PackedVector3Array = PackedVector3Array()
var _row_values: PackedFloat32Array = PackedFloat32Array()
var _offsets: PackedVector3Array = PackedVector3Array()
var _root := -1
var _keep_last := false
# Position of the skeleton node as it was imported: the height scale moves the node around `height_pivot` and puts it back there.
var _node_position := Vector3.ZERO
## The per-frame pass: compute offsets, write bone positions, scale the node.
func _process_modification(delta := 0.0) -> void:
	var sk := get_skeleton()
	if sk == null or table == null or table.bone_names.is_empty():
		return
	if not _cache_valid or _cached_skeleton != sk:
		_rebuild_cache(sk)
	var t0 := Time.get_ticks_usec()
	_compute_offsets(sk)
	var n := sk.get_bone_count()
	if _keep_last:
		# before the offsets are written: eval_globals adds them itself
		last_global = eval_globals(sk, _offsets)
	for i in n:
		if _offsets[i] != Vector3.ZERO:
			sk.set_bone_pose_position(i, sk.get_bone_pose_position(i) + _offsets[i])
	# the root shift is written once, outside the loop: inside it a write per bone would add the shift once for every bone of the rig, because every write reads what the previous iteration wrote (measured in 4.3: 65 bones turned a 2.6 mm lift into 17 cm on the drawn character)
	if _root >= 0 and root_shift != Vector3.ZERO:
		sk.set_bone_pose_position(_root, sk.get_bone_pose_position(_root) + root_shift)
	# the height is the transform of the skeleton node (see the note at the top); unlike the bone poses the engine does not reset it, so writing it when it changed is enough
	var want: Vector3 = Vector3.ONE * height
	var want_pos: Vector3 = _node_position + (1.0 - height) * height_pivot
	if not sk.scale.is_equal_approx(want) or not sk.position.is_equal_approx(want_pos):
		sk.scale = want
		sk.position = want_pos
	last_cost_usec = Time.get_ticks_usec() - t0


## Position offsets of the current slider state for every bone of `sk`
func compute_offsets(sk: Skeleton3D) -> PackedVector3Array:
	if not _cache_valid or _cached_skeleton != sk:
		_rebuild_cache(sk)
	_compute_offsets(sk)
	return _offsets.duplicate()


## The global poses the skin gets: the skeleton's current (animated) poses with
func eval_globals(sk: Skeleton3D, offsets: PackedVector3Array = PackedVector3Array()) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	if table == null or table.bone_names.is_empty():
		for i in sk.get_bone_count():
			out.append(sk.get_bone_global_pose(i))
		return out
	if not _cache_valid or _cached_skeleton != sk:
		_rebuild_cache(sk)
	if offsets.size() != sk.get_bone_count():
		_compute_offsets(sk)
		offsets = _offsets
	for i in sk.get_bone_count():
		var local: Transform3D = sk.get_bone_pose(i)
		local.origin += offsets[i]
		var parent := sk.get_bone_parent(i)
		out.append(local if parent < 0 else out[parent] * local)
	return out


## The global poses the skin finally gets, from the result of eval_globals:
func final_globals(base: Array[Transform3D]) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	var about := Transform3D(Basis.from_scale(Vector3.ONE * height), height_pivot * (1.0 - height))
	for i in base.size():
		var g: Transform3D = base[i]
		if i == _root:
			g.origin += root_shift
		out.append(about * g)
	return out


## Local position offsets of the current slider state for every bone of `sk`,
func rest_offsets(sk: Skeleton3D) -> PackedVector3Array:
	if not _cache_valid or _cached_skeleton != sk:
		_rebuild_cache(sk)
	_sample(sk)
	var out := PackedVector3Array()
	for i in sk.get_bone_count():
		out.append(_target_local[_map[i]] - _rest_origin[i] if _map[i] >= 0 else Vector3.ZERO)
	return out


## Offsets of every bone for the current slider state (animated-pose aware).
func _compute_offsets(sk: Skeleton3D) -> void:
	_sample(sk)
	var n := sk.get_bone_count()
	if _offsets.size() != n:
		_offsets.resize(n)
	for i in n:
		var r := _map[i]
		var off := Vector3.ZERO
		if r >= 0:
			var rest: Vector3 = _rest_origin[i]
			var target: Vector3 = _target_local[r]
			off = target - rest
			if off != Vector3.ZERO:
				var rest_len := rest.length()
				var target_len := target.length()
				if rest_len > 1e-6 and target_len > 1e-6:
					# an animated displacement grows and shrinks with the offset
					off += (sk.get_bone_pose_position(i) - rest) * (target_len / rest_len - 1.0)
		_offsets[i] = off


## The rest position every joint gets in the current slider state (table
func _sample(sk: Skeleton3D) -> void:
	if group_values.is_empty():
		table.sample(value, _target_local, _target_scale)
	else:
		_row_values.fill(value)
		for g in _rows_of_group:
			if group_values.has(g):
				for b in _rows_of_group[g]:
					_row_values[b] = clampf(float(group_values[g]), 0.0, 1.0)
		table.sample_per_bone(_row_values, _target_local, _target_scale)


## Ask for one skeleton update this frame, even when the next pass moves no
func _wake_skeleton() -> void:
	if not is_inside_tree():
		return
	var sk := get_skeleton()
	if sk == null or sk.get_bone_count() == 0:
		return
	var p := sk.get_bone_pose_position(0)
	sk.set_bone_pose_position(0, p + Vector3(0.0, 0.000001, 0.0))
	sk.set_bone_pose_position(0, p)


## Ask the modifier to record its final global poses (used by the tests).
func set_record_global_pose(enabled: bool) -> void:
	_keep_last = enabled


## Cache the bone map, rest origins, group rows, and the imported node position.
func _rebuild_cache(sk: Skeleton3D) -> void:
	_cached_skeleton = sk
	_cache_valid = true
	var n := sk.get_bone_count()
	_map.resize(n)
	_rest_origin.resize(n)
	_row_values.resize(n)
	_offsets.resize(n)
	_rows_of_group.clear()
	_root = -1
	for i in n:
		_map[i] = table.get_bone_index(sk.get_bone_name(i))
		_rest_origin[i] = sk.get_bone_rest(i).origin
		if _root < 0 and sk.get_bone_parent(i) < 0:
			_root = i
	_node_position = sk.position
	for g in table.groups:
		var bones := PackedInt32Array()
		for r in table.groups[g]:
			var b := sk.find_bone(table.bone_names[r])
			if b >= 0:
				bones.append(b)
		_rows_of_group[g] = bones

## BodyTypeBuilder -- derives a BodyTypeTable from three reference characters
## that share one rig: joint positions and bone lengths from the rigs,
## thickness from cross-sections of the reference meshes, ok flags for gaps.

class_name BodyTypeBuilder
extends RefCounted

enum Thickness { ANISOTROPIC, ISOTROPIC, MIXED }

const MAJOR_VERTS := 100
# A part counts as missing in a reference when it has less than this fraction of the vertices it has in the base mesh (finger bones vary by 10-20% between the characters, a missing leg has none).
const MISSING_FRACTION := 0.25
const MIN_SCALE := 0.5
const MAX_SCALE := 2.0
const PCT_LOW := 0.025
const PCT_HIGH := 0.975
# Bones measured per axis in MIXED mode; everything else is measured radially.
const ANISOTROPIC_BONES := ["Hips", "Spine", "Chest", "UpperChest", "Neck", "Head",
		"LeftShoulder", "RightShoulder", "LeftHand", "RightHand", "LeftFoot", "RightFoot",
		"LeftToes", "RightToes"]


## First Skeleton3D under a node, depth-first; null when none.
static func find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for c in node.get_children():
		var r := find_skeleton(c)
		if r != null:
			return r
	return null


## Every skinned MeshInstance3D under a node, depth-first.
static func find_skinned_meshes(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if node is MeshInstance3D and (node as MeshInstance3D).skin != null:
		out.append(node)
	for c in node.get_children():
		out.append_array(find_skinned_meshes(c))
	return out


## Map skin bind index -> skeleton bone index (binds may be stored by name).
static func bind_to_bone(skin: Skin, sk: Skeleton3D) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(skin.get_bind_count())
	for k in skin.get_bind_count():
		var b: int = skin.get_bind_bone(k)
		if b < 0:
			b = sk.find_bone(skin.get_bind_name(k))
		out[k] = b
	return out


## Cross-section measures per bone index, in the character's own bone frames.
static func measure(sk: Skeleton3D, meshes: Array[MeshInstance3D]) -> Dictionary:
	var nb := sk.get_bone_count()
	var inv: Array[Transform3D] = []
	var ids: Array[PackedInt32Array] = []
	var px := PackedFloat32Array()
	var py := PackedFloat32Array()
	var pz := PackedFloat32Array()
	for b in nb:
		inv.append(sk.get_bone_global_rest(b).affine_inverse())
		ids.append(PackedInt32Array())
	for mi in meshes:
		if mi.skin == null or mi.mesh == null:
			continue
		var b2b := bind_to_bone(mi.skin, sk)
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			if bones == null or weights == null or bones.size() != verts.size() * 4:
				continue
			for v in verts.size():
				var best := -1
				var bw := 0.0
				for k in 4:
					var w := weights[v * 4 + k]
					if w > bw:
						bw = w
						best = b2b[bones[v * 4 + k]]
				if best < 0 or bw <= 0.0:
					continue
				var l: Vector3 = inv[best] * verts[v]
				px.append(l.x)
				py.append(l.y)
				pz.append(l.z)
				var lst: PackedInt32Array = ids[best]
				lst.append(px.size() - 1)
				ids[best] = lst
	var out := {}
	for b in nb:
		var lst: PackedInt32Array = ids[b]
		var n := lst.size()
		if n == 0:
			continue
		var xa := PackedFloat32Array()
		var ya := PackedFloat32Array()
		var za := PackedFloat32Array()
		xa.resize(n)
		ya.resize(n)
		za.resize(n)
		for i in n:
			xa[i] = px[lst[i]]
			ya[i] = py[lst[i]]
			za[i] = pz[lst[i]]
		xa.sort()
		ya.sort()
		za.sort()
		# PackedArray.sort() has not always been ascending; make sure it is.
		if xa[0] > xa[n - 1]:
			xa.reverse()
		if ya[0] > ya[n - 1]:
			ya.reverse()
		if za[0] > za[n - 1]:
			za.reverse()
		var x_lo := _pct(xa, PCT_LOW)
		var x_hi := _pct(xa, PCT_HIGH)
		var z_lo := _pct(za, PCT_LOW)
		var z_hi := _pct(za, PCT_HIGH)
		var cx := 0.5 * (x_lo + x_hi)
		var cz := 0.5 * (z_lo + z_hi)
		var rr := PackedFloat32Array()
		rr.resize(n)
		for i in n:
			rr[i] = Vector2(px[lst[i]] - cx, pz[lst[i]] - cz).length()
		rr.sort()
		if rr[0] > rr[n - 1]:
			rr.reverse()
		out[b] = {
			"n": n,
			"x_half": 0.5 * (x_hi - x_lo),
			"z_half": 0.5 * (z_hi - z_lo),
			"y_span": _pct(ya, 0.995) - _pct(ya, 0.005),
			"r": _pct(rr, PCT_HIGH),
			"cx": cx,
			"cz": cz,
		}
	return out


## The child that continues the limb: the one lying furthest along the bone's +Y.
static func length_child(sk: Skeleton3D, bone: int) -> int:
	var best := -1
	var best_proj := 0.001
	var rest := sk.get_bone_global_rest(bone)
	var axis: Vector3 = rest.basis.y.normalized()
	for c in sk.get_bone_count():
		if sk.get_bone_parent(c) != bone:
			continue
		var off: Vector3 = sk.get_bone_global_rest(c).origin - rest.origin
		var proj := off.dot(axis)
		if proj > best_proj:
			best_proj = proj
			best = c
	return best


## The p-percentile of a value list (index clamp, no interpolation).
static func _pct(sorted: PackedFloat32Array, q: float) -> float:
	return sorted[int(round(q * float(sorted.size() - 1)))]


## Clamp a per-axis scale into the sane MIN_SCALE..MAX_SCALE band.
static func _clamp_scale(s: Vector3) -> Vector3:
	return s.clamp(Vector3.ONE * MIN_SCALE, Vector3.ONE * MAX_SCALE)


## Build the table: joints and lengths from the three rigs, thickness from their meshes.
static func build(base_scene: PackedScene, teen_scene: PackedScene, superhero_scene: PackedScene, thickness: int = Thickness.MIXED) -> BodyTypeTable:
	var table := BodyTypeTable.new()
	var base_node: Node = base_scene.instantiate()
	var sk := find_skeleton(base_node)
	if sk == null:
		push_error("BodyTypeBuilder: base scene has no Skeleton3D")
		base_node.free()
		return table
	var nb := sk.get_bone_count()
	var base_meas := measure(sk, find_skinned_meshes(base_node))
	var parents := PackedInt32Array()
	var len_child := PackedInt32Array()
	var base_len := PackedFloat32Array()
	var parent_rest_inv: Array[Basis] = []
	parents.resize(nb)
	len_child.resize(nb)
	base_len.resize(nb)
	table.bone_names.resize(nb)
	table.parents.resize(nb)
	table.base_pos.resize(nb)
	table.teen_pos.resize(nb)
	table.superhero_pos.resize(nb)
	table.base_local.resize(nb)
	table.teen_local.resize(nb)
	table.superhero_local.resize(nb)
	table.teen_scale.resize(nb)
	table.superhero_scale.resize(nb)
	table.teen_ok.resize(nb)
	table.superhero_ok.resize(nb)
	for b in nb:
		parents[b] = sk.get_bone_parent(b)
		table.bone_names[b] = sk.get_bone_name(b)
		table.parents[b] = parents[b]
		table.base_pos[b] = sk.get_bone_global_rest(b).origin
		table.teen_pos[b] = table.base_pos[b]
		table.superhero_pos[b] = table.base_pos[b]
		var local: Vector3 = sk.get_bone_rest(b).origin
		table.base_local[b] = local
		table.teen_local[b] = local
		table.superhero_local[b] = local
		parent_rest_inv.append(sk.get_bone_global_rest(parents[b]).basis.inverse() if parents[b] >= 0 else Basis.IDENTITY)
		table.teen_scale[b] = Vector3.ONE
		table.superhero_scale[b] = Vector3.ONE
		len_child[b] = length_child(sk, b)
		base_len[b] = sk.get_bone_global_rest(len_child[b]).origin.distance_to(
				sk.get_bone_global_rest(b).origin) if len_child[b] >= 0 else -1.0
	base_node.free()
	_solve(parents, parent_rest_inv, len_child, base_len, base_meas,
			teen_scene.instantiate(), table, BodyTypeTable.TEEN, thickness)
	_solve(parents, parent_rest_inv, len_child, base_len, base_meas,
			superhero_scene.instantiate(), table, BodyTypeTable.SUPERHERO, thickness)
	return table


## Fill one reference column (Teen or Superhero) of the table.
static func _solve(parents: PackedInt32Array, parent_rest_inv: Array[Basis], len_child: PackedInt32Array, base_len: PackedFloat32Array, base_meas: Dictionary, ref_node: Node, table: BodyTypeTable, type: int, thickness: int) -> void:
	var nb := table.bone_names.size()
	var ref_sk := find_skeleton(ref_node)
	if ref_sk == null:
		push_error("BodyTypeBuilder: reference scene has no Skeleton3D")
		ref_node.free()
		return
	var meas := measure(ref_sk, find_skinned_meshes(ref_node))
	var is_teen := type == BodyTypeTable.TEEN
	var names := table.bone_names
	var gpos: PackedVector3Array = table.teen_pos if is_teen else table.superhero_pos
	var lpos: PackedVector3Array = table.teen_local if is_teen else table.superhero_local
	var scl: PackedVector3Array = table.teen_scale if is_teen else table.superhero_scale
	var ok: PackedByteArray = table.teen_ok if is_teen else table.superhero_ok
	# Global joint position of each usable bone in the reference rig (skeleton space).
	var ref_gpos := PackedVector3Array()
	ref_gpos.resize(nb)
	var usable := PackedByteArray()
	usable.resize(nb)
	var ref_rest: Array[Transform3D] = []
	for b in ref_sk.get_bone_count():
		ref_rest.append(ref_sk.get_bone_global_rest(b))
	var rows := PackedInt32Array()
	rows.resize(nb)
	for b in nb:
		rows[b] = ref_sk.find_bone(names[b])
	ref_node.free()
	# Bones are stored parent-first, so the parent's scale is already known.
	var inherited: Array[Vector3] = []
	for b in nb:
		var parent := parents[b]
		var s: Vector3 = inherited[parent] if parent >= 0 else Vector3.ONE
		var rb := rows[b]
		var m: Dictionary = meas.get(rb, {}) if rb >= 0 else {}
		var has_major: bool = base_meas.has(b) and base_meas[b]["n"] >= MAJOR_VERTS
		var use := rb >= 0
		if use and has_major and (m.is_empty() or float(m["n"]) < MISSING_FRACTION * float(base_meas[b]["n"])):
			use = false  # the reference mesh does not contain this part
		elif use and has_major:
			var aniso: bool = thickness == Thickness.ANISOTROPIC or (
					thickness == Thickness.MIXED and ANISOTROPIC_BONES.has(names[b]))
			if aniso:
				s.x = m["x_half"] / maxf(base_meas[b]["x_half"], 1e-6)
				s.z = m["z_half"] / maxf(base_meas[b]["z_half"], 1e-6)
			else:
				s.x = m["r"] / maxf(base_meas[b]["r"], 1e-6)
				s.z = s.x
		if use:
			if len_child[b] >= 0:
				var rlc := rows[len_child[b]]
				if rlc >= 0:
					var ref_len := ref_rest[rlc].origin.distance_to(ref_rest[rb].origin)
					if ref_len > 0.0 and base_len[b] > 0.0:
						s.y = ref_len / base_len[b]
			elif has_major:
				s.y = m["y_span"] / maxf(base_meas[b]["y_span"], 1e-6)
			s = _clamp_scale(s)
			scl[b] = s
			ok[b] = 1
		inherited.append(s)
	# Local offsets: a usable bone takes its offset from the reference rig, expressed in the BASE parent's rest frame; an unusable bone keeps its base offset and so simply follows wherever its parent goes.
	for b in nb:
		var parent := parents[b]
		var g: Vector3
		if ok[b] == 1:
			g = ref_rest[rows[b]].origin
		elif parent >= 0:
			g = gpos[parent] + parent_rest_inv[b].inverse() * table.base_local[b]
		else:
			g = table.base_pos[b]
		gpos[b] = g
		if ok[b] == 1 and parent >= 0:
			lpos[b] = parent_rest_inv[b] * (g - gpos[parent])

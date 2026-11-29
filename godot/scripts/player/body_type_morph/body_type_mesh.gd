## BodyTypeMesh -- the mesh layer: turns table thickness scales (and baked
## correctives) into blend shapes on a copy of the mesh, one per group and
## body type, with per-vertex group shares blurred across part seams.

class_name BodyTypeMesh
extends RefCounted

const BODY_GROUP := "Body"

# Options of build(): a BodyTypeCorrectives resource (Regular-based meshes only).
const OPT_CORRECTIVES := "correctives"
# Options of build(): how many mesh edges the group shares are blurred across where two groups meet (0 = off; several groups only).
const OPT_SEAM_RINGS := "seam_rings"
# How much of a vertex's share comes from its neighbours per blurring step.
const SEAM_LAMBDA := 0.5


## Name of the blend shape that moves a mesh of `base` towards body type `type`.
static func shape_name(group: String, type: int) -> String:
	return "BodyType_%s_%s" % [group, BodyTypeTable.TYPE_NAMES[type]]


## Name of the blend shape that keeps the rest surface in place when the skin
static func bind_shape_name(group: String, type: int) -> String:
	return "BodyType_%s_%sBind" % [group, BodyTypeTable.TYPE_NAMES[type]]


## Default grouping for independent sliders: one group with every bone.
static func body_rows(table: BodyTypeTable) -> PackedInt32Array:
	var rows := PackedInt32Array()
	for i in table.bone_names.size():
		rows.append(i)
	return rows


## Build a new ArrayMesh with the body-type blend shapes, copying the materials
static func build(source: Mesh, skin: Skin, sk: Skeleton3D, table: BodyTypeTable, groups: Dictionary, base := BodyTypeTable.TYPE_REGULAR, opts := {}) -> ArrayMesh:
	var out := ArrayMesh.new()
	var group_names: Array = groups.keys()
	var types: Array[int] = []
	for t in 3:
		if t != base:
			types.append(t)
	for g in group_names:
		for t in types:
			out.add_blend_shape(shape_name(g, t))
	# Table row of every skin bind (-1 if the bind's bone is not in the table).
	var b2b := BodyTypeBuilder.bind_to_bone(skin, sk)
	var binds := skin.get_bind_count()
	var bind_rows := PackedInt32Array()
	var bind_group := PackedInt32Array()
	bind_rows.resize(binds)
	bind_group.resize(binds)
	for k in binds:
		bind_rows[k] = -1
		bind_group[k] = -1
		if b2b[k] >= 0:
			bind_rows[k] = table.get_bone_index(sk.get_bone_name(b2b[k]))
			for gi in group_names.size():
				if (groups[group_names[gi]] as PackedInt32Array).has(bind_rows[k]):
					bind_group[k] = gi
	var inv_bind: Array[Transform3D] = []
	var bind: Array[Transform3D] = []
	for k in binds:
		inv_bind.append(skin.get_bind_pose(k))
		bind.append(skin.get_bind_pose(k).affine_inverse())
	# Per type and bind: the scale that bind's bone contributes.
	var scales: Array = []   # [type][bind]
	for t in types:
		var per_bind: Array[Vector3] = []
		for k in binds:
			per_bind.append(table.scale_between(base, t, bind_rows[k]))
		scales.append(per_bind)
	var corr: BodyTypeCorrectives = opts.get(OPT_CORRECTIVES) if base == BodyTypeTable.TYPE_REGULAR else null
	var rings: int = opts.get(OPT_SEAM_RINGS, 0) if group_names.size() > 1 else 0
	var nt := types.size()
	var corrected := 0
	var all_shares: Array = []       # per surface: the shares, for the weight blend
	var all_shapes: Array = []       # per surface: the blend shapes as they were added
	for s in source.get_surface_count():
		var arrays := _standard_arrays(source.surface_get_arrays(s))
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var src_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var has_normals: bool = src_normals != null and src_normals.size() == verts.size()
		var has_skin: bool = bones != null and weights != null and bones.size() == verts.size() * 4
		if indices == null and verts.size() > 0:
			indices = PackedInt32Array()
			indices.resize(verts.size())
			for v in verts.size():
				indices[v] = v
		# The displacement of every vertex for each type, all groups together.
		var full: Array[PackedVector3Array] = []
		# Normals from the thickness formula, and from the corrected geometry.
		var n_thick: Array[PackedVector3Array] = []
		var n_geo: Array[PackedVector3Array] = []
		for t in nt:
			full.append(PackedVector3Array())
			full[t].resize(verts.size())
			n_thick.append(PackedVector3Array())
			n_geo.append(PackedVector3Array())
		var n_base := src_normals
		if has_skin:
			for t in nt:
				_thickness(verts, bones, weights, inv_bind, bind, scales[t], full[t])
				if has_normals:
					n_thick[t] = _thickness_normals(verts, src_normals, bones, weights, inv_bind, bind, scales[t])
			if corr != null:
				var geo_needed := false
				for t in nt:
					var d := full[t]
					var got := 0
					for v in verts.size():
						var c: Variant = corr.get_delta(types[t], verts[v])
						if c != null:
							d[v] = c
							got += 1
					corrected += got
					if got > 0 and has_normals:
						n_geo[t] = _smooth_normals(verts, indices, d)
						geo_needed = true
				if geo_needed:
					# the base normals the same way, so that an unchanged vertex has no normal delta
					n_base = _smooth_normals(verts, indices, verts)
		var shares: Array[PackedFloat32Array] = _shares(verts.size(), bones, weights, bind_group,
				group_names.size(), indices, rings) if has_skin else _one_share(verts.size(), group_names.size())
		var shapes := []
		for gi in group_names.size():
			var share := shares[gi]
			for t in nt:
				var dv := PackedVector3Array()
				dv.resize(verts.size())
				var shape := []
				shape.resize(Mesh.ARRAY_MAX)
				shape[Mesh.ARRAY_VERTEX] = dv
				var d := full[t]
				if has_normals:
					var dn := PackedVector3Array()
					dn.resize(verts.size())
					var n_t: PackedVector3Array = n_geo[t] if not n_geo[t].is_empty() else n_thick[t]
					for v in verts.size():
						dv[v] = d[v] * share[v]
						dn[v] = (n_t[v] - n_base[v]) * share[v]
					shape[Mesh.ARRAY_NORMAL] = dn
				else:
					for v in verts.size():
						dv[v] = d[v] * share[v]
				shapes.append(shape)
		all_shares.append(shares)
		all_shapes.append(shapes)
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, shapes)
		out.surface_set_material(s, source.surface_get_material(s))
	out.set_meta("body_type_vertices", vertices_of(out))
	out.set_meta("body_type_corrected", corrected)
	out.set_meta("body_type_shapes", all_shapes)
	if group_names.size() > 1:
		out.set_meta("body_type_shares", all_shares)
	return out


## The vertex displacement of every blend shape of a surface (one
static func shape_vertices(mesh: Mesh, surface: int) -> Array:
	var stored: Variant = mesh.get_meta("body_type_shapes", null) if mesh.has_meta("body_type_shapes") else null
	if stored != null and surface < (stored as Array).size():
		var out := []
		for shape in (stored as Array)[surface]:
			out.append((shape as Array)[Mesh.ARRAY_VERTEX])
		return out
	var arrays: Array = mesh.surface_get_blend_shape_arrays(surface)
	var out := []
	for b in arrays.size():
		out.append((arrays[b] as Array)[Mesh.ARRAY_VERTEX])
	return out


## The shape-vertex arrays of surface 0 of a mesh (empty when there are none).
static func vertices_of(mesh: Mesh) -> int:
	if mesh == null or mesh.get_surface_count() == 0:
		return 0
	return (mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


## Thickness delta of every vertex of the first surface for each other body
static func thickness_deltas(source: Mesh, skin: Skin, sk: Skeleton3D, table: BodyTypeTable, base := BodyTypeTable.TYPE_REGULAR) -> Dictionary:
	var out := {}
	if source == null or source.get_surface_count() == 0:
		return out
	var arrays := _standard_arrays(source.surface_get_arrays(0))
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if bones == null or weights == null or bones.size() != verts.size() * 4:
		return out
	var b2b := BodyTypeBuilder.bind_to_bone(skin, sk)
	var inv_bind: Array[Transform3D] = []
	var bind: Array[Transform3D] = []
	var rows := PackedInt32Array()
	for k in skin.get_bind_count():
		inv_bind.append(skin.get_bind_pose(k))
		bind.append(skin.get_bind_pose(k).affine_inverse())
		rows.append(table.get_bone_index(sk.get_bone_name(b2b[k])) if b2b[k] >= 0 else -1)
	for t in 3:
		if t == base:
			continue
		var scales: Array[Vector3] = []
		for k in skin.get_bind_count():
			scales.append(table.scale_between(base, t, rows[k]))
		var d := PackedVector3Array()
		d.resize(verts.size())
		_thickness(verts, bones, weights, inv_bind, bind, scales, d)
		out[t] = d
	return out


## Thickness delta of every vertex for one body type (see the formula at the top).
static func _thickness(verts: PackedVector3Array, bones: PackedInt32Array, weights: PackedFloat32Array, inv_bind: Array[Transform3D], bind: Array[Transform3D], scales: Array[Vector3], out: PackedVector3Array) -> void:
	for v in verts.size():
		var p := verts[v]
		var acc := Vector3.ZERO
		for k in 4:
			var w := weights[v * 4 + k]
			if w <= 0.0:
				continue
			var bi := bones[v * 4 + k]
			var sc: Vector3 = scales[bi]
			if sc == Vector3.ONE:
				continue
			var local: Vector3 = inv_bind[bi] * p
			acc += w * (bind[bi] * (sc * local) - p)
		out[v] = acc


## Normals of the thickness morph: the normal is put through the same scaling
static func _thickness_normals(verts: PackedVector3Array, src_normals: PackedVector3Array, bones: PackedInt32Array, weights: PackedFloat32Array, inv_bind: Array[Transform3D], bind: Array[Transform3D], scales: Array[Vector3]) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(verts.size())
	for v in verts.size():
		var nrm: Vector3 = src_normals[v]
		var nacc := Vector3.ZERO
		for k in 4:
			var w := weights[v * 4 + k]
			if w <= 0.0:
				continue
			var bi := bones[v * 4 + k]
			var sc: Vector3 = scales[bi]
			if sc == Vector3.ONE:
				continue
			var local_n: Vector3 = inv_bind[bi].basis * nrm
			var ns: Vector3 = (bind[bi].basis * (local_n / sc)).normalized()
			nacc += w * (ns - nrm)
		out[v] = nrm + nacc
	return out


## Smooth vertex normals of a triangle mesh, area weighted, computed the same
static func _smooth_normals(verts: PackedVector3Array, indices: PackedInt32Array, positions: PackedVector3Array = PackedVector3Array()) -> PackedVector3Array:
	var p: PackedVector3Array = verts if positions.is_empty() else positions
	var n := p.size()
	var acc := PackedVector3Array()
	acc.resize(n)
	for i in range(0, indices.size() - 2, 3):
		var a := indices[i]
		var b := indices[i + 1]
		var c := indices[i + 2]
		var fn: Vector3 = (p[b] - p[a]).cross(p[c] - p[a])
		acc[a] += fn
		acc[b] += fn
		acc[c] += fn
	# vertices with the same position: each later one points at the first
	var first := {}
	var same := PackedInt32Array()
	same.resize(n)
	for v in n:
		var k := BodyTypeCorrectives.key(p[v])
		if first.has(k):
			same[v] = first[k]
		else:
			first[k] = v
			same[v] = -1
	for v in n:
		if same[v] >= 0:
			acc[same[v]] += acc[v]
	var out := PackedVector3Array()
	out.resize(n)
	for v in n:
		var s: Vector3 = acc[same[v]] if same[v] >= 0 else acc[v]
		out[v] = s.normalized() if s.length_squared() > 1e-20 else Vector3.UP
	return out


## The share of every vertex for each group: an Array with one
static func _shares(n: int, bones: PackedInt32Array, weights: PackedFloat32Array, bind_group: PackedInt32Array, group_count: int, indices: PackedInt32Array, rings: int) -> Array[PackedFloat32Array]:
	var shares: Array[PackedFloat32Array] = []
	for g in group_count:
		var s := PackedFloat32Array()
		s.resize(n)
		shares.append(s)
	if group_count == 1:
		shares[0].fill(1.0)
		return shares
	var dom := PackedInt32Array()
	dom.resize(n)
	for v in n:
		var best := 0
		for k in 4:
			if weights[v * 4 + k] > weights[v * 4 + best]:
				best = k
		var total := 0.0
		for k in 4:
			var w := weights[v * 4 + k]
			if w > 0.0:
				var gi := bind_group[bones[v * 4 + k]]
				if gi >= 0:
					shares[gi][v] += w
					total += w
		dom[v] = bind_group[bones[v * 4 + best]]
		if total < 1e-6:
			if dom[v] >= 0:
				shares[dom[v]][v] = 1.0
			else:
				for g in group_count:
					shares[g][v] = 1.0 / float(group_count)
	if rings <= 0 or indices.size() < 3:
		return shares
	# adjacency: every triangle corner gets two neighbours (the other two corners of its triangle), so the lists hold twice the index count
	var degree := PackedInt32Array()
	degree.resize(n)
	for i in indices.size():
		degree[indices[i]] += 2
	var start := PackedInt32Array()
	start.resize(n + 1)
	for v in n:
		start[v + 1] = start[v] + degree[v]
	var nbr := PackedInt32Array()
	nbr.resize(indices.size() * 2)
	var fill := start.duplicate()
	for i in range(0, indices.size() - 2, 3):
		for e in 3:
			var a := indices[i + e]
			var b := indices[i + (e + 1) % 3]
			nbr[fill[a]] = b
			fill[a] += 1
			nbr[fill[b]] = a
			fill[b] += 1
	# the zone: everything within `rings` edges of a group boundary
	var depth := PackedInt32Array()
	depth.resize(n)
	depth.fill(-1)
	var zone := PackedInt32Array()
	for v in n:
		for j in range(start[v], start[v + 1]):
			var u := nbr[j]
			if dom[u] != dom[v] and (dom[u] >= 0 or dom[v] >= 0):
				depth[v] = 0
				zone.append(v)
				break
	var head := 0
	while head < zone.size():
		var v := zone[head]
		head += 1
		if depth[v] >= rings:
			continue
		for j in range(start[v], start[v + 1]):
			var u := nbr[j]
			if depth[u] < 0:
				depth[u] = depth[v] + 1
				zone.append(u)
	if zone.is_empty():
		return shares
	var cur: Array[PackedFloat32Array] = []
	var nxt: Array[PackedFloat32Array] = []
	for g in group_count:
		cur.append(shares[g].duplicate())
		nxt.append(shares[g].duplicate())
	var acc := PackedFloat64Array()
	acc.resize(group_count)
	for it in rings:
		for v in zone.size():
			var a := zone[v]
			var count := start[a + 1] - start[a]
			if count == 0:
				continue
			for g in group_count:
				acc[g] = 0.0
			for j in range(start[a], start[a + 1]):
				var u := nbr[j]
				for g in group_count:
					acc[g] += cur[g][u]
			var total := 0.0
			for g in group_count:
				acc[g] = (1.0 - SEAM_LAMBDA) * cur[g][a] + SEAM_LAMBDA * acc[g] / float(count)
				total += acc[g]
			for g in group_count:
				nxt[g][a] = acc[g] / total if total > 1e-9 else 0.0
		var swap := cur
		cur = nxt
		nxt = swap
	for g in group_count:
		shares[g] = cur[g]
	return shares


## One share-blur step: swap shares with the neighbours across an edge (lambda).
static func _one_share(n: int, group_count: int) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = []
	for g in group_count:
		var s := PackedFloat32Array()
		s.resize(n)
		s.fill(1.0 / float(group_count))
		out.append(s)
	return out


## Set the blend shapes of one group from a slider value (0 Teen, 0.5 Regular,
static func apply_group(mi: MeshInstance3D, group: String, value: float, eased := false) -> void:
	if mi.mesh == null:
		return
	var w := BodyTypeTable.type_weights(value, eased)
	var wc := PackedFloat32Array([w.x, w.y, w.z])
	for t in 3:
		var idx: int = mi.find_blend_shape_by_name(shape_name(group, t))
		if idx >= 0 and idx < mi.get_blend_shape_count():
			mi.set_blend_shape_value(idx, wc[t])
	# the bind shapes (BodyTypeCharacter) follow the weight of their body type too
	for t in [BodyTypeTable.TYPE_TEEN, BodyTypeTable.TYPE_SUPERHERO]:
		var idx: int = mi.find_blend_shape_by_name(bind_shape_name(group, t))
		if idx >= 0 and idx < mi.get_blend_shape_count():
			mi.set_blend_shape_value(idx, wc[t])


## Copy only the standard vertex channels. Some imported meshes in the pack carry an
static func _standard_arrays(raw: Array) -> Array:
	const TEX_UV := 4
	const TEX_UV2 := 5
	var keep := [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_COLOR,
			TEX_UV, TEX_UV2, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS, Mesh.ARRAY_INDEX]
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	for i in keep:
		if i < raw.size() and raw[i] != null and raw[i].size() > 0:
			out[i] = raw[i]
	return out

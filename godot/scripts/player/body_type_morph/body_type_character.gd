## BodyTypeCharacter -- the body-type morph for one skinned character: builds a
## per-bone table from three rigs sharing one skeleton, rebuilds the meshes with
## body-type blend shapes, and drives the joints via BodyTypeModifier (value).

class_name BodyTypeCharacter
extends Node3D

enum MeshMode { MORPH_REGULAR, NEAREST_REAL, REAL_NEAR_TYPES }

const FADE_UNIFORM := "body_type_fade"

# Shader code -> Shader with the fade uniform (built once per code).
static var _fade_shaders := {}

@export var character_scene: PackedScene
@export var teen_scene: PackedScene
@export var superhero_scene: PackedScene
# Optional: a table built earlier (ResourceSaver) to skip the build at start.
@export var table: BodyTypeTable
# 0 = per axis everywhere, 1 = radial everywhere, 2 = per axis for torso and head, radial for limbs.
@export_enum("Anisotropic", "Isotropic", "Mixed") var thickness: int = 2
# Use the baked per-vertex corrections (BodyTypeCorrectives): at the Teen and the Superhero end the Regular mesh then lies on the real reference surface.
@export var use_correctives := true
# The correction data (null = the add-on's default file, when there is one).
@export var correctives: BodyTypeCorrectives
# Blend the skin weights towards those of the real Teen / Superhero mesh as well (needs the weights in the correction file; see "Skin weights" at the top).
@export var blend_weights := true:
	set(v):
		blend_weights = v
		if modifier != null:
			_prepare_weights()
			_weights_key = ""
			refresh_weights()
# How many mesh edges the influence of the part sliders is blurred across where two parts meet (0 = off; several groups only).
@export_range(0, 16) var seam_rings := 4
# Uniform scale of the whole character about the floor (1 = reference size).
@export_range(0.2, 5.0, 0.001) var height: float = 1.0:
	set(v):
		height = maxf(v, 0.01)
		if modifier != null:
			modifier.height = height
# Use the part groups Head / Torso / Arms / Legs instead of one "Body" group.
@export var part_groups: bool = false
# What is drawn: see the three modes at the top.
@export_enum("Morph Regular mesh", "Nearest real mesh", "Real mesh near the body types") var mesh_mode: int = MeshMode.MORPH_REGULAR:
	set(v):
		mesh_mode = clampi(v, 0, 2)
		_refresh_mesh_type()
# "Real mesh near the body types": the real mesh is shown up to this distance from 0, 0.5 and 1.
@export_range(0.0, 0.25, 0.005) var swap_window: float = 0.05:
	set(v):
		swap_window = clampf(v, 0.0, 0.25)
		_refresh_mesh_type()
# Seconds over which the outgoing mesh dissolves when the shown mesh changes (0 = at once).
@export_range(0.0, 1.0, 0.01) var cross_fade: float = 0.15
@export_range(0.0, 1.0, 0.001) var value: float = 0.5:
	set(v):
		value = clampf(v, 0.0, 1.0)
		if modifier != null:
			modifier.value = value
			_state_changed()
# Per-group overrides of `value` (only used with part_groups).
@export var group_values: Dictionary = {}:
	set(v):
		group_values = v
		if modifier != null:
			modifier.group_values = v
			_state_changed()
# Keep the soles on the floor of the Regular character at every slider position (see "Floor" at the top).
@export var feet_on_floor := true
# Scene of an animation library (see "Animations"); loaded by setup().
@export var animation_library: PackedScene
# Put the lowest sole point of every animation on the floor (30 ms per animation, once).
@export var ground_align := true
# Seconds over which a new ground alignment eases in after the sliders moved.
@export_range(0.0, 2.0, 0.01) var ground_blend: float = 0.25
# Seconds the sliders must rest before the ground alignment is measured again.
@export_range(0.0, 2.0, 0.01) var ground_delay: float = 0.15

var model: Node3D
var skeleton: Skeleton3D
var modifier: BodyTypeModifier
# Plays `animation_library` (load_animation_library).
var player: AnimationPlayer
# Mesh instances the blend shapes are driven on: the shown mesh set plus any attached prop (hairstyle, ...).
var mesh_instances: Array[MeshInstance3D] = []
# The Regular-based meshes built from `character_scene` (always present).
var base_meshes: Array[MeshInstance3D] = []
# The meshes of `base_meshes` as they were built (Regular weights); a mesh instance shows this one or a rebuild of it with other skin weights.
var built_meshes: Array = []
# Visibility the model came with, per base mesh.
var base_visible: Array[bool] = []
# Attached props: Regular-based, shown in every mesh mode.
var prop_meshes: Array[MeshInstance3D] = []
# Swapping modes: for every body type (BodyTypeTable.TYPE_*) the mesh instances that show it, matching `base_meshes` by index. Built on first use.
var meshes_by_type: Dictionary = {}
# Body type of the mesh set that is currently shown (BodyTypeTable.TYPE_*).
var active_type: int = BodyTypeTable.TYPE_REGULAR
# Fraction of the body's vertices that every part group owns (nearest mode).
var part_shares: Dictionary = {}
var groups: Dictionary = {}
var build_msec: int = 0
var swap_build_msec: int = 0
# Vertices of the base meshes that got a baked correction (0 without).
var corrected_vertices: int = 0
# Vertices whose skin weights change towards a body type, how many of them have weight on bones the Regular skin does not have, and how often and how long the meshes were rebuilt for the weights.
var weight_vertices: int = 0
var weight_partial: int = 0
var weight_rebuilds: int = 0
var weight_msec: int = 0
# Where the time of the mesh rebuilds went (microseconds, summed): "weights" (getting the arrays, weights and shapes ready), "add_surface", "sole", "apply".
var weight_profile: Dictionary = {}
# Lowest point of the Regular body in the rest pose (skeleton space): the floor the soles are kept on.
var floor_y: float = 0.0
# Height the soles were moved by in the last slider state (metres).
var sole_lift: float = 0.0
# How often the ground alignment was measured again after the sliders moved.
var ground_realigns: int = 0

# sole of the base meshes: vertex index and rest height of every low vertex, and per mesh (first index, count) and the height displacement of those vertices for every blend shape
var _sole_vertex := PackedInt32Array()
var _sole_y := PackedFloat32Array()
var _sole_span: Array[Vector2i] = []
var _sole_dy: Array = []                    # base mesh -> Array[PackedFloat32Array]
var _ground_dirty := false
var _ground_wait := 0.0
var _ground_shift := 0.0:
	set(v):
		_ground_shift = v
		_update_root_shift()
var _ground_tween: Tween
var _activated := false
var _fade_set := -1                       # mesh set that is dissolving
var _fade_saved := []                     # [MeshInstance3D, surface, earlier override]
var _fade_mats: Array[Material] = []
var _fade_alpha := 0.0:
	set(v):
		_fade_alpha = v
		for m in _fade_mats:
			set_fade(m, v)
var _fade_tween: Tween
var _fade_token := 0
# What the base meshes need to let their skin follow the slider, and the slider state (see _weights_state_key) the current meshes were built for.
var _weight_blends: Array[WeightBlend] = []
var _weights_key := ""
# Whether the skin binds are moved away from the poses as imported.
var _binds_moved := false

# A base mesh whose skin follows the slider: the mesh as it was built (Regular weights); for the vertices whose weights differ towards the Teen or the Superhero, the four bones and the three weight sets; per surface the mesh arrays, the weight sets as packed arrays and the bind shapes (_bind_shapes); and the skin binds as imported, with the bone and the part group of each.
class WeightBlend:
	extends RefCounted
	var mi: MeshInstance3D
	var own: ArrayMesh
	var first := PackedInt32Array()     # per surface: where its vertices start in the arrays
	var moving := PackedInt32Array()    # vertices whose weights change (index in their surface)
	var binds := PackedInt32Array()     # 4 per vertex: skin bind (-1 = none)
	var w0 := PackedFloat32Array()      # 4 per vertex: Regular weight
	var wt := PackedFloat32Array()      # Teen weight
	var ws := PackedFloat32Array()      # Superhero weight
	var b2b := PackedInt32Array()       # per skin bind: skeleton bone (-1 = none)
	var bind0: Array[Transform3D] = []  # per skin bind: pose as imported
	var bind_group := PackedInt32Array()  # per skin bind: part group of its bone (-1 = none)
	var arrays := []                   # per surface: the mesh arrays, bones of the moving vertices set
	var slots := []                    # per surface: 4 packed arrays, per vertex (Regular, Teen, Superhero weight)
	var bind_shapes := []              # per surface: two blend shapes per part group (Teen, Superhero)


# A weight difference below this does not make a vertex "moving".
const WEIGHT_EPS := 0.002


## Boot: set up when a scene is assigned, then fix the sole and refit the ground.
func _ready() -> void:
	if character_scene != null and modifier == null:
		setup()
	_ensure_sole()
	if modifier != null and floor_ready():
		_update_sole_lift()
		if player != null:
			# setup() ran outside the tree: the sole is known only now, after the animation player was made
			BodyTypeRetarget.set_floor(player, floor_y)
			BodyTypeRetarget.refit_sole(player)
			if player.assigned_animation != "":
				_mark_ground_dirty()


## Build everything: instantiate the base scene, swap in morphed meshes, add the modifier.
func setup() -> void:
	if modifier != null:
		return
	var t0 := Time.get_ticks_msec()
	if character_scene != null and model == null:
		model = character_scene.instantiate()
	var root: Node3D = model if model != null else self
	skeleton = BodyTypeBuilder.find_skeleton(root)
	if skeleton == null:
		push_error("%s: no Skeleton3D found" % name)
		return
	if table == null:
		table = BodyTypeBuilder.build(character_scene, teen_scene, superhero_scene, thickness)
	groups = BodyTypeTable.part_groups(table) if part_groups else {BodyTypeMesh.BODY_GROUP: BodyTypeMesh.body_rows(table)}
	table.groups = groups
	# Swap the meshes before the model enters the tree: a MeshInstance3D sizes its blend-shape weight array when it enters the tree, so values set earlier would be rejected (Godot 4.3).
	var swap: Array = []
	for mi in BodyTypeBuilder.find_skinned_meshes(root):
		if mi.skin != null:
			# the skin binds follow the slider (see blend_weights): not on the imported resource, which other instances of the scene share
			mi.skin = mi.skin.duplicate()
		swap.append([mi, BodyTypeMesh.build(mi.mesh, mi.skin, skeleton, table, groups, BodyTypeTable.TYPE_REGULAR, _build_opts())])
	for e in swap:
		var mi: MeshInstance3D = e[0]
		if mi.is_inside_tree():
			# already in the tree: re-enter it so the blend shapes are picked up
			var parent := mi.get_parent()
			var idx := mi.get_index()
			parent.remove_child(mi)
			mi.mesh = e[1]
			parent.add_child(mi)
			parent.move_child(mi, idx)
		else:
			mi.mesh = e[1]
		mesh_instances.append(mi)
	base_meshes = mesh_instances.duplicate()
	built_meshes.clear()
	for mi in base_meshes:
		built_meshes.append(mi.mesh)
	base_visible.clear()
	corrected_vertices = 0
	for mi in base_meshes:
		base_visible.append(mi.visible)
		if mi.mesh != null and mi.mesh.has_meta("body_type_corrected"):
			corrected_vertices += int(mi.mesh.get_meta("body_type_corrected"))
	_measure_part_shares()
	if model != null and not model.is_inside_tree():
		add_child(model)
	modifier = BodyTypeModifier.new()
	modifier.name = "BodyTypeModifier"
	skeleton.add_child(modifier)
	modifier.table = table
	modifier.value = value
	modifier.group_values = group_values
	modifier.height = height
	_prepare_weights()
	refresh_weights()
	build_msec = Time.get_ticks_msec() - t0
	_apply_meshes()
	_refresh_mesh_type()
	if is_inside_tree():
		_ensure_sole()
	_update_sole_lift()
	if animation_library != null:
		load_animation_library(animation_library)


## Options for building a Regular-based mesh: the corrections (default file)
func _build_opts() -> Dictionary:
	var opts := {}
	if use_correctives:
		if correctives == null:
			correctives = BodyTypeCorrectives.load_default()
		if correctives != null:
			opts[BodyTypeMesh.OPT_CORRECTIVES] = correctives
	if seam_rings > 0 and groups.size() > 1:
		opts[BodyTypeMesh.OPT_SEAM_RINGS] = seam_rings
	return opts


## The mesh and rig state changed (slider, part slider, mesh mode).
func _state_changed() -> void:
	# first: a rebuilt mesh starts with its blend shapes at zero
	refresh_weights()
	_apply_meshes()
	_update_sole_lift()
	_refresh_mesh_type()
	_mark_ground_dirty()


## ------------------------------------------------------------------- the skin
func _prepare_weights() -> void:
	_weight_blends.clear()
	weight_vertices = 0
	weight_partial = 0
	if table == null or skeleton == null:
		return
	var has_weights: bool = correctives != null and correctives.has_weights()
	var single: bool = groups.size() == 1
	var group_names: Array = groups.keys()
	var local_t := PackedVector3Array()       # joint offsets of the two ends, in their parent
	var local_h := PackedVector3Array()
	local_t.resize(skeleton.get_bone_count())
	local_h.resize(skeleton.get_bone_count())
	for b in skeleton.get_bone_count():
		var r := table.get_bone_index(skeleton.get_bone_name(b))
		if r >= 0:
			# the table's *_pos are global; the rig layer interpolates the *_local
			if table.teen_ok[r] == 1:
				local_t[b] = table.teen_local[r] - table.base_local[r]
			if table.superhero_ok[r] == 1:
				local_h[b] = table.superhero_local[r] - table.base_local[r]
	var shift_t: PackedVector3Array = _joint_shifts(local_t)      # global, rest pose
	var shift_h: PackedVector3Array = _joint_shifts(local_h)
	for i in base_meshes.size():
		var mi: MeshInstance3D = base_meshes[i]
		if mi.skin == null or i >= built_meshes.size() or built_meshes[i] == null \
				or (built_meshes[i] as Mesh).get_surface_count() == 0:
			continue
		var wb := WeightBlend.new()
		wb.mi = mi
		wb.own = built_meshes[i]
		var to_mesh := _relative_to(mi, skeleton).affine_inverse()
		var row_bind := {}                       # table row -> skin bind
		var bind_shift_t := PackedVector3Array()  # per skin bind: joint shift at the Teen end (mesh space)
		var bind_shift_h := PackedVector3Array()
		wb.b2b = BodyTypeBuilder.bind_to_bone(mi.skin, skeleton)
		for k in wb.b2b.size():
			wb.bind0.append(mi.skin.get_bind_pose(k))
			var g := -1
			if wb.b2b[k] >= 0:
				var row := table.get_bone_index(skeleton.get_bone_name(wb.b2b[k]))
				if row >= 0:
					row_bind[row] = k
					for gi in group_names.size():
						if (groups[group_names[gi]] as PackedInt32Array).has(row):
							g = gi
				bind_shift_t.append(to_mesh.basis * shift_t[wb.b2b[k]])
				bind_shift_h.append(to_mesh.basis * shift_h[wb.b2b[k]])
			else:
				bind_shift_t.append(Vector3.ZERO)
				bind_shift_h.append(Vector3.ZERO)
			wb.bind_group.append(g)
		for s in wb.own.get_surface_count():
			wb.first.append(wb.moving.size())
			var arrays: Array = BodyTypeMesh._standard_arrays(wb.own.surface_get_arrays(s))
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var n := verts.size()
			var skinned: bool = arrays[Mesh.ARRAY_WEIGHTS] != null and arrays[Mesh.ARRAY_BONES] != null
			var slots: Array = []
			var bones := PackedInt32Array()
			var own_w := PackedFloat32Array()
			if skinned:
				own_w = arrays[Mesh.ARRAY_WEIGHTS]
				bones = arrays[Mesh.ARRAY_BONES]
				wb.bind_shapes.append(_bind_shapes(own_w, bones, wb.bind_group, bind_shift_t, bind_shift_h,
						group_names.size()))
				if single:
					# a vertex that keeps its weights has the same entry in all three sets
					for k in 4:
						var slot := PackedVector3Array()
						slot.resize(n)
						for v in n:
							var w: float = own_w[v * 4 + k]
							slot[v] = Vector3(w, w, w)
						slots.append(slot)
			else:
				# not skinned: nothing follows the slider (the span stays empty)
				wb.bind_shapes.append([])
			if skinned and has_weights:
				for v in n:
					var r := correctives.find(verts[v])
					var changes := false
					if r >= 0:
						for k in 4:
							var a: float = correctives.w_own[r * 4 + k]
							if absf(correctives.w_teen[r * 4 + k] - a) > WEIGHT_EPS \
									or absf(correctives.w_hero[r * 4 + k] - a) > WEIGHT_EPS:
								changes = true
					if not changes:
						continue
					wb.moving.append(v)
					var sum_t := 0.0
					var sum_h := 0.0
					var bind := PackedInt32Array()
					for k in 4:
						# a bone the Regular skin does not have gets no weight
						var b: int = row_bind.get(correctives.rows[r * 4 + k], -1)
						bind.append(b)
						wb.binds.append(b)
						wb.w0.append(correctives.w_own[r * 4 + k])
						wb.wt.append(correctives.w_teen[r * 4 + k])
						wb.ws.append(correctives.w_hero[r * 4 + k])
						if b >= 0:
							sum_t += correctives.w_teen[r * 4 + k]
							sum_h += correctives.w_hero[r * 4 + k]
					# The other weight sets add up to one again over the bones the skin has; a set with no weight on any of them keeps the Regular weights.
					var keep_t := sum_t <= 1e-6
					var keep_h := sum_h <= 1e-6
					if (sum_t < 0.999 and not keep_t) or (sum_h < 0.999 and not keep_h):
						weight_partial += 1
					var norm_t := 0.0 if keep_t else 1.0 / sum_t
					var norm_h := 0.0 if keep_h else 1.0 / sum_h
					if single:
						for k in 4:
							var a: float = correctives.w_own[r * 4 + k]
							var et := a if keep_t else correctives.w_teen[r * 4 + k] * norm_t
							var eh := a if keep_h else correctives.w_hero[r * 4 + k] * norm_h
							# a typed local shares the packed array in the container; a cast would give a copy of the whole slot for every vertex
							var sk: PackedVector3Array = slots[k]
							sk[v] = Vector3(a, et, eh)
							if bind[k] >= 0:
								bones[v * 4 + k] = bind[k]
			wb.arrays.append(arrays)
			wb.slots.append(slots)
		_weight_blends.append(wb)
		weight_vertices += wb.moving.size()


## Where the rig layer puts every joint in the rest pose for local position
func _joint_shifts(local: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(skeleton.get_bone_count())
	for b in skeleton.get_bone_count():
		var parent := skeleton.get_bone_parent(b)
		out[b] = local[b] if parent < 0 \
				else out[parent] + skeleton.get_bone_global_rest(parent).basis * local[b]
	return out


## The two blend shapes of one surface for a part group (Teen, Superhero): per
static func _bind_shapes(own_w: PackedFloat32Array, own_b: PackedInt32Array, bind_group: PackedInt32Array, bind_shift_t: PackedVector3Array, bind_shift_h: PackedVector3Array, group_count: int) -> Array:
	var n := own_b.size() / 4
	var acc_t: Array = []       # per group: PackedVector3Array
	var acc_h: Array = []
	for g in group_count:
		var a := PackedVector3Array()
		a.resize(n)
		acc_t.append(a)
		var c := PackedVector3Array()
		c.resize(n)
		acc_h.append(c)
	for v in n:
		for k in 4:
			var w: float = own_w[v * 4 + k]
			if w <= 0.0:
				continue
			var bind: int = own_b[v * 4 + k]
			if bind < 0 or bind >= bind_group.size():
				continue
			var g: int = bind_group[bind]
			if g < 0:
				continue
			var at: PackedVector3Array = acc_t[g]
			var ah: PackedVector3Array = acc_h[g]
			at[v] += bind_shift_t[bind] * w
			ah[v] += bind_shift_h[bind] * w
	var out: Array = []
	for g in group_count:
		out.append(_shape_of(acc_t[g]))
		out.append(_shape_of(acc_h[g]))
	return out


## A blend shape array (the full channel list) that moves the vertices by
static func _shape_of(verts: PackedVector3Array) -> Array:
	var zero := PackedVector3Array()
	zero.resize(verts.size())
	var shape: Array = []
	shape.resize(Mesh.ARRAY_MAX)
	shape[Mesh.ARRAY_VERTEX] = verts
	shape[Mesh.ARRAY_NORMAL] = zero
	return shape


## Bring the Regular meshes in line with the slider state as it is now (see
func refresh_weights() -> void:
	if _weight_blends.is_empty():
		return
	var key := _weights_state_key()
	if key == _weights_key:
		return
	_weights_key = key
	var t0 := Time.get_ticks_msec()
	var tw: Array[Vector3] = []        # per group: Teen, Regular, Superhero weight
	var off_centre := false
	for g in groups:
		var w := BodyTypeTable.type_weights(float(group_values.get(g, value)), table.ease_slider)
		tw.append(w)
		off_centre = off_centre or w.x > 0.0 or w.z > 0.0
	var rebuilt := false
	for wb in _weight_blends:
		if blend_weights and off_centre:
			wb.mi.mesh = _blended_mesh(wb, tw)
			weight_rebuilds += 1
			rebuilt = true
		elif wb.mi.mesh != wb.own:
			wb.mi.mesh = wb.own
			rebuilt = true
	_update_binds(blend_weights)
	weight_msec = Time.get_ticks_msec() - t0
	var t1 := Time.get_ticks_usec()
	if rebuilt and floor_ready():
		# the soles follow the blend shapes, which are other ones now
		_sole_shapes()
	_apply_meshes()
	if rebuilt:
		_profile("sole", Time.get_ticks_usec() - t1)


## Accumulate one microsecond measurement into the weight-profile table.
func _profile(phase: String, usec: int) -> void:
	weight_profile[phase] = int(weight_profile.get(phase, 0)) + usec


## The slider state the current meshes were built for; a change forces a rebuild.
func _weights_state_key() -> String:
	var key := "%.6f" % value
	for g in groups:
		key += "|%.6f" % float(group_values.get(g, value))
	return key


## Let the skin binds follow the joints. With the Regular binds a vertex turns
func _update_binds(follow: bool) -> void:
	if modifier == null or skeleton == null:
		return
	if not follow and not _binds_moved:
		return
	var shift := PackedVector3Array()
	if follow:
		shift = _joint_shifts(modifier.rest_offsets(skeleton))
	for wb in _weight_blends:
		var skin: Skin = wb.mi.skin
		if skin == null:
			continue
		var to_mesh := _relative_to(wb.mi, skeleton).affine_inverse()
		for k in skin.get_bind_count():
			var pose: Transform3D = wb.bind0[k]
			var b: int = wb.b2b[k] if k < wb.b2b.size() else -1
			if follow and b >= 0:
				pose = pose * Transform3D(Basis(), -(to_mesh.basis * shift[b]))
			skin.set_bind_pose(k, pose)
	_binds_moved = follow


## `own` with the skin weights of the slider state (and, one slider for the
func _blended_mesh(wb: WeightBlend, tw: Array[Vector3]) -> ArrayMesh:
	var own: ArrayMesh = wb.own
	var shares: Array = own.get_meta("body_type_shares", [])
	var shapes_in: Array = own.get_meta("body_type_shapes", [])
	var out := ArrayMesh.new()
	for b in own.get_blend_shape_count():
		out.add_blend_shape(own.get_blend_shape_name(b))
	for gi in groups.size():
		for t in [BodyTypeTable.TYPE_TEEN, BodyTypeTable.TYPE_SUPERHERO]:
			out.add_blend_shape(BodyTypeMesh.bind_shape_name(groups.keys()[gi], t))
	var all_out: Array = []
	for s in own.get_surface_count():
		var ta := Time.get_ticks_usec()
		var arrays: Array
		var shapes_own: Array = shapes_in[s] if s < shapes_in.size() else own.surface_get_blend_shape_arrays(s)
		var share_s: Array = shares[s] if s < shares.size() else []
		if shares.is_empty() and not wb.slots[s].is_empty():
			# one slider for the whole body: engine bulk operations
			arrays = wb.arrays[s]
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			arrays[Mesh.ARRAY_WEIGHTS] = _weights_fast(wb.slots[s], verts.size(), tw[0])
		else:
			arrays = BodyTypeMesh._standard_arrays(own.surface_get_arrays(s))
			_blend_surface(wb, s, arrays, tw, share_s)
		var shapes: Array = shapes_own.duplicate()
		if s < wb.bind_shapes.size():
			shapes.append_array(wb.bind_shapes[s])
		var tb := Time.get_ticks_usec()
		all_out.append(shapes)
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, shapes)
		out.surface_set_material(s, own.surface_get_material(s))
		_profile("weights", tb - ta)
		_profile("add_surface", Time.get_ticks_usec() - tb)
	for m in own.get_meta_list():
		out.set_meta(m, own.get_meta(m))
	if not shapes_in.is_empty():
		out.set_meta("body_type_shapes", all_out)
	return out


## The skin weights of a whole surface for one slider state (w = Teen,
static func _weights_fast(slots: Array, n: int, w: Vector3) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if n <= 0:
		return out
	var b := Basis()
	b.x = Vector3(w.y, 0.0, 0.0)
	b.y = Vector3(w.x, 0.0, 0.0)
	b.z = Vector3(w.z, 0.0, 0.0)
	var xform := Transform3D(b, Vector3.ZERO)
	var blank := PackedByteArray()
	blank.resize(n * 16)
	var sheet := Image.create_from_data(n, 4, false, Image.FORMAT_RF, blank)
	for k in 4:
		var sk: PackedVector3Array = slots[k]
		var o: PackedVector3Array = xform * sk
		var img := Image.create_from_data(n, 1, false, Image.FORMAT_RGBF, o.to_byte_array())
		img.convert(Image.FORMAT_RF)                 # the mix of every vertex
		sheet.blit_rect(img, Rect2i(0, 0, n, 1), Vector2i(0, 3 - k))
	sheet.rotate_90(CLOCKWISE)                       # four slots of a vertex in a row
	return sheet.get_data().to_float32_array()


## Per-vertex loops for part sliders: the skin weights of every moving vertex
func _blend_surface(wb: WeightBlend, s: int, arrays: Array, tw: Array[Vector3], shares: Array) -> void:
	var from: int = wb.first[s]
	var to: int = wb.first[s + 1] if s + 1 < wb.first.size() else wb.moving.size()
	if from >= to:
		return
	var bones := (arrays[Mesh.ARRAY_BONES] as PackedInt32Array).duplicate()
	var weights := (arrays[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array).duplicate()
	var single: bool = shares.is_empty()
	var t := tw[0].x
	var r := tw[0].y
	var h := tw[0].z
	var moving := wb.moving
	var binds := wb.binds
	var w0 := wb.w0
	var wt := wb.wt
	var ws := wb.ws
	var blend := [0.0, 0.0, 0.0, 0.0]
	# typed locals of the share arrays: a cast per vertex would copy them every time
	var share_arr: Array[PackedFloat32Array] = []
	for gj in shares.size():
		share_arr.append(shares[gj])
	for i in range(from, to):
		var v: int = moving[i]
		if not single:
			# with part sliders every vertex has its own mix of the group values
			t = 0.0
			r = 0.0
			h = 0.0
			for gi in share_arr.size():
				var sh: float = share_arr[gi][v]
				t += sh * tw[gi].x
				r += sh * tw[gi].y
				h += sh * tw[gi].z
		var sum := 0.0
		for k in 4:
			var j := i * 4 + k
			var w := r * w0[j] + t * wt[j] + h * ws[j]
			if binds[j] < 0:
				w = 0.0
			blend[k] = w
			sum += w
		if sum > 1e-6:
			var norm := 1.0 / sum
			for k in 4:
				weights[v * 4 + k] = blend[k] * norm
				bones[v * 4 + k] = binds[i * 4 + k] if binds[i * 4 + k] >= 0 else 0
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights


## Push the current group weights onto every shown mesh instance and prop.
func _apply_meshes() -> void:
	for mi in mesh_instances:
		for g in groups:
			BodyTypeMesh.apply_group(mi, g, float(group_values.get(g, value)), table.ease_slider)


## Show the mesh set that fits the slider state (swapping modes).
func _refresh_mesh_type() -> void:
	if modifier == null:
		return
	if mesh_mode == MeshMode.MORPH_REGULAR:
		if meshes_by_type.has(BodyTypeTable.TYPE_REGULAR):
			_activate(BodyTypeTable.TYPE_REGULAR)
		return
	var first: bool = meshes_by_type.is_empty()
	_ensure_mesh_sets()
	var t := _mesh_type_for_state()
	if first:
		_warm_up()
	if meshes_by_type.has(t):
		_activate(t)


## Body type whose real mesh is shown for the current slider state.
func _mesh_type_for_state() -> int:
	var effective := {}
	for g in groups:
		effective[g] = float(group_values.get(g, value))
	if mesh_mode == MeshMode.REAL_NEAR_TYPES:
		if effective.is_empty():
			return BodyTypeTable.TYPE_REGULAR
		var all_teen := true
		var all_hero := true
		for g in effective:
			var e: float = effective[g]
			all_teen = all_teen and e <= swap_window
			all_hero = all_hero and e >= 1.0 - swap_window
		if all_teen:
			return BodyTypeTable.TYPE_TEEN
		if all_hero:
			return BodyTypeTable.TYPE_SUPERHERO
		return BodyTypeTable.TYPE_REGULAR
	var shares := part_shares
	if shares.is_empty():
		shares = {BodyTypeMesh.BODY_GROUP: 1.0}
		effective = {BodyTypeMesh.BODY_GROUP: value}
	return BodyTypeTable.closest_type(effective, shares, table.ease_slider, active_type)

## Build the Teen and Superhero mesh sets once, on first use (swapping modes).
func _ensure_mesh_sets() -> void:
	if not meshes_by_type.is_empty():
		return
	var t0 := Time.get_ticks_msec()
	meshes_by_type[BodyTypeTable.TYPE_REGULAR] = base_meshes
	meshes_by_type[BodyTypeTable.TYPE_TEEN] = _build_mesh_set(teen_scene, BodyTypeTable.TYPE_TEEN)
	meshes_by_type[BodyTypeTable.TYPE_SUPERHERO] = _build_mesh_set(superhero_scene, BodyTypeTable.TYPE_SUPERHERO)
	swap_build_msec = Time.get_ticks_msec() - t0


## Build the meshes of one reference body type with blend shapes relative to
func _build_mesh_set(scene: PackedScene, type: int) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if scene == null:
		out.assign(base_meshes)
		return out
	var node: Node3D = scene.instantiate()
	var pairs := {}
	var free_src: Array[MeshInstance3D] = []
	for r in BodyTypeBuilder.find_skinned_meshes(node):
		var owner := -1
		for i in base_meshes.size():
			if not pairs.has(i) and base_meshes[i].name == r.name:
				owner = i
				break
		if owner >= 0:
			pairs[owner] = r
		else:
			free_src.append(r)
	var free_base: Array[int] = []
	for i in base_meshes.size():
		if not pairs.has(i):
			free_base.append(i)
	free_base.sort_custom(func(a: int, b: int) -> bool: return _vertex_count(base_meshes[a]) > _vertex_count(base_meshes[b]))
	free_src.sort_custom(func(a: MeshInstance3D, b: MeshInstance3D) -> bool: return _vertex_count(a) > _vertex_count(b))
	for i in free_base.size():
		if i < free_src.size():
			pairs[free_base[i]] = free_src[i]
	for i in base_meshes.size():
		var base_mi := base_meshes[i]
		var src: MeshInstance3D = pairs.get(i)
		var mi := MeshInstance3D.new()
		mi.name = "%s_%s" % [base_mi.name, BodyTypeTable.TYPE_NAMES[type]]
		# The pack's skinned meshes are children of the skeleton; keep the same place so that mesh space and skeleton space stay the same.
		mi.transform = _relative_to(base_mi, skeleton)
		mi.mesh = base_mi.mesh
		mi.skin = base_mi.skin
		if src != null:
			mi.mesh = BodyTypeMesh.build(src.mesh, src.skin, skeleton, table, groups, type)
			mi.skin = src.skin
		else:
			# no counterpart in the reference: a Regular-based copy of that part
			mi.mesh = BodyTypeMesh.build(base_mi.mesh, base_mi.skin, skeleton, table, groups,
					BodyTypeTable.TYPE_REGULAR, _build_opts())
		mi.skeleton = NodePath("..")
		mi.visible = false
		skeleton.add_child(mi)
		out.append(mi)
	node.free()
	return out


## Show one mesh set, dissolve the outgoing one, and re-target the blend driving.
func _activate(type: int) -> void:
	if not meshes_by_type.has(type):
		return
	if _activated and type == active_type:
		return
	# The outgoing set was last given the blend values that caused this switch (_state_changed), so it dissolves in exactly the pose it had on screen.
	var from := active_type
	var fade: bool = _activated and cross_fade > 0.0 and meshes_by_type.has(from) and is_inside_tree() and _can_fade(from)
	_end_fade()
	active_type = type
	_activated = true
	for typ in meshes_by_type:
		_show_set(typ, typ == type)
	mesh_instances.assign(meshes_by_type[type])
	mesh_instances.append_array(prop_meshes)
	_apply_meshes()
	if fade:
		_start_fade(from, 1.0)


## Show or hide one mesh set; the Regular set keeps its imported visibilities.
func _show_set(typ: int, on: bool) -> void:
	var set: Array[MeshInstance3D] = meshes_by_type[typ]
	for i in set.size():
		# The Regular meshes keep the visibility the model came with; the others are shown only while they are the active set.
		set[i].visible = on and (base_visible[i] if typ == BodyTypeTable.TYPE_REGULAR else true)


## ---------------------------------------------------------------- cross-fade
func _can_fade(typ: int) -> bool:
	for mi in meshes_by_type[typ]:
		if typ == BodyTypeTable.TYPE_REGULAR and not base_visible[base_meshes.find(mi)]:
			continue
		if mi.mesh == null or mi.material_override != null:
			return false
		for s in mi.mesh.get_surface_count():
			var m: Material = mi.get_surface_override_material(s)
			if m == null:
				m = mi.mesh.surface_get_material(s)
			if not (m is ShaderMaterial or m is BaseMaterial3D):
				return false
	return true


## Keep the mesh set `typ` visible and dissolve it over `cross_fade` seconds
func _start_fade(typ: int, alpha: float) -> void:
	_fade_set = typ
	_fade_token += 1
	_fade_saved.clear()
	_fade_mats.clear()
	var set: Array[MeshInstance3D] = meshes_by_type[typ]
	for i in set.size():
		if typ == BodyTypeTable.TYPE_REGULAR and not base_visible[i]:
			continue
		set[i].visible = true
		for s in set[i].mesh.get_surface_count():
			var earlier: Material = set[i].get_surface_override_material(s)
			var m: Material = fade_material(earlier if earlier != null else set[i].mesh.surface_get_material(s))
			_fade_saved.append([set[i], s, earlier])
			set[i].set_surface_override_material(s, m)
			if m != null:
				_fade_mats.append(m)
	_fade_alpha = alpha
	if alpha <= 0.0:
		return
	_fade_tween = create_tween()
	_fade_tween.tween_property(self, "_fade_alpha", 0.0, cross_fade)
	_fade_tween.tween_callback(_end_fade)


## End a dissolve at once: materials back, mesh set hidden.
func _end_fade() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = null
	for e in _fade_saved:
		(e[0] as MeshInstance3D).set_surface_override_material(e[1], e[2])
	_fade_saved.clear()
	_fade_mats.clear()
	if _fade_set >= 0 and meshes_by_type.has(_fade_set):
		_show_set(_fade_set, _fade_set == active_type)
	_fade_set = -1


## Draw the other mesh sets once, fully transparent, so that their fade
func _warm_up() -> void:
	if not is_inside_tree():
		return
	for typ in meshes_by_type:
		if typ == active_type or not _can_fade(typ):
			continue
		_start_fade(typ, 0.0)
		var token := _fade_token
		await get_tree().process_frame
		await get_tree().process_frame
		if token == _fade_token:
			_end_fade()


## A copy of `source` that dissolves: the fade uniform is added to a copy of
static func fade_material(source: Material) -> Material:
	if source is ShaderMaterial:
		var sm := source as ShaderMaterial
		var sh := fade_shader(sm.shader)
		if sh == null:
			return null
		var out := ShaderMaterial.new()
		out.shader = sh
		for u in sm.shader.get_shader_uniform_list():
			out.set_shader_parameter(u.name, sm.get_shader_parameter(u.name))
		return out
	if source is BaseMaterial3D:
		var out := (source as BaseMaterial3D).duplicate() as BaseMaterial3D
		out.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		return out
	return null


## Set the fade alpha on one material (shader uniform or albedo alpha).
static func set_fade(mat: Material, alpha: float) -> void:
	if mat is ShaderMaterial:
		(mat as ShaderMaterial).set_shader_parameter(FADE_UNIFORM, alpha)
	elif mat is BaseMaterial3D:
		var b := mat as BaseMaterial3D
		var c := b.albedo_color
		c.a = alpha
		b.albedo_color = c


## The source shader with the fade uniform added; cached per shader code.
static func fade_shader(shader: Shader) -> Shader:
	if shader == null:
		return null
	var code := shader.code
	if _fade_shaders.has(code):
		return _fade_shaders[code]
	var out: Shader = null
	var made := _fade_code(code)
	if made != "":
		out = Shader.new()
		out.code = made
	_fade_shaders[code] = out
	return out


## `code` with a uniform "body_type_fade" and "ALPHA = body_type_fade;" as the
static func _fade_code(code: String) -> String:
	var f := code.find("void fragment")
	if f < 0:
		return ""
	var open := code.find("{", f)
	if open < 0:
		return ""
	var depth := 0
	var end := -1
	for i in range(open, code.length()):
		if code[i] == "{":
			depth += 1
		elif code[i] == "}":
			depth -= 1
			if depth == 0:
				end = i
				break
	if end < 0:
		return ""
	# uniforms come after shader_type and render_mode
	var head := code.find("shader_type")
	var at := code.find(";", head)
	var r := code.find("render_mode")
	if r >= 0:
		at = code.find(";", r)
	if head < 0 or at < 0:
		return ""
	var uniform := "\nuniform float %s : hint_range(0.0, 1.0) = 1.0;\n" % FADE_UNIFORM
	return code.substr(0, at + 1) + uniform + code.substr(at + 1, end - at - 1) + "\n\tALPHA = %s;\n" % FADE_UNIFORM + code.substr(end)


## ------------------------------------------------------------------- the sole
func floor_ready() -> bool:
	return not _sole_y.is_empty()


## Collect the low part of the Regular feet: its rest heights and what every
func _ensure_sole(force := false) -> void:
	if (floor_ready() and not force) or modifier == null or not is_inside_tree():
		return
	var lowest := 1e9
	for mi in base_meshes:
		if mi.mesh == null or mi.mesh.get_surface_count() == 0:
			continue
		var to_sk := _relative_to(mi, skeleton)
		var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for v in verts.size():
			lowest = minf(lowest, (to_sk * verts[v]).y)
	if lowest >= 1e8:
		return
	floor_y = lowest
	_sole_span.clear()
	_sole_vertex.clear()
	_sole_y.clear()
	for mi in base_meshes:
		var first := _sole_y.size()
		if mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var to_sk := _relative_to(mi, skeleton)
			var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			for v in verts.size():
				var y := (to_sk * verts[v]).y
				if y <= lowest + 0.04:
					_sole_vertex.append(v)
					_sole_y.append(y)
		_sole_span.append(Vector2i(first, _sole_y.size() - first))
	_sole_shapes()
	# the height slider scales about the floor the soles stand on
	modifier.height_pivot = Vector3(0.0, floor_y, 0.0)


## What every blend shape of the meshes as they are now does to the sole
func _sole_shapes() -> void:
	_sole_dy.clear()
	for m in base_meshes.size():
		var mi: MeshInstance3D = base_meshes[m]
		var span: Vector2i = _sole_span[m] if m < _sole_span.size() else Vector2i(0, 0)
		var shapes: Array[PackedFloat32Array] = []
		var count: int = mi.mesh.get_blend_shape_count() if mi.mesh != null else 0
		if span.y > 0 and count > 0:
			var arrays: Array = BodyTypeMesh.shape_vertices(mi.mesh, 0)
			if arrays.size() == count:
				var to_sk := _relative_to(mi, skeleton)
				for s in count:
					var dv: PackedVector3Array = arrays[s]
					var dy := PackedFloat32Array()
					dy.resize(span.y)
					for i in span.y:
						dy[i] = (to_sk.basis * dv[_sole_vertex[span.x + i]]).y
					shapes.append(dy)
		_sole_dy.append(shapes)


## Height of the lowest sole vertex with the blend shapes as they are set now.
func _sole_lowest() -> float:
	var low := 1e9
	for m in _sole_dy.size():
		var shapes: Array[PackedFloat32Array] = _sole_dy[m]
		if shapes.is_empty():
			continue
		var span := _sole_span[m]
		var w := PackedFloat32Array()
		for s in shapes.size():
			w.append(base_meshes[m].get_blend_shape_value(s))
		for i in span.y:
			var y := _sole_y[span.x + i]
			for s in shapes.size():
				if w[s] != 0.0:
					y += w[s] * shapes[s][i]
			low = minf(low, y)
	return low


## Keep the soles where the Regular character has them (see "Floor").
func _update_sole_lift() -> void:
	if not floor_ready() and is_inside_tree():
		_ensure_sole()
	sole_lift = 0.0
	if feet_on_floor and floor_ready():
		var low := _sole_lowest()
		if low < 1e8:
			sole_lift = floor_y - low
	_update_root_shift()


## Root shift = sole lift plus ground blend, unless an aligned animation owns the floor.
func _update_root_shift() -> void:
	if modifier != null:
		# With an aligned animation the lowest sole point of the animation is on the floor already; the lift of the rest pose would come on top of it.
		var lift := 0.0 if _aligned() else sole_lift
		modifier.root_shift = Vector3(0.0, lift + _ground_shift, 0.0)


## True while an aligned animation is assigned to the retarget player.
func _aligned() -> bool:
	return player != null and ground_align and player.assigned_animation != ""


## --------------------------------------------------------------- animations
func load_animation_library(scene: PackedScene) -> AnimationPlayer:
	if skeleton == null or scene == null:
		return null
	player = BodyTypeRetarget.setup(model, skeleton, scene, "", ground_align, base_meshes)
	if player == null:
		return null
	BodyTypeRetarget.set_pose_provider(player, Callable(self, "_pose_globals"))
	BodyTypeRetarget.set_floor(player, floor_y)
	return player


## Poses the skin gets for the ground alignment: animation plus joint layer.
func _pose_globals(sk: Skeleton3D) -> Array[Transform3D]:
	if modifier == null:
		return []
	return modifier.eval_globals(sk)


## Names of the library's animations.
func animation_names() -> PackedStringArray:
	return BodyTypeRetarget.animation_list(player)


## Play a library animation: `time` seconds into it (negative = from the
func play_animation(name: String, time := -1.0, paused := false) -> void:
	if player == null:
		return
	# the sole the alignment watches follows the blend shapes, which may have changed since the last measurement
	BodyTypeRetarget.refit_sole(player)
	if _ground_dirty:
		# the alignment of every animation was made for an earlier slider state
		_ground_dirty = false
		BodyTypeRetarget.reset_ground(player)
	BodyTypeRetarget.play(player, name, time, paused)
	_update_root_shift()


## Stop the retarget player and settle the root shift.
func stop_animation() -> void:
	if player != null:
		player.stop()
		_update_root_shift()


## The assigned animation name; empty when nothing is loaded.
func current_animation() -> String:
	return player.assigned_animation if player != null else ""


## The sliders moved while an animation is assigned: measure its ground
func _mark_ground_dirty() -> void:
	if player == null or not ground_align:
		return
	_ground_dirty = true
	_ground_wait = ground_delay
	set_process(true)


## After the sliders rest, re-measure the current animation ground alignment.
func _process(delta: float) -> void:
	if not _ground_dirty:
		set_process(false)
		return
	_ground_wait -= delta
	if _ground_wait <= 0.0:
		refresh_ground_alignment()


## Measure the ground alignment of the current animation for the slider state
func refresh_ground_alignment(blend := -1.0) -> float:
	_ground_dirty = false
	set_process(false)
	if player == null or not ground_align:
		return 0.0
	var name := player.assigned_animation
	if name == "":
		BodyTypeRetarget.reset_ground(player)
		return 0.0
	BodyTypeRetarget.refit_sole(player)
	var was_playing := player.is_playing()
	var at := player.current_animation_position
	var before := BodyTypeRetarget.ground_offset(player, name)
	BodyTypeRetarget.reset_ground(player)
	var now := BodyTypeRetarget.align_to_ground(player, name)
	ground_realigns += 1
	player.play(name)
	player.seek(at, true)
	if not was_playing:
		player.pause()
	_start_ground_blend(before - now, blend)
	return now - before


## Ease the character from the old ground alignment to the new one.
func _start_ground_blend(diff: float, blend: float) -> void:
	var t := ground_blend if blend < 0.0 else blend
	if _ground_tween != null and _ground_tween.is_valid():
		_ground_tween.kill()
		_ground_tween = null
	_ground_shift = diff
	if t > 0.0 and is_inside_tree():
		_ground_tween = create_tween()
		_ground_tween.tween_property(self, "_ground_shift", 0.0, t).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	else:
		_ground_shift = 0.0


## --------------------------------------------------------------- everything else
func _measure_part_shares() -> void:
	part_shares = {}
	if skeleton == null or base_meshes.is_empty() or groups.is_empty():
		return
	var body: MeshInstance3D = null
	for mi in base_meshes:
		if mi.mesh != null and mi.mesh.get_surface_count() > 0 and (body == null or _vertex_count(mi) > _vertex_count(body)):
			body = mi
	if body == null:
		return
	var arrays: Array = body.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if bones == null or weights == null or bones.size() != verts.size() * 4:
		return
	var b2b := BodyTypeBuilder.bind_to_bone(body.skin, skeleton)
	var counts := {}
	for g in groups:
		counts[g] = 0
	var total := 0
	for v in verts.size():
		var best := 0
		for k in 4:
			if weights[v * 4 + k] > weights[v * 4 + best]:
				best = k
		var row := b2b[bones[v * 4 + best]]
		for g in groups:
			if (groups[g] as PackedInt32Array).has(row):
				counts[g] += 1
				total += 1
				break
	if total > 0:
		for g in counts:
			part_shares[g] = float(counts[g]) / float(total)


## Vertex count of surface 0 of a mesh instance.
func _vertex_count(mi: MeshInstance3D) -> int:
	if mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return 0
	return (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


## Transform of `node` relative to `ancestor`, both inside the same subtree
static func _relative_to(node: Node3D, ancestor: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != ancestor:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## Attach a skinned prop of the pack (hairstyle, beard, ...) so that it follows
func attach_skinned(prop_scene: PackedScene) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if modifier == null:
		setup()
	if skeleton == null or prop_scene == null:
		return out
	var prop: Node = prop_scene.instantiate()
	for src in BodyTypeBuilder.find_skinned_meshes(prop):
		var mi := MeshInstance3D.new()
		mi.name = src.name
		mi.transform = src.transform
		mi.mesh = BodyTypeMesh.build(src.mesh, src.skin, skeleton, table, groups, BodyTypeTable.TYPE_REGULAR, _build_opts())
		mi.skin = src.skin
		mi.skeleton = NodePath("..")
		skeleton.add_child(mi)
		mesh_instances.append(mi)
		prop_meshes.append(mi)
		out.append(mi)
	prop.free()
	_apply_meshes()
	return out


## Rest-pose vertices of a mesh instance including its current blend shapes
func morphed_rest_vertices(mi: MeshInstance3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	if mi.mesh == null:
		return out
	var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	out.resize(verts.size())
	for v in verts.size():
		out[v] = verts[v]
	for idx in mi.get_blend_shape_count():
		var w: float = mi.get_blend_shape_value(idx)
		if w == 0.0:
			continue
		var arrays: Array = BodyTypeMesh.shape_vertices(mi.mesh, 0)
		if idx >= arrays.size():
			continue
		var dv: PackedVector3Array = arrays[idx]
		for v in verts.size():
			out[v] += dv[v] * w
	return out

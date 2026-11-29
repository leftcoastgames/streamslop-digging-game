## BodyTypeTable -- per-bone morph data: each reference joint position as a
## local offset from its parent, per-axis thickness scales measured from the
## reference meshes, ok flags for missing parts, named groups, slider easing.

class_name BodyTypeTable
extends Resource

const TEEN := 0
const SUPERHERO := 1

# Body types a shown mesh can be based on.
const TYPE_TEEN := 0
const TYPE_REGULAR := 1
const TYPE_SUPERHERO := 2
const TYPE_NAMES := ["Teen", "Regular", "Superhero"]

@export var bone_names: PackedStringArray = PackedStringArray()
@export var parents: PackedInt32Array = PackedInt32Array()
# Joint positions in skeleton space (global rest of each reference rig).
@export var base_pos: PackedVector3Array = PackedVector3Array()
@export var teen_pos: PackedVector3Array = PackedVector3Array()
@export var superhero_pos: PackedVector3Array = PackedVector3Array()
# Joint offset from the parent joint, in the parent's rest frame (what is applied).
@export var base_local: PackedVector3Array = PackedVector3Array()
@export var teen_local: PackedVector3Array = PackedVector3Array()
@export var superhero_local: PackedVector3Array = PackedVector3Array()
# Per-axis scale in the base bone frame.
@export var teen_scale: PackedVector3Array = PackedVector3Array()
@export var superhero_scale: PackedVector3Array = PackedVector3Array()
# 1 where the reference body type has usable data for the bone, else 0.
@export var teen_ok: PackedByteArray = PackedByteArray()
@export var superhero_ok: PackedByteArray = PackedByteArray()
# Optional named bone groups (rows of this table) for independent sliders.
@export var groups: Dictionary = {}
# Smoothstep the slider so the body eases into the Teen, Regular and Superhero shapes (see above).
@export var ease_slider := true


## x = Teen weight, y = Superhero weight. Both are never non-zero at once.
static func weights(value: float, eased := false) -> Vector2:
	var v := clampf(value, 0.0, 1.0)
	var teen := clampf(1.0 - 2.0 * v, 0.0, 1.0)
	var superhero := clampf(2.0 * v - 1.0, 0.0, 1.0)
	if eased:
		teen = teen * teen * (3.0 - 2.0 * teen)
		superhero = superhero * superhero * (3.0 - 2.0 * superhero)
	return Vector2(teen, superhero)


## Blend weights of all three body types for one slider value:
static func type_weights(value: float, eased := false) -> Vector3:
	var w := weights(value, eased)
	return Vector3(w.x, 1.0 - w.x - w.y, w.y)


## Per-axis scale of body type `type` relative to body type `base` for one table
func scale_between(base: int, type: int, row: int) -> Vector3:
	if base == type or row < 0 or row >= bone_names.size():
		return Vector3.ONE
	var sb := _absolute_scale(base, row)
	var st := _absolute_scale(type, row)
	return Vector3(st.x / maxf(sb.x, 1e-4), st.y / maxf(sb.y, 1e-4), st.z / maxf(sb.z, 1e-4))


## The absolute per-axis scale of a row toward one body type (ONE when absent).
func _absolute_scale(type: int, row: int) -> Vector3:
	if type == TYPE_TEEN and teen_ok[row] == 1:
		return teen_scale[row]
	if type == TYPE_SUPERHERO and superhero_ok[row] == 1:
		return superhero_scale[row]
	return Vector3.ONE


## Which real mesh represents a set of slider values best.
static func closest_type(part_values: Dictionary, part_shares: Dictionary, eased := false, current := -1, margin := 0.0) -> int:
	var score := [0.0, 0.0, 0.0]
	for part in part_shares:
		var share: float = part_shares[part]
		var w := type_weights(float(part_values.get(part, 0.5)), eased)
		score[TYPE_TEEN] += share * w.x
		score[TYPE_REGULAR] += share * w.y
		score[TYPE_SUPERHERO] += share * w.z
	var best := -1
	for t in 3:
		if t == current:
			continue
		if best < 0 or score[t] > score[best]:
			best = t
	if current >= 0 and current < 3 and score[current] + margin >= score[best]:
		return current
	return best


## Target local offsets and per-axis scales for one slider value (all bones).
func sample(value: float, out_local: PackedVector3Array, out_scale: PackedVector3Array) -> void:
	var w := weights(value, ease_slider)
	var n := bone_names.size()
	out_local.resize(n)
	out_scale.resize(n)
	for i in n:
		var l := base_local[i]
		var s := Vector3.ONE
		if w.x > 0.0 and teen_ok[i] == 1:
			l = l.lerp(teen_local[i], w.x)
			s = s.lerp(teen_scale[i], w.x)
		if w.y > 0.0 and superhero_ok[i] == 1:
			l = l.lerp(superhero_local[i], w.y)
			s = s.lerp(superhero_scale[i], w.y)
		out_local[i] = l
		out_scale[i] = s


## Same, with one slider value per bone (for independent group sliders).
func sample_per_bone(values: PackedFloat32Array, out_local: PackedVector3Array, out_scale: PackedVector3Array) -> void:
	var n := bone_names.size()
	out_local.resize(n)
	out_scale.resize(n)
	for i in n:
		var l := base_local[i]
		var s := Vector3.ONE
		var w := weights(values[i], ease_slider)
		if w.x > 0.0 and teen_ok[i] == 1:
			l = l.lerp(teen_local[i], w.x)
			s = s.lerp(teen_scale[i], w.x)
		if w.y > 0.0 and superhero_ok[i] == 1:
			l = l.lerp(superhero_local[i], w.y)
			s = s.lerp(superhero_scale[i], w.y)
		out_local[i] = l
		out_scale[i] = s


## Row index of a bone name (-1 when absent).
func get_bone_index(bone_name: String) -> int:
	return bone_names.find(bone_name)


## Independent-slider groups by bone name (Godot humanoid names of this rig):
static func part_groups(table: BodyTypeTable) -> Dictionary:
	var out := {
		"Head": PackedInt32Array(),
		"Torso": PackedInt32Array(),
		"Arms": PackedInt32Array(),
		"Legs": PackedInt32Array(),
	}
	var torso := ["Hips", "Spine", "Chest", "UpperChest", "Neck", "LeftShoulder", "RightShoulder"]
	var arm_keys := ["Arm", "Hand", "Index", "Middle", "Little", "Ring", "Thumb", "index_", "middle_", "pinky_", "ring_", "thumb_"]
	var leg_keys := ["Leg", "Foot", "Toes", "ball"]
	for i in table.bone_names.size():
		var n := table.bone_names[i]
		if n == "Head":
			out["Head"].append(i)
		elif n in torso:
			out["Torso"].append(i)
		else:
			var in_arms := false
			var in_legs := false
			for k in arm_keys:
				if n.find(k) >= 0:
					in_arms = true
			for k in leg_keys:
				if n.find(k) >= 0:
					in_legs = true
			if in_arms:
				out["Arms"].append(i)
			elif in_legs:
				out["Legs"].append(i)
	return out

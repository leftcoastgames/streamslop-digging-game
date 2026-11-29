## BodyTypeCorrectives -- baked per-vertex displacements that put the Regular
## mesh exactly on the real Teen and Superhero surface at the slider ends,
## keyed by vertex position, plus the reference skin weights per record.

class_name BodyTypeCorrectives
extends Resource

# Side of a position bin, in metres.
const QUANTUM := 1e-5
# Positions from -3 m to +3 m are covered.
const BINS := 600001
const OFFSET := 300000

# Teen end: sorted keys and the matching displacements (mesh space, metres).
@export var keys_teen: PackedInt64Array = PackedInt64Array()
@export var deltas_teen: PackedVector3Array = PackedVector3Array()
# Superhero end: the same.
@export var keys_superhero: PackedInt64Array = PackedInt64Array()
@export var deltas_superhero: PackedVector3Array = PackedVector3Array()
# Skin weights per record, in the order of `keys_teen` (4 slots each): the table row of the bone of a slot (-1 = empty), then the weights of the Regular mesh, the Teen mesh and the Superhero mesh over these bones.
@export var rows := PackedInt32Array()
@export var w_own := PackedFloat32Array()
@export var w_teen := PackedFloat32Array()
@export var w_hero := PackedFloat32Array()

# Lookups and misses since the resource was loaded (the build reports them).
var lookups := 0
var misses := 0


## The position-bin key of a mesh-space point.
static func key(p: Vector3) -> int:
	return (_bin(p.x) * BINS + _bin(p.y)) * BINS + _bin(p.z)


## One coordinate clamped into its bin index.
static func _bin(c: float) -> int:
	return clampi(int(floor(c / QUANTUM + 0.5)) + OFFSET, 0, BINS - 1)


## Whether the file carried skin weights.
func has_weights() -> bool:
	return rows.size() == keys_teen.size() * 4 and w_own.size() == rows.size() and w_teen.size() == rows.size() \
			and w_hero.size() == rows.size()


## Index of the record of the vertex at mesh position `p`, -1 when there is
func find(p: Vector3) -> int:
	return _find(keys_teen, p)


## Binary-search sorted keys for a position key, then the neighbouring bins.
static func _find(keys: PackedInt64Array, p: Vector3) -> int:
	if keys.is_empty():
		return -1
	var k := key(p)
	var i := keys.bsearch(k)
	if i < keys.size() and keys[i] == k:
		return i
	var bx := _bin(p.x)
	var by := _bin(p.y)
	var bz := _bin(p.z)
	for o in NEIGHBOURS.size():
		var d: Vector3i = NEIGHBOURS[o]
		var kk: int = (bx + d.x) * BINS * BINS + (by + d.y) * BINS + bz + d.z
		i = keys.bsearch(kk)
		if i < keys.size() and keys[i] == kk:
			return i
	return -1


## Displacement of the vertex at mesh position `p` at the end of body type
func get_delta(type: int, p: Vector3) -> Variant:
	var keys: PackedInt64Array
	var deltas: PackedVector3Array
	if type == BodyTypeTable.TYPE_TEEN:
		keys = keys_teen
		deltas = deltas_teen
	elif type == BodyTypeTable.TYPE_SUPERHERO:
		keys = keys_superhero
		deltas = deltas_superhero
	else:
		return null
	lookups += 1
	var i := _find(keys, p)
	if i < 0:
		misses += 1
		return null
	return deltas[i]


# The neighbouring bins, nearest first (the bin itself is not in the list).
const NEIGHBOURS := [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1),
	Vector3i(1, 1, 0), Vector3i(-1, -1, 0), Vector3i(1, 0, 1), Vector3i(-1, 0, -1), Vector3i(0, 1, 1), Vector3i(0, -1, -1),
	Vector3i(1, -1, 0), Vector3i(-1, 1, 0), Vector3i(1, 0, -1), Vector3i(-1, 0, 1), Vector3i(0, 1, -1), Vector3i(0, -1, 1),
	Vector3i(1, 1, 1), Vector3i(-1, -1, -1), Vector3i(1, 1, -1), Vector3i(-1, -1, 1), Vector3i(1, -1, 1), Vector3i(-1, 1, -1),
	Vector3i(1, -1, -1), Vector3i(-1, 1, 1),
]


## Read a file written by tools/bake_correctives.py: "BTMC", version, the number
static func from_bin(path: String) -> BodyTypeCorrectives:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 16 or bytes.slice(0, 4).get_string_from_ascii() != "BTMC":
		push_error("BodyTypeCorrectives: '%s' is not a corrective file" % path)
		return null
	var version := bytes.decode_u32(4)
	var n_teen := bytes.decode_u32(8)
	var n_hero := bytes.decode_u32(12)
	var at := 16
	var out := BodyTypeCorrectives.new()
	out.keys_teen = bytes.slice(at, at + n_teen * 8).to_int64_array()
	at += n_teen * 8
	out.deltas_teen = _vectors(bytes, at, n_teen)
	at += n_teen * 12
	out.keys_superhero = bytes.slice(at, at + n_hero * 8).to_int64_array()
	at += n_hero * 8
	out.deltas_superhero = _vectors(bytes, at, n_hero)
	at += n_hero * 12
	if version >= 2 and at + n_teen * 64 <= bytes.size():
		out.rows = bytes.slice(at, at + n_teen * 16).to_int32_array()
		at += n_teen * 16
		var w := bytes.slice(at, at + n_teen * 48).to_float32_array()
		for r in n_teen:
			for k in 4:
				out.w_own.append(w[r * 12 + k])
				out.w_teen.append(w[r * 12 + 4 + k])
				out.w_hero.append(w[r * 12 + 8 + k])
	return out


## Decode a float block of a corrective file into a PackedVector3Array.
static func _vectors(bytes: PackedByteArray, at: int, count: int) -> PackedVector3Array:
	var floats := bytes.slice(at, at + count * 12).to_float32_array()
	var out := PackedVector3Array()
	out.resize(count)
	for i in count:
		out[i] = Vector3(floats[i * 3], floats[i * 3 + 1], floats[i * 3 + 2])
	return out


## The default data of the add-on, if it is there (null otherwise).
static func load_default() -> BodyTypeCorrectives:
	const PATH := "res://scripts/player/body_type_morph/correctives/regular_characters.res"
	if ResourceLoader.exists(PATH):
		return load(PATH) as BodyTypeCorrectives
	return null

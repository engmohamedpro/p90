# Builds the grass tuft meshes drawn by every MultiMesh chunk.
#
# A tuft is a small clump (about 9 cm across) of blades of four natural shapes:
#   UPRIGHT      straight-ish, mid width          (most of a freshly cut sward)
#   ARCHED       bends well over                  (blades the mower laid down)
#   SHORT_BROAD  short and wide                   (new growth, ryegrass leaves)
#   FINE_TALL    narrow, tallest                  (fine fescue)
# Each blade is a tapered curved strip: a true circular arc of fixed length, so bending
# does not stretch it. LOD0 has 3 segments per blade (5 triangles), LOD1 has 2 (3 triangles)
# and uses the *first* blades of LOD0 at the same roots, so switching LOD loses detail without
# moving anything. Blades of LOD0 that LOD1 drops carry COLOR.b = 1 so the shader can shrink
# them out just before the switch.
#
# Vertex data: UV.x across the blade (0..1), UV.y root (0) to tip (1); COLOR.r per-blade tint,
# COLOR.g shape index / 3. Heights are real metres (a 30-45 mm match-day cut).
extends RefCounted

enum Shape { UPRIGHT, ARCHED, SHORT_BROAD, FINE_TALL }

# height range (m), width at the root (m), bend (radians of arc over the whole blade)
const SHAPES := {
	Shape.UPRIGHT: {"h": Vector2(0.032, 0.040), "w": 0.0032, "bend": Vector2(0.15, 0.45)},
	Shape.ARCHED: {"h": Vector2(0.030, 0.038), "w": 0.0036, "bend": Vector2(0.65, 1.05)},
	Shape.SHORT_BROAD: {"h": Vector2(0.019, 0.026), "w": 0.0046, "bend": Vector2(0.2, 0.5)},
	Shape.FINE_TALL: {"h": Vector2(0.040, 0.048), "w": 0.0022, "bend": Vector2(0.35, 0.7)},
}
# The mix of shapes in a tuft, in blade order (LOD1 keeps the first few, so they cover all shapes).
const ORDER := [Shape.UPRIGHT, Shape.ARCHED, Shape.SHORT_BROAD, Shape.FINE_TALL,
	Shape.UPRIGHT, Shape.ARCHED, Shape.UPRIGHT, Shape.FINE_TALL,
	Shape.SHORT_BROAD, Shape.UPRIGHT, Shape.ARCHED, Shape.UPRIGHT,
	Shape.FINE_TALL, Shape.UPRIGHT, Shape.SHORT_BROAD, Shape.ARCHED]
const TUFT_RADIUS := 0.045

# blade_count: blades in this mesh. keep_count: how many the next LOD keeps (marks the rest).
static func build_tuft(blade_count: int, segments: int, keep_count: int = -1, random_seed: int = 9021) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colours := PackedColorArray()
	var indices := PackedInt32Array()
	blade_count = clampi(blade_count, 1, ORDER.size())
	segments = clampi(segments, 1, 6)
	for b in blade_count:
		# Draw every random number for every blade in the same order whatever the LOD,
		# so blade b has the same root, size and curve in LOD0 and LOD1.
		var shape: int = ORDER[b]
		var spec: Dictionary = SHAPES[shape]
		var radius := TUFT_RADIUS * sqrt(rng.randf())
		var around := rng.randf() * TAU
		var root := Vector3(cos(around) * radius, 0.0, sin(around) * radius)
		var height := rng.randf_range(spec.h.x, spec.h.y)
		var width: float = float(spec.w) * rng.randf_range(0.85, 1.15)
		var bend := rng.randf_range(spec.bend.x, spec.bend.y)
		# Blades splay outwards from the tuft centre, with some randomness.
		var facing := around + rng.randf_range(-0.9, 0.9)
		var twist := rng.randf_range(-0.35, 0.35)
		var tint := rng.randf()
		var dropped := 1.0 if keep_count >= 0 and b >= keep_count else 0.0
		var colour := Color(tint, float(shape) / 3.0, dropped, 1.0)
		_blade(vertices, normals, uvs, colours, indices, root, height, width, bend, facing, twist, segments, colour)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

# One blade: rows of two vertices up a circular arc, closed by a single tip vertex.
static func _blade(vertices: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array,
		colours: PackedColorArray, indices: PackedInt32Array, root: Vector3, height: float, width: float,
		bend: float, facing: float, twist: float, segments: int, colour: Color) -> void:
	var lean := Vector3(cos(facing), 0.0, sin(facing))       # direction the blade bends towards
	var first := vertices.size()
	for k in segments + 1:
		var t := float(k) / float(segments)
		# Arc of length `height` bending by `bend` radians: exact position and tangent.
		var theta := bend * t
		var up: float
		var out: float
		if bend > 1e-3:
			up = height * sin(theta) / bend
			out = height * (1.0 - cos(theta)) / bend
		else:
			up = height * t
			out = 0.0
		var centre := root + Vector3.UP * up + lean * out
		var tangent := (Vector3.UP * cos(theta) + lean * sin(theta)).normalized()
		var side_angle := facing + PI * 0.5 + twist * t
		var side := Vector3(cos(side_angle), 0.0, sin(side_angle))
		var normal := tangent.cross(side).normalized()
		if normal.y < 0.0:
			normal = -normal
		if k == segments:
			vertices.append(centre)
			normals.append(normal)
			uvs.append(Vector2(0.5, 1.0))
			colours.append(colour)
		else:
			var half := width * 0.5 * (1.0 - 0.8 * pow(t, 1.4))
			vertices.append(centre - side * half)
			vertices.append(centre + side * half)
			normals.append(normal)
			normals.append(normal)
			uvs.append(Vector2(0.0, t))
			uvs.append(Vector2(1.0, t))
			colours.append(colour)
			colours.append(colour)
	for k in segments - 1:
		var a := first + k * 2
		indices.append_array(PackedInt32Array([a, a + 2, a + 1, a + 1, a + 2, a + 3]))
	var last_row := first + (segments - 1) * 2
	indices.append_array(PackedInt32Array([last_row, last_row + 2, last_row + 1]))

static func triangle_count(blade_count: int, segments: int) -> int:
	return blade_count * ((segments - 1) * 2 + 1)

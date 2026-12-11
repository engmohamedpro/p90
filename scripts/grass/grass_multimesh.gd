# Builds the instance pattern for one grass chunk as a MultiMesh.
#
# Every chunk node of the same LOD shares ONE MultiMesh: moving a chunk under the camera is just
# moving a node, never rewriting instance buffers, so following the camera costs nothing on the
# CPU. Variety between chunks comes from the blade shader, which hashes each instance's world
# position (extra yaw, height, tint, thinning).
#
# Tuft positions follow a Halton (2, 3) sequence: well spread at any count, and every prefix is
# itself evenly spread. LOD1 is the first `far` instances of the LOD0 pattern, so at the LOD switch
# the tufts LOD1 keeps stay exactly where they were.
extends RefCounted

static func build(mesh: Mesh, chunk_size: float, density: float, count_override: int = -1, random_seed: int = 4471) -> MultiMesh:
	var count := count_override if count_override >= 0 else int(round(density * chunk_size * chunk_size))
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = false
	multimesh.use_custom_data = false
	multimesh.mesh = mesh
	multimesh.instance_count = count
	var jitter := chunk_size / sqrt(maxf(float(count), 1.0)) * 0.25
	for i in count:
		var x := fposmod(_halton(i + 1, 2) * chunk_size + rng.randf_range(-jitter, jitter), chunk_size)
		var z := fposmod(_halton(i + 1, 3) * chunk_size + rng.randf_range(-jitter, jitter), chunk_size)
		var yaw := rng.randf() * TAU
		var size := rng.randf_range(0.85, 1.15)
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(size, size, size))
		multimesh.set_instance_transform(i, Transform3D(basis, Vector3(x, 0.0, z)))
	return multimesh

# Same pattern, first `count` instances only (for LOD1): the RNG draws are identical per index.
static func build_prefix(mesh: Mesh, chunk_size: float, near_density: float, count: int, random_seed: int = 4471) -> MultiMesh:
	var full := int(round(near_density * chunk_size * chunk_size))
	var source := build(null, chunk_size, near_density, full, random_seed)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = mini(count, full)
	for i in multimesh.instance_count:
		multimesh.set_instance_transform(i, source.get_instance_transform(i))
	return multimesh

static func _halton(index: int, base: int) -> float:
	var f := 1.0
	var r := 0.0
	var i := index
	while i > 0:
		f /= float(base)
		r += f * float(i % base)
		@warning_ignore("integer_division")
		i = i / base
	return r

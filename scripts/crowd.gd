# The spectators: simple 3D figures drawn with one MultiMesh (one draw call), seated on the
# raked terraces that stadium.gd builds. The terraces carry a painted crowd on their risers,
# so the gaps between figures still read as people.
# Everything moves in the shader; `cheer()` raises the excitement and it decays.
extends MultiMeshInstance3D

const SHADER := preload("res://shaders/crowd.gdshader")
const SHIRTS := [
	Color("15171c"), Color("1c2028"), Color("252932"), Color("121622"),
	Color("2e323a"), Color("1a1e26"), Color("7a162d"), Color("c4c8ce")
]

var _material: ShaderMaterial
var _excite := 0.0
var count := 0

# Fans per metre cannot exceed one seat (0.52 m); aisles run down the stands every AISLE_PITCH metres.
const MIN_SPACING := 0.52
const SEAT_LIFT := 0.45      # a seated fan's torso starts this far above the tread
const AISLE_PITCH := 16.0
const AISLE_WIDTH := 1.1
const BASE_EXCITE := 0.12    # the crowd is never completely still

# The colour club supporters wear (the rest wear dark winter coats & scarves).
var home_color := Color("183882")
var home_share := 0.22

# tiers: Array of raked terraces {at, turn, width, rows, depth, rise, h0, weight, cut_x, cut_rows}.
# `at` is the front edge on the ground, `turn` points the tier's local +Z at the pitch, and row r sits
# on a tread h0 + r * rise high and (r + 1) * depth back. Rows < cut_rows are left empty for |x| < cut_x
# (the player tunnel). `weight` shifts the budget towards the stands the camera sees most.
# max_instances is the whole-crowd budget (the cost scales with it, nothing else).
func build(tiers: Array, rng: RandomNumberGenerator, density: float, max_instances: int) -> void:
	name = "InstancedCrowd"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var weighted := 0.0
	for tier in tiers:
		weighted += _area(tier) * float(tier.get("weight", 1.0))
	var budget := clampf(float(max_instances) * density, 0.0, 60000.0)
	if budget < 1.0 or weighted <= 0.0:
		return
	var transforms: Array[Transform3D] = []
	var colours: Array[Color] = []
	var customs: Array[Color] = []
	for tier in tiers:
		var area := _area(tier)
		var share := budget * area * float(tier.get("weight", 1.0)) / weighted
		var spacing := clampf(sqrt(area / maxf(share, 1.0)), MIN_SPACING, 8.0)
		var width: float = tier.width
		var depth: float = tier.depth
		var cols := maxi(1, int(width / spacing))
		var step := width / float(cols)
		var row_step := maxi(1, int(round(spacing / depth)))
		var orient := Basis(Vector3.UP, float(tier.turn))
		var cut_x := float(tier.get("cut_x", 0.0))
		var cut_rows := int(tier.get("cut_rows", 0))
		var r := 0
		while r < int(tier.rows):
			for c in cols:
				var x := (float(c) + 0.5 + rng.randf_range(-0.2, 0.2)) * step - width * 0.5
				if fposmod(x + width * 0.5, AISLE_PITCH) < AISLE_WIDTH:
					continue
				if r < cut_rows and absf(x) < cut_x:
					continue
				# A few seats stay empty so the rows do not look stamped.
				if rng.randf() > density:
					continue
				var local := Vector3(
					x,
					float(tier.h0) + float(r) * float(tier.rise) + SEAT_LIFT,
					-(float(r) + 0.55) * depth + rng.randf_range(-0.06, 0.06))
				var fan := Basis(Vector3.UP, rng.randf_range(-0.5, 0.5)).scaled(Vector3.ONE * rng.randf_range(0.9, 1.1))
				transforms.append(Transform3D(orient * fan, (tier.at as Vector3) + orient * local))
				colours.append(_shirt(rng))
				customs.append(Color(rng.randf(), pow(rng.randf(), 2.0), rng.randf(), 0.0))
			r += row_step
	var mesh := _figure()
	_material = ShaderMaterial.new()
	_material.shader = SHADER
	mesh.surface_set_material(0, _material)
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = true
	multi.use_custom_data = true
	multi.mesh = mesh
	multi.instance_count = transforms.size()
	for i in transforms.size():
		multi.set_instance_transform(i, transforms[i])
		multi.set_instance_color(i, colours[i])
		multi.set_instance_custom_data(i, customs[i])
	multimesh = multi
	count = transforms.size()
	# The fans hop in the shader, so the box must be taller than the figures.
	custom_aabb = AABB(Vector3(-200, -5, -200), Vector3(400, 70, 400))
	_excite = BASE_EXCITE

func _area(tier: Dictionary) -> float:
	return float(tier.width) * float(tier.rows) * Vector2(float(tier.depth), float(tier.rise)).length()

func _shirt(rng: RandomNumberGenerator) -> Color:
	if rng.randf() < home_share:
		return home_color.lerp(Color.WHITE, rng.randf_range(0.0, 0.18)).darkened(rng.randf_range(0.0, 0.25))
	return SHIRTS[rng.randi() % SHIRTS.size()]

# A seated adult, 0.94 m from seat to crown (sitting height is 0.90-0.95 m): a torso
# 0.44 m across the shoulders and a head 0.21 m across, 6 sides each, about 40
# triangles per fan. The shader treats everything above y = 0.71 as head.
func _figure() -> ArrayMesh:
	var torso := CapsuleMesh.new()
	torso.radius = 0.22
	torso.height = 0.7
	torso.radial_segments = 6
	torso.rings = 1
	var head := SphereMesh.new()
	head.radius = 0.105
	head.height = 0.21
	head.radial_segments = 6
	head.rings = 3
	var surface := SurfaceTool.new()
	var out := ArrayMesh.new()
	var parts := [[torso, Vector3(0, 0.35, 0)], [head, Vector3(0, 0.835, 0)]]
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for part in parts:
		var arrays: Array = (part[0] as Mesh).surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for i in indices:
			surface.set_normal(normals[i])
			surface.add_vertex(verts[i] + (part[1] as Vector3))
	# Share identical vertices: the figure was three vertices per triangle, now about a third of
	# that, and with 10 000+ fans the vertex stage is where the crowd costs.
	surface.index()
	surface.commit(out)
	return out

# How bright the stands are against the pitch, and how many camera flashes there are.
func set_shade(brightness: float, flashes: float) -> void:
	if _material == null:
		return
	_material.set_shader_parameter("brightness", brightness)
	_material.set_shader_parameter("flashes", flashes)

func cheer(amount: float) -> void:
	_excite = clampf(maxf(_excite, amount), 0.0, 1.0)

func advance(delta: float) -> void:
	if _material == null:
		return
	_excite = maxf(BASE_EXCITE, _excite - delta * 0.25)
	_material.set_shader_parameter("excite", _excite)

# Pitch, goals, boards and a placeholder crowd. Built once at start-up.
extends Node3D

const Ball := preload("res://scripts/sim/ball.gd")
const AdBoards := preload("res://scripts/ad_boards.gd")
const PitchGrass := preload("res://scripts/grass/pitch_grass.gd")
const TurfNoise := preload("res://scripts/grass/turf_noise.gd")
const GrassQuality := preload("res://scripts/grass/grass_quality.gd")

var _nets: Array = []
var _hit_net := -1
var _bulge := [0.0, 0.0]          # how far the ball is stretching each net now
var _bulge_v := [0.0, 0.0]        # its swing once the ball lets go
var _hit_time := 0.0
var _hit_push := 0.0
var ad_boards: Node3D = null
var _look: Dictionary = {}
var _pitch_node: MeshInstance3D = null
var _pitch_full: ShaderMaterial = null
var _pitch_lite: ShaderMaterial = null
var pitch_grass: PitchGrass = null
var _grass_tier := "high"

const LIGHTING_DEFAULTS := {
	"floodlights": 8,
	"floodlight_energy": 2.45,
	"floodlight_color": "fff8ec",
	"floodlight_range": 260.0,
	"floodlight_attenuation": 0.32,
	"key_energy": 0.24,
	"key_color": "eef4ff",
	"ambient_color": "364360",
	"ambient_energy": 0.32,
	"sky_color": "03050b",
	"haze": 0.0009,
	"exposure": 1.04,
	"contrast": 1.04,
	"saturation": 0.96,
	"glow": 0.72,
	"lamp_glow": 7.5,
	"board_glow": 2.0,
	"crowd_brightness": 0.34,
	"camera_flashes": 0.0,
}
const LAMP_CELL := 0.8

const BOARD_X := 55.5
const BOARD_Z := 37.0
const FAR_FRONT := 40.0
const NEAR_FRONT := 41.2
const END_FRONT := 58.5
const LOWER_ROWS := 18
const LOWER_DEPTH := 0.8
const LOWER_RISE := 0.45
const LOWER_H0 := 1.0
const CONCOURSE := 2.6
const UPPER_ROWS := 12
const UPPER_DEPTH := 0.9
const UPPER_RISE := 0.6
const UPPER_H0 := 11.0
const NEAR_ROWS := 12
const ROOF_Y := 22.5
const SEAT_LOWER := Color("6b1526")
const SEAT_UPPER := Color("52101d")

static func lower_depth() -> float:
	return LOWER_ROWS * LOWER_DEPTH

static func bowl_depth() -> float:
	return lower_depth() + CONCOURSE + UPPER_ROWS * UPPER_DEPTH

static func bowl_extent_x() -> float:
	return END_FRONT + bowl_depth()

static func lighting_settings(environment_options: Dictionary) -> Dictionary:
	var out: Dictionary = LIGHTING_DEFAULTS.duplicate()
	var custom: Variant = environment_options.get("lighting", {})
	if custom is Dictionary:
		for key in custom:
			out[key] = custom[key]
	return out

static func floodlight_rig() -> Array:
	var rig: Array = []
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			rig.append({"at": Vector3(sx * 72.0, 28.6, sz * 43.0), "aim": Vector3(-sx * 10.0, 0.0, -sz * 6.0), "mast": true})
	for sx in [-1.0, 1.0]:
		rig.append({"at": Vector3(sx * 30.0, 24.0, 44.0), "aim": Vector3(-sx * 10.0, 0.0, -5.0), "mast": true})
	for sx in [-1.0, 1.0]:
		rig.append({"at": Vector3(sx * 24.0, ROOF_Y - 2.3, -46.0), "aim": Vector3(-sx * 20.0, 0.0, 18.0), "mast": false})
	return rig

func build(random_seed: int, environment_options: Dictionary = {}, crowd_budget: int = 0) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	_look = lighting_settings(environment_options)
	var crowd_look := _crowd_material()
	if crowd_look == null:
		push_error("P90 requires res://assets/crowd/Packed Stadium Crowd Cheering.png. Add the crowd image; no fallback is provided.")
		return
	_architecture(crowd_look)
	_pitch(rng, environment_options)
	for side in [-1.0, 1.0]:
		_goal(side)
	_roof_and_floodlights()
	_corner_flags()
	_pitchside_props()
	_weather_effects(str(environment_options.get("weather", "clear")))
	_dugouts_and_tunnel()
	var ads: Variant = environment_options.get("ads", {})
	_boards(ads if ads is Dictionary else {})
	merge_static_meshes()

# Draw-call batching. The build makes a few hundred small static meshes (posts, stanchions, rails, roof
# struts, dugout panels, flags ...); every one is its own draw, its own cull and its own shadow draw. Meshes
# that share one StandardMaterial and the same shadow setting are baked into a single mesh here. Only plain
# single-surface meshes qualify; anything with its own shader (nets, boards, crowd, pitch), lights or a
# name that code looks up stays as it is.
const _NO_MERGE_PARENTS := ["AdBoards", "Pitch", "GrassBlades"]

func merge_static_meshes() -> int:
	var groups := {}
	for node in find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node
		if mi == _pitch_node or mi.mesh == null or mi.mesh.get_surface_count() != 1 or not mi.visible:
			continue
		if mi.skin != null or mi.get_parent() is Skeleton3D:
			continue
		var skip := false
		var up: Node = mi
		while up != null and up != self:
			if String(up.name) in _NO_MERGE_PARENTS or String(up.name).begins_with("Crowd") or up is Light3D:
				skip = true
			up = up.get_parent()
		if skip:
			continue
		var mat = mi.material_override
		if mat == null:
			mat = mi.get_surface_override_material(0)
		if mat == null:
			mat = mi.mesh.surface_get_material(0)
		if not mat is StandardMaterial3D:
			continue
		var arrays: Array = mi.mesh.surface_get_arrays(0)
		if arrays.size() <= Mesh.ARRAY_INDEX or arrays[Mesh.ARRAY_VERTEX] == null or arrays[Mesh.ARRAY_BONES] != null \
				or arrays[Mesh.ARRAY_TEX_UV2] != null or (mat as StandardMaterial3D).normal_enabled:
			continue
		if mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var key := "%d|%d|%d" % [mat.get_instance_id(), mi.cast_shadow, mi.layers]
		if not groups.has(key):
			groups[key] = {"mat": mat, "items": []}
		groups[key].items.append(mi)
	var removed := 0
	var inv := global_transform.affine_inverse()
	for key in groups:
		var items: Array = groups[key].items
		if items.size() < 2:
			continue
		var verts := PackedVector3Array()
		var norms := PackedVector3Array()
		var uvs := PackedVector2Array()
		var cols := PackedColorArray()
		var idx := PackedInt32Array()
		var has_uv := true
		var has_col := false
		for mi: MeshInstance3D in items:
			var a: Array = mi.mesh.surface_get_arrays(0)
			if a[Mesh.ARRAY_TEX_UV] == null:
				has_uv = false
			if a[Mesh.ARRAY_COLOR] != null:
				has_col = true
		for mi: MeshInstance3D in items:
			var a: Array = mi.mesh.surface_get_arrays(0)
			var xf: Transform3D = inv * mi.global_transform
			var nb: Basis = xf.basis.inverse().transposed()
			var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var n = a[Mesh.ARRAY_NORMAL]
			var base := verts.size()
			for i in v.size():
				verts.append(xf * v[i])
				norms.append((nb * (n[i] if n != null else Vector3.UP)).normalized())
			if has_uv:
				uvs.append_array(a[Mesh.ARRAY_TEX_UV])
			if has_col:
				var c = a[Mesh.ARRAY_COLOR]
				for i in v.size():
					cols.append(c[i] if c != null else Color.WHITE)
			var ix = a[Mesh.ARRAY_INDEX]
			if ix == null:
				for i in v.size():
					idx.append(base + i)
			else:
				for i in ix.size():
					idx.append(base + ix[i])
		var out := []
		out.resize(Mesh.ARRAY_MAX)
		out[Mesh.ARRAY_VERTEX] = verts
		out[Mesh.ARRAY_NORMAL] = norms
		if has_uv:
			out[Mesh.ARRAY_TEX_UV] = uvs
		if has_col:
			out[Mesh.ARRAY_COLOR] = cols
		out[Mesh.ARRAY_INDEX] = idx
		var holder_mat: Material
		var merged := ArrayMesh.new()
		merged.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
		holder_mat = groups[key].mat
		var holder := MeshInstance3D.new()
		holder.name = "Merged%d" % removed
		holder.mesh = merged
		holder.material_override = holder_mat
		holder.cast_shadow = (items[0] as MeshInstance3D).cast_shadow
		holder.layers = (items[0] as MeshInstance3D).layers
		add_child(holder)
		for mi: MeshInstance3D in items:
			mi.get_parent().remove_child(mi)
			mi.queue_free()
			removed += 1
	return removed

# Static stadium shell: one raked wall of crowd right round the pitch, from behind the
# boards up to the roof. A single unlit mesh and one draw call; no seats, concrete or
# gaps under it. The near side is kept low because the camera sits above it.
const CROWD_CROP := Rect2(0.045, 0.005, 0.92, 0.98)   # trims the stewards at the sides and the rail at the bottom
const CROWD_TILE_HEIGHT := 9.0   # metres of slope one copy of the photo covers: sets the size of the people

func _architecture(crowd_look: ShaderMaterial) -> void:
	var tint := clampf(0.5 + 0.55 * float(_look.crowd_brightness), 0.5, 1.0)
	crowd_look.set_shader_parameter("tint", tint)
	var depth := bowl_depth()
	var top := ROOF_Y - 0.4
	var near_depth := NEAR_ROWS * LOWER_DEPTH
	var near_top := LOWER_H0 + NEAR_ROWS * LOWER_RISE
	var corner := 8.5
	# Front line of the bowl, going round: near-left, far side, near-right.
	var front: Array = [
		Vector2(-END_FRONT, NEAR_FRONT),
		Vector2(-END_FRONT, -FAR_FRONT + corner),
		Vector2(-END_FRONT + corner, -FAR_FRONT),
		Vector2(END_FRONT - corner, -FAR_FRONT),
		Vector2(END_FRONT, -FAR_FRONT + corner),
		Vector2(END_FRONT, NEAR_FRONT),
	]
	# The back line is the front pushed straight out, mitred so neighbours share an edge.
	var back: Array = []
	for i in front.size():
		var before := Vector2.ZERO
		var after := Vector2.ZERO
		if i > 0:
			before = _outward(front[i - 1], front[i])
		if i < front.size() - 1:
			after = _outward(front[i], front[i + 1])
		var out := before + after
		if i == 0 or i == front.size() - 1:
			back.append(front[i] + out * depth)
		else:
			back.append(front[i] + out * depth / (1.0 + before.dot(after)))

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# The photo is laid out in real metres, so it keeps its shape on every wall, however the
	# corners fan out. Its direction flips at each corner, which makes the two sides meet.
	var texture := crowd_look.get_shader_parameter("photo") as Texture2D
	var aspect := texture.get_width() * CROWD_CROP.size.x / (texture.get_height() * CROWD_CROP.size.y)
	var tile := Vector2(CROWD_TILE_HEIGHT * aspect, CROWD_TILE_HEIGHT)
	var slope := Vector2(depth, top).length()
	var along := 0.0
	var turn := 1.0
	for i in front.size() - 1:
		_crowd_wall(st, front[i], front[i + 1], back[i], back[i + 1], top, slope, along, turn, tile)
		along += turn * front[i].distance_to(front[i + 1])
		turn = -turn
	var near_slope := Vector2(near_depth, near_top).length()
	var left := Vector2(-END_FRONT, NEAR_FRONT)
	var right := Vector2(END_FRONT, NEAR_FRONT)
	var push := Vector2(0.0, near_depth)
	_crowd_wall(st, right, left, right + push, left + push, near_top, near_slope, 0.0, 1.0, tile)
	# Fill the two near corners between the tall ends and the low near side.
	for side in [-1.0, 1.0]:
		var at := Vector2(side * END_FRONT, NEAR_FRONT)
		var far_x: float = side * (END_FRONT + depth)
		var flat := Vector2(depth / tile.x, slope / tile.y)
		_quad(st, Vector3(at.x, 0.0, at.y), Vector3(far_x, 0.0, at.y),
			Vector3(far_x, top, at.y), Vector3(at.x, near_top, at.y + near_depth), Vector3.UP,
			Vector2(0.0, 1.0), Vector2(flat.x, 1.0), Vector2(flat.x, 1.0 - flat.y),
			Vector2(0.0, 1.0 - near_slope / tile.y))

	var node := MeshInstance3D.new()
	node.name = "CrowdStand_00"
	node.mesh = st.commit()
	node.material_override = crowd_look
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)

func _outward(a: Vector2, b: Vector2) -> Vector2:
	var d := (b - a).normalized()
	return Vector2(d.y, -d.x)

# One straight stretch of the bowl, as a single flat quad. `along` is where its photo starts
# (metres), `turn` which way it runs from there.
func _crowd_wall(st: SurfaceTool, a: Vector2, b: Vector2, back_a: Vector2, back_b: Vector2,
		top: float, slope: float, along: float, turn: float, tile: Vector2) -> void:
	var dir := a.direction_to(b)
	var u := func(at: Vector2) -> float:
		return (along + turn * (at - a).dot(dir)) / tile.x
	var v_top := 1.0 - slope / tile.y
	_quad(st, Vector3(a.x, 0.0, a.y), Vector3(b.x, 0.0, b.y),
		Vector3(back_b.x, top, back_b.y), Vector3(back_a.x, top, back_a.y), Vector3.UP,
		Vector2(u.call(a), 1.0), Vector2(u.call(b), 1.0),
		Vector2(u.call(back_b), v_top), Vector2(u.call(back_a), v_top))

func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3,
		uv_a: Vector2 = Vector2.ZERO, uv_b: Vector2 = Vector2.RIGHT, uv_c: Vector2 = Vector2.ONE, uv_d: Vector2 = Vector2.DOWN) -> void:
	var corners := [a, b, c, a, c, d]
	var uvs := [uv_a, uv_b, uv_c, uv_a, uv_c, uv_d]
	for i in 6:
		st.set_normal(normal)
		st.set_uv(uvs[i])
		st.add_vertex(corners[i])

func _roof_and_floodlights() -> void:
	var roof := _flat(Color("252c36"))
	roof.metallic = 0.32
	roof.roughness = 0.58
	var fascia := _flat(Color("111820"))
	var extent := bowl_extent_x()
	var far_back := FAR_FRONT + bowl_depth()
	var edge_z := -(FAR_FRONT + 6.5)
	var edge_x := END_FRONT + bowl_depth()  # Behind the top row: nothing overhangs the end crowd.
	var far_depth := far_back - (FAR_FRONT + 6.5) + 1.0
	_box(Vector3(0, ROOF_Y, edge_z - far_depth * 0.5), Vector3(extent * 2.0 + 2.0, 1.1, far_depth), roof)
	var end_depth := extent + 1.0 - edge_x
	var end_z0 := edge_z
	var end_z1 := NEAR_FRONT
	for side in [-1.0, 1.0]:
		_box(Vector3(side * (edge_x + end_depth * 0.5), ROOF_Y, (end_z0 + end_z1) * 0.5), Vector3(end_depth, 1.1, end_z1 - end_z0), roof)
	_box(Vector3(0, ROOF_Y - 0.75, edge_z), Vector3(extent * 2.0 + 2.0, 0.45, 0.55), fascia)

	var mast_material := _flat(Color("3a414a"))
	var frame := _flat(Color("171c23"))
	var lamp := _lamp_material(float(_look.lamp_glow))
	var halo := _halo_material()
	var rig := floodlight_rig()
	var count := clampi(int(_look.floodlights), 0, rig.size())
	var energy := float(_look.floodlight_energy) * float(rig.size()) / maxf(float(count), 1.0)
	for i in count:
		var entry: Dictionary = rig[i]
		var at: Vector3 = entry.at
		var aim: Vector3 = entry.aim
		if bool(entry.mast):
			_cylinder(Vector3(at.x, (at.y - 0.6) * 0.5, at.z), at.y - 0.6, Vector3.ZERO, mast_material, 0.25)
			_lamp_head(at, aim, Vector2i(8, 4), lamp, frame, halo, 22.0)
		else:
			_halo(at + Vector3(0, 0, 0.6), 16.0, halo)
		var flood := SpotLight3D.new()
		flood.name = "Floodlight_%d" % i
		flood.light_color = Color(str(_look.floodlight_color))
		flood.light_energy = energy
		flood.spot_range = float(_look.floodlight_range)
		flood.spot_attenuation = float(_look.floodlight_attenuation)
		flood.spot_angle = 78.0
		flood.spot_angle_attenuation = 2.5
		flood.shadow_enabled = false
		add_child(flood)
		flood.position = at
		flood.look_at(aim, Vector3.UP)

	var dark := _flat(Color("0d1116"))
	var strip := _lamp_material(float(_look.lamp_glow) * 0.4)
	var gantry_y := ROOF_Y - 1.6
	_box(Vector3(0, gantry_y, edge_z - 0.05), Vector3(160.0, 1.0, 0.3), dark)
	_lamp_strip(Vector3(0, gantry_y, edge_z + 0.12), 160.0, 0.0, strip)
	var end_len := end_z1 - end_z0 - 6.0
	for side in [-1.0, 1.0]:
		# On the roof edge itself, clear of the top row of the crowd.
		_box(Vector3(side * (edge_x + 0.05), ROOF_Y, (end_z0 + end_z1) * 0.5), Vector3(0.3, 1.0, end_len), dark)
		_lamp_strip(Vector3(side * (edge_x - 0.12), ROOF_Y, (end_z0 + end_z1) * 0.5), end_len, -side * PI / 2.0, strip)
	for hx in [-72.0, -48.0, -24.0, 0.0, 24.0, 48.0, 72.0]:
		_halo(Vector3(hx, gantry_y - 0.2, edge_z + 0.8), 9.0, halo)

func _lamp_material(glow: float) -> StandardMaterial3D:
	var image := Image.create(16, 16, false, Image.FORMAT_RGB8)
	image.fill(Color(0.03, 0.03, 0.035))
	image.fill_rect(Rect2i(2, 2, 12, 12), Color(1.0, 0.98, 0.93))
	image.generate_mipmaps()
	var texture := ImageTexture.create_from_image(image)
	var material := StandardMaterial3D.new()
	material.albedo_texture = texture
	material.emission_enabled = true
	material.emission_texture = texture
	material.emission_energy_multiplier = glow
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return material

func _halo_material() -> StandardMaterial3D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	gradient.set_color(1, Color(0.8, 0.85, 1.0, 0.0))
	gradient.add_point(0.15, Color(1.0, 0.97, 0.9, 0.6))
	gradient.add_point(0.5, Color(0.9, 0.92, 1.0, 0.14))
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	texture.width = 128
	texture.height = 128
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_texture = texture
	material.albedo_color = Color(1.0, 0.97, 0.9, 0.9)
	return material

func _halo(at: Vector3, size: float, material: Material) -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	_mesh(quad, material, at).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _lamp_head(at: Vector3, aim: Vector3, cells: Vector2i, lamp: StandardMaterial3D, frame: Material, halo: Material, halo_size: float) -> void:
	var head := Node3D.new()
	head.name = "FloodlightHead"
	add_child(head, true)
	head.position = at
	head.look_at(aim, Vector3.UP)
	var width := cells.x * LAMP_CELL
	var height := cells.y * LAMP_CELL
	var body := BoxMesh.new()
	body.size = Vector3(width + 0.5, height + 0.5, 0.5)
	var body_node := MeshInstance3D.new()
	body_node.mesh = body
	body_node.material_override = frame
	body_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	head.add_child(body_node)
	var quad := QuadMesh.new()
	quad.size = Vector2(width, height)
	var face: StandardMaterial3D = lamp.duplicate()
	face.uv1_scale = Vector3(float(cells.x), float(cells.y), 1.0)
	var face_node := MeshInstance3D.new()
	face_node.mesh = quad
	face_node.material_override = face
	face_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	face_node.position = Vector3(0.0, 0.0, -0.26)
	face_node.rotation.y = PI
	head.add_child(face_node)
	var glow_quad := QuadMesh.new()
	glow_quad.size = Vector2(halo_size, halo_size)
	var glow_node := MeshInstance3D.new()
	glow_node.mesh = glow_quad
	glow_node.material_override = halo
	glow_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glow_node.position = Vector3(0.0, 0.0, -0.9)
	head.add_child(glow_node)

func _lamp_strip(at: Vector3, length: float, turn: float, lamp: StandardMaterial3D) -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(length, LAMP_CELL)
	var face: StandardMaterial3D = lamp.duplicate()
	face.uv1_scale = Vector3(length / LAMP_CELL, 1.0, 1.0)
	var node := _mesh(quad, face, at)
	node.rotation.y = turn
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _weather_effects(weather: String) -> void:
	if weather != "rain":
		return
	var rain := GPUParticles3D.new()
	rain.name = "RainParticles"
	rain.amount = 700
	rain.lifetime = 0.75
	rain.local_coords = true
	rain.visibility_aabb = AABB(Vector3(-75, -18, -55), Vector3(150, 40, 110))
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(70, 9, 50)
	process.direction = Vector3(0, -1, 0)
	process.spread = 4.0
	process.initial_velocity_min = 22.0
	process.initial_velocity_max = 29.0
	process.gravity = Vector3(0, -5.0, 0)
	rain.process_material = process
	var drop := QuadMesh.new()
	drop.size = Vector2(0.025, 0.32)
	var drop_material := StandardMaterial3D.new()
	drop_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	drop_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	drop_material.albedo_color = Color(0.62, 0.76, 0.9, 0.42)
	drop.material = drop_material
	rain.draw_pass_1 = drop
	rain.position = Vector3(0, 18, 0)
	add_child(rain)
	rain.emitting = true

func _dugouts_and_tunnel() -> void:
	var frame := _flat(Color("252c34"))
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.28, 0.46, 0.56, 0.28)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.18
	for x in [-25.0, 25.0]:
		_box(Vector3(x, 0.05, 39.0), Vector3(10.0, 0.1, 2.4), frame)
		_box(Vector3(x, 2.4, 38.9), Vector3(10.4, 0.12, 2.8), frame)
		_box(Vector3(x, 1.25, 40.17), Vector3(10.0, 1.9, 0.06), glass)
		_box(Vector3(x, 0.4, 39.85), Vector3(8.6, 0.08, 0.5), frame)
		_box(Vector3(x, 0.75, 40.07), Vector3(8.6, 0.6, 0.06), frame)
		for side in [-1.0, 1.0]:
			_box(Vector3(x + side * 4.97, 1.25, 39.0), Vector3(0.06, 1.9, 2.4), glass)
	_box(Vector3(0, 1.6, 46.0), Vector3(7.0, 3.2, 7.0), frame)
	_box(Vector3(0, 1.35, 42.4), Vector3(3.6, 2.7, 0.12), _flat(Color("0d1118")))

func _boards(options: Dictionary) -> void:
	ad_boards = AdBoards.new()
	add_child(ad_boards)
	ad_boards.build(BOARD_X, BOARD_Z, float(_look.board_glow), options)

func _pitch(rng: RandomNumberGenerator, environment_options: Dictionary) -> void:
	var noise := _turf_noise(rng)
	var wear := clampf(float(environment_options.get("surface_wear", 0.18)), 0.0, 1.0)
	var wet := clampf(float(environment_options.get("moisture", 0.12)), 0.0, 1.0)
	if str(environment_options.get("turf", "p90")) != "legacy":
		pitch_grass = PitchGrass.new()
		pitch_grass.name = "Pitch"
		pitch_grass.auto_build = false
		add_child(pitch_grass)
		pitch_grass.build(noise, {"surface_wear": wear, "moisture": wet})
		pitch_grass.set_quality(_grass_tier)
		_pitch_node = pitch_grass.surface
		return
	_pitch_full = ShaderMaterial.new()
	_pitch_full.shader = preload("res://shaders/pitch.gdshader")
	_pitch_lite = ShaderMaterial.new()
	_pitch_lite.shader = preload("res://shaders/pitch_lite.gdshader")
	for material in [_pitch_full, _pitch_lite]:
		material.set_shader_parameter("noise", noise)
		material.set_shader_parameter("surface_wear", wear)
		material.set_shader_parameter("moisture", wet)
	var plane := PlaneMesh.new()
	plane.size = Vector2(124, 91)
	_pitch_node = _mesh(plane, _pitch_full, Vector3(0, 0, 0.75))
	_pitch_node.name = "PitchSurface"

func set_pitch_lite(on: bool) -> void:
	if pitch_grass != null:
		pitch_grass.set_turf_tier("low" if on else str(GrassQuality.preset(_grass_tier).turf))
		return
	if _pitch_node != null:
		_pitch_node.material_override = _pitch_lite if on else _pitch_full

func set_grass_quality(tier: String) -> void:
	_grass_tier = tier
	if pitch_grass != null:
		pitch_grass.set_quality(tier)

func set_floodlight_count(count: int) -> void:
	var lights: Array = []
	for child in get_children():
		if child is SpotLight3D and String(child.name).begins_with("Floodlight_"):
			lights.append(child)
	if lights.is_empty():
		return
	var shown := clampi(count, 1, lights.size())
	var energy := float(_look.floodlight_energy) * float(floodlight_rig().size()) / float(shown)
	for light in lights:
		var index := int(String(light.name).get_slice("_", 1))
		light.visible = index < shown
		light.light_energy = energy

func _turf_noise(rng: RandomNumberGenerator) -> ImageTexture:
	return TurfNoise.build(rng)

func _goal(side: float) -> void:
	var x := side * Ball.GOAL_X
	var white := _flat(Color(0.95, 0.95, 0.95))
	white.roughness = 0.24
	white.metallic = 0.12
	var stanchion_mat := _flat(Color(0.32, 0.34, 0.38))
	stanchion_mat.metallic = 0.4
	var net_depth := 2.2
	var net_back_h := 2.28
	for z in [-Ball.POST_Z, Ball.POST_Z]:
		_cylinder(Vector3(x, Ball.BAR_Y * 0.5, z), Ball.BAR_Y, Vector3.ZERO, white)
		var foot := Vector3(x + side * net_depth, 0.0, z)
		var head := Vector3(x + side * net_depth, net_back_h, z)
		_cylinder((foot + head) * 0.5, net_back_h, Vector3.ZERO, stanchion_mat, 0.025)
		_cylinder(Vector3(x + side * net_depth * 0.5, 0.025, z), net_depth, Vector3(0, 0, PI * 0.5), stanchion_mat, 0.022)
	_cylinder(Vector3(x + side * net_depth, 0.025, 0.0), Ball.POST_Z * 2.0, Vector3(PI * 0.5, 0, 0), stanchion_mat, 0.022)
	_cylinder(Vector3(x, Ball.BAR_Y, 0), Ball.POST_Z * 2.0 + Ball.POST * 2.0, Vector3(PI / 2, 0, 0), white)

	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/net.gdshader")
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var back := x + side * net_depth
	var w := Ball.POST_Z
	var top := Ball.BAR_Y
	var low := net_back_h
	var u := Vector3(side, 0, 0)
	_net_panel(st, [Vector3(back, 0, -w), Vector3(back, 0, w), Vector3(back, low, -w), Vector3(back, low, w)], u, 48, 18)
	_net_panel(st, [Vector3(x, top, -w), Vector3(x, top, w), Vector3(back, low, -w), Vector3(back, low, w)], Vector3.UP, 48, 14)
	for z in [-w, w]:
		_net_panel(st, [Vector3(x, 0, z), Vector3(back, 0, z), Vector3(x, top, z), Vector3(back, low, z)], Vector3(0, 0, signf(z)), 16, 18)
	var net := st.commit()
	_mesh(net, material, Vector3.ZERO).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nets.append(material)

func _net_panel(st: SurfaceTool, c: Array, out: Vector3, seg_u: int, seg_v: int) -> void:
	var width_m := (c[0] as Vector3).distance_to(c[1])
	var height_m := (c[0] as Vector3).distance_to(c[2])
	var emit := func(i: float, j: float) -> void:
		var p: Vector3 = (c[0] as Vector3).lerp(c[1], i).lerp((c[2] as Vector3).lerp(c[3], i), j)
		var free := clampf(minf(minf(i, 1.0 - i), minf(j, 1.0 - j)) * 4.5, 0.0, 1.0)
		st.set_normal(out)
		st.set_color(Color(free, 0.0, 0.0, 1.0))
		st.set_uv(Vector2(i * width_m, j * height_m))
		st.add_vertex(p)
	for a in seg_u:
		var u0 := float(a) / float(seg_u)
		var u1 := float(a + 1) / float(seg_u)
		for b in seg_v:
			var v0 := float(b) / float(seg_v)
			var v1 := float(b + 1) / float(seg_v)
			emit.call(u0, v0)
			emit.call(u1, v0)
			emit.call(u1, v1)
			emit.call(u0, v0)
			emit.call(u1, v1)
			emit.call(u0, v1)

func _corner_flags() -> void:
	var pole_mat := _flat(Color(0.92, 0.92, 0.92))
	pole_mat.roughness = 0.25
	var flag_shader := Shader.new()
	flag_shader.code = """
shader_type spatial;
render_mode cull_disabled;
uniform vec3 flag_color : source_color = vec3(0.85, 0.12, 0.16);
void vertex() {
	float pin = clamp(UV.x, 0.0, 1.0);
	VERTEX.z += sin(TIME * 5.2 + UV.x * 6.0 + MODEL_MATRIX[3][0]) * 0.06 * pin;
	VERTEX.y += cos(TIME * 4.1 + UV.x * 4.0) * 0.02 * pin;
}
void fragment() {
	ALBEDO = flag_color;
	ROUGHNESS = 0.85;
}
"""
	var flag_mat := ShaderMaterial.new()
	flag_mat.shader = flag_shader
	var flag_mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3(0, 0, 1))
	st.set_uv(Vector2(0, 0)); st.add_vertex(Vector3(0.0, 0.0, 0.0))
	st.set_uv(Vector2(0, 1)); st.add_vertex(Vector3(0.0, -0.34, 0.0))
	st.set_uv(Vector2(1, 0.5)); st.add_vertex(Vector3(0.45, -0.17, 0.0))
	st.commit(flag_mesh)

	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var at := Vector3(sx * Ball.GOAL_X, 0.0, sz * 34.0)
			_cylinder(at + Vector3(0.0, 0.75, 0.0), 1.5, Vector3.ZERO, pole_mat, 0.018)
			var f := _mesh(flag_mesh, flag_mat, at + Vector3(0.0, 1.48, 0.0))
			f.rotation.y = 0.45 if sx < 0.0 else PI - 0.45
			f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _pitchside_props() -> void:
	var dark := _flat(Color("141820"))
	var lens_mat := _flat(Color("0a0d12"))
	lens_mat.metallic = 0.6
	lens_mat.roughness = 0.25
	var vest_orange := _flat(Color("d96b1b"))
	var vest_yellow := _flat(Color("d8cb22"))
	for sx in [-1.0, 1.0]:
		for pz in [-12.0, -7.5, 8.5, 13.0]:
			var base := Vector3(sx * (BOARD_X + 1.4), 0.0, pz)
			_box(base + Vector3(0.0, 0.45, 0.0), Vector3(0.42, 0.9, 0.42), vest_yellow if int(absf(pz)) % 2 == 0 else vest_orange)
			_cylinder(base + Vector3(-sx * 0.25, 0.75, 0.0), 1.1, Vector3(0.0, 0.0, sx * 0.15), dark, 0.03)
			_box(base + Vector3(-sx * 0.35, 1.25, 0.0), Vector3(0.45, 0.24, 0.22), lens_mat)

func ripple(at: Vector3, speed: float) -> void:
	_hit_net = 0 if at.x < 0.0 else 1
	_hit_time = 0.0
	_hit_push = clampf(speed * 0.012, 0.03, 0.28)
	_nets[_hit_net].set_shader_parameter("hit_at", at)
	_nets[_hit_net].set_shader_parameter("hit_time", 0.0)

# Called every frame with the drawn ball, live or in a replay: where the ball is
# past a net panel the cords are stretched round it, and they swing when it leaves.
func net_contact(ball_at: Vector3, delta: float) -> void:
	if _nets.size() < 2 or delta <= 0.0:
		return
	for i in _nets.size():
		var side := -1.0 if i == 0 else 1.0
		var depth := ball_at.x * side - Ball.GOAL_X
		var pen := 0.0
		var normal := Vector3.ZERO
		if depth > 0.0 and depth < 3.2 and absf(ball_at.z) < Ball.POST_Z + 0.7 and ball_at.y < Ball.BAR_Y + 0.6:
			var roof := lerpf(Ball.BAR_Y, 2.28, clampf(depth / 2.2, 0.0, 1.0))
			for panel in [[Vector3(side, 0, 0), depth - (2.2 - Ball.R)],
					[Vector3(0, 0, signf(ball_at.z)), absf(ball_at.z) - (Ball.POST_Z - Ball.R)],
					[Vector3(0, 1, 0), ball_at.y - (roof - Ball.R)]]:
				if float(panel[1]) > pen:
					pen = float(panel[1])
					normal = panel[0]
		var shown: float = _bulge[i]
		if pen > 0.0 and pen >= shown * 0.6:
			_bulge_v[i] = 0.0
			shown = lerpf(shown, pen * 1.25, 1.0 - exp(-delta * 45.0))
			_nets[i].set_shader_parameter("contact_at", ball_at)
			_nets[i].set_shader_parameter("contact_normal", normal)
		else:
			# Released: a damped swing back through rest.
			var left := minf(delta, 0.1)
			while left > 0.0001:
				var h := minf(left, 1.0 / 120.0)
				left -= h
				_bulge_v[i] += (-shown * 190.0 - float(_bulge_v[i]) * 5.0) * h
				shown += float(_bulge_v[i]) * h
		_bulge[i] = shown
		_nets[i].set_shader_parameter("contact_push", shown)

# Kept as a compatibility no-op for match setup code; static crowd has no instance budget.
func set_crowd_budget(_budget: int) -> void:
	pass

func cheer(amount: float) -> void:
	if ad_boards != null:
		ad_boards.cheer(amount)

func advance(delta: float) -> void:
	if ad_boards != null:
		ad_boards.advance(delta)
	if _hit_net < 0 or delta <= 0.0:
		return
	_hit_time += delta
	var push := _hit_push * exp(-_hit_time * 2.35) * cos(_hit_time * 11.5)
	if _hit_time > 2.8:
		push = 0.0
	_nets[_hit_net].set_shader_parameter("push", push)
	_nets[_hit_net].set_shader_parameter("hit_time", _hit_time)
	if _hit_time > 2.8:
		_hit_net = -1

func _crowd_material() -> ShaderMaterial:
	var crowd_texture := load("res://assets/crowd/Packed Stadium Crowd Cheering.png") as Texture2D
	if crowd_texture == null:
		return null
	var material := ShaderMaterial.new()
	material.shader = load("res://shaders/crowd_wall.gdshader")   # unlit: the photo has its own light
	material.set_shader_parameter("photo", crowd_texture)
	material.set_shader_parameter("crop", Vector4(CROWD_CROP.position.x, CROWD_CROP.position.y, CROWD_CROP.size.x, CROWD_CROP.size.y))
	return material

func _flat(colour: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = colour
	material.roughness = 0.8
	return material

func _box(at: Vector3, size: Vector3, material: Material) -> void:
	var box := BoxMesh.new()
	box.size = size
	_mesh(box, material, at)

func _cylinder(at: Vector3, length: float, turn: Vector3, material: Material, radius: float = Ball.POST) -> void:
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = radius
	cylinder.bottom_radius = radius
	cylinder.height = length
	cylinder.radial_segments = 12
	_mesh(cylinder, material, at).rotation = turn

func _mesh(mesh: Mesh, material: Material, at: Vector3) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.lod_bias = 1.35
	if material != null:
		node.material_override = material
	node.position = at
	add_child(node)
	return node

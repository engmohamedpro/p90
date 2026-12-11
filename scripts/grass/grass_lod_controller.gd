# Real 3D grass blades near the camera, as a pool of MultiMesh chunks that follows it.
#
# How it stays cheap:
#   - Blades only exist where they would be visible: from the camera's vertical field of view and
#     the 3D render height we know how many metres one pixel covers at any distance. Blades are
#     drawn only where a pixel is finer than `far_px` (a 30-45 mm blade then spans 3+ pixels),
#     and never past `max_distance`. From the broadcast gantry (about 70 m away on a 10-19 deg
#     lens) that is nowhere, so gameplay pays nothing; close-ups and replays get grass.
#   - grid x grid chunk nodes are created once. Each frame the pool is laid over the ground in
#     front of the camera (toroidally, so a chunk only moves when it falls off the back), and
#     each chunk is shown as LOD0 (dense), LOD1 (sparse) or hidden by its nearest distance.
#   - All LOD0 chunks share one MultiMesh, all LOD1 chunks another: no instance buffer is ever
#     rewritten at run time. One chunk = one draw call; Godot frustum-culls each chunk by its AABB.
#   - Blades do not cast shadows, are opaque (no alpha test) and fade out by shrinking.
extends Node3D

const BladeMesh := preload("res://scripts/grass/grass_blade_mesh.gd")
const GrassMultiMesh := preload("res://scripts/grass/grass_multimesh.gd")
const GrassQuality := preload("res://scripts/grass/grass_quality.gd")

@export var camera: Camera3D = null          # null: use the viewport's current camera
@export var enabled := true

var preset: Dictionary = {}
var material: ShaderMaterial = null
var _near_mesh: MultiMesh = null
var _far_mesh: MultiMesh = null
var _slots: Array[MultiMeshInstance3D] = []
var _slot_cells: Array[Vector2i] = []
var _grid := 0
var _chunk := 2.5
var _turf_min := Vector2(-55.7, -37.2)
var _turf_max := Vector2(55.7, 37.2)
var _last_params := Vector4(-1, -1, -1, -1)
var _all_hidden := true

# Filled every frame for the preview HUD and the tests.
var stats := {"active": false, "lod0": 0, "lod1": 0, "instances": 0, "triangles": 0,
	"near_distance": 0.0, "far_distance": 0.0, "metres_per_pixel_1m": 0.0}

func setup(tier_preset: Dictionary, blade_material: ShaderMaterial, turf_min: Vector2 = Vector2(-55.7, -37.2), turf_max: Vector2 = Vector2(55.7, 37.2)) -> void:
	preset = tier_preset.duplicate()
	material = blade_material
	_turf_min = turf_min
	_turf_max = turf_max
	_rebuild()

func set_preset(tier_preset: Dictionary) -> void:
	if tier_preset == preset:
		return
	preset = tier_preset.duplicate()
	_rebuild()

func _rebuild() -> void:
	for slot in _slots:
		slot.queue_free()
	_slots.clear()
	_slot_cells.clear()
	_all_hidden = true
	_near_mesh = null
	_far_mesh = null
	stats.active = false
	if preset.is_empty() or not bool(preset.get("blades", false)):
		return
	_chunk = float(preset.chunk_size)
	_grid = maxi(2, int(preset.grid))
	var near_tuft := BladeMesh.build_tuft(int(preset.lod0_blades), 3, int(preset.lod1_blades))
	var far_tuft := BladeMesh.build_tuft(int(preset.lod1_blades), 2)
	var near_count := int(round(float(preset.near_density) * _chunk * _chunk))
	var far_count := mini(int(round(float(preset.far_density) * _chunk * _chunk)), near_count)
	_near_mesh = GrassMultiMesh.build(near_tuft, _chunk, float(preset.near_density))
	_far_mesh = GrassMultiMesh.build_prefix(far_tuft, _chunk, float(preset.near_density), far_count)
	if material != null:
		material.set_shader_parameter("instance_total", float(near_count))
		material.set_shader_parameter("lod_keep", float(far_count) / maxf(float(near_count), 1.0))
		material.set_shader_parameter("blade_height_scale", float(preset.get("height_scale", 1.0)))
	# Bounds of one chunk: the pattern spans [0, chunk) plus tuft radius, lean and sway.
	var bounds := AABB(Vector3(-0.12, -0.02, -0.12), Vector3(_chunk + 0.24, 0.12, _chunk + 0.24))
	for i in _grid * _grid:
		var slot := MultiMeshInstance3D.new()
		slot.name = "GrassChunk_%d" % i
		slot.multimesh = _near_mesh
		slot.material_override = material
		slot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		slot.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		slot.custom_aabb = bounds
		slot.visible = false
		add_child(slot)
		_slots.append(slot)
		_slot_cells.append(Vector2i(1 << 30, 1 << 30))

func _process(_delta: float) -> void:
	update_now()

# Lay the chunk pool out for the current camera. Public so tests and captures can force it.
func update_now(viewport_height_px: float = -1.0) -> void:
	var cam := camera
	if cam == null or not is_instance_valid(cam):
		cam = get_viewport().get_camera_3d() if is_inside_tree() else null
	if not enabled or _slots.is_empty() or cam == null or cam.projection != Camera3D.PROJECTION_PERSPECTIVE:
		_hide_all()
		return
	var height_px := viewport_height_px
	if height_px <= 0.0:
		var viewport := get_viewport()
		var size := viewport.get_visible_rect().size
		height_px = size.y * viewport.scaling_3d_scale
		if cam.keep_aspect == Camera3D.KEEP_WIDTH and size.x > 0.0:
			# fov is horizontal: convert to vertical.
			var v := 2.0 * atan(tan(deg_to_rad(cam.fov) * 0.5) * size.y / size.x)
			_layout(cam, height_px, v)
			return
	_layout(cam, height_px, deg_to_rad(cam.fov))

func _layout(cam: Camera3D, height_px: float, vfov: float) -> void:
	# Metres per pixel at 1 m from the camera; footprint at distance d is d * k.
	var k := 2.0 * tan(vfov * 0.5) / maxf(height_px, 1.0)
	var near_distance := float(preset.near_px) / k
	var far_distance := minf(float(preset.far_px) / k, float(preset.max_distance))
	near_distance = minf(near_distance, far_distance)
	stats.metres_per_pixel_1m = k
	stats.near_distance = near_distance
	stats.far_distance = far_distance
	var eye := cam.global_position
	if eye.y >= far_distance or far_distance < 0.5:
		_hide_all()
		return
	# Centre the pool on the ground in front of the camera, where the reachable blades are.
	var forward := -cam.global_transform.basis.z
	var flat := Vector2(forward.x, forward.z)
	flat = flat.normalized() if flat.length() > 0.05 else Vector2.ZERO
	var ground_reach := sqrt(maxf(far_distance * far_distance - eye.y * eye.y, 0.0))
	var focus := Vector2(eye.x, eye.z) + flat * ground_reach * 0.45
	var first := Vector2i(floori(focus.x / _chunk) - (_grid >> 1), floori(focus.y / _chunk) - (_grid >> 1))
	var lod0 := 0
	var lod1 := 0
	_all_hidden = false
	for gx in _grid:
		for gz in _grid:
			var cell := first + Vector2i(gx, gz)
			var index := posmod(cell.x, _grid) * _grid + posmod(cell.y, _grid)
			var slot := _slots[index]
			if _slot_cells[index] != cell:
				_slot_cells[index] = cell
				slot.position = Vector3(cell.x * _chunk, 0.0, cell.y * _chunk)
			var lo := Vector2(cell.x * _chunk, cell.y * _chunk)
			var hi := lo + Vector2(_chunk, _chunk)
			if hi.x < _turf_min.x or lo.x > _turf_max.x or hi.y < _turf_min.y or lo.y > _turf_max.y:
				slot.visible = false
				continue
			var dx := maxf(maxf(lo.x - eye.x, eye.x - hi.x), 0.0)
			var dz := maxf(maxf(lo.y - eye.z, eye.z - hi.y), 0.0)
			var nearest := sqrt(dx * dx + dz * dz + eye.y * eye.y)
			if nearest >= far_distance:
				slot.visible = false
				continue
			# Behind the camera entirely: skip (Godot would cull it, this saves the cull test).
			var centre := Vector3(lo.x + _chunk * 0.5, 0.0, lo.y + _chunk * 0.5)
			if forward.dot(centre - eye) < -_chunk:
				slot.visible = false
				continue
			slot.visible = true
			var want := _near_mesh if nearest < near_distance else _far_mesh
			if slot.multimesh != want:
				slot.multimesh = want
			if want == _near_mesh:
				lod0 += 1
			else:
				lod1 += 1
	_set_fade(near_distance, far_distance)
	var tris := GrassQuality.chunk_triangles(preset)
	stats.active = lod0 + lod1 > 0
	stats.lod0 = lod0
	stats.lod1 = lod1
	stats.instances = lod0 * _near_mesh.instance_count + lod1 * _far_mesh.instance_count
	stats.triangles = lod0 * tris.x + lod1 * tris.y

func _set_fade(near_distance: float, far_distance: float) -> void:
	if material == null:
		return
	var fade_start := near_distance + (far_distance - near_distance) * 0.35
	var params := Vector4(near_distance, fade_start, far_distance, 0.0)
	# Only touch the material when the lens moved enough to matter.
	if params.distance_to(_last_params) < 0.05:
		return
	_last_params = params
	material.set_shader_parameter("lod_switch", near_distance)
	material.set_shader_parameter("fade_start", fade_start)
	material.set_shader_parameter("fade_end", far_distance * 0.98)

func _hide_all() -> void:
	# The gameplay camera lands here every frame; only touch the nodes once.
	if _all_hidden:
		return
	_all_hidden = true
	for slot in _slots:
		slot.visible = false
	stats.active = false
	stats.lod0 = 0
	stats.lod1 = 0
	stats.instances = 0
	stats.triangles = 0

func chunk_count() -> int:
	return _slots.size()

func near_multimesh() -> MultiMesh:
	return _near_mesh

func far_multimesh() -> MultiMesh:
	return _far_mesh

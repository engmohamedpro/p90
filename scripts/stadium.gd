# Pitch, goals, boards and a placeholder crowd. Built once at start-up.
extends Node3D

const Ball := preload("res://scripts/sim/ball.gd")
const Crowd := preload("res://scripts/crowd.gd")
const AdBoards := preload("res://scripts/ad_boards.gd")
const PitchGrass := preload("res://scripts/grass/pitch_grass.gd")
const TurfNoise := preload("res://scripts/grass/turf_noise.gd")
const GrassQuality := preload("res://scripts/grass/grass_quality.gd")

var _nets: Array = []
var _hit_net := -1
var _hit_time := 0.0
var _hit_push := 0.0
var _stand_index := 0
var _tiers: Array = []       # every raked terrace, see crowd.gd for the fields
var crowd: Crowd = null       # the instanced spectators
var ad_boards: Node3D = null  # the LED advertising ring
var _look: Dictionary = {}    # night-lighting settings, see LIGHTING_DEFAULTS
var _crowd_budget := 0        # fans built so far, so a quality change can rebuild them
var _crowd_density := 0.82
var _crowd_seed := 0
var _pitch_node: MeshInstance3D = null
var _pitch_full: ShaderMaterial = null
var _pitch_lite: ShaderMaterial = null
var pitch_grass: PitchGrass = null   # the turf + 3D blade system (null with "turf": "legacy")
var _grass_tier := "high"

# The one atmosphere: a Champions League night match. Every key can be overridden from
# "environment" > "lighting" in data/match.json, so tuning never needs a code change.
const LIGHTING_DEFAULTS := {
	"floodlights": 8,                  # 8 = full rig; 4 = corner masts only (cheaper on phones)
	"floodlight_energy": 2.45,         # per light with the full rig; scaled up automatically with fewer lights
	"floodlight_color": "fff8ec",      # warm-neutral pitch/skin balanced against cool overhead highlights
	"floodlight_range": 260.0,
	"floodlight_attenuation": 0.32,    # low = even light from far away (Godot's default of 1.0 starves the pitch)
	"key_energy": 0.24,                # very soft overhead fill so 4-lobe floodlight shadows dominate
	"key_color": "eef4ff",
	"ambient_color": "364360",
	"ambient_energy": 0.32,
	"sky_color": "03050b",
	"haze": 0.0009,                    # thin night haze that separates the stands from the pitch
	"exposure": 1.04,
	"contrast": 1.04,
	"saturation": 0.96,
	"glow": 0.72,
	"lamp_glow": 7.5,                  # continuous perimeter floodlight ring
	"board_glow": 2.0,                 # LED advertising boards
	"crowd_brightness": 0.34,          # strong stage-lighting separation between bright pitch and dark stands
	"camera_flashes": 0.0,             # 0 = none
}
const LAMP_CELL := 0.8                 # metres between lamps in a fixture

# ---- Bowl layout (metres). The pitch is 105 x 68 (lines at x +-52.5, z +-34).
# The LED boards form a rectangle just outside the lines; the front row of the stands starts
# a few metres behind them, and every tier rises steeply like the Kop and the Main Stand.
# +Z is the camera side: the technical areas and the tunnel sit there.
const BOARD_X := 55.5                  # goal-line boards
const BOARD_Z := 37.0                  # touchline boards
const FAR_FRONT := 40.0                # first row of the far stand, distance from the centre line
const NEAR_FRONT := 41.2               # near stand starts behind the technical areas
const END_FRONT := 58.5                # first row of the end stands
const LOWER_ROWS := 18
const LOWER_DEPTH := 0.8               # tread depth, 0.8 m rows are tight like Anfield
const LOWER_RISE := 0.45               # riser height: a rake of about 29 degrees
const LOWER_H0 := 1.0                  # the first row sits 1 m above the pitch behind a wall
const CONCOURSE := 2.6                 # walkway between the tiers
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

# Distance from a stand's front edge to the back of its upper tier.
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

# Where each floodlight hangs and where it is aimed. The order matters: a smaller
# "floodlights" count keeps the first entries, so the four corners come first.
# Light arrives from every side, like a pro rig: corners, the camera-side touchline
# (so shirts and faces facing the broadcast camera are lit, not only backs) and the far roof.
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

const CROWD := [Color("202228"), Color("b9bcc2"), Color("27406e"), Color("7e2426"), Color("5b5048"), Color("33363c")]
const SKIN := [Color("9a735c"), Color("6e4f3e"), Color("bd977c")]

func build(random_seed: int, environment_options: Dictionary = {}, crowd_budget: int = 0) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	_look = lighting_settings(environment_options)
	var crowd_density := clampf(float(environment_options.get("crowd_density", 0.82)), 0.2, 1.0)
	var crowd_look := _crowd_material(rng, crowd_density)
	# The terraces carry the painted crowd; the instanced fans are seated on top of them.
	_architecture(crowd_look)
	_pitch(rng, environment_options)
	for side in [-1.0, 1.0]:
		_goal(side)
	# Crowd is baked into the stand material; deliberately do not spawn per-fan objects.
	crowd = null
	_crowd_budget = 0
	_roof_and_floodlights()
	_corner_flags()
	_pitchside_props()
	_weather_effects(str(environment_options.get("weather", "clear")))
	_dugouts_and_tunnel()
	var ads: Variant = environment_options.get("ads", {})
	_boards(ads if ads is Dictionary else {})

# Static stadium shell: four raked bowls (the near side is a low one: the camera sits above it),
# the concourse between tiers, back walls and structural ribs. Geometry is low-poly.
func _architecture(crowd_look: StandardMaterial3D) -> void:
	var concrete := _flat(Color("343a43"))
	var dark_concrete := _flat(Color("1c2028"))
	var seat_band := _fascia_material()
	var lower_d := lower_depth()
	var upper_front := lower_d + CONCOURSE
	var extent := bowl_extent_x()
	var far_back := FAR_FRONT + bowl_depth()
	var near_back := NEAR_FRONT + NEAR_ROWS * LOWER_DEPTH

	# Riser material: the painted crowd, dimmed like the 3D fans. Treads: seat plastic. Walls: concrete.
	# Preserve the photograph's natural colours. The old 0.28 multiplier crushed
	# the image into near-black; crowd_brightness should tune visibility, not erase it.
	var tint := clampf(0.68 + 0.32 * float(_look.crowd_brightness), 0.68, 1.0)
	var risers: StandardMaterial3D = crowd_look.duplicate()
	risers.albedo_color = Color(tint, tint, tint)
	risers.uv1_scale = Vector3(1.0, 1.0, 1.0)
	# The floodlights are aimed at the pitch, so the stands only get spill. A little emission stands in
	# for the light bouncing around the bowl, otherwise the terraces go black.
	var fill := float(_look.crowd_brightness) / 0.4
	risers.emission_enabled = true
	risers.emission_texture = risers.albedo_texture
	risers.emission_energy_multiplier = 0.28 * fill
	var lower_seats := _flat(SEAT_LOWER * 0.8)
	var upper_seats := _flat(SEAT_UPPER * 0.8)
	for seats in [lower_seats, upper_seats]:
		seats.cull_mode = BaseMaterial3D.CULL_DISABLED
		seats.emission_enabled = true
		seats.emission = (seats.albedo_color as Color) * 0.35 * fill
	var wall := _flat(Color("262b33"))
	wall.cull_mode = BaseMaterial3D.CULL_DISABLED
	wall.emission_enabled = true
	wall.emission = Color("262b33") * 0.25 * fill

	# Each stand: where its front edge is, which way it faces, and how wide it is.
	# The end stands are as wide as the gap between the far and near stands, so the corners close.
	var end_width := FAR_FRONT + NEAR_FRONT
	var end_centre_z := (NEAR_FRONT - FAR_FRONT) * 0.5
	var stands := [
		{"at": Vector3(0.0, 0.0, -FAR_FRONT), "turn": 0.0, "width": extent * 2.0, "upper": true, "weight": 1.0, "upper_weight": 0.55},
		{"at": Vector3(-END_FRONT, 0.0, end_centre_z), "turn": PI / 2.0, "width": end_width, "upper": true, "weight": 0.9, "upper_weight": 0.4},
		{"at": Vector3(END_FRONT, 0.0, end_centre_z), "turn": -PI / 2.0, "width": end_width, "upper": true, "weight": 0.9, "upper_weight": 0.4},
		{"at": Vector3(-54.0, 0.0, -37.5), "turn": PI / 4.0, "width": 16.0, "upper": true, "weight": 0.7, "upper_weight": 0.35},
		{"at": Vector3(54.0, 0.0, -37.5), "turn": -PI / 4.0, "width": 16.0, "upper": true, "weight": 0.7, "upper_weight": 0.35},
		{"at": Vector3(0.0, 0.0, NEAR_FRONT), "turn": PI, "width": extent * 2.0, "upper": false, "weight": 0.5, "upper_weight": 0.0},
	]
	for stand in stands:
		var at: Vector3 = stand.at
		var turn: float = stand.turn
		var width: float = stand.width
		var orient := Basis(Vector3.UP, turn)
		var is_near: bool = stand.upper == false
		var lower := {"at": at, "turn": turn, "width": width, "rows": NEAR_ROWS if is_near else LOWER_ROWS,
			"depth": LOWER_DEPTH, "rise": LOWER_RISE, "h0": LOWER_H0, "weight": stand.weight}
		if is_near:
			# The tunnel is cut into the near stand: no fans in front of it.
			lower["cut_x"] = 4.4
			lower["cut_rows"] = 10
		_terrace(lower, risers, lower_seats, wall)
		if not stand.upper:
			continue
		var top_h := LOWER_H0 + float(LOWER_ROWS) * LOWER_RISE
		# Walkway between the tiers, and the fascia band the upper tier rises from.
		_local_box(at, turn, Vector3(0.0, top_h - 0.15, -(lower_d + CONCOURSE * 0.5)), Vector3(width, 0.3, CONCOURSE + 0.2), concrete)
		var upper := {"at": at + orient * Vector3(0.0, 0.0, -upper_front), "turn": turn, "width": width, "rows": UPPER_ROWS,
			"depth": UPPER_DEPTH, "rise": UPPER_RISE, "h0": UPPER_H0, "weight": stand.weight * stand.upper_weight}
		_terrace(upper, risers, upper_seats, wall)
		# Mid-tier LED fascia ribbon under the upper tier's first row.
		_local_box(at, turn, Vector3(0.0, UPPER_H0 - 0.85, -upper_front + 0.08), Vector3(width, 0.72, 0.14), seat_band)
	# Back walls close the bowls so the night sky does not show through the gaps in the crowd.
	_box(Vector3(0.0, ROOF_Y * 0.5, -(far_back + 0.4)), Vector3(extent * 2.0 + 1.6, ROOF_Y, 0.8), dark_concrete)
	var end_len := far_back + NEAR_FRONT
	for side in [-1.0, 1.0]:
		_box(Vector3(side * (extent + 0.4), ROOF_Y * 0.5, (NEAR_FRONT - far_back) * 0.5), Vector3(0.8, ROOF_Y, end_len), dark_concrete)
	_box(Vector3(0.0, 4.0, near_back + 0.4), Vector3(extent * 2.0 + 1.6, 8.0, 0.8), dark_concrete)
	# Roof ribs: columns behind the far and end stands.
	for x in range(-72, 73, 24):
		_box(Vector3(float(x), ROOF_Y * 0.5, -(far_back - 0.2)), Vector3(1.2, ROOF_Y, 1.2), dark_concrete)
	for z in range(-36, 37, 24):
		for side in [-1.0, 1.0]:
			_box(Vector3(side * (extent - 0.2), ROOF_Y * 0.5, float(z)), Vector3(1.2, ROOF_Y, 1.2), dark_concrete)

# One raked terrace as a stepped mesh: seat treads, riser faces carrying the painted crowd,
# and concrete walls (the front wall, the sides). Built in the tier's own frame (+Z towards the
# pitch, x along the stand), then placed and turned. Also records the tier for the 3D crowd.
func _terrace(tier: Dictionary, riser_material: Material, tread_material: Material, wall_material: Material) -> void:
	var w2: float = float(tier.width) * 0.5
	var rows: int = int(tier.rows)
	var depth: float = tier.depth
	var rise: float = tier.rise
	var h0: float = tier.h0
	var treads := SurfaceTool.new()
	var risers := SurfaceTool.new()
	var walls := SurfaceTool.new()
	for st in [treads, risers, walls]:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r in rows:
		var y := h0 + float(r) * rise
		var zf := -float(r) * depth
		var zb := zf - depth
		_quad(treads, Vector3(-w2, y, zf), Vector3(w2, y, zf), Vector3(w2, y, zb), Vector3(-w2, y, zb), Vector3.UP)
		if r == 0:
			_quad(walls, Vector3(-w2, 0.0, zf), Vector3(w2, 0.0, zf), Vector3(w2, y, zf), Vector3(-w2, y, zf), Vector3(0, 0, 1))
		else:
			# Each riser samples one horizontal band of the crowd photo. Calculate the
			# horizontal repeat from the real texture aspect ratio and this band's physical
			# height; a fixed 32 m tile stretched spectators across wide stands.
			var texture_aspect := 2.0
			var crowd_material := riser_material as StandardMaterial3D
			if crowd_material != null and crowd_material.albedo_texture != null:
				var crowd_texture := crowd_material.albedo_texture
				texture_aspect = float(crowd_texture.get_width()) / maxf(float(crowd_texture.get_height()), 1.0)
			var band_aspect := texture_aspect * float(rows)
			# Use fewer horizontal repeats so each photographed supporter occupies more pixels on screen.
			# 0.58 makes spectators roughly 1.7x larger than the previous mapping without changing stand geometry.
			var repeat_u := (float(tier.width) / maxf(rise * band_aspect, 0.001)) * 0.58
			var v_bottom := float(r + 1) / float(rows)
			var v_top := float(r) / float(rows)
			_quad(risers, Vector3(-w2, y - rise, zf), Vector3(w2, y - rise, zf), Vector3(w2, y, zf), Vector3(-w2, y, zf), Vector3(0, 0, 1),
				Vector2(0.0, v_bottom), Vector2(repeat_u, v_bottom), Vector2(repeat_u, v_top), Vector2(0.0, v_top))
		# Side walls fill the stair profile down to the ground.
		_quad(walls, Vector3(-w2, 0.0, zf), Vector3(-w2, 0.0, zb), Vector3(-w2, y, zb), Vector3(-w2, y, zf), Vector3(-1, 0, 0))
		_quad(walls, Vector3(w2, 0.0, zf), Vector3(w2, 0.0, zb), Vector3(w2, y, zb), Vector3(w2, y, zf), Vector3(1, 0, 0))
	var mesh := ArrayMesh.new()
	treads.commit(mesh)
	risers.commit(mesh)
	walls.commit(mesh)
	mesh.surface_set_material(0, tread_material)
	mesh.surface_set_material(1, riser_material)
	mesh.surface_set_material(2, wall_material)
	var node := MeshInstance3D.new()
	node.name = "CrowdStand_%02d" % _stand_index
	_stand_index += 1
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.position = tier.at
	node.rotation.y = tier.turn
	_tiers.append(tier)

func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3,
		uv_a: Vector2 = Vector2.ZERO, uv_b: Vector2 = Vector2.RIGHT, uv_c: Vector2 = Vector2.ONE, uv_d: Vector2 = Vector2.DOWN) -> void:
	var corners := [a, b, c, a, c, d]
	var uvs := [uv_a, uv_b, uv_c, uv_a, uv_c, uv_d]
	for i in 6:
		st.set_normal(normal)
		st.set_uv(uvs[i])
		st.add_vertex(corners[i])

# A box placed in a tier's own frame (local +Z towards the pitch).
func _local_box(origin: Vector3, turn: float, local_centre: Vector3, size: Vector3, material: Material) -> void:
	var node := _mesh(_box_mesh(size), material, origin + Basis(Vector3.UP, turn) * local_centre)
	node.rotation.y = turn

func _box_mesh(size: Vector3) -> BoxMesh:
	var box := BoxMesh.new()
	box.size = size
	return box

func _roof_and_floodlights() -> void:
	var roof := _flat(Color("252c36"))
	roof.metallic = 0.32
	roof.roughness = 0.58
	var fascia := _flat(Color("111820"))
	# Cantilevered roofs over the far stand and the two end stands: they start above the lower
	# tier and cover everything behind it, as at Anfield. The near side is open (the camera is there).
	var extent := bowl_extent_x()
	var far_back := FAR_FRONT + bowl_depth()
	var edge_z := -(FAR_FRONT + 6.5)       # front edge of the far roof
	var edge_x := END_FRONT - 6.5          # front edge of the end roofs
	var far_depth := far_back - (FAR_FRONT + 6.5) + 1.0
	_box(Vector3(0, ROOF_Y, edge_z - far_depth * 0.5), Vector3(extent * 2.0 + 2.0, 1.1, far_depth), roof)
	var end_depth := extent + 1.0 - edge_x
	var end_z0 := edge_z                   # the end roofs run from the far roof edge ...
	var end_z1 := NEAR_FRONT               # ... to the near stand
	for side in [-1.0, 1.0]:
		_box(Vector3(side * (edge_x + end_depth * 0.5), ROOF_Y, (end_z0 + end_z1) * 0.5), Vector3(end_depth, 1.1, end_z1 - end_z0), roof)
	_box(Vector3(0, ROOF_Y - 0.75, edge_z), Vector3(extent * 2.0 + 2.0, 0.45, 0.55), fascia)
	for side in [-1.0, 1.0]:
		_box(Vector3(side * edge_x, ROOF_Y - 0.75, (end_z0 + end_z1) * 0.5), Vector3(0.55, 0.45, end_z1 - end_z0), fascia)

	var mast_material := _flat(Color("3a414a"))
	var frame := _flat(Color("171c23"))
	var lamp := _lamp_material(float(_look.lamp_glow))
	var halo := _halo_material()
	var rig := floodlight_rig()
	var count := clampi(int(_look.floodlights), 0, rig.size())
	# Fewer lights keep the same overall brightness.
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
		# Aimed at the pitch. Pointing straight down only lit the ground under each mast.
		flood.look_at(aim, Vector3.UP)

	# Lamp gantries along the roof edges, the glowing line TV shows above the far stand.
	var dark := _flat(Color("0d1116"))
	var strip := _lamp_material(float(_look.lamp_glow) * 0.4)
	var gantry_y := ROOF_Y - 1.6
	_box(Vector3(0, gantry_y, edge_z - 0.05), Vector3(160.0, 1.0, 0.3), dark)
	_lamp_strip(Vector3(0, gantry_y, edge_z + 0.12), 160.0, 0.0, strip)
	var end_len := end_z1 - end_z0 - 6.0
	for side in [-1.0, 1.0]:
		_box(Vector3(side * (edge_x + 0.05), gantry_y, (end_z0 + end_z1) * 0.5), Vector3(0.3, 1.0, end_len), dark)
		_lamp_strip(Vector3(side * (edge_x - 0.12), gantry_y, (end_z0 + end_z1) * 0.5), end_len, -side * PI / 2.0, strip)
	for hx in [-72.0, -48.0, -24.0, 0.0, 24.0, 48.0, 72.0]:
		_halo(Vector3(hx, gantry_y - 0.2, edge_z + 0.8), 9.0, halo)

# One cell of a floodlight: a dark square with a bright lamp in it. Tiled over a fixture,
# mip-mapping turns the cells into an even glow at a distance.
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

# Soft additive glow that always faces the camera: the haze around a bright lamp.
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

# A mast head: a dark frame with a grid of lamps on the side facing the pitch.
func _lamp_head(at: Vector3, aim: Vector3, cells: Vector2i, lamp: StandardMaterial3D, frame: Material, halo: Material, halo_size: float) -> void:
	var head := Node3D.new()
	head.name = "FloodlightHead"
	add_child(head, true)
	head.position = at
	head.look_at(aim, Vector3.UP)          # -Z now points at the pitch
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
	face_node.rotation.y = PI              # a quad faces +Z; turn it to face the pitch
	head.add_child(face_node)
	var glow_quad := QuadMesh.new()
	glow_quad.size = Vector2(halo_size, halo_size)
	var glow_node := MeshInstance3D.new()
	glow_node.mesh = glow_quad
	glow_node.material_override = halo
	glow_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glow_node.position = Vector3(0.0, 0.0, -0.9)
	head.add_child(glow_node)

# A long row of lamps, one cell tall, facing +Z turned by `turn` about Y.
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
	# Two technical areas beside the near touchline: an open-fronted shelter 10 m long
	# and 2.4 m deep with a roof 2.4 m up (a standing coach clears it), glass at the
	# back and sides, and a bench at seat height (0.45 m) with a backrest.
	for x in [-25.0, 25.0]:
		_box(Vector3(x, 0.05, 39.0), Vector3(10.0, 0.1, 2.4), frame)               # floor slab
		_box(Vector3(x, 2.4, 38.9), Vector3(10.4, 0.12, 2.8), frame)               # roof
		_box(Vector3(x, 1.25, 40.17), Vector3(10.0, 1.9, 0.06), glass)             # back wall
		_box(Vector3(x, 0.4, 39.85), Vector3(8.6, 0.08, 0.5), frame)               # seat
		_box(Vector3(x, 0.75, 40.07), Vector3(8.6, 0.6, 0.06), frame)              # backrest
		for side in [-1.0, 1.0]:
			_box(Vector3(x + side * 4.97, 1.25, 39.0), Vector3(0.06, 1.9, 2.4), glass)   # side panel
	# Player tunnel centred on the main stand: a 3.6 m wide, 2.7 m high opening in a
	# housing 7 m wide and 3.2 m high.
	_box(Vector3(0, 1.6, 46.0), Vector3(7.0, 3.2, 7.0), frame)
	_box(Vector3(0, 1.35, 42.4), Vector3(3.6, 2.7, 0.12), _flat(Color("0d1118")))

# The ring of animated LED advertising boards around the pitch (see ad_boards.gd).
func _boards(options: Dictionary) -> void:
	ad_boards = AdBoards.new()
	add_child(ad_boards)
	ad_boards.build(BOARD_X, BOARD_Z, float(_look.board_glow), options)

func _pitch(rng: RandomNumberGenerator, environment_options: Dictionary) -> void:
	var noise := _turf_noise(rng)
	var wear := clampf(float(environment_options.get("surface_wear", 0.18)), 0.0, 1.0)
	var wet := clampf(float(environment_options.get("moisture", 0.12)), 0.0, 1.0)
	# The P90 grass system (scripts/grass/): tiered turf shaders plus 3D blades near the camera.
	# "turf": "legacy" in data/match.json > environment keeps the original two-shader pitch.
	if str(environment_options.get("turf", "p90")) != "legacy":
		pitch_grass = PitchGrass.new()
		pitch_grass.name = "Pitch"
		pitch_grass.auto_build = false
		add_child(pitch_grass)
		pitch_grass.build(noise, {"surface_wear": wear, "moisture": wet})
		pitch_grass.set_quality(_grass_tier)
		_pitch_node = pitch_grass.surface
		return
	# Two materials over one plane: the full turf and a cheap one for weak GPUs (set_pitch_lite).
	_pitch_full = ShaderMaterial.new()
	_pitch_full.shader = preload("res://shaders/pitch.gdshader")
	_pitch_lite = ShaderMaterial.new()
	_pitch_lite.shader = preload("res://shaders/pitch_lite.gdshader")
	for material in [_pitch_full, _pitch_lite]:
		material.set_shader_parameter("noise", noise)
		material.set_shader_parameter("surface_wear", wear)
		material.set_shader_parameter("moisture", wet)
	# Reaches the far stand wall (z -44.5) and the tunnel (z 42), so no void shows between the pitch and the stands.
	var plane := PlaneMesh.new()
	plane.size = Vector2(124, 91)
	_pitch_node = _mesh(plane, _pitch_full, Vector3(0, 0, 0.75))
	_pitch_node.name = "PitchSurface"

# Quality tiers (see quality.gd). The cheap turf has the same lines and stripes.
func set_pitch_lite(on: bool) -> void:
	if pitch_grass != null:
		pitch_grass.set_turf_tier("low" if on else str(GrassQuality.preset(_grass_tier).turf))
		return
	if _pitch_node != null:
		_pitch_node.material_override = _pitch_lite if on else _pitch_full

# The grass tier (scripts/grass/grass_quality.gd): turf shader and 3D blade budget together.
func set_grass_quality(tier: String) -> void:
	_grass_tier = tier
	if pitch_grass != null:
		pitch_grass.set_quality(tier)

# Every lit surface loops over every visible floodlight per pixel, so fewer lights is the
# biggest single lighting saving. The ones left are brightened so the exposure stays the same.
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

# Rebuild the instanced crowd with another budget (a quality change at run time).
func set_crowd_budget(budget: int) -> void:
	if crowd == null or budget < 1 or budget == _crowd_budget:
		return
	_crowd_budget = budget
	var rng := RandomNumberGenerator.new()
	rng.seed = _crowd_seed + 17
	crowd.build(_tiers, rng, _crowd_density, budget)
	crowd.set_shade(float(_look.crowd_brightness), float(_look.camera_flashes))

# Three channels for the turf shader: R white noise (blade grain), G broad smooth noise
# (10 m patches and wear), B finer smooth noise (mowing streaks). Seamless, so it can repeat.
func _turf_noise(rng: RandomNumberGenerator) -> ImageTexture:
	return TurfNoise.build(rng)

# Frame to the laws of the game (7.32 x 2.44 m inside) and a shaded diamond net that moves.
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
		# Deep box-net rear stanchions + ground bar + diagonal tension cord.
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
	_net_panel(st, [Vector3(back, 0, -w), Vector3(back, 0, w), Vector3(back, low, -w), Vector3(back, low, w)], u, 20, 8)
	_net_panel(st, [Vector3(x, top, -w), Vector3(x, top, w), Vector3(back, low, -w), Vector3(back, low, w)], Vector3.UP, 20, 8)
	for z in [-w, w]:
		_net_panel(st, [Vector3(x, 0, z), Vector3(back, 0, z), Vector3(x, top, z), Vector3(back, low, z)], Vector3(0, 0, signf(z)), 8, 8)
	var net := st.commit()
	_mesh(net, material, Vector3.ZERO).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nets.append(material)

# Subdivided quad panel for the net: UV in metres, COLOR.r = freedom from frame/ground.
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
	# Pitch-side broadcast tripod cameras & high-vis stewards/photographers behind the goal-line boards.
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

func _fascia_material() -> StandardMaterial3D:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	var img := Image.create(256, 16, false, Image.FORMAT_RGB8)
	img.fill(Color("0f1526"))
	var palette := [Color("143888"), Color("78142e"), Color("1aa6d8"), Color("d8a832"), Color("182442")]
	for x in range(0, 256, 32):
		var c: Color = palette[rng.randi() % palette.size()]
		img.fill_rect(Rect2i(x + 2, 3, 28, 10), c)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.emission_enabled = true
	mat.emission_texture = tex
	mat.emission_energy_multiplier = 1.45
	mat.uv1_scale = Vector3(8.0, 1.0, 1.0)
	return mat

# The ball has hit a net at `at` (world space) at `speed` m/s.
func ripple(at: Vector3, speed: float) -> void:
	_hit_net = 0 if at.x < 0.0 else 1
	_hit_time = 0.0
	_hit_push = clampf(speed * 0.022, 0.04, 0.45)
	_nets[_hit_net].set_shader_parameter("hit_at", at)

# The crowd reacts: 1.0 for a goal, less for a save or a near miss.
func cheer(amount: float) -> void:
	if crowd != null:
		crowd.cheer(amount)
	if ad_boards != null:
		ad_boards.cheer(amount)

func advance(delta: float) -> void:
	if crowd != null:
		crowd.advance(delta)
	if ad_boards != null:
		ad_boards.advance(delta)
	if _hit_net < 0 or delta <= 0.0:
		return
	_hit_time += delta
	var push := _hit_push * exp(-_hit_time * 2.8) * cos(_hit_time * 13.0)
	if _hit_time > 2.5:
		push = 0.0
	_nets[_hit_net].set_shader_parameter("push", push)
	if _hit_time > 2.5:
		_hit_net = -1

func _crowd_material(rng: RandomNumberGenerator, density: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	var crowd_texture := load("res://assets/crowd/p90_crowd_broadcast.jpg") as Texture2D
	if crowd_texture == null:
		# Keep the stadium loadable if an asset is missing from a local checkout.
		var image := Image.create(512, 256, false, Image.FORMAT_RGB8)
		image.fill(Color("2c2d31"))
		for row in 16:
			var x := rng.randi_range(0, 5)
			while x < 505:
				var y := row * 16
				if rng.randf() > (1.0 - density) * 0.65:
					var shirt: Color = CROWD[rng.randi() % CROWD.size()]
					var dy := rng.randi_range(-1, 1)
					image.fill_rect(Rect2i(x + 1, y + 6 + dy, 5, 9), shirt)
					image.fill_rect(Rect2i(x, y + 8 + dy, 7, 7), shirt)
					image.fill_rect(Rect2i(x + 2, y + 2 + dy, 3, 4), SKIN[rng.randi() % SKIN.size()])
				x += rng.randi_range(7, 9)
		image.generate_mipmaps()
		crowd_texture = ImageTexture.create_from_image(image)
	material.albedo_texture = crowd_texture
	material.roughness = 1.0
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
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

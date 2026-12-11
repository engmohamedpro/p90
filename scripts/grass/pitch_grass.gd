# The P90 pitch: the turf surface (one plane, one draw call) plus 3D grass blades near the camera.
#
#   var pitch := PitchGrass.new()
#   pitch.auto_build = false            # when the owner calls build() itself (stadium.gd does)
#   add_child(pitch)
#   pitch.build(noise_texture, {"surface_wear": 0.18, "moisture": 0.08})
#   pitch.set_quality("medium")         # "low" / "medium" / "high", see grass_quality.gd
#
# Used by scripts/stadium.gd for matches, and on its own by scenes/pitch/pitch.tscn and the
# grass preview scene. The surface plane matches the legacy one exactly (124 x 91 m at z +0.75,
# reaching the far stand wall and the tunnel), so the stadium around it is unchanged.
extends Node3D

const GrassQuality := preload("res://scripts/grass/grass_quality.gd")
const GrassLodController := preload("res://scripts/grass/grass_lod_controller.gd")
const TurfNoise := preload("res://scripts/grass/turf_noise.gd")

const TURF_MATERIALS := {
	"low": preload("res://materials/grass/turf_low.tres"),
	"medium": preload("res://materials/grass/turf_medium.tres"),
	"high": preload("res://materials/grass/turf_high.tres"),
}
const BLADE_MATERIAL := preload("res://materials/grass/grass_blade.tres")

const PLANE_SIZE := Vector2(124.0, 91.0)
const PLANE_OFFSET := Vector3(0.0, 0.0, 0.75)

@export var auto_build := true               # build in _ready() with the exported settings
@export_enum("low", "medium", "high") var quality := "high"
@export var noise_seed := 2026
@export_range(0.0, 1.0) var surface_wear := 0.18
@export_range(0.0, 1.0) var moisture := 0.08

var surface: MeshInstance3D = null
var grass: GrassLodController = null
var turf_tier := ""
var _turf: Dictionary = {}                   # tier -> its own ShaderMaterial
var _blade_material: ShaderMaterial = null
var _built := false

func _ready() -> void:
	if auto_build and not _built:
		var rng := RandomNumberGenerator.new()
		rng.seed = noise_seed
		build(TurfNoise.build(rng), {"surface_wear": surface_wear, "moisture": moisture})
		set_quality(quality)

func build(noise: Texture2D, options: Dictionary = {}) -> void:
	_built = true
	surface_wear = clampf(float(options.get("surface_wear", surface_wear)), 0.0, 1.0)
	moisture = clampf(float(options.get("moisture", moisture)), 0.0, 1.0)
	var shared := {"noise": noise, "surface_wear": surface_wear, "moisture": moisture}
	for tier in TURF_MATERIALS:
		var material: ShaderMaterial = (TURF_MATERIALS[tier] as ShaderMaterial).duplicate()
		for key in shared:
			material.set_shader_parameter(key, shared[key])
		_turf[tier] = material
	_blade_material = BLADE_MATERIAL.duplicate() as ShaderMaterial
	for key in shared:
		_blade_material.set_shader_parameter(key, shared[key])

	var plane := PlaneMesh.new()
	plane.size = PLANE_SIZE
	surface = MeshInstance3D.new()
	surface.name = "PitchSurface"
	surface.mesh = plane
	surface.position = PLANE_OFFSET
	add_child(surface)

	grass = GrassLodController.new()
	grass.name = "GrassBlades"
	add_child(grass)
	grass.setup(GrassQuality.preset(quality), _blade_material)
	set_turf_tier(str(GrassQuality.preset(quality).turf))

# The whole tier: turf shader and blade budget.
func set_quality(tier: String) -> void:
	if not GrassQuality.PRESETS.has(tier):
		tier = "high"
	quality = tier
	if not _built:
		return
	var p := GrassQuality.preset(tier)
	set_turf_tier(str(p.turf))
	grass.set_preset(p)

# Only the surface shader ("low" / "medium" / "high").
func set_turf_tier(tier: String) -> void:
	if not _turf.has(tier) or surface == null:
		return
	turf_tier = tier
	surface.material_override = _turf[tier]

# Same value on every turf tier and on the blades (e.g. "surface_wear", "moisture", "grass_light").
func set_turf_parameter(key: String, value: Variant) -> void:
	for tier in _turf:
		(_turf[tier] as ShaderMaterial).set_shader_parameter(key, value)
	if _blade_material != null:
		_blade_material.set_shader_parameter(key, value)

func set_camera(cam: Camera3D) -> void:
	if grass != null:
		grass.camera = cam

func turf_material() -> ShaderMaterial:
	return _turf.get(turf_tier, null)

func blade_material() -> ShaderMaterial:
	return _blade_material

func stats() -> Dictionary:
	var out: Dictionary = grass.stats.duplicate() if grass != null else {}
	out["turf"] = turf_tier
	out["quality"] = quality
	return out

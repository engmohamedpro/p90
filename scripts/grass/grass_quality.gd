# Grass quality presets, one row per graphics tier (the same "low" / "medium" / "high" names as
# scripts/quality.gd, which picks the tier). Every number that costs GPU time lives here.
#
# turf:          which surface shader: "low" (2 texture reads, no normal map, no specular),
#                "medium" (7 reads) or "high" (11 reads); see shaders/grass/turf_*.gdshader
# blades:        draw real 3D blades near the camera at all
# chunk_size:    metres per side of one MultiMesh chunk (one draw call, culled as a unit)
# grid:          chunks per side of the pool that follows the camera (grid x grid nodes at most)
# near_density:  tufts per square metre in the dense LOD0 chunks
# far_density:   tufts per square metre in the LOD1 chunks (a prefix of the LOD0 pattern)
# lod0_blades:   blades per tuft in LOD0 (3 segments, 5 triangles each)
# lod1_blades:   blades per tuft in LOD1 (2 segments, 3 triangles each; the first blades of LOD0)
# near_px:       a chunk is LOD0 while the ground there is finer than this many metres per pixel
# far_px:        no blades where a pixel covers more than this (a blade would be < ~3 px tall)
# max_distance:  hard cap in metres on how far blades reach, whatever the lens
# height_scale:  blade height multiplier (1.0 = a 30-45 mm match-day cut)
extends RefCounted

const PRESETS := {
	"low": {
		"turf": "low", "blades": false,
		"chunk_size": 2.5, "grid": 4, "near_density": 24.0, "far_density": 10.0,
		"lod0_blades": 6, "lod1_blades": 3, "near_px": 0.003, "far_px": 0.006,
		"max_distance": 5.0, "height_scale": 1.0,
	},
	"medium": {
		"turf": "medium", "blades": true,
		"chunk_size": 2.5, "grid": 6, "near_density": 40.0, "far_density": 16.0,
		"lod0_blades": 9, "lod1_blades": 5, "near_px": 0.0035, "far_px": 0.008,
		"max_distance": 9.0, "height_scale": 1.0,
	},
	"high": {
		"turf": "high", "blades": true,
		"chunk_size": 2.5, "grid": 10, "near_density": 72.0, "far_density": 28.0,
		"lod0_blades": 12, "lod1_blades": 6, "near_px": 0.004, "far_px": 0.011,
		"max_distance": 14.0, "height_scale": 1.0,
	},
}

static func preset(tier: String) -> Dictionary:
	return (PRESETS[tier] if PRESETS.has(tier) else PRESETS["high"]).duplicate()

# Rough upper bound on blade triangles for one chunk of each LOD, for the docs and the HUD.
static func chunk_triangles(p: Dictionary) -> Vector2i:
	var area: float = float(p.chunk_size) * float(p.chunk_size)
	var near := int(round(float(p.near_density) * area)) * int(p.lod0_blades) * 5
	var far := int(round(float(p.far_density) * area)) * int(p.lod1_blades) * 3
	return Vector2i(near, far)

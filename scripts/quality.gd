# Graphics quality tiers: low, medium, high.
#
# Everything that costs GPU or CPU time on a weak phone is a number in PRESETS, so one tier
# is one row and nothing else in the game needs to know the device. main.gd applies a tier
# with apply_quality(); the HUD "Quality" button and the touch "GFX" button cycle through them.
#
# Which tier is used (first match wins):
#   1. data/match.json > graphics > quality, when it is "low", "medium" or "high"
#   2. the tier the player last picked (saved in user://quality.cfg)
#   3. detect(): phones and the web build start on "low" (or "medium" on a big phone),
#      desktop starts on "high", which is the original look of the game.
extends RefCounted

const TIERS := ["low", "medium", "high"]
const SAVE_PATH := "user://quality.cfg"

# msaa:            0 off, 1 = 2x, 2 = 4x (Viewport.MSAA)
# scale:           3D render resolution (the HUD stays sharp at full resolution)
# upscale:         how a scale below 1 is stretched to the screen: "fsr" (AMD FSR 1.0, edge-aware
#                  upscale + sharpen, keeps turf and lines crisp) or "bilinear" (cheapest, soft)
# fps:             frame cap; 30 matches the 30 Hz simulation exactly and halves the animation work
# aniso:           0 off, 1 = 2x, 2 = 4x, 3 = 8x (keeps the turf sharp at broadcast angles)
# shadows:         the one sun shadow; the soft blob under every player stays
# player_shadows:  players also cast into the sun shadow (each is drawn a second time, about 17k skinned vertices)
# glow, adjust:    post-processing passes (glow needs a float framebuffer on mobile GPUs)
# fog:             per-pixel haze in every material
# grade:           0 none, 1 cheap vignette overlay, 2 full broadcast grade (reads the whole screen)
# crowd:           instanced spectators, 0 = whatever data/match.json asks for
# floodlights:     spot lights that every lit surface loops over per pixel (max 8)
# lite_pitch:      turf shader with two texture reads instead of eight, no normal map or specular
# lite_players:    kit and skin without normal map and rim light, meshes drop to lower LODs sooner
const PRESETS := {
	"low": {
		"msaa": 0, "scale": 0.65, "upscale": "fsr", "fps": 30, "aniso": 0,
		"shadows": false, "player_shadows": false, "shadow_distance": 60.0, "shadow_atlas": 1024,
		"glow": false, "adjust": false, "fog": false, "grade": 0,
		"crowd": 3000, "floodlights": 4, "lite_pitch": true, "lite_players": true,
	},
	"medium": {
		"msaa": 0, "scale": 0.8, "upscale": "fsr", "fps": 30, "aniso": 2,
		"shadows": true, "player_shadows": false, "shadow_distance": 75.0, "shadow_atlas": 2048,
		"glow": false, "adjust": true, "fog": true, "grade": 1,
		"crowd": 9000, "floodlights": 4, "lite_pitch": false, "lite_players": false,
	},
	"high": {
		"msaa": 1, "scale": 1.0, "upscale": "bilinear", "fps": 60, "aniso": 3,
		"shadows": true, "player_shadows": true, "shadow_distance": 115.0, "shadow_atlas": 4096,
		"glow": true, "adjust": true, "fog": true, "grade": 2,
		"crowd": 0, "floodlights": 4, "lite_pitch": false, "lite_players": false,
	},
}

static func choose(graphics: Dictionary) -> String:
	var wanted := str(graphics.get("quality", "auto"))
	if PRESETS.has(wanted):
		return wanted
	var saved := _load_saved()
	if PRESETS.has(saved):
		return saved
	return detect()

static func detect() -> String:
	if OS.has_feature("mobile") or OS.has_feature("web"):
		var memory: Dictionary = OS.get_memory_info()
		var physical := int(memory.get("physical", -1))
		if physical >= 7 * 1073741824 and OS.get_processor_count() >= 8:
			return "medium"
		return "low"
	return "high"

static func next(tier: String) -> String:
	return TIERS[(TIERS.find(tier) + 1) % TIERS.size()]

# How many fans to build for a tier. `configured` is data/match.json > graphics > crowd_instances.
static func crowd_budget(tier: String, configured: int) -> int:
	var cap := int(PRESETS[tier].crowd)
	return configured if cap <= 0 else mini(configured, cap)

static func save(tier: String) -> void:
	var file := ConfigFile.new()
	file.set_value("graphics", "quality", tier)
	file.save(SAVE_PATH)

static func _load_saved() -> String:
	var file := ConfigFile.new()
	if file.load(SAVE_PATH) != OK:
		return ""
	return str(file.get_value("graphics", "quality", ""))

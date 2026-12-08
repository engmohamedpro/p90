extends RefCounted
class_name Plus90Progression
## Level-curve math for P90. Every number lives in data/progression.json:
## tuning the grind is a data edit, never a code change.
##
## The server stores only the raw totals (xp, coins). Level is DERIVED here
## from the shared curve, so there is exactly one source of truth per value
## and no denormalized level column to drift out of sync.

const CURVE_PATH := "res://data/progression.json"

var base_xp := 120
var exponent := 1.7
var max_level := 99


func _init() -> void:
	var parsed: Variant = null
	var res: Variant = load(CURVE_PATH)
	if res is JSON:
		parsed = res.data
	else:
		var f := FileAccess.open(CURVE_PATH, FileAccess.READ)
		if f != null:
			parsed = JSON.parse_string(f.get_as_text())
			f.close()
	if parsed is Dictionary and parsed.get("xp_curve") is Dictionary:
		var curve: Dictionary = parsed["xp_curve"]
		base_xp = int(curve.get("base", base_xp))
		exponent = float(curve.get("exponent", exponent))
		max_level = int(curve.get("max_level", max_level))
	else:
		push_error("Plus90Progression: could not read " + CURVE_PATH + ", using defaults")


## Total XP required to REACH a level (level 1 starts at 0).
func total_xp_for_level(level: int) -> int:
	var l := clampi(level, 1, max_level)
	if l <= 1:
		return 0
	return int(round(float(base_xp) * pow(float(l - 1), exponent)))


func level_for_xp(xp: int) -> int:
	var level := 1
	while level < max_level and xp >= total_xp_for_level(level + 1):
		level += 1
	return level


## Everything the home HUD needs in one dictionary:
##   level, into (xp inside the level), need (xp for the next level),
##   ratio (0.0-1.0), maxed (true at the cap).
func level_progress(xp: int) -> Dictionary:
	var level := level_for_xp(xp)
	if level >= max_level:
		return {"level": level, "into": 0, "need": 0, "ratio": 1.0, "maxed": true}
	var floor_xp := total_xp_for_level(level)
	var next_xp := total_xp_for_level(level + 1)
	var into := xp - floor_xp
	var need := maxi(1, next_xp - floor_xp)
	return {
		"level": level,
		"into": into,
		"need": need,
		"ratio": clampf(float(into) / float(need), 0.0, 1.0),
		"maxed": false,
	}

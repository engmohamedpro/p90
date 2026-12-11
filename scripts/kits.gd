# Kit colours for one match: the two teams, the two goalkeepers and the referee.
# Every colour set is chosen so that no two groups on the pitch look alike: the keepers and the
# referee take the candidate colours that are farthest from everything already in use.
#
# A kit is a Dictionary of Colors, consumed by PlayerView.set_kit():
#   shirt, shirt_trim, shorts, shorts_trim, socks, socks_trim, boots, boots_trim, gloves
class_name Kits
extends RefCounted

const GK_CANDIDATES := [
	Color(0.10, 0.72, 0.28),   # green
	Color(1.00, 0.50, 0.08),   # orange
	Color(0.85, 0.10, 0.55),   # magenta
	Color(0.08, 0.68, 0.86),   # cyan
	Color(0.52, 0.22, 0.82),   # purple
	Color(0.72, 0.90, 0.10),   # lime
]
const REF_CANDIDATES := [
	Color(0.98, 0.88, 0.10),   # yellow
	Color(0.20, 0.90, 0.35),   # neon green
	Color(1.00, 0.35, 0.70),   # pink
	Color(0.12, 0.12, 0.14),   # black
]
const DARK := Color(0.06, 0.06, 0.07)
const WHITE := Color(0.96, 0.96, 0.96)

static func luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b

# Perceptual-ish colour distance (redmean), 0 = identical, about 3 = opposite.
static func distance(a: Color, b: Color) -> float:
	var rm := (a.r + b.r) * 0.5
	var dr := a.r - b.r
	var dg := a.g - b.g
	var db := a.b - b.b
	return sqrt((2.0 + rm) * dr * dr + 4.0 * dg * dg + (3.0 - rm) * db * db)

static func _farthest(candidates: Array, used: Array) -> Color:
	var best: Color = candidates[0]
	var best_d := -1.0
	for c: Color in candidates:
		var nearest := 99.0
		for u: Color in used:
			nearest = minf(nearest, distance(c, u))
		if nearest > best_d:
			best_d = nearest
			best = c
	return best

# An outfield kit around one shirt colour.
static func outfield(shirt: Color) -> Dictionary:
	var light := luma(shirt) > 0.55
	var trim := DARK if light else WHITE
	return {
		"shirt": shirt, "shirt_trim": trim,
		"shorts": DARK if light else WHITE, "shorts_trim": shirt,
		"socks": shirt, "socks_trim": trim,
		"boots": DARK, "boots_trim": trim,
		"gloves": WHITE,
	}

static func goalkeeper(shirt: Color) -> Dictionary:
	var light := luma(shirt) > 0.5
	return {
		"shirt": shirt, "shirt_trim": DARK if light else WHITE,
		"shorts": shirt.darkened(0.62), "shorts_trim": shirt,
		"socks": shirt, "socks_trim": DARK if light else WHITE,
		"boots": DARK, "boots_trim": shirt,
		"gloves": WHITE if luma(shirt) < 0.62 else DARK,
	}

static func referee(shirt: Color) -> Dictionary:
	var dark_shirt := luma(shirt) < 0.2
	var trim := WHITE if dark_shirt else DARK
	return {
		"shirt": shirt, "shirt_trim": trim,
		"shorts": DARK, "shorts_trim": trim if dark_shirt else shirt,
		"socks": DARK, "socks_trim": trim if dark_shirt else shirt,
		"boots": DARK, "boots_trim": trim,
		"gloves": WHITE,
	}

# home / away: the two team colours. Returns {home, away, gk_home, gk_away, referee}.
static func build(home: Color, away: Color) -> Dictionary:
	# Two near-identical team colours: the away side switches to a white shirt with its colour as trim.
	var away_kit := outfield(away)
	if distance(home, away) < 0.75:
		away_kit = outfield(WHITE if luma(home) < 0.8 else Color(0.10, 0.12, 0.30))
		away_kit["shirt_trim"] = away
		away_kit["socks_trim"] = away
		away_kit["shorts_trim"] = away
	var used: Array = [home, away_kit.shirt]
	var gk_home_colour := _farthest(GK_CANDIDATES, used)
	used.append(gk_home_colour)
	var gk_away_colour := _farthest(GK_CANDIDATES, used)
	used.append(gk_away_colour)
	var ref_colour := _farthest(REF_CANDIDATES, used)
	return {
		"home": outfield(home),
		"away": away_kit,
		"gk_home": goalkeeper(gk_home_colour),
		"gk_away": goalkeeper(gk_away_colour),
		"referee": referee(ref_colour),
	}

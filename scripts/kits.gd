# Football kits for one match: the two teams, the two goalkeepers and the referee.
#
# A kit is a Dictionary of shader-parameter groups, applied by PlayerView.set_kit():
#   shirt  {pattern, color_a, color_b, sleeve_color, collar_color, cuff_color, number_color, stripe_width, band_width}
#   shorts {color_a, trim_color, band_color}
#   socks  {color_a, trim_color, band_color}
#   boots  {color_a, trim_color}
#   gloves Color
# Pattern ids match shaders/kit.gdshader: 0 solid, 1 stripes, 2 hoops, 3 halves, 4 sash,
# 5 pinstripe, 6 centre band, 7 chest band.
#
# Real clubs and nations are recognised by name and get their colour scheme and pattern
# (colours and stripes only; the crest, sponsor and maker mark drawn on the shirt are generic and invented, see Kits.crest_initials). Every other club gets a
# deterministic design built from its team colour, so each club looks different but the same
# club always looks the same. The keepers and the referee take the candidate colours farthest
# from everything already in use, and the away team switches to its second kit on a clash.
class_name Kits
extends RefCounted

const PATTERNS := {"solid": 0, "stripes": 1, "hoops": 2, "halves": 3, "sash": 4, "pin": 5, "band": 6, "chest": 7}
const DARK := "111317"
const WHITE := "ffffff"

# Short form: [pattern, a, b, sleeve, collar, number, shorts, shorts_trim, socks, socks_trim, width]
# Colours are hex. `b` is the second pattern colour (stripes, hoops, band...); width is the stripe/band size in metres.
const CLUBS := [
	# --- Spain ---
	{"keys": ["real madrid"], "home": ["solid", "ffffff", "ffffff", "ffffff", "1b2a5c", "1b2a5c", "ffffff", "1b2a5c", "ffffff", "1b2a5c", 0.062],
		"away": ["solid", "1d1d22", "1d1d22", "1d1d22", "febe10", "febe10", "1d1d22", "febe10", "1d1d22", "febe10", 0.062]},
	{"keys": ["barcelona", "barça", "barca"], "home": ["stripes", "a50044", "004d98", "004d98", "edbb00", "edbb00", "0b1e5b", "a50044", "0b1e5b", "a50044", 0.062],
		"away": ["solid", "edbb00", "edbb00", "edbb00", "111317", "111317", "111317", "edbb00", "111317", "edbb00", 0.062]},
	{"keys": ["atletico", "atlético"], "home": ["stripes", "cb3524", "ffffff", "272e61", "272e61", "1b1f4d", "272e61", "cb3524", "272e61", "cb3524", 0.062],
		"away": ["solid", "272e61", "272e61", "272e61", "cb3524", "ffffff", "272e61", "cb3524", "272e61", "cb3524", 0.062]},
	{"keys": ["sevilla"], "home": ["solid", "ffffff", "ffffff", "ffffff", "d6001c", "d6001c", "ffffff", "d6001c", "ffffff", "d6001c", 0.062]},
	{"keys": ["valencia"], "home": ["solid", "ffffff", "ffffff", "ffffff", "111317", "111317", "111317", "ffffff", "111317", "ffffff", 0.062]},
	{"keys": ["villarreal"], "home": ["solid", "fbe122", "fbe122", "fbe122", "0b4ea2", "0b4ea2", "0b4ea2", "fbe122", "fbe122", "0b4ea2", 0.062]},
	# --- England ---
	{"keys": ["manchester united", "man united", "man utd"], "home": ["solid", "da291c", "da291c", "da291c", "ffffff", "ffffff", "ffffff", "da291c", "111317", "da291c", 0.062],
		"away": ["solid", "1d1d22", "1d1d22", "1d1d22", "da291c", "ffffff", "1d1d22", "da291c", "1d1d22", "da291c", 0.062]},
	{"keys": ["manchester city", "man city"], "home": ["solid", "6cabdd", "6cabdd", "6cabdd", "ffffff", "1c2c5b", "ffffff", "6cabdd", "6cabdd", "ffffff", 0.062],
		"away": ["solid", "1c2c5b", "1c2c5b", "1c2c5b", "6cabdd", "ffffff", "1c2c5b", "6cabdd", "1c2c5b", "6cabdd", 0.062]},
	{"keys": ["liverpool"], "home": ["solid", "c8102e", "c8102e", "c8102e", "f6eb61", "f6eb61", "c8102e", "ffffff", "c8102e", "ffffff", 0.062],
		"away": ["solid", "1b3a52", "1b3a52", "1b3a52", "00b2a9", "ffffff", "1b3a52", "00b2a9", "1b3a52", "00b2a9", 0.062]},
	{"keys": ["arsenal"], "home": ["solid", "ef0107", "ef0107", "ffffff", "ffffff", "ffffff", "ffffff", "ef0107", "ef0107", "ffffff", 0.062],
		"away": ["solid", "f3e03c", "f3e03c", "f3e03c", "1c2a5a", "1c2a5a", "1c2a5a", "f3e03c", "f3e03c", "1c2a5a", 0.062]},
	{"keys": ["chelsea"], "home": ["solid", "034694", "034694", "034694", "ffffff", "ffffff", "034694", "ffffff", "034694", "ffffff", 0.062],
		"away": ["solid", "f4f4f4", "f4f4f4", "f4f4f4", "034694", "034694", "f4f4f4", "034694", "f4f4f4", "034694", 0.062]},
	{"keys": ["tottenham", "spurs"], "home": ["solid", "ffffff", "ffffff", "ffffff", "132257", "132257", "132257", "ffffff", "ffffff", "132257", 0.062],
		"away": ["solid", "132257", "132257", "132257", "ffffff", "ffffff", "132257", "ffffff", "132257", "ffffff", 0.062]},
	{"keys": ["newcastle"], "home": ["stripes", "111317", "ffffff", "111317", "111317", "d6b25e", "111317", "ffffff", "111317", "ffffff", 0.07]},
	{"keys": ["aston villa"], "home": ["solid", "670e36", "670e36", "95bfe5", "95bfe5", "95bfe5", "ffffff", "670e36", "95bfe5", "670e36", 0.062]},
	{"keys": ["everton"], "home": ["solid", "003399", "003399", "003399", "ffffff", "ffffff", "ffffff", "003399", "003399", "ffffff", 0.062]},
	{"keys": ["west ham"], "home": ["solid", "7a263a", "7a263a", "1bb1e7", "1bb1e7", "1bb1e7", "ffffff", "7a263a", "7a263a", "1bb1e7", 0.062]},
	{"keys": ["celtic"], "home": ["hoops", "018749", "ffffff", "ffffff", "018749", "111317", "ffffff", "018749", "ffffff", "018749", 0.062]},
	{"keys": ["rangers"], "home": ["solid", "1b458f", "1b458f", "1b458f", "ffffff", "ffffff", "ffffff", "1b458f", "111317", "1b458f", 0.062]},
	# --- Germany / France / Netherlands / Portugal ---
	{"keys": ["bayern"], "home": ["solid", "dc052d", "dc052d", "dc052d", "ffffff", "ffffff", "ffffff", "dc052d", "dc052d", "ffffff", 0.062]},
	{"keys": ["dortmund"], "home": ["solid", "fde100", "fde100", "fde100", "111317", "111317", "111317", "fde100", "111317", "fde100", 0.062]},
	{"keys": ["leverkusen"], "home": ["solid", "e32221", "e32221", "e32221", "111317", "ffffff", "111317", "e32221", "111317", "e32221", 0.062]},
	{"keys": ["paris", "psg"], "home": ["band", "004170", "e30613", "004170", "e30613", "ffffff", "004170", "e30613", "004170", "e30613", 0.05]},
	{"keys": ["marseille"], "home": ["solid", "ffffff", "ffffff", "ffffff", "2faee0", "2faee0", "ffffff", "2faee0", "ffffff", "2faee0", 0.062]},
	{"keys": ["lyon"], "home": ["solid", "ffffff", "ffffff", "ffffff", "1c2a5a", "d6001c", "ffffff", "1c2a5a", "ffffff", "d6001c", 0.062]},
	{"keys": ["ajax"], "home": ["band", "ffffff", "e2001a", "ffffff", "e2001a", "111317", "ffffff", "e2001a", "ffffff", "e2001a", 0.075]},
	{"keys": ["psv"], "home": ["stripes", "e2001a", "ffffff", "e2001a", "ffffff", "111317", "ffffff", "e2001a", "111317", "e2001a", 0.062]},
	{"keys": ["feyenoord"], "home": ["halves", "e2001a", "ffffff", "e2001a", "111317", "111317", "111317", "e2001a", "111317", "e2001a", 0.062]},
	{"keys": ["benfica"], "home": ["solid", "e30613", "e30613", "e30613", "ffffff", "ffffff", "ffffff", "e30613", "e30613", "ffffff", 0.062]},
	{"keys": ["porto"], "home": ["stripes", "003c7e", "ffffff", "003c7e", "003c7e", "d4af37", "ffffff", "003c7e", "ffffff", "003c7e", 0.062]},
	{"keys": ["sporting"], "home": ["hoops", "00a651", "ffffff", "ffffff", "00a651", "111317", "111317", "00a651", "00a651", "ffffff", 0.062]},
	# --- Italy ---
	{"keys": ["juventus"], "home": ["stripes", "111317", "ffffff", "ffffff", "111317", "d4af37", "111317", "ffffff", "111317", "ffffff", 0.062],
		"away": ["solid", "f1d6a0", "f1d6a0", "f1d6a0", "111317", "111317", "111317", "f1d6a0", "111317", "f1d6a0", 0.062]},
	{"keys": ["milan"], "home": ["stripes", "e30613", "111317", "111317", "ffffff", "ffffff", "111317", "e30613", "e30613", "111317", 0.062]},
	{"keys": ["inter"], "home": ["stripes", "0068a8", "111317", "111317", "f7d117", "f7d117", "111317", "0068a8", "0068a8", "111317", 0.062]},
	{"keys": ["napoli"], "home": ["solid", "12a0d7", "12a0d7", "12a0d7", "ffffff", "ffffff", "ffffff", "12a0d7", "12a0d7", "ffffff", 0.062]},
	{"keys": ["roma"], "home": ["solid", "8e1f2f", "8e1f2f", "8e1f2f", "f0bc42", "f0bc42", "ffffff", "8e1f2f", "8e1f2f", "f0bc42", 0.062]},
	{"keys": ["lazio"], "home": ["solid", "87d8f7", "87d8f7", "87d8f7", "ffffff", "ffffff", "ffffff", "87d8f7", "87d8f7", "ffffff", 0.062]},
	{"keys": ["fiorentina"], "home": ["solid", "5b2d8e", "5b2d8e", "5b2d8e", "ffffff", "ffffff", "ffffff", "5b2d8e", "5b2d8e", "ffffff", 0.062]},
	# --- Egypt / Middle East / Africa ---
	{"keys": ["al ahly", "ahly"], "home": ["solid", "d6001c", "d6001c", "d6001c", "ffffff", "ffffff", "ffffff", "d6001c", "d6001c", "ffffff", 0.062]},
	{"keys": ["zamalek"], "home": ["solid", "ffffff", "ffffff", "ffffff", "d6001c", "d6001c", "ffffff", "d6001c", "ffffff", "d6001c", 0.062]},
	{"keys": ["al hilal", "al-hilal"], "home": ["solid", "0068b3", "0068b3", "0068b3", "ffffff", "ffffff", "0068b3", "ffffff", "0068b3", "ffffff", 0.062]},
	{"keys": ["al nassr", "al-nassr"], "home": ["solid", "fdd700", "fdd700", "003c8f", "003c8f", "003c8f", "003c8f", "fdd700", "fdd700", "003c8f", 0.062]},
	# --- South America ---
	{"keys": ["boca"], "home": ["chest", "003f87", "f7d117", "003f87", "f7d117", "ffffff", "003f87", "f7d117", "003f87", "f7d117", 0.075]},
	{"keys": ["river plate"], "home": ["sash", "ffffff", "e30613", "ffffff", "111317", "111317", "111317", "e30613", "ffffff", "e30613", 0.05]},
	{"keys": ["flamengo"], "home": ["hoops", "e30613", "111317", "111317", "ffffff", "ffffff", "111317", "e30613", "111317", "e30613", 0.07]},
	# --- Nations ---
	{"keys": ["brazil"], "home": ["solid", "ffdc02", "ffdc02", "ffdc02", "009c3b", "009c3b", "0c4ba2", "ffffff", "ffffff", "009c3b", 0.062]},
	{"keys": ["argentina"], "home": ["stripes", "74acdf", "ffffff", "74acdf", "111317", "111317", "111317", "74acdf", "ffffff", "111317", 0.07]},
	{"keys": ["france"], "home": ["solid", "0a2a6e", "0a2a6e", "0a2a6e", "ee1c25", "ffffff", "ffffff", "0a2a6e", "ee1c25", "ffffff", 0.062]},
	{"keys": ["germany"], "home": ["solid", "ffffff", "ffffff", "ffffff", "111317", "111317", "111317", "ffffff", "ffffff", "111317", 0.062]},
	{"keys": ["spain"], "home": ["solid", "c60b1e", "c60b1e", "c60b1e", "ffc400", "ffc400", "0a2a6e", "ffc400", "c60b1e", "ffc400", 0.062]},
	{"keys": ["italy"], "home": ["solid", "0a4ca8", "0a4ca8", "0a4ca8", "ffffff", "ffffff", "ffffff", "0a4ca8", "0a4ca8", "ffffff", 0.062]},
	{"keys": ["england"], "home": ["solid", "ffffff", "ffffff", "ffffff", "1c2a5a", "1c2a5a", "1c2a5a", "ffffff", "ffffff", "1c2a5a", 0.062]},
	{"keys": ["portugal"], "home": ["solid", "9c1b34", "9c1b34", "9c1b34", "0b6b3a", "ffd400", "0b6b3a", "9c1b34", "9c1b34", "0b6b3a", 0.062]},
	{"keys": ["netherlands", "holland"], "home": ["solid", "ff6a00", "ff6a00", "ff6a00", "ffffff", "ffffff", "ffffff", "ff6a00", "ff6a00", "ffffff", 0.062]},
	{"keys": ["egypt"], "home": ["solid", "c8102e", "c8102e", "c8102e", "ffffff", "ffffff", "ffffff", "c8102e", "111317", "c8102e", 0.062]},
	{"keys": ["morocco"], "home": ["solid", "c1272d", "c1272d", "c1272d", "006233", "006233", "c1272d", "006233", "c1272d", "006233", 0.062]},
]

const GK_CANDIDATES := ["19b848", "ff8014", "d91a8c", "14adda", "8538d1", "b8e61a"]
const REF_CANDIDATES := ["fae61a", "33e659", "ff59b3", "1f1f24"]
# Boots are personal: [upper, trim]
const BOOTS := [
	["14161a", "ffffff"], ["14161a", "e5ff00"], ["f4f4f4", "14161a"], ["14161a", "ff6a00"],
	["e5ff00", "14161a"], ["00a3ff", "14161a"], ["14161a", "00c2ff"], ["ff6a00", "14161a"],
	["14161a", "ff4fa3"], ["c9ced4", "14161a"],
]


static func luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


# Perceptual-ish colour distance (redmean): 0 = identical, about 3 = opposite.
static func distance(a: Color, b: Color) -> float:
	var rm := (a.r + b.r) * 0.5
	var dr := a.r - b.r
	var dg := a.g - b.g
	var db := a.b - b.b
	return sqrt((2.0 + rm) * dr * dr + 4.0 * dg * dg + (3.0 - rm) * db * db)


static func _farthest(candidates: Array, used: Array) -> Color:
	var best := Color(candidates[0])
	var best_d := -1.0
	for hex: String in candidates:
		var c := Color(hex)
		var nearest := 99.0
		for u: Color in used:
			nearest = minf(nearest, distance(c, u))
		if nearest > best_d:
			best_d = nearest
			best = c
	return best


# From the short table form to a kit.
static func _from_row(row: Array) -> Dictionary:
	var width: float = float(row[10])
	return {
		"shirt": {
			"pattern": PATTERNS[row[0]], "color_a": Color(row[1]), "color_b": Color(row[2]),
			"sleeve_color": Color(row[3]), "collar_color": Color(row[4]), "cuff_color": Color(row[4]),
			"number_color": Color(row[5]), "stripe_width": width, "band_width": width,
		},
		"shorts": {"color_a": Color(row[6]), "trim_color": Color(row[7]), "band_color": Color(row[6])},
		"socks": {"color_a": Color(row[8]), "trim_color": Color(row[9]), "band_color": Color(row[9])},
		"boots": {"color_a": Color(BOOTS[0][0]), "trim_color": Color(BOOTS[0][1])},
		"gloves": Color(WHITE),
	}


static func _find_club(team_name: String) -> Dictionary:
	var lower := team_name.to_lower()
	for club: Dictionary in CLUBS:
		for key: String in club.keys:
			if lower.contains(key):
				return club
	return {}


# A kit for a club the table does not know, built from its team colour. Deterministic per club name.
static func generic(team_name: String, colour: Color, away := false) -> Dictionary:
	var h: int = abs(team_name.hash())
	var light := luma(colour) > 0.6
	var contrast := Color(DARK) if light else Color(WHITE)
	if away:
		# Second kit: white (or navy on a light club) with the club colour as trim.
		var base := Color("f2f2f2") if not light else Color("1a2447")
		var trim := colour
		var ink := Color(DARK) if luma(base) > 0.5 else Color(WHITE)
		return _from_row([
			"solid", base.to_html(false), base.to_html(false), base.to_html(false), trim.to_html(false),
			trim.to_html(false) if distance(trim, base) > 0.8 else ink.to_html(false),
			base.to_html(false), trim.to_html(false), base.to_html(false), trim.to_html(false), 0.062])
	var table := ["solid", "solid", "solid", "stripes", "stripes", "hoops", "halves", "sash", "pin", "band"]
	var pattern: String = table[h % table.size()]
	var second := contrast
	var shorts := Color(WHITE) if luma(colour) < 0.5 else Color(DARK)
	if pattern == "solid" and (h / 7) % 3 == 0:
		shorts = colour
	var number := contrast
	var width := 0.062 if pattern != "band" and pattern != "sash" else 0.05
	return _from_row([
		pattern, colour.to_html(false), second.to_html(false), colour.to_html(false), contrast.to_html(false),
		number.to_html(false), shorts.to_html(false), colour.to_html(false), colour.to_html(false), contrast.to_html(false), width])


static func _outfield(team: Dictionary, away: bool) -> Dictionary:
	var name := str(team.get("name", ""))
	var colour := Color(str(team.get("color", "c8102e")))
	var club := _find_club(name)
	if not club.is_empty():
		if away and club.has("away"):
			return _from_row(club.away)
		if away:
			return generic(name, Color(club.home[1]), true)
		return _from_row(club.home)
	return generic(name, colour, away)


static func main_colour(kit: Dictionary) -> Color:
	return kit.shirt.color_a


static func _distance_kits(a: Dictionary, b: Dictionary) -> float:
	var d := distance(main_colour(a), main_colour(b))
	if int(a.shirt.pattern) != 0 or int(b.shirt.pattern) != 0:
		d = minf(d, distance(a.shirt.color_b, b.shirt.color_a))
		d = minf(d, distance(a.shirt.color_a, b.shirt.color_b))
	return d


static func goalkeeper(shirt: Color) -> Dictionary:
	var light := luma(shirt) > 0.5
	var ink := Color(DARK) if light else Color(WHITE)
	var shorts := shirt.darkened(0.62)
	return {
		"shirt": {
			"pattern": 0, "color_a": shirt, "color_b": shirt, "sleeve_color": shirt, "collar_color": ink,
			"cuff_color": ink, "number_color": ink, "stripe_width": 0.062, "band_width": 0.05,
		},
		"shorts": {"color_a": shorts, "trim_color": shirt, "band_color": shorts},
		"socks": {"color_a": shirt, "trim_color": ink, "band_color": ink},
		"boots": {"color_a": Color(BOOTS[0][0]), "trim_color": shirt},
		"gloves": Color(WHITE) if luma(shirt) < 0.62 else Color(DARK),
	}


static func referee(shirt: Color) -> Dictionary:
	var dark_shirt := luma(shirt) < 0.2
	var ink := Color(WHITE) if dark_shirt else Color(DARK)
	return {
		"shirt": {
			"pattern": 0, "color_a": shirt, "color_b": shirt, "sleeve_color": shirt, "collar_color": ink,
			"cuff_color": ink, "number_color": shirt, "stripe_width": 0.062, "band_width": 0.05,
		},
		"shorts": {"color_a": Color(DARK), "trim_color": ink if dark_shirt else shirt, "band_color": Color(DARK)},
		"socks": {"color_a": Color(DARK), "trim_color": ink if dark_shirt else shirt, "band_color": ink if dark_shirt else shirt},
		"boots": {"color_a": Color(BOOTS[0][0]), "trim_color": Color(BOOTS[0][1])},
		"gloves": Color(WHITE),
	}


# Personal boots for player `index` (deterministic). Goalkeepers favour black or neon.
static func boots_for(index: int, keeper := false) -> Dictionary:
	var pick: Array = BOOTS[(index * 7 + 3) % BOOTS.size()]
	if keeper:
		pick = BOOTS[0] if index % 2 == 0 else BOOTS[1]
	return {"color_a": Color(pick[0]), "trim_color": Color(pick[1])}


# team0 / team1: dictionaries with at least "name" and "color" (as in data/match.json > teams).
# Returns {home, away, gk_home, gk_away, referee}: `away` is the second team's kit as it plays
# in this match (its own home kit unless that clashes with the first team's).
static func build(team0: Dictionary, team1: Dictionary) -> Dictionary:
	var home := _outfield(team0, false)
	var away := _outfield(team1, false)
	if _distance_kits(home, away) < 0.8:
		away = _outfield(team1, true)
		if _distance_kits(home, away) < 0.8:
			away = generic("%s alt" % team1.get("name", ""), Color("f2c200"), false)
			away.shirt.pattern = 0
	var used: Array = [main_colour(home), main_colour(away), Color(home.shirt.color_b), Color(away.shirt.color_b)]
	var gk_home := _farthest(GK_CANDIDATES, used)
	used.append(gk_home)
	var gk_away := _farthest(GK_CANDIDATES, used)
	used.append(gk_away)
	var ref := _farthest(REF_CANDIDATES, used)
	return {
		"home": home, "away": away,
		"gk_home": goalkeeper(gk_home), "gk_away": goalkeeper(gk_away),
		"referee": referee(ref),
	}

# ---- shirt print: crest initials, chest sponsor ----------------------------------------------------
# The crest is a plain shield with the club's initials and the sponsor is one of the game's invented
# brands, so no real marks are used.
const SPONSORS := ["ORBIT MOBILE", "NOVA BANK", "ARCTIC COLA", "SKYLINE AIR", "VERTEX", "AURORA"]
const _SKIP_WORDS := ["fc", "cf", "afc", "sc", "ac", "club", "de", "the"]

static func crest_initials(team_name: String) -> String:
	var out := ""
	for w in team_name.split(" ", false):
		if _SKIP_WORDS.has(w.to_lower()):
			continue
		out += w.substr(0, 1).to_upper()
	if out.length() == 1:
		var longest := ""
		for w in team_name.split(" ", false):
			if w.length() > longest.length():
				longest = w
		out = longest.substr(0, 3).to_upper()
	return out.substr(0, 3)

static func sponsor_for(team_name: String) -> String:
	return SPONSORS[absi(hash(team_name.to_lower())) % SPONSORS.size()]

# Surname for the back of the shirt: "A. Haddad" -> "HADDAD".
static func shirt_name(full: String) -> String:
	var parts := full.strip_edges().split(" ", false)
	if parts.is_empty():
		return ""
	return parts[parts.size() - 1].to_upper()

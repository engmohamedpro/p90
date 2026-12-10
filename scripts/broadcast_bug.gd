# TV-style broadcast graphics drawn in code: the score bug (team blocks, score,
# crest, clock, added-time tab, red-card pips) and the top-right channel watermark.
# To use a custom channel PNG, place it at res://textures/channel_logo.png.
extends Control

const LOGO_PATH := "res://textures/channel_logo.png"
const TEAM_W := 78.0
const STRIPE_W := 6.0
const DIGIT_W := 42.0
const CREST_R := 18.0
const BAR_H := 36.0
const CLOCK_W := 102.0
const ADDED_W := 42.0

var kind := "score"
var home_name := "FAL"
var away_name := "LIO"
var home_color := Color("c8102e")
var away_color := Color("1b2a5e")
var base_bg := Color("160826")
var time_bg := Color("2e0d4d")
var accent_gold := Color("f2c64d")
var home_goals := 0
var away_goals := 0
var clock_text := "00:00"
var half_text := "1H"
var added_minutes := 0
var home_reds := 0
var away_reds := 0
var channel_name := "beIN"
var channel_tag := "SPORTS 1"

var _flash_team := -1
var _flash_t := 0.0
var _font: Font
var _font_bold: Font
var _logo: Texture2D

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sys := SystemFont.new()
	sys.font_names = PackedStringArray(["DIN Condensed", "Barlow Condensed", "Arial Narrow", "Helvetica Neue", "DejaVu Sans"])
	sys.font_weight = 600
	_font = sys
	var sys_bold := SystemFont.new()
	sys_bold.font_names = sys.font_names
	sys_bold.font_weight = 800
	_font_bold = sys_bold

func broadcast_font(bold: bool = true) -> Font:
	return _font_bold if bold else _font

func setup_score(home: String, away: String, home_col: Color, away_col: Color) -> void:
	kind = "score"
	home_name = home.to_upper()
	away_name = away.to_upper()
	home_color = home_col
	away_color = away_col
	var w := (STRIPE_W + TEAM_W + DIGIT_W) * 2.0 + CREST_R * 2.0 + CLOCK_W + ADDED_W + 16.0
	custom_minimum_size = Vector2(w, BAR_H + 14.0)
	size = custom_minimum_size

func setup_channel(name_text: String, tag_text: String) -> void:
	kind = "channel"
	channel_name = name_text
	channel_tag = tag_text
	if ResourceLoader.exists(LOGO_PATH):
		_logo = load(LOGO_PATH) as Texture2D
	var width := 214.0
	if _logo != null:
		width = 34.0 * float(_logo.get_width()) / maxf(float(_logo.get_height()), 1.0)
	custom_minimum_size = Vector2(width, 34.0)
	size = custom_minimum_size

func trigger_goal_flash(team: int) -> void:
	_flash_team = team
	_flash_t = 2.4
	set_process(true)

func _process(delta: float) -> void:
	if _flash_t > 0.0:
		_flash_t = maxf(0.0, _flash_t - delta)
		queue_redraw()
	else:
		_flash_team = -1
		set_process(false)

func set_state(h_goals: int, a_goals: int, clock: String, half: String, added_mins: int = 0, h_reds: int = 0, a_reds: int = 0) -> void:
	if h_goals == home_goals and a_goals == away_goals and clock == clock_text and half == half_text and added_mins == added_minutes and h_reds == home_reds and a_reds == away_reds:
		return
	home_goals = h_goals
	away_goals = a_goals
	clock_text = clock
	half_text = half
	added_minutes = added_mins
	home_reds = h_reds
	away_reds = a_reds
	queue_redraw()

func _draw() -> void:
	if kind == "channel":
		_draw_channel()
	else:
		_draw_score()

func _text(font: Font, text: String, centre: Vector2, size_px: int, colour: Color) -> void:
	var extent := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px)
	var at := Vector2(centre.x - extent.x * 0.5, centre.y + font.get_ascent(size_px) - extent.y * 0.5)
	font.draw_string_outline(get_canvas_item(), at + Vector2(0, 1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, 3, Color(0, 0, 0, 0.45))
	font.draw_string(get_canvas_item(), at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, colour)

func _panel(rect: Rect2, colour: Color, radii: Vector4, shadow: bool = true) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = colour
	box.corner_radius_top_left = int(radii.x)
	box.corner_radius_top_right = int(radii.y)
	box.corner_radius_bottom_right = int(radii.z)
	box.corner_radius_bottom_left = int(radii.w)
	if shadow:
		box.shadow_color = Color(0, 0, 0, 0.42)
		box.shadow_size = 6
		box.shadow_offset = Vector2(0, 2)
	draw_style_box(box, rect)

func _draw_score() -> void:
	var y0 := 4.0
	# Inline modern broadcast bar: [LIVE/CLOCK] [ | FAL  0 ] (crest) [ 0  LIO | ] (+added)
	var clock_rect := Rect2(0.0, y0, CLOCK_W, BAR_H)
	_panel(clock_rect, time_bg, Vector4(5, 0, 0, 5))
	draw_rect(Rect2(0.0, y0, CLOCK_W, 2.0), accent_gold)
	_text(_font_bold, clock_text, Vector2(CLOCK_W * 0.38, y0 + BAR_H * 0.5), 21, Color.WHITE)
	_text(_font, half_text, Vector2(CLOCK_W * 0.80, y0 + BAR_H * 0.5), 14, Color(0.95, 0.85, 1.0, 0.78))

	var x := CLOCK_W + 2.0
	var score_w := (STRIPE_W + TEAM_W + DIGIT_W) * 2.0 + 18.0
	var cx := x + score_w * 0.5

	# Main dark-plum score chassis.
	_panel(Rect2(x, y0, score_w, BAR_H), base_bg, Vector4(0, 5, 5, 0))
	# Team kit color accent bars.
	draw_rect(Rect2(x, y0, STRIPE_W, BAR_H), home_color)
	draw_rect(Rect2(x + score_w - STRIPE_W, y0, STRIPE_W, BAR_H), away_color)

	# Goal flash pulse on scoring team side.
	if _flash_t > 0.0 and _flash_team >= 0:
		var pulse := 0.25 + 0.25 * sin(_flash_t * 14.0)
		var flash_col := Color(accent_gold.r, accent_gold.g, accent_gold.b, pulse)
		if _flash_team == 0:
			draw_rect(Rect2(x + STRIPE_W, y0, score_w * 0.5 - STRIPE_W, BAR_H), flash_col)
		else:
			draw_rect(Rect2(cx, y0, score_w * 0.5 - STRIPE_W, BAR_H), flash_col)

	# Soft broadcast glass sheen on top edge.
	draw_rect(Rect2(x, y0, score_w, BAR_H * 0.42), Color(1, 1, 1, 0.07))

	# Team short codes & score digits.
	var home_name_cx := x + STRIPE_W + TEAM_W * 0.5
	var home_dig_cx := x + STRIPE_W + TEAM_W + DIGIT_W * 0.45
	var away_dig_cx := x + score_w - STRIPE_W - TEAM_W - DIGIT_W * 0.45
	var away_name_cx := x + score_w - STRIPE_W - TEAM_W * 0.5
	_text(_font_bold, home_name, Vector2(home_name_cx, y0 + BAR_H * 0.5), 22, Color.WHITE)
	_text(_font_bold, away_name, Vector2(away_name_cx, y0 + BAR_H * 0.5), 22, Color.WHITE)

	# Subtle darker score well behind digits.
	draw_rect(Rect2(cx - DIGIT_W - 8.0, y0 + 4.0, DIGIT_W - 2.0, BAR_H - 8.0), Color(0, 0, 0, 0.28))
	draw_rect(Rect2(cx + 10.0, y0 + 4.0, DIGIT_W - 2.0, BAR_H - 8.0), Color(0, 0, 0, 0.28))
	_text(_font_bold, str(home_goals), Vector2(home_dig_cx, y0 + BAR_H * 0.5), 26, Color.WHITE)
	_text(_font_bold, str(away_goals), Vector2(away_dig_cx, y0 + BAR_H * 0.5), 26, Color.WHITE)

	# Red card indicator pips along top border.
	for r in mini(home_reds, 3):
		draw_rect(Rect2(x + STRIPE_W + 6.0 + float(r) * 10.0, y0 - 4.0, 7.0, 5.0), Color("e52424"))
	for r in mini(away_reds, 3):
		draw_rect(Rect2(x + score_w - STRIPE_W - 13.0 - float(r) * 10.0, y0 - 4.0, 7.0, 5.0), Color("e52424"))

	# Center league emblem disc.
	_draw_crest(Vector2(cx, y0 + BAR_H * 0.5))

	# Stoppage time pill (+1, +3...) attached cleanly to the right edge when active.
	if added_minutes > 0:
		var ax := x + score_w + 3.0
		_panel(Rect2(ax, y0, ADDED_W, BAR_H), Color("b81d65"), Vector4(4, 5, 5, 4))
		_text(_font_bold, "+%d" % added_minutes, Vector2(ax + ADDED_W * 0.5, y0 + BAR_H * 0.5), 18, Color.WHITE)

func _draw_crest(at: Vector2) -> void:
	draw_circle(at + Vector2(0, 1.5), CREST_R + 1.5, Color(0, 0, 0, 0.35))
	draw_circle(at, CREST_R, Color("f6f4f9"))
	draw_circle(at, CREST_R - 2.5, Color("290a45"))
	draw_circle(at, CREST_R - 5.5, Color("5c1c94"))
	var points := PackedVector2Array()
	for i in 10:
		var radius := 8.0 if i % 2 == 0 else 3.4
		var angle := -PI * 0.5 + float(i) * PI / 5.0
		points.append(at + Vector2(cos(angle), sin(angle)) * radius)
	draw_colored_polygon(points, accent_gold)

func _draw_channel() -> void:
	if _logo != null:
		draw_texture_rect(_logo, Rect2(Vector2.ZERO, size), false, Color(1, 1, 1, 0.9))
		return
	var h := size.y
	var brand_w := 68.0
	var tag_w := 98.0
	var live_x := brand_w + tag_w + 4.0
	var live_w := size.x - live_x
	# Translucent network watermark (DOG).
	_panel(Rect2(0, 0, brand_w, h), Color(0.96, 0.95, 0.98, 0.88), Vector4(6, 0, 0, 6), false)
	_panel(Rect2(brand_w, 0, tag_w, h), Color(0.32, 0.10, 0.52, 0.86), Vector4(0, 6, 6, 0), false)
	_text(_font_bold, channel_name, Vector2(brand_w * 0.5, h * 0.5), 22, Color("2a0845"))
	_text(_font_bold, channel_tag, Vector2(brand_w + tag_w * 0.5, h * 0.5), 16, Color.WHITE)
	# Compact LIVE indicator pill.
	_panel(Rect2(live_x, 4.0, live_w, h - 8.0), Color(0.08, 0.04, 0.14, 0.78), Vector4(4, 4, 4, 4), false)
	draw_circle(Vector2(live_x + 11.0, h * 0.5), 3.5, Color("ef233c"))
	_text(_font_bold, "LIVE", Vector2(live_x + live_w * 0.62, h * 0.5), 13, Color(1, 1, 1, 0.92))

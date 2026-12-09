extends Control
## Quick Match picker backed by the shared offline football catalogue.
## Catalogue data is local; flags and crests load over HTTPS and are cached on-device.

signal teams_selected(home_team: Dictionary, away_team: Dictionary)

const ThemeScript = preload("res://core/theme.gd")
const GOLD := Color("#E2B84B")
const GOLD_LIGHT := Color("#F5D678")
const TEXT := Color("#F4F6F7")
const MUTED := Color("#AAB4BC")
const PANEL := Color("#101920")
const BORDER := Color("#2C3944")

const STEPS := ["REGION", "COUNTRY", "LEAGUE", "TEAM"]
const STEP_KEYS := ["region", "country", "league", "team"]

var locale := "en"
var catalogue: Dictionary = {}
var active_side := "home"
var active_step := 0
var picks := {
		"home": {"region": {}, "country": {}, "league": {}, "team": {}},
		"away": {"region": {}, "country": {}, "league": {}, "team": {}}
}

var _content: VBoxContainer
var _step_row: HBoxContainer
var _items_grid: GridContainer
var _home_button: Button
var _away_button: Button
var _home_summary: Label
var _home_country: Label
var _away_country: Label
var _home_league: Label
var _away_league: Label
var _home_crest: TextureRect
var _away_crest: TextureRect
var _home_crest_fallback: Label
var _away_crest_fallback: Label
var _away_summary: Label
var _status_label: Label
var _start_button: Button
var _image_nodes: Dictionary = {}


func _ready() -> void:
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_LANDSCAPE)
	theme = ThemeScript.build()
		locale = str(get_tree().get_meta("p90_locale", "ar" if TranslationServer.get_locale().begins_with("ar") else "en"))
		layout_direction = Control.LAYOUT_DIRECTION_RTL if locale == "ar" else Control.LAYOUT_DIRECTION_LTR
		ImageCache.texture_ready.connect(_on_image_texture_ready)
		_load_catalogue()
		_build_ui()
		_refresh()


func _load_catalogue() -> void:
	catalogue = DataManager.get_quick_match_catalogue()


func _build_ui() -> void:
	Plus90StadiumBg.mount(self, 0.82, 0.42, 0.78, 0.36)
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 8)
	add_child(root)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	var header_margin := MarginContainer.new()
	header_margin.add_theme_constant_override("margin_left", 24)
	header_margin.add_theme_constant_override("margin_right", 24)
	header_margin.add_theme_constant_override("margin_top", 8 + _safe_top())
	header_margin.add_theme_constant_override("margin_bottom", 2)
	header_margin.add_child(header)
	root.add_child(header_margin)
	var back := Button.new()
	back.text = "›" if locale == "ar" else "‹"
	back.custom_minimum_size = Vector2(42, 38)
	back.pressed.connect(_go_home)
	header.add_child(back)
	var heading := _label("اختيار المواجهة" if locale == "ar" else "QUICK MATCH", 20, TEXT)
	heading.add_theme_font_override("font", ThemeScript.font_display())
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(heading)
	header.add_child(_label("P90  /  MATCH CENTER", 10, GOLD))

	# The matchup is the hero: two club panels with a narrow VS/settings spine.
	var stage_margin := MarginContainer.new()
	stage_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage_margin.add_theme_constant_override("margin_left", 22)
	stage_margin.add_theme_constant_override("margin_right", 22)
	stage_margin.add_theme_constant_override("margin_top", 2)
	stage_margin.add_theme_constant_override("margin_bottom", 2)
	root.add_child(stage_margin)
	var stage := HBoxContainer.new()
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.add_theme_constant_override("separation", 10)
	stage_margin.add_child(stage)
	_build_team_face(stage, "home")
	var center := PanelContainer.new()
	center.custom_minimum_size.x = 126
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.82, 14, 12))
	stage.add_child(center)
	var center_box := VBoxContainer.new()
	center_box.alignment = BoxContainer.ALIGNMENT_CENTER
	center_box.add_theme_constant_override("separation", 14)
	center.add_child(center_box)
	var settings := _label("ADVANTAGE\nSETTINGS", 11, MUTED)
	settings.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	center_box.add_child(settings)
	var versus := _label("VS", 38, TEXT)
	versus.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	versus.add_theme_font_override("font", ThemeScript.font_display())
	center_box.add_child(versus)
	var live := _label("P90\nEXHIBITION", 10, GOLD)
	live.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	center_box.add_child(live)
	_build_team_face(stage, "away")

	# Compact catalogue dock keeps the existing Region → Country → League → Team flow.
	var dock := PanelContainer.new()
	dock.custom_minimum_size.y = 176
	dock.size_flags_vertical = Control.SIZE_SHRINK_END
	dock.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.95, 14, 12))
	var dock_margin := MarginContainer.new()
	dock_margin.add_theme_constant_override("margin_left", 12)
	dock_margin.add_theme_constant_override("margin_right", 12)
	dock_margin.add_theme_constant_override("margin_top", 8)
	dock_margin.add_theme_constant_override("margin_bottom", 8)
	dock.add_child(dock_margin)
	root.add_child(dock)
	var dock_box := VBoxContainer.new()
	dock_box.add_theme_constant_override("separation", 6)
	dock_margin.add_child(dock_box)
	var dock_top := HBoxContainer.new()
	dock_top.add_theme_constant_override("separation", 8)
	dock_box.add_child(dock_top)
	_home_button = _side_button("YOUR TEAM", true)
	_home_button.custom_minimum_size = Vector2(112, 34)
	_home_button.pressed.connect(func(): _switch_side("home"))
	dock_top.add_child(_home_button)
	_away_button = _side_button("OPPONENT", false)
	_away_button.custom_minimum_size = Vector2(112, 34)
	_away_button.pressed.connect(func(): _switch_side("away"))
	dock_top.add_child(_away_button)
	var section_title := _label("CHOOSE CLUB  /  REGION → COUNTRY → LEAGUE → TEAM" if locale == "en" else "اختار النادي  /  المنطقة ← الدولة ← الدوري ← الفريق", 10, GOLD_LIGHT)
	section_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock_top.add_child(section_title)
	_status_label = _label("", 10, MUTED)
	dock_top.add_child(_status_label)
	_step_row = HBoxContainer.new()
	_step_row.add_theme_constant_override("separation", 5)
	dock_box.add_child(_step_row)
	var browse_scroll := ScrollContainer.new()
	browse_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	browse_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	browse_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	dock_box.add_child(browse_scroll)
	_items_grid = GridContainer.new()
	_items_grid.columns = 6
	_items_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_items_grid.add_theme_constant_override("h_separation", 7)
	_items_grid.add_theme_constant_override("v_separation", 4)
	browse_scroll.add_child(_items_grid)

	_start_button = Button.new()
	_start_button.text = "ابدأ المباراة  →" if locale == "ar" else "KICK OFF  →"
	_start_button.custom_minimum_size = Vector2(160, 40)
	_start_button.add_theme_font_size_override("font_size", 15)
	_start_button.add_theme_color_override("font_color", Color("#17140D"))
	var start_style := StyleBoxFlat.new()
	start_style.bg_color = GOLD
	start_style.set_corner_radius_all(8)
	_start_button.add_theme_stylebox_override("normal", start_style)
	_start_button.add_theme_stylebox_override("hover", start_style)
	_start_button.pressed.connect(_start_match)
	header.add_child(_start_button)


func _refresh() -> void:
	_home_button.text = ("✓  " if not picks.home.team.is_empty() else "") + ("فريقك" if locale == "ar" else "HOME")
	_away_button.text = ("✓  " if not picks.away.team.is_empty() else "") + ("الخصم" if locale == "ar" else "AWAY")
	_style_side_button(_home_button, active_side == "home")
	_style_side_button(_away_button, active_side == "away")
	_update_team_face("home")
	_update_team_face("away")
	var both_ready: bool = not picks.home.team.is_empty() and not picks.away.team.is_empty()
	_start_button.disabled = not both_ready
	_start_button.modulate = Color.WHITE if both_ready else Color(1, 1, 1, 0.45)
	_status_label.text = ("المواجهة جاهزة" if locale == "ar" else "READY") if both_ready else ("اختيار " if locale == "ar" else "STEP ") + str(active_step + 1) + ("/4")

	for child in _step_row.get_children():
		child.queue_free()
	for i in range(STEPS.size()):
		var step_button := Button.new()
		step_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		step_button.custom_minimum_size.y = 28
		step_button.add_theme_font_size_override("font_size", 9)
		var chosen: bool = not picks[active_side][STEP_KEYS[i]].is_empty()
		step_button.text = ("✓ " if chosen else "") + (["المنطقة", "الدولة", "الدوري", "الفريق"][i] if locale == "ar" else STEPS[i])
		step_button.disabled = i > _furthest_step()
		step_button.pressed.connect(_set_step.bind(i))
		_style_step_button(step_button, i == active_step)
		_step_row.add_child(step_button)

	for child in _items_grid.get_children():
		child.queue_free()
	var items := _current_items()
	if items.is_empty():
		_items_grid.columns = 1
		_show_empty_state()
		return
	_items_grid.columns = 6 if active_step != 3 else 5
	for item in items:
		if item is Dictionary:
			_items_grid.add_child(_item_button(item))


func _build_team_face(parent: HBoxContainer, side: String) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.94, 12, 12))
	parent.add_child(panel)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 5)
	panel.add_child(column)
	var country := _label("COUNTRY", 11, MUTED)
	country.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if side == "home":
		_home_country = country
	else:
		_away_country = country
	column.add_child(country)
	var club := _label("SELECT YOUR TEAM" if side == "home" else "SELECT OPPONENT", 22, TEXT)
	club.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	club.add_theme_font_override("font", ThemeScript.font_display())
	club.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if side == "home":
		_home_summary = club
	else:
		_away_summary = club
	column.add_child(club)
	var crest := TextureRect.new()
	crest.custom_minimum_size = Vector2(150, 142)
	crest.size_flags_vertical = Control.SIZE_EXPAND_FILL
	crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	crest.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	column.add_child(crest)
	var fallback := _label("⚽", 74, GOLD_LIGHT)
	fallback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fallback.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	crest.add_child(fallback)
	if side == "home":
		_home_crest = crest
		_home_crest_fallback = fallback
	else:
		_away_crest = crest
		_away_crest_fallback = fallback
	var arrows := HBoxContainer.new()
	arrows.alignment = BoxContainer.ALIGNMENT_CENTER
	arrows.add_theme_constant_override("separation", 26)
	column.add_child(arrows)
	var previous := Button.new()
	previous.text = "◀"
	previous.custom_minimum_size = Vector2(42, 34)
	previous.pressed.connect(_cycle_team.bind(side, -1))
	arrows.add_child(previous)
	var next := Button.new()
	next.text = "▶"
	next.custom_minimum_size = Vector2(42, 34)
	next.pressed.connect(_cycle_team.bind(side, 1))
	arrows.add_child(next)
	var league := _label("LEAGUE", 12, GOLD_LIGHT)
	league.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if side == "home":
		_home_league = league
	else:
		_away_league = league
	column.add_child(league)


func _update_team_face(side: String) -> void:
	var selected: Dictionary = picks[side]
	var team: Dictionary = selected.team
	var country_name := _localized(selected.country.get("name", {})) if not selected.country.is_empty() else ("ENGLAND" if locale == "en" else "الدولة")
	var league_name := _localized(selected.league.get("name", {})) if not selected.league.is_empty() else ("SELECT A LEAGUE" if locale == "en" else "اختار الدوري")
	var team_name := _localized(team.get("name", {})) if not team.is_empty() else ("SELECT HOME TEAM" if side == "home" else "SELECT AWAY TEAM")
	var url := str(team.get("logo", "")) if not team.is_empty() else ""
	var crest: TextureRect = _home_crest if side == "home" else _away_crest
	var fallback: Label = _home_crest_fallback if side == "home" else _away_crest_fallback
	var country_label: Label = _home_country if side == "home" else _away_country
	var team_label: Label = _home_summary if side == "home" else _away_summary
	var league_label: Label = _home_league if side == "home" else _away_league
	country_label.text = country_name.to_upper()
	team_label.text = team_name.to_upper()
	league_label.text = league_name.to_upper()
	crest.texture = null
	fallback.visible = true
	if not url.is_empty():
		var cached: Texture2D = ImageCache.get_texture(url)
		if cached != null:
			crest.texture = cached
			fallback.visible = false
		else:
			if not _image_nodes.has(url):
				_image_nodes[url] = []
			_image_nodes[url].append({"image": crest, "fallback": fallback})


func _cycle_team(side: String, direction: int) -> void:
	if active_side != side:
		active_side = side
		active_step = 3
	var selected: Dictionary = picks[side]
	if selected.league.is_empty():
		return
	var teams := DataManager.get_teams_for_competition(str(selected.league.get("id", "")))
	if teams.is_empty():
		return
	var current_id := str(selected.team.get("id", ""))
	var current_index := -1
	for i in range(teams.size()):
		if str(teams[i].get("id", "")) == current_id:
			current_index = i
			break
	var next_index := posmod(current_index + direction, teams.size())
	selected.team = teams[next_index]
	_refresh()




func _current_items() -> Array:
		var selected: Dictionary = picks[active_side]
		match active_step:
				0:
						return _as_array(catalogue.get("regions", []))
				1:
						return _as_array(selected.region.get("countries", []))
				2:
						return _as_array(selected.country.get("leagues", []))
				3:
						return DataManager.get_teams_for_competition(str(selected.league.get("id", "")))
		return []


func _item_button(item: Dictionary) -> Button:
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, 88)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 13)
		var normal := ThemeScript.glass_style(0.91, 12, 10)
		var hover := ThemeScript.glass_style(0.98, 12, 10)
		hover.border_color = GOLD
		button.add_theme_stylebox_override("normal", normal)
		button.add_theme_stylebox_override("hover", hover)
		button.add_theme_stylebox_override("pressed", hover)
		button.add_theme_stylebox_override("focus", hover)

		var row := HBoxContainer.new()
		row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		row.offset_left = 10
		row.offset_right = -10
		row.offset_top = 4
		row.offset_bottom = -4
		row.add_theme_constant_override("separation", 9)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(row)

		if active_step == 1:
				_add_remote_image(row, str(item.get("flag", "")), Vector2(38, 26), "🏳️")
		elif active_step == 3:
				var local_crest := str(item.get("crest", ""))
				if not local_crest.is_empty() and ResourceLoader.exists(local_crest):
						var crest := TextureRect.new()
						crest.texture = load(local_crest)
						crest.custom_minimum_size = Vector2(38, 38)
						crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
						crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
						crest.mouse_filter = Control.MOUSE_FILTER_IGNORE
						row.add_child(crest)
				else:
						_add_remote_image(row, str(item.get("logo", "")), Vector2(38, 38), "⚽")
		else:
				var marker := _label("◆", 20, GOLD_LIGHT)
				marker.custom_minimum_size.x = 30
				marker.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				marker.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				row.add_child(marker)

		var name_label := _label(_localized(item.get("name", item.get("title", {}))), 12, TEXT)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(name_label)
		button.pressed.connect(_select_item.bind(item))
		return button

func _add_remote_image(row: HBoxContainer, url: String, image_size: Vector2, fallback_text: String) -> void:
	var frame := Control.new()
	frame.custom_minimum_size = image_size
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(frame)

	var fallback := _label(fallback_text, 20, GOLD_LIGHT)
	fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	fallback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fallback.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	frame.add_child(fallback)

	var image := TextureRect.new()
	image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	image.visible = false
	frame.add_child(image)

	if url.is_empty():
		return
	var cached: Texture2D = ImageCache.get_texture(url)
	if cached != null:
		image.texture = cached
		image.visible = true
		fallback.visible = false
		return
	if not _image_nodes.has(url):
		_image_nodes[url] = []
	_image_nodes[url].append({"image": image, "fallback": fallback})


func _on_image_texture_ready(url: String, texture: Texture2D) -> void:
	if texture == null or not _image_nodes.has(url):
		return
	for entry in _image_nodes[url]:
		var image: TextureRect = entry.get("image")
		var fallback: Label = entry.get("fallback")
		if is_instance_valid(image) and is_instance_valid(fallback):
			image.texture = texture
			image.visible = true
			fallback.visible = false
	_image_nodes.erase(url)


func _select_item(item: Dictionary) -> void:
		var key: String = STEP_KEYS[active_step]
		var selected: Dictionary = picks[active_side]
		selected[key] = item
		for i in range(active_step + 1, STEP_KEYS.size()):
				selected[STEP_KEYS[i]] = {}
		if active_step < 3:
				active_step += 1
		elif active_side == "home":
				active_side = "away"
				active_step = 0
		_refresh()


func _switch_side(side: String) -> void:
		active_side = side
		active_step = _furthest_step()
		_refresh()


func _set_step(index: int) -> void:
		if index <= _furthest_step():
				active_step = index
				_refresh()


func _furthest_step() -> int:
		var selected: Dictionary = picks[active_side]
		for i in range(STEP_KEYS.size()):
				if selected[STEP_KEYS[i]].is_empty():
						return i
		return 3


func _show_empty_state() -> void:
		var panel := PanelContainer.new()
		panel.custom_minimum_size.y = 214
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.92, 16, 18))
		_items_grid.add_child(panel)
		var box := VBoxContainer.new()
		box.alignment = BoxContainer.ALIGNMENT_CENTER
		box.add_theme_constant_override("separation", 9)
		panel.add_child(box)
		var ball := _label("⚽", 34, GOLD_LIGHT)
		ball.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(ball)
		var empty_title := "مفيش أندية للدوري ده" if locale == "ar" else "NO CLUBS IN THIS LEAGUE"
		var empty_note := "ملقيناش أندية مرتبطة بالدوري المختار في قاعدة البيانات." if locale == "ar" else "No clubs are linked to this league in the current dataset."
		if active_step == 2:
			empty_title = "مفيش دوريات متاحة" if locale == "ar" else "NO LEAGUES AVAILABLE"
			empty_note = "الدولة دي مفيهاش مسابقات مصنفة كدوري في قاعدة البيانات." if locale == "ar" else "This country has no competitions classified as leagues in the dataset."
		var title := _label(empty_title, 15, TEXT)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.add_theme_font_override("font", ThemeScript.font_display())
		box.add_child(title)
		var note := _label(empty_note, 11, MUTED)
		note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(note)


func _team_path(side: String) -> String:
		var selected: Dictionary = picks[side]
		if selected.team.is_empty():
				return "لم يتم الاختيار" if locale == "ar" else "Not selected"
		return _localized(selected.team.get("name", {}))


func _localized(value: Variant) -> String:
		if value is Dictionary:
				return str(value.get(locale, value.get("en", value.get("ar", ""))))
		return str(value)


func _as_array(value: Variant) -> Array:
		return value if value is Array else []


func _side_button(caption: String, active: bool) -> Button:
		var button := Button.new()
		button.text = caption
		button.custom_minimum_size.y = 42
		button.add_theme_font_size_override("font_size", 11)
		_style_side_button(button, active)
		return button


func _style_side_button(button: Button, active: bool) -> void:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("#352B18") if active else Color("#101920")
		style.border_color = GOLD if active else BORDER
		style.set_border_width_all(1)
		style.set_corner_radius_all(10)
		style.content_margin_left = 8
		style.content_margin_right = 8
		button.add_theme_stylebox_override("normal", style)
		button.add_theme_stylebox_override("hover", style)
		button.add_theme_stylebox_override("pressed", style)


func _style_step_button(button: Button, active: bool) -> void:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("#3A2F19") if active else Color("#111A20")
		style.border_color = GOLD if active else BORDER
		style.set_border_width_all(1)
		style.set_corner_radius_all(8)
		button.add_theme_stylebox_override("normal", style)
		button.add_theme_stylebox_override("hover", style)
		button.add_theme_stylebox_override("pressed", style)
		button.add_theme_stylebox_override("disabled", style)


func _label(value: String, size: int, color: Color) -> Label:
		var label := Label.new()
		label.text = value
		label.add_theme_font_size_override("font_size", size)
		label.add_theme_color_override("font_color", color)
		# Picker labels are single-line by default. Long explanatory copy opts
		# into wrapping explicitly so short names never collapse vertically.
		label.autowrap_mode = TextServer.AUTOWRAP_OFF
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		return label


func _go_home() -> void:
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_PORTRAIT)
	get_tree().change_scene_to_file("res://scenes/home_screen.tscn")


func _exit_tree() -> void:
	# Any route out of Quick Match returns the device to the game's portrait flow.
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_PORTRAIT)


func _safe_top() -> float:
		var win := get_window()
		if win == null or win.content_scale_factor <= 0.0:
				return 0.0
		return float(maxi(0, DisplayServer.get_display_safe_area().position.y)) / win.content_scale_factor


func _safe_bottom() -> float:
		var win := get_window()
		if win == null or win.content_scale_factor <= 0.0:
				return 0.0
		var win_h := DisplayServer.window_get_size().y
		var bottom_px := win_h - DisplayServer.get_display_safe_area().end.y
		return float(maxi(0, bottom_px)) / win.content_scale_factor


func _start_match() -> void:
	if picks.home.team.is_empty() or picks.away.team.is_empty():
		return
	teams_selected.emit(picks.home.team, picks.away.team)

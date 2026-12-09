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
var _away_summary: Label
var _status_label: Label
var _start_button: Button
var _image_nodes: Dictionary = {}


func _ready() -> void:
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
		Plus90StadiumBg.mount(self, 0.70, 0.42, 0.68, 0.30)
		var root := VBoxContainer.new()
		root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		root.add_theme_constant_override("separation", 0)
		add_child(root)

		var header_margin := MarginContainer.new()
		header_margin.add_theme_constant_override("margin_left", 16)
		header_margin.add_theme_constant_override("margin_right", 16)
		header_margin.add_theme_constant_override("margin_top", 12 + _safe_top())
		header_margin.add_theme_constant_override("margin_bottom", 12)
		root.add_child(header_margin)

		var header := HBoxContainer.new()
		header.add_theme_constant_override("separation", 10)
		header_margin.add_child(header)
		var back := Button.new()
		back.text = "›" if locale == "ar" else "‹"
		back.custom_minimum_size = Vector2(44, 42)
		back.add_theme_font_size_override("font_size", 25)
		back.pressed.connect(_go_home)
		header.add_child(back)

		var heading := VBoxContainer.new()
		heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		heading.add_theme_constant_override("separation", 0)
		header.add_child(heading)
		var eyebrow := _label("P90  /  QUICK MATCH", 10, GOLD)
		heading.add_child(eyebrow)
		var title := _label("اختيار الفرق" if locale == "ar" else "CHOOSE YOUR TEAMS", 19, TEXT)
		title.add_theme_font_override("font", ThemeScript.font_display())
		heading.add_child(title)

		var scroll := ScrollContainer.new()
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		root.add_child(scroll)

		var margin := MarginContainer.new()
		margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		margin.add_theme_constant_override("margin_left", 16)
		margin.add_theme_constant_override("margin_right", 16)
		margin.add_theme_constant_override("margin_bottom", 18 + _safe_bottom())
		scroll.add_child(margin)

		_start_button = Button.new()
		_start_button.text = "ابدأ المباراة" if locale == "ar" else "START MATCH"
		_start_button.custom_minimum_size = Vector2(0, 54)
		_start_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_start_button.add_theme_font_size_override("font_size", 16)
		_start_button.add_theme_color_override("font_color", Color("#17140D"))
		_start_button.add_theme_color_override("font_hover_color", Color("#17140D"))
		var start_style := StyleBoxFlat.new()
		start_style.bg_color = GOLD
		start_style.set_corner_radius_all(12)
		start_style.content_margin_top = 12
		start_style.content_margin_bottom = 12
		var start_hover := start_style.duplicate()
		start_hover.bg_color = GOLD_LIGHT
		_start_button.add_theme_stylebox_override("normal", start_style)
		_start_button.add_theme_stylebox_override("hover", start_hover)
		_start_button.add_theme_stylebox_override("pressed", start_style)
		_start_button.visible = false
		_start_button.pressed.connect(_start_match)
		var footer := MarginContainer.new()
		footer.add_theme_constant_override("margin_left", 16)
		footer.add_theme_constant_override("margin_right", 16)
		footer.add_theme_constant_override("margin_top", 8)
		footer.add_theme_constant_override("margin_bottom", 12 + _safe_bottom())
		root.add_child(footer)
		footer.add_child(_start_button)

		_content = VBoxContainer.new()
		_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_content.add_theme_constant_override("separation", 12)
		margin.add_child(_content)

		var sides := HBoxContainer.new()
		sides.add_theme_constant_override("separation", 8)
		_content.add_child(sides)
		_home_button = _side_button("YOUR TEAM", true)
		_home_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_home_button.pressed.connect(func(): _switch_side("home"))
		sides.add_child(_home_button)
		_away_button = _side_button("OPPONENT", false)
		_away_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_away_button.pressed.connect(func(): _switch_side("away"))
		sides.add_child(_away_button)

		var matchup_panel := PanelContainer.new()
		matchup_panel.custom_minimum_size.y = 104
		matchup_panel.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.94, 16, 14))
		_content.add_child(matchup_panel)
		var matchup := HBoxContainer.new()
		matchup.alignment = BoxContainer.ALIGNMENT_CENTER
		matchup.add_theme_constant_override("separation", 8)
		matchup_panel.add_child(matchup)
		var home_box := VBoxContainer.new()
		home_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		home_box.alignment = BoxContainer.ALIGNMENT_CENTER
		matchup.add_child(home_box)
		_home_summary = _label("", 13, TEXT)
		_home_summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_home_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		home_box.add_child(_home_summary)
		var versus := _label("VS", 18, GOLD_LIGHT)
		versus.add_theme_font_override("font", ThemeScript.font_display())
		matchup.add_child(versus)
		var away_box := VBoxContainer.new()
		away_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		away_box.alignment = BoxContainer.ALIGNMENT_CENTER
		matchup.add_child(away_box)
		_away_summary = _label("", 13, MUTED)
		_away_summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_away_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		away_box.add_child(_away_summary)

		var section := HBoxContainer.new()
		_content.add_child(section)
		var section_title := _label("SELECT BY" if locale == "en" else "اختار حسب", 10, GOLD)
		section_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		section.add_child(section_title)
		_status_label = _label("", 10, MUTED)
		section.add_child(_status_label)

		_step_row = HBoxContainer.new()
		_step_row.add_theme_constant_override("separation", 5)
		_content.add_child(_step_row)

		_items_grid = GridContainer.new()
		_items_grid.columns = 2
		_items_grid.add_theme_constant_override("h_separation", 8)
		_items_grid.add_theme_constant_override("v_separation", 8)
		_items_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_content.add_child(_items_grid)


func _refresh() -> void:
		_home_button.text = ("✓  " if not picks.home.team.is_empty() else "") + ("فريقك" if locale == "ar" else "YOUR TEAM")
		_away_button.text = ("✓  " if not picks.away.team.is_empty() else "") + ("الخصم" if locale == "ar" else "OPPONENT")
		_style_side_button(_home_button, active_side == "home")
		_style_side_button(_away_button, active_side == "away")
		_home_summary.text = _team_path("home")
		_away_summary.text = _team_path("away")
		var both_ready: bool = not picks.home.team.is_empty() and not picks.away.team.is_empty()
		_start_button.visible = both_ready
		_status_label.text = ("المواجهة جاهزة" if locale == "ar" else "MATCHUP READY") if both_ready else (("اختيار " if locale == "ar" else "STEP ") + str(active_step + 1) + (" من 4" if locale == "ar" else " / 4"))

		for child in _step_row.get_children():
				child.queue_free()
		for i in range(STEPS.size()):
				var step_button := Button.new()
				step_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				step_button.custom_minimum_size.y = 38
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
		_items_grid.columns = 2
		for item in items:
				if item is Dictionary:
						_items_grid.add_child(_item_button(item))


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
		button.custom_minimum_size = Vector2(0, 76)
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
		get_tree().change_scene_to_file("res://scenes/home_screen.tscn")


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

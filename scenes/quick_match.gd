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
var _home_choices: VBoxContainer
var _away_choices: VBoxContainer
var _home_button: Button
var _away_button: Button
var _home_summary: Label
var _home_crest: TextureRect
var _away_crest: TextureRect
var _home_crest_fallback: Label
var _away_crest_fallback: Label
var _away_summary: Label
var _status_label: Label
var _start_button: Button
var _heading_to_match := false
var _image_nodes: Dictionary = {}
var _selectors := {"home": {}, "away": {}}   # side -> "region" / "country" / "league" -> value Label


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
        _set_initial_matchup()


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

        # Two independent vertical club lists: one for Home and one for Away.
        var dock := PanelContainer.new()
        dock.custom_minimum_size.y = 166
        dock.size_flags_vertical = Control.SIZE_SHRINK_END
        dock.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.95, 14, 12))
        var dock_margin := MarginContainer.new()
        dock_margin.add_theme_constant_override("margin_left", 10)
        dock_margin.add_theme_constant_override("margin_right", 10)
        dock_margin.add_theme_constant_override("margin_top", 7)
        dock_margin.add_theme_constant_override("margin_bottom", 7)
        dock.add_child(dock_margin)
        root.add_child(dock)
        var columns := HBoxContainer.new()
        columns.add_theme_constant_override("separation", 12)
        dock_margin.add_child(columns)
        _home_choices = _build_choice_column(columns, "HOME TEAM" if locale == "en" else "فريقك")
        _away_choices = _build_choice_column(columns, "AWAY TEAM" if locale == "en" else "الخصم")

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
        _update_team_face("home")
        _update_team_face("away")
        _populate_team_choices("home")
        _populate_team_choices("away")
        var both_ready: bool = not picks.home.team.is_empty() and not picks.away.team.is_empty()
        _start_button.disabled = not both_ready
        _start_button.modulate = Color.WHITE if both_ready else Color(1, 1, 1, 0.45)


func _set_initial_matchup() -> void:
        var regions: Array = _as_array(catalogue.get("regions", []))
        for region_value in regions:
                if not region_value is Dictionary:
                        continue
                var region: Dictionary = region_value
                for country_value in _as_array(region.get("countries", [])):
                        if not country_value is Dictionary:
                                continue
                        var country: Dictionary = country_value
                        for league_value in _as_array(country.get("leagues", [])):
                                if not league_value is Dictionary:
                                        continue
                                var league: Dictionary = league_value
                                var teams := DataManager.get_teams_for_competition(str(league.get("id", "")))
                                if teams.is_empty():
                                        continue
                                for side in ["home", "away"]:
                                        picks[side].region = region.duplicate(true)
                                        picks[side].country = country.duplicate(true)
                                        picks[side].league = league.duplicate(true)
                                picks.home.team = teams[0].duplicate(true)
                                picks.away.team = teams[1].duplicate(true) if teams.size() > 1 else teams[0].duplicate(true)
                                return


func _build_choice_column(parent: HBoxContainer, heading_text: String) -> VBoxContainer:
        var column := VBoxContainer.new()
        column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        column.add_theme_constant_override("separation", 4)
        parent.add_child(column)
        var heading := _label(heading_text, 10, GOLD_LIGHT)
        heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        column.add_child(heading)
        var scroll := ScrollContainer.new()
        scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
        scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
        scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
        column.add_child(scroll)
        var list := VBoxContainer.new()
        list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        list.add_theme_constant_override("separation", 3)
        scroll.add_child(list)
        return list


func _populate_team_choices(side: String) -> void:
        var list: VBoxContainer = _home_choices if side == "home" else _away_choices
        if list == null:
                return
        for child in list.get_children():
                child.queue_free()
        var selected: Dictionary = picks[side]
        if selected.league.is_empty():
                return
        var teams := DataManager.get_teams_for_competition(str(selected.league.get("id", "")))
        for team_value in teams:
                if not team_value is Dictionary:
                        continue
                var team: Dictionary = team_value
                var chosen := str(selected.team.get("id", "")) == str(team.get("id", ""))
                var option := Button.new()
                option.custom_minimum_size.y = 30
                option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
                option.alignment = HORIZONTAL_ALIGNMENT_LEFT
                option.text = ("✓  " if chosen else "     ") + _localized(team.get("name", {}))
                option.add_theme_font_size_override("font_size", 11)
                var style := StyleBoxFlat.new()
                style.bg_color = Color("#3A301B") if chosen else Color("#101920")
                style.border_color = GOLD if chosen else BORDER
                style.set_border_width_all(1 if chosen else 0)
                style.set_corner_radius_all(6)
                option.add_theme_stylebox_override("normal", style)
                option.add_theme_stylebox_override("hover", style)
                option.add_theme_stylebox_override("pressed", style)
                option.pressed.connect(_choose_club.bind(side, team))
                list.add_child(option)


func _choose_club(side: String, team: Dictionary) -> void:
        picks[side].team = team.duplicate(true)
        _refresh()



func _build_team_face(parent: HBoxContainer, side: String) -> void:
        var panel := PanelContainer.new()
        panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
        panel.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.94, 12, 12))
        parent.add_child(panel)
        var column := VBoxContainer.new()
        column.alignment = BoxContainer.ALIGNMENT_CENTER
        column.add_theme_constant_override("separation", 4)
        panel.add_child(column)
        # Region, country and league each get their own arrows, so any club in the
        # catalogue is reachable from this panel without leaving the screen.
        _build_selector(column, side, "region", "المنطقة" if locale == "ar" else "REGION")
        _build_selector(column, side, "country", "الدولة" if locale == "ar" else "COUNTRY")
        _build_selector(column, side, "league", "الدوري" if locale == "ar" else "LEAGUE")
        var club := _label("SELECT YOUR TEAM" if side == "home" else "SELECT OPPONENT", 22, TEXT)
        club.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        club.add_theme_font_override("font", ThemeScript.font_display())
        club.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        if side == "home":
                _home_summary = club
        else:
                _away_summary = club
        var crest := TextureRect.new()
        crest.custom_minimum_size = Vector2(150, 104)
        crest.size_flags_vertical = Control.SIZE_EXPAND_FILL
        crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        crest.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
        column.add_child(crest)
        var fallback := _label("⚽", 64, GOLD_LIGHT)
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
        # Team row: the club name sits between its own arrows, like the rows above.
        var team_row := HBoxContainer.new()
        team_row.add_theme_constant_override("separation", 6)
        column.add_child(team_row)
        var previous := _arrow_button(-1)
        previous.pressed.connect(_cycle_team.bind(side, -1))
        team_row.add_child(previous)
        club.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        team_row.add_child(club)
        var next := _arrow_button(1)
        next.pressed.connect(_cycle_team.bind(side, 1))
        team_row.add_child(next)


# One "◀  CAPTION / value  ▶" row.
func _build_selector(column: VBoxContainer, side: String, key: String, caption: String) -> void:
        var row := HBoxContainer.new()
        row.add_theme_constant_override("separation", 6)
        column.add_child(row)
        var previous := _arrow_button(-1)
        previous.pressed.connect(_cycle_level.bind(side, key, -1))
        row.add_child(previous)
        var text_box := VBoxContainer.new()
        text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        text_box.alignment = BoxContainer.ALIGNMENT_CENTER
        text_box.add_theme_constant_override("separation", 0)
        row.add_child(text_box)
        var caption_label := _label(caption, 9, MUTED)
        caption_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        text_box.add_child(caption_label)
        var value := _label("—", 13, GOLD_LIGHT if key == "league" else TEXT)
        value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        text_box.add_child(value)
        _selectors[side][key] = value
        var next := _arrow_button(1)
        next.pressed.connect(_cycle_level.bind(side, key, 1))
        row.add_child(next)


# Arrows point outwards on both edges; Arabic (RTL) mirrors the row, so swap the glyphs.
func _arrow_button(direction: int) -> Button:
        var button := Button.new()
        var points_left := direction < 0
        if locale == "ar":
                points_left = not points_left
        button.text = "◀" if points_left else "▶"
        button.custom_minimum_size = Vector2(40, 34)
        button.focus_mode = Control.FOCUS_NONE
        button.add_theme_font_size_override("font_size", 14)
        return button


func _update_team_face(side: String) -> void:
        var selected: Dictionary = picks[side]
        var team: Dictionary = selected.team
        var country_name := _localized(selected.country.get("name", {})) if not selected.country.is_empty() else ("ENGLAND" if locale == "en" else "الدولة")
        var league_name := _localized(selected.league.get("name", {})) if not selected.league.is_empty() else ("SELECT A LEAGUE" if locale == "en" else "اختار الدوري")
        var team_name := _localized(team.get("name", {})) if not team.is_empty() else ("SELECT HOME TEAM" if side == "home" else "SELECT AWAY TEAM")
        var url := str(team.get("logo", "")) if not team.is_empty() else ""
        var crest: TextureRect = _home_crest if side == "home" else _away_crest
        var fallback: Label = _home_crest_fallback if side == "home" else _away_crest_fallback
        var region_name := _localized(selected.region.get("name", {})) if not selected.region.is_empty() else "—"
        var team_label: Label = _home_summary if side == "home" else _away_summary
        (_selectors[side]["region"] as Label).text = region_name.to_upper()
        (_selectors[side]["country"] as Label).text = country_name.to_upper()
        (_selectors[side]["league"] as Label).text = league_name.to_upper()
        team_label.text = team_name.to_upper()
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


# Step region / country / league with the arrows. Everything below the changed level is
# re-picked: the first country that has a league with clubs, that league, and its first club
# (avoiding the club the other side already has). Countries and leagues without clubs are skipped.
func _cycle_level(side: String, key: String, direction: int) -> void:
        var selected: Dictionary = picks[side]
        var items: Array = []
        match key:
                "region":
                        items = _as_array(catalogue.get("regions", []))
                "country":
                        items = _as_array(selected.region.get("countries", []))
                "league":
                        items = _as_array(selected.country.get("leagues", []))
        if items.is_empty():
                return
        var current_id := str(selected[key].get("id", ""))
        var index := -1
        for i in range(items.size()):
                if items[i] is Dictionary and str(items[i].get("id", "")) == current_id:
                        index = i
                        break
        if index < 0:
                index = -1 if direction > 0 else items.size()
        # Walk in the arrow's direction until something playable turns up (at most one lap).
        for _lap in range(items.size()):
                index = posmod(index + direction, items.size())
                var item: Variant = items[index]
                if not item is Dictionary:
                        continue
                var trial := selected.duplicate(true)
                trial[key] = (item as Dictionary).duplicate(true)
                var ok := false
                match key:
                        "region":
                                ok = _settle_region(trial, side)
                        "country":
                                ok = _settle_country(trial, side)
                        "league":
                                ok = _settle_league(trial, side)
                if ok:
                        picks[side] = trial
                        active_side = side
                        _refresh()
                        return


func _settle_region(selected: Dictionary, side: String) -> bool:
        for country in _as_array(selected.region.get("countries", [])):
                if not country is Dictionary:
                        continue
                selected.country = (country as Dictionary).duplicate(true)
                if _settle_country(selected, side):
                        return true
        return false


func _settle_country(selected: Dictionary, side: String) -> bool:
        for league in _as_array(selected.country.get("leagues", [])):
                if not league is Dictionary:
                        continue
                selected.league = (league as Dictionary).duplicate(true)
                if _settle_league(selected, side):
                        return true
        return false


func _settle_league(selected: Dictionary, side: String) -> bool:
        var teams := DataManager.get_teams_for_competition(str(selected.league.get("id", "")))
        if teams.is_empty():
                return false
        var other_id := str(picks["away" if side == "home" else "home"].team.get("id", ""))
        var choice: Dictionary = teams[0]
        if str(choice.get("id", "")) == other_id and teams.size() > 1:
                choice = teams[1]
        selected.team = choice.duplicate(true)
        return true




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
                button.custom_minimum_size = Vector2(0, 58)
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
                panel.custom_minimum_size.y = 62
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
        # Any route out of Quick Match returns the device to the game's portrait
        # flow — unless the route is into the match itself (landscape).
        if _heading_to_match:
                return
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
        # Arm the session (club names + real XIs from the warmed squad database),
        # then hand the stage to the broadcast match engine. The button holds the
        # picker up until the database warm-up finishes; boot normally has it done
        # long before a player gets this far.
        _start_button.disabled = true
        _start_button.text = "جارٍ تجهيز المباراة…" if locale == "ar" else "LOADING…"
        await MatchSession.begin(picks.home.team, picks.away.team)
        if not is_inside_tree():
                return
        _heading_to_match = true
        get_tree().change_scene_to_file("res://scenes/match.tscn")

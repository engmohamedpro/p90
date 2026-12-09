extends Control
## P90 Match HUD — reusable overlay shell for a future match scene.
## This is presentation/state only; it deliberately does not simulate gameplay.

const ThemeScript = preload("res://core/theme.gd")

signal pause_requested
signal resume_requested
signal tactics_requested
signal events_requested

const GOLD := Color("#E2B84B")
const GOLD_LIGHT := Color("#F5D678")
const TEXT := Color("#F4F6F7")
const MUTED := Color("#AAB4BC")
const PANEL := Color("#101920")
const GREEN := Color("#19C784")
const RED := Color("#E46B67")

var locale := "ar"
var home_name := "P90 FC"
var away_name := "RIVALS"
var home_score := 0
var away_score := 0
var match_minute := 0
var added_time := 0
var possession := 50
var match_status := "live"

var _score_label: Label
var _clock_label: Label
var _home_label: Label
var _away_label: Label
var _status_label: Label
var _possession_label: Label
var _possession_bar: ProgressBar
var _overlay_layer: Control
var _overlay_card: PanelContainer
var _overlay_title: Label
var _overlay_body: Label
var _primary_action: Button
var _pause_button: Button
var _tactics_button: Button
var _events_button: Button
var _overlay_mode := ""


func _ready() -> void:
        theme = ThemeScript.build()
        set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        _build_hud()
        _refresh_text()


func _build_hud() -> void:
        mouse_filter = Control.MOUSE_FILTER_PASS

        var safe := DisplayServer.get_display_safe_area()
        var scale := maxf(0.75, get_window().content_scale_factor)
        var top_inset := maxf(10.0, float(safe.position.y) / scale)
        var side_inset := 14.0

        var root := VBoxContainer.new()
        root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        root.add_theme_constant_override("separation", 0)
        add_child(root)

        var top_margin := MarginContainer.new()
        top_margin.add_theme_constant_override("margin_left", int(side_inset))
        top_margin.add_theme_constant_override("margin_right", int(side_inset))
        top_margin.add_theme_constant_override("margin_top", int(top_inset + 8.0))
        top_margin.add_theme_constant_override("margin_bottom", 0)
        root.add_child(top_margin)

        var scoreboard := PanelContainer.new()
        scoreboard.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.94, 16, 12))
        top_margin.add_child(scoreboard)

        var score_box := VBoxContainer.new()
        score_box.add_theme_constant_override("separation", 9)
        scoreboard.add_child(score_box)

        var meta_row := HBoxContainer.new()
        meta_row.add_theme_constant_override("separation", 8)
        score_box.add_child(meta_row)

        _status_label = _label("", 10, GREEN)
        meta_row.add_child(_status_label)

        var meta_spacer := Control.new()
        meta_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        meta_row.add_child(meta_spacer)

        _clock_label = _label("00′", 13, GOLD_LIGHT)
        _clock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        meta_row.add_child(_clock_label)

        var divider := ColorRect.new()
        divider.color = Color(1, 1, 1, 0.10)
        divider.custom_minimum_size.y = 1
        score_box.add_child(divider)

        var teams_row := HBoxContainer.new()
        teams_row.add_theme_constant_override("separation", 8)
        score_box.add_child(teams_row)

        var home_box := _team_column()
        teams_row.add_child(home_box)
        _home_label = home_box.get_node("TeamName") as Label

        var score_center := VBoxContainer.new()
        score_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        score_center.add_theme_constant_override("separation", 0)
        teams_row.add_child(score_center)

        _score_label = _label("0  –  0", 27, TEXT)
        _score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        _score_label.add_theme_font_override("font", ThemeScript.font_display())
        score_center.add_child(_score_label)

        var score_caption := _label("MATCH", 9, MUTED)
        score_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        score_center.add_child(score_caption)

        var away_box := _team_column()
        teams_row.add_child(away_box)
        _away_label = away_box.get_node("TeamName") as Label

        var middle_spacer := Control.new()
        middle_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
        root.add_child(middle_spacer)

        var bottom_margin := MarginContainer.new()
        bottom_margin.add_theme_constant_override("margin_left", int(side_inset))
        bottom_margin.add_theme_constant_override("margin_right", int(side_inset))
        bottom_margin.add_theme_constant_override("margin_bottom", int(maxf(14.0, float(safe.size.y - safe.position.y - get_viewport_rect().size.y) / scale) + 12.0))
        bottom_margin.add_theme_constant_override("margin_top", 0)
        root.add_child(bottom_margin)

        var dock := PanelContainer.new()
        dock.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.95, 18, 14))
        bottom_margin.add_child(dock)

        var dock_box := VBoxContainer.new()
        dock_box.add_theme_constant_override("separation", 12)
        dock.add_child(dock_box)

        var possession_header := HBoxContainer.new()
        dock_box.add_child(possession_header)
        _possession_label = _label("", 11, MUTED)
        possession_header.add_child(_possession_label)

        var possession_spacer := Control.new()
        possession_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        possession_header.add_child(possession_spacer)

        var live_tag := _label("P90 LIVE", 9, GOLD)
        possession_header.add_child(live_tag)

        _possession_bar = ProgressBar.new()
        _possession_bar.custom_minimum_size.y = 5
        _possession_bar.min_value = 0
        _possession_bar.max_value = 100
        _possession_bar.show_percentage = false
        _possession_bar.value = possession
        var track := StyleBoxFlat.new()
        track.bg_color = Color("#26323B")
        track.set_corner_radius_all(4)
        var fill := StyleBoxFlat.new()
        fill.bg_color = GOLD
        fill.set_corner_radius_all(4)
        _possession_bar.add_theme_stylebox_override("background", track)
        _possession_bar.add_theme_stylebox_override("fill", fill)
        dock_box.add_child(_possession_bar)

        var actions := HBoxContainer.new()
        actions.add_theme_constant_override("separation", 8)
        dock_box.add_child(actions)

        _tactics_button = _action_button("TACTICS", false)
        _tactics_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        _tactics_button.pressed.connect(_open_tactics)
        actions.add_child(_tactics_button)

        _events_button = _action_button("EVENTS", false)
        _events_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        _events_button.pressed.connect(_open_events)
        actions.add_child(_events_button)

        _pause_button = _action_button("Ⅱ", true)
        _pause_button.custom_minimum_size.x = 48
        _pause_button.pressed.connect(_open_pause)
        actions.add_child(_pause_button)

        _build_overlay()


func _team_column() -> VBoxContainer:
        var column := VBoxContainer.new()
        column.custom_minimum_size.x = 78
        column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        column.add_theme_constant_override("separation", 3)

        var crest := PanelContainer.new()
        crest.custom_minimum_size = Vector2(38, 38)
        crest.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
        var crest_style := StyleBoxFlat.new()
        crest_style.bg_color = Color("#26343D")
        crest_style.border_color = Color(1, 1, 1, 0.13)
        crest_style.set_border_width_all(1)
        crest_style.set_corner_radius_all(12)
        crest.add_theme_stylebox_override("panel", crest_style)
        column.add_child(crest)

        var crest_text := _label("P", 16, GOLD_LIGHT)
        crest_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        crest_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
        crest.add_child(crest_text)

        var name_label := _label("", 11, TEXT)
        name_label.name = "TeamName"
        name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        name_label.clip_text = true
        name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
        column.add_child(name_label)
        return column


func _build_overlay() -> void:
        _overlay_layer = Control.new()
        _overlay_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        _overlay_layer.visible = false
        _overlay_layer.mouse_filter = Control.MOUSE_FILTER_STOP
        add_child(_overlay_layer)

        var shade := ColorRect.new()
        shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        shade.color = Color(0.01, 0.025, 0.035, 0.78)
        _overlay_layer.add_child(shade)

        var center := CenterContainer.new()
        center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        center.add_theme_constant_override("margin_left", 24)
        center.add_theme_constant_override("margin_right", 24)
        _overlay_layer.add_child(center)

        _overlay_card = PanelContainer.new()
        # Fit the overlay to narrow phones instead of forcing a 280dp card
        # into a viewport that may only have ~232dp after side gutters.
        _overlay_card.custom_minimum_size = Vector2(
                minf(320.0, maxf(200.0, get_viewport_rect().size.x - 48.0)), 0.0)
        _overlay_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        _overlay_card.add_theme_stylebox_override("panel", ThemeScript.glass_style(0.99, 18, 20))
        center.add_child(_overlay_card)

        var content := VBoxContainer.new()
        content.add_theme_constant_override("separation", 12)
        _overlay_card.add_child(content)

        _overlay_title = _label("", 22, TEXT)
        _overlay_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        _overlay_title.add_theme_font_override("font", ThemeScript.font_display())
        content.add_child(_overlay_title)

        _overlay_body = _label("", 13, MUTED)
        _overlay_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        _overlay_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        content.add_child(_overlay_body)

        _primary_action = _action_button("", true)
        _primary_action.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        _primary_action.pressed.connect(_on_overlay_primary)
        content.add_child(_primary_action)

        var secondary := _action_button("CLOSE", false)
        secondary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        secondary.pressed.connect(_close_overlay)
        content.add_child(secondary)


func _label(value: String, size: int, color: Color) -> Label:
        var result := Label.new()
        result.text = value
        result.add_theme_font_size_override("font_size", size)
        result.add_theme_color_override("font_color", color)
        result.add_theme_font_override("font", ThemeScript.font_text())
        return result


func _action_button(value: String, primary: bool) -> Button:
        var result := Button.new()
        result.text = value
        result.custom_minimum_size.y = 48
        result.add_theme_font_size_override("font_size", 11)
        var normal := StyleBoxFlat.new()
        normal.bg_color = GOLD if primary else Color("#26343D")
        normal.border_color = GOLD if primary else Color("#46545E")
        normal.set_border_width_all(1)
        normal.set_corner_radius_all(11)
        normal.content_margin_left = 10
        normal.content_margin_right = 10
        normal.content_margin_top = 8
        normal.content_margin_bottom = 8
        var hover := normal.duplicate() as StyleBoxFlat
        hover.bg_color = GOLD_LIGHT if primary else Color("#34434D")
        result.add_theme_stylebox_override("normal", normal)
        result.add_theme_stylebox_override("hover", hover)
        result.add_theme_stylebox_override("pressed", hover)
        result.add_theme_color_override("font_color", Color("#101920") if primary else TEXT)
        return result


func _refresh_text() -> void:
        if not is_instance_valid(_score_label):
                return
        _home_label.text = home_name
        _away_label.text = away_name
        _score_label.text = "%d  –  %d" % [home_score, away_score]
        var clock := "%d′" % match_minute
        if added_time > 0:
                clock += " +%d" % added_time
        _clock_label.text = clock
        _status_label.text = "● مباشر" if locale == "ar" and match_status == "live" else ("● LIVE" if match_status == "live" else ("● انتهت" if locale == "ar" else "● FULL TIME"))
        _possession_label.text = ("الاستحواذ  %d%%" % possession) if locale == "ar" else ("POSSESSION  %d%%" % possession)
        _possession_bar.value = possession
        _tactics_button.text = "التكتيك" if locale == "ar" else "TACTICS"
        _events_button.text = "الأحداث" if locale == "ar" else "EVENTS"
        _pause_button.text = "Ⅱ"
        layout_direction = Control.LAYOUT_DIRECTION_RTL if locale == "ar" else Control.LAYOUT_DIRECTION_LTR


func set_match_state(home: String, away: String, home_goals: int, away_goals: int, minute: int, home_possession: int = 50, added: int = 0, status: String = "live") -> void:
        home_name = home
        away_name = away
        home_score = maxi(0, home_goals)
        away_score = maxi(0, away_goals)
        match_minute = maxi(0, minute)
        possession = clampi(home_possession, 0, 100)
        added_time = maxi(0, added)
        match_status = status
        _refresh_text()


func set_locale(language: String) -> void:
        locale = "ar" if language == "ar" else "en"
        _refresh_text()


func _open_pause() -> void:
        pause_requested.emit()
        _show_overlay("pause")


func _open_tactics() -> void:
        tactics_requested.emit()
        _show_overlay("tactics")


func _open_events() -> void:
        events_requested.emit()
        _show_overlay("events")


func _show_overlay(mode: String) -> void:
        _overlay_mode = mode
        _overlay_layer.visible = true
        if locale == "ar":
                if mode == "pause":
                        _overlay_title.text = "المباراة متوقفة"
                        _overlay_body.text = "استرح قليلًا، ثم عُد للمباراة وقتما تكون جاهزًا."
                        _primary_action.text = "استكمال المباراة"
                elif mode == "tactics":
                        _overlay_title.text = "التكتيك"
                        _overlay_body.text = "إعدادات الخطة والتعليمات هتتوفر عند ربطها بمحرك المباراة."
                        _primary_action.text = "تم"
                else:
                        _overlay_title.text = "أحداث المباراة"
                        _overlay_body.text = "لا توجد أحداث مسجلة حتى الآن."
                        _primary_action.text = "تمام"
        else:
                if mode == "pause":
                        _overlay_title.text = "MATCH PAUSED"
                        _overlay_body.text = "Pause here and return to the match when you’re ready."
                        _primary_action.text = "RESUME MATCH"
                elif mode == "tactics":
                        _overlay_title.text = "TACTICS"
                        _overlay_body.text = "Formation and team instructions will be available when the match engine is connected."
                        _primary_action.text = "GOT IT"
                else:
                        _overlay_title.text = "MATCH EVENTS"
                        _overlay_body.text = "There are no match events to show yet."
                        _primary_action.text = "GOT IT"


func _on_overlay_primary() -> void:
        if _overlay_mode == "pause":
                resume_requested.emit()
        _close_overlay()


func _close_overlay() -> void:
        _overlay_layer.visible = false
        _overlay_mode = ""

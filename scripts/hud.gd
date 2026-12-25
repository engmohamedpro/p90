# Match HUD: scorebug, event cards, match stats and bench interface.
extends CanvasLayer

const BroadcastBug := preload("res://scripts/broadcast_bug.gd")
const SPEEDS := [1, 2, 4, 8, 0.5, 0.25]   # keys 1-4 keep the old whole speeds; 5/6 are debug slow motion
const STATS := [["shots", "SHOTS"], ["on_target", "ON TARGET"], ["xg", "EXPECTED GOALS (xG)"], ["possession", "POSSESSION %"],
        ["passes", "PASSES"], ["passes_ok", "PASSES COMPLETED"], ["crosses", "CROSSES"], ["corners", "CORNERS"],
        ["fouls", "FOULS"], ["offsides", "OFFSIDES"], ["tackles", "TACKLES WON"], ["interceptions", "INTERCEPTIONS"], ["saves", "SAVES"]]
const SUB_NAMES := [
        "K. Mensah", "A. Solano", "R. Becker", "T. Ito", "M. Okafor", "J. Novak",
        "L. Duarte", "S. Bakker", "P. Moreau", "H. Al-Mansoor", "D. Petrov", "C. Gomez",
        "E. Lindholm", "F. Conti", "N. Toure", "Y. Hakimi"
]

var _main
var _font: Font
var _font_bold: Font
var _score: BroadcastBug

var _event_panel: PanelContainer
var _event_stripe: ColorRect
var _event_icon: ColorRect
var _event_title: Label
var _event_sub: Label
var _banner_time := 0.0

var _stats: PanelContainer
var _stats_rows: VBoxContainer
var _about: PanelContainer
var _fps: Label
var _quality_button: Button
var _controls_bar: HBoxContainer
var _controls_visible := false
var _hint_label: Label
var _hint_time := 5.5

var _speed_button: Button
var _pause_button: Button
var _camera_button: Button
var _roles_button: Button
var _speed := 0
var _roles := false
var _refresh := 0.0
var _auto_stats := false      # opened by half time, closes at the restart
var _bench: PanelContainer
var _bench_cols: Array = []   # Label per team + a help Label
var _out_sel := 1             # index into team 0's active players (0 is the keeper)
var _in_sel := 0              # index into team 0's bench
var _bench_note := ""
var _profile: Label
var _cam_debug: Label
var _body_debug_label: Label


var _commentary_panel: PanelContainer
var _commentary: Label
var _commentary_time := 0.0



func setup(main) -> void:
        _main = main
        var teams: Array = main.cfg.teams
        _score = BroadcastBug.new()
        _score.setup_score(str(teams[0].short), str(teams[1].short), Color(str(teams[0].get("color", "c8102e"))), Color(str(teams[1].get("color", "1b2a5e"))))
        _score.position = Vector2(22, 18)
        add_child(_score)
        _font = _score.broadcast_font(false)
        _font_bold = _score.broadcast_font(true)

        _fps = _label("", 15, true)
        add_child(_fps)
        _fps.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
        _fps.grow_horizontal = Control.GROW_DIRECTION_BEGIN
        _fps.offset_right = -24
        _fps.offset_top = 60
        _fps.visible = false

        _controls_bar = HBoxContainer.new()
        _controls_bar.add_theme_constant_override("separation", 8)
        add_child(_controls_bar)
        _controls_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
        _controls_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
        _controls_bar.offset_left = 22
        _controls_bar.offset_bottom = -14
        _pause_button = _button(_controls_bar, "Pause", toggle_pause)
        _speed_button = _button(_controls_bar, "Speed 1x", func(): set_speed((_speed + 1) % SPEEDS.size()))
        _camera_button = _button(_controls_bar, "Camera: TV", toggle_camera)
        _roles_button = _button(_controls_bar, "Roles: OFF", toggle_roles)
        _button(_controls_bar, "Stats", toggle_stats)
        _button(_controls_bar, "Bench", toggle_bench)
        _button(_controls_bar, "Shadows", func(): _main.sun.shadow_enabled = not _main.sun.shadow_enabled)
        _quality_button = _button(_controls_bar, "Quality: " + String(_main.quality_tier).capitalize(), cycle_quality)
        _button(_controls_bar, "New match", _main.restart_match)
        # P90 only: back to the phone's portrait home flow. Hidden in the
        # standalone engine (there is no home screen to go back to).
        if get_node_or_null("/root/MatchSession") != null:
                _button(_controls_bar, "Exit", _main.exit_to_menu)
        _button(_controls_bar, "About", func(): _about.visible = not _about.visible)
        _controls_bar.visible = _controls_visible

        _hint_label = _label("H: Controls  |  Space: Pause  |  C: Camera  |  Tab: Stats  |  B: Bench  |  1-6: Speed  |  F5: Body", 13, false)
        _hint_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.72))
        add_child(_hint_label)
        _hint_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
        _hint_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
        _hint_label.offset_right = -24
        _hint_label.offset_bottom = -14

        _build_stats()
        _build_bench()
        _build_about()
        _build_broadcast_graphics()
        # Frame cap and 3D resolution now come from the quality tier (main.gd apply_quality).
        _update_score()

func reset() -> void:
        _event_panel.visible = false
        _banner_time = 0.0
        _commentary_panel.visible = false
        _commentary_time = 0.0
        _stats.visible = false
        _update_score()

func toggle_controls() -> void:
        _controls_visible = not _controls_visible
        _controls_bar.visible = _controls_visible
        _fps.visible = _controls_visible or (_profile != null and _profile.visible)
        _layout_bottom_overlays()

func toggle_pause() -> void:
        _main.paused = not _main.paused
        _pause_button.text = "Play" if _main.paused else "Pause"

# Low -> Medium -> High (see quality.gd). Also available on the G key.
func cycle_quality() -> void:
        _main.cycle_quality()

func refresh_quality() -> void:
        if _quality_button != null:
                _quality_button.text = "Quality: " + String(_main.quality_tier).capitalize()

func toggle_camera() -> void:
        _main.cycle_camera_mode()
        var names := ["TV", "Close", "Tactical"]
        _camera_button.text = "Camera: " + names[_main.camera_mode]

func toggle_roles() -> void:
        _roles = not _roles
        _main.set_labels(_roles)
        _roles_button.text = "Roles: ON" if _roles else "Roles: OFF"


func toggle_stats() -> void:
        _auto_stats = false
        _stats.visible = not _stats.visible
        if _stats.visible:
                _fill_stats()

func toggle_bench() -> void:
        _bench.visible = not _bench.visible
        if _bench.visible:
                _fill_bench()

func toggle_profile() -> void:
        if _profile == null:
                _profile = _label("", 15, false)
                add_child(_profile)
                _profile.position = Vector2(22, 74)
                _profile.visible = false
        _profile.visible = not _profile.visible
        _fps.visible = _controls_visible or _profile.visible
        _main.set_profiling(_profile.visible)
        _profile.text = ""

func toggle_camera_debug() -> void:
        if _cam_debug == null:
                _cam_debug = _label("", 15, false)
                add_child(_cam_debug)
                _cam_debug.position = Vector2(22, 200)
                _cam_debug.visible = false
        _cam_debug.visible = not _cam_debug.visible
        _main.rig.debug = _cam_debug.visible
        _cam_debug.text = ""

# Text panel for the F5 body inspector (main.gd drives its content every frame;
# an empty string hides it, e.g. when the inspector is switched off).
func set_body_debug_text(text: String) -> void:
        if _body_debug_label == null:
                _body_debug_label = _label("", 14, false)
                add_child(_body_debug_label)
                _body_debug_label.position = Vector2(22, 250)
                _body_debug_label.visible = false
        if text.is_empty():
                _body_debug_label.visible = false
                return
        _body_debug_label.visible = true
        _body_debug_label.text = text

func set_speed(index: int) -> void:
        _speed = index
        _main.speed = float(SPEEDS[index])
        _speed_button.text = "Speed %.2gx" % float(SPEEDS[index])

func _unhandled_key_input(event: InputEvent) -> void:
        if not event.is_pressed() or event.is_echo():
                return
        if _bench.visible and _bench_key((event as InputEventKey).keycode):
                return
        match (event as InputEventKey).keycode:
                KEY_H:
                        toggle_controls()
                KEY_G:
                        cycle_quality()
                KEY_B:
                        toggle_bench()
                KEY_F3:
                        toggle_profile()
                KEY_F4:
                        toggle_camera_debug()
                KEY_F5:
                        _main.toggle_body_debug()
                KEY_F6:
                        _main.cycle_body_debug()
                KEY_SPACE:
                        toggle_pause()
                KEY_1:
                        set_speed(0)
                KEY_2:
                        set_speed(1)
                KEY_3:
                        set_speed(2)
                KEY_4:
                        set_speed(3)
                KEY_5:
                        set_speed(4)
                KEY_6:
                        set_speed(5)
                KEY_C:
                        toggle_camera()
                KEY_R:
                        toggle_roles()
                KEY_TAB:
                        toggle_stats()
                KEY_N:
                        _main.restart_match()

func event(kind: String, text: String) -> void:
        _show_event_card(kind, text)
        _commentary.text = _commentary_for(kind, text)
        _commentary_time = 7.0 if kind == "substitution" else 5.0
        _commentary_panel.visible = true
        if kind in ["half", "full"]:
                _auto_stats = kind == "half"
                _stats.visible = true
                _fill_stats()

func _show_event_card(kind: String, text: String) -> void:
        var sim = _main.sim
        var teams: Array = _main.cfg.teams
        var stripe_col := Color("f2c64d")
        var icon_col := Color(0, 0, 0, 0)
        var title := text
        var sub := ""

        match kind:
                "goal":
                        var scoring := int(sim.restart.get("scoring", 0))
                        var scorer_id := int(sim.restart.get("scorer", -1))
                        stripe_col = Color(str(teams[scoring].get("color", "c8102e")))
                        var mins := maxi(1, ceili(sim.clock / 60.0))
                        title = "GOAL!   %s" % str(teams[scoring].name).to_upper()
                        if scorer_id >= 0 and scorer_id < sim.players.size():
                                var sp = sim.players[scorer_id]
                                sub = "#%02d  %s   •   %d'" % [sp.number, _player_name(sp).to_upper(), mins]
                        else:
                                sub = "%d'" % mins
                        _score.trigger_goal_flash(scoring)
                        _banner_time = 5.5
                "yellow":
                        stripe_col = Color("f5c518")
                        icon_col = Color("f5c518")
                        title = "YELLOW CARD"
                        sub = "BOOKING"
                        _banner_time = 3.2
                "red":
                        stripe_col = Color("e52424")
                        icon_col = Color("e52424")
                        title = "RED CARD"
                        sub = text.replace("RED CARD - ", "")
                        _banner_time = 4.0
                "substitution":
                        stripe_col = Color("2ec4b6")
                        title = "SUBSTITUTION"
                        sub = text.replace("SUBSTITUTION  ", "")
                        _banner_time = 4.5
                "save":
                        stripe_col = Color("f2c64d")
                        title = "BIG SAVE!"
                        sub = "GOALKEEPER DENIES"
                        _banner_time = 2.6
                "post":
                        stripe_col = Color("f2c64d")
                        title = "OFF THE WOODWORK!"
                        sub = "SO CLOSE"
                        _banner_time = 2.8
                "added_time":
                        stripe_col = Color("b81d65")
                        title = text
                        sub = "FOURTH OFFICIAL"
                        _banner_time = 4.0
                "half":
                        stripe_col = Color("f2c64d")
                        title = "HALF TIME"
                        sub = "%s  %d - %d  %s" % [teams[0].short, int(sim.score[0]), int(sim.score[1]), teams[1].short]
                        _banner_time = 5.0
                "full":
                        stripe_col = Color("f2c64d")
                        title = "FULL TIME"
                        sub = "%s  %d - %d  %s" % [teams[0].short, int(sim.score[0]), int(sim.score[1]), teams[1].short]
                        if sim.shootout_winner >= 0:
                                title = "%s WIN ON PENALTIES" % str(teams[sim.shootout_winner].name).to_upper()
                                sub = "%s  %d (%d - %d) %d  %s" % [teams[0].short, int(sim.score[0]), sim.shootout_score(0), sim.shootout_score(1), int(sim.score[1]), teams[1].short]
                        _banner_time = 999.0
                "extra_time", "et_half":
                        stripe_col = Color("f2c64d")
                        sub = "%s  %d - %d  %s" % [teams[0].short, int(sim.score[0]), int(sim.score[1]), teams[1].short]
                        _banner_time = 5.0
                "shootout":
                        stripe_col = Color("b81d65")
                        sub = "%s  %d - %d  %s" % [teams[0].short, int(sim.score[0]), int(sim.score[1]), teams[1].short]
                        _banner_time = 3.0
                "shootout_kick":
                        stripe_col = Color("f2c64d")
                        sub = "PENALTIES  %s %d - %d %s" % [teams[0].short, sim.shootout_score(0), sim.shootout_score(1), teams[1].short]
                        _banner_time = 2.6
                _:
                        _banner_time = 2.6

        _event_stripe.color = stripe_col
        _event_icon.visible = icon_col.a > 0.0
        _event_icon.color = icon_col
        _event_title.text = title
        _event_sub.text = sub
        _event_sub.visible = sub != ""
        _event_panel.visible = true

func _process(delta: float) -> void:
        if _hint_time > 0.0:
                _hint_time = maxf(0.0, _hint_time - delta)
                _hint_label.visible = _hint_time > 0.0 and not _controls_visible
        if _commentary_time > 0.0:
                _commentary_time = maxf(0.0, _commentary_time - delta)
                _commentary_panel.visible = _commentary_time > 0.0
        if _banner_time > 0.0 and not _main.paused and not _main.replaying:
                _banner_time -= delta
                if _banner_time <= 0.0 and _main.sim.phase != "fulltime":
                        _event_panel.visible = false
        if _auto_stats and _main.sim.half == 2:
                _auto_stats = false
                _stats.visible = false
        _update_score()
        _refresh -= delta
        if _refresh <= 0.0:
                _refresh = 0.5
                if _fps.visible:
                        _fps.text = "%d fps" % Engine.get_frames_per_second()
                if _profile != null and _profile.visible:
                        _profile.text = _main.profile_text()
                if _cam_debug != null and _cam_debug.visible:
                        _cam_debug.text = _main.rig.debug_text()
                if _stats.visible:
                        _fill_stats()
                if _bench.visible:
                        _fill_bench()

func _build_broadcast_graphics() -> void:


        # Commentary callout ticker (bottom-left, below lower-third).
        _commentary_panel = PanelContainer.new()
        _commentary_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
        _commentary_panel.add_theme_stylebox_override("panel", _broadcast_plate(Color("120620"), 0.84))
        add_child(_commentary_panel)
        _commentary_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
        _commentary_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
        _commentary_panel.offset_left = 22
        _commentary = _label("", 15, false)
        _commentary.add_theme_color_override("font_color", Color("e8dff5"))
        _commentary_panel.add_child(_commentary)
        _commentary_panel.visible = false

        # Animated event / goal plate (lower-center).
        _event_panel = PanelContainer.new()
        _event_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
        _event_panel.add_theme_stylebox_override("panel", _broadcast_plate(Color("19092b"), 0.94, Color("f2c64d"), 2))
        add_child(_event_panel)
        _event_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
        _event_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
        _event_panel.offset_left = -240
        _event_panel.offset_right = 240
        _event_panel.offset_bottom = -86
        var ev_row := HBoxContainer.new()
        ev_row.add_theme_constant_override("separation", 12)
        _event_panel.add_child(ev_row)
        _event_stripe = ColorRect.new()
        _event_stripe.custom_minimum_size = Vector2(7, 44)
        ev_row.add_child(_event_stripe)
        _event_icon = ColorRect.new()
        _event_icon.custom_minimum_size = Vector2(18, 26)
        _event_icon.visible = false
        ev_row.add_child(_event_icon)
        var ev_text := VBoxContainer.new()
        ev_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        ev_text.add_theme_constant_override("separation", 1)
        ev_row.add_child(ev_text)
        _event_title = _label("", 24, true)
        ev_text.add_child(_event_title)
        _event_sub = _label("", 15, false)
        _event_sub.add_theme_color_override("font_color", Color("f2c64d"))
        ev_text.add_child(_event_sub)
        _event_panel.visible = false


        _layout_bottom_overlays()

func _layout_bottom_overlays() -> void:
        var base_y := -74.0 if _controls_visible else -20.0
        _commentary_panel.offset_bottom = base_y

func _player_name(p) -> String:
        var key: String = _main.roster_key(p)
        if int(p.sub_serial) == 0 and _main.roster.has(key):
                return str(_main.roster[key].get("name", p.slot))
        var idx := absi(hash(key) + int(p.sub_serial) * 37) % SUB_NAMES.size()
        return SUB_NAMES[idx]


func _commentary_for(kind: String, message: String) -> String:
        match kind:
                "goal":
                        return "GOAL!  " + message
                "save":
                        return "A decisive save from the goalkeeper!"
                "post":
                        return "Off the woodwork! Inches away."
                "half":
                        return "Half-time analysis  •  Match statistics"
                "full":
                        return "Full-time  •  Final match statistics"
                "substitution":
                        return "Touchline change  •  " + message
                "foul":
                        return "Play stopped by the referee"
                _:
                        return message

func show_replay(_on: bool) -> void:
        pass

func _update_score() -> void:
        var sim = _main.sim
        var minutes := int(sim.clock) / 60
        var added_mins := 0
        if sim.added_time_announced and sim.added_time_seconds > 0.0:
                added_mins = maxi(1, ceili(sim.added_time_seconds / 60.0))
        var h_reds := 0
        var a_reds := 0
        for p in sim.players:
                if p.dismissed:
                        if p.team == 0:
                                h_reds += 1
                        else:
                                a_reds += 1
        _score.set_state(
                int(sim.score[0]),
                int(sim.score[1]),
                "%02d:%02d" % [minutes, int(sim.clock) % 60],
                "1H" if sim.half == 1 else "2H",
                added_mins,
                h_reds,
                a_reds
        )

func _fill_stats() -> void:
        for child in _stats_rows.get_children():
                child.free()
        var sim = _main.sim
        var teams: Array = _main.cfg.teams
        var c0 := Color(str(teams[0].get("color", "c8102e")))
        var c1 := Color(str(teams[1].get("color", "1b2a5e")))

        var header := HBoxContainer.new()
        header.add_theme_constant_override("separation", 12)
        _stats_rows.add_child(header)
        var h_lbl := _label("%s (%s)" % [str(teams[0].name).to_upper(), teams[0].formation], 20, true)
        h_lbl.custom_minimum_size = Vector2(210, 0)
        h_lbl.add_theme_color_override("font_color", c0.lightened(0.25))
        header.add_child(h_lbl)
        var mid := _label("MATCH STATS", 16, true)
        mid.custom_minimum_size = Vector2(180, 0)
        mid.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        mid.add_theme_color_override("font_color", Color("f2c64d"))
        header.add_child(mid)
        var a_lbl := _label("%s (%s)" % [str(teams[1].name).to_upper(), teams[1].formation], 20, true)
        a_lbl.custom_minimum_size = Vector2(210, 0)
        a_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
        a_lbl.add_theme_color_override("font_color", c1.lightened(0.35))
        header.add_child(a_lbl)

        var total_poss: float = maxf(1.0, sim.stats[0].possession + sim.stats[1].possession)
        for row in STATS:
                var v0: float = sim.stats[0][row[0]]
                var v1: float = sim.stats[1][row[0]]
                var s0 := ""
                var s1 := ""
                if row[0] == "possession":
                        var p0 := roundi(100.0 * v0 / total_poss)
                        s0 = "%d%%" % p0
                        s1 = "%d%%" % (100 - p0)
                        v0 = float(p0)
                        v1 = float(100 - p0)
                elif row[0] == "xg":
                        s0 = "%.2f" % v0
                        s1 = "%.2f" % v1
                else:
                        s0 = "%d" % int(v0)
                        s1 = "%d" % int(v1)
                _add_stat_row(s0, row[1], s1, v0, v1, c0, c1)

func _add_stat_row(s0: String, title: String, s1: String, v0: float, v1: float, c0: Color, c1: Color) -> void:
        var box := VBoxContainer.new()
        box.add_theme_constant_override("separation", 3)
        _stats_rows.add_child(box)

        var row := HBoxContainer.new()
        box.add_child(row)
        var l0 := _label(s0, 17, true)
        l0.custom_minimum_size = Vector2(90, 0)
        row.add_child(l0)
        var lt := _label(title, 14, false)
        lt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        lt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        lt.add_theme_color_override("font_color", Color("d5cbe6"))
        row.add_child(lt)
        var l1 := _label(s1, 17, true)
        l1.custom_minimum_size = Vector2(90, 0)
        l1.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
        row.add_child(l1)

        var bar_bg := HBoxContainer.new()
        bar_bg.add_theme_constant_override("separation", 2)
        bar_bg.custom_minimum_size = Vector2(600, 5)
        box.add_child(bar_bg)
        var sum := maxf(0.001, v0 + v1)
        var r0 := ColorRect.new()
        r0.color = c0 if (v0 + v1) > 0.0 else Color(0.25, 0.22, 0.32)
        r0.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        r0.size_flags_stretch_ratio = maxf(0.05, v0 / sum) if (v0 + v1) > 0.0 else 0.5
        bar_bg.add_child(r0)
        var r1 := ColorRect.new()
        r1.color = c1.lightened(0.15) if (v0 + v1) > 0.0 else Color(0.25, 0.22, 0.32)
        r1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        r1.size_flags_stretch_ratio = maxf(0.05, v1 / sum) if (v0 + v1) > 0.0 else 0.5
        bar_bg.add_child(r1)

func _bench_key(code: int) -> bool:
        var sim = _main.sim
        var active: Array = sim.team_players(0)
        match code:
                KEY_UP:
                        _out_sel = posmod(_out_sel - 1, maxi(1, active.size()))
                KEY_DOWN:
                        _out_sel = posmod(_out_sel + 1, maxi(1, active.size()))
                KEY_LEFT:
                        _in_sel = posmod(_in_sel - 1, maxi(1, sim.bench[0].size()))
                KEY_RIGHT:
                        _in_sel = posmod(_in_sel + 1, maxi(1, sim.bench[0].size()))
                KEY_ENTER, KEY_KP_ENTER:
                        if _out_sel < active.size() and sim.request_substitution(0, active[_out_sel].id, _in_sel):
                                _bench_note = "Queued: #%d off, #%d on at the next stoppage" % [active[_out_sel].number, sim.bench[0][_in_sel].number]
                        else:
                                _bench_note = "That change is not possible (limit of 5, role, or already used)"
                KEY_ESCAPE, KEY_B:
                        _bench.visible = false
                        return true
                _:
                        return false
        _fill_bench()
        return true

func _bench_text(team: int) -> String:
        var sim = _main.sim
        var teams: Array = _main.cfg.teams
        var lines: Array[String] = ["%s   subs %d/5" % [teams[team].name, sim.substitutions_used[team]], "On the pitch"]
        var queued_out: Array = []
        for r in sim.pending_subs[team]:
                queued_out.append(int(r.out_id))
        var active: Array = sim.team_players(team)
        for i in active.size():
                var p = active[i]
                var mark := "> " if team == 0 and i == _out_sel else "   "
                var tag := ""
                if p.injured:
                        tag = "  injured"
                elif queued_out.has(p.id):
                        tag = "  going off"
                elif p.sub_serial > 0:
                        tag = "  sub"
                lines.append("%s#%-2d %-3s %-11s %4.1f km%s" % [mark, p.number, p.slot, _player_name(p), p.run_dist / 1000.0, tag])
        lines.append("Bench")
        for i in sim.bench[team].size():
                var b: Dictionary = sim.bench[team][i]
                var mark2 := "> " if team == 0 and i == _in_sel else "   "
                lines.append("%s#%-2d %-3s  %s" % [mark2, b.number, b.role, "used" if b.used else "available"])
        return "\n".join(lines)

func _fill_bench() -> void:
        var sim = _main.sim
        _bench_cols[0].text = _bench_text(0)
        _bench_cols[1].text = _bench_text(1)
        var changes: Array[String] = ["Changes"]
        for e in sim.substitution_log:
                changes.append("%d'  %s  #%d off  #%d on" % [e.minute, _main.cfg.teams[e.team].short, e.out_number, e.in_number])
        changes.append("")
        changes.append("B close  |  Up/Down who leaves")
        changes.append("Left/Right who comes on  |  Enter confirm")
        changes.append(_bench_note)
        _bench_cols[2].text = "\n".join(changes)

func _build_bench() -> void:
        _bench = PanelContainer.new()
        _bench.add_theme_stylebox_override("panel", _broadcast_plate(Color("160826"), 0.94, Color("f2c64d"), 2))
        var centre := CenterContainer.new()
        centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
        add_child(centre)
        centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        centre.add_child(_bench)
        var row := HBoxContainer.new()
        row.add_theme_constant_override("separation", 28)
        _bench.add_child(row)
        for i in 3:
                var col := _label("", 15, false)
                col.custom_minimum_size = Vector2(310, 0)
                row.add_child(col)
                _bench_cols.append(col)
        _bench.visible = false

func _build_stats() -> void:
        _stats = PanelContainer.new()
        _stats.add_theme_stylebox_override("panel", _broadcast_plate(Color("160826"), 0.93, Color("f2c64d"), 2))
        var centre := CenterContainer.new()
        centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
        add_child(centre)
        centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        centre.add_child(_stats)
        _stats_rows = VBoxContainer.new()
        _stats_rows.add_theme_constant_override("separation", 8)
        _stats.add_child(_stats_rows)
        _stats.visible = false

func _broadcast_plate(colour: Color, alpha: float, border: Color = Color(1, 1, 1, 0.14), top_border: int = 1) -> StyleBoxFlat:
        var box := StyleBoxFlat.new()
        box.bg_color = Color(colour.r, colour.g, colour.b, alpha)
        box.border_color = border
        box.border_width_top = top_border
        box.set_corner_radius_all(5)
        box.content_margin_left = 14
        box.content_margin_right = 14
        box.content_margin_top = 10
        box.content_margin_bottom = 10
        box.shadow_color = Color(0, 0, 0, 0.45)
        box.shadow_size = 8
        box.shadow_offset = Vector2(0, 3)
        return box

func _label(text: String, size: int, bold: bool = false) -> Label:
        var label := Label.new()
        label.text = text
        if _font != null and _font_bold != null:
                label.add_theme_font_override("font", _font_bold if bold else _font)
        label.add_theme_font_size_override("font_size", size)
        label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
        label.add_theme_constant_override("outline_size", 3)
        return label

func _button(parent: Control, text: String, action: Callable) -> Button:
        var button := Button.new()
        button.text = text
        button.focus_mode = Control.FOCUS_NONE
        button.custom_minimum_size = Vector2(118, 40)
        if _font != null:
                button.add_theme_font_override("font", _font)
        button.add_theme_font_size_override("font_size", 16)
        button.pressed.connect(func(): action.call())
        parent.add_child(button)
        return button

func _build_about() -> void:
        _about = PanelContainer.new()
        _about.add_theme_stylebox_override("panel", _broadcast_plate(Color("160826"), 0.95, Color("f2c64d"), 2))
        add_child(_about)
        _about.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        _about.offset_left = 80
        _about.offset_right = -80
        _about.offset_top = 80
        _about.offset_bottom = -90
        _about.visible = false
        var scroll := ScrollContainer.new()
        _about.add_child(scroll)
        var text := _label("", 16, false)
        text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        text.text = "Characters and locomotion: Microsoft Rocketbox (MIT)\n\n" \
                + FileAccess.get_file_as_string("res://licenses/ROCKETBOX_LICENSE.md") \
                + "\n\nCMU motion capture\n\n" + FileAccess.get_file_as_string("res://licenses/CMU_MOCAP.md") \
                + "\n\nBuilt with Godot Engine\n\n" + Engine.get_license_text()
        scroll.add_child(text)

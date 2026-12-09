extends Control
## P90 home screen — the main menu shown right after login.
## Lists every game mode as a card. Modes live in data/game_modes.json:
## adding a mode later is a JSON edit, not a code change.
##
## The player HUD (avatar, level, XP bar, coins) is sticky at the top and is
## fed by ONE round trip that already happens on every login: the sync_profile
## RPC ticks last_login AND returns {xp, coins}. This screen itself makes zero
## additional Supabase calls; logout is the only other network action.

const MODES_PATH := "res://data/game_modes.json"
const AUTH_SCENE := "res://scenes/auth_gate.tscn"

const LocalizationScript = preload("res://core/localization.gd")

const COLOR_BG := Color("#080D11")
const COLOR_PANEL := Color("#111A20")
const COLOR_ELEVATED := Color("#222D35")
const COLOR_GOLD := Color("#E2B84B")
const COLOR_GOLD_LIGHT := Color("#F5D678")
const COLOR_TEXT := Color("#F4F5F2")
const COLOR_MUTED := Color("#9AA8B2")
const COLOR_BORDER := Color("#303A42")
const COLOR_GLASS_EDGE := Color("#4A5864")
const COLOR_RULE := Color("#34414A")

var loc: RefCounted
var progression := Plus90Progression.new()
var modes: Array = []
var grid: GridContainer
var language_button: Button
var logout_button: Button
var eyebrow: Label
var headline: Label
var intro: Label
var toast: Label
var toast_panel: PanelContainer
var _toast_tween: Tween
var footer: Label
var hud_username: Label
var hud_level: Label
var xp_bar: Plus90XpBar
var xp_value: Label
var coin_badge: Plus90CoinBadge


func _ready() -> void:
        theme = Plus90Theme.build()
        loc = LocalizationScript.new()
        loc.connect("locale_changed", Callable(self, "_refresh"))
        modes = _load_modes()
        _build_ui()
        resized.connect(_on_viewport_resized)
        SupabaseAuth.logged_out.connect(_on_logged_out)
        SupabaseAuth.stats_loaded.connect(_on_stats_loaded)
        _refresh(str(loc.get("locale")))


func _build_ui() -> void:
        # Cinematic backdrop: light mid so the pitch glows behind the cards.
        Plus90StadiumBg.mount(self, 0.62, 0.30, 0.52, 0.26)

        var root := VBoxContainer.new()
        root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        root.add_theme_constant_override("separation", 6)
        add_child(root)

        # Keep the utility bar first and fixed above the scrollable content.
        var header_wrap := MarginContainer.new()
        header_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        header_wrap.add_theme_constant_override("margin_left", 16)
        header_wrap.add_theme_constant_override("margin_right", 16)
        header_wrap.add_theme_constant_override("margin_top", 8 + _safe_top())
        root.add_child(header_wrap)

        var header := HBoxContainer.new()
        header.add_theme_constant_override("separation", 10)
        header_wrap.add_child(header)

        var logo := TextureRect.new()
        logo.texture = load("res://assets/branding/p90_logo.png")
        logo.custom_minimum_size = Vector2(84, 28)
        logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        logo.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        header.add_child(logo)

        var header_spacer := Control.new()
        header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        header.add_child(header_spacer)

        language_button = Button.new()
        language_button.custom_minimum_size = Vector2(48, 48)
        language_button.add_theme_font_size_override("font_size", 14)
        language_button.pressed.connect(_toggle_language)
        header.add_child(language_button)

        logout_button = Button.new()
        logout_button.custom_minimum_size = Vector2(72, 48)
        logout_button.add_theme_font_size_override("font_size", 12)
        logout_button.pressed.connect(SupabaseAuth.logout)
        header.add_child(logout_button)

        # Player identity and progression directly follow the utility bar.
        root.add_child(_build_hud())

        var scroll := ScrollContainer.new()
        # Hide scrollbar visuals without disabling the scroll viewport.
        # ScrollContainer keeps native touch-drag scrolling over its content.
        scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
        scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
        scroll.scroll_deadzone = 8
        scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
        root.add_child(scroll)

        var padded := MarginContainer.new()
        padded.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        padded.add_theme_constant_override("margin_left", 16)
        padded.add_theme_constant_override("margin_right", 16)
        padded.add_theme_constant_override("margin_top", 2)
        padded.add_theme_constant_override("margin_bottom", 20 + _safe_bottom())
        scroll.add_child(padded)

        var content := VBoxContainer.new()
        content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        content.add_theme_constant_override("separation", 9)
        padded.add_child(content)

        var rule := ColorRect.new()
        rule.custom_minimum_size.y = 1
        rule.color = COLOR_RULE
        content.add_child(rule)

        eyebrow = _label("", 10, COLOR_GOLD)
        content.add_child(eyebrow)
        headline = _label("", 26, COLOR_TEXT)
        headline.add_theme_font_override("font", Plus90Theme.font_display())
        content.add_child(headline)
        intro = _label("", 13, COLOR_MUTED)
        content.add_child(intro)

        grid = GridContainer.new()
        grid.columns = 2
        grid.add_theme_constant_override("h_separation", 10)
        grid.add_theme_constant_override("v_separation", 10)
        grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        content.add_child(grid)

        footer = _label("", 10, COLOR_MUTED)
        footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        content.add_child(footer)

        _build_toast()


func _build_toast() -> void:
        ## Feedback pill floating at the bottom of the SCREEN, not the end
        ## of the scroll content: a locked-mode tap at the top of a 1000dp
        ## list used to fire a toast nobody could see. Lives above the
        ## gesture-nav safe area and fades like the old inline label did.
        toast = _label("", 12, COLOR_GOLD)
        toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        # Single-line pill: an autowrapped label reports its min width as
        # the longest word, which collapses the pill into a tall sliver.
        toast.autowrap_mode = TextServer.AUTOWRAP_OFF
        toast_panel = PanelContainer.new()
        var pill := Plus90Theme.glass_style(0.88, 20, 8)
        pill.shadow_size = 10
        pill.shadow_color.a = 0.45
        toast_panel.add_theme_stylebox_override("panel", pill)
        toast_panel.add_child(toast)
        toast_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
        toast_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
        toast_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
        var lift := 12.0 + _safe_bottom()
        toast_panel.offset_top = -lift - 44.0
        toast_panel.offset_bottom = -lift
        toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
        toast_panel.modulate.a = 0.0
        add_child(toast_panel)


# ----------------------------------------------------------------- player HUD

func _build_hud() -> Control:
        ## Sticky top bar: avatar + username + level + coins on the first row,
        ## segmented XP progress on the second. FIFA/eFootball HUD pattern.
        var wrap := MarginContainer.new()
        wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        wrap.add_theme_constant_override("margin_left", 16)
        wrap.add_theme_constant_override("margin_right", 16)
        wrap.add_theme_constant_override("margin_top", 0)

        var panel := PanelContainer.new()
        # Shared frosted surface; the right inset stays tighter for the coin HUD.
        var style := Plus90Theme.glass_style(0.88, 14, 10)
        style.content_margin_left = 10
        style.content_margin_right = 8
        style.content_margin_top = 7
        style.content_margin_bottom = 7
        panel.add_theme_stylebox_override("panel", style)
        wrap.add_child(panel)

        var grad := Gradient.new()
        grad.set_color(0, Color(1.0, 1.0, 1.0, 0.05))
        grad.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
        var grad_tex := GradientTexture2D.new()
        grad_tex.gradient = grad
        grad_tex.fill_from = Vector2(0, 0)
        grad_tex.fill_to = Vector2(0, 1)
        var sheen := TextureRect.new()
        sheen.texture = grad_tex
        sheen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        sheen.stretch_mode = TextureRect.STRETCH_SCALE
        sheen.mouse_filter = Control.MOUSE_FILTER_IGNORE
        panel.add_child(sheen)

        var box := VBoxContainer.new()
        box.add_theme_constant_override("separation", 5)
        panel.add_child(box)

        var row := HBoxContainer.new()
        row.add_theme_constant_override("separation", 10)
        box.add_child(row)

        # Crest slot: polished shield badge until real club crests arrive.
        # The username sits right beside it, so initials were redundant.
        var avatar := TextureRect.new()
        avatar.texture = load("res://assets/branding/shield_badge.webp")
        avatar.custom_minimum_size = Vector2(36, 36)
        avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        avatar.mouse_filter = Control.MOUSE_FILTER_IGNORE
        row.add_child(avatar)

        var who := VBoxContainer.new()
        # EXPAND + clipped username: a long name must never shove the coin
        # badge off the right edge of a 360dp portrait screen.
        who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        who.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        who.add_theme_constant_override("separation", 0)
        row.add_child(who)

        hud_username = Label.new()
        hud_username.clip_text = true
        hud_username.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
        hud_username.add_theme_font_size_override("font_size", 17)
        hud_username.add_theme_font_override("font", Plus90Theme.font_display())
        hud_username.add_theme_color_override("font_color", COLOR_TEXT)
        who.add_child(hud_username)

        hud_level = Label.new()
        hud_level.add_theme_font_size_override("font_size", 10)
        hud_level.add_theme_color_override("font_color", COLOR_GOLD)
        hud_level.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

        # The username container is the only flexible item in this row.
        # A second expanding spacer was stealing half of its available width.
        coin_badge = Plus90CoinBadge.new()
        coin_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(coin_badge)

        var xp_row := HBoxContainer.new()
        # Numeric XP data stays LTR and horizontal in both interface languages.
        xp_row.layout_direction = Control.LAYOUT_DIRECTION_LTR
        xp_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        xp_row.size_flags_vertical = Control.SIZE_FILL
        xp_row.custom_minimum_size.y = 16
        xp_row.add_theme_constant_override("separation", 8)
        box.add_child(xp_row)

        # Progress is one compact scanline: level → bar → earned/required XP.
        hud_level.custom_minimum_size = Vector2(58, 16)
        hud_level.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
        xp_row.add_child(hud_level)

        xp_bar = Plus90XpBar.new()
        # The bar is the flexible middle column: consume every pixel left
        # after the fixed level and XP-value labels have claimed their space.
        xp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        xp_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        xp_bar.size_flags_stretch_ratio = 1.0
        xp_bar.custom_minimum_size = Vector2(0, 14)
        xp_row.add_child(xp_bar)

        xp_value = Label.new()
        xp_value.add_theme_font_size_override("font_size", 10)
        xp_value.add_theme_color_override("font_color", COLOR_MUTED)
        xp_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
        xp_value.custom_minimum_size = Vector2(78, 16)
        xp_value.size_flags_horizontal = Control.SIZE_SHRINK_END
        xp_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
        xp_value.autowrap_mode = TextServer.AUTOWRAP_OFF
        xp_value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
        xp_value.layout_direction = Control.LAYOUT_DIRECTION_LTR
        xp_row.add_child(xp_value)

        return wrap


func _refresh_stats() -> void:
        var xp := 0
        var coins := 0
        if SupabaseAuth.is_logged_in():
                xp = int(SupabaseAuth.xp)
                coins = int(SupabaseAuth.coins)
        var p: Dictionary = progression.level_progress(xp)
        coin_badge.set_coins(coins)
        xp_bar.set_progress(float(p.get("ratio", 0.0)), bool(p.get("maxed", false)))
        hud_level.text = "%s %d" % [str(loc.call("translate_key", "level")), int(p.get("level", 1))]
        if bool(p.get("maxed", false)):
                xp_value.text = "MAX XP"
        else:
                xp_value.text = "%d/%d XP" % [int(p.get("into", 0)), int(p.get("need", 1))]


func _on_stats_loaded(_xp: int, _coins: int) -> void:
        _refresh_stats()


# ------------------------------------------------------------------ language

func _toggle_language() -> void:
        loc.call("toggle")


func _refresh(locale: String) -> void:
        language_button.text = "EN" if locale == "ar" else "ع"
        logout_button.text = "خروج" if locale == "ar" else "LOG OUT"
        layout_direction = Control.LAYOUT_DIRECTION_RTL if locale == "ar" \
                        else Control.LAYOUT_DIRECTION_LTR
        # Arabic reads right-to-left: anchor text to the RIGHT edge in AR
        # so labels sit where the eye starts reading (F-pattern heuristic).
        var rtl := locale == "ar"
        var flip := HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT
        hud_username.horizontal_alignment = flip
        eyebrow.horizontal_alignment = flip
        headline.horizontal_alignment = flip
        intro.horizontal_alignment = flip
        # XP values keep a consistent left-to-right reading order.

        var user := SupabaseAuth.get_username()
        if user.is_empty():
                user = "GUEST"
        hud_username.text = user.to_upper()

        if locale == "ar":
                eyebrow.text = "القائمة الرئيسية  /  02"
                headline.text = "اختار أسلوب لعبك."
                intro.text = "كل طور بيقدّم لك تجربة كروية مختلفة."
                footer.text = "P90  •  كل ماتش وليه حكايته"
        else:
                eyebrow.text = "MAIN MENU  /  02"
                headline.text = "CHOOSE HOW YOU PLAY."
                intro.text = "Every mode brings a different way to experience football."
                footer.text = "P90  •  EVERY MATCH HAS ITS STORY"

        _refresh_stats()
        _rebuild_cards(locale)


# -------------------------------------------------------------------- cards

func _rebuild_cards(locale: String) -> void:
        for child in grid.get_children():
                child.free()
        if modes.is_empty():
                # Empty state: a silent void reads as broken; say something.
                grid.columns = 1
                grid.add_child(_empty_card(locale))
                return
        grid.columns = _grid_columns()
        var delay := 0.0
        for m in modes:
                if m is Dictionary:
                        var card := _mode_card(m, locale)
                        card.modulate.a = 0.0
                        grid.add_child(card)
                        var tw := card.create_tween()
                        tw.tween_interval(delay)
                        tw.tween_property(card, "modulate:a", 1.0,
                                        Plus90Theme.MOTION["base"]).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
                        delay += Plus90Theme.MOTION["stagger"]
        while grid.get_child_count() % grid.columns != 0:
                grid.add_child(_ghost_card(locale))


func _grid_columns() -> int:
        ## Portrait-first breakpoints: preserve readable card widths on compact phones,
        ## then use the extra canvas on tablets without stretching two giant tiles.
        var width := get_viewport_rect().size.x
        if width < 340.0:
                return 1
        if width < 720.0:
                return 2
        return 3


func _on_viewport_resized() -> void:
        if grid == null:
                return
        var next_columns := _grid_columns()
        if grid.columns != next_columns:
                _rebuild_cards(str(loc.get("locale")))


func _empty_card(locale: String) -> Control:
        var box := VBoxContainer.new()
        box.alignment = BoxContainer.ALIGNMENT_CENTER
        box.custom_minimum_size = Vector2(0, 140)
        var head := _label("NO GAME MODES AVAILABLE" if locale == "en" else "مفيش أطوار متاحة دلوقتي",
                        14, COLOR_MUTED)
        head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        box.add_child(head)
        return box


func _mode_card(m: Dictionary, locale: String) -> Button:
        var playable := str(m.get("status", "coming_soon")) == "playable"
        var rtl := locale == "ar"
        var titles: Dictionary = m.get("title", {})
        var subs: Dictionary = m.get("subtitle", {})
        var title := str(titles.get(locale, titles.get("en", "MODE")))
        var sub := str(subs.get(locale, subs.get("en", "")))

        var button := Button.new()
        button.custom_minimum_size = Vector2(0, 132)
        button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        # PASS lets ScrollContainer receive touch drags that begin on a tile.
        button.mouse_filter = Control.MOUSE_FILTER_PASS

        # Available and locked modes share the same quiet rim. Locked modes
        # use a deeper surface so the centered Coming Soon message reads first.
        var style := Plus90Theme.glass_style(0.80 if playable else 0.96, 12, 12)
        style.bg_color = Color("#172129") if playable else Color("#0B1116")
        style.border_color = COLOR_GLASS_EDGE if playable else COLOR_BORDER
        style.set_border_width_all(1)
        style.shadow_size = 6
        style.shadow_color.a = 0.20
        button.add_theme_stylebox_override("normal", style)
        var hover: StyleBoxFlat = style.duplicate()
        if playable:
                hover.bg_color = Color("#222D35")
        else:
                hover.bg_color = Color("#111A20")
        button.add_theme_stylebox_override("hover", hover)
        button.add_theme_stylebox_override("pressed", style)
        button.pressed.connect(_on_mode_pressed.bind(m))
        if playable:
                button.mouse_entered.connect(func() -> void: _animate_card(button, 1.02))
                button.mouse_exited.connect(func() -> void: _animate_card(button, 1.0))

        var watermark := Label.new()
        watermark.text = str(m.get("badge", "--"))
        watermark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        if rtl:
                watermark.offset_left = 12
                watermark.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
        else:
                watermark.offset_right = -12
                watermark.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
        watermark.offset_bottom = -4
        watermark.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
        watermark.add_theme_font_size_override("font_size", 40)
        watermark.add_theme_font_override("font", Plus90Theme.font_display())
        watermark.modulate = Color(1.0, 1.0, 1.0, 0.045 if not playable else 0.06)
        watermark.mouse_filter = Control.MOUSE_FILTER_IGNORE
        button.add_child(watermark)

        var stack := VBoxContainer.new()
        stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        stack.offset_left = 12
        stack.offset_right = -12
        stack.offset_top = 10
        stack.offset_bottom = -10
        stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
        stack.add_theme_constant_override("separation", 5)
        button.add_child(stack)

        if playable:
                var top := HBoxContainer.new()
                top.mouse_filter = Control.MOUSE_FILTER_IGNORE
                stack.add_child(top)

                var badge_label := _label(str(m.get("badge", "--")), 13, COLOR_GOLD, false)
                badge_label.custom_minimum_size = Vector2(30, 30)
                badge_label.add_theme_font_override("font", Plus90Theme.font_display())
                badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
                badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
                badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
                top.add_child(badge_label)

                var spacer := Control.new()
                spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
                spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
                top.add_child(spacer)
                top.add_child(_label(_status_text(true, locale), 11, COLOR_MUTED, false))

                var push := Control.new()
                push.size_flags_vertical = Control.SIZE_EXPAND_FILL
                push.mouse_filter = Control.MOUSE_FILTER_IGNORE
                stack.add_child(push)

                var title_label := _label(title, 15, COLOR_TEXT, false)
                title_label.add_theme_font_override("font", Plus90Theme.font_display())
                title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT
                stack.add_child(title_label)
                var sub_label := _label(sub, 12, COLOR_MUTED, false)
                sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT
                stack.add_child(sub_label)
        else:
                # Locked modes are deliberately non-interactive in appearance:
                # title, description and status are grouped in the visual center.
                stack.alignment = BoxContainer.ALIGNMENT_CENTER
                var title_label := _label(title, 15, COLOR_TEXT, false)
                title_label.add_theme_font_override("font", Plus90Theme.font_display())
                title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
                stack.add_child(title_label)

                var sub_label := _label(sub, 10, COLOR_MUTED, false)
                sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
                stack.add_child(sub_label)

                var status := _label(_status_text(false, locale), 11, COLOR_GOLD_LIGHT, false)
                status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
                status.add_theme_constant_override("margin_top", 3)
                stack.add_child(status)
        return button

func _status_text(playable: bool, locale: String) -> String:
        if locale == "ar":
                return "متاح" if playable else "قريباً"
        return "PLAYABLE" if playable else "COMING SOON"


func _ghost_card(locale: String) -> Control:
        ## The final tile is the same dark, centered treatment as locked modes.
        var panel := PanelContainer.new()
        panel.custom_minimum_size = Vector2(0, 132)
        panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

        var style := StyleBoxFlat.new()
        style.bg_color = Color("#0B1116")
        style.border_color = COLOR_BORDER
        style.set_border_width_all(1)
        style.set_corner_radius_all(16)
        style.content_margin_left = 12
        style.content_margin_right = 12
        style.content_margin_top = 12
        style.content_margin_bottom = 12
        panel.add_theme_stylebox_override("panel", style)

        var box := VBoxContainer.new()
        box.alignment = BoxContainer.ALIGNMENT_CENTER
        box.add_theme_constant_override("separation", 6)
        box.mouse_filter = Control.MOUSE_FILTER_IGNORE
        panel.add_child(box)

        var head := _label("MORE MODES" if locale == "en" else "أطوار إضافية", 14, COLOR_TEXT, false)
        head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        head.add_theme_font_override("font", Plus90Theme.font_display())
        box.add_child(head)

        var note := _label("COMING SOON" if locale == "en" else "قريبًا", 11, COLOR_GOLD_LIGHT, false)
        note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        box.add_child(note)
        return panel

func _animate_card(button: Button, target: float) -> void:
        ## Hover feedback: a whisper of lift, never a jump.
        button.pivot_offset = button.size * 0.5
        var tw := button.create_tween()
        tw.tween_property(button, "scale", Vector2(target, target),
                        Plus90Theme.MOTION["fast"]).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _on_mode_pressed(m: Dictionary) -> void:
        if str(m.get("status", "coming_soon")) != "playable":
                _toast(str(loc.call("translate_key", "mode_locked")))
                return
        var scene := str(m.get("scene", ""))
        if scene.is_empty() or not ResourceLoader.exists(scene):
                _toast(str(loc.call("translate_key", "mode_unavailable")))
                return
        get_tree().change_scene_to_file.call_deferred(scene)


func _toast(message: String) -> void:
        if _toast_tween != null and _toast_tween.is_valid():
                _toast_tween.kill()
        toast.text = message
        toast_panel.modulate.a = 1.0
        _toast_tween = toast_panel.create_tween()
        _toast_tween.tween_interval(1.8)
        _toast_tween.tween_property(toast_panel, "modulate:a", 0.0,
                        Plus90Theme.MOTION["slow"])
        _toast_tween.tween_callback(func() -> void: toast.text = "")


# -------------------------------------------------------------------- logout

func _on_logged_out() -> void:
        get_tree().change_scene_to_file.call_deferred(AUTH_SCENE)


# ------------------------------------------------------------------- data

func _load_modes() -> Array:
        # load() follows import remaps in exported builds; FileAccess covers raw files.
        var parsed: Variant = null
        var res: Variant = load(MODES_PATH)
        if res is JSON:
                parsed = res.data
        else:
                var f := FileAccess.open(MODES_PATH, FileAccess.READ)
                if f != null:
                        parsed = JSON.parse_string(f.get_as_text())
                        f.close()
        if parsed is Dictionary and parsed.get("modes") is Array:
                var playable: Array = []
                var rest: Array = []
                for m in parsed["modes"]:
                        if m is Dictionary:
                                if str(m.get("status", "")) == "playable":
                                        playable.append(m)
                                else:
                                        rest.append(m)
                # Playable modes float to the top: the only cards a player
                # can actually enter must never be buried under a wall of
                # "coming soon" slabs at the bottom of a portrait grid.
                return playable + rest
        push_error("P90 HomeScreen: could not read " + MODES_PATH)
        return []


# ---------------------------------------------------------------- safe area

func _safe_top() -> float:
        ## Portrait phones: keep the HUD clear of the camera cutout / status bar.
        ## Safe area is in window pixels; divide by the canvas stretch factor
        ## to get design units. Desktop returns 0 (no insets).
        var win := get_window()
        if win == null or win.content_scale_factor <= 0.0:
                return 0.0
        return float(maxi(0, DisplayServer.get_display_safe_area().position.y)) \
                        / win.content_scale_factor


func _safe_bottom() -> float:
        ## Same for the bottom: gesture-nav bar insets on the scroll padding.
        var win := get_window()
        if win == null or win.content_scale_factor <= 0.0:
                return 0.0
        var win_h := DisplayServer.window_get_size().y
        var bottom_px := win_h - DisplayServer.get_display_safe_area().end.y
        return float(maxi(0, bottom_px)) / win.content_scale_factor


# ------------------------------------------------------------------- pieces

func _label(value: String, size: int, color: Color, wrap := true) -> Label:
        var label := Label.new()
        label.text = value
        label.add_theme_font_size_override("font_size", size)
        label.add_theme_color_override("font_color", color)
        if wrap:
                label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        else:
                # Single line + ellipsis: a narrow card must never wrap
                # words into a vertical one-word-per-line sliver.
                label.autowrap_mode = TextServer.AUTOWRAP_OFF
                label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
        return label

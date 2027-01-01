extends Control
## P90 home screen — the main menu shown right after login.
## Shows the player HUD and the currently empty game-mode area.
##
## The player HUD (avatar, level, XP bar, coins) is sticky at the top and is
## fed by ONE round trip that already happens on every login: the sync_profile
## RPC ticks last_login AND returns {xp, coins}. This screen itself makes zero
## additional Supabase calls; logout is the only other network action.

const AUTH_SCENE := "res://scenes/auth_gate.tscn"

const LocalizationScript = preload("res://core/localization.gd")

const COLOR_BG := Color("#080D11")
const COLOR_PANEL := Color("#111A20")
const COLOR_GOLD := Color("#E2B84B")
const COLOR_GOLD_LIGHT := Color("#F5D678")
const COLOR_TEXT := Color("#F4F5F2")
const COLOR_MUTED := Color("#9AA8B2")

var loc: RefCounted
var progression := Plus90Progression.new()
var grid: GridContainer
var language_button: Button
var logout_button: Button
var language_menu: PopupMenu
var logout_confirm: Plus90YesNoDialog
var headline: Label
var intro: Label
var footer: Label
var hud_username: Label
var hud_level: Label
var xp_bar: Plus90XpBar
var xp_value: Label
var coin_badge: Plus90CoinBadge


func _ready() -> void:
        theme = Plus90Theme.build()
        loc = LocalizationScript.new()
        if get_tree().has_meta("p90_locale"):
                loc.set("locale", str(get_tree().get_meta("p90_locale")))
        loc.connect("locale_changed", Callable(self, "_refresh"))
        _build_ui()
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
        language_button.custom_minimum_size = Vector2(88, 42)
        language_button.add_theme_font_size_override("font_size", 12)
        language_button.tooltip_text = "Choose language"
        language_button.pressed.connect(_show_language_menu)
        _style_utility_button(language_button, false)
        header.add_child(language_button)

        language_menu = PopupMenu.new()
        language_menu.id_pressed.connect(_on_language_selected)
        add_child(language_menu)

        logout_button = Button.new()
        logout_button.custom_minimum_size = Vector2(104, 42)
        logout_button.add_theme_font_size_override("font_size", 11)
        logout_button.pressed.connect(_show_logout_confirmation)
        _style_utility_button(logout_button, true)
        header.add_child(logout_button)

        logout_confirm = Plus90YesNoDialog.new()
        logout_confirm.yes_selected.connect(SupabaseAuth.logout)
        add_child(logout_confirm)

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
        padded.add_theme_constant_override("margin_top", 0)
        padded.add_theme_constant_override("margin_bottom", 20 + _safe_bottom())
        scroll.add_child(padded)

        var content := VBoxContainer.new()
        content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        content.add_theme_constant_override("separation", 5)
        padded.add_child(content)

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



# ----------------------------------------------------------------- player HUD

func _build_hud() -> Control:
        ## Sticky top bar: avatar + username + level + coins on the first row,
        ## segmented XP progress on the second. FIFA/eFootball HUD pattern.
        var wrap := MarginContainer.new()
        wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        wrap.add_theme_constant_override("margin_left", 16)
        wrap.add_theme_constant_override("margin_right", 16)
        wrap.add_theme_constant_override("margin_top", 2)
        wrap.add_theme_constant_override("margin_bottom", 8)

        # Flat status strip: no PanelContainer, fill, border or shadow.
        # It belongs to the page hierarchy, not the interactive mode tiles.
        var box := VBoxContainer.new()
        box.add_theme_constant_override("separation", 6)
        box.mouse_filter = Control.MOUSE_FILTER_IGNORE
        wrap.add_child(box)

        var row := HBoxContainer.new()
        row.add_theme_constant_override("separation", 10)
        box.add_child(row)

        # Crest slot: polished shield badge until real club crests arrive.
        # The username sits right beside it, so initials were redundant.
        var avatar := TextureRect.new()
        avatar.texture = load("res://assets/branding/shield_badge.webp")
        avatar.custom_minimum_size = Vector2(30, 30)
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
        hud_username.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        hud_username.clip_text = true
        hud_username.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
        hud_username.add_theme_font_size_override("font_size", 17)
        hud_username.add_theme_font_override("font", Plus90Theme.font_display())
        hud_username.add_theme_color_override("font_color", COLOR_TEXT)
        who.add_child(hud_username)

        # The identity block expands; currency stays anchored at the edge.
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

        # One progression line, in a stable order in both locales:
        # level -> flexible progress bar -> current / required XP.
        hud_level = Label.new()
        hud_level.add_theme_font_size_override("font_size", 10)
        hud_level.add_theme_color_override("font_color", COLOR_GOLD)
        hud_level.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
        hud_level.custom_minimum_size = Vector2(62, 16)
        hud_level.size_flags_horizontal = Control.SIZE_SHRINK_END
        hud_level.autowrap_mode = TextServer.AUTOWRAP_OFF
        hud_level.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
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

func _show_language_menu() -> void:
        language_menu.clear()
        var locales: Array = loc.call("get_available_locales")
        var current := str(loc.get("locale"))
        for index in range(locales.size()):
                var code := str(locales[index])
                var language_name := str(loc.call("get_language_name", code))
                var label := language_name
                if code == current:
                        label = "✓  " + language_name
                language_menu.add_item(label, index)
                language_menu.set_item_metadata(index, code)
        language_menu.position = Vector2i(language_button.get_screen_position())
        language_menu.popup()


func _on_language_selected(index: int) -> void:
        if index < 0 or index >= language_menu.item_count:
                return
        loc.call("set_locale", str(language_menu.get_item_metadata(index)))


func _show_logout_confirmation() -> void:
        if not SupabaseAuth.is_logged_in():
                # Guest: nothing to log out of. This button is their way back
                # to the login form.
                get_tree().change_scene_to_file.call_deferred(AUTH_SCENE)
                return
        logout_confirm.popup_centered()


func _refresh(locale: String) -> void:
        get_tree().set_meta("p90_locale", locale)
        language_button.text = str(locale).to_upper() + "  ▾"
        var signed_in := SupabaseAuth.is_logged_in()
        if signed_in:
                logout_button.text = "تسجيل خروج" if locale == "ar" else "LOG OUT"
        else:
                logout_button.text = "تسجيل دخول" if locale == "ar" else "LOG IN"
        # Red "destructive" styling only makes sense for a real logout.
        _style_utility_button(logout_button, signed_in)
        logout_confirm.configure(
                "تسجيل الخروج" if locale == "ar" else "LOG OUT",
                "متأكد إنك عايز تسجل خروج؟" if locale == "ar" else "Are you sure you want to log out?",
                "خروج" if locale == "ar" else "YES",
                "إلغاء" if locale == "ar" else "NO"
        )
        layout_direction = Control.LAYOUT_DIRECTION_RTL if locale == "ar" \
                        else Control.LAYOUT_DIRECTION_LTR
        # Arabic reads right-to-left: anchor text to the RIGHT edge in AR
        # so labels sit where the eye starts reading (F-pattern heuristic).
        var rtl := locale == "ar"
        var flip := HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT
        hud_username.horizontal_alignment = flip
        headline.horizontal_alignment = flip
        intro.horizontal_alignment = flip
        # XP values keep a consistent left-to-right reading order.

        var user := SupabaseAuth.get_username()
        if user.is_empty():
                user = "GUEST"
        hud_username.text = user.to_upper()

        if locale == "ar":
                headline.text = "اختار أسلوب لعبك."
                intro.text = "أطوار لعب جديدة جاية قريب."
                footer.text = "P90  •  كل ماتش وليه حكايته"
        else:
                headline.text = "CHOOSE HOW YOU PLAY."
                intro.text = "New game modes are coming soon."
                footer.text = "P90  •  EVERY MATCH HAS ITS STORY"

        _refresh_stats()
        _rebuild_cards(locale)




func _style_utility_button(button: Button, destructive: bool) -> void:
        var normal := StyleBoxFlat.new()
        normal.bg_color = Color("#25191B") if destructive else Color("#111B22")
        normal.border_color = Color("#704044") if destructive else Color("#34434D")
        normal.set_border_width_all(1)
        normal.set_corner_radius_all(10)
        normal.content_margin_left = 10
        normal.content_margin_right = 10
        normal.content_margin_top = 7
        normal.content_margin_bottom = 7

        var hover := normal.duplicate() as StyleBoxFlat
        hover.bg_color = Color("#382124") if destructive else Color("#1B2A33")
        hover.border_color = Color("#A45A5F") if destructive else COLOR_GOLD

        var pressed := normal.duplicate() as StyleBoxFlat
        pressed.bg_color = Color("#1D1214") if destructive else Color("#0B1217")

        button.add_theme_stylebox_override("normal", normal)
        button.add_theme_stylebox_override("hover", hover)
        button.add_theme_stylebox_override("pressed", pressed)
        button.add_theme_stylebox_override("focus", hover)
        button.add_theme_color_override("font_color", COLOR_TEXT)
        button.add_theme_color_override("font_hover_color", COLOR_GOLD_LIGHT)
        button.add_theme_color_override("font_pressed_color", COLOR_GOLD_LIGHT)
        button.add_theme_color_override("font_focus_color", COLOR_TEXT)

# -------------------------------------------------------------------- cards

func _rebuild_cards(locale: String) -> void:
        for child in grid.get_children():
                child.queue_free()
        grid.columns = 1 if get_viewport_rect().size.x < 340.0 else 2

        var file := FileAccess.open("res://data/game_modes.json", FileAccess.READ)
        if file != null:
                var parsed: Variant = JSON.parse_string(file.get_as_text())
                if parsed is Dictionary:
                        var modes: Array = parsed.get("modes", [])
                        for mode in modes:
                                if mode is Dictionary and str(mode.get("status", "")) == "coming_soon":
                                        grid.add_child(_mode_card(mode, locale))
        grid.add_child(_more_modes_card(locale))


func _mode_card(mode: Dictionary, locale: String) -> Control:
        var rtl := locale == "ar"
        var titles: Dictionary = mode.get("title", {})
        var subtitles: Dictionary = mode.get("subtitle", {})
        var title_text := str(titles.get(locale, titles.get("en", "GAME MODE")))
        var subtitle_text := str(subtitles.get(locale, subtitles.get("en", "")))

        var is_quick_match := str(mode.get("id", "")) == "friendly"
        var panel: Control
        if is_quick_match:
                var action := Button.new()
                action.pressed.connect(_open_quick_match)
                var normal := StyleBoxFlat.new()
                normal.bg_color = Color("#101820")
                normal.border_color = Color("#6D5928")
                normal.set_border_width_all(1)
                normal.set_corner_radius_all(14)
                normal.content_margin_left = 12
                normal.content_margin_right = 12
                normal.content_margin_top = 12
                normal.content_margin_bottom = 12
                var hover := normal.duplicate() as StyleBoxFlat
                hover.bg_color = Color("#192630")
                hover.border_color = COLOR_GOLD
                action.add_theme_stylebox_override("normal", normal)
                action.add_theme_stylebox_override("hover", hover)
                action.add_theme_stylebox_override("pressed", normal)
                action.add_theme_stylebox_override("focus", hover)
                panel = action
        else:
                var card := PanelContainer.new()
                var style := StyleBoxFlat.new()
                style.bg_color = Color("#101820")
                style.border_color = Color("#34414A")
                style.set_border_width_all(1)
                style.set_corner_radius_all(14)
                style.content_margin_left = 12
                style.content_margin_right = 12
                style.content_margin_top = 12
                style.content_margin_bottom = 12
                card.add_theme_stylebox_override("panel", style)
                panel = card

        panel.custom_minimum_size = Vector2(0, 142)
        panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

        var stack := VBoxContainer.new()
        stack.alignment = BoxContainer.ALIGNMENT_CENTER
        stack.add_theme_constant_override("separation", 7)
        stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
        panel.add_child(stack)
        if is_quick_match:
                # A Button is not a container: the text has to be stretched over it by hand.
                stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 12)

        var title := _label(title_text, 15, COLOR_TEXT, false)
        title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        title.add_theme_font_override("font", Plus90Theme.font_display())
        stack.add_child(title)

        var subtitle := _label(subtitle_text, 10, COLOR_MUTED)
        subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        subtitle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        stack.add_child(subtitle)

        var status_text := ("اختار الفرق" if rtl else "SELECT TEAMS") if is_quick_match else ("قريباً" if rtl else "COMING SOON")
        var status := _label(status_text, 10, COLOR_GOLD_LIGHT, false)
        status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        stack.add_child(status)
        return panel


func _open_quick_match() -> void:
        get_tree().change_scene_to_file("res://scenes/quick_match.tscn")


func _more_modes_card(locale: String) -> Control:
        var panel := PanelContainer.new()
        panel.custom_minimum_size = Vector2(0, 142)
        panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

        var style := StyleBoxFlat.new()
        style.bg_color = Color("#0B1116")
        style.border_color = Color("#303A42")
        style.set_border_width_all(1)
        style.set_corner_radius_all(14)
        style.set_border_width_all(1)
        panel.add_theme_stylebox_override("panel", style)

        var stack := VBoxContainer.new()
        stack.alignment = BoxContainer.ALIGNMENT_CENTER
        stack.add_theme_constant_override("separation", 7)
        stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
        panel.add_child(stack)

        var title := _label("أطوار أكتر" if locale == "ar" else "MORE MODES", 14, COLOR_TEXT, false)
        title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        title.add_theme_font_override("font", Plus90Theme.font_display())
        stack.add_child(title)

        var note := _label("قريباً" if locale == "ar" else "COMING SOON", 10, COLOR_GOLD_LIGHT, false)
        note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        stack.add_child(note)
        return panel


# -------------------------------------------------------------------- logout

func _on_logged_out() -> void:
        get_tree().change_scene_to_file.call_deferred(AUTH_SCENE)


# ------------------------------------------------------------------- data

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

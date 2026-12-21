extends Control
## Plus90 auth gate — the game's first scene.
## Email + password against Supabase, then hands over to NEXT_SCENE.
## Returning players are logged in silently and only see the welcome screen.

const NEXT_SCENE := "res://scenes/home_screen.tscn"
const ThemeScript = preload("res://core/theme.gd")

const COLOR_BG := Color("#070B0F")
const COLOR_GOLD := Color("#E2B84B")
const COLOR_GOLD_LIGHT := Color("#F5D678")
const COLOR_GOLD_PRESSED := Color("#C9A23C")
const COLOR_ELEVATED := Color("#1E2A33")
const COLOR_TEXT := Color("#F4F5F2")
const COLOR_MUTED := Color("#9AA8B2")
const COLOR_DANGER := Color("#F58585")
const COLOR_FIELD := Color("#182128")
const COLOR_BORDER := Color("#303A42")
const COLOR_GLASS_EDGE := Color("#4A5864")
const COLOR_PANEL := Color("#111A20")
const COLOR_RULE := Color("#34414A")

const ERROR_TEXT := {
        "invalid_email": "Enter a valid email address.",
        "invalid_username": "Username: 3-20 characters. Spaces are fine.",
        "weak_password": "Password must be at least 8 characters.",
        "username_taken": "That username is already taken.",
        "email_taken": "That email is already registered.",
        "invalid_credentials": "Wrong email or password.",
        "rate_limited": "Too many attempts. Give it a minute.",
        "email_rate_limited": "Too many signups this hour. Try again later.",
        "network": "Can't reach the server. Check your connection.",
        "server_error": "Server hiccup. Try again in a moment.",
}

var form_box: VBoxContainer
var welcome_box: VBoxContainer
var auth_panel: PanelContainer
var auth_center: CenterContainer
var auth_scroll: ScrollContainer
var email_edit: LineEdit
var username_edit: LineEdit
var password_edit: LineEdit
var submit_button: Button
var guest_button: Button
var switch_button: Button
var status_label: Label
var welcome_label: Label
var register_mode := false
var logout_confirm: Plus90YesNoDialog
var _boot_status: Label


func _ready() -> void:
        theme = ThemeScript.build()
        _build_ui()
        resized.connect(_apply_responsive_layout)
        get_viewport().size_changed.connect(_apply_responsive_layout)
        _apply_responsive_layout()
        SupabaseAuth.registered.connect(_on_registered)
        SupabaseAuth.logged_in.connect(_on_logged_in)
        SupabaseAuth.logged_out.connect(_on_logged_out)
        SupabaseAuth.auth_failed.connect(_on_auth_failed)
        # Silent session restore: log in once per device, not once per launch.
        if SupabaseAuth.restore_session():
                _set_form_busy(true)
                _set_status("RESTORING SESSION...")

        # Squad database warm-up state, surfaced like a packaged game's boot loader.
        _mount_boot_status()

        # Keep the screen and all UI perfectly still on entrance.
        # The shared stadium background owns the only continuous zoom motion.


func _build_ui() -> void:
        # Cinematic backdrop: photo + tuned scrim + vignette + slow drift.
        # Mid/bottom lifted to 0.50/0.63: the glass card needs a darker
        # stage behind it to stay readable while the lights bleed through.
        Plus90StadiumBg.mount(self, 0.55, 0.50, 0.63, 0.34)

        # A scrollable auth stage prevents the keyboard from trapping the
        # password field or hiding the primary action on short phones.
        auth_scroll = ScrollContainer.new()
        auth_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        auth_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
        auth_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
        auth_scroll.scroll_deadzone = 8
        auth_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        auth_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
        add_child(auth_scroll)

        auth_center = CenterContainer.new()
        auth_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        auth_scroll.add_child(auth_center)

        var panel := PanelContainer.new()
        # Use the same shared glass material as Home mode cards and HUD
        # surfaces. Keep the auth-specific 0.78 opacity for readable copy
        # over stadium floodlights; the material, edge and elevation stay
        # owned by the design system rather than drifting per screen.
        var panel_style := Plus90Theme.glass_style(0.78, 14, 18)
        panel.add_theme_stylebox_override("panel", panel_style)
        auth_center.add_child(panel)
        auth_panel = panel

        # Glass sheen: a faint top light wash - the frosted cue that alpha
        # alone never delivers. Added before the form so it renders below.
        var sheen_grad := Gradient.new()
        sheen_grad.colors = PackedColorArray([
                Color(1.0, 1.0, 1.0, 0.07),
                Color(1.0, 1.0, 1.0, 0.0),
        ])
        var sheen_tex := GradientTexture2D.new()
        sheen_tex.gradient = sheen_grad
        sheen_tex.fill_from = Vector2(0.0, 0.0)
        sheen_tex.fill_to = Vector2(0.0, 0.6)
        var sheen := TextureRect.new()
        sheen.texture = sheen_tex
        sheen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        sheen.stretch_mode = TextureRect.STRETCH_SCALE
        sheen.mouse_filter = Control.MOUSE_FILTER_IGNORE
        panel.add_child(sheen)

        var margin := MarginContainer.new()
        margin.add_theme_constant_override("margin_left", 18)
        margin.add_theme_constant_override("margin_right", 18)
        margin.add_theme_constant_override("margin_top", 18)
        margin.add_theme_constant_override("margin_bottom", 18)
        panel.add_child(margin)

        var stack := VBoxContainer.new()
        stack.add_theme_constant_override("separation", 12)
        stack.custom_minimum_size = Vector2(0, 0)
        margin.add_child(stack)

        var logo := TextureRect.new()
        logo.texture = load("res://assets/branding/p90_logo.png")
        logo.custom_minimum_size = Vector2(144, 48)
        logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        logo.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
        stack.add_child(logo)

        var rule := ColorRect.new()
        rule.custom_minimum_size.y = 1
        rule.color = COLOR_RULE
        stack.add_child(rule)

        form_box = VBoxContainer.new()
        form_box.add_theme_constant_override("separation", 10)
        stack.add_child(form_box)
        form_box.add_child(_label("SIGN IN TO SYNC YOUR COLLECTION", 10, COLOR_GOLD))
        email_edit = _field("EMAIL")
        email_edit.focus_entered.connect(_ensure_field_visible.bind(email_edit))
        form_box.add_child(email_edit)
        username_edit = _field("USERNAME")
        username_edit.focus_entered.connect(_ensure_field_visible.bind(username_edit))
        username_edit.visible = false
        form_box.add_child(username_edit)
        password_edit = _field("PASSWORD")
        password_edit.focus_entered.connect(_ensure_field_visible.bind(password_edit))
        password_edit.secret = true
        password_edit.text_submitted.connect(func(_text: String) -> void: _on_submit())
        form_box.add_child(password_edit)
        submit_button = _action("LOG IN", true)
        submit_button.pressed.connect(_on_submit)
        form_box.add_child(submit_button)
        # Quick Match and the match engine are fully offline, so they never need
        # an account. Guests skip straight to Home; signing in only adds the
        # synced XP / coins profile.
        guest_button = _action("PLAY AS GUEST", false)
        guest_button.pressed.connect(_go_next)
        form_box.add_child(guest_button)
        switch_button = Button.new()
        switch_button.flat = true
        switch_button.text = "NO ACCOUNT? CREATE ONE"
        switch_button.pressed.connect(_toggle_mode)
        switch_button.add_theme_font_size_override("font_size", 12)
        switch_button.add_theme_color_override("font_color", COLOR_MUTED)
        switch_button.add_theme_color_override("font_hover_color", COLOR_GOLD)
        form_box.add_child(switch_button)
        status_label = _label("", 11, COLOR_MUTED)
        status_label.custom_minimum_size.y = 30
        status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        form_box.add_child(status_label)

        welcome_box = VBoxContainer.new()
        welcome_box.add_theme_constant_override("separation", 12)
        welcome_box.visible = false
        stack.add_child(welcome_box)
        welcome_box.add_child(_label("WELCOME BACK", 10, COLOR_GOLD))
        welcome_label = _label("", 26, COLOR_TEXT)
        welcome_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        welcome_box.add_child(welcome_label)
        var continue_button := _action("CONTINUE", true)
        continue_button.pressed.connect(_go_next)
        welcome_box.add_child(continue_button)
        var logout_button := _action("LOG OUT", false)
        logout_button.pressed.connect(_show_logout_confirmation)
        welcome_box.add_child(logout_button)

        logout_confirm = Plus90YesNoDialog.new()
        logout_confirm.yes_selected.connect(SupabaseAuth.logout)
        add_child(logout_confirm)
        logout_confirm.configure("LOG OUT", "Are you sure you want to log out?", "YES", "NO")


func _apply_responsive_layout() -> void:
        ## Keep the auth surface legible on phones and deliberately capped on tablets.
        ## Safe-area insets protect the card from camera cutouts and gesture bars.
        if auth_center == null or auth_panel == null:
                return
        var viewport_size := get_viewport_rect().size
        auth_panel.custom_minimum_size.x = minf(maxf(0.0, viewport_size.x - 32.0), 440.0)
        var safe := DisplayServer.get_display_safe_area()
        var window := get_window()
        var scale_factor := 1.0
        if window != null and window.content_scale_factor > 0.0:
                scale_factor = window.content_scale_factor
        var safe_top := float(maxi(0, safe.position.y)) / scale_factor
        var window_height := DisplayServer.window_get_size().y
        var safe_bottom := float(maxi(0, window_height - safe.end.y)) / scale_factor
        auth_scroll.offset_left = 12.0
        auth_scroll.offset_right = -12.0
        auth_scroll.offset_top = 12.0 + safe_top
        auth_scroll.offset_bottom = -(12.0 + safe_bottom)
        # Keep the card centered when there's room; if the keyboard reduces
        # the viewport, its natural height becomes scrollable instead.
        auth_center.custom_minimum_size = Vector2(0.0, maxf(0.0, auth_scroll.size.y))


# ------------------------------------------------------------------ UI state

func _ensure_field_visible(field: Control) -> void:
        # Defer until the virtual keyboard and focus layout have settled.
        if is_instance_valid(auth_scroll) and is_instance_valid(field):
                auth_scroll.call_deferred("ensure_control_visible", field)


func _toggle_mode() -> void:
        register_mode = not register_mode
        _apply_mode()


func _apply_mode() -> void:
        username_edit.visible = register_mode
        submit_button.text = "CREATE ACCOUNT" if register_mode else "LOG IN"
        switch_button.text = "ALREADY REGISTERED? LOG IN" if register_mode \
                else "NO ACCOUNT? CREATE ONE"


func _set_form_busy(busy: bool) -> void:
        ## Lock both entry buttons while a login / restore request is in flight,
        ## so a guest tap can't race a session that is about to arrive.
        submit_button.disabled = busy
        guest_button.disabled = busy


func _set_status(text: String) -> void:
        status_label.add_theme_color_override("font_color", COLOR_MUTED)
        status_label.text = text


# ------------------------------------------------------------------ handlers

func _on_submit() -> void:
        if SupabaseAuth.is_busy():
                return
        _set_form_busy(true)
        _set_status("CREATING ACCOUNT..." if register_mode else "CONNECTING...")
        if register_mode:
                SupabaseAuth.register(email_edit.text, password_edit.text, username_edit.text)
        else:
                SupabaseAuth.login(email_edit.text, password_edit.text)


func _on_auth_failed(code: String) -> void:
        _set_form_busy(false)
        status_label.add_theme_color_override("font_color", COLOR_DANGER)
        status_label.text = ERROR_TEXT.get(code, ERROR_TEXT["server_error"])
        _error_feedback()


func _on_registered(_user: Dictionary) -> void:
        # Signup succeeded but email confirmation is ON in the dashboard settings.
        _set_form_busy(false)
        register_mode = false
        _apply_mode()
        password_edit.text = ""
        status_label.add_theme_color_override("font_color", COLOR_GOLD)
        status_label.text = "ACCOUNT CREATED. CONFIRM IT FROM YOUR EMAIL, THEN LOG IN."


func _on_logged_in(_user: Dictionary) -> void:
        form_box.visible = false
        welcome_box.visible = true
        welcome_label.text = SupabaseAuth.get_username().to_upper()


func _on_logged_out() -> void:
        _set_form_busy(false)
        password_edit.text = ""
        form_box.visible = true
        welcome_box.visible = false


func _show_logout_confirmation() -> void:
        logout_confirm.configure("LOG OUT", "Are you sure you want to log out?", "YES", "NO")
        logout_confirm.popup_centered()


func _go_next() -> void:
        get_tree().change_scene_to_file.call_deferred(NEXT_SCENE)


func _error_feedback() -> void:
        ## Keep the form still; color + focus communicate the error without
        ## a positional shake that can feel noisy or trigger motion sensitivity.
        if status_label == null:
                return
        status_label.modulate.a = 0.65
        var tw := create_tween()
        tw.tween_property(status_label, "modulate:a", 1.0, 0.24) \
                .set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
        if password_edit != null and not password_edit.text.is_empty():
                password_edit.grab_focus()


# -------------------------------------------------------------------- pieces

func _label(value: String, size: int, color: Color) -> Label:
        var label := Label.new()
        label.text = value
        label.add_theme_font_size_override("font_size", size)
        label.add_theme_color_override("font_color", color)
        label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        return label


func _field(placeholder: String) -> LineEdit:
        var edit := LineEdit.new()
        edit.placeholder_text = placeholder
        edit.custom_minimum_size = Vector2(0, 50)
        edit.add_theme_font_size_override("font_size", 16)
        edit.add_theme_color_override("font_color", COLOR_TEXT)
        edit.add_theme_color_override("font_placeholder_color", COLOR_MUTED)
        var style := StyleBoxFlat.new()
        style.bg_color = COLOR_FIELD
        style.border_color = COLOR_BORDER
        style.set_border_width_all(1)
        style.set_corner_radius_all(10)
        style.content_margin_left = 14
        style.content_margin_right = 14
        style.content_margin_top = 4
        style.content_margin_bottom = 4
        edit.add_theme_stylebox_override("normal", style)
        var focus: StyleBoxFlat = style.duplicate()
        focus.border_color = COLOR_GOLD
        focus.set_border_width_all(2)
        edit.add_theme_stylebox_override("focus", focus)
        return edit


func _action(caption: String, primary: bool) -> Button:
        var button := Button.new()
        button.text = caption
        button.custom_minimum_size = Vector2(0, 50)
        var style := StyleBoxFlat.new()
        style.bg_color = COLOR_GOLD if primary else COLOR_FIELD
        style.border_color = COLOR_GOLD if primary else COLOR_BORDER
        style.set_border_width_all(1)
        style.set_corner_radius_all(8)
        if primary:
                Plus90Theme.apply_shadow(style, 10, 0.35)
        var hover: StyleBoxFlat = style.duplicate()
        hover.border_color = COLOR_GOLD_LIGHT if primary else COLOR_GOLD
        var pressed: StyleBoxFlat = style.duplicate()
        pressed.bg_color = COLOR_GOLD_PRESSED if primary else COLOR_ELEVATED
        button.add_theme_stylebox_override("normal", style)
        button.add_theme_stylebox_override("hover", hover)
        button.add_theme_stylebox_override("pressed", pressed)
        button.add_theme_font_override("font", Plus90Theme.font_display())
        button.add_theme_font_size_override("font_size", 16)
        button.add_theme_color_override("font_color", COLOR_BG if primary else COLOR_TEXT)
        button.add_theme_color_override("font_hover_color", COLOR_BG if primary else COLOR_GOLD)
        button.add_theme_color_override("font_pressed_color", COLOR_BG if primary else COLOR_TEXT)
        return button


## Squad database warm-up indicator: shown from boot until the gz dataset has
## been decompressed and indexed on the background thread.
func _mount_boot_status() -> void:
        if DataManager.players_loaded:
                return
        _boot_status = Label.new()
        _boot_status.text = "PREPARING PLAYER DATABASE…"
        _boot_status.add_theme_font_override("font", Plus90Theme.font_display())
        _boot_status.add_theme_font_size_override("font_size", 11)
        _boot_status.add_theme_color_override("font_color", COLOR_MUTED)
        _boot_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        _boot_status.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
        _boot_status.offset_top = -44
        _boot_status.offset_bottom = -30
        add_child(_boot_status)
        DataManager.players_ready.connect(_on_players_ready)
        DataManager.players_failed.connect(_on_players_failed)

func _on_players_ready() -> void:
        if _boot_status != null:
                _boot_status.queue_free()
                _boot_status = null

func _on_players_failed(_reason: String) -> void:
        if _boot_status != null:
                _boot_status.text = "PLAYER DATABASE OFFLINE"
                _boot_status.modulate = COLOR_DANGER

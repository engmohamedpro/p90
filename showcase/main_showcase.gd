extends Control

const LocalizationScript = preload("res://core/localization.gd")
const ThemeScript = preload("res://core/theme.gd")
const PlayerCardScript = preload("res://components/player_card.gd")

var loc: RefCounted
var language_button: Button
var back_button: Button

const COLOR_BG := Color("#080D11")
const COLOR_PANEL := Color("#111A20")
const COLOR_GOLD := Color("#D8B56A")
const COLOR_TEXT := Color("#F4F5F2")
const COLOR_MUTED := Color("#9AA8B2")

func _ready() -> void:
                loc = LocalizationScript.new()
                theme = ThemeScript.build()
                loc.connect("locale_changed", Callable(self, "_refresh"))

                # Cinematic backdrop: pitch glows behind the featured card.
                Plus90StadiumBg.mount(self, 0.58, 0.32, 0.52, 0.30)

                var scroll := ScrollContainer.new()
                # Hide scrollbar visuals without disabling the scroll viewport.
                # ScrollContainer keeps native touch-drag scrolling over its content.
                scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
                scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
                scroll.scroll_deadzone = 8
                scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
                scroll.offset_left = 20
                scroll.offset_right = -20
                scroll.offset_top = 12 + _safe_top()
                scroll.offset_bottom = -(12 + _safe_bottom())
                add_child(scroll)

                var content := VBoxContainer.new()
                content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
                content.add_theme_constant_override("separation", 15)
                scroll.add_child(content)

                var header := HBoxContainer.new()
                header.alignment = BoxContainer.ALIGNMENT_CENTER
                header.add_theme_constant_override("separation", 10)
                content.add_child(header)

                var logo := TextureRect.new()
                logo.texture = load("res://assets/branding/p90_logo.png")
                logo.custom_minimum_size = Vector2(96, 32)
                logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
                logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
                logo.size_flags_vertical = Control.SIZE_SHRINK_CENTER
                header.add_child(logo)

                var brand_stack := VBoxContainer.new()
                brand_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
                brand_stack.add_theme_constant_override("separation", 0)
                header.add_child(brand_stack)

                brand_stack.add_child(_label("FOOTBALL TACTICS & PACKS", 10, COLOR_MUTED))

                back_button = Button.new()
                back_button.custom_minimum_size = Vector2(72, 48)
                back_button.pressed.connect(_go_home)
                header.add_child(back_button)

                language_button = Button.new()
                language_button.custom_minimum_size = Vector2(56, 48)
                language_button.pressed.connect(_toggle_language)
                header.add_child(language_button)

                var top_rule := ColorRect.new()
                top_rule.custom_minimum_size.y = 1
                top_rule.color = Color("#34414A")
                content.add_child(top_rule)

                content.add_child(_label("PLAYER COLLECTION  /  01", 10, COLOR_GOLD))
                var headline := _label("BUILT FOR\nTHE BIG MOMENTS.", 34, COLOR_TEXT)
                headline.add_theme_font_size_override("font_size", 34)
                headline.add_theme_color_override("font_color", COLOR_TEXT)
                content.add_child(headline)
                content.add_child(_label("Discover elite talent. Build your squad. Own the final minute.", 14, COLOR_MUTED))

                var section_row := HBoxContainer.new()
                section_row.alignment = BoxContainer.ALIGNMENT_CENTER
                content.add_child(section_row)
                var featured := _label("FEATURED PLAYER", 11, COLOR_TEXT)
                featured.size_flags_horizontal = Control.SIZE_EXPAND_FILL
                section_row.add_child(featured)
                section_row.add_child(_label("01 / 09", 10, COLOR_GOLD))

                var card_stage := CenterContainer.new()
                card_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
                content.add_child(card_stage)
                var player_card := PlayerCardScript.new()
                player_card.player_name = "A. STRIKER"
                player_card.rating = 91
                player_card.player_position = "ST"
                player_card.rarity = "ELITE"
                card_stage.add_child(player_card)

                var item_note := PanelContainer.new()
                var note_style := Plus90Theme.glass_style(0.88, 12, 12)
                note_style.shadow_size = 8
                note_style.shadow_color.a = 0.3
                item_note.add_theme_stylebox_override("panel", note_style)
                content.add_child(item_note)

                var note_row := HBoxContainer.new()
                note_row.alignment = BoxContainer.ALIGNMENT_CENTER
                item_note.add_child(note_row)
                var note_copy := VBoxContainer.new()
                note_copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
                note_copy.add_child(_label("ELITE ITEM", 12, COLOR_TEXT))
                note_copy.add_child(_label("A rare addition to your starting XI.", 10, COLOR_MUTED))
                note_row.add_child(note_copy)
                var status := _label("AVAILABLE", 10, COLOR_GOLD)
                note_row.add_child(status)

                var actions := HBoxContainer.new()
                actions.add_theme_constant_override("separation", 9)
                content.add_child(actions)
                _add_action(actions, "VIEW PLAYER", true)
                _add_action(actions, "MY SQUAD", false)

                var footer := _label("P90  •  EVERY MATCH HAS A STORY", 10, COLOR_MUTED)
                footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
                content.add_child(footer)

                _refresh(str(loc.get("locale")))

func _safe_top() -> float:
                var window := get_window()
                if window == null or window.content_scale_factor <= 0.0:
                        return 0.0
                return float(maxi(0, DisplayServer.get_display_safe_area().position.y)) / window.content_scale_factor

func _safe_bottom() -> float:
                var window := get_window()
                if window == null or window.content_scale_factor <= 0.0:
                        return 0.0
                var safe := DisplayServer.get_display_safe_area()
                var bottom_px := DisplayServer.window_get_size().y - safe.end.y
                return float(maxi(0, bottom_px)) / window.content_scale_factor

func _tr(key: String) -> String:
                return str(loc.call("translate_key", key))

func _toggle_language() -> void:
                loc.call("toggle")

func _go_home() -> void:
                get_tree().change_scene_to_file.call_deferred("res://scenes/home_screen.tscn")

func _label(value: String, size: int, color: Color) -> Label:
                var label := Label.new()
                label.text = value
                label.add_theme_font_size_override("font_size", size)
                label.add_theme_color_override("font_color", color)
                label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
                return label

func _add_action(parent: HBoxContainer, caption: String, primary: bool) -> void:
                var button := Button.new()
                button.text = caption
                button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
                button.custom_minimum_size.y = 50
                var style := StyleBoxFlat.new()
                style.bg_color = COLOR_GOLD if primary else COLOR_PANEL
                style.border_color = COLOR_GOLD if primary else Color("#34414A")
                style.set_border_width_all(1)
                style.set_corner_radius_all(8)
                if primary:
                        Plus90Theme.apply_shadow(style, 10, 0.35)
                button.add_theme_stylebox_override("normal", style)
                var pressed: StyleBoxFlat = style.duplicate()
                pressed.bg_color = Color("#C9A23C") if primary else Color("#1E2A33")
                button.add_theme_stylebox_override("pressed", pressed)
                button.add_theme_font_override("font", ThemeScript.font_display())
                button.add_theme_font_size_override("font_size", 16)
                button.add_theme_color_override("font_color", COLOR_BG if primary else COLOR_TEXT)
                button.add_theme_color_override("font_hover_color", COLOR_BG if primary else COLOR_GOLD)
                parent.add_child(button)

func _refresh(locale: String) -> void:
                language_button.text = "EN" if locale == "ar" else "ع"
                back_button.text = "رجوع" if locale == "ar" else "BACK"
                layout_direction = Control.LAYOUT_DIRECTION_RTL if locale == "ar" else Control.LAYOUT_DIRECTION_LTR

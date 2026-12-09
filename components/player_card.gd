extends PanelContainer
class_name Plus90PlayerCard

@export var player_name: String = "A. STRIKER"
@export_range(1, 99) var rating: int = 91
@export var player_position: String = "ST"
@export var rarity: String = "ELITE"

const GOLD := Color("#D8B56A")
const GOLD_DARK := Color("#80653A")
const INK := Color("#0A1015")
const PANEL := Color("#111B22")
const MUTED := Color("#9AA8B2")
const WHITE := Color("#F4F5F2")

func _ready() -> void:
        # Keep the collectible card inside the usable width on compact
        # portrait devices; preserve the original 260dp presentation elsewhere.
        var available_width := maxf(208.0, get_viewport_rect().size.x - 56.0)
        custom_minimum_size = Vector2(minf(260.0, available_width), 400.0)
        size_flags_horizontal = Control.SIZE_SHRINK_CENTER
        var frame := StyleBoxFlat.new()
        frame.bg_color = INK
        frame.border_color = GOLD_DARK if rarity == "ELITE" else Color("#65727B")
        frame.set_border_width_all(2)
        frame.set_corner_radius_all(8)
        Plus90Theme.apply_shadow(frame, 14, 0.5)
        frame.content_margin_left = 12
        frame.content_margin_right = 12
        frame.content_margin_top = 12
        frame.content_margin_bottom = 12
        add_theme_stylebox_override("panel", frame)

        var stack := VBoxContainer.new()
        stack.add_theme_constant_override("separation", 7)
        add_child(stack)

        var eyebrow := Label.new()
        eyebrow.text = "P90  /  PLAYER ITEM"
        eyebrow.add_theme_font_size_override("font_size", 10)
        eyebrow.add_theme_color_override("font_color", MUTED)
        eyebrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        stack.add_child(eyebrow)

        var art_panel := PanelContainer.new()
        art_panel.custom_minimum_size = Vector2(0, 232)
        var art_style := StyleBoxFlat.new()
        art_style.bg_color = PANEL
        art_style.border_color = Color("#293943")
        art_style.set_border_width_all(1)
        art_style.set_corner_radius_all(6)
        Plus90Theme.apply_shadow(art_style, 8, 0.3)
        art_panel.add_theme_stylebox_override("panel", art_style)
        stack.add_child(art_panel)

        var art := Control.new()
        art.custom_minimum_size = Vector2(0, 232)
        art_panel.add_child(art)

        # Brushed carbon texture behind the player art: the flat PANEL
        # fill was the cheapest-looking surface on the card.
        var texture_layer := TextureRect.new()
        texture_layer.texture = load("res://assets/player_cards/card_texture.webp")
        texture_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        texture_layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        texture_layer.stretch_mode = TextureRect.STRETCH_SCALE
        texture_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
        art.add_child(texture_layer)

        var accent := ColorRect.new()
        accent.color = Color(0.85, 0.68, 0.39, 0.12)
        accent.position = Vector2(art.custom_minimum_size.x * 0.5, 0)
        accent.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        art.add_child(accent)

        var portrait := TextureRect.new()
        portrait.texture = load("res://assets/branding/player.svg")
        portrait.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        portrait.offset_left = 18
        portrait.offset_right = -18
        portrait.offset_top = 16
        portrait.offset_bottom = -4
        portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
        art.add_child(portrait)

        var rating_label := Label.new()
        rating_label.text = str(rating)
        rating_label.position = Vector2(10, 8)
        rating_label.add_theme_font_size_override("font_size", 44)
        rating_label.add_theme_font_override("font", Plus90Theme.font_display())
        rating_label.add_theme_color_override("font_color", GOLD)
        art.add_child(rating_label)

        var position_label := Label.new()
        position_label.text = player_position
        position_label.position = Vector2(12, 52)
        position_label.add_theme_font_size_override("font_size", 13)
        position_label.add_theme_color_override("font_color", WHITE)
        art.add_child(position_label)

        var rarity_label := Label.new()
        rarity_label.text = rarity.to_upper()
        rarity_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
        rarity_label.offset_left = -64
        rarity_label.offset_top = 12
        rarity_label.offset_right = -10
        rarity_label.offset_bottom = 32
        rarity_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
        rarity_label.add_theme_font_size_override("font_size", 10)
        rarity_label.add_theme_color_override("font_color", GOLD)
        art.add_child(rarity_label)

        var name_label := Label.new()
        name_label.text = player_name.to_upper()
        name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        name_label.add_theme_font_size_override("font_size", 20)
        name_label.add_theme_font_override("font", Plus90Theme.font_display())
        name_label.add_theme_color_override("font_color", WHITE)
        stack.add_child(name_label)

        var divider := ColorRect.new()
        divider.custom_minimum_size.y = 1
        divider.color = GOLD_DARK
        stack.add_child(divider)

        var stats := GridContainer.new()
        stats.columns = 3
        stats.add_theme_constant_override("h_separation", 4)
        stats.add_theme_constant_override("v_separation", 5)
        stack.add_child(stats)
        _add_stat(stats, "PAC", 92)
        _add_stat(stats, "SHO", 89)
        _add_stat(stats, "PAS", 84)
        _add_stat(stats, "DRI", 91)
        _add_stat(stats, "DEF", 42)
        _add_stat(stats, "PHY", 78)

        var footer := Label.new()
        footer.text = "ULTIMATE SQUAD  •  SEASON ITEM"
        footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        footer.add_theme_font_size_override("font_size", 10)
        footer.add_theme_color_override("font_color", MUTED)
        stack.add_child(footer)

func _add_stat(parent: GridContainer, abbreviation: String, value: int) -> void:
        var cell := HBoxContainer.new()
        cell.alignment = BoxContainer.ALIGNMENT_CENTER
        cell.add_theme_constant_override("separation", 4)
        parent.add_child(cell)
        var value_label := Label.new()
        value_label.text = str(value)
        value_label.add_theme_font_size_override("font_size", 14)
        value_label.add_theme_color_override("font_color", WHITE)
        cell.add_child(value_label)
        var key_label := Label.new()
        key_label.text = abbreviation
        key_label.add_theme_font_size_override("font_size", 10)
        key_label.add_theme_color_override("font_color", MUTED)
        cell.add_child(key_label)

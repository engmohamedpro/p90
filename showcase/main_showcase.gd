extends Control

const LocalizationScript = preload("res://core/localization.gd")
const ThemeScript = preload("res://core/theme.gd")
const PlayerCardScript = preload("res://components/player_card.gd")

var loc: Node
var language_button: Button

func _ready() -> void:
	loc = LocalizationScript.new()
	theme = ThemeScript.build()
	loc.connect("locale_changed", Callable(self, "_refresh"))

	var background := TextureRect.new()
	background.texture = load("res://assets/backgrounds/stadium.svg")
	background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	background.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.03, 0.04, 0.82)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 22
	scroll.offset_right = -22
	scroll.offset_top = 22
	scroll.offset_bottom = -22
	add_child(scroll)

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 18)
	scroll.add_child(content)

	var header := HBoxContainer.new()
	content.add_child(header)

	var logo := TextureRect.new()
	logo.texture = load("res://assets/branding/plus90.svg")
	logo.custom_minimum_size = Vector2(64, 64)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	header.add_child(logo)

	var brand := Label.new()
	brand.text = "PLUS90  /  UI FOUNDATION"
	brand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand.add_theme_color_override("font_color", Color("#E2B84B"))
	header.add_child(brand)

	language_button = Button.new()
	language_button.custom_minimum_size = Vector2(110, 52)
	language_button.pressed.connect(_toggle_language)
	header.add_child(language_button)

	content.add_child(_label(_tr("title"), 30, Color("#F4F6F7")))
	content.add_child(_label(_tr("subtitle"), 18, Color("#AAB4BC")))
	content.add_child(_label(_tr("buttons"), 16, Color("#E2B84B")))

	var button_row := HBoxContainer.new()
	button_row.add_theme_constant_override("separation", 8)
	content.add_child(button_row)
	_add_button(button_row, "Primary", Color("#19C784"))
	_add_button(button_row, "Secondary", Color("#182128"))
	_add_button(button_row, "Premium", Color("#947126"))

	content.add_child(_label(_tr("card"), 16, Color("#E2B84B")))
	var player_card := PlayerCardScript.new()
	content.add_child(player_card)

	content.add_child(_label("ART DIRECTION", 16, Color("#E2B84B")))
	var premium_art := TextureRect.new()
	premium_art.texture = load("res://assets/backgrounds/premium.svg")
	premium_art.custom_minimum_size.y = 190
	premium_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	premium_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	content.add_child(premium_art)

	_refresh(str(loc.get("locale")))

func _tr(key: String) -> String:
	return str(loc.call("translate_key", key))

func _toggle_language() -> void:
	loc.call("toggle")

func _label(value: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label

func _add_button(parent: HBoxContainer, caption: String, fill: Color) -> void:
	var button := Button.new()
	button.text = caption
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size.y = 52
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = Color("#59656D")
	style.set_border_width_all(1)
	style.set_corner_radius_all(12)
	button.add_theme_stylebox_override("normal", style)
	parent.add_child(button)

func _refresh(locale: String) -> void:
	language_button.text = _tr("language")
	layout_direction = Control.LAYOUT_DIRECTION_RTL if locale == "ar" else Control.LAYOUT_DIRECTION_LTR

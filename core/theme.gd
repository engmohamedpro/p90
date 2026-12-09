extends RefCounted
class_name Plus90Theme
## P90 design system: dark carbon + gold, angular slanted panels,
## Rajdhani display type with a bundled Arabic fallback so every label
## renders identically on every device (no reliance on OS fonts).

const C := {
        "void": Color("#070B0F"),
        "primary": Color("#101920"),
        "surface": Color("#17222B"),
        "elevated": Color("#1E2A33"),
        "border": Color("#2C3944"),
        "gold": Color("#E2B84B"),
        "gold_light": Color("#F5D678"),
        "gold_dark": Color("#947126"),
        "gold_deep": Color("#8F6B1E"),
        "xp_track": Color("#1A232B"),
        "silver": Color("#C4CDD3"),
        "green": Color("#19C784"),
        "text": Color("#F4F6F7"),
        "secondary": Color("#AAB4BC"),
        "muted": Color("#74818A"),
}

## Motion tokens: one timing language for the whole game.
## Hover feels instant (fast), entrances ease out (slow),
## card grids arrive on a stagger.
const MOTION := {
        "fast": 0.14,
        "base": 0.22,
        "slow": 0.42,
        "stagger": 0.045,
}

## Shared type scale (Godot design units, tuned for portrait mobile).
const TYPE := {
        "caption": 11,
        "secondary": 12,
        "body": 14,
        "body_emphasis": 16,
        "title": 22,
        "display": 28,
}

## Glass surfaces: dark enough for readable text over stadium photography.
const GLASS := {
        "card_alpha": 0.84,
        "panel_alpha": 0.88,
        "edge_alpha": 0.72,
        "radius": 14,
}

const FONT_DISPLAY_PATH := "res://assets/fonts/Rajdhani-Bold.ttf"
const FONT_TEXT_PATH := "res://assets/fonts/Rajdhani-SemiBold.ttf"
const FONT_ARABIC_PATH := "res://assets/fonts/NotoSansArabic.ttf"

static var _display_font: FontVariation
static var _text_font: FontVariation


static func font_display() -> FontVariation:
        ## Rajdhani Bold; Arabic glyphs fall back to Noto Sans Arabic (emboldened).
        if _display_font == null:
                _display_font = _chain(FONT_DISPLAY_PATH, 0.55)
        return _display_font


static func font_text() -> FontVariation:
        ## Rajdhani SemiBold; Arabic glyphs fall back to Noto Sans Arabic.
        if _text_font == null:
                _text_font = _chain(FONT_TEXT_PATH, 0.35)
        return _text_font


static func _chain(latin_path: String, arabic_embolden: float) -> FontVariation:
        var latin := load(latin_path) as Font
        var arabic := FontVariation.new()
        arabic.base_font = load(FONT_ARABIC_PATH) as Font
        # Godot 4.7 has no Dictionary variation coordinates on FontVariation;
        # synthetic embolden gives the Arabic fallback matching visual weight.
        arabic.variation_embolden = arabic_embolden
        var chain := FontVariation.new()
        chain.base_font = latin
        chain.fallbacks = [arabic]
        return chain


static func build() -> Theme:
        var t := Theme.new()
        t.default_font = font_text()
        t.default_font_size = 16
        t.set_color("font_color", "Label", C.text)
        t.set_color("font_color", "Button", C.text)
        t.set_color("font_hover_color", "Button", C.gold)
        t.set_color("font_pressed_color", "Button", C.gold)
        t.set_stylebox("normal", "Button", _box(C.surface, C.border))
        t.set_stylebox("hover", "Button", _box(C.elevated, C.gold))
        t.set_stylebox("pressed", "Button", _box(C.primary, C.gold))
        # Visible keyboard/controller focus; don't rely on hover for access.
        var focus := _box(C.surface, C.gold_light)
        focus.set_border_width_all(2)
        t.set_stylebox("focus", "Button", focus)
        return t


static func apply_shadow(s: StyleBoxFlat, size := 8.0, alpha := 0.35) -> StyleBoxFlat:
        ## Elevation token: one call, consistent depth everywhere.
        s.shadow_color = Color(0.0, 0.0, 0.0, alpha)
        s.shadow_size = size
        s.shadow_offset = Vector2(0.0, size * 0.4)
        return s


static func _box(bg: Color, border: Color) -> StyleBoxFlat:
        var s := StyleBoxFlat.new()
        s.bg_color = bg
        s.border_color = border
        s.set_border_width_all(1)
        s.set_corner_radius_all(12)
        apply_shadow(s, 8)
        s.content_margin_left = 14
        s.content_margin_right = 14
        s.content_margin_top = 9
        s.content_margin_bottom = 9
        return s


static func glass_style(alpha := 0.86, radius := 14, padding := 12) -> StyleBoxFlat:
        ## Shared frosted-carbon surface for HUD panels, cards and overlays.
        ## Keep content contrast independent from the photo behind it.
        var s := StyleBoxFlat.new()
        s.bg_color = Color(C.primary.r, C.primary.g, C.primary.b, alpha)
        s.border_color = Color(0.29, 0.35, 0.40, GLASS["edge_alpha"])
        s.set_border_width_all(1)
        s.set_corner_radius_all(radius)
        s.content_margin_left = padding
        s.content_margin_right = padding
        s.content_margin_top = padding
        s.content_margin_bottom = padding
        apply_shadow(s, 12, 0.34)
        return s

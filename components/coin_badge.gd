extends HBoxContainer
class_name Plus90CoinBadge
## Gold coin + formatted amount, the currency readout for the home HUD.

const COIN_PATH := "res://assets/branding/coin_emblem.webp"
const COLOR_COUNT := Color("#F5D678")

var count_label: Label


func _init() -> void:
        add_theme_constant_override("separation", 8)
        mouse_filter = Control.MOUSE_FILTER_IGNORE

        var icon := TextureRect.new()
        icon.texture = load(COIN_PATH)
        icon.custom_minimum_size = Vector2(24, 24)
        icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
        add_child(icon)

        count_label = Label.new()
        count_label.add_theme_font_size_override("font_size", 16)
        count_label.add_theme_color_override("font_color", COLOR_COUNT)
        count_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        add_child(count_label)


func set_coins(amount: int) -> void:
        count_label.text = format_compact(amount)


## 980 -> "980", 1,500 -> "1,500", 24,560 -> "24.5K", 1,230,000 -> "1.2M".
static func format_compact(n: int) -> String:
        if n < 0:
                n = 0
        if n >= 1_000_000:
                return "%.1fM" % (float(n) / 1_000_000.0)
        if n >= 100_000:
                return "%dK" % (n / 1000)
        if n >= 10_000:
                return "%.1fK" % (float(n) / 1000.0)
        var s := str(n)
        var out := ""
        var count := 0
        for i in range(s.length() - 1, -1, -1):
                if count > 0 and count % 3 == 0:
                        out = "," + out
                out = s[i] + out
                count += 1
        return out

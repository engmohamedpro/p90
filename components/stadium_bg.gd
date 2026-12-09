extends Control
class_name Plus90StadiumBg
## Cinematic full-bleed stadium backdrop shared by every screen.
## Photo layer + tuned gradient scrim + radial vignette + slow drift.
## The frame is DARK at top and bottom, BRIGHT in the middle (lit stands
## + pitch), so readability comes from per-screen scrim alphas, not from
## one flat shade. Alphas refer to the void color, matching the clear
## color so screen transitions never flash.

const TEXTURE_PATH := "res://assets/backgrounds/stadium_night.webp"
const VOID := Color("#070B0F")  # keep in sync with Plus90Theme.C.void

## Ken Burns whisper: 12s zoom in, 12s zoom out, sine so the loop point
## is invisible. Scale only — no pan, no rotation; it must feel like a
## photograph breathing, not a screensaver.
const DRIFT_SCALE := 1.05
const DRIFT_HALF_CYCLE := 12.0


static func mount(parent: Control, top := 0.55, mid := 0.40,
                bottom := 0.55, vignette := 0.30, drift := true) -> Control:
        ## One line per screen: mounts behind everything already added
        ## AFTER it (children added later still draw on top), so call it
        ## first inside _build_ui()/_ready().
        var bg := Plus90StadiumBg.new()
        bg._top = top
        bg._mid = mid
        bg._bottom = bottom
        bg._vignette = vignette
        bg._drift = drift
        parent.add_child(bg)
        return bg


var _top := 0.55
var _mid := 0.40
var _bottom := 0.55
var _vignette := 0.30
var _drift := true
var _photo: TextureRect


func _ready() -> void:
        set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        mouse_filter = Control.MOUSE_FILTER_IGNORE
        clip_contents = true

        _photo = TextureRect.new()
        _photo.texture = load(TEXTURE_PATH)
        _photo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        _photo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
        _photo.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        _photo.mouse_filter = Control.MOUSE_FILTER_IGNORE
        _photo.resized.connect(_on_photo_resized)
        add_child(_photo)

        _add_scrim(_top, _mid, _bottom)
        _add_vignette(_vignette)

        if _drift:
                _start_drift()


func _on_photo_resized() -> void:
        # Re-center the drift pivot whenever the layout changes.
        _photo.pivot_offset = _photo.size * 0.5


func _add_scrim(top: float, mid: float, bottom: float) -> void:
        ## Vertical readability gradient: strongest where each screen
        ## puts dense text (top HUD / bottom nav), lightest over the pitch.
        var grad := Gradient.new()
        grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
        grad.colors = PackedColorArray([
                Color(VOID.r, VOID.g, VOID.b, top),
                Color(VOID.r, VOID.g, VOID.b, mid),
                Color(VOID.r, VOID.g, VOID.b, bottom),
        ])
        _add_gradient_layer(grad, Vector2(0.0, 0.0), Vector2(0.0, 1.0),
                        GradientTexture2D.FILL_LINEAR)


func _add_vignette(strength: float) -> void:
        ## Radial edge darkening = cinematic depth; center stays bright
        ## so the featured player card pops on the pitch.
        if strength <= 0.0:
                return
        var grad := Gradient.new()
        grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
        grad.colors = PackedColorArray([
                Color(VOID.r, VOID.g, VOID.b, 0.0),
                Color(VOID.r, VOID.g, VOID.b, strength * 0.45),
                Color(VOID.r, VOID.g, VOID.b, strength),
        ])
        # Optical center sits slightly above the geometric center.
        _add_gradient_layer(grad, Vector2(0.5, 0.42), Vector2(0.5, 1.0),
                        GradientTexture2D.FILL_RADIAL)


func _add_gradient_layer(grad: Gradient, from: Vector2, to: Vector2,
                fill: int) -> void:
        var tex := GradientTexture2D.new()
        tex.gradient = grad
        tex.fill = fill
        tex.fill_from = from
        tex.fill_to = to
        var layer := TextureRect.new()
        layer.texture = tex
        layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        layer.stretch_mode = TextureRect.STRETCH_SCALE
        layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
        add_child(layer)


func _start_drift() -> void:
        _photo.pivot_offset = _photo.size * 0.5
        var tw := create_tween()
        tw.set_loops()
        tw.tween_property(_photo, "scale", Vector2(DRIFT_SCALE, DRIFT_SCALE),
                        DRIFT_HALF_CYCLE).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
        tw.tween_property(_photo, "scale", Vector2.ONE,
                        DRIFT_HALF_CYCLE).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

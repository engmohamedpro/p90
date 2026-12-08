extends Control
class_name Plus90XpBar
## Segmented XP progress bar, FIFA/eFootball HUD style.
## Pure rectangle drawing: no textures, no shaders, works on any device.

const COLOR_TRACK := Color("#1A232B")
const COLOR_FILL := Color("#E2B84B")
const COLOR_FILL_TOP := Color("#F5D678")
const COLOR_EDGE := Color("#303A42")

var ratio := 0.0
var maxed := false
var segment_count := 12

var _segments := []


func _init() -> void:
	custom_minimum_size = Vector2(0, 12)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_progress(new_ratio: float, new_maxed: bool) -> void:
	ratio = clampf(new_ratio, 0.0, 1.0)
	maxed = new_maxed
	queue_redraw()


func _draw() -> void:
	var size_x := size.x
	var bar_height := 10.0
	var top := (size.y - bar_height) * 0.5
	var gap := 4.0
	var seg_width := (size_x - gap * (segment_count - 1)) / float(segment_count)
	var fill_span := ratio * float(segment_count)
	for i in segment_count:
		var x := float(i) * (seg_width + gap)
		var rect := Rect2(x, top, seg_width, bar_height)
		var seg_fill := clampf(fill_span - float(i), 0.0, 1.0)
		if maxed:
			seg_fill = 1.0
		draw_rect(rect, COLOR_TRACK)
		draw_rect(Rect2(rect.position, Vector2(rect.size.x, 1.0)), COLOR_EDGE)
		if seg_fill > 0.0:
			var fill_rect := Rect2(rect.position, Vector2(rect.size.x * seg_fill, bar_height))
			draw_rect(fill_rect, COLOR_FILL)
			draw_rect(Rect2(fill_rect.position, Vector2(fill_rect.size.x, 2.0)), COLOR_FILL_TOP)

extends Control
## Visual unit test for the segmented XP bar: render at 7/12 filled, then
## assert (from the saved PNG) that exactly 7 gold segment runs appear.
## 7/12 is chosen because a fresh account shows 0 and a maxed account shows
## 12 — the middle case is the one that proves the partial-fill math.

func _ready() -> void:
	var bar := Plus90XpBar.new()
	bar.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bar)
	bar.set_progress(7.0 / 12.0, false)
	await get_tree().create_timer(0.8).timeout
	var img := get_viewport().get_texture().get_image()
	img.save_png("/home/z/my-project/download/xpbar_test.png")
	print("saved xpbar_test.png ", img.get_size())
	get_tree().quit(0)

extends SceneTree
## Run: godot --headless --path . --script res://tests/touch_gestures.gd   -> GESTURES-PASS
const G := preload("res://scripts/gesture_classifier.gd")
var fails := 0

func chk(name: String, pts: PackedVector2Array, dur: float, want: String) -> void:
	var r: Dictionary = G.classify(pts, dur, 1.0)
	if r["kind"] != want:
		fails += 1; print("FAIL %s: got %s want %s" % [name, r["kind"], want])

func _init() -> void:
	chk("tap", PackedVector2Array([Vector2(500, 300), Vector2(502, 301)]), 0.1, "tap")
	chk("tap-nomove", PackedVector2Array([Vector2(500, 300)]), 0.1, "tap")
	chk("hold", PackedVector2Array([Vector2(500, 300), Vector2(503, 302)]), 0.8, "hold")
	var line := PackedVector2Array()
	for i in 10: line.append(Vector2(500 + i * 14, 400 - i * 12))
	chk("line", line, 0.2, "line")
	var up := PackedVector2Array()   # ^ left to right: rise then fall
	for i in 8: up.append(Vector2(400 + i * 14, 400 - i * 14))
	for i in 8: up.append(Vector2(498 + i * 14, 302 + i * 14))
	chk("tri_up", up, 0.4, "tri_up")
	var dn := PackedVector2Array()
	for i in 8: dn.append(Vector2(400 + i * 14, 300 + i * 14))
	for i in 8: dn.append(Vector2(498 + i * 14, 398 - i * 14))
	chk("tri_down", dn, 0.4, "tri_down")
	var vert := PackedVector2Array()
	for i in 10: vert.append(Vector2(500, 500 - i * 15))
	chk("vertical line", vert, 0.2, "line")
	print("GESTURES-PASS" if fails == 0 else "GESTURES-FAIL")
	quit(0 if fails == 0 else 1)

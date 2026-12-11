extends SceneTree
## Smoke test: boots the real match scene headless for a few seconds of frames
## and verifies that all players spawned, including the ten P90_Character
## bodies on the home outfield.
## Run: godot --headless --path . --script res://tests/match_smoke.gd
## Exit 0 on pass. Last line: MATCH-SMOKE-PASS / MATCH-SMOKE-FAIL.

var _started := false


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	var scene: PackedScene = load("res://scenes/match.tscn")
	if scene == null:
		print("MATCH-SMOKE-FAIL: cannot load match.tscn")
		quit(1)
		return
	var match_node: Node = scene.instantiate()
	root.add_child(match_node)
	var frames := 300
	while frames > 0:
		await process_frame
		frames -= 1
	var fails := 0
	var skels: Array = root.find_children("*", "Skeleton3D", true, false)
	var p90 := 0
	var legacy := 0
	for s: Skeleton3D in skels:
		match s.get_bone_count():
			53:
				p90 += 1
			80:
				legacy += 1
	print("skeletons on the pitch: p90=%d legacy=%d total=%d" % [p90, legacy, skels.size()])
	if p90 < 10:
		print("  expected >= 10 P90 skeletons (home outfield), got %d" % p90)
		fails += 1
	if legacy < 3:
		print("  expected >= 3 legacy skeletons (away, keepers, referee), got %d" % legacy)
		fails += 1
	if skels.size() != 23:
		print("  expected 23 skeletons total, got %d" % skels.size())
		fails += 1
	if fails == 0:
		print("MATCH-SMOKE-PASS")
		quit(0)
	else:
		print("MATCH-SMOKE-FAIL")
		quit(1)

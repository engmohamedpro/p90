extends SceneTree
## Quick Match is player vs computer: with a session armed, the user controls the home side.
## Run: godot --headless --path . --script res://tests/quick_match_pve.gd -> PVE-PASS
func _initialize() -> void:
	var session = get_root().get_node_or_null("MatchSession")
	if session == null:
		print("PVE-SKIP no MatchSession autoload"); quit(0); return
	session.active = true          # armed without picking clubs: the engine falls back to demo data
	var m: Node = (load("res://scenes/match.tscn") as PackedScene).instantiate()
	get_root().add_child(m)
	for f in 5: await process_frame
	var ok: bool = m.play_mode and m.sim.user != null and m.sim.user.enabled and m.sim.user.team == 0
	for f in 120: await process_frame
	ok = ok and m.sim.user.active_id >= 0 and m.sim.players[m.sim.user.active_id].team == 0
	print("PVE-PASS" if ok else "PVE-FAIL")
	session.active = false
	quit(0 if ok else 1)

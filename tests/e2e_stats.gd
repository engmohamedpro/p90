extends Node
## E2E harness: a REAL login through the game's own SupabaseAuth autoload,
## run headless against the live project. Verifies that the sync_profile RPC
## round trip (fired automatically by _finish_login) delivers the player's
## {xp, coins} and that stats_loaded fires with the expected numbers.
##
## Credentials come from the environment so nothing is committed:
##   E2E_EMAIL, E2E_PASS, E2E_XP, E2E_COINS (expected values).

var done := false


func _ready() -> void:
	var email := OS.get_environment("E2E_EMAIL")
	var password := OS.get_environment("E2E_PASS")
	if email.is_empty() or password.is_empty():
		_fail("E2E_EMAIL / E2E_PASS not set")
		return
	SupabaseAuth.stats_loaded.connect(_on_stats)
	SupabaseAuth.auth_failed.connect(
			func(code: String) -> void: _fail("auth_failed: " + code))
	SupabaseAuth.login(email, password)
	get_tree().create_timer(25.0).timeout.connect(
			func() -> void:
				if not done:
					_fail("timeout waiting for stats_loaded"))


func _on_stats(xp: int, coins: int) -> void:
	done = true
	var expect_xp := int(OS.get_environment("E2E_XP"))
	var expect_coins := int(OS.get_environment("E2E_COINS"))
	print("stats_loaded: xp=%d coins=%d (expected xp=%d coins=%d)" % [
			xp, coins, expect_xp, expect_coins])
	if xp == expect_xp and coins == expect_coins:
		print("E2E-STATS-PASS")
		get_tree().quit(0)
	else:
		print("E2E-STATS-FAIL")
		get_tree().quit(1)


func _fail(reason: String) -> void:
	done = true
	print("E2E-STATS-FAIL: ", reason)
	get_tree().quit(1)

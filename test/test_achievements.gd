extends SceneTree

const ConnectionScript := preload("res://addons/ifscstation/core/connection.gd")
const AchievementsScript := preload("res://addons/ifscstation/daemons/achievements.gd")

const TEST_USER := "sdk-test"

var _failures := 0
var _checks := 0

func _initialize():
	_run()

func _run():
	print("== ifscstation-godot-sdk / achievements validation ==")
	var connection = ConnectionScript.new()
	var achievements = AchievementsScript.new(connection)

	_check("is_available (default socket)", achievements.is_available() == true)

	var snap = await achievements.snapshot("half-life", TEST_USER)
	_check("snapshot ok", snap.get("ok") == true)
	_check("snapshot game", snap.get("result", {}).get("game") == "half-life")
	_check("snapshot user passthrough",
		snap.get("result", {}).get("user") == TEST_USER)
	_check("snapshot total_count == 3", snap.get("result", {}).get("total_count") == 3)
	var trophies: Array = snap.get("result", {}).get("trophies", [])
	_check("snapshot trophies size", trophies.size() == 3)
	var trophy: Dictionary = trophies[0]
	_check("trophy shape", trophy.has("id") and trophy.has("title")
		and trophy.has("description") and trophy.has("points")
		and trophy.has("earned") and trophy.has("counters"))

	var unlock = await achievements.unlock("half-life", ["headcrab-killer"], TEST_USER)
	var unlocked: Array = unlock.get("result", {}).get("unlocked", [])
	var earned_again: Array = unlock.get("result", {}).get("already_earned", [])
	_check("unlock ok", unlock.get("ok") == true)
	_check("unlock reports headcrab-killer",
		"headcrab-killer" in unlocked or "headcrab-killer" in earned_again)

	var unlock2 = await achievements.unlock("half-life", ["headcrab-killer"], TEST_USER)
	_check("unlock idempotent ok", unlock2.get("ok") == true)
	var earned2: Array = unlock2.get("result", {}).get("already_earned", [])
	_check("unlock idempotent already_earned",
		"headcrab-killer" in earned2)

	var ev = await achievements.event("fnf", "notes-hit", 260, TEST_USER)
	_check("event ok", ev.get("ok") == true)
	var counters: Dictionary = ev.get("result", {}).get("counters", {})
	_check("event counter", counters.get("notes-hit", 0) >= 260)

	var snap2 = await achievements.snapshot("fnf", TEST_USER)
	var trophies2: Array = snap2.get("result", {}).get("trophies", [])
	var note_spinner = {}
	for t in trophies2:
		if t.get("id") == "note-spinner":
			note_spinner = t
	_check("event threshold unlocked trophy", note_spinner.get("earned") == true)

	var snap_default = await achievements.snapshot("fnf")
	_check("snapshot without username ok", snap_default.get("ok") == true)

	var bad_game = await achievements.snapshot("no-such-game", TEST_USER)
	_check("unknown game error", bad_game.get("ok") == false
		and bad_game.get("error", {}).get("code") == "unknown_game")

	var bad_trophy = await achievements.unlock("half-life", ["nope"], TEST_USER)
	_check("unknown trophy error", bad_trophy.get("ok") == false
		and bad_trophy.get("error", {}).get("code") == "unknown_trophy")

	var dead = AchievementsScript.new(ConnectionScript.new())
	dead._connection.socket_path = "/nonexistent/achievementd.sock"
	var dead_resp = await dead.snapshot("half-life", TEST_USER)
	_check("connect failure", dead_resp.get("ok") == false
		and dead_resp.get("error_code") == "connect_failed")

	print("== %d/%d passed, %d failed ==" % [_checks - _failures, _checks, _failures])
	quit(1 if _failures > 0 else 0)

func _check(name: String, ok: bool):
	_checks += 1
	if not ok:
		_failures += 1
		print("FAIL: " + name)
	else:
		print("PASS: " + name)
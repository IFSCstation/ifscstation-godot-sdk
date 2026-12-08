extends SceneTree

const ConnectionScript := preload("res://addons/ifscstation/core/connection.gd")
const TrackingScript := preload("res://addons/ifscstation/daemons/tracking.gd")
const RingScript := preload("res://addons/ifscstation/core/camera_ring.gd")
const RingFixture := preload("res://test/ring_fixture.gd")

const BLOCK_PATH := "/tmp/ifscstation-sdk-track-test.bin"
const MAGIC := 0x52544649
const HEADER_SIZE := 32
const RECORD_SIZE := 64

var _failures := 0
var _checks := 0

func _initialize():
	_run()

func _run():
	print("== ifscstation-godot-sdk / tracking validation ==")
	var tracking = TrackingScript.new(ConnectionScript.new())
	tracking.state_path = BLOCK_PATH

	_check("poll on missing block returns empty", tracking.poll().size() == 0)
	_check("missing block reports unavailable", tracking.block_available == false)

	var records := [
		{
			"x": 0.25, "y": 0.75, "area": 0.125, "status": 2, "flags": 3,
			"buttons": 5, "camera_age_ms": 42, "id_hash": TrackingScript.fnv1a("p1"),
			"gx": 1.5, "gy": -2.5, "gz": 3.25,
		},
		{
			"x": 0.6, "y": 0.1, "area": 0.05, "status": 1, "flags": 0,
			"buttons": 0, "camera_age_ms": 900, "id_hash": TrackingScript.fnv1a("p2"),
			"gx": 0.0, "gy": 0.0, "gz": 0.0,
		},
	]
	_write_block(BLOCK_PATH, records)
	var file := FileAccess.open(BLOCK_PATH, FileAccess.READ)
	_check("block size is 32 + 64*2", file.get_length() == HEADER_SIZE + RECORD_SIZE * 2)
	file.close()

	var players: Array = tracking.poll()
	_check("poll yields two records", players.size() == 2)
	_check("block reported available", tracking.block_available == true)
	if players.size() == 2:
		var p0: Dictionary = players[0]
		var p1: Dictionary = players[1]
		_check("record 0 position", is_equal_approx(p0.get("x", -1.0), 0.25)
			and is_equal_approx(p0.get("y", -1.0), 0.75))
		_check("record 0 area", is_equal_approx(p0.get("area", -1.0), 0.125))
		_check("record 0 status visible", p0.get("status") == 2 and p0.get("visible") == true)
		_check("record 0 flags", p0.get("flags") == 3 and p0.get("present") == true
			and p0.get("imu_ok") == true)
		_check("record 0 buttons", p0.get("buttons") == 5)
		_check("record 0 camera age", p0.get("camera_age_ms") == 42)
		_check("record 0 gyro", is_equal_approx(p0.get("gx", 0.0), 1.5)
			and is_equal_approx(p0.get("gy", 0.0), -2.5)
			and is_equal_approx(p0.get("gz", 0.0), 3.25))
		_check("record 1 status lost", p1.get("status") == 1 and p1.get("visible") == false)
		_check("record 1 flags", p1.get("flags") == 0 and p1.get("present") == false
			and p1.get("imu_ok") == false)
		_check("ids unmatched without daemon", p0.get("id") == "p0"
			and p1.get("id") == "p1" and p0.get("id_mismatch") == true)
		_check("position helper", tracking.position("p0") == Vector2(0.25, 0.75))
		_check("gyro helper", tracking.gyro("p0") == Vector3(1.5, -2.5, 3.25))
		_check("is_visible helper", tracking.is_visible("p0") == true
			and tracking.is_visible("p1") == false)
		_check("helpers on unknown id", tracking.position("nope") == Vector2.ZERO
			and tracking.is_visible("nope") == false)
	_check("fnv1a of p1", TrackingScript.fnv1a("p1") == 0xA04ED67A)
	_check("fnv1a of empty", TrackingScript.fnv1a("") == 0x811C9DC5)

	_write_block(BLOCK_PATH, records, {"magic": 0xDEADBEEF})
	var cached: Array = tracking.poll()
	_check("bad magic keeps previous snapshot", cached.size() == 2
		and cached[0].get("id") == "p0")
	_check("bad magic reports unavailable", tracking.block_available == false)

	var stale_before: int = tracking.stale_reads
	_check("seq predicate rejects a torn read", TrackingScript.seq_stable(5, 6) == false
		and TrackingScript.seq_stable(6, 6) == true)
	_check("seq predicate rejects an in-progress odd seq",
		TrackingScript.seq_stable(5, 5) == false
		and TrackingScript.seq_stable(7, 7) == false)
	tracking._reject("seq_mismatch")
	_check("seq mismatch counter", tracking.stale_reads == stale_before + 1
		and tracking.last_reject == "seq_mismatch")
	_check("seq mismatch keeps previous snapshot", tracking.poll().size() == 2)

	_write_block(BLOCK_PATH, records, {"slots": 3})
	_check("tail beyond n_players ignored", tracking.poll().size() == 2)

	_write_block(BLOCK_PATH, records, {"n_players": 99})
	var before_bad_count: int = tracking.stale_reads
	_check("oversized player count rejected", tracking.poll().size() == 2
		and tracking.stale_reads == before_bad_count + 1)

	tracking.state_path = "/tmp/ifscstation-sdk-no-such-block"
	_check("missing block after a good read keeps cache", tracking.poll().size() == 2)
	_check("missing block clears availability", tracking.block_available == false)

	await _run_demo()
	await _run_live()

	DirAccess.remove_absolute(BLOCK_PATH)
	print("== %d/%d passed, %d failed ==" % [_checks - _failures, _checks, _failures])
	quit(1 if _failures > 0 else 0)

func _run_demo():
	var demo_block := "/tmp/ifscstation-sdk-demo-block.bin"
	var records := [
		{
			"x": 0.25, "y": 0.25, "area": 0.02, "status": 2, "flags": 3,
			"buttons": 1, "camera_age_ms": 5, "id_hash": TrackingScript.fnv1a("p1"),
			"gx": 10.0, "gy": -4.0, "gz": 0.5,
		},
		{
			"x": 0.75, "y": 0.75, "area": 0.0, "status": 1, "flags": 1,
			"buttons": 0, "camera_age_ms": 5, "id_hash": TrackingScript.fnv1a("p2"),
			"gx": 0.0, "gy": 0.0, "gz": 0.0,
		},
	]
	_write_block(demo_block, records)

	var packed: PackedScene = load("res://demo/tracking_demo.tscn")
	_check("demo scene loads", packed != null)
	if packed == null:
		return

	var scene = packed.instantiate()
	var injected = TrackingScript.new(ConnectionScript.new())
	injected.state_path = demo_block
	injected.set_socket_path("/tmp/ifscstation-sdk-demo-no-socket")
	_check("injected tracking exposes its socket path",
		injected.socket_path() == "/tmp/ifscstation-sdk-demo-no-socket")
	scene.set("tracking", injected)

	var demo_ring := "/tmp/ifscstation-sdk-demo-ring.bin"
	RingFixture.write_ring(demo_ring, {"width": 64, "height": 48, "seq": 3, "colour": Color(0.2, 0.4, 0.8)})
	var ring = RingScript.new(demo_ring)
	scene.set("camera", ring)
	root.add_child(scene)
	await _pump()

	_check("demo creates one box per player", scene.player_box_count() == 2)
	_check("demo maps visible record to world position",
		scene.player_box_position(0).is_equal_approx(Vector3(-1.1, 0.675, 0.0)))
	_check("demo maps lost record to world position",
		scene.player_box_position(1).is_equal_approx(Vector3(1.1, -0.675, 0.0)))
	_check("demo keeps a lost box on screen", scene.player_box_visible(0) == true
		and scene.player_box_visible(1) == true)
	_check("demo hud shows both statuses", str(scene.hud_text()).contains("VISIBLE")
		and str(scene.hud_text()).contains("LOST"))
	_check("demo hud shows the gyro readout", str(scene.hud_text()).contains("10.0"))
	_check("demo has no fallback hint while the block is readable",
		str(scene.hint_text()) == "")
	_check("demo preview decodes the camera ring", scene.preview_has_frame() == true)
	_check("demo preview draws one marker per known player", scene.preview_marker_count() == 2)
	_check("demo preview caption names the frame", str(scene.preview_caption()).contains("64x48")
		and str(scene.preview_caption()).contains("mirrored"))
	_check("demo preview mirrors marker x to match the tracker",
		scene.preview_marker_point(0).x > scene.preview_marker_point(1).x)

	scene.set_preview_mirror(false)
	await _pump()
	_check("demo preview can switch to raw orientation",
		scene.preview_mirror() == false
		and str(scene.preview_caption()).contains("raw")
		and scene.preview_marker_point(0).x < scene.preview_marker_point(1).x)

	ring.path = "/tmp/ifscstation-sdk-demo-ring-missing.bin"
	await _pump()
	_check("demo preview reports a missing ring", str(scene.preview_caption()).contains("open_failed"))
	_check("demo preview keeps the last frame", scene.preview_has_frame() == true)

	scene.set_preview_mirror(true)
	ring.path = demo_ring
	await _pump()

	await create_timer(1.1).timeout
	await process_frame
	_check("demo flags a block that stopped updating",
		str(scene.hint_text()).contains("stopped publishing"))

	injected.state_path = "/tmp/ifscstation-sdk-demo-missing.bin"
	await process_frame
	await process_frame
	_check("demo keeps the last snapshot when the block disappears",
		scene.player_box_count() == 2)
	_check("demo shows the fallback hint when the block disappears",
		str(scene.hint_text()).contains("trackd is not running"))
	_check("demo daemon line stays populated", str(scene.daemon_text()).begins_with("trackd"))

	scene.queue_free()
	await process_frame
	DirAccess.remove_absolute(demo_block)
	DirAccess.remove_absolute(demo_ring)

## The demo decimates its preview to every second frame, so give it a few.
func _pump(frames := 4) -> void:
	for i in frames:
		await process_frame

func _run_live():
	var tracking = TrackingScript.new(ConnectionScript.new())
	if not tracking.is_available():
		print("trackd not running: skipping live cases")
		return
	var st: Dictionary = await tracking.status()
	_check("live status ok", st.get("ok") == true)
	var ids: Array = await tracking.players(true)
	_check("live players has an id", ids.size() >= 1 and str(ids[0]) != "")

	var applied: Dictionary = await tracking.set_hue("p1", 100)
	_check("live set_hue ok", applied.get("ok") == true)
	var st2: Dictionary = await tracking.status()
	var hue := -1
	for entry in st2.get("result", {}).get("players", []):
		if entry.get("id") == "p1":
			hue = int(entry.get("hue", -1))
	_check("live status reflects hue 100", hue == 100)

	var records := []
	for i in ids.size():
		records.append({
			"x": 0.2 + 0.1 * (i % 5), "y": 0.3 + 0.1 * (i % 4), "area": 0.01,
			"status": 2 if i % 2 == 0 else 1, "flags": 1,
			"buttons": 1 << (i % 4), "camera_age_ms": 10,
			"id_hash": TrackingScript.fnv1a(str(ids[i])),
			"gx": 0.5 * i, "gy": 0.0, "gz": 0.0,
		})
	tracking.state_path = BLOCK_PATH
	_write_block(BLOCK_PATH, records)
	var players: Array = tracking.poll()
	_check("live poll count matches players", players.size() == ids.size())
	var ids_ok := players.size() == ids.size()
	var positions_ok := true
	for i in players.size():
		if str(players[i].get("id")) != str(ids[i]) or players[i].get("id_mismatch") != false:
			ids_ok = false
		if players[i].get("x") < 0.0 or players[i].get("x") > 1.0:
			positions_ok = false
		if players[i].get("y") < 0.0 or players[i].get("y") > 1.0:
			positions_ok = false
	_check("live poll ids resolved by hash", ids_ok)
	_check("live poll positions within 0..1", positions_ok)

func _write_block(path: String, records: Array, opts := {}) -> void:
	var magic: int = opts.get("magic", MAGIC)
	var seq: int = opts.get("seq", 4)
	var n_players: int = opts.get("n_players", records.size())
	var slots: int = max(opts.get("slots", records.size()), n_players)
	var buf := PackedByteArray()
	buf.resize(HEADER_SIZE + RECORD_SIZE * slots)
	buf.encode_u32(0, magic)
	buf.encode_u32(4, 1)
	buf.encode_u32(8, seq)
	buf.encode_u32(12, n_players)
	buf.encode_u64(16, Time.get_ticks_usec() * 1000)
	buf.encode_u64(24, 0)
	for i in mini(records.size(), slots):
		var base := HEADER_SIZE + i * RECORD_SIZE
		var record: Dictionary = records[i]
		buf.encode_float(base, record.get("x", 0.0))
		buf.encode_float(base + 4, record.get("y", 0.0))
		buf.encode_float(base + 8, record.get("area", 0.0))
		buf.encode_u32(base + 12, record.get("status", 0))
		buf.encode_u32(base + 16, record.get("flags", 0))
		buf.encode_u32(base + 20, record.get("buttons", 0))
		buf.encode_u32(base + 24, record.get("camera_age_ms", 0))
		buf.encode_u32(base + 28, record.get("id_hash", 0))
		buf.encode_float(base + 32, record.get("gx", 0.0))
		buf.encode_float(base + 36, record.get("gy", 0.0))
		buf.encode_float(base + 40, record.get("gz", 0.0))
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(buf)
	file.close()

func _check(name: String, ok: bool):
	_checks += 1
	if not ok:
		_failures += 1
		print("FAIL: " + name)
	else:
		print("PASS: " + name)

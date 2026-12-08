extends SceneTree

const RingScript := preload("res://addons/ifscstation/core/camera_ring.gd")
const RingFixture := preload("res://test/ring_fixture.gd")

const RING := "/tmp/ifscstation-sdk-camera-ring.bin"

var _failures := 0
var _checks := 0

func _initialize():
	_run()

func _check(name: String, ok: bool) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("FAIL: " + name)
	else:
		print("PASS: " + name)

func _run():
	print("== ifscstation-godot-sdk / camera ring validation ==")

	var missing := RingScript.new("/tmp/ifscstation-sdk-no-ring.bin")
	_check("missing ring is not read", missing.poll() == false)
	_check("missing ring is unavailable", missing.available == false
		and missing.last_reject == "open_failed")

	var blue := Color(0.2, 0.4, 0.8)
	RingFixture.write_ring(RING, {"width": 64, "height": 48, "seq": 5, "colour": blue})
	var ring := RingScript.new(RING)
	_check("first poll decodes a frame", ring.poll() == true)
	_check("geometry comes from the header", ring.width == 64 and ring.height == 48
		and ring.num_slots == 3 and ring.stride == 192 and ring.slot_size == 192 * 48)
	_check("writer pid is reported", ring.writer_pid == 4242)
	_check("sequence is recorded", ring.last_seq == 5)
	_check("texture matches the frame size", ring.texture() != null
		and ring.texture().get_width() == 64 and ring.texture().get_height() == 48)
	_check("pixel colour is decoded as RGB", _red(ring) == RingFixture.channel(blue))
	_check("aspect helper", is_equal_approx(ring.aspect(), 64.0 / 48.0))

	_check("an unchanged sequence is not a new frame", ring.poll() == false)
	_check("a quiet ring is not an error", ring.available == true and ring.last_reject == "")

	var orange := Color(0.9, 0.3, 0.1)
	RingFixture.write_ring(RING, {"width": 64, "height": 48, "seq": 6, "colour": orange})
	_check("next sequence decodes", ring.poll() == true and ring.last_seq == 6)
	_check("the new slot is shown", _red(ring) == RingFixture.channel(orange))

	var still := RingFixture.write_ring(RING, {"width": 64, "height": 48, "seq": 6, "colour": blue})
	_check("republishing the same sequence is ignored", ring.poll() == false and still["seq"] == 6)
	_check("last decoded frame is kept", _red(ring) == RingFixture.channel(orange))

	RingFixture.write_ring(RING, {"seq": 0})
	var fresh := RingScript.new(RING)
	_check("sequence 0 means no frame yet", fresh.poll() == false and fresh.last_reject == "no_frame")
	_check("a fresh ring is still available", fresh.available == true)

	RingFixture.write_ring(RING, {"seq": 1, "colour": blue})
	_check("first published frame is picked up", fresh.poll() == true and fresh.last_seq == 1)

	RingFixture.write_ring(RING, {"seq": 2, "magic": 0xDEADBEEF})
	var bad_magic := RingScript.new(RING)
	_check("bad magic is rejected", bad_magic.poll() == false
		and bad_magic.last_reject == "bad_magic" and bad_magic.available == false)

	RingFixture.write_ring(RING, {"seq": 2, "format": 2})
	var bad_fmt := RingScript.new(RING)
	_check("non-RGB8 format is rejected", bad_fmt.poll() == false
		and bad_fmt.last_reject == "unsupported_format")

	RingFixture.write_ring(RING, {"seq": 2, "stride": 200})
	var bad_stride := RingScript.new(RING)
	_check("packed stride is required", bad_stride.poll() == false
		and bad_stride.last_reject == "bad_geometry")

	RingFixture.write_ring(RING, {"seq": 2, "size": 64})
	var truncated := RingScript.new(RING)
	_check("truncated ring reports a short frame", truncated.poll() == false
		and truncated.last_reject == "short_frame")

	RingFixture.write_ring(RING, {"seq": 2, "size": 20, "header": false})
	var tiny := RingScript.new(RING)
	_check("tiny file is rejected", tiny.poll() == false and tiny.available == false)

	_check("info() reports the geometry", ring.info().get("width") == 64
		and ring.info().get("last_reject") == "")

	DirAccess.remove_absolute(RING)
	print("== %d/%d passed, %d failed ==" % [_checks - _failures, _checks, _failures])
	quit(1 if _failures > 0 else 0)

# Headless Godot's ImageTexture.get_image() keeps the image it was created
# with, so assertions read the reader's own Image (`image()`), which is the
# buffer handed to `ImageTexture.update()` every frame.
func _red(ring) -> int:
	return int(round(ring.image().get_pixel(1, 1).r * 255.0))

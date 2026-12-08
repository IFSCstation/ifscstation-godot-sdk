extends Node3D

const STATUS_UNKNOWN := 0
const STATUS_LOST := 1
const STATUS_VISIBLE := 2

const STATUS_NAMES := ["UNKNOWN", "LOST", "VISIBLE"]
const PLAYER_COLORS := [
	Color(0.24, 0.72, 1.00),
	Color(1.00, 0.48, 0.24),
	Color(0.52, 0.92, 0.36),
	Color(0.94, 0.42, 0.88),
	Color(0.99, 0.82, 0.28),
	Color(0.55, 0.55, 0.98),
]

const WORLD_HALF_X := 2.20
const WORLD_HALF_Y := 1.35
const BOX_SIZE := 0.55
const RPC_INTERVAL := 2.0
const LOG_INTERVAL := 1.0

const PREVIEW_MARGIN := 14.0
const PREVIEW_MAX_WIDTH := 460.0
const PREVIEW_MAX_FRACTION := 0.42
const PREVIEW_EVERY := 2
const PREVIEW_STALE_MS := 1500

var tracking: IFSCTracking
var camera: IFSCCameraRing

var _boxes: Array[MeshInstance3D] = []
var _hud: Label
var _hint: Label
var _daemon: Label
var _preview: PreviewPanel
var _status_timer := 0.0
var _log_timer := 0.0
var _preview_tick := 0
var _status_busy := false
var _daemon_ok := false
var _daemon_line := "trackd: not checked"
var _seq_seen := -1
var _seq_changed_ms := 0
var _frame_ms := 0
var _preview_mirror := true
var _preview_viewport := Vector2.ZERO
var _preview_players: Array = []

## Drawn with `_draw()` so the frame can be mirrored to match the tracker's
## `mirror` setting and the markers can be overlaid on top of it.
class PreviewPanel extends Control:
	var texture: Texture2D
	var mirror := true
	var caption := ""
	var has_frame := false
	var markers: Array = []

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		draw_rect(rect, Color(0.02, 0.03, 0.04, 0.90), true)
		if texture != null:
			if mirror:
				draw_set_transform(Vector2(rect.size.x, 0.0), 0.0, Vector2(-1.0, 1.0))
			draw_texture_rect(texture, rect, false)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

		for marker in markers:
			var point: Vector2 = marker["point"]
			var color: Color = marker["color"]
			var solid: bool = marker["solid"]
			var arm := 9.0 if solid else 5.0
			var gap := 3.0
			var width := 2.0 if solid else 1.0
			draw_line(point + Vector2(-gap - arm, 0.0), point + Vector2(-gap, 0.0), color, width)
			draw_line(point + Vector2(gap, 0.0), point + Vector2(gap + arm, 0.0), color, width)
			draw_line(point + Vector2(0.0, -gap - arm), point + Vector2(0.0, -gap), color, width)
			draw_line(point + Vector2(0.0, gap), point + Vector2(0.0, gap + arm), color, width)
			if solid:
				draw_rect(Rect2(point - Vector2(16.0, 16.0), Vector2(32.0, 32.0)), color, false, 1.0)
			draw_string(get_theme_default_font(), point + Vector2(12.0, -10.0),
				str(marker["label"]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, color)

		draw_rect(rect, Color(1.0, 1.0, 1.0, 0.18), false, 2.0)
		if caption != "":
			var font := get_theme_default_font()
			draw_rect(Rect2(Vector2.ZERO, Vector2(size.x, 22.0)), Color(0.0, 0.0, 0.0, 0.55), true)
			draw_string(font, Vector2(8.0, 16.0), caption, HORIZONTAL_ALIGNMENT_LEFT, size.x - 16.0, 13,
				Color(0.88, 0.93, 1.0, 0.92))
		if not has_frame:
			var font := get_theme_default_font()
			draw_string(font, Vector2(12.0, size.y * 0.5), caption, HORIZONTAL_ALIGNMENT_CENTER,
				size.x - 24.0, 14, Color(1.0, 0.80, 0.36))

func _ready() -> void:
	_build_stage()
	if tracking == null:
		tracking = _resolve_tracking()
	if camera == null:
		camera = _resolve_camera()
	_status_timer = RPC_INTERVAL

func _process(delta: float) -> void:
	var players: Array = tracking.poll()
	_sync_boxes(players.size())

	var lines := PackedStringArray()
	var visible_count := 0
	for i in players.size():
		var entry: Dictionary = players[i]
		var status := int(entry.get("status", STATUS_UNKNOWN))
		if status == STATUS_VISIBLE:
			visible_count += 1
		var box: MeshInstance3D = _boxes[i]
		box.visible = status != STATUS_UNKNOWN
		box.position = _world_position(entry)
		_style_box(box, i, status)
		lines.append(_player_line(i, entry, status))

	var head := "trackd tracking    %d player(s)    %d visible" % [players.size(), visible_count]
	_hud.text = head if lines.is_empty() else head + "\n" + "\n".join(lines)
	_update_hint()

	_status_timer += delta
	if _status_timer >= RPC_INTERVAL:
		_status_timer = 0.0
		_poll_status()

	_layout_preview()
	_preview_tick += 1
	if _preview_tick % PREVIEW_EVERY == 0:
		_update_preview(players)

	_log_timer += delta
	if _log_timer >= LOG_INTERVAL:
		_log_timer = 0.0
		_log_status(players)

func _build_stage() -> void:
	var world := WorldEnvironment.new()
	world.name = "World"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("0d1016")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("93a0b8")
	env.ambient_light_energy = 0.55
	world.environment = env
	add_child(world)

	var cam := Camera3D.new()
	cam.name = "Camera3D"
	cam.position = Vector3(0.0, 0.0, 6.2)
	cam.fov = 45.0
	cam.current = true
	add_child(cam)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-42.0, -38.0, 0.0)
	sun.light_energy = 1.15
	add_child(sun)

	var layer := CanvasLayer.new()
	layer.name = "Hud"
	add_child(layer)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.position = Vector2(18.0, 14.0)
	column.add_theme_constant_override("separation", 6)
	layer.add_child(column)

	_hud = _make_label(16, Color("e2e9f4"))
	column.add_child(_hud)
	_daemon = _make_label(13, Color("94a5bf"))
	column.add_child(_daemon)
	_hint = _make_label(17, Color("ffcd5c"))
	column.add_child(_hint)

	_preview = PreviewPanel.new()
	_preview.name = "CameraPreview"
	_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_preview)
	_layout_preview()

func _make_label(font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	label.add_theme_constant_override("outline_size", 4)
	return label

func _resolve_tracking() -> IFSCTracking:
	var state := OS.get_environment("IFSC_TRACKD_STATE")
	var sock := OS.get_environment("IFSC_TRACKD_SOCKET")
	var host := get_node_or_null("/root/IFSCstation")
	if host == null:
		var own := IFSCTracking.new(IFSCConnection.new())
		if state != "":
			own.state_path = state
		if sock != "":
			own.set_socket_path(sock)
		return own
	if sock != "":
		host.set("tracking_socket", sock)
	if state != "":
		host.set("tracking_state", state)
	return host.get("tracking") as IFSCTracking

func _resolve_camera() -> IFSCCameraRing:
	var ring := OS.get_environment("IFSC_CAMERA_RING")
	var host := get_node_or_null("/root/IFSCstation")
	if host == null:
		return IFSCCameraRing.new(ring if ring != "" else IFSCCameraRing.DEFAULT_PATH)
	if ring != "":
		host.set("camera_ring_path", ring)
	return host.get("camera") as IFSCCameraRing

func _layout_preview() -> void:
	if _preview == null:
		return
	var viewport := get_viewport().get_visible_rect().size
	var aspect := camera.aspect() if camera != null else 4.0 / 3.0
	var width := minf(PREVIEW_MAX_WIDTH, viewport.x * PREVIEW_MAX_FRACTION)
	var height := width / aspect
	if _preview_viewport.is_equal_approx(viewport) and is_equal_approx(_preview.size.x, width):
		return
	_preview_viewport = viewport
	_preview.size = Vector2(width, height)
	_preview.position = Vector2(
		viewport.x - width - PREVIEW_MARGIN,
		viewport.y - height - PREVIEW_MARGIN)
	_preview.queue_redraw()

func _update_preview(players: Array) -> void:
	if _preview == null or camera == null:
		return
	if camera.poll():
		_frame_ms = Time.get_ticks_msec()
	_preview.texture = camera.texture()
	_preview.has_frame = _preview.texture != null
	_preview.mirror = _preview_mirror
	_preview.caption = _preview_caption(players)
	_preview.markers = _preview_markers(players)
	_preview.queue_redraw()

func _preview_caption(players: Array) -> String:
	if camera.texture() == null:
		if camera.last_reject == "open_failed":
			return "no camera ring at %s" % camera.path
		return "camera ring %s (%s)" % [camera.path, camera.last_reject]
	var age := Time.get_ticks_msec() - _frame_ms
	var text := "cam %dx%d  seq %d  %d ms  %s" % [
		camera.width, camera.height, camera.last_seq, age,
		"mirrored" if _preview_mirror else "raw"]
	if age > PREVIEW_STALE_MS:
		text += "  (stalled)"
	var unseen := PackedStringArray()
	for i in players.size():
		var entry: Dictionary = players[i]
		if int(entry.get("status", STATUS_UNKNOWN)) == STATUS_UNKNOWN:
			unseen.append(str(entry.get("id", "p%d" % (i + 1))))
	if not unseen.is_empty():
		text += "  | unseen: %s" % " ".join(unseen)
	if not camera.available and camera.last_reject != "":
		text += "  | ring %s" % camera.last_reject
	return text

func _preview_markers(players: Array) -> Array:
	var markers := []
	var rect := _preview.size
	for i in players.size():
		var entry: Dictionary = players[i]
		var status := int(entry.get("status", STATUS_UNKNOWN))
		if status == STATUS_UNKNOWN:
			continue
		var x := clampf(float(entry.get("x", 0.5)), 0.0, 1.0)
		var y := clampf(float(entry.get("y", 0.5)), 0.0, 1.0)
		if _preview_mirror:
			x = 1.0 - x
		var color: Color = PLAYER_COLORS[i % PLAYER_COLORS.size()]
		var label := str(entry.get("id", "p%d" % (i + 1)))
		if status == STATUS_LOST:
			color = color.lerp(Color("ffffff"), 0.20)
			label += " LOST"
		markers.append({
			"point": Vector2(x * rect.x, y * rect.y),
			"color": color,
			"solid": status == STATUS_VISIBLE,
			"label": label,
		})
	return markers

func _sync_boxes(count: int) -> void:
	while _boxes.size() < count:
		var index := _boxes.size()
		var box := MeshInstance3D.new()
		box.name = "Player%d" % (index + 1)
		var mesh := BoxMesh.new()
		mesh.size = Vector3(BOX_SIZE, BOX_SIZE, BOX_SIZE)
		box.mesh = mesh
		var mat := StandardMaterial3D.new()
		mat.albedo_color = PLAYER_COLORS[index % PLAYER_COLORS.size()]
		mat.metallic = 0.15
		mat.roughness = 0.35
		mat.emission_enabled = true
		box.material_override = mat
		add_child(box)
		_boxes.append(box)
	while _boxes.size() > count:
		var extra: MeshInstance3D = _boxes.pop_back()
		extra.queue_free()

func _style_box(box: MeshInstance3D, index: int, status: int) -> void:
	var base: Color = PLAYER_COLORS[index % PLAYER_COLORS.size()]
	var shown := base
	var energy := 0.40
	if status == STATUS_LOST:
		shown = base.lerp(Color("4a4f5c"), 0.60)
		energy = 0.05
	elif status == STATUS_UNKNOWN:
		shown = Color("2c313a")
		energy = 0.0
	var mat := box.material_override as StandardMaterial3D
	mat.albedo_color = shown
	mat.emission = shown
	mat.emission_energy_multiplier = energy

func _world_position(entry: Dictionary) -> Vector3:
	var x := clampf(float(entry.get("x", 0.5)), 0.0, 1.0)
	var y := clampf(float(entry.get("y", 0.5)), 0.0, 1.0)
	return Vector3(
		lerpf(-WORLD_HALF_X, WORLD_HALF_X, x),
		lerpf(WORLD_HALF_Y, -WORLD_HALF_Y, y),
		0.0)

func _player_line(index: int, entry: Dictionary, status: int) -> String:
	var id := str(entry.get("id", "p%d" % (index + 1)))
	var status_name: String = STATUS_NAMES[clampi(status, 0, STATUS_NAMES.size() - 1)]
	var buttons := int(entry.get("buttons", 0))
	return "%s  %-7s  x %.3f  y %.3f  area %.4f  btn 0x%04x  gyro %6.1f %6.1f %6.1f" % [
		id, status_name,
		float(entry.get("x", 0.0)), float(entry.get("y", 0.0)),
		float(entry.get("area", 0.0)), buttons,
		float(entry.get("gx", 0.0)), float(entry.get("gy", 0.0)), float(entry.get("gz", 0.0)),
	]

func _block_fresh() -> bool:
	var now := Time.get_ticks_msec()
	if tracking.last_seq != _seq_seen:
		_seq_seen = tracking.last_seq
		_seq_changed_ms = now
		return true
	return now - _seq_changed_ms < 1000

func _poll_status() -> void:
	if _status_busy:
		return
	_status_busy = true
	if not FileAccess.file_exists(tracking.state_path):
		_daemon_ok = false
		_daemon_line = "trackd: no state block at %s" % tracking.state_path
	elif not _block_fresh():
		_daemon_ok = false
		_daemon_line = "trackd: state block not updating    %s" % tracking.state_path
	else:
		_daemon_ok = tracking.is_available()
		if _daemon_ok:
			var resp: Dictionary = await tracking.status()
			if resp.get("ok") == true:
				var result: Dictionary = resp.get("result", {})
				var camera: Dictionary = result.get("camera", {})
				_daemon_line = "trackd ok    fps %.1f    cam %dx%d    age %d ms    state %s" % [
					float(result.get("fps", 0.0)),
					int(camera.get("w", 0)), int(camera.get("h", 0)),
					int(camera.get("age_ms", 0)), tracking.state_path]
				await tracking.players(true)
			else:
				_daemon_ok = false
				_daemon_line = "trackd rpc error    %s" % str(resp.get("error_code", "?"))
		else:
			_daemon_line = "trackd unreachable    %s" % tracking.socket_path()
	_daemon.text = _daemon_line
	_status_busy = false

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		_preview_mirror = not _preview_mirror
		print("[tracking-demo] preview mirror=%s" % ("on" if _preview_mirror else "off"))
		if _preview != null:
			_preview.queue_redraw()

func _update_hint() -> void:
	var text := ""
	if not tracking.block_available:
		if _daemon_ok:
			text = "trackd is running but %s is missing or was rejected (%s)" % [
				tracking.state_path, tracking.last_reject]
		else:
			text = "trackd is not running: start `trackd --camera` (no tracking state at %s)" % tracking.state_path
	elif not _block_fresh():
		text = "trackd stopped publishing: %s is not updating" % tracking.state_path
	if _hint.text != text:
		_hint.text = text

func _log_status(players: Array) -> void:
	var parts := PackedStringArray()
	for i in players.size():
		var entry: Dictionary = players[i]
		parts.append("%s=(%.3f,%.3f) %s" % [
			str(entry.get("id", "p%d" % (i + 1))),
			float(entry.get("x", 0.0)), float(entry.get("y", 0.0)),
			STATUS_NAMES[clampi(int(entry.get("status", 0)), 0, STATUS_NAMES.size() - 1)]])
	var ring := "ring=missing"
	if camera != null and camera.texture() != null:
		ring = "ring=%dx%d seq=%d" % [camera.width, camera.height, camera.last_seq]
	elif camera != null:
		ring = "ring=%s" % (camera.last_reject if camera.last_reject != "" else "empty")
	print("[tracking-demo] block=%s players=%d %s | %s | %s | %s" % [
		"ok" if tracking.block_available else "missing", players.size(),
		" ".join(parts), ring, _daemon_line, _hint.text])

func player_box_count() -> int:
	return _boxes.size()

func player_box_position(index: int) -> Vector3:
	if index < 0 or index >= _boxes.size():
		return Vector3.ZERO
	return _boxes[index].position

func player_box_visible(index: int) -> bool:
	if index < 0 or index >= _boxes.size():
		return false
	return _boxes[index].visible

func hud_text() -> String:
	return _hud.text

func hint_text() -> String:
	return _hint.text

func daemon_text() -> String:
	return _daemon.text

func preview_has_frame() -> bool:
	return _preview != null and _preview.has_frame

func preview_caption() -> String:
	return "" if _preview == null else _preview.caption

func preview_marker_count() -> int:
	return 0 if _preview == null else _preview.markers.size()

func preview_marker_point(index: int) -> Vector2:
	if _preview == null or index < 0 or index >= _preview.markers.size():
		return Vector2.ZERO
	return _preview.markers[index]["point"]

func preview_texture() -> Texture2D:
	return null if _preview == null else _preview.texture

func preview_mirror() -> bool:
	return _preview_mirror

func set_preview_mirror(value: bool) -> void:
	_preview_mirror = value
	if _preview != null:
		_preview.queue_redraw()

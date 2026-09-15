class_name IFSCConnection
extends RefCounted

const PROTOCOL_VERSION := 1
const CONNECT_TIMEOUT_MS := 1000
const READ_TIMEOUT_MS := 5000

var socket_path := ""

func _init():
	socket_path = default_socket_path()

static func default_socket_path() -> String:
	var runtime := OS.get_environment("XDG_RUNTIME_DIR")
	if runtime != "":
		return runtime.path_join("achievementd/achievementd.sock")
	return "/tmp/achievementd/achievementd.sock"

func request(method: String, params: Dictionary) -> Dictionary:
	var stream := StreamPeerUDS.new()
	var err := stream.connect_to_host(socket_path)
	if err != OK:
		return _error("connect_failed", "cannot connect to %s" % socket_path)
	if not await _wait_connected(stream, CONNECT_TIMEOUT_MS):
		stream.disconnect_from_host()
		return _error("connect_failed", "connection to %s failed" % socket_path)
	var body := JSON.stringify({"v": PROTOCOL_VERSION, "method": method, "params": params})
	var werr := stream.put_data((body + "\n").to_utf8_buffer())
	if werr != OK:
		stream.disconnect_from_host()
		return _error("write_failed", "cannot send request to %s" % socket_path)
	var line := await _read_line(stream, READ_TIMEOUT_MS)
	stream.disconnect_from_host()
	if line == "":
		return _error("timeout", "daemon did not respond within %d ms" % READ_TIMEOUT_MS)
	var parsed: Variant = JSON.parse_string(line)
	if not (parsed is Dictionary):
		return _error("bad_response", "invalid response from daemon")
	return parsed

func _wait_connected(stream: StreamPeerUDS, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		stream.poll()
		match stream.get_status():
			StreamPeerSocket.STATUS_CONNECTED:
				return true
			StreamPeerSocket.STATUS_ERROR:
				return false
		await _tick()
	return false

func _read_line(stream: StreamPeerSocket, timeout_ms: int) -> String:
	var buf := PackedByteArray()
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		stream.poll()
		var available := stream.get_available_bytes()
		while available > 0:
			var chunk := stream.get_data(available)
			if chunk[0] != OK:
				return _strip_line(buf)
			buf.append_array(chunk[1])
			var idx := buf.find(10)
			if idx >= 0:
				return buf.slice(0, idx).get_string_from_utf8()
			available = stream.get_available_bytes()
		if stream.get_status() == StreamPeerSocket.STATUS_ERROR:
			break
		await _tick()
	return _strip_line(buf)

func _strip_line(buf: PackedByteArray) -> String:
	var idx := buf.find(10)
	if idx >= 0:
		return buf.slice(0, idx).get_string_from_utf8()
	return buf.get_string_from_utf8()

func _tick():
	var loop := Engine.get_main_loop() as SceneTree
	if loop:
		await loop.process_frame

func _error(code: String, message: String) -> Dictionary:
	return {"ok": false, "error_code": code, "error_message": message}
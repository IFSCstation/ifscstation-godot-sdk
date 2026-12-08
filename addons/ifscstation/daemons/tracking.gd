class_name IFSCTracking
extends RefCounted

const STATUS_UNKNOWN := 0
const STATUS_LOST := 1
const STATUS_VISIBLE := 2

const FLAG_DEVICE_PRESENT := 1
const FLAG_IMU_OK := 2
const FLAG_CAMERA_STALE := 4

const MAGIC := 0x52544649
const VERSION := 1
const HEADER_SIZE := 32
const RECORD_SIZE := 64
const MAX_PLAYERS := 16
const IDS_REFRESH_MS := 2000

const DEFAULT_STATE_PATH := "/dev/shm/ifscstation/track"

const FNV_OFFSET := 0x811C9DC5
const FNV_PRIME := 0x01000193

var state_path := DEFAULT_STATE_PATH

var stale_reads := 0
var last_reject := ""
var block_available := false
var last_seq := 0

var _connection: IFSCConnection
var _snapshot: Array = []
var _ids: Array = []
var _ids_loaded := false
var _ids_at_ms := 0

func _init(connection: IFSCConnection):
	_connection = connection
	if _connection.socket_path == IFSCConnection.default_socket_path():
		_connection.socket_path = default_socket_path()

static func default_socket_path() -> String:
	var runtime := OS.get_environment("XDG_RUNTIME_DIR")
	if runtime != "":
		return runtime.path_join("trackd/trackd.sock")
	return "/tmp/trackd/trackd.sock"

static func seq_stable(first: int, second: int) -> bool:
	return first == second and first % 2 == 0

static func fnv1a(text: String) -> int:
	var h := FNV_OFFSET
	for byte in text.to_utf8_buffer():
		h = ((h ^ byte) * FNV_PRIME) & 0xFFFFFFFF
	return h

func is_available() -> bool:
	var stream := StreamPeerUDS.new()
	var err := stream.connect_to_host(_connection.socket_path)
	if err == OK:
		stream.disconnect_from_host()
	return err == OK

func socket_path() -> String:
	return _connection.socket_path

func set_socket_path(path: String) -> void:
	_connection.socket_path = path

func status() -> Dictionary:
	return await _connection.request("status", {})

func players(force := false) -> Array:
	var now := Time.get_ticks_msec()
	if not force and _ids_loaded and now - _ids_at_ms < IDS_REFRESH_MS:
		return _ids
	var resp: Dictionary = await status()
	_ids_at_ms = Time.get_ticks_msec()
	_ids_loaded = true
	var ids := []
	if resp.get("ok") == true:
		var list: Array = resp.get("result", {}).get("players", [])
		for entry in list:
			ids.append(str(entry.get("id", "")))
	_ids = ids
	return _ids

func set_hue(id: String, hue: int, hue_range := -1) -> Dictionary:
	var params := {"id": id, "hue": hue}
	if hue_range >= 0:
		params["hue_range"] = hue_range
	return await _connection.request("set_hue", params)

func poll() -> Array:
	var file := FileAccess.open(state_path, FileAccess.READ)
	if file == null:
		block_available = false
		last_reject = "open_failed"
		return _snapshot
	var header := file.get_buffer(HEADER_SIZE)
	if header.size() < HEADER_SIZE:
		file.close()
		block_available = false
		return _reject("short_header")
	if header.decode_u32(0) != MAGIC:
		file.close()
		block_available = false
		return _reject("bad_magic")
	var seq := header.decode_u32(8)
	var n_players := header.decode_u32(12)
	if n_players > MAX_PLAYERS:
		file.close()
		return _reject("too_many_players")
	var records := file.get_buffer(RECORD_SIZE * n_players)
	if records.size() < RECORD_SIZE * n_players:
		file.close()
		return _reject("short_records")
	file.seek(0)
	var header_check := file.get_buffer(HEADER_SIZE)
	file.close()
	if header_check.size() < HEADER_SIZE or not seq_stable(seq, header_check.decode_u32(8)):
		return _reject("seq_mismatch")
	_decode(records, n_players)
	block_available = true
	last_reject = ""
	last_seq = seq
	return _snapshot

func position(id: String) -> Vector2:
	var entry := _find(id)
	if entry.is_empty():
		return Vector2.ZERO
	return Vector2(entry.get("x", 0.0), entry.get("y", 0.0))

func gyro(id: String) -> Vector3:
	var entry := _find(id)
	if entry.is_empty():
		return Vector3.ZERO
	return Vector3(entry.get("gx", 0.0), entry.get("gy", 0.0), entry.get("gz", 0.0))

func is_visible(id: String) -> bool:
	return _find(id).get("visible", false) == true

func _find(id: String) -> Dictionary:
	for entry in _snapshot:
		if entry.get("id") == id:
			return entry
	return {}

func _reject(reason: String) -> Array:
	stale_reads += 1
	last_reject = reason
	return _snapshot

func _decode(records: PackedByteArray, n_players: int):
	if _snapshot.size() > n_players:
		_snapshot.resize(n_players)
	for i in n_players:
		var base := i * RECORD_SIZE
		var status := records.decode_u32(base + 12)
		var flags := records.decode_u32(base + 16)
		var id := "p%d" % i
		var mismatch := true
		if i < _ids.size():
			var candidate := str(_ids[i])
			if fnv1a(candidate) == records.decode_u32(base + 28):
				id = candidate
				mismatch = false
		var entry: Dictionary
		if i < _snapshot.size():
			entry = _snapshot[i]
		else:
			entry = {}
			_snapshot.append(entry)
		entry["id"] = id
		entry["x"] = records.decode_float(base)
		entry["y"] = records.decode_float(base + 4)
		entry["area"] = records.decode_float(base + 8)
		entry["status"] = status
		entry["flags"] = flags
		entry["buttons"] = records.decode_u32(base + 20)
		entry["gx"] = records.decode_float(base + 32)
		entry["gy"] = records.decode_float(base + 36)
		entry["gz"] = records.decode_float(base + 40)
		entry["visible"] = status == STATUS_VISIBLE
		entry["present"] = (flags & FLAG_DEVICE_PRESENT) != 0
		entry["imu_ok"] = (flags & FLAG_IMU_OK) != 0
		entry["camera_age_ms"] = records.decode_u32(base + 24)
		entry["id_mismatch"] = mismatch

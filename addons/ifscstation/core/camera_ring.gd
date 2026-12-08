class_name IFSCCameraRing
extends RefCounted

## Reader for `station-camerad`'s shared-memory camera ring
## (`/dev/shm/body_estim_camera`), used for a live preview inside a Godot game.
##
## The ring is a 64-byte header followed by `num_slots` RGB8 frames:
##
##   offset  size  field
##   0       4     magic       0xCAC00001
##   4       4     format      1 = RGB8
##   8       4     width
##   12      4     height
##   16      4     stride      width * 3
##   20      4     slot_size   stride * height
##   24      4     num_slots
##   28      4     writer_pid
##   32      8     producer_seq
##
## The writer copies a frame into slot `seq % num_slots` and *then* publishes
## `seq`, so a slot is only stable once the sequence moved past it. `poll()`
## re-reads the header after copying and drops the frame if the sequence moved,
## which is enough: with 3 slots a slot is only reused 3 publishes later.

const MAGIC := 0xCAC00001
const FMT_RGB8 := 1
const HEADER_SIZE := 64

const DEFAULT_PATH := "/dev/shm/body_estim_camera"

var path := DEFAULT_PATH

## The header was readable and valid on the last `poll()`.
var available := false
## False when the last poll had no new frame or was rejected.
var last_reject := ""
## Sequence of the frame currently in `texture()`.
var last_seq := 0
## Frames copied but dropped because the writer advanced mid-copy.
var misses := 0

var width := 0
var height := 0
var num_slots := 0
var slot_size := 0
var stride := 0
var writer_pid := 0

var _image: Image
var _texture: ImageTexture

func _init(ring_path := DEFAULT_PATH):
	path = ring_path

## Copies the newest frame into the texture. Returns true when a new frame was
## decoded; false when nothing changed, the file is missing, or the read was
## rejected (see `available` / `last_reject`).
func poll() -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		available = false
		last_reject = "open_failed"
		return false

	var header := _read_header(file)
	if header.is_empty():
		file.close()
		return false

	var seq: int = header["seq"]
	if seq == 0:
		last_reject = "no_frame"
		file.close()
		return false
	if seq == last_seq:
		last_reject = ""
		file.close()
		return false

	var offset := HEADER_SIZE + (seq % num_slots) * slot_size
	file.seek(offset)
	var data := file.get_buffer(slot_size)
	var check := _read_header(file)
	file.close()

	if data.size() < slot_size:
		available = false
		last_reject = "short_frame"
		return false
	if check.is_empty():
		return false
	if check["seq"] != seq:
		misses += 1
		last_reject = "seq_mismatch"
		return false

	_apply(data, seq)
	available = true
	last_reject = ""
	return true

func texture() -> ImageTexture:
	return _texture

func image() -> Image:
	return _image

func aspect() -> float:
	if width <= 0 or height <= 0:
		return 4.0 / 3.0
	return float(width) / float(height)

func info() -> Dictionary:
	return {
		"available": available,
		"seq": last_seq,
		"width": width,
		"height": height,
		"num_slots": num_slots,
		"writer_pid": writer_pid,
		"last_reject": last_reject,
	}

func _read_header(file: FileAccess) -> Dictionary:
	file.seek(0)
	var raw := file.get_buffer(HEADER_SIZE)
	if raw.size() < HEADER_SIZE:
		available = false
		if last_reject == "":
			last_reject = "short_header"
		return {}
	if raw.decode_u32(0) != MAGIC:
		available = false
		last_reject = "bad_magic"
		return {}
	if raw.decode_u32(4) != FMT_RGB8:
		available = false
		last_reject = "unsupported_format"
		return {}
	var w := raw.decode_u32(8)
	var h := raw.decode_u32(12)
	var st := raw.decode_u32(16)
	var slot := raw.decode_u32(20)
	var slots := raw.decode_u32(24)
	if w == 0 or h == 0 or slots == 0 or slot < w * 3 * h or st != w * 3:
		available = false
		last_reject = "bad_geometry"
		return {}
	width = w
	height = h
	stride = st
	slot_size = slot
	num_slots = slots
	writer_pid = raw.decode_u32(28)
	available = true
	return {"seq": raw.decode_u64(32)}

func _apply(data: PackedByteArray, seq: int) -> void:
	if _image == null or _image.get_width() != width or _image.get_height() != height:
		_image = Image.create_from_data(width, height, false, Image.FORMAT_RGB8, data)
		_texture = ImageTexture.create_from_image(_image)
	else:
		_image.set_data(width, height, false, Image.FORMAT_RGB8, data)
		_texture.update(_image)
	last_seq = seq

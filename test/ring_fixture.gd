extends RefCounted

## Writes synthetic camera-ring files for tests. Mirrors the header that
## `station-camerad` publishes (64-byte header + N RGB8 slots).

const MAGIC := 0xCAC00001
const HEADER := 64

static func write_ring(path: String, opts := {}) -> Dictionary:
	var width: int = opts.get("width", 64)
	var height: int = opts.get("height", 48)
	var slots: int = opts.get("slots", 3)
	var seq: int = opts.get("seq", 1)
	var colour: Color = opts.get("colour", Color(0.2, 0.4, 0.6))
	var magic: int = opts.get("magic", MAGIC)
	var fmt: int = opts.get("format", 1)
	var stride: int = opts.get("stride", width * 3)
	var slot_size: int = opts.get("slot_size", stride * height)
	var size: int = opts.get("size", HEADER + slots * slot_size)
	var fill_header: bool = opts.get("header", true)

	var buf := PackedByteArray()
	buf.resize(size)
	if fill_header and size >= HEADER:
		buf.encode_u32(0, magic)
		buf.encode_u32(4, fmt)
		buf.encode_u32(8, width)
		buf.encode_u32(12, height)
		buf.encode_u32(16, stride)
		buf.encode_u32(20, slot_size)
		buf.encode_u32(24, slots)
		buf.encode_u32(28, 4242)
		buf.encode_u64(32, seq)

	# Paint the slot the reader will pick for `seq` (three bytes per pixel).
	if size > HEADER and slots > 0:
		var offset := HEADER + (seq % slots) * slot_size
		var r := int(round(colour.r * 255.0))
		var g := int(round(colour.g * 255.0))
		var b := int(round(colour.b * 255.0))
		var end := mini(offset + slot_size, size)
		for i in range(offset, end, 3):
			buf[i] = r
			if i + 1 < end:
				buf[i + 1] = g
			if i + 2 < end:
				buf[i + 2] = b

	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(buf)
	file.close()
	return {"width": width, "height": height, "seq": seq, "size": size}

static func channel(colour: Color) -> int:
	return int(round(colour.r * 255.0))

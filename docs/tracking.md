# Tracking API

How to use the SDK to read two-player optical tracking from `station-trackd`, and the demo scene that exercises it on the Raspberry Pi.

`IFSCTracking` reads the daemon's shared-memory block directly on every frame (no socket round-trip, no latency) and only uses the Unix socket for slow health/status queries and live `set_hue` tuning.

## Prerequisites

- `station-trackd` running in camera mode: `trackd --camera --config players.toml`. State block: `/dev/shm/ifscstation/track`. Socket: `$XDG_RUNTIME_DIR/trackd/trackd.sock`.
- `station-camerad` owning the camera and publishing `/dev/shm/body_estim_camera` (the tracker itself stays read-only on the ring).
- The addon installed and enabled (see README "Install").

The scene keeps running with no daemon and no block; `poll()` returns the last good snapshot and `hint_text()`-style fallbacks explain what is missing.

## API reference

### `poll() -> Array`

Non-blocking read of the whole state block. Call it once per frame.

```gdscript
func _process(_delta: float) -> void:
    for entry in IFSCstation.tracking.poll():
        print(entry.id, entry.x, entry.y, entry.status)
```

Each entry:

| key | type | meaning |
|---|---|---|
| `id` | String | player id from the config, resolved through its FNV-1a hash |
| `x`, `y` | float | marker position, `0..1`, origin top-left (`--mirror` is applied by the daemon) |
| `area` | float | blob area as a fraction of the tracking frame |
| `status` | int | `STATUS_UNKNOWN` (0), `STATUS_LOST` (1), `STATUS_VISIBLE` (2) |
| `visible` | bool | `status == STATUS_VISIBLE` |
| `flags` | int | raw record flags |
| `present` | bool | an IFMove is bound to this player |
| `imu_ok` | bool | the bound IFMove has produced a recent report |
| `buttons` | int | bit 0 = button 1 … bit 14 = button 15 |
| `gx`, `gy`, `gz` | float | gyro, degrees per second (zero until M3 lands) |
| `camera_age_ms` | int | age of the camera frame this record came from |
| `id_mismatch` | bool | the record's `id_hash` does not match the id the SDK knows, so `id` fell back to `p<index>` |

`status` semantics: `VISIBLE` means this frame had a matching blob; `LOST` means it had one recently and the daemon is holding the last position; `UNKNOWN` means nothing has been seen since start (position is `0.5, 0.5`).

`poll()` never throws and never allocates a socket. If the block is missing, unreadable, has a bad magic, has an odd (write-in-progress) or unstable sequence, the previous snapshot is returned and `stale_reads` grows.

Block availability:

```gdscript
IFSCstation.tracking.block_available  # bool, false after a rejected read
IFSCstation.tracking.last_reject      # "", "open_failed", "bad_magic", "seq_mismatch", ...
IFSCstation.tracking.stale_reads      # int, monotonic counter
```

### `position(id) -> Vector2` / `gyro(id) -> Vector3` / `is_visible(id) -> bool`

Convenience accessors over the last snapshot. They return `Vector2.ZERO` / `Vector3.ZERO` / `false` for an unknown id.

### `players(force := false) -> Array[String]`

Player ids in block order. Cached for 2 s unless `force` is true, because resolving hashes requires a socket round-trip. Call it once after connecting so `poll()` can name records `p1`/`p2` instead of `p0`/`p1`.

### `set_hue(id, hue, hue_range := -1) -> Dictionary`

Live HSV tuning through the daemon, `await`ed. The daemon rejects an out-of-range hue, a zero/oversized `hue_range`, or a band that overlaps another player's.

```gdscript
await IFSCstation.tracking.set_hue("p1", 95, 12)
```

### `is_available() -> bool` / `status() -> Dictionary`

Synchronous socket probe and awaited daemon status.

```gdscript
if IFSCstation.tracking.is_available():
    var st: Dictionary = await IFSCstation.tracking.status()
    print(st.result.fps, st.result.camera.w, st.result.camera.age_ms)
```

`status` result shape:

```json
{
  "fps": 57.3,
  "camera": {"w": 640, "h": 480, "age_ms": 3, "seq": 18413},
  "players": [{"id": "p1", "visible": true, "status": "visible", "device": "", "present": false, "hue": 120, "hue_range": 14}],
  "errors": []
}
```

### Paths

`state_path` (default `/dev/shm/ifscstation/track`) and `socket_path()` / `set_socket_path(path)`. The `IFSCstation` autoload exposes both as `tracking_state` and `tracking_socket`; set those before first use to point at a non-default daemon.

## Reading model

The producer publishes with a seqlock: `seq` is odd while the block is being written and even when it is complete. The GDScript reader takes a header/records/header double read and rejects the frame unless both sequences are equal **and even**. Without a fence this is best-effort — a torn read costs one frame of slightly stale values, never a crash, and the next `poll()` recovers.

### `IFSCCameraRing` — camera feed preview

`IFSCCameraRing` reads `station-camerad`'s shared-memory ring (`/dev/shm/body_estim_camera`, magic `0xCAC00001`, RGB8, 3 slots) and hands back a Godot texture, so a game can show what the tracker actually sees.

```gdscript
var ring := IFSCCameraRing.new()          # or IFSCstation.camera
func _process(_delta: float) -> void:
    if ring.poll():                        # true only when a new frame arrived
        preview.texture = ring.texture()   # ImageTexture, updated in place
```

`poll()` copies the newest slot, drops the frame if the writer advanced mid-copy (`misses` counter), and keeps returning `false` on a quiet or missing ring. `available`, `last_reject` (`open_failed`, `bad_magic`, `unsupported_format`, `bad_geometry`, `short_frame`, `seq_mismatch`, `no_frame`) and `width`/`height`/`num_slots`/`writer_pid` describe the ring. `image()` is the decoded `Image` behind the texture — use it for pixel reads (headless `ImageTexture.get_image()` keeps the first image it was created with).

The frame is **not** mirrored: tracking coordinates already are, because the daemon applies its `mirror` setting. A preview drawn next to tracked positions must flip x (the demo does).

## Demo scene

`res://demo/tracking_demo.tscn` — one 3D box per player, coloured per player, moved from `poll()`; labels show each player's id, status, position, area, buttons and gyro, plus the daemon line (`fps`, camera geometry/age, state path). A "lost" marker keeps a dimmed box on screen; an `UNKNOWN` one hides it.

A camera preview sits in the bottom-right corner: the live frame plus a crosshair per visible/lost player in that player's colour, a caption with geometry, sequence, frame age and `mirrored`/`raw`, and `unseen: p2` for players with no blob. The caption turns into `(stalled)` when the ring stops publishing and `| ring open_failed` when `camerad` disappears. Press `M` to toggle the mirror.

```bash
godot --path . demo/tracking_demo.tscn
```

Environment overrides, useful without a daemon:

```bash
IFSC_TRACKD_STATE=/tmp/fake_track \\
IFSC_TRACKD_SOCKET=/run/user/1000/trackd/trackd.sock \\
IFSC_CAMERA_RING=/tmp/opencode/static_ring \\
godot --path . demo/tracking_demo.tscn
```

With no state block the scene prints a hint naming the path and keeps running; it does not stop or spam the socket. If the block is readable but its `seq` stops changing for a second, the hint switches to "trackd stopped publishing" while the last snapshot stays on screen.

## Running on the Raspberry Pi

The Vulkan driver on the Pi cannot create a device and the default launch hangs with no output, so use the GL compatibility renderer (Mesa V3D through OpenGL ES 3.1):

```bash
export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0
./ifscstation-tracking-demo.arm64 --rendering-method gl_compatibility --rendering-driver opengl3
```

With `camerad` and `trackd --camera` running, one log line per second reports what the boxes and the preview come from:

```
[tracking-demo] block=ok players=2 p1=(0.174,0.990) LOST p2=(0.500,0.500) UNKNOWN | ring=640x480 seq=166705 | trackd ok    fps 57.9    cam 640x480    age 0 ms    state /dev/shm/ifscstation/track
```

Export it with `godot --headless --path . --export-release "Linux" builds/linux-arm64/ifscstation-tracking-demo.arm64` after pointing `run/main_scene` at the demo scene.

## Testing

```bash
GODOT=/home/luizfern12/Desktop/Godot/Godot_v4.7.2-stable_linux.x86_64
$GODOT --headless --path . -s res://test/test_tracking.gd
```

Expect `51/51 passed`, exit 0, with the live section skipped when `trackd` is not running. The suite covers decode, rejected reads, id hashing, the even-sequence rule, and the demo scene itself (box count, world mapping, `LOST` handling, fallback hints, preview markers and mirroring).

The camera ring reader has its own suite (no daemon, no camera):

```bash
$GODOT --headless --path . -s res://test/test_camera_ring.gd   # 24/24 passed
```

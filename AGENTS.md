# AGENTS.md

Guidance for agents and humans working on `ifscstation-godot-sdk`, the Godot Engine client library for the IFSCstation daemon family. Talks to the same `achievementd` daemon over Unix sockets as the launcher does; mirrors the daemon's JSON-lines IPC protocol.

## Commands
- No build step; validate with the local Godot binary against a live daemon:
  - `GODOT=/home/luizfern12/Desktop/Godot/Godot_v4.7.2-stable_linux.x86_64`
  - `$GODOT --headless --path /tmp/ifscstation-sdk-test -s res://test_achievements.gd` — expect `18/18 passed`, exit 0. The scratch host project copies `addons/` from this repo; re-copy before re-running.
  - Requires the `achievementd.socket` systemd unit active (`systemctl --user is-active achievementd.socket`).
- Tracking needs no daemon for its offline cases:
  - `$GODOT --headless --path . -s res://test/test_tracking.gd` — expect `44/44 passed`, exit 0 (live cases skip when `trackd` is not running).
  - `$GODOT --headless --path . res://demo/tracking_demo.tscn --quit-after 200` — prints one `[tracking-demo]` line per second; with no state block it must report the fallback and keep running.
  - `IFSC_TRACKD_STATE=/tmp/fake_track $GODOT --path . res://demo/tracking_demo.tscn` runs against a synthetic block (`/tmp/opencode/fake_track.py` writes one at 60 Hz).
- After adding a `class_name` script, regenerate the class cache or the autoload breaks with `Could not find type IFSCTracking`: `$GODOT --headless --path . --editor --quit`.
- On the Pi the demo export must run with `--rendering-method gl_compatibility --rendering-driver opengl3` (Vulkan there creates no device and the default launch hangs silently).

## Architecture
Single addon, per-daemon modules:
- `addons/ifscstation/plugin.cfg` + `plugin.gd` — EditorPlugin that registers the `IFSCstation` autoload singleton.
- `ifscstation.gd` — autoload; holds one shared `IFSCConnection` and lazy per-daemon accessors (`achievements` and `tracking` today; `userd`/`camerad` later). `configure(socket_path)` overrides the achievements socket; `tracking_socket`/`tracking_state` override the tracker.
- `core/connection.gd` — `IFSCConnection` (RefCounted, buildless): per-request fresh `StreamPeerUDS`, one `\n`-terminated JSON line in/out, 1s connect + 5s read timeout, closes after each reply. Transport failures return `{ok:false, error_code, error_message}` (codes: `connect_failed`, `write_failed`, `timeout`, `bad_response`).
- `daemons/achievements.gd` — `IFSCAchievements`: `is_available()`, `snapshot(game, username?)`, `unlock(game, ids, username?)`, `event(game, event, count?, username?)`. Omits `username` when empty so the daemon defaults.
- `daemons/tracking.gd` — `IFSCTracking`: `poll()` (per-frame read of `/dev/shm/ifscstation/track`, no socket), `position`/`gyro`/`is_visible(id)`, cached `players(force?)`, awaited `set_hue`/`status`/`is_available`, and `block_available`/`last_reject`/`stale_reads`/`last_seq`. Seqlock readers must require the sequence to be equal across a double read **and even** (odd = write in progress).

## IPC protocol (mirrors `station-achievementd/src/protocol.rs`)
- Socket: `$XDG_RUNTIME_DIR/achievementd/achievementd.sock` (fallback `/tmp/achievementd/achievementd.sock`).
- Framing: `{"v":1,"method":...,"params":{...}}\n` → one response line, then close.
- Success `{"ok":true,"result":...}`; daemon error `{"ok":false,"error":{"code","message"}}`.
- Error codes: `bad_request`, `unknown_game`, `unknown_trophy`, `unknown_event`, `invalid_input`, `internal`.
- `snapshot` result: `game`, `user`, `earned_count`, `total_count`, `trophies[]` (`id`, `title`, `description`, `points`, `earned`, `unlocked_at?`, `needs_events[]`, `counters{}`). The SDK normalizes `unlocked_at`/`needs_events`/`counters` to always-present defaults in `IFSCAchievements.snapshot`.
- Keep shape, verb names and error codes in lockstep with the daemon — do not drop `username`.

## Conventions
- Pure GDScript, no GDExtension, no extra resources, no build step (matches house rule: minimal deps).
- No comments in code unless asked (house rule).
- IDEMPOTENT BY DESIGN: map daemon idempotency — repeated `unlock` returns `already_earned` and mutates nothing; SDK must not add side effects.
- Async: all daemon-facing methods `await` the connection and return `Dictionary`.

## Out of scope (this milestone)
- `userd` and `camerad` accessors (stub pattern only, documented in README).
- Session-manifest discovery (future: the launcher passes the socket/session to games).
- GDExtension/C# wrappers, Windows support (UDS is UNIX only), installer binary.
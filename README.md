# ifscstation-godot-sdk

IFSCstation SDK for Godot Engine. A single Godot addon that talks to the IFSCstation daemons (`achievementd` today; `userd`, `camerad`, `trackingd` planned) over their Unix-domain sockets. Pure GDScript, no GDExtension, no extra dependencies.

## Layout

```
addons/ifscstation/
├── plugin.cfg
├── plugin.gd              # EditorPlugin: registers the IFSCstation autoload singleton
├── ifscstation.gd         # autoload entry point (IFSCstation)
├── core/
│   └── connection.gd      # IFSCConnection — JSON-lines socket client
└── daemons/
    └── achievements.gd    # IFSCAchievements — snapshot / unlock / event
```

## Install

1. Copy `addons/ifscstation/` into your Godot project's `addons/`.
2. Enable **Project > Project Settings > Plugins > IFSCstation SDK** (requires editor restart for the autoload to register). The `IFSCstation` autoload singleton is added automatically by the plugin.
3. Requires Godot 4.1+ (uses `StreamPeerUDS`). Validated against Godot 4.7.2 on Linux + `achievementd`.

## Usage

```gdscript
func _ready() -> void:
    # Socket is resolved at first request; honours $XDG_RUNTIME_DIR.
    # Only call this to point at a non-default socket:
    # IFSCstation.configure("/custom/achievementd.sock")

    if not IFSCstation.achievements.is_available():
        push_warning("achievementd socket not reachable")

    var snap: Dictionary = await IFSCstation.achievements.snapshot("half-life")
    if snap.get("ok") == true:
        print("game: %s, earned %d/%d" % [
            snap.result.game, snap.result.earned_count, snap.result.total_count])
        for t in snap.result.trophies:
            print("%s — earned=%s counters=%s" % [t.id, t.earned, t.counters])

    var u: Dictionary = await IFSCstation.achievements.unlock("half-life", ["headcrab-killer"])
    # u.result.unlocked + u.result.already_earned (both ok; unlock is idempotent)

    var e: Dictionary = await IFSCstation.achievements.event("fnf", "notes-hit", 260)
    # e.result.counters.notes-hit, e.result.unlocked (threshold trophies)
```

All daemon methods are `await`able coroutines (each opens a fresh connection, sends one
request, reads one response, closes). `username` is optional everywhere; when omitted the
daemon defaults to the current user.

For the full API reference (every method, result/error shapes, error codes and patterns),
see [docs/achievements.md](docs/achievements.md).

### Response shape

Success: `{ "ok": true, "result": {...} }`.
Daemon error: `{ "ok": false, "error": { "code": ..., "message": ... } }`.
Transport error (cannot connect / write failed / timeout / invalid response):
`{ "ok": false, "error_code": ..., "error_message": ... }`.

`snapshot` normalizes every trophy so `earned`, `unlocked_at`, `needs_events` and
`counters` are always present with sensible defaults (`false` / `""` / `[]` / `{}`).

### Error codes (daemon)

`bad_request`, `unknown_game`, `unknown_trophy`, `unknown_event`, `invalid_input`, `internal`.

## Implementing more daemons

Copy the `IFSCAchievements` pattern: a `RefCounted` class in `daemons/` that wraps
`IFSCConnection` and exposes `await`-based methods returning Dictionaries. Add a lazy
accessor on the `IFSCstation` autoload (mirroring `achievements` in `ifscstation.gd`).

## Testing

The repo itself is a Godot project with two test entry points in `test/`:

- **UI test scene** (main scene): open the repo in the Godot editor and play it — buttons fire `snapshot`/`unlock`/`event` against the running daemon and print JSON responses.
- **Headless assertion script**: `godot --headless --path . -s res://test/test_achievements.gd` — expects `18/18 passed`, exit 0.

Both require the `achievementd` socket to be reachable (systemd `.socket` unit active).
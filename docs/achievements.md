# Achievements API

How to use the SDK to read and write achievements for an IFSCstation game, backed by the `achievementd` daemon. This is the client-side companion to the daemon's registry: trophies are *defined* in each game's `metadata/achievements.toml`, and the SDK *mutates tracking state* (unlocked ids, event counters) per user.

## Prerequisites

- `achievementd` running with the game installed in the central registry (`~/games/<GameID>/metadata/achievements.toml`). Socket: `$XDG_RUNTIME_DIR/achievementd/achievementd.sock`.
- The addon installed and enabled (see README "Install"). The `IFSCstation` autoload singleton is what you use.

## API reference

All calls return a Dictionary and are coroutines — always `await` them.

### `is_available() -> bool`

Synchronous probe: does the socket accept a connection right now?

```gdscript
if not IFSCstation.achievements.is_available():
    push_warning("achievements daemon not reachable")
```

### `snapshot(game: String, username := "") -> Dictionary`

Full state of one game: every defined trophy, whether it is earned, its unlock timestamp, its event requirements and the user's current counters.

```gdscript
var snap: Dictionary = await IFSCstation.achievements.snapshot("half-life")
if snap.ok:            # Dictionary supports dot access in Godot 4
    print("%s %d/%d" % [snap.result.game, snap.result.earned_count, snap.result.total_count])
```

Result shape:

```json
{
  "game": "half-life",
  "user": "luizfern12",
  "earned_count": 2,
  "total_count": 3,
  "trophies": [
    {
      "id": "vanilla-shack",
      "title": "Vanilla Shack",
      "description": "Find the gas can",
      "points": 10,
      "earned": true,
      "unlocked_at": "2026-09-14T22:30:31Z",
      "needs_events": [ { "event": "secrets-found", "needed": 1 } ],
      "counters": { "secrets-found": 1 }
    }
  ]
}
```

`snapshot` normalizes every trophy so `earned`, `unlocked_at`, `needs_events` and
`counters` always exist (defaults `false` / `""` / `[]` / `{}`). Locked trophies omit
`unlocked_at`; trophies/counters that are absent in the response are filled in by the SDK.

### `unlock(game: String, ids: Array, username := "") -> Dictionary`

Mark trophies as earned. Idempotent: unlocking an already-earned trophy is `ok` and
just reports it in `already_earned` — no error, no state change.

```gdscript
var res: Dictionary = await IFSCstation.achievements.unlock("half-life", ["headcrab-killer"])
if res.ok:
    for id in res.result.unlocked:          # newly earned this call
        print("unlocked:", id)
    for id in res.result.already_earned:    # were already earned
        print("already:", id)
```

Typical workflow: the game calls `snapshot` once at startup to know which trophies are
already earned, and calls `unlock` the first time the player does the thing. You can pass
several ids at once, e.g. a stage-clear that grants `["stage-1-clear", "stage-1-fast"]`.

### `event(game: String, event_name: String, count := 1, username := "") -> Dictionary`

Increment a named counter. `count` defaults to 1. This is how progressive ("hit 250
notes") trophies are tracked: every time the game fires the event, the daemon bumps the
counter and automatically unlocks any trophy whose `needs_events` threshold is now met.

```gdscript
var ev: Dictionary = await IFSCstation.achievements.event("fnf", "notes-hit", 1)
if ev.ok:
    print("notes-hit now", ev.result.counters.get("notes-hit"))
    if ev.result.unlocked.size() > 0:
        print("just unlocked:", ev.result.unlocked)
```

Result shape for both `unlock` and `event`:

```json
{ "ok": true, "result": { "unlocked": ["note-spinner"], "already_earned": [], "counters": { "notes-hit": 250 } } }
```

`event` returns `counters` (all counters for that game after the increment). `unlock`
returns `already_earned`; `event` returns no `already_earned` field.

## Error handling

Every method can fail in two distinct ways. Always check `ok` before reading `result`.

1. **Daemon error** — a well-formed refusal from the daemon:

```json
{ "ok": false, "error": { "code": "unknown_game", "message": "unknown game 'nope'" } }
```

   Codes: `bad_request`, `unknown_game` (game not in registry), `unknown_trophy` (id not
   in that game's `achievements.toml`), `unknown_event` (counter name not referenced by any
   trophy), `invalid_input` (e.g. empty username, `count` 0), `internal`.

2. **Transport error** — could not talk to the socket at all:

```json
{ "ok": false, "error_code": "connect_failed", "error_message": "cannot connect to /run/user/1000/achievementd/achievementd.sock" }
```

   Codes: `connect_failed`, `write_failed`, `timeout` (no reply within 5s), `bad_response`.

Use `has("error_code")` or `get("error_code", "") != ""` to tell the two apart before
looking at the `error` map.

## Usernames

`username` is optional everywhere. When empty, the daemon silently defaults to the
current OS user — this is what a standalone game should normally use. The field exists
for future SIGG profiles; pass it only when you actually have a selected profile.

## Minimizing round-trips

Each call opens a fresh socket connection, sends one line, reads one reply, closes.
The daemon is socket-activated and exits when idle, so this is cheap — but avoid spamming
`event` with tiny increments in a `_process` loop. Coalesce counts and fire at natural
boundaries:

```gdscript
func on_song_finished(notes_hit: int, missed: int) -> void:
    if notes_hit == 0:
        return
    await IFSCstation.achievements.event("fnf", "notes-hit", notes_hit)
    if missed == 0:
        await IFSCstation.achievements.unlock("fnf", ["flawless"])
```

The launcher's trophies screen re-reads this same state, so unlocks made in-game appear
there immediately on the next visit.

## Reference

- Protocol/verb contracts: `station-achievementd/src/protocol.rs`
- Trophy definition format: `station-achievementd/docs/package-spec.md` and the
  `metadata/achievements.toml` of each game in `~/games`.
# LobbySmith Core

LobbySmith Core is a small co-op framework for Godot 4.8: host or join a session over LAN, a Steam lobby or a connection your game brings, share a player list, a small shared state, one scene for everyone and a minimal round flow, all with GDScript only. It needs the standard Godot 4.8 build, no custom engine and no online service. GodotSteam is optional and is not included.

Paid building blocks (proximity voice, carrying, an example game) are planned as "LobbySmith Pro". Core stays free and MIT licensed.

## Your first two-player run in five minutes

1. Copy the folder `addons/lobbysmith_core` into your project's `addons/` folder.
2. Enable the plugin under Project > Project Settings > Plugins. This adds the autoload `LobbySmith`.
3. Create a new scene with a `Control` as its root node and attach a new script with this text:

```gdscript
extends Control

var players := Label.new()


func _ready() -> void:
	var box := VBoxContainer.new()
	add_child(box)
	var hint := Label.new()
	hint.text = "H: host    J: join 127.0.0.1"
	box.add_child(hint)
	players.name = "Players"
	box.add_child(players)
	LobbySmith.session_started.connect(refresh)
	LobbySmith.player_joined.connect(refresh.unbind(1))
	LobbySmith.player_left.connect(refresh.unbind(1))
	LobbySmith.session_ended.connect(refresh.unbind(1))


func host() -> void:
	LobbySmith.host_lan()


func join(ip: String = "127.0.0.1") -> void:
	LobbySmith.join_lan(ip)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key.pressed and not key.echo:
		match key.keycode:
			KEY_H: host()
			KEY_J: join()


func refresh() -> void:
	var names := PackedStringArray()
	for player in LobbySmith.get_players().values():
		names.append(player["name"])
	players.text = "\n".join(names)
```

4. Save the scene. Set the Debug menu's Customize Run Instances to 2 instances. Then run the scene with Run Current Scene (F6), or set it as the main scene first and use Run Project (F5).
5. In one window press H (host), in the other press J (join). Both windows now list two names. The two windows can open exactly on top of each other; drag one aside.

The same script lives in this repository as `tests/quickstart/quickstart.gd`, and an automatic test runs it with two processes.

## API

Everything is on the autoload `LobbySmith`. Players are identified by a peer id; the host always has id 1.

### Session

| Member | Returns | What it does |
| --- | --- | --- |
| `host_lan(port := DEFAULT_PORT)` | `Error` | Starts a LAN server and emits `session_started`. Returns `ERR_ALREADY_IN_USE` if you are already in a session or joining, or the engine's error if the server cannot start (for example the port is taken). |
| `join_lan(ip, port := DEFAULT_PORT)` | `Error` | Starts joining; the result arrives as `session_started` or `join_failed`. Returns `ERR_ALREADY_IN_USE` if you are already in a session or joining, or the engine's error if the client cannot start. |
| `host_peer(peer, code := "")` | `Error` | Hosts over a server your game already opened and emits `session_started`. Hand it over before clients connect. `ERR_INVALID_PARAMETER` unless it is a connected server (unique id 1), `ERR_ALREADY_IN_USE` as for `host_lan`. See `addons/lobbysmith_core/OWN_CONNECTION.md`. |
| `join_peer(peer, code := "")` | `Error` | Joins over a client your game has just created; the result arrives as `session_started` or `join_failed`. `ERR_INVALID_PARAMETER` unless it is still connecting, `ERR_ALREADY_IN_USE` as for `join_lan`. |
| `host_steam()` | `Error` | Opens a Steam lobby with a room code; `OK` means started, the result arrives as `session_started` or `join_failed`. The only error returned is `ERR_ALREADY_IN_USE`; missing GodotSteam comes as `join_failed(STEAM_MISSING)`. |
| `join_steam(code)` | `Error` | Joins the Steam lobby with this room code. Typed or pasted input like `ab-c 2x3` is fine: case, spaces (also non-breaking), tabs, line breaks, hyphens, en dashes and em dashes are ignored. `OK` means started. The only error returned is `ERR_ALREADY_IN_USE`; missing GodotSteam or an unknown code come as `join_failed`. |
| `start_steam()` | `bool` | Starts Steam (or adopts one the game already started) before any session, so invites reach `invite_received`. False without GodotSteam or a running, signed-in Steam client; safe to call again after a failure. |
| `invite_friends()` | `Error` | Opens the Steam overlay's friend list for the current Steam session. `ERR_UNAVAILABLE` outside an active Steam session (also on LAN and while joining). `ERR_CANT_OPEN` while Steam has no overlay for this game (see [Steam](#steam)): show the room code instead. |
| `get_steam_lobby_id()` | `int` | The Steam lobby id of the current session, 0 outside an active Steam session. |
| `is_steam_available()` | `bool` | True when GodotSteam is loaded. |
| `leave()` | `void` | Leaves the session or cancels a join attempt. |
| `send_to_host(message)` | `Error` | Sends one message (a Variant the engine can serialize) to the host; the host's own call emits `message_received` at once. `ERR_UNAVAILABLE` without a session. A client message is stamped with the current scene serial; the host drops it silently if the sender is not yet a player or the scene it was sent for is gone. Messages are reliable and not validated: treat the content as untrusted. |
| `in_progress` | `bool` | Host only, default `false`. While true and the room is full, a joiner gets `JoinError.IN_PROGRESS` instead of `ROOM_FULL`. Reset to false when the session ends. |
| `is_active()` | `bool` | True while you are in a session. |
| `is_host()` | `bool` | True if you are in a session and its host. |
| `get_room_code()` | `String` | The Steam room code, or the code given to `host_peer` / `join_peer`; empty on LAN. |
| `get_players()` | `Dictionary` | `id -> {"name": String, "ready": bool}`, a copy. Names are cleaned by the host (control, zero-width and bidirectional characters removed, trimmed, at most 24 characters; a name that stays empty becomes `Player N`). Zero-width joiners (U+200C, U+200D) are stripped too, which alters some Persian and Indic names and emoji sequences. Names are not unique and not identities: two players can have the same name. The peer id is the identity, use it as the key. |

### Scenes

| Member | Returns | What it does |
| --- | --- | --- |
| `change_scene(path)` | `Error` | Host only: shows this scene to everyone, including late joiners. `OK` means started. Errors: `ERR_UNAVAILABLE` without a session, `ERR_UNAUTHORIZED` if you are not the host, `ERR_BUSY` while a change is running, `ERR_FILE_NOT_FOUND` if the path is not a scene or does not start with `res://` or contains `..`, `./` or a doubled slash (`//`). Clients only load `res://` scenes, so a scene in `user://` is refused. |
| `is_changing_scene()` | `bool` | True from `change_scene` until everyone has the scene or `scene_timeout` passed. |
| `get_scene()` | `Node` | The scene on the stage, or null. |

### Signals

| Signal | What it tells you |
| --- | --- |
| `session_started()` | Host: after hosting. Client: after receiving the player list. |
| `session_ended(reason: EndReason)` | The session is over. |
| `join_failed(error: JoinError)` | A join or host attempt failed. |
| `player_joined(id: int)` | A player joined; emitted on everyone who was already there. |
| `player_left(id: int)` | A player left. |
| `scene_entered()` | The current scene is in place for everyone (or `scene_timeout` passed). Start the game here. |
| `message_received(from: int, message: Variant)` | The host received a message from player `from` via `send_to_host` (also its own). Emitted on the host only. |
| `ready_changed(id: int)` | A player's `ready` flag changed. |
| `invite_received(code: String)` | A friend invite, "Join Game" in the Steam friend list or the launch command line (`+lobbysmith_join <code>`, or Steam's own `+connect_lobby <id>`) led to a valid room code. One click gives one signal, also if Steam reports it twice. The launch line fires once, after the first successful `start_steam()` returned; for a lobby id Core first asks Steam for the lobby's room code. A lobby without a room code of Core is ignored. Core never joins by itself: call `join_steam(code)` if you want to. |

### Enums

| Enum | Values |
| --- | --- |
| `EndReason` | `LEFT`, `HOST_LEFT` |
| `JoinError` | `ROOM_FULL`, `CODE_UNKNOWN`, `STEAM_MISSING`, `TIMEOUT`, `IN_PROGRESS` |

### Settings

| Setting | Default | Meaning |
| --- | --- | --- |
| `max_players` | `8` | Seats in a session, the host included. The Steam lobby itself gets one seat more, see [Steam](#steam). |
| `join_timeout` | `15.0` | Seconds a join attempt may take. |
| `scene_timeout` | `15.0` | Seconds a scene change waits for players who have not reported the scene. |
| `steam_app_id` | `480` | Valve's test app; use your own for a released game. |
| `local_name` | `""` | Name shown to others. Empty: the Steam name on Steam, "Player N" otherwise. |
| `DEFAULT_PORT` | `24565` | Default LAN port (constant). |

### Shared state: `LobbySmith.state`

A small dictionary only the host changes. Values are bool, int, float, String, and Array or Dictionary of those (dictionary keys must be String). Keys that start with `lobbysmith:` are reserved for Core (`LobbySmith.rounds` keeps its round under `lobbysmith:round`): `set_value` refuses them.

| Member | Returns | What it does |
| --- | --- | --- |
| `set_value(key, value)` | `Error` | Host only: sets a value for everyone. Errors: `ERR_UNAUTHORIZED` if you are not the host (including without a session), `ERR_INVALID_PARAMETER` for a value the state does not accept or a key that starts with `lobbysmith:`. |
| `get_value(key, default := null)` | `Variant` | Reads a value. |
| `has(key)` | `bool` | True if the key is set. |
| `get_all()` | `Dictionary` | A copy of everything. |
| `changed(key: String)` | signal | A value changed, on everyone. |

### Rounds: `LobbySmith.rounds`

A minimal round flow, kept in `LobbySmith.state`.

| Member | Returns | What it does |
| --- | --- | --- |
| `start()` | `Error` | Host only: starts the next round. Errors: `ERR_UNAUTHORIZED` if you are not the host (including without a session), `ERR_BUSY` while a round runs. |
| `end(result := null)` | `Error` | Host only: ends the running round with an optional result. Errors: `ERR_UNAUTHORIZED` if you are not the host (including without a session), `ERR_UNAVAILABLE` if no round runs, `ERR_INVALID_PARAMETER` for a result the state does not accept (the round keeps running). |
| `is_running()` | `bool` | True while a round runs. |
| `get_number()` | `int` | The round number; 0 before the first round and without a session. |
| `get_result()` | `Variant` | null while a round runs or when none ended with a result. |
| `started(number: int)` | signal | A round started. |
| `ended(number: int, result: Variant)` | signal | A round ended. |

## Leaving

Core sends only to players it still knows. When two players leave in the same frame, it also checks the connection state on ENet and WebSocket, so it logs no "Unable to send packet" there. For other peer types it cannot check, and Godot may log such a line. Godot's own server relay still can too: it forwards messages between clients. Core does not change `multiplayer.server_relay`. A game without client-to-client messages may set it to `false` before `host_lan`, `host_peer` or `host_steam`.

## Silent connections

On ENet (`host_lan`, or an ENet server you give to `host_peer`) the host keeps at most two connections per address that are still no player after one second (`MAX_SILENT_PER_ADDRESS`, `SILENT_GRACE`) and drops the oldest ones beyond that, so one machine that opens connections and never registers does not hold every seat. This is best effort: a continuous fast flood can still keep free seats blocked, it does not apply to Steam or other peers, and three or more honest players joining at the same moment from one address over a slow link (registration taking longer than about a second) can be dropped and must retry. Connections that never register are dropped after `join_timeout` in any case.

Core switches ENet's packet throttle off on ENet connections (`THROTTLE_*` in `lobbysmith.gd`): under congestion an unreliable packet arrives late instead of being dropped.

## Steam

Steam is optional. Put GodotSteam (a GDExtension) into `addons/godotsteam/` yourself; LobbySmith does not ship it. Start Steam, then call `LobbySmith.host_steam()` on one machine and `LobbySmith.join_steam(code)` with the room code from `LobbySmith.get_room_code()` on the others. Without GodotSteam both report `JoinError.STEAM_MISSING`. For other services, open the connection yourself and use `host_peer` and `join_peer` (see `addons/lobbysmith_core/OWN_CONNECTION.md`).

To receive invites, call `LobbySmith.start_steam()` early (main menu) and connect `invite_received` before it. Core adopts a Steam the game already started with `steamInitEx` or auto-init; a game that used `steamInit()` is not detected, and Core then calls `steamInitEx` again. From the first successful start Core polls Steam itself (also after `leave()`), so the game need not. Only the first start uses `steam_app_id`. During a Steam session the rich presence key `connect` is set (before `session_started`, on host and client); only that `connect` key is removed when the session ends (the game's own rich presence keys stay).

The overlay (and with it `invite_friends()`) needs a game that was started by Steam; on macOS it did not open in a game started from a terminal or the Godot program. For a test, add your exported game to your Steam library as a non-Steam game and start it there. The overlay needs a few seconds after the start. A macOS export with the hardened runtime needs the entitlements "Disable Library Validation" and "Allow DYLD Environment Variables" (from Valve's documentation; the checked build had both).

The Steam lobby has one seat more than `max_players`, up to Steam's limit of 250. No player ever gets it: it lets a joiner reach the host of a full room, which answers `ROOM_FULL` or `IN_PROGRESS`. Do not show the lobby's member limit as the number of players. Known limit: while one surplus joiner is being turned away (or if a broken client stays in the lobby), a second one can get `CODE_UNKNOWN`, or `ROOM_FULL` instead of `IN_PROGRESS`.

`steam_app_id` defaults to 480, Valve's test app. That is for testing only; set your own app id for a released game.

The lobby is public and the room code is only a search filter: it is not a password. Anyone who finds the lobby can try to join until the seats are full, and Core has no password or kick (see `SECURITY.md` in the repository https://github.com/LobbySmith/lobbysmith-core; it is not in the zip).

## Tests

From the project root:

```
godot --headless --path . -s tests/headless/run_all.gd
godot --headless --path . -s tests/headless/run_all.gd -- <name>
```

The first line runs everything, the second one scenario or unit test. A run passes when the last line is `ALL PASS` and the exit code is 0; a log line containing `ERROR` or `WARNING` fails it. Each scenario starts one Godot process per player on the same machine. The runs cover up to 8 players (1 host and 7 clients) over LAN. `own_peer` runs a room of 4 players, and a fifth who is turned away, over WebSocket. Run one test at a time: the ports are fixed.

Steam was checked apart from that: 0.3.0 ran with two Steam accounts on two machines (macOS and Linux, test app id 480, a check scene, one or two runs each). Both directions: hosting, joining by room code, a late joiner, a scene change, `send_to_host`, `IN_PROGRESS`. With the host on macOS only: `IN_PROGRESS` and `ROOM_FULL` for a room that is full from the start, `CODE_UNKNOWN` for a wrong code, "Join Game" in the friend list, both launch lines (given by hand), the overlay and an invite from it (macOS, exported game added to Steam as a non-Steam game).

## Tested and known limits

- Godot: 0.3.0 ran only under Godot 4.8. Godot 4.7 was used for earlier versions.
- Steam, not checked: more than two accounts, two surplus joiners at once, bad connections, rounds over Steam, the overlay on Windows and Linux, adopting a Steam the game already started (only against a fake Steam object), and a real start of the closed game by Steam: with the test app id 480 Steam starts Valve's own game instead. Mixing Core versions between host and clients was not tested.
- Your own connections: `host_peer` and `join_peer` ran only with ENet and WebSocket, on one machine. With ENet, a session with other players ran only through `join_lan`, which uses `join_peer`; `host_peer` with ENet was checked in one process. Rounds and late joining were not run over WebSocket. Epic Online Services (EOSG) never ran.
- The lobby state machine (`transport_steam.gd`) is tested in the automatic run only against a fake Steam object (`test_steam_transport`); nothing automatic runs against real Steam, and the `SteamMultiplayerPeer` is not tested in the automatic run. Open edge: a reply to a cancelled search or lobby creation that arrives after a new attempt started is taken as the new attempt's (Steam gives these replies no id; a late reply to a cancelled join is matched by lobby id and left).
- Linux: the automatic suite ran once on Linux (in a container) with an earlier version and passed. Windows: not checked.
- The quickstart test calls `host()` and `join()` directly; it never presses the H and J keys.
- Real mouse clicks on the buttons of the test scenes are not covered by the automatic runs (the tests trigger the buttons by signal); they are checked by hand.
- Real network latency: all automatic runs are on one machine.
- The five-minute quickstart is estimated at 3 to 4.5 minutes for someone who knows the editor; it was not timed with a stopwatch.
- The three editor menu names in quickstart step 4 appear as text in the Godot 4.7.2 program; they were not clicked in the editor. This was not repeated for 4.8.

## How this is built

Most of this code was written by AI agents. A human reviews it, plays each test scene by hand before a release and decides what ships. The tests are in this repository; run them yourself.

## License

MIT. See `LICENSE`.

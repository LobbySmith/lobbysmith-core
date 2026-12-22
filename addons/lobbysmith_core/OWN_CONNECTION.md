# Bring your own connection

`host_lan` and `host_steam` open the connection for you. `host_peer` and `join_peer` take one that your game opened: a `WebSocketMultiplayerPeer`, a peer from an add-on, or any other `MultiplayerPeer`. Player list, shared state, scenes and rounds are the same calls as on LAN.

## Who owns the peer

Your game creates the peer. After `OK` it belongs to LobbySmith: it is set as `multiplayer.multiplayer_peer` and closed when the session ends. A refused peer is left as it is. Do not set `multiplayer.multiplayer_peer` yourself. End the session with `LobbySmith.leave()`; do not close the peer yourself.

## Two rules

- `host_peer(peer, code)` needs a server that is already running: connected, with unique id 1.
- `join_peer(peer, code)` needs a client you have just created, still connecting. The result arrives as `session_started` or `join_failed`.

Otherwise both return `ERR_INVALID_PARAMETER`; during a session or a join attempt, `ERR_ALREADY_IN_USE`.

## Things to know

- Hand the server over right after you open it, before anyone connects. Core and Godot's multiplayer only learn of players who connect after the hand-over.
- Seats: let the server accept at least one connection more than `max_players`, so a player too many can be told `ROOM_FULL`.
- `code` is yours, for example a room code from your own service. `get_room_code()` returns it. Core does not use it, and finding the server is your job.
- Core's limit for silent connections and its packet throttle setting work on ENet peers only. Other peers get neither; connections that never register are still dropped after `join_timeout`.
- Two players leaving in the same frame: Core checks the connection state for ENet and WebSocket before it sends. For other peer types it cannot, so Godot may log an "Unable to send" style error line then.
- Godot's server relay forwards messages between clients. A game without client-to-client messages may set `multiplayer.server_relay` to `false` before hosting.

## Example: WebSocket

This script ran in the automatic test with one host and up to four clients on one machine (`own_peer`, Godot 4.8). It was not tried over a real network. `ws://` is not encrypted.

```gdscript
extends RefCounted
# Host and join LobbySmith over WebSocket. Needs the autoload LobbySmith.


static func host(port: int, code: String) -> Error:
	var server := WebSocketMultiplayerPeer.new()
	var error := server.create_server(port)
	if error != OK:
		return error
	return LobbySmith.host_peer(server, code)


static func join(url: String, code: String) -> Error:
	var client := WebSocketMultiplayerPeer.new()
	var error := client.create_client(url)
	if error != OK:
		return error
	return LobbySmith.join_peer(client, code)
```

On the host call `host(8000, "ROOM1")`, on the others `join("ws://192.168.1.20:8000", "ROOM1")` with the host's address. Connect `session_started` and `join_failed` before you call them.

## Epic Online Services (not tested)

LobbySmith does not include or test any Epic code. Read Epic's developer agreement yourself before you ship their SDK.

Nothing in this section was run. It is read from the documentation of the add-on [EOSG](https://github.com/3ddelano/epic-online-services-godot) (MIT, version 3.1.0 of 17 December 2026, marked "unstable" by its publisher). Check that documentation before you build on these steps.

1. Create an Epic developer account and a product in Epic's Developer Portal, and copy its IDs.
2. Install EOSG yourself and enable the plugin.
3. Set up and log in: `HPlatform.setup_eos_async(credentials)` with your IDs in an `HCredentials`, then for example `HAuth.login_anonymous_async(name)`. Two copies on one computer log in as the same anonymous player.
4. Do not use EOSG's `HMultiplayer` together with LobbySmith: it sets `multiplayer.multiplayer_peer` itself. Use `HLobbies` and `EOSGMultiplayerPeer`.
5. Host: create an `EOSGMultiplayerPeer`, call `create_server(socket_id)` (1 to 32 letters and digits, the same for everyone) and hand it to `LobbySmith.host_peer(peer, code)`.
6. Then create the lobby with `HLobbies.create_lobby_async` and store the room code in its `attributes`. Set `max_players` to `LobbySmith.max_players + 1`, so a player too many can still connect and hear `ROOM_FULL`, and set `allow_host_migration` to `false`: Core has no host migration.
7. Join: find the lobby with `HLobbies.search_by_attribute_async` and your code, and join it with `HLobbies.join_async`. A new lobby can take a few seconds to show up in searches.
8. Create an `EOSGMultiplayerPeer`, call `create_client(socket_id, lobby.owner_product_user_id)` and hand it to `LobbySmith.join_peer(peer, code)`.

The EOSG lobby is yours: LobbySmith does not create, update or leave it. Do that when the session starts and ends.

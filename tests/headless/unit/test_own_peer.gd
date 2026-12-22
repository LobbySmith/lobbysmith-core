extends SceneTree
# host_peer and join_peer: a session over a connection the game brings. One process, real ENet
# peers. LobbySmith is added to root per case; the autoload shares root's `multiplayer` but stays
# idle. Server ports are free ports (0), so parallel runs do not collide.

const LS := preload("res://addons/lobbysmith_core/lobbysmith.gd")
const DEAD_PORT := 9   # nobody listens: a client to it stays CONNECTING

# A connected server without a network: the test emits peer_connected itself, so it can reuse
# an id, and records whom Core disconnects.
class ScriptedServer extends MultiplayerPeerExtension:
	var dropped := []

	func _get_connection_status() -> int:
		return CONNECTION_CONNECTED

	func _get_unique_id() -> int:
		return 1

	func _is_server() -> bool:
		return true

	func _is_server_relay_supported() -> bool:
		return false

	func _disconnect_peer(id: int, _force: bool) -> void:
		dropped.append(id)

	func _poll() -> void:
		pass

	func _close() -> void:
		pass

	func _get_available_packet_count() -> int:
		return 0

	func _get_max_packet_size() -> int:
		return 1 << 24

	func _set_target_peer(_id: int) -> void:
		pass

	func _set_transfer_channel(_channel: int) -> void:
		pass

	func _get_transfer_channel() -> int:
		return 0

	func _set_transfer_mode(_mode: int) -> void:
		pass

	func _get_transfer_mode() -> int:
		return TRANSFER_MODE_RELIABLE

	func _put_packet_script(_buffer: PackedByteArray) -> Error:
		return OK


var _failures := 0
var ls: LS
var started := 0


func _initialize() -> void:
	await process_frame   # root is not ready for add_child before this
	_host_refused()
	_host_and_leave()
	_join_refused()
	_join_and_leave()
	await _connected_client()
	await _reused_id()
	if _failures == 0:
		print("RESULT: PASS")
	quit(0 if _failures == 0 else 1)


func _setup() -> void:
	ls = LS.new()
	ls.name = "LS"
	started = 0
	ls.session_started.connect(func(): started += 1)
	root.add_child(ls)


func _teardown() -> void:
	ls.leave()
	root.remove_child(ls)
	ls.free()


func _server() -> ENetMultiplayerPeer:
	var peer := ENetMultiplayerPeer.new()
	check(peer.create_server(0, 8) == OK, "create_server")
	return peer


func _client(port := DEAD_PORT) -> ENetMultiplayerPeer:
	var peer := ENetMultiplayerPeer.new()
	check(peer.create_client("127.0.0.1", port) == OK, "create_client")
	return peer


func _host_refused() -> void:
	_setup()
	check(ls.host_peer(null) == ERR_INVALID_PARAMETER, "null host")
	check(ls.host_peer(OfflineMultiplayerPeer.new()) == ERR_INVALID_PARAMETER, "offline peer is no server")
	check(ls.host_peer(ENetMultiplayerPeer.new()) == ERR_INVALID_PARAMETER, "a closed peer cannot host")
	var client := _client()
	check(ls.host_peer(client) == ERR_INVALID_PARAMETER, "a client cannot host")
	check(client.get_connection_status() != MultiplayerPeer.CONNECTION_DISCONNECTED, "a refused peer stays open")
	check(not ls.is_active() and ls.get_players().is_empty() and started == 0, "refused: no session")
	check(ls.multiplayer.multiplayer_peer != client, "refused: peer not adopted")
	client.close()
	_teardown()


func _host_and_leave() -> void:
	_setup()
	var server := _server()
	check(ls.host_peer(server, "ABC23") == OK, "host")
	check(ls.is_active() and ls.is_host() and started == 1, "active host")
	check(ls.multiplayer.multiplayer_peer == server, "peer adopted")
	check(ls.get_room_code() == "ABC23", "code")
	check(ls.get_players().keys() == [1], "roster")
	var second := ENetMultiplayerPeer.new()
	check(ls.host_peer(second) == ERR_ALREADY_IN_USE, "second host")
	check(ls.host_peer(null) == ERR_ALREADY_IN_USE, "in use before invalid: host")
	check(ls.join_peer(null) == ERR_ALREADY_IN_USE, "in use before invalid: join")
	ls.leave()
	check(server.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED, "leave closes it")
	check(ls.get_room_code() == "", "code gone")
	_teardown()


func _join_refused() -> void:
	_setup()
	check(ls.join_peer(null) == ERR_INVALID_PARAMETER, "null join")
	var closed := _server()
	closed.close()
	check(ls.join_peer(closed) == ERR_INVALID_PARAMETER, "a closed peer cannot join")
	var server := _server()
	check(ls.join_peer(server) == ERR_INVALID_PARAMETER, "a server cannot join")
	check(server.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED, "a refused peer stays open: join")
	check(ls.multiplayer.multiplayer_peer != server, "refused: peer not adopted: join")
	server.close()
	# Nothing is left joining after the refusals.
	var good := _server()
	check(ls.host_peer(good) == OK, "host after refusals")
	_teardown()


func _join_and_leave() -> void:
	_setup()
	var client := _client()
	check(ls.join_peer(client, "ABC23") == OK, "join")
	check(not ls.is_active() and ls.multiplayer.multiplayer_peer == client, "joining, not yet active")
	check(ls.get_room_code() == "ABC23", "join code")
	check(started == 0, "join: no session_started yet")
	check(ls.join_peer(null) == ERR_ALREADY_IN_USE, "second join while joining")
	check(ls.host_peer(null) == ERR_ALREADY_IN_USE, "host while joining")
	ls.leave()
	check(client.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED, "leave closes the joining peer")
	check(ls.get_room_code() == "", "join code gone")
	_teardown()


func _connected_client() -> void:
	_setup()
	var server := _server()
	var client := _client(server.host.get_local_port())
	var deadline := Time.get_ticks_msec() + 5000
	while client.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED \
			and Time.get_ticks_msec() < deadline:
		server.poll()
		client.poll()
		await process_frame
	check(client.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED, "client connected")
	check(ls.join_peer(client) == ERR_INVALID_PARAMETER, "a connected client cannot join")
	check(ls.host_peer(client) == ERR_INVALID_PARAMETER, "a connected client cannot host")
	check(client.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED, "connected client stays open")
	check(not ls.is_active(), "connected client: no session")
	client.close()
	server.close()
	_teardown()


# The timer for a connection must not outlive its session: a peer type may hand out the same
# id again after the host left and hosted anew.
func _reused_id() -> void:
	_setup()
	ls.join_timeout = 0.5
	var first := ScriptedServer.new()
	check(ls.host_peer(first) == OK, "host a scripted server")
	first.peer_connected.emit(2)
	await create_timer(0.3).timeout
	ls.leave()
	var second := ScriptedServer.new()
	check(ls.host_peer(second) == OK, "host again")
	second.peer_connected.emit(2)
	await create_timer(0.35).timeout   # past the first session's timer, before the second's
	check(second.dropped.is_empty(), "an earlier session's timer leaves the new peer alone")
	await create_timer(0.4).timeout
	check(second.dropped == [2], "a silent peer of the running session is dropped")
	check(first.dropped.is_empty(), "nothing is dropped on the closed peer")
	_teardown()


func check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("RESULT: FAIL ", what)

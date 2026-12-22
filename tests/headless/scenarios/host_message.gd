extends RefCounted
# send_to_host: a client message reaches the host; the host's own message is delivered
# at once; a message stamped with a scene that is gone, or sent by a player who is not
# admitted yet, is dropped without any error line. The stale and pending messages are
# sent through the RPC directly, because send_to_host always stamps the current serial.
# Order is state-driven: the reliable channel keeps the client's order (the sentinel
# n=4 follows the stale n=2). The pending joiner has no ordered sentinel (it is never
# admitted), so the host waits a bounded 1.5 s after its peer connected.

const ROOM := "res://tests/headless/fixtures/room.tscn"
const ROOM_B := "res://tests/headless/fixtures/room_b.tscn"


func _flag(peer: Node) -> String:
	return "user://host_message_serial_%d" % peer.port


func run(peer: Node) -> void:
	var lobbysmith: Node = peer.get_node("/root/LobbySmith")
	match peer.role:
		"host":
			await run_host(peer, lobbysmith)
		"client":
			await run_client(peer, lobbysmith)
		"extra":
			await run_extra(peer, lobbysmith)


func run_host(peer: Node, lobbysmith: Node) -> void:
	DirAccess.remove_absolute(_flag(peer))
	if lobbysmith.send_to_host(1) != ERR_UNAVAILABLE:
		peer.fail_and_quit("send_to_host without a session must be ERR_UNAVAILABLE")
		return
	var got := []
	lobbysmith.message_received.connect(func(from, message): got.append([from, message]))
	if lobbysmith.host_lan(peer.port) != OK:
		peer.fail_and_quit("host_lan failed")
		return
	if not await peer.wait_until(func(): return lobbysmith.get_players().size() == 2, 20.0):
		peer.fail_and_quit("client never joined")
		return
	var client_id := 0
	for id in lobbysmith.get_players():
		if id != 1:
			client_id = id
	var entered := [false]
	lobbysmith.scene_entered.connect(func(): entered[0] = true)
	if lobbysmith.change_scene(ROOM) != OK or not await peer.wait_until(func(): return entered[0], 10.0):
		peer.fail_and_quit("room did not come up")
		return
	peer.broadcast("room")
	if not await peer.wait_until(func(): return got.size() == 1, 10.0):
		peer.fail_and_quit("client message never arrived")
		return
	if got != [[client_id, {"n": 1}]]:
		peer.fail_and_quit("first message wrong: %s" % [got])
		return
	if lobbysmith.send_to_host("self") != OK or got.size() != 2 or got[1] != [1, "self"]:
		peer.fail_and_quit("own message not delivered at once: %s" % [got])
		return
	# The client's old serial is the one of this scene; it is stale after the change.
	entered[0] = false
	if lobbysmith.change_scene(ROOM_B) != OK or not await peer.wait_until(func(): return entered[0], 10.0):
		peer.fail_and_quit("room_b did not come up")
		return
	peer.broadcast("room_b")
	if not await peer.wait_until(func(): return got.size() >= 3, 10.0):
		peer.fail_and_quit("sentinel never arrived: %s" % [got])
		return
	if got.size() != 3 or got[2] != [client_id, {"n": 4}]:
		peer.fail_and_quit("stale message got through or order wrong: %s" % [got])
		return
	# Pending joiner: connects while a scene is up, so it waits in the pending list.
	var extra_connected := [false]
	peer.multiplayer.peer_connected.connect(func(id): extra_connected[0] = extra_connected[0] or id != client_id)
	var marker := FileAccess.open(_flag(peer), FileAccess.WRITE)
	marker.store_string(str(lobbysmith._stage.get_serial()))
	marker.close()
	if not await peer.wait_until(func(): return extra_connected[0], 30.0):
		peer.fail_and_quit("extra never connected")
		return
	await peer.get_tree().create_timer(1.5).timeout
	if got.size() != 3:
		peer.fail_and_quit("message of a pending joiner got through: %s" % [got])
		return
	lobbysmith.leave()
	await peer.get_tree().create_timer(1.0).timeout
	peer.pass_and_quit()


func run_client(peer: Node, lobbysmith: Node) -> void:
	if lobbysmith.join_lan("127.0.0.1", peer.port) != OK:
		peer.fail_and_quit("join_lan failed")
		return
	if not await peer.wait_checkpoint("room", 30.0):
		peer.fail_and_quit("no room checkpoint")
		return
	if not await peer.wait_until(func(): return lobbysmith.get_scene() != null and lobbysmith.get_scene().name == "Room", 10.0):
		peer.fail_and_quit("client never got the room")
		return
	var old_serial: int = lobbysmith._stage.get_serial()
	if lobbysmith.send_to_host({"n": 1}) != OK:
		peer.fail_and_quit("send_to_host failed")
		return
	if not await peer.wait_checkpoint("room_b", 30.0):
		peer.fail_and_quit("no room_b checkpoint")
		return
	if not await peer.wait_until(func(): return lobbysmith.get_scene() != null and lobbysmith.get_scene().name == "RoomB", 10.0):
		peer.fail_and_quit("client never got room_b")
		return
	lobbysmith._to_host.rpc_id(1, old_serial, {"n": 2})
	lobbysmith.send_to_host({"n": 4})
	var ended := [false]
	lobbysmith.session_ended.connect(func(_reason): ended[0] = true)
	if not await peer.wait_until(func(): return ended[0], 30.0):
		peer.fail_and_quit("no session_ended after host left")
		return
	peer.pass_and_quit()


## Joins once the host is on room_b and sends a message stamped with the valid serial
## before it is admitted; the host must drop it.
func run_extra(peer: Node, lobbysmith: Node) -> void:
	if not await peer.wait_until(func(): return FileAccess.file_exists(_flag(peer)) and FileAccess.get_file_as_string(_flag(peer)) != "", 40.0):
		peer.fail_and_quit("host never wrote the serial")
		return
	var serial := int(FileAccess.get_file_as_string(_flag(peer)))
	if lobbysmith.join_lan("127.0.0.1", peer.port) != OK:
		peer.fail_and_quit("join_lan failed")
		return
	# Connected after Core's own handler, so the registration goes out first.
	peer.multiplayer.connected_to_server.connect(func(): lobbysmith._to_host.rpc_id(1, serial, {"n": 3}))
	await peer.get_tree().create_timer(3.0).timeout
	peer.pass_and_quit()

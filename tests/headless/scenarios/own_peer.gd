extends RefCounted
# A session without ENet: every peer brings its own WebSocketMultiplayerPeer to host_peer /
# join_peer. Scene, state and send_to_host work; a fifth player is turned away with ROOM_FULL;
# two clients leaving in the same host frame give two player_left and no error line; the
# last client hears HOST_LEFT once.
# The extra is not connected to the host until it tries, so no checkpoints reach it: it waits
# for a marker file the host writes once the room is full.

const ROOM := "res://tests/headless/fixtures/room.tscn"
# The code block of OWN_CONNECTION.md: it opens the peers and calls host_peer / join_peer.
const Example := preload("res://tests/headless/fixtures/own_connection_example.gd")


func _flag(peer: Node) -> String:
	return "user://own_peer_full_%d" % peer.port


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
	var joined := []
	var left_ids := []
	var messages := []
	var entered := [false]
	lobbysmith.player_joined.connect(func(id): joined.append(id))
	lobbysmith.player_left.connect(func(id): left_ids.append(id))
	lobbysmith.message_received.connect(func(from, message): messages.append([from, message]))
	lobbysmith.scene_entered.connect(func(): entered[0] = true)
	lobbysmith.max_players = 4
	# The engine's own relay logs an error line for a dead peer; Core's part is what is tested.
	peer.multiplayer.server_relay = false
	var error: Error = Example.host(peer.port, "OWN")
	if error != OK:
		peer.fail_and_quit("host gave %d" % error)
		return
	if lobbysmith.get_room_code() != "OWN":
		peer.fail_and_quit("host room code is '%s'" % lobbysmith.get_room_code())
		return
	if not await peer.wait_until(func(): return lobbysmith.get_players().size() == 4, 20.0):
		peer.fail_and_quit("roster never reached 4, has %d" % lobbysmith.get_players().size())
		return
	var seated: Array = lobbysmith.get_players().keys()
	var clients := seated.filter(func(id): return id != 1)
	clients.sort()

	if lobbysmith.change_scene(ROOM) != OK:
		peer.fail_and_quit("change_scene failed")
		return
	if not await peer.wait_until(func(): return entered[0], 10.0):
		peer.fail_and_quit("no scene_entered")
		return
	lobbysmith.state.set_value("k", 7)
	peer.broadcast("state")
	var problem: String = await peer.collect_reports("state", 3, 15.0)
	if problem != "":
		peer.fail_and_quit(problem)
		return
	if not await peer.wait_until(func(): return messages.size() >= 3, 10.0):
		peer.fail_and_quit("only %d messages arrived" % messages.size())
		return
	var senders := []
	for entry in messages:
		# Each client names its own id, so a wrong `from` shows up.
		if entry[1] != ["hi", entry[0]]:
			peer.fail_and_quit("message %s came from %d" % [entry[1], entry[0]])
			return
		senders.append(entry[0])
	senders.sort()
	if senders != clients:
		peer.fail_and_quit("messages from %s, expected %s" % [senders, clients])
		return

	# The fifth player: let it try now that the room is full.
	var turned_away := [0]
	peer.multiplayer.peer_disconnected.connect(func(id):
		if not seated.has(id):
			turned_away[0] += 1)
	FileAccess.open(_flag(peer), FileAccess.WRITE).close()
	if not await peer.wait_until(func(): return turned_away[0] >= 1, 20.0):
		peer.fail_and_quit("the fifth player was never turned away")
		return
	if lobbysmith.get_players().size() != 4 or joined.size() != 3 or not left_ids.is_empty():
		peer.fail_and_quit("after the fifth: %d players, joined %s, left %s" % [lobbysmith.get_players().size(), joined, left_ids])
		return

	peer.broadcast("go")
	# Block so both disconnects arrive in one poll.
	OS.delay_msec(800)
	if not await peer.wait_until(func(): return lobbysmith.get_players().size() == 2, 10.0):
		peer.fail_and_quit("roster did not shrink to 2")
		return
	var gone := seated.filter(func(id): return not lobbysmith.get_players().has(id))
	gone.sort()
	left_ids.sort()
	if gone.size() != 2 or left_ids != gone:
		peer.fail_and_quit("player_left %s, expected %s" % [left_ids, gone])
		return
	peer.broadcast("after")
	problem = await peer.collect_reports("after", 1, 10.0)
	if problem != "":
		peer.fail_and_quit(problem)
		return
	lobbysmith.leave()
	await peer.get_tree().create_timer(1.0).timeout
	peer.pass_and_quit()


func run_client(peer: Node, lobbysmith: Node) -> void:
	var left_ids := []
	var ended := []
	var entered := [false]
	lobbysmith.player_left.connect(func(id): left_ids.append(id))
	lobbysmith.session_ended.connect(func(reason): ended.append(reason))
	lobbysmith.scene_entered.connect(func(): entered[0] = true)
	var code := "CODE%d" % peer.index
	var error: Error = Example.join("ws://127.0.0.1:%d" % peer.port, code)
	if error != OK:
		peer.fail_and_quit("join gave %d" % error)
		return
	if not await peer.wait_checkpoint("state", 30.0):
		peer.fail_and_quit("no state checkpoint")
		return
	var complete := func():
		return entered[0] and lobbysmith.get_players().size() == 4 and lobbysmith.state.get_value("k") == 7
	await peer.wait_until(complete, 10.0)
	var ok: bool = complete.call() and lobbysmith.get_room_code() == code
	peer.report("state", ok, "client: entered %s, %d players, k %s, code '%s'" % [entered[0], lobbysmith.get_players().size(), lobbysmith.state.get_value("k"), lobbysmith.get_room_code()])
	if lobbysmith.send_to_host(["hi", peer.multiplayer.get_unique_id()]) != OK:
		peer.fail_and_quit("send_to_host failed")
		return
	if not await peer.wait_checkpoint("go", 30.0):
		peer.fail_and_quit("no go checkpoint")
		return
	if peer.index == 1 or peer.index == 2:
		lobbysmith.leave()
		peer.pass_and_quit()
		return
	if not await peer.wait_checkpoint("after", 20.0):
		peer.fail_and_quit("no after checkpoint")
		return
	ok = lobbysmith.get_players().size() == 2 and left_ids.size() == 2
	peer.report("after", ok, "client sees %d players, %d left signals" % [lobbysmith.get_players().size(), left_ids.size()])
	if not await peer.wait_until(func(): return not ended.is_empty(), 15.0):
		peer.fail_and_quit("no session_ended after host left")
		return
	await peer.get_tree().create_timer(0.5).timeout
	if ended != [lobbysmith.EndReason.HOST_LEFT]:
		peer.fail_and_quit("expected one HOST_LEFT, got %s" % [ended])
		return
	peer.pass_and_quit()


## Tries once the room is full and must hear ROOM_FULL, once, and nothing else.
func run_extra(peer: Node, lobbysmith: Node) -> void:
	var signals := []
	lobbysmith.join_failed.connect(func(error): signals.append("failed:%d" % error))
	lobbysmith.session_started.connect(func(): signals.append("started"))
	lobbysmith.session_ended.connect(func(reason): signals.append("ended:%d" % reason))
	if not await peer.wait_until(func(): return FileAccess.file_exists(_flag(peer)), 40.0):
		peer.fail_and_quit("the room never filled")
		return
	if Example.join("ws://127.0.0.1:%d" % peer.port, "FIFTH") != OK:
		peer.fail_and_quit("join failed")
		return
	await peer.wait_until(func(): return not signals.is_empty(), 10.0)
	# The host drops the connection after the reason; nothing more may come of that.
	await peer.get_tree().create_timer(1.0).timeout
	if signals != ["failed:%d" % lobbysmith.JoinError.ROOM_FULL]:
		peer.fail_and_quit("fifth player got %s, expected ROOM_FULL" % [signals])
		return
	if lobbysmith.is_active():
		peer.fail_and_quit("fifth player is active after rejection")
		return
	peer.pass_and_quit()

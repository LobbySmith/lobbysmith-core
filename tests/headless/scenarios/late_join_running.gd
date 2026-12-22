extends RefCounted
# A game that shrank max_players to the seated players and is running: a newcomer
# gets IN_PROGRESS while in_progress is set, ROOM_FULL once it is cleared.
# Extras are not connected to the host, so no checkpoints reach them. The order is
# driven by state instead: the host reacts to rejected connections it observes,
# extra 2 starts joining only once extra 1 has left a marker file, and both extras
# retry until they get the answer they need.


func _flag(peer: Node) -> String:
	return "user://late_join_running_extra1_done_%d" % peer.port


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
	lobbysmith.max_players = 2
	lobbysmith.in_progress = true
	if lobbysmith.host_lan(peer.port) != OK:
		peer.fail_and_quit("host_lan failed")
		return
	if not await peer.wait_until(func(): return lobbysmith.get_players().size() == 2, 20.0):
		peer.fail_and_quit("client never joined")
		return
	var seated: Array = lobbysmith.get_players().keys()
	# Ids that connected after the flag was cleared; [flag cleared, those ids, rejected ones]
	var watch := [false, [], 0]
	peer.multiplayer.peer_connected.connect(func(id):
		if watch[0]:
			watch[1].append(id))
	peer.multiplayer.peer_disconnected.connect(func(id):
		if not seated.has(id) and (not watch[0] or watch[1].has(id)):
			watch[2] += 1)
	peer.broadcast("go")
	if not await peer.wait_until(func(): return watch[2] >= 1, 30.0):
		peer.fail_and_quit("extra 1 was never turned away")
		return
	lobbysmith.in_progress = false
	watch[0] = true
	watch[2] = 0
	peer.broadcast("go2")
	if not await peer.wait_until(func(): return watch[2] >= 1, 30.0):
		peer.fail_and_quit("extra 2 was never turned away")
		return
	if lobbysmith.get_players().size() != 2:
		peer.fail_and_quit("roster changed to %d" % lobbysmith.get_players().size())
		return
	lobbysmith.in_progress = true
	lobbysmith.leave()
	if lobbysmith.in_progress:
		peer.fail_and_quit("in_progress still true after leave()")
		return
	await peer.get_tree().create_timer(1.0).timeout
	peer.pass_and_quit()


func run_client(peer: Node, lobbysmith: Node) -> void:
	var ended := [false]
	lobbysmith.session_ended.connect(func(_reason): ended[0] = true)
	if lobbysmith.join_lan("127.0.0.1", peer.port) != OK:
		peer.fail_and_quit("join_lan failed")
		return
	if not await peer.wait_checkpoint("go2", 30.0):
		peer.fail_and_quit("no go2 checkpoint")
		return
	if not await peer.wait_until(func(): return ended[0], 30.0):
		peer.fail_and_quit("no session_ended after host left")
		return
	peer.pass_and_quit()


## Extra 1 must get IN_PROGRESS, extra 2 (joins after extra 1 is done) must get ROOM_FULL.
## An answer for the other case is retried until the host has switched; admission never is.
func run_extra(peer: Node, lobbysmith: Node) -> void:
	var first: bool = peer.index == peer.total
	var wanted: int = lobbysmith.JoinError.IN_PROGRESS if first else lobbysmith.JoinError.ROOM_FULL
	var result := [""]
	lobbysmith.join_failed.connect(func(error): result[0] = "failed:%d" % error)
	lobbysmith.session_started.connect(func(): result[0] = "started")
	if not first and not await peer.wait_until(func(): return FileAccess.file_exists(_flag(peer)), 30.0):
		peer.fail_and_quit("extra 1 never finished")
		return
	var deadline := Time.get_ticks_msec() + 30000
	while result[0] != "failed:%d" % wanted:
		if Time.get_ticks_msec() > deadline:
			peer.fail_and_quit("extra %d never got failed:%d, last '%s'" % [peer.index, wanted, result[0]])
			return
		if result[0] == "started":
			peer.fail_and_quit("extra %d was admitted to a full room" % peer.index)
			return
		result[0] = ""
		if lobbysmith.join_lan("127.0.0.1", peer.port) != OK:
			peer.fail_and_quit("join_lan failed")
			return
		await peer.wait_until(func(): return result[0] != "", 10.0)
		await peer.get_tree().create_timer(0.3).timeout
	if first:
		FileAccess.open(_flag(peer), FileAccess.WRITE).close()
	peer.pass_and_quit()

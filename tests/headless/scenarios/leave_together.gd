extends RefCounted
# Two clients leave in the same host frame. Core must not send to the one whose
# connection is already dead: no "Unable to send packet" line from Core.

const ROOM := "res://tests/headless/fixtures/room.tscn"


func run(peer: Node) -> void:
	var lobbysmith: Node = peer.get_node("/root/LobbySmith")
	var left_ids := []
	var ended := []
	lobbysmith.player_left.connect(func(id): left_ids.append(id))
	lobbysmith.session_ended.connect(func(reason): ended.append(reason))
	if peer.role == "host":
		# The engine's own relay logs the same line for the dead peer; Core's part is what is tested.
		peer.multiplayer.server_relay = false
		if lobbysmith.host_lan(peer.port) != OK:
			peer.fail_and_quit("host_lan failed")
			return
		if not await peer.wait_until(func(): return lobbysmith.get_players().size() == 4, 20.0):
			peer.fail_and_quit("roster never reached 4")
			return
		var before: Array = lobbysmith.get_players().keys()
		var entered := [false]
		lobbysmith.scene_entered.connect(func(): entered[0] = true)
		if lobbysmith.change_scene(ROOM) != OK:
			peer.fail_and_quit("change_scene failed")
			return
		if not await peer.wait_until(func(): return entered[0], 10.0):
			peer.fail_and_quit("no scene_entered")
			return
		peer.broadcast("go")
		# Block so both disconnects arrive in one poll.
		OS.delay_msec(800)
		if not await peer.wait_until(func(): return lobbysmith.get_players().size() == 2, 10.0):
			peer.fail_and_quit("roster did not shrink to 2")
			return
		var gone := before.filter(func(id): return not lobbysmith.get_players().has(id))
		gone.sort()
		left_ids.sort()
		if gone.size() != 2 or left_ids != gone:
			peer.fail_and_quit("player_left %s, expected %s" % [left_ids, gone])
			return
		peer.broadcast("after")
		var problem: String = await peer.collect_reports("after", 1, 10.0)
		if problem != "":
			peer.fail_and_quit(problem)
			return
		lobbysmith.leave()
		await peer.get_tree().create_timer(1.0).timeout
		peer.pass_and_quit()
	else:
		if lobbysmith.join_lan("127.0.0.1", peer.port) != OK:
			peer.fail_and_quit("join_lan failed")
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
		var ok: bool = lobbysmith.get_players().size() == 2 and left_ids.size() == 2
		peer.report("after", ok, "client sees %d players, %d left signals" % [lobbysmith.get_players().size(), left_ids.size()])
		if not await peer.wait_until(func(): return not ended.is_empty(), 15.0):
			peer.fail_and_quit("no session_ended after host left")
			return
		peer.pass_and_quit()

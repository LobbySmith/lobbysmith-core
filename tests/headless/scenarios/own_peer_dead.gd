extends RefCounted
# Single process: a client peer that nobody answers gives exactly one join_failed(TIMEOUT),
# and the next session over a fresh server works.


func run(peer: Node) -> void:
	var lobbysmith: Node = peer.get_node("/root/LobbySmith")
	var signals := []
	lobbysmith.session_started.connect(func(): signals.append("started"))
	lobbysmith.session_ended.connect(func(reason): signals.append("ended:%d" % reason))
	lobbysmith.join_failed.connect(func(error): signals.append("failed:%d" % error))
	lobbysmith.join_timeout = 2.0
	var client := WebSocketMultiplayerPeer.new()
	if client.create_client("ws://127.0.0.1:%d" % (peer.port + 5)) != OK:
		peer.fail_and_quit("create_client failed")
		return
	if lobbysmith.join_peer(client) != OK:
		peer.fail_and_quit("join_peer should start")
		return
	if not await peer.wait_until(func(): return not signals.is_empty(), 4.0):
		peer.fail_and_quit("no join_failed within 4 s")
		return
	# Past join_timeout, so a late timer of the failed attempt would be caught.
	await peer.get_tree().create_timer(lobbysmith.join_timeout + 1.0).timeout
	if signals != ["failed:%d" % lobbysmith.JoinError.TIMEOUT]:
		peer.fail_and_quit("expected one TIMEOUT, got %s" % [signals])
		return
	if lobbysmith.is_active():
		peer.fail_and_quit("active after timeout")
		return
	var server := WebSocketMultiplayerPeer.new()
	if server.create_server(peer.port) != OK:
		peer.fail_and_quit("create_server failed")
		return
	var error: Error = lobbysmith.host_peer(server)
	if error != OK:
		peer.fail_and_quit("host_peer after a failed join gave %d" % error)
		return
	lobbysmith.leave()
	await peer.get_tree().create_timer(0.2).timeout
	if signals.slice(1) != ["started", "ended:%d" % lobbysmith.EndReason.LEFT]:
		peer.fail_and_quit("signals of the new session: %s" % [signals])
		return
	peer.pass_and_quit()

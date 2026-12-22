extends SceneTree
# LobbySmith's Steam session API (start_steam, invites, lobby id, polling, presence) against a FAKE
# Steam singleton, like test_steam_transport.gd. A fresh LobbySmith subclass is added to root per
# case; it uses a transport with a stand-in peer. The autoload LobbySmith shares root's
# `multiplayer` with it but stays idle. Not checked with a real GodotSteam.

const CODE := "ABC234"
const PREFIX := "+lobbysmith_join"


class FakeSteam extends Object:
	signal lobby_created(result: int, lobby_id: int)
	signal lobby_match_list(lobbies: Array)
	signal lobby_joined(lobby_id: int, permissions: int, locked: bool, response: int)
	signal join_game_requested(user: int, connect: String)
	signal join_requested(lobby_id: int, steam_id: int)
	signal lobby_data_update(success: int, lobby_id: int, member_id: int)
	var calls: Array = []
	var lobby_data := {}   # lobby id -> room code
	var init_status := 0
	var init_result := {}
	var launch_line := ""
	var overlay := true

	func steamInitEx(app_id: int, _embed: bool) -> Dictionary:
		calls.append(["steamInitEx", app_id])
		return {"status": init_status}
	func get_steam_init_result() -> Dictionary:
		return init_result
	func getLaunchCommandLine() -> String:
		return launch_line
	func setRichPresence(key: String, value: String) -> void:
		calls.append(["setRichPresence", key, value])
	func activateGameOverlayInviteDialogConnectString(text: String) -> void:
		calls.append(["overlayConnect", text])
	func isOverlayEnabled() -> bool:
		return overlay
	func run_callbacks() -> void:
		calls.append(["run_callbacks"])
	func getPersonaName() -> String:
		return "Fake"
	func createLobby(_type: int, max_members: int) -> void:
		calls.append(["createLobby", max_members])
	func setLobbyData(lobby_id: int, key: String, value: String) -> void:
		calls.append(["setLobbyData", lobby_id, key, value])
	func addRequestLobbyListStringFilter(_key: String, _value: String, _comparison: int) -> void:
		pass
	func addRequestLobbyListDistanceFilter(_distance: int) -> void:
		pass
	func requestLobbyList() -> void:
		calls.append(["requestLobbyList"])
	func joinLobby(lobby_id: int) -> void:
		calls.append(["joinLobby", lobby_id])
	func leaveLobby(lobby_id: int) -> void:
		calls.append(["leaveLobby", lobby_id])
	func requestLobbyData(lobby_id: int) -> bool:
		calls.append(["requestLobbyData", lobby_id])
		return true
	func getLobbyData(lobby_id: int, key: String) -> String:
		return lobby_data.get(lobby_id, "") if key == "lobbysmith_code" else ""
	func count(call_name: String) -> int:
		var n := 0
		for c in calls:
			if c[0] == call_name:
				n += 1
		return n
	func has_call(call: Array) -> bool:
		return calls.has(call)


## Takes the place of SteamMultiplayerPeer, which cannot exist without GodotSteam.
class FakePeer extends OfflineMultiplayerPeer:
	func host_with_lobby(_id: int) -> int:
		return OK
	func connect_to_lobby(_id: int) -> int:
		return OK


class Transport extends "res://addons/lobbysmith_core/transport_steam.gd":
	func _new_peer() -> MultiplayerPeer:
		return FakePeer.new()
	# Without GodotSteam the Steam class has no constants: 0 for every name (not checked here).
	func _constant(_constant_name: String) -> int:
		return 0


class LS extends "res://addons/lobbysmith_core/lobbysmith.gd":
	func _new_transport() -> SteamTransport:
		return Transport.new()


var _failures := 0
var _n := 0
var steam: FakeSteam
var ls: LS
var started := 0
var invites: Array = []
var failures: Array = []


func _initialize() -> void:
	await process_frame   # root is not ready for add_child before this
	await _start_steam_adopts()
	await _start_steam_fails()
	await _polls_outside_session()
	await _invite_relayed()
	await _invite_launch_line()
	_invite_from_lobby()
	await _host_presence_lobby_id()
	await _presence_and_leave()
	await _one_invite_after_host()
	await _leave_in_session_started()
	await _client_presence()
	await _invite_friends_unavailable()
	await _invite_friends_without_overlay()
	await _rejected_leaves_lobby()
	if _failures == 0:
		print("RESULT: PASS")
	quit(0 if _failures == 0 else 1)


func _setup(init_status := 0) -> void:
	steam = FakeSteam.new()
	steam.init_status = init_status
	if Engine.has_singleton("Steam"):
		Engine.unregister_singleton("Steam")
	Engine.register_singleton("Steam", steam)
	_n += 1
	ls = LS.new()
	ls.name = "LS%d" % _n
	started = 0
	invites = []
	failures = []
	ls.session_started.connect(func(): started += 1)
	ls.invite_received.connect(func(code): invites.append(code))
	ls.join_failed.connect(func(error): failures.append(error))
	root.add_child(ls)


func _teardown() -> void:
	ls.leave()
	root.remove_child(ls)
	ls.free()
	Engine.unregister_singleton("Steam")
	steam.free()


func _start_steam_adopts() -> void:
	_setup()
	steam.init_result = {"status": 0}
	check(ls.start_steam() and ls.start_steam(), "adopt: start_steam is true twice")
	check(steam.count("steamInitEx") == 0, "adopt: no steamInitEx")
	_teardown()


func _start_steam_fails() -> void:
	_setup(2)
	check(not ls.start_steam(), "fails: start_steam is false")
	check(ls.host_steam() == OK, "fails: host_steam returns OK")
	await process_frame
	check(failures == [ls.JoinError.STEAM_MISSING], "fails: join_failed STEAM_MISSING")
	_teardown()


func _polls_outside_session() -> void:
	_setup()
	check(ls.start_steam(), "poll: started")
	await process_frame
	await process_frame
	check(steam.count("run_callbacks") >= 1, "poll: run_callbacks without a session")
	_teardown()


func _invite_relayed() -> void:
	_setup()
	ls.start_steam()
	steam.join_game_requested.emit(7, PREFIX + " abc-234")
	check(invites == [CODE], "invite: relayed from join_game_requested")
	_teardown()


func _invite_launch_line() -> void:
	_setup()
	steam.launch_line = PREFIX + " abc-234"
	ls.start_steam()
	check(invites.is_empty(), "launch line: deferred")
	await process_frame
	check(invites == [CODE], "launch line: emitted once")
	_teardown()


# "Join Game" in the friend list arrives as a lobby: one invite, idle or hosting, and no join.
func _invite_from_lobby() -> void:
	for hosting in [false, true]:
		_setup()
		ls.start_steam()
		if hosting:
			_host_and_create(111)
		steam.lobby_data[333] = CODE
		steam.join_requested.emit(333, 7)
		steam.lobby_data_update.emit(1, 333, 333)
		check(invites == [CODE] and steam.count("joinLobby") == 0, "join game, hosting %s: exactly one invite" % hosting)
		_teardown()


func _host_and_create(lobby: int) -> void:
	ls.host_steam()
	steam.lobby_created.emit(1, lobby)


func _host_presence_lobby_id() -> void:
	_setup()
	check(ls.get_steam_lobby_id() == 0, "host: no lobby id before")
	_host_and_create(111)
	check(started == 1 and ls.get_steam_lobby_id() == 111, "host: session_started and lobby id")
	var connect_string := PREFIX + " " + ls.get_room_code()
	check(steam.has_call(["setRichPresence", "connect", connect_string]), "host: presence set")
	check(ls.invite_friends() == OK and steam.has_call(["overlayConnect", connect_string]), "host: invite overlay")
	_teardown()


func _presence_and_leave() -> void:
	_setup()
	_host_and_create(111)
	ls.leave()
	check(steam.has_call(["setRichPresence", "connect", ""]), "leave: presence cleared")
	check(ls.get_steam_lobby_id() == 0, "leave: no lobby id")
	check(ls.invite_friends() == ERR_UNAVAILABLE, "leave: invite_friends unavailable")
	steam.join_game_requested.emit(7, PREFIX + " abc-234")
	check(invites == [CODE], "leave: invites still relayed")
	var before := steam.count("run_callbacks")
	await process_frame
	await process_frame
	check(steam.count("run_callbacks") > before, "leave: polling continues")
	_teardown()


func _one_invite_after_host() -> void:
	_setup()
	ls.start_steam()
	_host_and_create(111)
	steam.join_game_requested.emit(7, PREFIX + " abc-234")
	check(invites == [CODE], "host: one join_game_requested gives exactly one invite")
	_teardown()


func _leave_in_session_started() -> void:
	_setup()
	ls.session_started.connect(func(): ls.leave())
	_host_and_create(111)
	var last_set := -1
	var last_clear := -1
	for i in steam.calls.size():
		var c: Array = steam.calls[i]
		if c[0] == "setRichPresence":
			if c[2] == "":
				last_clear = i
			else:
				last_set = i
	check(last_set >= 0 and last_clear > last_set, "leave in session_started: clearing call comes after set")
	check(steam.calls.back() != null and steam.calls.filter(func(c): return c[0] == "setRichPresence").back() == ["setRichPresence", "connect", ""], "leave in session_started: no presence left")
	_teardown()


func _client_presence() -> void:
	_setup()
	ls.join_steam(CODE)
	steam.lobby_match_list.emit([333])
	steam.lobby_joined.emit(333, 0, false, 1)
	ls._receive_roster({1: {"name": "H", "ready": true}}, false, {})
	check(started == 1, "client: session_started")
	check(steam.has_call(["setRichPresence", "connect", PREFIX + " " + CODE]), "client: presence set")
	_teardown()


func _invite_friends_unavailable() -> void:
	_setup()
	check(ls.invite_friends() == ERR_UNAVAILABLE, "unavailable: no session")
	ls.join_steam(CODE)
	check(ls.invite_friends() == ERR_UNAVAILABLE, "unavailable: while joining")
	ls.leave()
	# A fixed port can collide with another process: retry once on another.
	var port := 24700 + randi() % 100
	var error := ls.host_lan(port)
	if error != OK:
		error = ls.host_lan(24700 + (port - 24700 + 50) % 100)
	check(error == OK, "unavailable: host_lan")
	check(ls.invite_friends() == ERR_UNAVAILABLE and ls.get_steam_lobby_id() == 0, "unavailable: LAN session")
	_teardown()


# Steam's overlay only exists in a game that Steam started: nothing would open.
func _invite_friends_without_overlay() -> void:
	_setup()
	steam.overlay = false
	_host_and_create(111)
	check(ls.invite_friends() == ERR_CANT_OPEN, "no overlay: ERR_CANT_OPEN")
	check(steam.count("overlayConnect") == 0, "no overlay: Steam is not asked")
	steam.overlay = true
	check(ls.invite_friends() == OK and steam.count("overlayConnect") == 1, "overlay ready later: works")
	_teardown()


# A turned-away joiner holds the lobby's spare seat: it must give it back.
func _rejected_leaves_lobby() -> void:
	_setup()
	ls.join_steam(CODE)
	steam.lobby_match_list.emit([333])
	steam.lobby_joined.emit(333, 0, false, 1)
	ls._rejected(ls.JoinError.ROOM_FULL)
	await process_frame
	check(failures == [ls.JoinError.ROOM_FULL], "rejected: join_failed ROOM_FULL")
	check(steam.has_call(["leaveLobby", 333]), "rejected: the lobby is left")
	_teardown()


func check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("RESULT: FAIL ", what)

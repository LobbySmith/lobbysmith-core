extends SceneTree
# The Steam lobby state machine against a FAKE Steam: a plain GDScript object registered as the
# "Steam" singleton, which records calls and emits the signals GodotSteam would emit. Nothing here
# runs against real Steam. The test stops where the transport would create a SteamMultiplayerPeer:
# a stand-in peer takes that place and only records which lobby it was asked to use.
# The test replaces the "Steam" singleton in its own process (also when GodotSteam is installed)
# and unregisters it again at the end. Not checked with a real GodotSteam.

const TRANSPORT := "res://addons/lobbysmith_core/transport_steam.gd"
const RoomCode := preload("res://addons/lobbysmith_core/room_code.gd")
const CODE := "ABC234"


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
	func run_callbacks() -> void:
		pass
	func getPersonaName() -> String:
		return "Fake"
	func createLobby(_type: int, max_members: int) -> void:
		calls.append(["createLobby", max_members])
	func setLobbyData(lobby_id: int, key: String, value: String) -> void:
		calls.append(["setLobbyData", lobby_id, key, value])
	func addRequestLobbyListStringFilter(key: String, value: String, _comparison: int) -> void:
		calls.append(["filter", key, value])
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


## An older GodotSteam: no get_steam_init_result.
class OldFakeSteam extends Object:
	signal lobby_created(result: int, lobby_id: int)
	signal lobby_match_list(lobbies: Array)
	signal lobby_joined(lobby_id: int, permissions: int, locked: bool, response: int)
	signal join_game_requested(user: int, connect: String)
	var inits := 0
	var launch_line := ""

	func getLaunchCommandLine() -> String:
		return launch_line
	func steamInitEx(_app_id: int, _embed: bool) -> Dictionary:
		inits += 1
		return {"status": 0}
	func run_callbacks() -> void:
		pass


## Takes the place of SteamMultiplayerPeer, which cannot exist without GodotSteam.
class FakePeer extends MultiplayerPeerExtension:
	var lobby_call := ""
	var lobby_id := 0
	func host_with_lobby(id: int) -> int:
		lobby_call = "host_with_lobby"
		lobby_id = id
		return OK
	func connect_to_lobby(id: int) -> int:
		lobby_call = "connect_to_lobby"
		lobby_id = id
		return OK


class Transport extends "res://addons/lobbysmith_core/transport_steam.gd":
	func _new_peer() -> MultiplayerPeer:
		return FakePeer.new()
	# Without GodotSteam the Steam class has no constants. This returns 0 for every name, so the Steam
	# constant names the transport asks for are NOT checked by this test.
	func _constant(_constant_name: String) -> int:
		return 0


class Run extends RefCounted:
	var steam: FakeSteam = FakeSteam.new()
	var transport: Transport
	var hosted: Array = []
	var joined: Array = []
	var failed: Array = []
	var invites: Array = []

	func _init(init_status := 0) -> void:
		steam.init_status = init_status
		if Engine.has_singleton("Steam"):
			Engine.unregister_singleton("Steam")
		Engine.register_singleton("Steam", steam)
		transport = Transport.new()
		# The handlers capture the arrays, not this object: no reference cycle.
		var h := hosted
		var j := joined
		var f := failed
		var i := invites
		transport.invite.connect(func(code): i.append(code))
		transport.hosted.connect(func(peer, code): h.append([peer, code]))
		transport.joined.connect(func(peer, code): j.append([peer, code]))
		transport.failed.connect(func(reason): f.append(reason))

	func done() -> void:
		Engine.unregister_singleton("Steam")
		steam.free()


var _failures := 0


func _initialize() -> void:
	_host_ok()
	_host_lobby_size()
	_host_create_fails()
	_host_cancelled_before_created()
	_steam_not_ready()
	_join_ok()
	_join_invalid_code()
	_join_room_full()
	_join_other_refusal()
	_join_cancelled_while_searching()
	_join_cancelled_before_joined()
	_join_stale_reply_of_old_lobby()
	_join_stale_refusal_of_old_lobby()
	_join_cancelled_then_host()
	_close_after_joined()
	await _join_retry_cancelled()
	await _join_five_empty_searches()
	_start_adopts_running_steam()
	_start_inits_when_not_running()
	_start_fails_then_retries()
	_start_without_init_result()
	_code_from_connect()
	_invite_from_friend_list()
	_invite_from_friend_list_junk()
	await _invite_from_launch_line()
	_presence_overlay_lobby_id()
	_lobby_from_connect()
	_invite_from_lobby()
	_invite_from_lobby_junk()
	_invite_from_lobby_replaced()
	_one_invite_per_click()
	_one_invite_with_slow_data()
	await _one_invite_for_launch_line_and_signal()
	_invite_again_later()
	await _invite_lobby_from_launch_line()
	_invite_lobby_old_steam()
	if _failures == 0:
		print("RESULT: PASS")
	quit(0 if _failures == 0 else 1)


func _host_ok() -> void:
	var r := Run.new()
	r.transport.host(480, 4)
	check(r.steam.has_call(["createLobby", 5]), "host: one lobby seat more than max players")
	r.steam.lobby_created.emit(1, 111)
	check(r.hosted.size() == 1 and r.failed.is_empty(), "host: hosted emitted once")
	if r.hosted.size() == 1:
		check(RoomCode.is_valid(r.hosted[0][1]), "host: valid room code")
		check(r.steam.has_call(["setLobbyData", 111, "lobbysmith_code", r.hosted[0][1]]), "host: code stored as lobby data")
		var peer: FakePeer = r.hosted[0][0]
		check(peer.lobby_call == "host_with_lobby" and peer.lobby_id == 111, "host: peer asked to host the lobby")
	# Real Steam also reports the host's own lobby as joined: that must not make it leave.
	r.steam.lobby_joined.emit(111, 0, false, 1)
	check(r.steam.count("leaveLobby") == 0, "host: the own lobby reported as joined is not left")
	r.transport.close()
	check(r.steam.has_call(["leaveLobby", 111]), "host: close leaves the lobby")
	r.done()


func _host_lobby_size() -> void:
	# [max_players, lobby members]: Steam allows 250, and a lobby below 2 would have no spare seat.
	for pair in [[1, 2], [0, 2], [249, 250], [250, 250]]:
		var r := Run.new()
		r.transport.host(480, pair[0])
		check(r.steam.has_call(["createLobby", pair[1]]), "lobby size: max_players %d gives %d" % pair)
		r.done()


func _host_create_fails() -> void:
	var r := Run.new()
	r.transport.host(480, 4)
	r.steam.lobby_created.emit(2, 0)
	check(r.failed == ["TIMEOUT"] and r.hosted.is_empty(), "host: failed creation reports TIMEOUT")
	r.done()


func _host_cancelled_before_created() -> void:
	var r := Run.new()
	r.transport.host(480, 4)
	r.transport.close()
	r.steam.lobby_created.emit(1, 222)
	check(r.steam.has_call(["leaveLobby", 222]), "host cancelled: a lobby Steam finishes later is left")
	check(r.hosted.is_empty() and r.failed.is_empty(), "host cancelled: nothing is emitted")
	r.done()


func _steam_not_ready() -> void:
	var r := Run.new(1)
	r.transport.host(480, 4)
	check(r.failed == ["STEAM_MISSING"], "client not signed in: STEAM_MISSING")
	r.done()


func _join_ok() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	check(r.steam.has_call(["filter", "lobbysmith_code", CODE]) and r.steam.count("requestLobbyList") == 1, "join: searches by code")
	r.steam.lobby_match_list.emit([333])
	check(r.steam.has_call(["joinLobby", 333]), "join: joins the found lobby")
	r.steam.lobby_joined.emit(333, 0, false, 1)
	check(r.joined.size() == 1 and r.failed.is_empty(), "join: joined emitted once")
	if r.joined.size() == 1:
		check(r.joined[0][1] == CODE, "join: code passed on")
		var peer: FakePeer = r.joined[0][0]
		check(peer.lobby_call == "connect_to_lobby" and peer.lobby_id == 333, "join: peer asked to connect to the lobby")
	r.transport.close()
	check(r.steam.has_call(["leaveLobby", 333]), "join: close leaves the lobby")
	r.done()


func _join_invalid_code() -> void:
	var r := Run.new()
	r.transport.join(480, "nope")
	check(r.failed == ["CODE_UNKNOWN"] and r.steam.count("requestLobbyList") == 0, "join: invalid code fails without a search")
	r.done()


func _join_room_full() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([333])
	r.steam.lobby_joined.emit(333, 0, false, 4)
	check(r.failed == ["ROOM_FULL"] and r.joined.is_empty(), "join: full lobby reports ROOM_FULL")
	r.done()


func _join_other_refusal() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([333])
	r.steam.lobby_joined.emit(333, 0, false, 2)
	check(r.failed == ["CODE_UNKNOWN"] and r.joined.is_empty(), "join: other refusal reports CODE_UNKNOWN")
	r.done()


func _join_cancelled_while_searching() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.transport.close()
	r.steam.lobby_match_list.emit([333])
	check(r.steam.count("joinLobby") == 0 and r.failed.is_empty() and r.joined.is_empty(), "join cancelled in search: no join, nothing emitted")
	r.done()


# Audit finding A1: the player cancels after joinLobby, Steam then reports the lobby joined.
func _join_cancelled_before_joined() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([444])
	r.transport.close()
	r.steam.lobby_joined.emit(444, 0, false, 1)
	check(r.steam.has_call(["leaveLobby", 444]), "join cancelled before joined: the late lobby is left (ghost member)")
	check(r.joined.is_empty() and r.failed.is_empty(), "join cancelled before joined: nothing emitted")
	r.done()
	# A refused late join needs no leave.
	var s := Run.new()
	s.transport.join(480, CODE)
	s.steam.lobby_match_list.emit([555])
	s.transport.close()
	s.steam.lobby_joined.emit(555, 0, false, 4)
	check(s.steam.count("leaveLobby") == 0 and s.failed.is_empty(), "join cancelled, then refused: no leave, nothing emitted")
	s.done()


# Cancel a pending join(111), start a new one that reaches join(222): the reply for 111 is stale.
func _join_stale_reply_of_old_lobby() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([111])
	r.transport.close()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([222])
	r.steam.lobby_joined.emit(111, 0, false, 1)
	check(r.steam.has_call(["leaveLobby", 111]), "stale reply: the old lobby is left")
	check(r.joined.is_empty() and r.failed.is_empty(), "stale reply: the new attempt is still pending")
	r.steam.lobby_joined.emit(222, 0, false, 1)
	check(r.joined.size() == 1 and r.failed.is_empty(), "stale reply: the new lobby joins once")
	if r.joined.size() == 1:
		var peer: FakePeer = r.joined[0][0]
		check(peer.lobby_id == 222, "stale reply: peer connects to the new lobby")
	check(r.steam.count("leaveLobby") == 1, "stale reply: only the old lobby was left")
	r.done()


func _join_stale_refusal_of_old_lobby() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([111])
	r.transport.close()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([222])
	r.steam.lobby_joined.emit(111, 0, false, 4)
	check(r.failed.is_empty() and r.joined.is_empty() and r.steam.count("leaveLobby") == 0, "stale refusal: ignored, nothing left")
	r.steam.lobby_joined.emit(222, 0, false, 1)
	check(r.joined.size() == 1, "stale refusal: the new attempt still joins")
	r.done()


# Cancel a pending join(444), then host: Steam's late success for 444 arrives before lobby_created.
func _join_cancelled_then_host() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([444])
	r.transport.close()
	r.transport.host(480, 4)
	r.steam.lobby_joined.emit(444, 0, false, 1)   # before lobby_created: no lobby of our own yet
	check(r.steam.has_call(["leaveLobby", 444]), "join cancelled, then host: the late lobby is left (ghost member)")
	r.steam.lobby_created.emit(1, 555)
	check(r.hosted.size() == 1 and r.failed.is_empty(), "join cancelled, then host: hosting still works")
	check(r.steam.count("leaveLobby") == 1, "join cancelled, then host: only the old lobby was left")
	# A reply for a lobby that was never ours to leave is not touched before the own lobby exists.
	r.steam.lobby_joined.emit(555, 0, false, 1)
	check(r.steam.count("leaveLobby") == 1, "join cancelled, then host: the own lobby is not left")
	r.done()


func _close_after_joined() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([333])
	r.steam.lobby_joined.emit(333, 0, false, 1)
	r.transport.close()
	r.steam.lobby_joined.emit(333, 0, false, 1)   # a repeated report must not double up
	check(r.joined.size() == 1, "joined once only")
	r.done()


func _join_retry_cancelled() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	r.steam.lobby_match_list.emit([])   # arms the retry timer
	r.transport.close()
	await create_timer(2.5).timeout
	check(r.steam.count("requestLobbyList") == 1 and r.failed.is_empty(), "join cancelled: the pending retry does nothing")
	r.done()


func _join_five_empty_searches() -> void:
	var r := Run.new()
	r.transport.join(480, CODE)
	for i in 5:
		check(r.steam.count("requestLobbyList") == i + 1 and r.failed.is_empty(), "search %d runs and nothing has failed yet" % (i + 1))
		r.steam.lobby_match_list.emit([])
		if i < 4:
			var waited := 0.0
			while r.steam.count("requestLobbyList") == i + 1 and waited < 4.0:
				await create_timer(0.1).timeout
				waited += 0.1
	check(r.failed == ["CODE_UNKNOWN"] and r.steam.count("requestLobbyList") == 5, "five empty searches give CODE_UNKNOWN")
	r.done()


func _start_adopts_running_steam() -> void:
	var r := Run.new()
	r.steam.init_result = {"status": 0}
	check(r.transport.start(480) and r.transport.is_started(), "adopt: start ok")
	check(r.steam.count("steamInitEx") == 0, "adopt: no second steamInitEx")
	r.transport.host(480, 4)
	check(r.steam.count("steamInitEx") == 0, "adopt: host does not init again")
	r.done()


func _start_inits_when_not_running() -> void:
	var r := Run.new()
	check(r.transport.start(480) and r.transport.start(480), "init: start ok twice")
	check(r.steam.count("steamInitEx") == 1 and r.steam.has_call(["steamInitEx", 480]), "init: exactly one steamInitEx(480)")
	r.done()


func _start_fails_then_retries() -> void:
	var r := Run.new(2)
	check(not r.transport.start(480) and not r.transport.is_started(), "retry: failed start keeps nothing")
	r.steam.init_status = 0
	check(r.transport.start(480) and r.transport.is_started(), "retry: later start works")
	check(r.steam.count("steamInitEx") == 2, "retry: steamInitEx tried again")
	r.done()


func _start_without_init_result() -> void:
	var old := OldFakeSteam.new()
	if Engine.has_singleton("Steam"):
		Engine.unregister_singleton("Steam")
	Engine.register_singleton("Steam", old)
	var t := Transport.new()
	check(t.start(480) and t.is_started(), "old steam: start ok")
	check(old.inits == 1, "old steam: one steamInitEx")
	Engine.unregister_singleton("Steam")
	old.free()


func _code_from_connect() -> void:
	var T := preload(TRANSPORT)
	check(T.code_from_connect("+lobbysmith_join ABC234") == "ABC234", "connect: plain")
	check(T.code_from_connect("-foo +lobbysmith_join\tabc-234 -bar") == "ABC234", "connect: among args, typed form")
	check(T.code_from_connect("+lobbysmith_join") == "", "connect: marker last")
	check(T.code_from_connect("+lobbysmith_join XYZ") == "", "connect: invalid code")
	check(T.code_from_connect("+lfa_join ABC234") == "", "connect: other marker")
	check(T.code_from_connect("") == "", "connect: empty")


func _invite_from_friend_list() -> void:
	var r := Run.new()
	r.transport.start(480)
	r.steam.join_game_requested.emit(7, "+lobbysmith_join ABC234")
	check(r.invites == ["ABC234"], "friend invite: code emitted")
	r.done()


func _invite_from_friend_list_junk() -> void:
	var r := Run.new()
	r.transport.start(480)
	r.steam.join_game_requested.emit(7, "garbage")
	check(r.invites.is_empty(), "friend invite: junk ignored")
	r.done()


func _invite_from_launch_line() -> void:
	var r := Run.new()
	r.steam.launch_line = "+lobbysmith_join ABC234"
	r.transport.start(480)
	check(r.invites.is_empty(), "launch invite: deferred, not at once")
	await process_frame
	check(r.invites == ["ABC234"], "launch invite: emitted after a frame")
	r.transport.start(480)
	await process_frame
	check(r.invites.size() == 1, "launch invite: only once")
	r.done()


func _presence_overlay_lobby_id() -> void:
	var r := Run.new()
	r.transport.set_presence("ABC234")
	check(r.steam.count("setRichPresence") == 0, "presence: nothing before start")
	r.transport.start(480)
	r.transport.set_presence("ABC234")
	check(r.steam.has_call(["setRichPresence", "connect", "+lobbysmith_join ABC234"]), "presence: connect string set")
	r.transport.invite_overlay("ABC234")
	check(r.steam.has_call(["overlayConnect", "+lobbysmith_join ABC234"]), "overlay: connect string passed")
	r.transport.clear_presence()
	check(r.steam.has_call(["setRichPresence", "connect", ""]), "presence: only connect cleared")
	r.transport.host(480, 4)
	r.steam.lobby_created.emit(1, 111)
	check(r.transport.lobby_id() == 111, "lobby id: set after hosting")
	r.transport.close()
	check(r.transport.lobby_id() == 0, "lobby id: 0 after close")
	r.done()


func _lobby_from_connect() -> void:
	var T := preload(TRANSPORT)
	check(T.lobby_from_connect("+connect_lobby 109775241234567890") == 109775241234567890, "lobby arg: 64 bit id")
	check(T.lobby_from_connect("-foo +connect_lobby\t333 -bar") == 333, "lobby arg: among args")
	for text in ["", "+connect_lobby", "+connect_lobby abc", "+connect_lobby -5", "+connect_lobby 0", "+connect_lobby 99999999999999999999", "+lobbysmith_join 333"]:
		check(T.lobby_from_connect(text) == 0, "lobby arg: none in '%s'" % text)


func _invite_from_lobby() -> void:
	var r := Run.new()
	r.transport.start(480)
	r.steam.lobby_data[333] = "abc-234"
	r.steam.join_requested.emit(333, 7)
	check(r.steam.has_call(["requestLobbyData", 333]) and r.invites.is_empty(), "join game: asks for the data, no invite yet")
	r.steam.lobby_data_update.emit(1, 333, 333)
	check(r.invites == [CODE], "join game: code from the lobby data")
	r.steam.lobby_data_update.emit(1, 333, 333)
	check(r.invites.size() == 1 and r.steam.count("joinLobby") == 0, "join game: a second update adds nothing, no join")
	r.done()


func _invite_from_lobby_junk() -> void:
	# [lobby data, success]: none of these is a room of ours.
	for case in [["", 1], ["XYZ", 1], [CODE, 0]]:
		var r := Run.new()
		r.transport.start(480)
		r.steam.lobby_data[333] = case[0]
		r.steam.join_requested.emit(333, 7)
		r.steam.lobby_data_update.emit(case[1], 333, 333)
		check(r.invites.is_empty(), "join game junk: data '%s', success %d" % case)
		r.done()
	var s := Run.new()
	s.transport.start(480)
	s.steam.lobby_data[444] = CODE
	s.steam.join_requested.emit(333, 7)
	s.steam.lobby_data_update.emit(1, 444, 444)
	check(s.invites.is_empty(), "join game junk: update for a lobby not asked for")
	s.done()


func _invite_from_lobby_replaced() -> void:
	var r := Run.new()
	r.transport.start(480)
	r.steam.lobby_data = {333: CODE, 444: "XYZ789"}
	r.steam.join_requested.emit(333, 7)
	r.steam.join_requested.emit(444, 7)
	r.steam.lobby_data_update.emit(1, 333, 333)
	r.steam.lobby_data_update.emit(1, 444, 444)
	check(r.invites == ["XYZ789"], "join game: only the lobby last asked for counts")
	r.done()


# One click can yield both the connect text and the lobby request, in either order.
func _one_invite_per_click() -> void:
	for order in [["text", "ask", "data"], ["ask", "data", "text"], ["ask", "text", "data"]]:
		for text_code in [CODE, "XYZ789"]:
			var r := Run.new()
			r.transport.start(480)
			r.steam.lobby_data[333] = CODE
			for step in order:
				match step:
					"text": r.steam.join_game_requested.emit(7, "+lobbysmith_join " + text_code)
					"ask": r.steam.join_requested.emit(333, 7)
					"data": r.steam.lobby_data_update.emit(1, 333, 333)
			var expected := 1 if text_code == CODE else 2
			check(r.invites.size() == expected and r.invites.has(CODE) and r.invites.has(text_code),
					"one click %s, text code %s: %s" % [order, text_code, r.invites])
			r.done()


# Steam may take longer to send the lobby's data than the window lasts: what counts is the click.
func _one_invite_with_slow_data() -> void:
	for order in [["text", "ask"], ["ask", "text"]]:
		var r := Run.new()
		r.transport.start(480)
		r.steam.lobby_data[333] = CODE
		for step in order:
			if step == "text":
				r.steam.join_game_requested.emit(7, "+lobbysmith_join " + CODE)
			else:
				r.steam.join_requested.emit(333, 7)
		OS.delay_msec(Transport.INVITE_WINDOW_MS + 100)
		r.steam.lobby_data_update.emit(1, 333, 333)
		check(r.invites == [CODE], "slow data after %s: one invite" % [order])
		r.done()


# The launch line's code can come once more as a signal.
func _one_invite_for_launch_line_and_signal() -> void:
	var r := Run.new()
	r.steam.launch_line = "+lobbysmith_join " + CODE
	r.transport.start(480)
	r.steam.join_game_requested.emit(7, "+lobbysmith_join " + CODE)
	await process_frame
	check(r.invites == [CODE], "launch line and signal: one invite")
	r.done()


func _invite_again_later() -> void:
	var r := Run.new()
	r.transport.start(480)
	r.steam.lobby_data = {333: CODE, 444: "XYZ789"}
	r.steam.join_requested.emit(333, 7)
	r.steam.lobby_data_update.emit(1, 333, 333)
	r.steam.join_game_requested.emit(7, "+lobbysmith_join XYZ789")
	OS.delay_msec(Transport.INVITE_WINDOW_MS + 100)
	r.steam.join_requested.emit(333, 7)
	r.steam.lobby_data_update.emit(1, 333, 333)
	r.steam.join_game_requested.emit(7, "+lobbysmith_join XYZ789")
	check(r.invites == [CODE, "XYZ789", CODE, "XYZ789"], "clicked again later: reported again")
	r.done()


func _invite_lobby_from_launch_line() -> void:
	var r := Run.new()
	r.steam.launch_line = "+connect_lobby 333"
	r.steam.lobby_data[333] = CODE
	r.transport.start(480)
	r.transport.start(480)
	check(r.steam.count("requestLobbyData") == 1 and r.steam.has_call(["requestLobbyData", 333]), "launch lobby: asked once")
	r.steam.lobby_data_update.emit(1, 333, 333)
	await process_frame
	check(r.invites == [CODE], "launch lobby: code after the update")
	r.done()
	for line in ["+connect_lobby", "+connect_lobby abc", "+connect_lobby -5", "+connect_lobby 0"]:
		var s := Run.new()
		s.steam.launch_line = line
		s.transport.start(480)
		check(s.steam.count("requestLobbyData") == 0, "launch lobby: no request for '%s'" % line)
		s.done()
	var both := Run.new()
	both.steam.launch_line = "+connect_lobby 333 +lobbysmith_join ABC234"
	both.transport.start(480)
	await process_frame
	check(both.invites == [CODE] and both.steam.count("requestLobbyData") == 0, "launch line with both: only the room code")
	both.done()


func _invite_lobby_old_steam() -> void:
	var old := OldFakeSteam.new()
	old.launch_line = "+connect_lobby 333"
	if Engine.has_singleton("Steam"):
		Engine.unregister_singleton("Steam")
	Engine.register_singleton("Steam", old)
	var t := Transport.new()
	check(t.start(480), "old steam: a launch lobby is ignored")
	Engine.unregister_singleton("Steam")
	old.free()


func check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("RESULT: FAIL ", what)

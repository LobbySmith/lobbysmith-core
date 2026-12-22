extends RefCounted
## Steam lobby with a room code, on top of GodotSteam.
##
## GodotSteam is looked up at runtime only, so this script (and LobbySmith Core)
## loads in projects that do not have it. Never name its classes as types here.

const RoomCode := preload("room_code.gd")
## Launch-line / connect-string marker: "+lobbysmith_join CODE".
const INVITE_PREFIX := "+lobbysmith_join"
const CODE_KEY := "lobbysmith_code"
## Launch-line marker Steam uses when "Join Game" starts the game: "+connect_lobby ID".
const CONNECT_LOBBY := "+connect_lobby"
## One click can arrive both as connect text and as lobby: the same code within this is one invite.
const INVITE_WINDOW_MS := 2000
const SEARCH_ATTEMPTS := 5
const SEARCH_INTERVAL := 2.0
const MAX_LOBBY_MEMBERS := 250   # Steam's limit
const ENTER_SUCCESS := 1    # Steam chat room enter responses
const ENTER_FULL := 4

signal hosted(peer: MultiplayerPeer, code: String)
signal joined(peer: MultiplayerPeer, code: String)
## reason is the name of a LobbySmith.JoinError value.
signal failed(reason: String)
## A valid room code arrived from a friend invite, "Join Game" or the launch line.
signal invite(code: String)

var _steam: Object
var _mode := ""             # "", "host" or "join"
var _lobby_id := 0
var _joining_id := 0        # the lobby passed to joinLobby, until Steam answers
var _cancelled_id := 0      # a join cancelled before Steam answered; kept across close() and host()
var _code := ""
var _searches := 0
var _operation := 0         # tells a stale retry timer from the current attempt
var _invite_lobby := 0      # a lobby someone wants to join, until Steam sends its data
var _invite_asked := 0      # when that was, in ticks msec
var _emitted := {}          # room code -> ticks msec of its last invite


func host(app_id: int, max_players: int) -> void:
	if not start(app_id):
		failed.emit("STEAM_MISSING")
		return
	_start("host")
	# The extra seat is never a player's seat: it lets a joiner reach the host, which says why it
	# turns them away. Steam's search hides full lobbies.
	_steam.createLobby(_constant("LOBBY_TYPE_PUBLIC"), clampi(max_players + 1, 2, MAX_LOBBY_MEMBERS))


func join(app_id: int, code: String) -> void:
	if not start(app_id):
		failed.emit("STEAM_MISSING")
		return
	if not RoomCode.is_valid(code):
		failed.emit("CODE_UNKNOWN")
		return
	_start("join")
	_code = code
	_search(_operation)


## Steam only delivers its answers while this is called every frame.
func poll() -> void:
	if _steam != null:
		_steam.run_callbacks()


## Leaves the lobby and drops whatever attempt is running.
func close() -> void:
	if _steam != null and _lobby_id != 0:
		_steam.leaveLobby(_lobby_id)
	_start("")


func get_persona_name() -> String:
	return _steam.getPersonaName() if _steam != null else ""


## Adopts a Steam the game already started, else starts it. Retried on the next call after a failure.
func start(app_id: int) -> bool:
	if _steam != null:
		return true
	if not Engine.has_singleton("Steam"):
		return false
	var steam := Engine.get_singleton("Steam")
	# Older GodotSteam has no get_steam_init_result: fall back to steamInitEx.
	var running: bool = steam.has_method("get_steam_init_result") \
			and steam.get_steam_init_result().get("status", -1) == 0
	if not running and steam.steamInitEx(app_id, false).get("status", -1) != 0:
		return false   # Steam client not running or not signed in
	_steam = steam
	_steam.connect("lobby_created", _on_lobby_created)
	_steam.connect("lobby_match_list", _on_lobby_match_list)
	_steam.connect("lobby_joined", _on_lobby_joined)
	if _steam.has_signal("join_game_requested"):
		_steam.connect("join_game_requested", _on_join_game_requested)
	if _steam.has_signal("join_requested"):
		_steam.connect("join_requested", _on_join_requested)
	if _steam.has_signal("lobby_data_update"):
		_steam.connect("lobby_data_update", _on_lobby_data_update)
	var line: String = " ".join(OS.get_cmdline_args())
	if _steam.has_method("getLaunchCommandLine"):
		line = _steam.getLaunchCommandLine() + " " + line
	var code := code_from_connect(line)
	if code != "":
		_emit_invite.call_deferred(code, Time.get_ticks_msec())
	else:
		var lobby := lobby_from_connect(line)
		if lobby != 0:
			_request_invite_lobby(lobby)
	return true


func is_started() -> bool:
	return _steam != null


func lobby_id() -> int:
	return _lobby_id


func set_presence(code: String) -> void:
	if _steam != null:
		_steam.setRichPresence("connect", INVITE_PREFIX + " " + code)


func clear_presence() -> void:
	if _steam != null:
		_steam.setRichPresence("connect", "")   # an empty value deletes only our key


## False if Steam has no overlay for this game, so nothing would open.
func invite_overlay(code: String) -> bool:
	if _steam == null or (_steam.has_method("isOverlayEnabled") and not _steam.isOverlayEnabled()):
		return false
	_steam.activateGameOverlayInviteDialogConnectString(INVITE_PREFIX + " " + code)
	return true


## The room code after INVITE_PREFIX in text, or "" if there is none or it is invalid.
static func code_from_connect(text: String) -> String:
	var tokens := text.replace("\t", " ").replace("\n", " ").split(" ", false)
	var i := tokens.find(INVITE_PREFIX)
	if i == -1 or i + 1 >= tokens.size():
		return ""
	var code := RoomCode.normalize(tokens[i + 1])
	return code if RoomCode.is_valid(code) else ""


## The lobby id after CONNECT_LOBBY in text, or 0 if there is none or it is not a positive number.
static func lobby_from_connect(text: String) -> int:
	var tokens := text.replace("\t", " ").replace("\n", " ").split(" ", false)
	var i := tokens.find(CONNECT_LOBBY)
	if i == -1 or i + 1 >= tokens.size() or not tokens[i + 1].is_valid_int() \
			or tokens[i + 1].length() > 18:   # lobby ids have 18 digits; to_int() logs an error beyond 64 bits
		return 0
	return maxi(tokens[i + 1].to_int(), 0)


func _on_join_game_requested(_user: int, connect: String) -> void:
	var code := code_from_connect(connect)
	if code != "":
		_emit_invite(code, Time.get_ticks_msec())


func _on_join_requested(lobby_id: int, _friend: int) -> void:
	_request_invite_lobby(lobby_id)


## The room code is in the lobby's data, which Steam has to be asked for first.
func _request_invite_lobby(lobby_id: int) -> void:
	if not _steam.has_method("requestLobbyData"):
		return
	_invite_lobby = lobby_id
	_invite_asked = Time.get_ticks_msec()
	_steam.requestLobbyData(lobby_id)


func _on_lobby_data_update(success: int, lobby_id: int, _member_id: int) -> void:
	if lobby_id != _invite_lobby:
		return
	_invite_lobby = 0
	if success == 0:
		return
	var code := RoomCode.normalize(_steam.getLobbyData(lobby_id, CODE_KEY))
	if RoomCode.is_valid(code):
		_emit_invite(code, _invite_asked)


## since is when the click behind this invite reached us.
func _emit_invite(code: String, since: int) -> void:
	if _emitted.has(code) and _emitted[code] >= since - INVITE_WINDOW_MS:
		return
	_emitted[code] = Time.get_ticks_msec()
	invite.emit(code)


func _start(mode: String) -> void:
	_mode = mode
	_operation += 1
	_lobby_id = 0
	if _joining_id != 0:
		_cancelled_id = _joining_id   # Steam may still report this join as done
	_joining_id = 0
	_code = ""
	_searches = 0


func _constant(constant_name: String) -> int:
	return ClassDB.class_get_integer_constant("Steam", constant_name)


func _new_peer() -> MultiplayerPeer:
	return ClassDB.instantiate("SteamMultiplayerPeer")


func _on_lobby_created(result: int, lobby_id: int) -> void:
	if _mode != "host":
		# The attempt was cancelled while Steam was creating the lobby: do not leave it orphaned.
		if result == 1:
			_steam.leaveLobby(lobby_id)
		return
	if _lobby_id != 0:
		return
	if result != 1:
		_start("")
		failed.emit("TIMEOUT")
		return
	_lobby_id = lobby_id
	_code = RoomCode.generate()
	_steam.setLobbyData(lobby_id, CODE_KEY, _code)
	var peer := _new_peer()
	if peer.call("host_with_lobby", lobby_id) != OK:
		close()
		failed.emit("TIMEOUT")
		return
	hosted.emit(peer, _code)


func _search(operation: int) -> void:
	if operation != _operation:
		return
	_searches += 1
	_steam.addRequestLobbyListStringFilter(CODE_KEY, _code, _constant("LOBBY_COMPARISON_EQUAL"))
	_steam.addRequestLobbyListDistanceFilter(_constant("LOBBY_DISTANCE_FILTER_WORLDWIDE"))
	_steam.requestLobbyList()


func _on_lobby_match_list(lobbies: Array) -> void:
	if _mode != "join" or _lobby_id != 0:
		return
	if not lobbies.is_empty():
		_joining_id = lobbies[0]
		_steam.joinLobby(_joining_id)
		return
	if _searches >= SEARCH_ATTEMPTS:
		_start("")
		failed.emit("CODE_UNKNOWN")
		return
	# A lobby that was just created can take a moment to show up in searches.
	var tree := Engine.get_main_loop() as SceneTree
	tree.create_timer(SEARCH_INTERVAL).timeout.connect(_search.bind(_operation))


## Open edge: lobby_match_list and lobby_created carry no id to match, so a reply to a cancelled
## search or lobby creation that arrives after a new attempt started is taken as the new attempt's.
func _on_lobby_joined(lobby_id: int, _permissions: int, _locked: bool, response: int) -> void:
	if _mode == "host":
		# Steam also reports the host's own lobby as joined. Any other lobby is a leftover join:
		# once ours exists, or earlier when it is the join that was cancelled (its reply can come
		# before lobby_created).
		if response == ENTER_SUCCESS and lobby_id != _lobby_id \
				and (_lobby_id != 0 or lobby_id == _cancelled_id):
			_steam.leaveLobby(lobby_id)
			if lobby_id == _cancelled_id:
				_cancelled_id = 0
		return
	if lobby_id != _joining_id:
		# A reply for a join that was cancelled: do not stay a member (it takes a seat), and do
		# not touch the current attempt.
		if response == ENTER_SUCCESS:
			_steam.leaveLobby(lobby_id)
		return
	if _mode != "join" or _lobby_id != 0:
		return
	if lobby_id == _cancelled_id:
		_cancelled_id = 0   # joined on purpose after all: it is no longer a leftover
	if response != ENTER_SUCCESS:
		_start("")
		failed.emit("ROOM_FULL" if response == ENTER_FULL else "CODE_UNKNOWN")
		return
	_lobby_id = lobby_id
	var code := _code
	var peer := _new_peer()
	if peer.call("connect_to_lobby", lobby_id) != OK:
		close()
		failed.emit("TIMEOUT")
		return
	joined.emit(peer, code)

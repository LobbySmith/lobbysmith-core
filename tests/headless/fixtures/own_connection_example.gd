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

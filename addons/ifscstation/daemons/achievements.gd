class_name IFSCAchievements
extends RefCounted

var _connection: IFSCConnection

func _init(connection: IFSCConnection):
	_connection = connection

func is_available() -> bool:
	var stream := StreamPeerUDS.new()
	var err := stream.connect_to_host(_connection.socket_path)
	if err == OK:
		stream.disconnect_from_host()
	return err == OK

func snapshot(game: String, username := "") -> Dictionary:
	var resp: Dictionary = await _request("snapshot", _params(game, username))
	if resp.get("ok") == true:
		var result: Dictionary = resp.get("result", {})
		var trophies: Array = result.get("trophies", [])
		for i in trophies.size():
			var trophy: Dictionary = trophies[i]
			trophy["unlocked_at"] = trophy.get("unlocked_at", "")
			trophy["needs_events"] = trophy.get("needs_events", [])
			trophy["counters"] = trophy.get("counters", {})
			trophies[i] = trophy
	return resp

func unlock(game: String, ids: Array, username := "") -> Dictionary:
	var p := _params(game, username)
	p["achievements"] = ids
	return await _request("unlock", p)

func event(game: String, event_name: String, count := 1, username := "") -> Dictionary:
	var p := _params(game, username)
	p["event"] = event_name
	p["count"] = count
	return await _request("event", p)

func _params(game: String, username: String) -> Dictionary:
	var p := {"game": game}
	if username != "":
		p["username"] = username
	return p

func _request(method: String, params: Dictionary) -> Dictionary:
	return await _connection.request(method, params)
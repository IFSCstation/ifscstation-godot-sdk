extends Control

@onready var game: LineEdit = $Margin/VBox/Game
@onready var trophies: LineEdit = $Margin/VBox/Trophies
@onready var username: LineEdit = $Margin/VBox/Username
@onready var socket: LineEdit = $Margin/VBox/Socket
@onready var status_label: Label = $Margin/VBox/Status
@onready var log: RichTextLabel = $Margin/VBox/Log

func _ready() -> void:
	_refresh_status()

func _on_snapshot_pressed() -> void:
	_apply_socket()
	_log("snapshot", await IFSCstation.achievements.snapshot(_game(), _username()))

func _on_unlock_pressed() -> void:
	_apply_socket()
	var ids := _ids()
	if ids.is_empty():
		_log("unlock", {
			"ok": false,
			"error_code": "invalid_input",
			"error_message": "enter at least one trophy id",
		})
		return
	_log("unlock", await IFSCstation.achievements.unlock(_game(), ids, _username()))
	_refresh_status()

func _on_clear_pressed() -> void:
	log.clear()

func _game() -> String:
	return game.text.strip_edges()

func _username() -> String:
	return username.text.strip_edges()

func _ids() -> Array:
	var result := []
	for part in trophies.text.split(",", false):
		var id := part.strip_edges()
		if id != "":
			result.append(id)
	return result

func _apply_socket() -> void:
	var path := socket.text.strip_edges()
	if path != "":
		IFSCstation.configure(path)
	_refresh_status()

func _refresh_status() -> void:
	var reachable: bool = IFSCstation.achievements.is_available()
	status_label.text = "daemon: %s" % ("reachable" if reachable else "unreachable (check socket path)")

func _log(label: String, resp: Dictionary) -> void:
	log.append_text("[b]%s[/b]\n%s\n\n" % [label, JSON.stringify(resp, "\t")])
	log.scroll_to_line(log.get_line_count())

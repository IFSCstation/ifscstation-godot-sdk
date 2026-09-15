extends Control

@onready var log: RichTextLabel = $VBox/Log

func _on_snapshot_pressed() -> void:
	var resp: Dictionary = await IFSCstation.achievements.snapshot("half-life")
	_print("snapshot half-life", resp)

func _on_unlock_pressed() -> void:
	var resp: Dictionary = await IFSCstation.achievements.unlock("half-life", ["headcrab-killer"])
	_print("unlock headcrab-killer", resp)

func _on_event_pressed() -> void:
	var resp: Dictionary = await IFSCstation.achievements.event("fnf", "notes-hit", 260)
	_print("event fnf notes-hit x260", resp)

func _print(label: String, resp: Dictionary) -> void:
	log.append_text("[b]%s[/b]\n%s\n\n" % [label, JSON.stringify(resp, "\t")])
	log.scroll_to_line(log.get_line_count())
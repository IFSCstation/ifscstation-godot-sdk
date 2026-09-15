extends Node

var _connection := IFSCConnection.new()

var achievements: IFSCAchievements

func _ready():
	achievements = IFSCAchievements.new(_connection)

func configure(socket_path: String):
	_connection.socket_path = socket_path
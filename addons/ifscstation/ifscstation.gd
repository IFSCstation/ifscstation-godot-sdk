extends Node

var _connection := IFSCConnection.new()
var _tracking_connection := IFSCConnection.new()

var achievements: IFSCAchievements
var _tracking: IFSCTracking
var _camera: IFSCCameraRing

var tracking_socket := IFSCTracking.default_socket_path()
var tracking_state := IFSCTracking.DEFAULT_STATE_PATH
var camera_ring_path := IFSCCameraRing.DEFAULT_PATH

var tracking: IFSCTracking:
	get:
		if _tracking == null:
			_tracking = IFSCTracking.new(_tracking_connection)
		_tracking_connection.socket_path = tracking_socket
		_tracking.state_path = tracking_state
		return _tracking

var camera: IFSCCameraRing:
	get:
		if _camera == null:
			_camera = IFSCCameraRing.new(camera_ring_path)
		_camera.path = camera_ring_path
		return _camera

func _ready():
	achievements = IFSCAchievements.new(_connection)
	_tracking_connection.socket_path = tracking_socket

func configure(target: Variant) -> void:
	if target is Dictionary:
		var options: Dictionary = target
		if options.has("achievements_socket"):
			_connection.socket_path = str(options["achievements_socket"])
		if options.has("trackd_socket"):
			tracking_socket = str(options["trackd_socket"])
		if options.has("trackd_state"):
			tracking_state = str(options["trackd_state"])
		if options.has("camera_ring"):
			camera_ring_path = str(options["camera_ring"])
		_tracking_connection.socket_path = tracking_socket
		if _tracking != null:
			_tracking.state_path = tracking_state
		if _camera != null:
			_camera.path = camera_ring_path
		return
	_connection.socket_path = str(target)

@tool
extends EditorPlugin

const AUTOLOAD_ID := "IFSCstation"
const AUTOLOAD_PATH := "res://addons/ifscstation/ifscstation.gd"

func _enter_tree():
	add_autoload_singleton(AUTOLOAD_ID, AUTOLOAD_PATH)

func _exit_tree():
	remove_autoload_singleton(AUTOLOAD_ID)
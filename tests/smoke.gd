extends SceneTree

func _initialize() -> void:
	if String(ProjectSettings.get_setting("application/config/name", "")) != "testGame":
		push_error("Unexpected Godot project.")
		quit(1)
		return
	print("PASS: Godot project loaded headlessly")
	quit(0)

extends SceneTree
## Integrated smoke via actual catalog, turn, repeat and return button signals.
## godot --headless --path game --script res://ui/slice_launcher_smoke.gd
const Launcher := preload("res://ui/slice_launcher.tscn")
var failed := false

func _initialize() -> void:
	call_deferred("_exercise")

func _expect(condition: bool, label: String) -> bool:
	if not condition:
		failed = true
		push_error("slice_launcher_smoke: "+label)
	return condition

func _exercise() -> void:
	var ui = Launcher.instantiate()
	root.add_child(ui)
	await process_frame
	_expect(ui.menu.visible and not ui.mission.visible and ui.dispatch==null,"launcher starts in catalog")
	_expect(ui.contract_buttons.size()==6,"six entries")
	var opened := 0
	for id in ["reserve_a","reserve_b","priority_a","priority_b","isolation_a","isolation_b"]:
		var button: Button = ui.contract_buttons[id].button
		button.pressed.emit()
		if _expect(ui.active_contract_id==id and ui.dispatch!=null,id+": catalog opens actual game scene"):
			opened += 1
			_expect(not ui.menu.visible and ui.mission.visible and ui.dispatch.spec.id==id,id+": title opened")
			_expect(ui.dispatch.outcome.status=="active" and ui.dispatch.state.turn==0,id+": starts at the real first turn")
			_expect(ui.dispatch.reducer!=null and ui.dispatch.evaluator!=null and ui.dispatch.reducer.resource_path=="res://core/grid_sim.gd" and ui.dispatch.evaluator.resource_path=="res://core/mission_eval.gd",id+": no fixture fallback")
			if id == "reserve_a":
				ui.dispatch.preview_button.pressed.emit()
				ui.dispatch.commit_button.pressed.emit()
				_expect(ui.dispatch.state.turn==1,"player preview and confirm")
				ui.repeat_button.pressed.emit()
				_expect(ui.active_contract_id==id and ui.dispatch.state.turn==0 and ui.dispatch.history.is_empty(),"repeat resets the same contract")
			ui.back_button.pressed.emit()
			_expect(ui.menu.visible and not ui.mission.visible and ui.dispatch==null,id+": returns to same catalog")
			_expect(button.has_focus(),id+": focus returned to opened contract")
	# Redirect only file reads, not catalog button/handler code. No repository
	# data is modified, and this temporary folder is unique per smoke run.
	var directory := "user://launcher_smoke_%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
	var full := ProjectSettings.globalize_path(directory)
	if _expect(DirAccess.make_dir_absolute(full)==OK,"temporary catalog"):
		ui.contract_directory = directory
		ui.contract_buttons.reserve_a.button.pressed.emit()
		_expect(ui.dispatch==null and ui.menu_error.is_visible_in_tree() and ui.menu_error.text.contains("не найден"),"missing file stays in menu with explanation")
		var file := directory.path_join("reserve_a.json")
		_write(file,"{ bad")
		ui.contract_buttons.reserve_a.button.pressed.emit()
		_expect(ui.dispatch==null and ui.menu_error.text.contains("некорректный JSON"),"bad JSON stays in menu with explanation")
		_write(file,'{"id":"reserve_a","title":"Резерв","nodes":[],"links":[]}')
		ui.contract_buttons.reserve_a.button.pressed.emit()
		_expect(ui.dispatch==null and ui.menu_error.text.contains("Grid 1"),"valid JSON with wrong schema is rejected")
		var source := "res://data/scenarios/reserve_a.json"
		if FileAccess.file_exists(source):
			var malformed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(source))
			malformed.erase("horizon")
			_write(file,JSON.stringify(malformed))
			ui.contract_buttons.reserve_a.button.pressed.emit()
			_expect(ui.dispatch==null and ui.menu_error.text.contains("Ошибка контракта"),"invalid objectives never enter the game")
			_write(file,FileAccess.get_file_as_string(source))
			ui.contract_buttons.reserve_a.button.pressed.emit()
			_expect(ui.dispatch!=null and not ui.menu_error.get_parent().visible,"valid reread recovers without restart")
			ui.back_button.pressed.emit()
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
		DirAccess.remove_absolute(full)
	print("slice_launcher_smoke: %d contracts, repeat/back and validation: %s" % [opened,"FAIL" if failed else "PASS"])
	ui.queue_free()
	await process_frame
	quit(1 if failed else 0)

func _write(path: String, data: String) -> void:
	var file := FileAccess.open(path,FileAccess.WRITE)
	if _expect(file != null,"write temporary test scenario"):
		file.store_string(data)

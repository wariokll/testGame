extends SceneTree
## Integrated checkout only. Exercises the UI boundary, not the allocator.
## Run from the checkout: godot --headless --path game --script res://ui/dispatch_contract_smoke.gd
const UI := preload("res://ui/dispatch.tscn")
var failed := false
var announced: Array = []

func _initialize() -> void:
	call_deferred("_exercise")

func _json(path: String):
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func _expect(pass_test: bool, where: String) -> bool:
	if not pass_test:
		failed = true
		push_error("dispatch_contract_smoke: " + where)
	return pass_test

func _exercise() -> void:
	var model = load("res://core/grid_sim.gd")
	var path := ProjectSettings.globalize_path("res://").path_join("../tests/fixtures/scenario_replays.json")
	var matrix = _json(path)
	if not _expect(model != null and typeof(matrix) == TYPE_DICTIONARY, "нужны интегрированные Core/Content и матрица реплеев"):
		quit(1)
		return
	var screen = UI.instantiate()
	root.add_child(screen)
	screen.turn_committed.connect(func(s,c,e): announced.append(s.turn))
	var completed := 0
	for entry in matrix.cases:
		var spec = _json("res://data/scenarios/%s.json" % entry.scenario)
		var run := "%s / %s" % [entry.scenario,entry.plan]
		if not _expect(typeof(spec) == TYPE_DICTIONARY,run+": нет сценария"):
			continue
		screen.configure(spec,model)
		announced.clear()
		for batch in matrix.plans[entry.plan]:
			for command in batch:
				var selected: Dictionary = command.duplicate(true)
				if selected.kind == "priority":
					selected.value = int(selected.value)
				var item: int = screen.options.find(selected)
				if _expect(item>=0 and not screen.add.disabled,run+": действие отсутствует в пульте "+str(command)):
					var count: int = screen.draft.size()
					screen.select.select(item)
					screen.add.pressed.emit()
					_expect(screen.draft.size()==count+1,run+": кнопка не добавила действие")
			var original: Dictionary = screen.state.duplicate(true)
			screen.preview_button.pressed.emit()
			if not _expect(not screen.commit_button.disabled and screen.state==original,run+": предпросмотр"):
				break
			var prediction: Dictionary = screen.projected.state.duplicate(true)
			screen.commit_button.pressed.emit()
			_expect(screen.state==prediction,run+": не тот подтверждённый снимок")
		var desired := "won" if entry.expect.won else "lost"
		_expect(screen.outcome.status==desired and announced.size()==int(spec.horizon),run+": неверные итог/число событий")
		_expect(screen.restart_button.visible and screen.commit_button.disabled and not screen.report_text.text.strip_edges().is_empty(),run+": нет завершённого экрана")
		completed += 1
	_expect(completed==12,"ожидались 12 сценарий×план")
	print("dispatch_contract_smoke: %d UI contract replays: %s" % [completed,"FAIL" if failed else "PASS"])
	screen.queue_free()
	await process_frame
	quit(1 if failed else 0)

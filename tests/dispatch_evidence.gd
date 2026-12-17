extends SceneTree
# godot --headless --path game --script "$PWD/tests/dispatch_evidence.gd"
const Grid := preload("res://core/grid_sim.gd")
const Screen := preload("res://ui/dispatch.tscn")
const PACK := "res://data/depot_relief/"
var failures := 0

func _initialize() -> void:
	call_deferred("_exercise")

func _expect(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error("dispatch_evidence: " + label)

func _load(id: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(PACK + id + ".json"))

func _cmd(kind: String, id: String, value: Variant) -> Dictionary:
	return {"kind":kind,"id":id,"value":value}

func _preview(screen, commands: Array) -> void:
	for command in commands:
		var index: int = screen.options.find(command)
		_expect(index >= 0,"select actual action " + str(command))
		if index < 0:
			continue
		screen.select.select(index)
		screen.add.pressed.emit()
	var before: Dictionary = screen.state.duplicate(true)
	screen.preview_button.pressed.emit()
	_expect(screen.state == before and not screen.commit_button.disabled,"preview leaves confirmed snapshot untouched")
	_expect(screen.projected == Grid.commit(before,commands),"same commands and result as Grid commit")
	_expect(not screen.report_text.text.contains("невозмож"),"never assert future infeasibility")

func _confirm(screen) -> void:
	var expected: Dictionary = screen.projected.state
	screen.commit_button.pressed.emit()
	_expect(screen.state == expected,"accept preview through the visible control")

func _loss(screen) -> int:
	var total := 0
	for snapshot in screen.history:
		for node in snapshot.nodes.values():
			total += int(node.demand) - int(node.served)
	return total

func _visible(screen, size: Vector2i) -> void:
	await process_frame
	await process_frame
	var viewport := Rect2(Vector2.ZERO, Vector2(size))
	for control in [screen.preview_button,screen.commit_button,screen.dock_summary,
			screen.dock_evidence,screen.dock_confirmed,screen.dock_total]:
		_expect(control.is_visible_in_tree() and viewport.encloses(control.get_global_rect()),
			"%s pinned dock geometry: %s" % [size,control.get_global_rect()])

func _exercise() -> void:
	var screen = Screen.instantiate()
	root.add_child(screen)
	var charge := _cmd("buffer","clinic","charge")
	var discharge := _cmd("buffer","clinic","discharge")
	var bypass := _cmd("switch","bypass",true)
	var high := _cmd("priority","pump",4)
	var low := _cmd("priority","pump",1)
	for size in [Vector2i(800,600),Vector2i(960,720)]:
		root.size = size
		var lab := _load("relief_lab")
		screen.configure(lab,Grid)
		_preview(screen,[bypass,charge])
		_confirm(screen)
		_preview(screen,[discharge])
		_expect(screen.dock_summary.text.contains("хода 2: Лаборатория, 0 из 1") and
			screen.dock_evidence.text.contains("Если подтвердить: На пути обрыв: «Линия клиники»"),
			"laboratory deadline points to the actual outage, not the low aggregate loss")
		await _visible(screen,size)
		_confirm(screen)
		_expect(screen.outcome.status == "lost" and _loss(screen) == 1 and
			screen.dock_confirmed.text.contains("Промах 2:"),"same missed window proven by commit")

		var pump := _load("relief_pump")
		var plans := [[[charge],[high,discharge],[low],[]],[[charge],[discharge],[high],[low]]]
		for row in plans.size():
			var plan: Array = plans[row]
			screen.configure(pump,Grid)
			_expect(screen.dock_confirmed.text.is_empty() and screen.dock_confirmed.tooltip_text.is_empty(),
				"new scenario clears prior confirmed miss and its tooltip")
			for i in plan.size():
				_preview(screen,plan[i])
				if i == 2 and row == 0:
					_expect(screen.dock_summary.text.contains("хода 3: Насос, 2 из 3") and
						screen.dock_evidence.text.contains("Не осталось доступной энергии") and
						not screen.dock_evidence.text.contains("приоритет"),"exact pump window and witnessed energy; no guessed priority")
					_expect(screen.dock_confirmed.text.is_empty(),"preview not yet committed")
					_expect(screen.dock_total.text.contains("Зал: 5/11 → 8") and
						screen.report_text.text.contains("Зал за контракт: 5 / 11 ед. С планом: 8"),"cumulative Hall target separate from pump deadline")
					await _visible(screen,size)
				elif i == 3 and row == 0:
					_expect(screen.dock_confirmed.text.contains("Промах 3: Насос 2/3") and
						not screen.dock_summary.text.contains("Окно хода 4"),"new projection does not relabel old failure")
					var witnessed: Dictionary = screen.projected.duplicate(true)
					screen.restore_checkpoint({"state":screen.state,"history":screen.history,
						"outcome":screen.outcome,"events":screen.last_events})
					_expect(screen.projected.is_empty() and screen.dock_confirmed.text.contains("Промах 3: Насос 2/3"),
						"validated snapshot restores the observed miss but not forecast draft")
					_preview(screen,plan[i])
					_expect(screen.projected == witnessed,"same preview after checkpoint restoration")
				_confirm(screen)
			var expected := "lost" if row == 0 else "won"
			_expect(screen.outcome.status == expected and _loss(screen) == 4,"equal total loss, different window verdict")

		var signal_map := _load("relief_signal")
		screen.configure(signal_map,Grid)
		_preview(screen,[])
		_expect(screen.dock_evidence.text.contains("обрыв") and screen.dock_confirmed.text.is_empty(),
			"recoverable first shortage is a physical outage, not a missed binding window")
		_confirm(screen)
		_expect(screen.outcome.status == "active","a non-window shortage is not defeat")
		_preview(screen,[bypass,_cmd("buffer","signal","charge")])
		_expect(screen.dock_evidence.text.is_empty(),"recovered service does not inherit the previous cause")
		_confirm(screen)
		_preview(screen,[_cmd("buffer","signal","discharge")])
		_confirm(screen)
		_expect(screen.outcome.status == "won" and _loss(screen) == 1 and screen.dock_confirmed.text.is_empty(),
			"one genuine shortage recovered without resetting the route")
		await _visible(screen,size)
	print("dispatch_evidence: two viewport sizes; actual relief maps, checkpoint restore, and distinct outcomes: ",
		"FAIL" if failures else "PASS")
	screen.queue_free()
	await process_frame
	quit(1 if failures else 0)

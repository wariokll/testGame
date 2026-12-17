extends SceneTree
# godot --headless --path game --script "$PWD/tests/forecast_guide.gd"
const Grid := preload("res://core/grid_sim.gd")
const Screen := preload("res://ui/dispatch.tscn")
var failed := false

func _initialize() -> void:
	call_deferred("_exercise")

func _expect(condition: bool, label: String) -> void:
	if not condition:
		failed = true
		push_error("forecast_guide: " + label)

func _settle() -> void:
	for i in range(4):
		await process_frame

func _space() -> void:
	for down in [true,false]:
		var key := InputEventKey.new()
		key.keycode = KEY_SPACE
		key.pressed = down
		root.push_input(key)

func _wheel_up(position: Vector2) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.position = position
	mouse.global_position = position
	mouse.button_index = MOUSE_BUTTON_WHEEL_UP
	mouse.factor = 1.0
	mouse.pressed = true
	root.push_input(mouse)

func _content(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("res://data/" + path + ".json"))

func _snapshot(screen) -> Dictionary:
	return {"state":screen.state.duplicate(true),"draft":screen.draft.duplicate(true),
		"forecast":screen.projected.duplicate(true),"outcome":screen.outcome.duplicate(true),
		"report":screen.report_text.text,"commit_disabled":screen.commit_button.disabled}

func _cmd(kind: String, id: String, value: Variant) -> Dictionary:
	return {"kind":kind,"id":id,"value":value}

func _turn(screen, plan: Array, with_guide: bool) -> void:
	for command in plan:
		var index: int = screen.options.find(command)
		_expect(index >= 0,"valid visible action")
		if index < 0:
			return
		screen.select.select(index)
		screen.add.pressed.emit()
	screen.preview_button.pressed.emit()
	var reference: Dictionary = Grid.commit(screen.state,plan)
	_expect(screen.projected == reference,"baseline preview/commit")
	if with_guide:
		var before := _snapshot(screen)
		screen.guide.toggle.grab_focus()
		_space()
		await _settle()
		_expect(screen.guide.panel.is_visible_in_tree() and _snapshot(screen) == before,
			"help opens on a pending decision without altering it")
		_space()
		await _settle()
		_expect(not screen.guide.panel.visible and _snapshot(screen) == before,
			"return from help keeps unchanged approval")
	screen.commit_button.pressed.emit()
	_expect(screen.state == reference.state,"same transition after reading help")

func _exercise() -> void:
	var lab := _content("depot_relief/relief_lab")
	var signal_map := _content("depot_relief/relief_signal")
	var screen = Screen.instantiate()
	root.add_child(screen)
	for dim in [Vector2i(800,600),Vector2i(960,720),Vector2i(1366,768)]:
		root.size = dim
		screen.configure(lab,Grid)
		await _settle()
		var viewport := Rect2(Vector2.ZERO,Vector2(dim))
		_expect(screen.guide.toggle.visible and not screen.guide.panel.visible and not screen.guide.toggle.has_focus(),
			"guide available without auto opening or stealing focus at " + str(dim))
		var rect: Rect2 = screen.commit_button.get_global_rect()
		var prior: Dictionary = _snapshot(screen)
		screen.body_scroll.scroll_vertical = 37
		await _settle()
		var start_scroll: int = screen.body_scroll.scroll_vertical
		screen.guide.toggle.grab_focus()
		_space()
		await _settle()
		_expect(screen.guide.panel.visible and screen.guide.close.has_focus() and
			screen.body_scroll.get_global_rect().encloses(screen.guide.close.get_global_rect()) and
			screen.body_scroll.get_global_rect().intersects(screen.guide.panel.get_global_rect()),
			"keyboard opens visible help and close at " + str(dim))
		_expect(rect == screen.commit_button.get_global_rect() and viewport.encloses(rect) and
			viewport.encloses(screen.preview_button.get_global_rect()),"fixed controls stay visible and still")
		_expect(_snapshot(screen) == prior,"help changes no gameplay or report state")
		var at_help: int = screen.body_scroll.scroll_vertical
		_expect(at_help > start_scroll,"opening scrolled the body to the guide")
		_wheel_up(screen.body_scroll.get_global_rect().position + Vector2(120,100))
		await _settle()
		_expect(screen.body_scroll.scroll_vertical < at_help,"manual wheel scroll while open")
		_space()
		await _settle()
		_expect(not screen.guide.panel.visible and screen.guide.toggle.has_focus() and
			screen.body_scroll.scroll_vertical == start_scroll,
			"keyboard dismissal restores focus and original scroll")

		screen.configure(signal_map,Grid)
		_expect(screen.guide.toggle.visible and not screen.guide.panel.visible,"guide is available and closed again on another early map")
		screen.configure(_content("campaign/depot_final"),Grid)
		_expect(not screen.guide.toggle.visible and not screen.guide.panel.visible,"no guide on the final contract")
		screen.configure(_content("scenarios/priority_a"),Grid)
		_expect(not screen.guide.toggle.visible and not screen.guide.panel.visible,"no cue on blind A/B cards")

	var charge := _cmd("buffer","clinic","charge")
	var discharge := _cmd("buffer","clinic","discharge")
	var bypass := _cmd("switch","bypass",true)
	var cut := _cmd("switch","section",false)
	screen.configure(lab,Grid)
	await _turn(screen,[bypass,charge],true)
	await _turn(screen,[discharge],true)
	_expect(screen.outcome.status == "lost","strict laboratory order still loses for lower total loss")
	screen.configure(lab,Grid)
	await _turn(screen,[cut,charge],true)
	await _turn(screen,[bypass,discharge],true)
	_expect(screen.outcome.status == "won","strict laboratory order still wins for correct delivery")
	print("forecast_guide: voluntary keyboard/scroll at 800, 960, 1366; unchanged win/loss: ",
		"FAIL" if failed else "PASS")
	screen.queue_free()
	await process_frame
	quit(1 if failed else 0)

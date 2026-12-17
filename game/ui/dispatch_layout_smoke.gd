extends SceneTree
## Integrated geometry + observable-deadline smoke. No graphical acceptance.
## godot --headless --path game --script res://ui/dispatch_layout_smoke.gd
const Launcher := preload("res://ui/slice_launcher.tscn")
var failed := false

func _initialize() -> void:
	call_deferred("_exercise")

func _expect(pass_test: bool, label: String) -> bool:
	if not pass_test:
		failed = true
		push_error("dispatch_layout_smoke: "+label)
	return pass_test

func _settle() -> void:
	await process_frame
	await process_frame

func _contained(control: Control, viewport: Rect2) -> bool:
	return control.is_visible_in_tree() and viewport.encloses(control.get_global_rect())

func _exercise() -> void:
	var launcher = Launcher.instantiate()
	root.add_child(launcher)
	for viewport_size in [Vector2i(800,600),Vector2i(960,720)]:
		root.size = viewport_size
		var viewport := Rect2(Vector2.ZERO,Vector2(viewport_size))
		for id in ["reserve_a","reserve_b","priority_a","priority_b","isolation_a","isolation_b"]:
			launcher.contract_buttons[id].button.pressed.emit()
			if not _expect(launcher.dispatch!=null,"%s: open %s" % [viewport_size,id]):
				continue
			var ui = launcher.dispatch
			await _settle()
			var expected_top := Rect2(ui.body_scroll.get_global_rect())
			var key := "%s %s" % [viewport_size,id]
			var chart: Rect2 = ui.graph.get_global_rect()
			var confirm: Rect2 = ui.commit_button.get_global_rect()
			_expect(_contained(ui.graph,expected_top) and _contained(ui.graph,ui.graph.get_parent().get_global_rect()),key+": full diagram")
			_expect(_contained(ui.select,expected_top) and _contained(ui.add,expected_top),key+": action entry visible")
			_expect(_contained(ui.preview_button,viewport) and _contained(ui.commit_button,viewport) and ui.commit_button.disabled,key+": persistent actions before preview")
			if id == "isolation_a":
				_expect(_contained(ui.forecast,expected_top) and ui.forecast.text.contains("Плановый обрыв, ход 2: «Линия клиники»"),key+": future outage visible by name and turn")
			if id == "priority_a":
				# First plan does not satisfy the exact first-turn checkpoint.
				ui.preview_button.pressed.emit()
				await _settle()
				_expect(ui.state.turn==0 and ui.outcome.status=="active" and ui.dock_heading.text.contains("ПРОПУСК ОКНА"),key+": tentative missed window, not early defeat")
				_expect(ui.dock_summary.text.contains("Насос, 1 из 3 ед.") and ui.dock_summary.text.contains("Подача позже не засчитывается"),key+": concrete missed quantity/deadline")
				var pick: int = ui.options.find({"kind":"priority","id":"pump","value":3})
				if _expect(pick>=0,key+": priority selectable on actual console"):
					ui.select.select(pick)
					ui.add.pressed.emit()
				_expect(ui.draft.size()==1 and ui.commit_button.disabled,key+": Add invalidates preview")
				ui.preview_button.pressed.emit()
				await _settle()
				_expect(not ui.dock_heading.text.contains("ПРОПУСК ОКНА"),key+": corrected plan meets the window")
				_expect(ui.graph.get_global_rect()==chart and ui.commit_button.get_global_rect()==confirm,key+": preview leaves diagram and dock in place")
				ui.commit_button.pressed.emit()
				await _settle()
				_expect(ui.state.turn==1 and ui.state.nodes.pump.served==3 and ui.outcome.status=="active",key+": correct turn via Confirm")
				_expect(ui.graph.get_global_rect()==chart,key+": diagram stable after commit")
				var vbar: ScrollBar = ui.body_scroll.get_v_scroll_bar()
				ui.body_scroll.scroll_vertical = int(vbar.max_value)
				await _settle()
				_expect(ui.body_scroll.scroll_vertical>0 and ui.commit_button.get_global_rect()==confirm and _contained(ui.preview_button,viewport),key+": dock fixed while body scrolls")
				print("%s confirm=%s, full diagram=%s" % [key,confirm,chart])
			launcher.back_button.pressed.emit()
	print("dispatch_layout_smoke: 6 maps × 2 viewport sizes; actionable miss and stable dock: ", "FAIL" if failed else "PASS")
	launcher.queue_free()
	await process_frame
	quit(1 if failed else 0)

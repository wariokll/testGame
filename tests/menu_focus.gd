extends SceneTree
# Standalone regression: actual visible rectangles, not just focus ownership.
const Launcher := preload("res://ui/slice_launcher.tscn")
var failed := false

func _initialize() -> void:
	call_deferred("_exercise")

func expect(value: bool, label: String) -> void:
	if not value:
		failed = true
		push_error("menu_focus: "+label)

func settle() -> void:
	for i in range(3):
		await process_frame

func reachable(menu: ScrollContainer, button: Button) -> bool:
	return button.is_visible_in_tree() and button.has_focus() and menu.get_global_rect().encloses(button.get_global_rect())

func _exercise() -> void:
	for dim in [Vector2i(800,600),Vector2i(960,720),Vector2i(1366,768)]:
		root.size = dim
		var ui = Launcher.instantiate()
		var private_prefix := "user://fresh_menu_%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
		for id in ui.CHAPTERS:
			ui.chapter_slot_overrides[id] = private_prefix+id+".json"
		root.add_child(ui)
		await settle()
		expect(reachable(ui.menu,ui.campaign_entry) and ui.menu.scroll_vertical==0,"fresh Depot is actually on-screen at "+str(dim))
		for id in ui.CHAPTERS:
			expect(not FileAccess.file_exists(ui.chapter_slot_overrides[id]),"menu focus never writes a slot")
		ui._focus_diagnostics()
		await settle()
		expect(reachable(ui.menu,ui.contract_buttons.reserve_a.button),"diagnostic jump retains real visibility at "+str(dim))
		ui.contract_buttons.isolation_b.button.pressed.emit()
		expect(ui.active_contract_id=="isolation_b","diagnostic route opens stored target")
		ui.back_button.pressed.emit()
		await settle()
		expect(reachable(ui.menu,ui.contract_buttons.isolation_b.button),"returned diagnostic is visible at "+str(dim))

		# Keeping focus on the Depot button is not approval to snap back
		# after a wheel/drag handled before the scheduled reveal.
		ui._focus_chapter(ui.DEPOT)
		var ticket: int = ui.reveal_ticket
		var wheel := InputEventMouseButton.new()
		wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
		wheel.pressed = true
		wheel.position = Vector2(dim)*0.45
		root.push_input(wheel)
		expect(ui.reveal_ticket!=ticket,"actual scroll input supersedes older reveal")
		var bar: ScrollBar = ui.menu.get_v_scroll_bar()
		ui.menu.scroll_vertical = int(bar.max_value-bar.page)
		await settle()
		expect(ui.menu.scroll_vertical>0 and ui.campaign_entry.has_focus() and not ui.menu.get_global_rect().encloses(ui.campaign_entry.get_global_rect()),"manual viewport is not reset at "+str(dim))
		root.remove_child(ui)
		ui.queue_free()
		await process_frame
	print("menu_focus: 3 sizes, visible initial and diagnostic return, user scroll preserved: "+("FAIL" if failed else "PASS"))
	quit(1 if failed else 0)

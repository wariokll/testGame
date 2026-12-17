extends SceneTree
# Source-only UI smoke. Isolated files, real installed maps and actual button signals.
const Launcher := preload("res://ui/slice_launcher.tscn")
const Store := preload("res://core/campaign_save.gd")
var slot := "user://flow_depot_%d_%d.json" % [OS.get_process_id(),Time.get_ticks_usec()]
var relief := slot.replace("flow_depot","flow_relief")
var ui
var bad := 0
var turns := 0

func _initialize() -> void:
	call_deferred("_exercise")

func check(value: bool, label: String) -> bool:
	if not value:
		bad += 1
		push_error("relief_flow: "+label)
	return value

func open_window(directory := "res://data/depot_relief", relief_slot := "") -> void:
	ui = Launcher.instantiate()
	ui.campaign_save_path = slot
	ui.relief_save_path = relief if relief_slot.is_empty() else relief_slot
	ui.relief_directory = directory
	root.add_child(ui)

func close_window() -> void:
	root.remove_child(ui)
	ui.queue_free()

func write_file(path: String, data: String) -> void:
	var f := FileAccess.open(path,FileAccess.WRITE)
	if check(f != null,"write synthetic checkpoint"):
		f.store_string(data)
		f.close()

func press_turn(commands: Array) -> bool:
	if not check(ui.dispatch != null, "dispatch is open"):
		return false
	var before: int = ui.dispatch.state.turn
	for c in commands:
		var action: Dictionary = c.duplicate(true)
		if action.kind == "priority":
			action.value = int(action.value)
		var i: int = ui.dispatch.options.find(action)
		if not check(i >= 0 and not ui.dispatch.add.disabled,"action selectable "+str(action)):
			return false
		ui.dispatch.select.select(i)
		ui.dispatch.add.pressed.emit()
	ui.dispatch.preview_button.pressed.emit()
	if not check(not ui.dispatch.commit_button.disabled and ui.dispatch.state.turn==before, "forecast before apply"):
		return false
	ui.dispatch.commit_button.pressed.emit()
	turns += 1
	return check(ui.dispatch.state.turn == before+1 and ui.checkpoint.state.turn==before+1, "confirmed turn durable")

func win_contract(id: String, plan: Array, start := 0) -> bool:
	if not check(ui.dispatch!=null and ui.active_contract_id==id and ui.dispatch.state.turn==start, "entered "+id):
		return false
	for i in range(start,plan.size()):
		if not press_turn(plan[i]): return false
	if not check(ui.checkpoint.outcome.status=="won" and ui.campaign_advance.visible and not ui.campaign_advance.disabled,"can advance "+id):
		return false
	ui.campaign_advance.pressed.emit()
	return true

func cmd(k: String,id: String,value) -> Dictionary:
	return {"kind":k,"id":id,"value":value}

func _exercise() -> void:
	root.size = Vector2i(800,600)
	var args := OS.get_cmdline_user_args()
	var phase := "" if args.is_empty() else args[0]
	if not phase.is_empty():
		# tools/test.sh gives these two separate engine processes one unique XDG.
		slot = "user://chapter_process_depot.json"
		relief = "user://chapter_process_relief.json"
		if phase not in ["restart-prepare","restart-resume"]:
			push_error("unknown test phase")
			quit(2)
			return
	open_window()
	if phase=="restart-resume":
		var depot_before := FileAccess.get_file_as_string(slot)
		var relief_before := FileAccess.get_file_as_string(relief)
		check(ui.relief_entry.text.contains("Продолжить"),"process #2 detects second chapter")
		ui.relief_entry.pressed.emit()
		check(ui.dispatch!=null and ui.active_contract_id=="relief_signal" and ui.checkpoint.state.turn==1,"process #2 restores exact confirmed turn")
		check(FileAccess.get_file_as_string(slot)==depot_before and FileAccess.get_file_as_string(relief)==relief_before,"process #2 opens read-only")
		close_window()
		if bad==0:
			for path in [slot,relief]:
				check(DirAccess.remove_absolute(ProjectSettings.globalize_path(path))==OK,"remove unique CI slot")
		await process_frame
		print("relief_flow restart-resume: ", "PASS" if bad==0 else "FAIL")
		quit(0 if bad==0 else 1)
		return
	if not check(not FileAccess.file_exists(slot) and not FileAccess.file_exists(relief) and ui.relief_entry.disabled,"fresh install does not create either slot"):
		quit(1)
		return
	ui.relief_entry.pressed.emit()
	check(not FileAccess.file_exists(relief) and not ui.campaign_mode,"direct relief button signal cannot bypass locked chapter")
	var full := ProjectSettings.globalize_path("res://").path_join("../tests/fixtures/depot_campaign_replays.json")
	var matrix = JSON.parse_string(FileAccess.get_file_as_string(full))
	var wins := {}
	for e in matrix.cases:
		if e.expect.won and not wins.has(e.scenario):
			wins[e.scenario] = e.commands
	ui.campaign_entry.pressed.emit()
	for id in ["depot_reserve","depot_priority","depot_section","depot_final"]:
		if not win_contract(id,wins[id]):
			quit(1)
			return
	var depot_bytes := FileAccess.get_file_as_string(slot)
	check(not FileAccess.file_exists(relief),"finishing Depot never auto-starts or writes the next chapter")
	await process_frame
	await process_frame
	var viewport := Rect2(Vector2.ZERO,Vector2(800,600))
	check(ui.next_chapter.is_visible_in_tree() and viewport.encloses(ui.next_chapter.get_global_rect()) and ui.next_chapter.has_focus(),"reachable continuation at 800x600")
	var corrupted := "{synthetic corrupt chapter"
	write_file(relief,corrupted)
	ui.next_chapter.pressed.emit()
	check(ui.campaign_finish.is_visible_in_tree() and ui.active_chapter==ui.DEPOT and ui.bridge_status.text.contains("повреждён") and FileAccess.get_file_as_string(relief)==corrupted,"failed bridge stays on original ending without overwriting")
	write_file(relief,depot_bytes)
	ui.next_chapter.pressed.emit()
	check(ui.dispatch==null and ui.bridge_status.text.contains("другой кампании") and FileAccess.get_file_as_string(relief)==depot_bytes,"copying completed Depot into relief slot cannot forge access or completion")
	check(DirAccess.remove_absolute(ProjectSettings.globalize_path(relief))==OK,"remove synthetic forged slot")
	# Swapping the prerequisite *after* the ending opened must also fail.
	write_file(slot,corrupted)
	ui.next_chapter.pressed.emit()
	check(ui.dispatch==null and not FileAccess.file_exists(relief) and FileAccess.get_file_as_string(slot)==corrupted,"on-disk prerequisite rechecked at bridge click")
	write_file(slot,depot_bytes)
	ui.next_chapter.pressed.emit()
	if not check(ui.dispatch!=null and ui.active_contract_id=="relief_signal" and FileAccess.file_exists(relief),"enter actual first new contract"):
		quit(1)
		return
	var shunt := cmd("switch","bypass",true)
	var signal_plan := [[],[shunt,cmd("buffer","signal","charge")],[cmd("buffer","signal","discharge")]]
	var charge := cmd("buffer","clinic","charge")
	var discharge := cmd("buffer","clinic","discharge")
	var lab_plan := [[cmd("switch","section",false),charge],[shunt,discharge]]
	var pump_plan := [[charge],[discharge],[cmd("priority","pump",4)],[cmd("priority","pump",1)]]
	# No preseed: recover after the first real outage, then test a genuine reopen.
	if not press_turn(signal_plan[0]):
		quit(1)
		return
	var first_saved := FileAccess.get_file_as_string(relief)
	if phase=="restart-prepare":
		check(FileAccess.get_file_as_string(slot)==depot_bytes and not first_saved.is_empty(),"process #1 retains both files")
		close_window()
		await process_frame
		print("relief_flow restart-prepare: ", "PASS" if bad==0 else "FAIL")
		quit(0 if bad==0 else 1)
		return
	close_window()
	open_window("res://data/absent_relief")
	check(not ui.relief_entry.disabled and ui.relief_status.text.contains("не найден"),"absent pack is diagnosed separately")
	ui.relief_entry.pressed.emit()
	check(ui.dispatch==null and ui.menu.visible and FileAccess.get_file_as_string(relief)==first_saved,"missing pack neither starts from zero nor rewrites")
	ui.campaign_entry.pressed.emit()
	check(ui.campaign_finish.is_visible_in_tree() and ui.active_chapter==ui.DEPOT,"missing new content does not block original ending")
	close_window()
	open_window("res://data/depot_relief",slot)
	ui.relief_entry.pressed.emit()
	check(ui.dispatch==null and ui.relief_status.text.contains("разные файлы") and FileAccess.get_file_as_string(slot)==depot_bytes,"colliding slot paths cannot overwrite old campaign")
	close_window()
	open_window()
	check(not ui.relief_entry.disabled and ui.relief_entry.text.contains("Продолжить"),"main menu offers separated resume")
	ui.relief_entry.pressed.emit()
	if not win_contract("relief_signal",signal_plan,1) or not win_contract("relief_lab",lab_plan) or not win_contract("relief_pump",pump_plan):
		quit(1)
		return
	check(ui.campaign_finish.is_visible_in_tree() and not ui.next_chapter.visible and ui.checkpoint.progress.completed.size()==3,"all three relief contracts complete and no looping continuation")
	var last := FileAccess.get_file_as_string(relief)
	check(FileAccess.get_file_as_string(slot)==depot_bytes and Store.load_file(ui.campaign_content,relief).outcome.status=="complete","both endings durable and original bytes unchanged")
	close_window()
	open_window()
	ui.campaign_entry.pressed.emit()
	ui.next_chapter.pressed.emit()
	check(ui.campaign_finish.is_visible_in_tree() and ui.active_chapter==ui.RELIEF and FileAccess.get_file_as_string(relief)==last,"bridge opens new ending without a reset")
	ui.back_button.pressed.emit()
	check(ui.relief_entry.text.contains("итог") and ui.relief_entry.has_focus(),"return goes to completed chapter")
	ui.relief_entry.pressed.emit()
	check(ui.active_chapter==ui.RELIEF and ui.campaign_finish.is_visible_in_tree() and FileAccess.get_file_as_string(slot)==depot_bytes,"independent endings can be reopened from menu")
	close_window()
	for path in [slot,relief]:
		check(DirAccess.remove_absolute(ProjectSettings.globalize_path(path))==OK,"remove synthetic slot")
	await process_frame
	print("relief_flow: 4 + 3 contracts, %d confirmed turns, protected independent slots, menu/restart: %s" % [turns,"PASS" if bad==0 else "FAIL"])
	quit(0 if bad==0 else 1)

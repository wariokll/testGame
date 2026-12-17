extends SceneTree
# Source only. Run after relief_flow.gd -- outage-prefix in the same isolated XDG.
const Launcher := preload("res://ui/slice_launcher.tscn")
const DEPOT_SLOT := "user://chapter_process_depot.json"
const RELIEF_SLOT := "user://chapter_process_relief.json"
const CANALS_SLOT := "user://chapter_process_canals.json"
const RELAY_SLOT := "user://chapter_process_relay.json"
const SLOT := "user://chapter_process_outage.json"
const EARLIER := [DEPOT_SLOT,RELIEF_SLOT,CANALS_SLOT,RELAY_SLOT]
const BROKEN := "{broken outage fixture"
var ui
var failed := false

func _initialize() -> void:
	call_deferred("_exercise")

func check(ok: bool, label: String) -> bool:
	if not ok:
		failed = true
		push_error("outage_flow: "+label)
	return ok

func open_window(outage_dir := "", slot_override := SLOT) -> void:
	ui = Launcher.instantiate()
	ui.chapter_slot_overrides = {ui.DEPOT:DEPOT_SLOT,ui.RELIEF:RELIEF_SLOT,ui.CANALS:CANALS_SLOT,ui.RELAY:RELAY_SLOT,ui.OUTAGE:slot_override}
	if not outage_dir.is_empty():
		ui.chapter_directory_overrides[ui.OUTAGE] = outage_dir
	root.add_child(ui)

func close_window() -> void:
	root.remove_child(ui)
	ui.queue_free()

func button(id: String) -> Button:
	return ui.chapter_entries[id].button

func old_bytes() -> Array:
	var saved := []
	for path in EARLIER:
		saved.append(FileAccess.get_file_as_bytes(path))
	return saved

func write(path: String, contents: String) -> void:
	var file := FileAccess.open(path,FileAccess.WRITE)
	if check(file!=null,"write isolated test fixture "+path):
		file.store_string(contents)
		file.close()

func remove(path: String) -> void:
	check(DirAccess.remove_absolute(path)==OK,"remove isolated fixture "+path)

func bounds(dim: Vector2i) -> Rect2:
	root.size = dim
	for i in range(3):
		await process_frame
	return Rect2(Vector2.ZERO,Vector2(dim))

func visible_in(control: Control, space: Rect2) -> bool:
	return control.is_visible_in_tree() and space.encloses(control.get_global_rect())

func click_visible(control: Button, viewport: Rect2) -> bool:
	if not check(visible_in(control,viewport) and not control.disabled,"pointer target visible: "+control.text):
		return false
	for down in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = control.get_global_rect().get_center()
		event.global_position = event.position
		event.pressed = down
		root.push_input(event,true)
	return true

func cmd(kind: String,id: String,value) -> Dictionary:
	return {"kind":kind,"id":id,"value":value}

func reserve_plan() -> Array:
	return [[cmd("buffer","bay","charge")],[cmd("switch","lamp_feed",false)],
		[cmd("buffer","bay","discharge")],[cmd("priority","vent",3)],
		[cmd("switch","clinic_feed",false),cmd("switch","lamp_feed",true)],
		[cmd("switch","lamp_feed",false),cmd("switch","clinic_feed",true)]]

func orders_plan() -> Array:
	return [[cmd("priority","market",3)],[cmd("switch","archive_alt",true)],
		[cmd("priority","pump",4)],[cmd("priority","archive",5)],[cmd("priority","pump",2)],
		[cmd("priority","archive",0),cmd("switch","market_alt",true)]]

func choose(command: Dictionary) -> bool:
	var index: int = ui.dispatch.options.find(command)
	if not check(index>=0 and not ui.dispatch.add.disabled,"offered command "+str(command)):
		return false
	ui.dispatch.select.select(index)
	ui.dispatch.add.pressed.emit()
	return true

func confirm(commands: Array) -> bool:
	var previous: int = ui.dispatch.state.turn
	for command in commands:
		if not choose(command): return false
	ui.dispatch.preview_button.pressed.emit()
	if not check(ui.dispatch.state.turn==previous and not ui.dispatch.commit_button.disabled,"forecast without committing"):
		return false
	ui.dispatch.commit_button.pressed.emit()
	return check(ui.checkpoint.state.turn==previous+1 and ui.dispatch.state.turn==previous+1,
		"progress relies on actual durable checkpoint")

func finish_contract(id: String, plan: Array, start := 0) -> bool:
	if not check(ui.active_contract_id==id and ui.checkpoint.state.turn==start,"enter correct contract "+id):
		return false
	for i in range(start,plan.size()):
		if not confirm(plan[i]): return false
	if not check(ui.checkpoint.outcome.status=="won" and ui.campaign_advance.visible and not ui.campaign_advance.disabled,
		"only confirmed win enables advance "+id):
		return false
	ui.campaign_advance.pressed.emit()
	return true

func prepare(older: Array) -> void:
	check(not FileAccess.file_exists(SLOT) and not button(ui.OUTAGE).disabled,"prefix finished but fifth slot is not created")
	close_window()
	open_window("res://data/no_outage_pack")
	button(ui.RELAY).pressed.emit()
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.RELAY and ui.bridge_status.text.contains("не найден")
		and not FileAccess.file_exists(SLOT),"missing fifth pack leaves the previous ending usable")
	close_window()
	var bad_dir := "user://outage_bad_manifest"
	check(DirAccess.make_dir_absolute(bad_dir)==OK,"prepare synthetic malformed manifest directory")
	write(bad_dir.path_join("manifest.json"),BROKEN)
	open_window(bad_dir)
	button(ui.OUTAGE).pressed.emit()
	check(ui.dispatch==null and ui.menu.visible and ui.chapter_entries[ui.OUTAGE].status.text.contains("некорректный JSON"),
		"malformed fifth manifest is not opened")
	close_window()
	remove(bad_dir.path_join("manifest.json"))
	remove(bad_dir)
	open_window("",RELAY_SLOT)
	button(ui.OUTAGE).pressed.emit()
	check(ui.dispatch==null and ui.chapter_entries[ui.OUTAGE].status.text.contains("разные файлы")
		and old_bytes()==older,"an earlier path alias cannot become the fifth save")
	close_window()
	open_window()
	button(ui.RELAY).pressed.emit()
	for dim in [Vector2i(800,600),Vector2i(960,720)]:
		var area := await bounds(dim)
		check(visible_in(ui.next_chapter,area) and ui.next_chapter.has_focus(),"actual Relay → repair button at "+str(dim))
	write(SLOT,BROKEN)
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.RELAY and ui.bridge_status.text.contains("повреждён")
		and FileAccess.get_file_as_string(SLOT)==BROKEN,"corrupt fifth slot is preserved")
	write(SLOT,FileAccess.get_file_as_string(RELAY_SLOT))
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.RELAY and ui.bridge_status.text.contains("другой кампании"),"fourth slot copied to fifth cannot open as repair")
	remove(SLOT)
	var held := DEPOT_SLOT+".held"
	check(DirAccess.rename_absolute(DEPOT_SLOT,held)==OK,"temporarily remove root prerequisite")
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.RELAY and ui.bridge_status.text.contains("Депо") and not FileAccess.file_exists(SLOT),
		"already open Relay ending fails closed if a distant prerequisite disappears")
	check(DirAccess.rename_absolute(held,DEPOT_SLOT)==OK,"restore original root checkpoint")
	var viewport := await bounds(Vector2i(800,600))
	if not click_visible(ui.next_chapter,viewport) or not check(ui.active_chapter==ui.OUTAGE and ui.active_contract_id=="canals_outage_reserve"
		and FileAccess.file_exists(SLOT),"pointer takes the real transition into newly saved repair"):
		quit(1)
		return
	if not finish_contract("canals_outage_reserve",reserve_plan()):
		quit(1)
		return
	if not check(ui.active_contract_id=="canals_outage_orders" and ui.checkpoint.progress.completed.size()==1,"second contract opens only after first win"):
		quit(1)
		return
	var plan := orders_plan()
	for i in range(2):
		if not confirm(plan[i]):
			quit(1)
			return
	var checkpoint_bytes := FileAccess.get_file_as_bytes(SLOT)
	var relay_text := FileAccess.get_file_as_string(RELAY_SLOT)
	write(RELAY_SLOT,BROKEN)
	ui.back_button.pressed.emit()
	check(button(ui.OUTAGE).disabled,"existing fifth slot does not bypass a corrupt prerequisite")
	button(ui.OUTAGE).pressed.emit()
	check(ui.dispatch==null and FileAccess.get_file_as_bytes(SLOT)==checkpoint_bytes,"blocked resume leaves saved repair intact")
	write(RELAY_SLOT,relay_text)
	close_window()
	open_window()
	button(ui.OUTAGE).pressed.emit()
	if not check(ui.active_contract_id=="canals_outage_orders" and ui.checkpoint.state.turn==2,"restored Relay exposes the exact repair checkpoint"):
		quit(1)
		return
	check(choose(plan[2][0]),"third move can be drafted")
	ui.dispatch.preview_button.pressed.emit()
	check(not ui.dispatch.draft.is_empty() and not ui.dispatch.projected.is_empty(),"preview is an unsaved local draft")
	check(old_bytes()==older and FileAccess.get_file_as_bytes(SLOT)==checkpoint_bytes,"two repair moves and four older endings persisted, not the draft")
	close_window()
	await conclude("Outage restart prepare: first repair won, second at turn 2")

func resume(older: Array) -> void:
	var saved := FileAccess.get_file_as_bytes(SLOT)
	var viewport := await bounds(Vector2i(800,600))
	var action := button(ui.OUTAGE)
	check(action.has_focus() and action.text.contains("Продолжить") and visible_in(action,viewport),
		"compact menu reveals focused fifth resume without manual search")
	if not click_visible(action,viewport) or not check(ui.active_chapter==ui.OUTAGE and ui.active_contract_id=="canals_outage_orders"
		and ui.checkpoint.state.turn==2 and ui.checkpoint.progress.completed.size()==1 and ui.dispatch.draft.is_empty(),
		"new Godot process restores second repair map without the unsaved draft"):
		quit(1)
		return
	check(ui.checkpoint.progress.turns==orders_plan().slice(0,2) and old_bytes()==older and FileAccess.get_file_as_bytes(SLOT)==saved,
		"resume keeps exact saved actions and reads all files without writing")
	if not finish_contract("canals_outage_orders",orders_plan(),2):
		quit(1)
		return
	check(ui.checkpoint.outcome.status=="complete" and ui.campaign_finish.is_visible_in_tree()
		and ui.checkpoint.progress.completed.size()==2 and not ui.next_chapter.visible,"both repair contracts finish the fifth chapter")
	var final_bytes := FileAccess.get_file_as_bytes(SLOT)
	for dim in [Vector2i(800,600),Vector2i(960,720),Vector2i(1366,768)]:
		var area := await bounds(dim)
		check(visible_in(ui.campaign_finish,area) and visible_in(ui.back_button,area),"repair ending fits "+str(dim))
		ui.back_button.pressed.emit()
		area = await bounds(dim)
		check(visible_in(button(ui.OUTAGE),area) and button(ui.OUTAGE).has_focus(),"return reveals the fifth card at "+str(dim))
		button(ui.OUTAGE).pressed.emit()
		check(ui.active_chapter==ui.OUTAGE and ui.campaign_finish.is_visible_in_tree(),"reopen saved repair ending")
	check(old_bytes()==older and FileAccess.get_file_as_bytes(SLOT)==final_bytes,"4 earlier files and completed fifth remain byte-identical")
	close_window()
	if not failed:
		for path in EARLIER+[SLOT]:
			remove(path)
	await conclude("Outage restart resume: all 4 + 3 + 1 + 1 + 2 contracts complete")

func conclude(message: String) -> void:
	await process_frame
	print(message+": "+("FAIL" if failed else "PASS"))
	quit(1 if failed else 0)

func _exercise() -> void:
	var xdg := OS.get_environment("XDG_DATA_HOME")
	var args := OS.get_cmdline_user_args()
	if not check(not xdg.is_empty() and OS.get_user_data_dir().begins_with(xdg.trim_suffix("/")+"/")
		and args.size()==1 and args[0] in ["outage-prepare","outage-resume"],"use an isolated XDG profile and explicit test phase"):
		quit(2)
		return
	root.size = Vector2i(800,600)
	open_window()
	for id in [ui.DEPOT,ui.RELIEF,ui.CANALS,ui.RELAY]:
		var record: Dictionary = ui._read_chapter_slot(id)
		if not check(record.ok and record.outcome.status=="complete","prefix really completed "+id):
			quit(1)
			return
	var older := old_bytes()
	if args[0]=="outage-prepare":
		await prepare(older)
	else:
		await resume(older)

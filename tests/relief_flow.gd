extends SceneTree
# Source-only UI smoke. Isolated files, real installed maps and actual button signals.
const Launcher := preload("res://ui/slice_launcher.tscn")
const Store := preload("res://core/campaign_save.gd")
var slot := "user://flow_depot_%d_%d.json" % [OS.get_process_id(),Time.get_ticks_usec()]
var relief := slot.replace("flow_depot","flow_relief")
var canals := slot.replace("flow_depot","flow_canals")
var relay := slot.replace("flow_depot","flow_relay")
var outage := slot.replace("flow_depot","flow_outage")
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

func open_window(directory := "res://data/depot_relief", relief_slot := "", canals_dir := "res://data/canals_trial", canals_slot := "", relay_dir := "", relay_slot := "") -> void:
	ui = Launcher.instantiate()
	ui.campaign_save_path = slot
	ui.relief_save_path = relief if relief_slot.is_empty() else relief_slot
	ui.relief_directory = directory
	ui.canals_directory = canals_dir
	ui.canals_save_path = canals if canals_slot.is_empty() else canals_slot
	ui.chapter_slot_overrides[ui.RELAY] = relay if relay_slot.is_empty() else relay_slot
	ui.chapter_slot_overrides[ui.OUTAGE] = outage
	if not relay_dir.is_empty():
		ui.chapter_directory_overrides[ui.RELAY] = relay_dir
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

func canals_plan() -> Array:
	return [[cmd("buffer","south_station","charge")],
		[cmd("buffer","south_station","discharge"),cmd("priority","south_radio",3)],
		[cmd("buffer","north_station","charge"),cmd("priority","south_radio",1)],
		[cmd("buffer","north_station","discharge"),cmd("priority","gate",3)]]

func relay_plan() -> Array:
	return [[cmd("buffer","west","charge"),cmd("priority","radio",3)],
		[cmd("buffer","west","discharge"),cmd("buffer","east","charge")],
		[cmd("buffer","east","discharge"),cmd("buffer","head","charge")],
		[cmd("buffer","head","discharge"),cmd("priority","radio",1)]]

func previous_bytes() -> Array:
	var result := []
	for path in [slot,relief,canals]:
		result.append(FileAccess.get_file_as_bytes(path))
	return result

func relay_card() -> Dictionary:
	return ui.chapter_entries[ui.RELAY]

func check_relay_layout() -> void:
	for dim in [Vector2i(800,600),Vector2i(960,720)]:
		var viewport := await settle_size(dim)
		var stage = ui.dispatch
		var scroll_rect: Rect2 = stage.body_scroll.get_global_rect()
		var confirm_rect: Rect2 = stage.commit_button.get_global_rect()
		check(is_inside(stage.graph,scroll_rect) and is_inside(stage.select,scroll_rect),"full Relay map and command at "+str(dim))
		check(is_inside(ui.back_button,viewport) and is_inside(stage.preview_button,viewport)
			and is_inside(stage.commit_button,viewport),"Relay actions reachable at "+str(dim))
		stage.body_scroll.scroll_vertical = int(stage.body_scroll.get_v_scroll_bar().max_value)
		await process_frame
		await process_frame
		check(stage.body_scroll.scroll_vertical>0 and stage.commit_button.get_global_rect()==confirm_rect
			and is_inside(stage.preview_button,viewport),"Relay confirmation stays sticky at "+str(dim))
		stage.body_scroll.scroll_vertical = 0

func resume_relay() -> void:
	var older := previous_bytes()
	var relay_bytes := FileAccess.get_file_as_bytes(relay)
	var rect := await settle_size(Vector2i(1366,768))
	check(relay_card().button.text.contains("Продолжить") and relay_card().button.has_focus()
		and is_inside(relay_card().button,rect),"fourth card is focused and visible after restart at 1366x768")
	relay_card().button.pressed.emit()
	if not check(ui.dispatch!=null and ui.active_chapter==ui.RELAY and ui.active_contract_id=="canals_relay_signal"
		and ui.checkpoint.state.turn==2 and ui.dispatch.draft.is_empty(),"separate Godot process resumes saved Relay move without draft"):
		quit(1)
		return
	check(ui.checkpoint.progress.turns==relay_plan().slice(0,2),"exact two prior Relay moves replay from disk")
	check(FileAccess.get_file_as_bytes(relay)==relay_bytes and previous_bytes()==older,"Relay resume reads all four slots without writing")
	if not win_contract("canals_relay_signal",relay_plan(),2):
		quit(1)
		return
	check(ui.checkpoint.outcome.status=="complete" and ui.campaign_finish.is_visible_in_tree() and ui.next_chapter.visible
		and ui.next_chapter.text.contains("Ремонтный рейс") and not FileAccess.file_exists(outage),
		"Relay ending remains complete and offers the next without starting it")
	var completed := FileAccess.get_file_as_bytes(relay)
	for dim in [Vector2i(800,600),Vector2i(960,720),Vector2i(1366,768)]:
		var bounds := await settle_size(dim)
		check(is_inside(ui.back_button,bounds) and is_inside(ui.campaign_finish,bounds),"Relay ending fits at "+str(dim))
		ui.back_button.pressed.emit()
		bounds = await settle_size(dim)
		check(relay_card().button.has_focus() and is_inside(relay_card().button,bounds),"return focuses and exposes fourth card at "+str(dim))
		relay_card().button.pressed.emit()
		check(ui.active_chapter==ui.RELAY and ui.campaign_finish.is_visible_in_tree(),"fourth ending reopens from menu")
	check(previous_bytes()==older and FileAccess.get_file_as_bytes(relay)==completed,"earlier slots untouched; reopened Relay ending read-only")
	close_window()
	if bad==0:
		cleanup([slot,relief,canals,relay])
	await conclude("Relay restart resume: final and menu after earlier 4 + 3 + 1")

func prepare_relay(corrupted: String) -> void:
	var older := previous_bytes()
	# Reread the predecessor route on click and leave all existing chapter
	# files untouched when the new pack or target save is unusable.
	close_window()
	open_window("res://data/depot_relief","","res://data/canals_trial","","res://data/missing_relay")
	check(not relay_card().button.disabled and relay_card().status.text.contains("не найден"),"missing Relay content flagged separately")
	ui.canals_entry.pressed.emit()
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.CANALS and ui.campaign_finish.is_visible_in_tree()
		and not FileAccess.file_exists(relay),"missing Relay content leaves Canals ending available")
	close_window()
	open_window("res://data/depot_relief","","res://data/canals_trial","","",canals)
	relay_card().button.pressed.emit()
	check(ui.dispatch==null and relay_card().status.text.contains("разные файлы") and previous_bytes()==older,"fourth slot aliases cannot overwrite an earlier checkpoint")
	close_window()
	open_window()
	ui.canals_entry.pressed.emit()
	for dim in [Vector2i(800,600),Vector2i(960,720)]:
		var rect := await settle_size(dim)
		check(ui.next_chapter.has_focus() and is_inside(ui.next_chapter,rect),"Canals → Relay entry available at "+str(dim))
	write_file(relay,corrupted)
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.CANALS and ui.bridge_status.text.contains("повреждён")
		and FileAccess.get_file_as_string(relay)==corrupted,"corrupt Relay save left byte-identical")
	write_file(relay,FileAccess.get_file_as_string(canals))
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.CANALS and ui.bridge_status.text.contains("другой кампании"),"Canals progress cannot substitute for Relay")
	cleanup([relay])
	var depot_text := FileAccess.get_file_as_string(slot)
	write_file(slot,corrupted)
	ui.next_chapter.pressed.emit()
	check(ui.bridge_status.text.contains("Депо") and ui.active_chapter==ui.CANALS
		and not FileAccess.file_exists(relay),"transitive lost prerequisite prevents fresh Relay entry")
	write_file(slot,depot_text)
	ui.next_chapter.pressed.emit()
	if not check(ui.active_chapter==ui.RELAY and ui.active_contract_id=="canals_relay_signal"
		and FileAccess.file_exists(relay),"bridge creates only the author's new slot"):
		quit(1)
		return
	await check_relay_layout()
	var plan := relay_plan()
	if not press_turn(plan[0]) or not press_turn(plan[1]):
		quit(1)
		return
	var settled := FileAccess.get_file_as_bytes(relay)
	# Suppress access even to an existing fourth save after earlier
	# loss. Restore the exact previous bytes, never a new zero point.
	var held := slot+".held"
	check(DirAccess.rename_absolute(slot,held)==OK,"make root prerequisite absent")
	ui.back_button.pressed.emit()
	check(relay_card().button.disabled,"existing fourth save does not bypass lost root prerequisite")
	relay_card().button.pressed.emit()
	check(ui.dispatch==null and not FileAccess.file_exists(slot) and FileAccess.get_file_as_bytes(relay)==settled,
		"blocked resume does not create a replacement root or change the fourth file")
	check(DirAccess.rename_absolute(held,slot)==OK,"restore exact root save")
	close_window()
	open_window()
	relay_card().button.pressed.emit()
	if not check(ui.active_chapter==ui.RELAY and ui.checkpoint.state.turn==2,"restoring root exposes the same fourth checkpoint"):
		quit(1)
		return
	var i: int = ui.dispatch.options.find(plan[2][0])
	if check(i>=0,"third-move draft offered by Relay UI"):
		ui.dispatch.select.select(i)
		ui.dispatch.add.pressed.emit()
		ui.dispatch.preview_button.pressed.emit()
		check(not ui.dispatch.draft.is_empty() and not ui.dispatch.projected.is_empty(),"third Relay draft not confirmed")
	check(previous_bytes()==older and FileAccess.get_file_as_bytes(relay)==settled,"4+3+1 saved endings and two confirmed Relay moves intact")
	close_window()
	await conclude("Relay restart prepare: 4 + 3 + 1 + fourth chapter")

func settle_size(dim: Vector2i) -> Rect2:
	root.size = dim
	await process_frame
	await process_frame
	return Rect2(Vector2.ZERO,Vector2(dim))

func is_inside(control: Control, viewport: Rect2) -> bool:
	return control.is_visible_in_tree() and viewport.encloses(control.get_global_rect())

func check_canals_layout() -> void:
	for dim in [Vector2i(800,600),Vector2i(960,720)]:
		var viewport := await settle_size(dim)
		var stage = ui.dispatch
		var go: Rect2 = stage.commit_button.get_global_rect()
		var body: Rect2 = stage.body_scroll.get_global_rect()
		check(is_inside(stage.preview_button,viewport) and is_inside(stage.commit_button,viewport)
			and is_inside(ui.back_button,viewport),"canals actions reachable at "+str(dim))
		check(is_inside(stage.graph,body) and is_inside(stage.select,body) and is_inside(stage.add,body),"map and available command at "+str(dim))
		stage.body_scroll.scroll_vertical = int(stage.body_scroll.get_v_scroll_bar().max_value)
		await process_frame
		await process_frame
		check(stage.body_scroll.scroll_vertical>0 and stage.commit_button.get_global_rect()==go
			and is_inside(stage.preview_button,viewport),"confirm stays sticky while Canals body scrolls at "+str(dim))
		stage.body_scroll.scroll_vertical = 0

func cleanup(paths: Array) -> void:
	for path in paths:
		check(DirAccess.remove_absolute(ProjectSettings.globalize_path(path))==OK,"remove synthetic slot "+path)

func conclude(label: String) -> void:
	await process_frame
	print(label+": "+("PASS" if bad==0 else "FAIL"))
	quit(0 if bad==0 else 1)

func _exercise() -> void:
	root.size = Vector2i(800,600)
	var args := OS.get_cmdline_user_args()
	var phase := "" if args.is_empty() else args[0]
	if phase in ["relay-prepare","relay-resume","outage-prefix"]:
		var xdg := OS.get_environment("XDG_DATA_HOME")
		if xdg.is_empty() or not OS.get_user_data_dir().begins_with(xdg.trim_suffix("/")+"/"):
			push_error("Relay resume smoke requires a separate XDG_DATA_HOME")
			quit(2)
			return
	if not phase.is_empty():
		# tools/test.sh shares one isolated XDG between each prepare/resume pair.
		slot = "user://chapter_process_depot.json"
		relief = "user://chapter_process_relief.json"
		canals = "user://chapter_process_canals.json"
		relay = "user://chapter_process_relay.json"
		outage = "user://chapter_process_outage.json"
		if phase not in ["restart-prepare","restart-resume","canals-prepare","canals-resume","relay-prepare","relay-resume","outage-prefix"]:
			push_error("unknown test phase")
			quit(2)
			return
	open_window()
	if phase=="relay-resume":
		await resume_relay()
		return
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
	if phase == "canals-resume":
		var depot_before := FileAccess.get_file_as_string(slot)
		var relief_before := FileAccess.get_file_as_string(relief)
		var canals_before := FileAccess.get_file_as_string(canals)
		check(ui.canals_entry.text.contains("Продолжить") and not ui.canals_entry.disabled,"independent Godot process sees Canals resume")
		ui.canals_entry.pressed.emit()
		if not check(ui.dispatch!=null and ui.active_contract_id=="canals_crossing" and ui.checkpoint.state.turn==2 and ui.dispatch.draft.is_empty(),"resume exact turn and no unconfirmed draft"):
			quit(1)
			return
		check(FileAccess.get_file_as_string(canals)==canals_before,"opening third slot is read-only")
		check(ui.checkpoint.state.nodes.south_radio.served==1,"resumed verified radio delivery")
		if not win_contract("canals_crossing",canals_plan(),2):
			quit(1)
			return
		check(ui.campaign_finish.is_visible_in_tree() and ui.next_chapter.visible and ui.checkpoint.outcome.status=="complete" and not FileAccess.file_exists(relay),"finish Canals after real restart without opening Relay")
		check(FileAccess.get_file_as_string(slot)==depot_before and FileAccess.get_file_as_string(relief)==relief_before,"real restart and Canals completion preserve both earlier slots")
		close_window()
		if bad==0:
			cleanup([slot,relief,canals])
		await conclude("Canals restart resume")
		return
	if not check(not FileAccess.file_exists(slot) and not FileAccess.file_exists(relief) and not FileAccess.file_exists(canals) and ui.relief_entry.disabled and ui.canals_entry.disabled and not ui.chapter_cache.has(ui.CANALS),"fresh install neither writes nor prepares locked chapter"):
		quit(1)
		return
	ui.relief_entry.pressed.emit()
	ui.canals_entry.pressed.emit()
	check(not FileAccess.file_exists(canals) and not ui.chapter_cache.has(ui.CANALS),"locked direct Canals entry is a quiet no-op")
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
	ui.back_button.pressed.emit()
	viewport = await settle_size(Vector2i(800,600))
	check(ui.campaign_entry.has_focus() and is_inside(ui.campaign_entry,viewport),"return from first chapter reveals the first card")
	ui.campaign_entry.pressed.emit()
	check(ui.checkpoint.outcome.status=="complete","opening the first card returns to its ending")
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
	check(ui.campaign_finish.is_visible_in_tree() and ui.next_chapter.visible and ui.next_chapter.text.contains("Каналы") and ui.checkpoint.progress.completed.size()==3,"all Relief contracts complete and unlock Canals")
	var last := FileAccess.get_file_as_string(relief)
	check(FileAccess.get_file_as_string(slot)==depot_bytes and Store.load_file(ui.campaign_content,relief).outcome.status=="complete","both endings durable and original bytes unchanged")
	close_window()
	open_window()
	ui.campaign_entry.pressed.emit()
	ui.next_chapter.pressed.emit()
	check(ui.campaign_finish.is_visible_in_tree() and ui.active_chapter==ui.RELIEF and FileAccess.get_file_as_string(relief)==last,"bridge opens new ending without a reset")
	ui.back_button.pressed.emit()
	viewport = await settle_size(Vector2i(800,600))
	check(ui.relief_entry.text.contains("итог") and ui.relief_entry.has_focus() and is_inside(ui.relief_entry,viewport),"return reveals the completed second chapter")
	ui.relief_entry.pressed.emit()
	check(ui.active_chapter==ui.RELIEF and ui.campaign_finish.is_visible_in_tree() and FileAccess.get_file_as_string(slot)==depot_bytes,"independent endings can be reopened from menu")
	# Absent/changing successor files never invalidate the first two chapters.
	close_window()
	open_window("res://data/depot_relief","","res://data/absent_canals")
	check(not ui.canals_entry.disabled and ui.canals_status.text.contains("не найден"),"absent Canals manifest is separate from route access")
	ui.relief_entry.pressed.emit()
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.RELIEF and ui.campaign_finish.is_visible_in_tree() and not FileAccess.file_exists(canals),"absent pack leaves the Relief ending open")
	close_window()
	open_window("res://data/depot_relief","","res://data/canals_trial",relief)
	ui.canals_entry.pressed.emit()
	check(ui.dispatch==null and ui.canals_status.text.contains("разные файлы") and FileAccess.get_file_as_string(relief)==last,"third slot cannot replace Relief bytes")
	close_window()
	open_window()
	ui.relief_entry.pressed.emit()
	for dim in [Vector2i(800,600),Vector2i(960,720)]:
		var rect := await settle_size(dim)
		check(is_inside(ui.next_chapter,rect) and ui.next_chapter.has_focus(),"Relief → Canals action reachable at "+str(dim))
	write_file(canals,corrupted)
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.RELIEF and ui.bridge_status.text.contains("повреждён") and FileAccess.get_file_as_string(canals)==corrupted,"corrupt Canals slot is not recreated")
	write_file(canals,last)
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.RELIEF and ui.bridge_status.text.contains("другой кампании"),"Relief save cannot substitute for Canals")
	cleanup([canals])
	write_file(slot,corrupted)
	ui.next_chapter.pressed.emit()
	check(ui.active_chapter==ui.RELIEF and ui.bridge_status.text.contains("Депо") and not FileAccess.file_exists(canals),"grandparent checked on real bridge click")
	close_window()
	open_window()
	check(ui.canals_entry.disabled and not ui.chapter_cache.has(ui.CANALS),"grandparent failure hides even a valid immediate predecessor")
	ui.canals_entry.pressed.emit()
	check(not FileAccess.file_exists(canals),"direct continuation cannot bypass grandparent")
	write_file(slot,depot_bytes)
	close_window()
	open_window()
	check(not ui.canals_entry.disabled and ui.canals_entry.text.contains("Начать"),"menu offers Canals after both verified endings")
	ui.relief_entry.pressed.emit()
	ui.next_chapter.pressed.emit()
	if not check(ui.active_contract_id=="canals_crossing" and ui.active_chapter==ui.CANALS and FileAccess.file_exists(canals),"bridge creates only third slot and opens the actual playable map"):
		quit(1)
		return
	await check_canals_layout()
	var plan := canals_plan()
	if phase=="canals-prepare":
		if not press_turn(plan[0]) or not press_turn(plan[1]):
			quit(1)
			return
		# A preview without Confirm must not carry over to another process.
		var pick: int = ui.dispatch.options.find(plan[2][0])
		if check(pick>=0,"third-turn draft offered"):
			ui.dispatch.select.select(pick)
			ui.dispatch.add.pressed.emit()
			ui.dispatch.preview_button.pressed.emit()
			check(not ui.dispatch.draft.is_empty() and not ui.dispatch.projected.is_empty(),"third-turn preview remains unconfirmed")
		check(FileAccess.get_file_as_string(slot)==depot_bytes and FileAccess.get_file_as_string(relief)==last,"Canals entry leaves prior endings byte-identical")
		close_window()
		await conclude("Canals restart prepare")
		return
	if not win_contract("canals_crossing",plan):
		quit(1)
		return
	var canals_last := FileAccess.get_file_as_string(canals)
	check(ui.checkpoint.outcome.status=="complete" and ui.next_chapter.visible and ui.next_chapter.text.contains("Три створки")
		and not FileAccess.file_exists(relay),"third chapter ends and offers the next without starting it")
	for dim in [Vector2i(800,600),Vector2i(960,720)]:
		var rect := await settle_size(dim)
		check(is_inside(ui.campaign_finish,rect) and is_inside(ui.back_button,rect),"Canals ending fits "+str(dim))
	ui.back_button.pressed.emit()
	var menu_rect := await settle_size(Vector2i(800,600))
	check(ui.canals_entry.has_focus() and is_inside(ui.canals_entry,menu_rect),"third menu entry remains focused and visible")
	ui.canals_entry.pressed.emit()
	check(ui.active_chapter==ui.CANALS and ui.campaign_finish.is_visible_in_tree() and FileAccess.get_file_as_string(canals)==canals_last,"third ending reopened read-only")
	check(FileAccess.get_file_as_string(slot)==depot_bytes and FileAccess.get_file_as_string(relief)==last,"first two final slots byte-for-byte unchanged after all 8 contracts")
	if phase=="relay-prepare":
		await prepare_relay(corrupted)
		return
	if phase=="outage-prefix":
		# Reuse the real UI route through Depot, Relief and Canals above.
		# This phase leaves all four finished slots for the separate
		# maintenance test, but never opens/creates the fifth one.
		ui.next_chapter.pressed.emit()
		if not win_contract("canals_relay_signal",relay_plan()):
			quit(1)
			return
		check(ui.active_chapter==ui.RELAY and ui.checkpoint.outcome.status=="complete"
			and ui.next_chapter.visible and ui.next_chapter.text.contains("Ремонтный рейс")
			and not FileAccess.file_exists(outage),"four genuine prior endings, no fifth save yet")
		close_window()
		await conclude("Outage prefix: four prior chapters")
		return
	close_window()
	cleanup([slot,relief,canals])
	await conclude("chapter_flow: 4 + 3 + 1 contracts, %d confirmed turns, protected independent slots" % turns)

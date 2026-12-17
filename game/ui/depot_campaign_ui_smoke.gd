extends SceneTree
## Integrated player route, using a unique synthetic slot under Godot user://.
## Run with isolated XDG:
## godot --headless --path game --script res://ui/depot_campaign_ui_smoke.gd
const Launcher := preload("res://ui/slice_launcher.tscn")
const Store := preload("res://core/campaign_save.gd")
var failed := false
var slot := "user://depot_ui_smoke_%d_%d.json" % [OS.get_process_id(),Time.get_ticks_usec()]
var shadow := slot.trim_suffix(".json") + "_held.json"
var ui
var winning := {}

func _initialize() -> void:
	call_deferred("_exercise")

func _expect(condition: bool, label: String) -> bool:
	if not condition:
		failed = true
		push_error("depot_campaign_ui_smoke: "+label)
	return condition

func _open_window() -> void:
	ui = Launcher.instantiate()
	ui.campaign_save_path = slot
	root.add_child(ui)

func _close_window() -> void:
	root.remove_child(ui)
	ui.queue_free()

func _choose(command: Dictionary) -> bool:
	var option := command.duplicate(true)
	if option.kind == "priority":
		option.value = int(option.value)
	var index: int = ui.dispatch.options.find(option)
	if not _expect(index>=0 and not ui.dispatch.add.disabled,"action selectable "+str(option)):
		return false
	var count: int = ui.dispatch.draft.size()
	ui.dispatch.select.select(index)
	ui.dispatch.add.pressed.emit()
	return _expect(ui.dispatch.draft.size()==count+1,"Add inserts one command")

func _turn(commands: Array) -> void:
	var prior: int = ui.dispatch.state.turn
	for command in commands:
		_choose(command)
	ui.dispatch.preview_button.pressed.emit()
	_expect(ui.dispatch.state.turn==prior and not ui.dispatch.commit_button.disabled,"preview leaves confirmed turn intact")
	ui.dispatch.commit_button.pressed.emit()
	_expect(ui.dispatch.state.turn==prior+1,"Confirm advances one turn")

func _block_slot() -> bool:
	var abs_path := ProjectSettings.globalize_path(slot)
	if not _expect(DirAccess.rename_absolute(abs_path,ProjectSettings.globalize_path(shadow))==OK,"hold durable checkpoint for fault injection"):
		return false
	return _expect(DirAccess.make_dir_absolute(abs_path)==OK,"inject temporary directory at target path")

func _unblock_slot() -> void:
	var abs_path := ProjectSettings.globalize_path(slot)
	_expect(DirAccess.remove_absolute(abs_path)==OK,"remove injected fault")
	_expect(DirAccess.rename_absolute(ProjectSettings.globalize_path(shadow),abs_path)==OK,"restore exact previous checkpoint")

func _read_fixture() -> void:
	var path := ProjectSettings.globalize_path("res://").path_join("../tests/fixtures/depot_campaign_replays.json")
	var matrix = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not _expect(typeof(matrix)==TYPE_DICTIONARY,"real published Depot replay data"):
		return
	for entry in matrix.cases:
		if entry.expect.won and not winning.has(entry.scenario):
			winning[entry.scenario] = entry.commands

func _exercise() -> void:
	_read_fixture()
	if not _expect(winning.size()==4 and not FileAccess.file_exists(slot),"four baseline winning plans and unused slot"):
		quit(1)
		return

	var broken := "{broken fixture"
	var file := FileAccess.open(slot,FileAccess.WRITE)
	if not _expect(file != null,"create corrupt fixture in unused slot"):
		quit(1)
		return
	file.store_string(broken)
	file.close()
	_open_window()
	ui.campaign_entry.pressed.emit()
	_expect(ui.dispatch==null and not ui.campaign_mode and ui.campaign_status.text.contains("повреждён"),"corrupt slot blocks entry instead of starting")
	_expect(FileAccess.get_file_as_string(slot)==broken,"corrupt file unchanged byte-for-byte")
	_expect(DirAccess.remove_absolute(ProjectSettings.globalize_path(slot))==OK,"clear synthetic corruption")
	ui.campaign_entry.pressed.emit()
	if not _expect(ui.dispatch!=null and ui.campaign_mode and ui.active_contract_id=="depot_reserve","fresh campaign opens reserve"):
		quit(1)
		return
	var initial := FileAccess.get_file_as_string(slot)
	_expect(not initial.is_empty(),"turn zero saved")

	# A failed attempt persists normally. Restart must wipe only that attempt,
	# never bypass the save owner via Dispatch's standalone reset button.
	for step in range(int(ui.dispatch.spec.horizon)):
		_turn([])
	_expect(ui.dispatch.outcome.status=="lost" and ui.campaign_reset.visible and not ui.campaign_advance.visible,"saved loss and explicit retry")
	_expect(not ui.dispatch.restart_button.visible,"standalone reset unavailable")
	ui.back_button.pressed.emit()
	ui.campaign_entry.pressed.emit()
	_expect(ui.dispatch!=null and ui.dispatch.outcome.status=="lost","loss restored from disk")
	ui.campaign_reset.pressed.emit()
	_expect(ui.dispatch.state.turn==0 and ui.checkpoint.progress.completed.is_empty(),"retry returns to confirmed zero")

	var first_plan: Array = winning.depot_reserve
	if not _block_slot():
		quit(1)
		return
	_turn(first_plan[0])
	_expect(ui.dispatch.state.turn==1 and ui.checkpoint.state.turn==0,"unsaved turn separated from durable progress")
	_expect(ui.campaign_notice.visible and ui.campaign_retry.visible and not ui.campaign_retry.disabled,"write failure visible and retryable")
	_expect(ui.dispatch.add.disabled and ui.dispatch.preview_button.disabled and ui.dispatch.commit_button.disabled and ui.back_button.disabled,"progression locked during write failure")
	ui.campaign_advance.pressed.emit()
	ui.back_button.pressed.emit()
	_expect(ui.active_contract_id=="depot_reserve" and ui.dispatch.state.turn==1,"cannot escape pending write via disabled actions")
	_unblock_slot()
	_expect(FileAccess.get_file_as_string(slot)==initial,"last good checkpoint untouched by write failure")
	ui.campaign_retry.pressed.emit()
	var read := Store.load_file(ui.campaign_content,slot)
	_expect(read.ok and read.progress.turns.size()==1 and read.progress.turns==ui.checkpoint.progress.turns,"retry records the accepted turn exactly once")
	_expect(ui.pending_checkpoint.is_empty() and not ui.campaign_notice.visible,"retry unlocks play")

	# Create and preview a new unconfirmed draft, then dispose the launcher.
	for command in first_plan[1]:
		_choose(command)
	ui.dispatch.preview_button.pressed.emit()
	_expect(not ui.dispatch.draft.is_empty() and not ui.dispatch.projected.is_empty(),"unconfirmed draft before reopen")
	var saved_state: Dictionary = ui.dispatch.state.duplicate(true)
	var saved_bytes := FileAccess.get_file_as_string(slot)
	_close_window()
	_open_window()
	_expect(ui.campaign_entry.text.contains("Продолжить"),"new launcher sees a saved attempt")
	ui.campaign_entry.pressed.emit()
	_expect(ui.dispatch.state==saved_state and ui.dispatch.draft.is_empty() and ui.dispatch.projected.is_empty(),"restored snapshot without unconfirmed draft")
	_expect(FileAccess.get_file_as_string(slot)==saved_bytes,"resume does not rewrite slot")

	for id in ["depot_reserve","depot_priority","depot_section","depot_final"]:
		var begin := 1 if id=="depot_reserve" else 0
		if not _expect(ui.dispatch!=null and ui.active_contract_id==id and ui.dispatch.state.turn==begin,"opened "+id):
			break
		_expect(not ui.campaign_advance.visible,"next only unlocked by a win")
		var plan: Array = winning[id]
		for i in range(begin,plan.size()):
			_turn(plan[i])
		_expect(ui.dispatch.outcome.status=="won" and ui.checkpoint.outcome.status=="won" and not ui.campaign_advance.disabled,"victory saved on "+id)
		if id=="depot_priority":
			# A failed write of a navigation candidate also leaves the current
			# victory and the next contract unopened until retry succeeds.
			if not _block_slot():
				break
			ui.campaign_advance.pressed.emit()
			_expect(ui.active_contract_id==id and ui.pending_checkpoint.progress.scenario_id=="depot_section" and ui.campaign_advance.disabled,"failed next-point write cannot open next contract")
			_unblock_slot()
			ui.campaign_retry.pressed.emit()
		else:
			ui.campaign_advance.pressed.emit()

	_expect(ui.campaign_finish.is_visible_in_tree() and ui.dispatch==null and ui.checkpoint.progress.completed.size()==4,"final screen lists four saved wins")
	_expect(ui.campaign_finish_text.text.contains("Последний запуск"),"final shows fourth contract")
	var final_bytes := FileAccess.get_file_as_string(slot)
	_close_window()
	_open_window()
	ui.campaign_entry.pressed.emit()
	_expect(ui.campaign_finish.is_visible_in_tree() and ui.checkpoint.outcome.status=="complete","final restored in new launcher")
	ui.back_button.pressed.emit()
	ui.contract_buttons.reserve_a.button.pressed.emit()
	_expect(ui.dispatch!=null and not ui.campaign_mode,"diagnostic remains independent")
	_turn([])
	ui.back_button.pressed.emit()
	_expect(FileAccess.get_file_as_string(slot)==final_bytes,"diagnostic does not touch campaign slot")
	_close_window()
	_expect(DirAccess.remove_absolute(ProjectSettings.globalize_path(slot))==OK,"remove synthetic slot only")
	print("depot_campaign_ui_smoke: corrupt slot, retry, reopen, four wins and final: ","FAIL" if failed else "PASS")
	await process_frame
	quit(1 if failed else 0)

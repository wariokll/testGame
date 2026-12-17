extends SceneTree
# Orchestrated by campaign_concurrency.py, never points to a player profile.
const Store := preload("res://core/campaign_save.gd")
const Launcher := preload("res://ui/slice_launcher.tscn")
const SLOT := "user://concurrency_relief.json"
const DEPOT := "user://concurrency_depot.json"
const DIR := "res://data/depot_relief/"
var failed := false
var content: Dictionary

func check(passed: bool, label: String) -> bool:
	if not passed:
		failed = true
		printerr("CAMPAIGN CONCURRENCY: "+label)
	return passed

func marker(name: String) -> void:
	var file := FileAccess.open("user://"+name,FileAccess.WRITE)
	if check(file!=null,"write marker "+name):
		file.store_string("1")
		file.close()

func wait_for(name: String) -> bool:
	for i in range(1200):
		if FileAccess.file_exists("user://"+name): return true
		OS.delay_msec(10)
	return check(false,"timed out waiting for "+name)

func read_json(path: String):
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func cmd(kind: String,id: String,value) -> Dictionary:
	return {"kind":kind,"id":id,"value":value}

func _initialize() -> void:
	call_deferred("_exercise")

func _exercise() -> void:
	var xdg := OS.get_environment("XDG_DATA_HOME")
	if not check(not xdg.is_empty() and OS.get_user_data_dir().begins_with(xdg.trim_suffix("/")+"/"),"require isolated XDG"):
		quit(1)
		return
	var manifest = read_json(DIR+"manifest.json")
	var specs := {}
	for id in manifest.scenarios:
		specs[id] = read_json(DIR+id+".json")
	content = Store.prepare(manifest,specs).content
	var args := OS.get_cmdline_user_args()
	var phase := args[0]
	match phase:
		"initialize":
			check(Store.load_file(content,SLOT).code=="missing" and not DirAccess.dir_exists_absolute(SLOT+".lock"),"clean read never creates a lock or save")
			check(Store.save_file(content,Store.new_progress(content),{},SLOT).ok,"write initial absent checkpoint")
			check(Store.save_file(content,Store.new_progress(content),{},SLOT).code=="stale_checkpoint","require-missing cannot replace existing zero")
		"wait-a":
			var predecessor := Store.load_file(content,SLOT)
			var candidate := Store.confirm(content,predecessor.progress,[cmd("switch","bypass",true)])
			marker("stale_reader_ready")
			if wait_for("winner_done"):
				var initial_bytes := FileAccess.get_file_as_string(SLOT)
				var result := Store.save_file(content,candidate.progress,predecessor.progress,SLOT)
				var after := Store.load_file(content,SLOT)
				check(result.code=="stale_checkpoint" and after.state.turn==int(args[1]),"stale writer cannot overwrite winning process, turn count="+args[1])
				check(after.progress.turns[0]==[] and after.progress.turns[0]!=candidate.progress.turns[0] and FileAccess.get_file_as_string(SLOT)==initial_bytes,"exact competing decision retained byte-for-byte")
		"write-b":
			var old := Store.load_file(content,SLOT)
			var next := Store.confirm(content,old.progress,[])
			check(Store.save_file(content,next.progress,old.progress,SLOT).ok,"winning process writes its first branch")
			if args[1]=="2":
				var next_two := Store.confirm(content,next.progress,[cmd("switch","bypass",true),cmd("buffer","signal","charge")])
				check(Store.save_file(content,next_two.progress,next.progress,SLOT).ok,"winning process writes second turn")
			marker("winner_done")
		"hold-first","hold-backup":
			var lock := Store._acquire_write_lock(SLOT)
			if not check(lock.ok,"holder obtained exact production lock"):
				quit(1)
				return
			if phase=="hold-backup":
				# Simulate a process killed immediately after the first rename
				# of the portable swap, using the same paths and primitive.
				check(DirAccess.rename_absolute(SLOT,SLOT+".previous")==OK,"stage crash between the actual two renames")
			marker("holder_ready")
			OS.delay_msec(20000)
			check(false,"lock holder must be killed by the orchestrator")
		"busy-primary","busy-backup":
			var old := Store.load_file(content,SLOT)
			if check(old.ok and old.state.turn==0,"read available durable point while writer holds lock"):
				var before := FileAccess.get_file_as_string(SLOT if phase=="busy-primary" else SLOT+".previous")
				var next := Store.confirm(content,old.progress,[])
				var result := Store.save_file(content,next.progress,old.progress,SLOT)
				check(result.code=="write_busy" and DirAccess.dir_exists_absolute(SLOT+".lock"),"contender never breaks a live or abandoned lock")
				check(before==FileAccess.get_file_as_string(SLOT if phase=="busy-primary" else SLOT+".previous"),"busy attempt preserves old bytes")
				if phase=="busy-backup":
					check(old.has("warning") and not FileAccess.file_exists(SLOT),"mid-swap read only uses old bytes and creates no primary")
		"explicit-recovery":
			var old := Store.load_file(content,SLOT)
			if check(old.ok and old.state.turn==0 and old.has("warning"),"crash leaves readable prior point"):
				var durable := FileAccess.get_file_as_string(SLOT+".previous")
				var next := Store.confirm(content,old.progress,[])
				# The orchestrator has confirmed the killed process exited.
				check(DirAccess.remove_absolute(SLOT+".lock")==OK,"operator may remove the empty lock after all writers exit")
				check(Store.save_file(content,next.progress,old.progress,SLOT).code=="recovery_required","clearing only the lock does not treat an interrupted swap as a new slot")
				check(not FileAccess.file_exists(SLOT) and FileAccess.get_file_as_string(SLOT+".previous")==durable,"failed retry does not remove old bytes")
				check(DirAccess.rename_absolute(SLOT+".previous",SLOT)==OK,"restore exact previous slot by renaming into an absent target")
				check(FileAccess.get_file_as_string(SLOT)==durable and Store.load_file(content,SLOT).progress==old.progress,"manual recovery preserves original bytes exactly")
				check(Store.save_file(content,next.progress,old.progress,SLOT).ok and Store.load_file(content,SLOT).state.turn==1,"verified recovered slot can continue safely")
				check(not FileAccess.file_exists(SLOT+".previous") and not DirAccess.dir_exists_absolute(SLOT+".lock"),"healthy write cleans sidecar and lock")
		"ui-stale":
			var ui = Launcher.instantiate()
			ui.campaign_save_path = DEPOT
			ui.relief_save_path = SLOT
			root.add_child(ui)
			ui.campaign_entry.pressed.emit()
			if check(ui.dispatch!=null and ui.checkpoint.state.turn==0,"UI opens from durable Depot point"):
				var next := Store.confirm(ui.campaign_content,ui.checkpoint.progress,[])
				check(Store.save_file(ui.campaign_content,next.progress,ui.checkpoint.progress,DEPOT).ok,"second local writer updates Depot")
				var bytes := FileAccess.get_file_as_string(DEPOT)
				ui.dispatch.preview_button.pressed.emit()
				ui.dispatch.commit_button.pressed.emit()
				check(ui.session_stale and ui.campaign_reload.visible and not ui.campaign_retry.visible,"UI explains that retry cannot apply an older local decision")
				check(ui.dispatch.state.turn==0 and ui.checkpoint.state.turn==0 and ui.dispatch.commit_button.disabled and ui.pending_checkpoint.is_empty(),"stale optimistic UI does not claim successful save")
				ui.campaign_reload.pressed.emit()
				check(not ui.session_stale and not ui.campaign_notice.visible and ui.dispatch.state.turn==1 and ui.dispatch.draft.is_empty(),"explicit reload resumes confirmed newer progress")
				check(FileAccess.get_file_as_string(DEPOT)==bytes,"reloading stale UI does not rewrite")
			ui.queue_free()
		_:
			check(false,"unrecognized phase "+phase)
	if not failed:
		print("campaign concurrency %s: PASS" % phase)
	await process_frame
	quit(1 if failed else 0)

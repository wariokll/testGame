extends SceneTree

const Save = preload("res://core/campaign_save.gd")
const Grid = preload("res://core/grid_sim.gd")
const Mission = preload("res://core/mission_eval.gd")
const RESTART_PATH := "user://contour-restart-test.json"

var cases := 0
var failures := 0


func expect(condition: bool, label: String) -> void:
	cases += 1
	if not condition:
		failures += 1
		printerr("CHECKPOINT FAIL: ", label)


func fixture() -> Dictionary:
	var manifest := {"schema_version":1,"id":"test_campaign","scenarios":["buffering","handoff"]}
	var one := {"schema_version":1,"id":"buffering","seed":44,"horizon":2,
		"nodes":[{"id":"s","supply":3},{"id":"clinic","demand":1,"buffer_capacity":2}],
		"links":[{"id":"bridge","a":"s","b":"clinic","capacity":3}],
		"timeline":[{"turn":2,"kind":"capacity","id":"bridge","value":1},{"turn":2,"kind":"demand","id":"clinic","value":3}],
		"objectives":[{"kind":"served_at","node":"clinic","turn":2,"min":3},{"kind":"unserved_total","max":0}]}
	var two := {"schema_version":1,"id":"handoff","horizon":1,
		"nodes":[{"id":"pump","demand":1,"supply":1}],"links":[],
		"objectives":[{"kind":"served_total","node":"pump","min":1}]}
	return {"manifest":manifest,"specs":{"buffering":one,"handoff":two}}


func begin(data: Dictionary) -> Dictionary:
	var result := Save.prepare(data.manifest, data.specs)
	expect(result.ok, "fixture prepares: " + result.error)
	return result.get("content", {})


func action(mode: String) -> Array:
	return [{"kind":"buffer","id":"clinic","value":mode}]


func test_progress(content: Dictionary) -> void:
	var start := Save.new_progress(content)
	var zero := Save.restore(content, start)
	expect(zero.ok and zero.state.turn == 0 and zero.history.size() == 1 and zero.outcome.status == "active", "zero progress starts first scenario")
	expect(start.seed == 44 and start.completed.is_empty() and start.turns.is_empty(), "idle progress identity")
	var turns := action("charge")
	var untouched := turns.duplicate(true)
	var first := Save.confirm(content, start, turns)
	expect(first.ok and first.state.nodes.clinic.charge == 2, "charge is committed")
	turns[0].value = "idle"
	expect(first.progress.turns[0] == untouched and start.turns.is_empty(), "confirm does not alias command or baseline progress")
	var won := Save.confirm(content, first.progress, action("discharge"))
	expect(won.ok and won.outcome.status == "won" and won.state.nodes.clinic.served == 3, "continue after early checkpoint")
	expect(not Save.confirm(content, won.progress, []).ok, "no actions past a terminal state")
	var second := Save.advance(content, won.progress)
	expect(second.ok and second.state.turn == 0 and second.progress.scenario_id == "handoff" and second.progress.completed.size() == 1 and second.progress.seed == 0, "advance saves completed prefix")
	var previous := Save.previous(content, second.progress)
	expect(previous.ok and previous.progress == start, "explicit previous restarts previous contract")
	expect(Save.previous(content, first.progress).code == "no_previous", "no implicit wrap from first to last")
	var finale := Save.confirm(content, second.progress, [])
	expect(finale.ok and finale.outcome.status == "won", "next mission may be won")
	var complete := Save.advance(content, finale.progress)
	expect(complete.ok and complete.outcome.status == "complete" and complete.progress.scenario_id == "" and complete.progress.completed.size() == 2, "finish confirms whole chain")
	expect(Save.restore(content, complete.progress) == complete and Save.reset_current(content, complete.progress).code == "not_active", "completed campaign restores, no current stage")
	expect(Save.previous(content, complete.progress).progress == second.progress, "explicit previous works at finale")
	var no_charge := Save.confirm(content, start, [])
	var lost := Save.confirm(content, no_charge.progress, [])
	expect(lost.ok and lost.outcome.status == "lost" and lost.state.turn == 2, "loss is a valid checkpoint")
	expect(Save.restore(content, lost.progress) == lost, "restoring a loss preserves it")
	expect(Save.advance(content, lost.progress).code == "not_won" and Save.confirm(content,lost.progress,[]).code == "not_active", "loss cannot advance or run past deadline")
	expect(Save.reset_current(content,lost.progress).progress == start, "explicit retry keeps saved campaign identity")
	var prior := Save.reset_current(content, finale.progress)
	expect(prior.ok and prior.progress.completed == second.progress.completed and prior.progress.turns.is_empty(), "reset clears only current mission")
	var fake: Dictionary = second.progress.duplicate(true)
	fake.completed[0].turns = lost.progress.turns
	expect(Save.restore(content, fake).code == "invalid_progress", "never trust completion claims without replayed victory")
	fake = second.progress.duplicate(true)
	fake.completed[0].scenario_id = "handoff"
	expect(Save.restore(content, fake).code == "invalid_progress", "completed missions must be a strict ordered prefix")
	fake = second.progress.duplicate(true)
	fake.scenario_id = "buffering"
	expect(Save.restore(content, fake).code == "invalid_progress", "active scenario must follow prefix")
	fake = start.duplicate(true)
	fake.seed = 45
	expect(Save.restore(content, fake).code == "invalid_progress", "wrong seed")
	fake = start.duplicate(true)
	fake.turns = [[],[],[]]
	expect(Save.restore(content, fake).code == "invalid_progress", "after-deadline actions rejected")


func test_content(data: Dictionary, content: Dictionary) -> void:
	var clone := begin(JSON.parse_string(JSON.stringify(data)))
	expect(clone.hash == content.hash, "identical JSON representation with float-decoded ints")
	var reverse := {"handoff":data.specs.handoff, "buffering":data.specs.buffering}
	expect(Save.prepare(data.manifest,reverse).content.hash == content.hash, "object key order not content identity")
	var changed := data.duplicate(true)
	changed.specs.buffering.timeline[0].value = 2
	expect(begin(changed).hash != content.hash, "exact authored rules affect content hash")
	changed = data.duplicate(true)
	changed.manifest.scenarios.reverse()
	expect(begin(changed).hash != content.hash, "campaign order affects content hash")
	changed = data.duplicate(true)
	changed.specs.handoff.objectives[0].kind = "nonsense"
	expect(Save.prepare(changed.manifest,changed.specs).code == "invalid_content", "invalid objective prevents prepare")
	changed = data.duplicate(true)
	changed.manifest.scenarios[1] = "buffering"
	expect(Save.prepare(changed.manifest,changed.specs).code == "invalid_content", "duplicate catalog ID prevents prepare")
	var stale := content.duplicate(true)
	stale.specs.buffering.nodes[0].supply += 1
	expect(Save.restore(stale,Save.new_progress(content)).code == "invalid_content", "prepared content mutation detected")


func put_text(path: String, data: String) -> void:
	var file := FileAccess.open(path,FileAccess.WRITE)
	expect(file != null, "test owns its temporary path")
	if file != null:
		file.store_string(data)
		file.close()


func test_files(data: Dictionary,content: Dictionary, path: String) -> void:
	var start := Save.new_progress(content)
	var first := Save.confirm(content,start,action("charge") + [{"kind":"priority","id":"clinic","value":2.0}])
	expect(Save.load_file(content,path).code == "missing", "no file before auto-save")
	expect(Save.save_file(content,first.progress,{},path).ok, "write checkpoint")
	var raw := FileAccess.get_file_as_string(path)
	var restored := Save.load_file(content,path)
	expect(restored == first and FileAccess.get_file_as_string(path) == raw, "loading rebuilds timeline and does not rewrite")
	var direct := Grid.commit(first.state,action("discharge"))
	var resumed := Save.confirm(content,restored.progress,action("discharge"))
	expect(resumed.state == direct.state and resumed.events == direct.events and resumed.outcome == Mission.evaluate(data.specs.buffering,[first.history[0],first.state,direct.state]), "restart equals uninterrupted grid, events and mission goals")
	expect(Save.save_file(content,resumed.progress,restored.progress,path).ok and Save.load_file(content,path) == resumed, "validated replacement of an existing checkpoint")
	expect(not Save.save_file(content,start,{},"res://not_a_save.json").ok and not Save.save_file(content,start,{},"user://../not_a_save.json").ok, "runtime writes stay in user://")
	var changed := data.duplicate(true)
	changed.specs.buffering.nodes[0].supply += 1
	var wrong := begin(changed)
	expect(Save.load_file(wrong,path).code == "content_mismatch", "wrong content rejects existing save")
	raw = FileAccess.get_file_as_string(path)
	expect(Save.save_file(wrong,Save.new_progress(wrong),{},path).code == "content_mismatch" and FileAccess.get_file_as_string(path) == raw, "wrong content cannot overwrite saved work")
	var other_id := data.duplicate(true)
	other_id.manifest.id = "different_campaign"
	expect(Save.load_file(begin(other_id),path).code == "content_mismatch", "wrong campaign rejects save")
	var invalid: Dictionary = first.progress.duplicate(true)
	invalid.turns = [[{"kind":"buffer","id":"missing","value":"charge"}]]
	expect(Save.save_file(content,invalid,restored.progress,path).code == "invalid_action" and FileAccess.get_file_as_string(path) == raw, "malformed new action never damages a healthy checkpoint")
	for item in [
			["{\"schema_version\":1,", "corrupt_json"],
			[JSON.stringify({"schema_version":2}), "incompatible_version"],
			[JSON.stringify(invalid), "invalid_action"]]:
		put_text(path,item[0])
		expect(Save.load_file(content,path).code == item[1] and FileAccess.get_file_as_string(path) == item[0], "reject and preserve " + item[1])
		expect(Save.save_file(content,start,{},path).code == item[1] and FileAccess.get_file_as_string(path) == item[0], "no auto overwrite for " + item[1])
	var too_many: Dictionary = first.progress.duplicate(true)
	too_many.turns = [[{}, {}, {}]]
	expect(Save.restore(content,too_many).code == "invalid_action", "malformed action batch")
	expect(Save.restore(content,first.progress).ok, "valid old in-memory progress still intact")


func restart_phase(content: Dictionary, phase: String) -> void:
	if phase == "prepare":
		expect(not FileAccess.file_exists(RESTART_PATH), "restart test starts in fresh user dir")
		var first := Save.confirm(content,Save.new_progress(content),action("charge"))
		expect(Save.save_file(content,first.progress,{},RESTART_PATH).ok, "process A stores first committed turn")
	else:
		var old := Save.load_file(content,RESTART_PATH)
		expect(old.ok, "process B restores saved turn")
		if not old.ok:
			return
		var resumed := Save.confirm(content,old.progress,action("discharge"))
		var direct := Save.confirm(content,Save.confirm(content,Save.new_progress(content),action("charge")).progress,action("discharge"))
		expect(resumed == direct and resumed.outcome.status == "won", "separate Godot process yields identical checkpoint, state, events and outcome")


func _initialize() -> void:
	var xdg := OS.get_environment("XDG_DATA_HOME")
	if xdg.is_empty() or not OS.get_user_data_dir().begins_with(xdg.trim_suffix("/") + "/"):
		printerr("Run save tests with an isolated XDG_DATA_HOME. Refusing player paths.")
		quit(1)
		return
	var data := fixture()
	var content := begin(data)
	if content.is_empty():
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	if args.has("restart-prepare"):
		restart_phase(content,"prepare")
	elif args.has("restart-resume"):
		restart_phase(content,"resume")
	else:
		var path := "user://checkpoint-test-%d-%d.json" % [OS.get_process_id(),Time.get_ticks_usec()]
		test_progress(content)
		test_content(data,content)
		test_files(data,content,path)
		DirAccess.remove_absolute(path)
	if failures:
		printerr("CHECKPOINT FAIL: %d/%d" % [failures,cases])
	else:
		print("CHECKPOINT PASS: %d checks" % cases)
	quit(1 if failures else 0)

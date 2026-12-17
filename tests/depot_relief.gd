extends SceneTree
# Independent playable-content checks. Run with godot --headless --path game --script <abs>/tests/depot_relief.gd
const Grid := preload("res://core/grid_sim.gd")
const Mission := preload("res://core/mission_eval.gd")
const Save := preload("res://core/campaign_save.gd")
const Screen := preload("res://ui/dispatch.tscn")
const PACK := "res://data/depot_relief/"
var failures := 0
var runs := 0
var turns := 0

func guard(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)

func _initialize() -> void:
	call_deferred("_run")

func read_json(path: String):
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func command(kind: String,id: String,value) -> Dictionary:
	return {"kind":kind,"id":id,"value":value}

func run_case(screen,spec: Dictionary,actions: Array,expect: String,loss_expected: int,reason_has: String,signal_values := []) -> void:
	var state := Grid.build_state(spec)
	var history := []
	var lost := 0
	var served := []
	screen.configure(spec,Grid,{"positions":spec.positions})
	var label: String = spec.id+" "+str(actions)
	guard(not state.is_empty() and not screen.brief.text.is_empty(), label+" init")
	for cmds in actions:
		var before := state.duplicate(true)
		var forecast := Grid.preview(state,cmds)
		var resolved := Grid.commit(state,cmds)
		guard(forecast.ok and forecast == resolved and state == before, label+" prediction")
		if not resolved.ok: return
		for c in cmds:
			var idx: int = screen.options.find(c)
			guard(idx >= 0 and not screen.add.disabled,label+" not selectable: "+str(c))
			if idx < 0: return
			screen.select.select(idx)
			screen.add.pressed.emit()
		screen.preview_button.pressed.emit()
		guard(screen.projected == forecast and screen.state == before and not screen.commit_button.disabled,label+" UI prediction")
		screen.commit_button.pressed.emit()
		state = resolved.state
		history.append(state)
		guard(state == screen.state and screen.outcome == Mission.evaluate(spec,history),label+" UI confirmation")
		for n in state.nodes.values(): lost += n.demand - n.served
		if state.nodes.has("signal"): served.append(state.nodes.signal.served)
		turns += 1
	guard(history.size() == spec.horizon and screen.outcome.status == expect, label+" expected "+expect+" got "+str(screen.outcome))
	if loss_expected >= 0: guard(lost == loss_expected,label+" loss "+str(lost))
	if not reason_has.is_empty(): guard(reason_has in screen.outcome.reason,label+" unexpected reason: "+screen.outcome.reason)
	if not signal_values.is_empty(): guard(signal_values == served,label+" signal "+str(served))
	runs += 1

# Test-only counterfactuals change one visible order. Do not duplicate levels on the route.
func opposite_order(spec: Dictionary) -> Dictionary:
	var other: Dictionary = spec.duplicate(true)
	for i in range(other.objectives.size()):
		var o: Dictionary = other.objectives[i]
		if spec.id == "relief_lab" and o.get("node") == "lab":
			other.objectives[i] = {"kind":"served_total","node":"workshop","min":4}
			return other
		if spec.id == "relief_pump" and o.get("node") == "pump":
			o.turn = 2
			return other
	return {}

# Permute IDs (reverse sort), preserving only the actual network and the orders.
func renamed(spec: Dictionary, plans: Array) -> Array:
	var copy: Dictionary = spec.duplicate(true)
	var translated: Array = plans.duplicate(true)
	var nm := {}
	var lm := {}
	for group in ["nodes","links"]:
		var ids := []
		for row in copy[group]: ids.append(row.id)
		ids.sort()
		for row in copy[group]:
			var new_id: String = group.left(1) + str(100 - ids.find(row.id))
			if group == "nodes": nm[row.id] = new_id
			else: lm[row.id] = new_id
			row.id = new_id
	var positions := {}
	for key in copy.positions: positions[nm[key]] = copy.positions[key]
	copy.positions = positions
	for link in copy.links:
		link.a = nm[link.a]
		link.b = nm[link.b]
	for evt in copy.timeline: evt.id = (lm if evt.kind == "capacity" else nm)[evt.id]
	for obj in copy.objectives:
		if obj.has("node"): obj.node = nm[obj.node]
	for step in translated:
		for cmd in step: cmd.id = (lm if cmd.kind == "switch" else nm)[cmd.id]
	return [copy,translated]

func _run() -> void:
	var manifest = read_json(PACK + "manifest.json")
	var specs := {}
	for id in manifest.scenarios: specs[id] = read_json(PACK + id + ".json")
	guard(manifest.id == "depot_relief_v1" and manifest.scenarios == ["relief_signal","relief_lab","relief_pump"],"manifest")
	var game := Save.prepare(manifest,specs)
	guard(game.ok,"invalid content: "+str(game.error))
	if not game.ok: quit(1);return
	var screen := Screen.instantiate()
	root.add_child(screen)
	var shunt := command("switch","bypass",true)
	var signal_charge := command("buffer","signal","charge")
	var signal_discharge := command("buffer","signal","discharge")
	var charge := command("buffer","clinic","charge")
	var discharge := command("buffer","clinic","discharge")
	var isolate := command("switch","section",false)
	var high := command("priority","pump",4)
	var low := command("priority","pump",1)
	var rescue := [[],[shunt,signal_charge],[signal_discharge]]
	var lab_plan := [[isolate,charge],[shunt,discharge]]
	var workshop_plan := [[shunt,charge],[discharge]]
	var early := [[charge],[high,discharge],[low],[]]
	var delayed := [[charge],[discharge],[high],[low]]
	var signal_map: Dictionary = specs.relief_signal
	# Late repair recovers from a real turn-one outage, not by resetting the mission.
	run_case(screen,signal_map,rescue,"won",1,"",[0,1,1])
	run_case(screen,signal_map,[[shunt,signal_charge],[],[signal_discharge]],"won",0,"",[1,1,1])
	run_case(screen,signal_map,[[],[signal_charge],[signal_discharge]],"lost",2,"Ход 3",[0,1,0])
	run_case(screen,signal_map,[[shunt],[],[]],"lost",1,"Ход 3",[1,1,0])
	var lab: Dictionary = specs.relief_lab
	var work := opposite_order(lab)
	var pump: Dictionary = specs.relief_pump
	var pump_early := opposite_order(pump)
	# Defend the least total loss and the wrong customer can still be left out.
	var cases := [
		[lab,lab_plan,"won",2,""],[lab,workshop_plan,"lost",1,"«lab» получил 0"],
		[work,lab_plan,"lost",2,"«workshop» получил за контракт 2"],[work,workshop_plan,"won",1,""],
		[pump,delayed,"won",4,""],[pump,early,"lost",4,"Ход 3: «pump» получил 2"],
		[pump_early,delayed,"lost",4,"Ход 2: «pump» получил 2"],[pump_early,early,"won",4,""],
		[pump,[[charge,high],[discharge],[],[]],"lost",-1,"«hall»"],
		[pump,[[charge],[discharge],[],[]],"lost",-1,"«pump»"]]
	for row in cases:
		run_case(screen,row[0],row[1],row[2],row[3],row[4])
		var alt := renamed(row[0],row[1])
		run_case(screen,alt[0],alt[1],row[2],row[3],"")
	var p := Save.new_progress(game.content)
	for plan in [rescue,lab_plan,delayed]:
		for cmds in plan:
			var result := Save.confirm(game.content,p,cmds)
			guard(result.ok,"save confirm: "+str(result.error))
			if not result.ok: break
			p = result.progress
			var replay := Save.restore(game.content,p)
			guard(replay.ok and replay.state == result.state and replay.outcome == result.outcome,"checkpoint replay")
		var next := Save.advance(game.content,p)
		guard(next.ok,"advance to next")
		if not next.ok: break
		p = next.progress
	guard(Save.restore(game.content,p).outcome.status == "complete","separate chain final")
	var old_manifest = read_json("res://data/campaign/depot.json")
	var old_specs := {}
	for id in old_manifest.scenarios: old_specs[id] = read_json("res://data/campaign/" + id + ".json")
	var old := Save.prepare(old_manifest,old_specs)
	guard(old.ok and not Save.restore(old.content,p).ok,"v1 refuses second chain's progress")
	guard(not Save.restore(game.content,Save.new_progress(old.content)).ok,"new chain refuses old slot")
	print("Depot relief: ",runs," UI plans, ",turns," turns, 3-contract checkpoint round-trip. errors=",failures)
	screen.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)

extends SceneTree
const Grid := preload("res://core/grid_sim.gd")
const Mission := preload("res://core/mission_eval.gd")
const Screen := preload("res://ui/dispatch.tscn")
var failed := 0
var turns := 0
var methods := []
var scored := {}
var wins := 0
var losses := 0

func check(passed: bool, why: String) -> void:
	if not passed:
		printerr("FAIL: ",why)
		failed += 1

func _initialize() -> void:
	call_deferred("_exercise")

func json(path: String):
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func _exercise() -> void:
	var fixture = json(ProjectSettings.globalize_path("res://").path_join("../tests/fixtures/depot_campaign_replays.json"))
	var manifest = json("res://data/campaign/depot.json")
	check(manifest.id == fixture.campaign and manifest.scenarios.size() == 4, "manifest identity")
	var screen = Screen.instantiate()
	root.add_child(screen)
	screen.turn_committed.connect(func(s,c,e): methods.append(s.turn))
	for row in fixture.cases:
		var spec = json("res://data/campaign/%s.json" % row.scenario)
		check(spec.id == row.scenario and row.scenario in manifest.scenarios, "scenario identity")
		check(run_case(screen,spec,row), "case " + row.plan)
		check(renamed_case(spec,row), "ID-dependent balance " + row.plan)
	for id in manifest.scenarios:
		check(scored.has(id) and scored[id] == 3, id + " no winning or losing plan")
	var sw_test := 0
	for case in fixture.shortcuts:
		var spec = json("res://data/campaign/%s.json" % case.scenario)
		var switched := switching_only(spec,Grid.build_state(spec),[])
		sw_test += switched.cases
		check(switched.wins <= case.max_wins and switched.cases == case.states,"switch-only policy")
		print("switch-only ",case.scenario,": ",switched.wins," wins from ",switched.cases," trajectories")
	print("Depot acceptance: ", fixture.cases.size()," plans / ",turns," turns / ",wins," wins / ",losses," expected losses; ",sw_test," switch-only trajectories; errors=",failed)
	screen.queue_free()
	await process_frame
	quit(0 if failed == 0 else 1)

func run_case(screen,spec: Dictionary,row: Dictionary) -> bool:
	var start_errors := failed
	screen.configure(spec,Grid,{"positions":spec.get("positions",{})})
	methods.clear()
	var state := Grid.build_state(spec)
	var recent := []
	var metrics := {"loss":0,"actions":0,"charged":0,"discharged":0,"held":0}
	var id: String = row.scenario+"/"+row.plan
	check(int(spec.horizon) == row.commands.size(),id+" horizon")
	for i in range(row.commands.size()):
		var commands: Array = row.commands[i]
		var forecast := Grid.preview(state,commands)
		var result := Grid.commit(state,commands)
		check(forecast.ok and forecast == result, id + " reducer preview differs from commit")
		for c_raw in commands:
			var c: Dictionary = c_raw.duplicate(true)
			if c.kind == "priority": c.value = int(c.value)
			var pos: int = screen.options.find(c)
			check(pos >= 0 and not screen.add.disabled, id + " command not selectable " + str(c))
			if pos < 0: continue
			screen.select.select(pos)
			screen.add.pressed.emit()
		screen.preview_button.pressed.emit()
		check(screen.state == state and screen.projected == forecast and not screen.commit_button.disabled, id + " UI preview")
		screen.commit_button.pressed.emit()
		state = result.state
		recent.append(state)
		check(screen.state == state and int(state.turn) == i+1, id + " committed state")
		check(screen.outcome == Mission.evaluate(spec,recent),id+" scoring")
		var loss := 0
		var ledger_loss := 0
		var action_count := 0
		for e in result.events:
			match e.kind:
				"charge": metrics.charged += e.amount
				"discharge": metrics.discharged += e.amount
				"action": action_count += 1
				"shortage": ledger_loss += e.demand - e.served
		for n in state.nodes.values(): loss += n.demand - n.served
		check(ledger_loss == loss and action_count == commands.size(), id + " event ledger")
		metrics.loss += loss
		metrics.actions += action_count
		for node in row.expect.served:
			check(state.nodes[node].served == row.expect.served[node][i], "%s %s turn %d served=%s, expected %s" % [id,node,i+1,state.nodes[node].served,row.expect.served[node][i]])
		turns += 1
	for n in state.nodes.values(): metrics.held += n.charge
	for k in metrics:
		check(metrics[k] == row.expect[k], "%s %s got %s expected %s" % [id,k,metrics[k],row.expect[k]])
	var expected := "won" if row.expect.won else "lost"
	check(methods.size() == int(spec.horizon) and screen.outcome.status == expected and not screen.outcome.reason.begins_with("Ошибка контракта:"), id+" final " + str(screen.outcome))
	if row.expect.won:
		wins += 1
		scored[row.scenario] = int(scored.get(row.scenario,0)) | 1
	else:
		losses += 1
		scored[row.scenario] = int(scored.get(row.scenario,0)) | 2
	print(id," ",expected," ",JSON.stringify(metrics))
	return start_errors == failed

func renamed_case(original: Dictionary,row: Dictionary) -> bool:
	var spec := original.duplicate(true)
	var nodes := {}
	var links := {}
	# Reverse lexical ID order to test freedom from the internal tie-break.
	var node_order := []
	for n in spec.nodes: node_order.append(n.id)
	node_order.sort()
	for n in spec.nodes:
		nodes[n.id] = "n%02d" % (node_order.size() - node_order.find(n.id))
		n.id = nodes[n.id]
	var link_order := []
	for l in spec.links: link_order.append(l.id)
	link_order.sort()
	for l in spec.links:
		links[l.id] = "l%02d" % (link_order.size() - link_order.find(l.id))
		l.id = links[l.id]
		l.a = nodes[l.a]
		l.b = nodes[l.b]
	for evt in spec.timeline: evt.id = (links if evt.kind == "capacity" else nodes)[evt.id]
	for obj in spec.objectives:
		if obj.has("node"): obj.node = nodes[obj.node]
	var state := Grid.build_state(spec)
	var history := []
	for t in range(row.commands.size()):
		var commands: Array = row.commands[t].duplicate(true)
		for cmd in commands:
			cmd.id = (links if cmd.kind == "switch" else nodes)[cmd.id]
		var result := Grid.commit(state,commands)
		if not result.ok: return false
		state = result.state
		history.append(state)
		for id in row.expect.served:
			if state.nodes[nodes[id]].served != row.expect.served[id][t]:
				return false
	return Mission.evaluate(spec,history).status == ("won" if row.expect.won else "lost")

func switching_only(spec: Dictionary,state: Dictionary,history: Array) -> Dictionary:
	if state.turn == int(spec.horizon):
		return {"cases":1,"wins":1 if Mission.evaluate(spec,history).status == "won" else 0}
	var result := {"cases":0,"wins":0}
	for mask in range(4):
		var this := []
		for i in range(2):
			var id: String = ["hall_line","pump_line"][i]
			var open: bool = (mask & (1 << i)) != 0
			if state.links[id].open != open: this.append({"kind":"switch","id":id,"value":open})
		var committed := Grid.commit(state,this)
		var other := history.duplicate()
		other.append(committed.state)
		var n := switching_only(spec,committed.state,other)
		result.cases += n.cases
		result.wins += n.wins
	return result

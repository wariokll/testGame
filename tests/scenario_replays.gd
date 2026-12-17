extends SceneTree
# Run against the shipped model and the real objective evaluator, not a second solver.
const Grid = preload("res://core/grid_sim.gd")
const Mission = preload("res://core/mission_eval.gd")
const PAIRS := {
	"reserve": ["reserve_intake", "reserve_clinic"],
	"priority": ["pump_first", "hall_first"],
	"isolation": ["isolate_first", "bypass_first"],
}

var errors := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		errors += 1
		printerr("FAIL: ", label)

func read_object(path: String) -> Dictionary:
	var parser := JSON.new()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or parser.parse(file.get_as_text()) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		check(false, "Cannot read JSON object: " + path)
		return {}
	return parser.data

func _initialize() -> void:
	var fixture := read_object(get_script().resource_path.get_base_dir().path_join("fixtures/scenario_replays.json"))
	if not fixture.has_all(["cases", "plans"]):
		check(false, "Missing plans/cases")
		quit(1)
		return
	var covered := {}
	for row in fixture.cases:
		var key := "%s/%s" % [row.scenario, row.plan]
		check(not covered.has(key), "Duplicate " + key)
		covered[key] = true
		run_case(key, row, fixture.plans[row.plan])
	for family in PAIRS:
		for variant in ["a", "b"]:
			for plan in PAIRS[family]:
				check(covered.has("%s_%s/%s" % [family, variant, plan]), "Missing crossover cell: %s %s %s" % [family, variant, plan])
	check(covered.size() == 12, "Expected exactly 12 matrix cells")
	print("Scenario crossover: ", covered.size(), " complete traces; errors=", errors)
	quit(0 if errors == 0 else 1)

func run_case(key: String, row: Dictionary, steps: Array) -> void:
	var spec := read_object("res://data/scenarios/%s.json" % row.scenario)
	var state := Grid.build_state(spec)
	if state.is_empty() or spec.id != row.scenario or steps.size() != spec.horizon:
		check(false, key + ": invalid scenario or replay length")
		return
	var history := [state]
	var expected: Dictionary = row.expect
	var metric := {"loss": 0, "actions": 0, "charged": 0, "discharged": 0, "held": 0}
	var witnesses := []
	for i in range(steps.size()):
		var commands: Array = steps[i]
		var before := state.duplicate(true)
		var forecast := Grid.preview(state, commands)
		var result := Grid.commit(state, commands)
		check(before == state, key + ": snapshot mutated")
		check(result == forecast, key + ": forecast did not match commit")
		if not result.ok:
			check(false, key + ": " + result.error)
			return
		state = result.state
		history.append(state)
		var loss := 0
		var event_loss := 0
		var actions := 0
		var timelines := 0
		for n in state.nodes.values():
			loss += n.demand - n.served
		for id in expected.served:
			check(state.nodes[id].served == expected.served[id][i], "%s: turn %s served %s" % [key, i+1, id])
		for event in result.events:
			check(event.turn == i + 1, key + ": wrong event turn")
			match event.kind:
				"timeline": timelines += 1
				"action": actions += 1
				"charge": metric.charged += event.amount
				"discharge": metric.discharged += event.amount
				"shortage":
					var n = state.nodes[event.id]
					check(n.served == event.served and n.demand == event.demand, key + ": shortage quantities")
					event_loss += event.demand - event.served
					witnesses.append("%d:%s:%s:%s" % [i+1, event.id, event.cause, event.link])
		var due := 0
		for change in spec.timeline:
			if int(change.turn) == i + 1: due += 1
		check(loss == event_loss, key + ": shortage events disagree with node ledger")
		check(actions == commands.size() and timelines == due, key + ": action/timeline event counts")
		metric.loss += loss
		metric.actions += actions
		var verdict := Mission.evaluate(spec, history)
		if i + 1 < steps.size():
			check(verdict.status == "active", key + ": ended early: " + verdict.reason)
		else:
			var status := "won" if expected.won else "lost"
			check(verdict.status == status and not verdict.reason.begins_with("Ошибка контракта:"), key + ": " + verdict.reason)
	for n in state.nodes.values(): metric.held += n.charge
	for k in metric:
		check(metric[k] == expected[k], "%s: %s got %s, expected %s" % [key, k, metric[k], expected[k]])
	if not expected.has("shortage_witnesses"):
		check(false, key + ": missing shortage witnesses")
	else:
		check(witnesses == expected.shortage_witnesses, key + ": shortage cause/line changed: " + str(witnesses))
	print(key, " ", JSON.stringify(metric), " ", JSON.stringify(witnesses))

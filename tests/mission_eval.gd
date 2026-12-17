extends SceneTree

const Eval = preload("res://core/mission_eval.gd")
const Sim = preload("res://core/grid_sim.gd")
var cases := 0
var failures := 0


func expect(condition: bool, label: String) -> void:
	cases += 1
	if not condition:
		failures += 1
		printerr("MISSION FAIL: ", label)


func invalid(spec: Dictionary, history: Array, label: String) -> void:
	var result := Eval.evaluate(spec, history)
	expect(result.status == "lost" and result.reason.begins_with("Ошибка контракта"), label)


func scenario() -> Dictionary:
	return {
		"schema_version": 1,
		"horizon": 2,
		"nodes": [{"id":"source","supply":3},{"id":"clinic","demand":2,"priority":1},{"id":"hall","demand":2}],
		"links": [{"id":"to_clinic","a":"source","b":"clinic","capacity":2},{"id":"to_hall","a":"source","b":"hall","capacity":2}],
		"objectives": [{"kind":"served_at","node":"clinic","turn":2,"min":2},
			{"kind":"served_total","node":"hall","min":2},{"kind":"unserved_total","max":2}]
	}


func baseline(spec: Dictionary) -> Array:
	var zero := Sim.build_state(spec)
	var first := Sim.commit(zero, [])
	var second := Sim.commit(first.state, [])
	return [zero, first.state, second.state]


func goal_semantics() -> void:
	var spec := scenario()
	var progress := baseline(spec)
	expect(Eval.evaluate(spec, []).status == "active", "initial empty history is active")
	expect(Eval.evaluate(spec, [progress[0]]).status == "active", "turn 0 not completed")
	expect(Eval.evaluate(spec, progress.slice(0, 2)).status == "active", "must reach horizon")
	var win := Eval.evaluate(spec, progress)
	expect(win.status == "won" and not win.reason.is_empty(), "all goals at exact thresholds")
	expect(Eval.evaluate(spec, progress.slice(1)) == win, "turn 0 optional; default served and demand excluded")
	var beyond := Sim.commit(progress[2], [{"kind":"switch","id":"to_clinic","value":false}])
	var longer := progress.duplicate()
	longer.append(beyond.state)
	expect(Eval.evaluate(spec, longer) == win, "post-deadline loss cannot change outcome")
	var spec_copy := spec.duplicate(true)
	var progress_copy := progress.duplicate(true)
	expect(Eval.evaluate(JSON.parse_string(JSON.stringify(spec)), JSON.parse_string(JSON.stringify(progress))) == win, "JSON roundtrip")
	expect(spec == spec_copy and progress == progress_copy, "read-only inputs")
	var with_start := progress.duplicate(true)
	with_start[0].nodes.hall.served = 2
	var higher := spec.duplicate(true)
	higher.objectives[1].min = 3
	var total := Eval.evaluate(higher, with_start)
	expect(total.status == "lost" and total.reason.contains("«hall»") and total.reason.contains("2"), "turn 0 can't add to served_total")
	var exact := spec.duplicate(true)
	exact.objectives[0].min = 3
	var checkpoint := Eval.evaluate(exact, progress)
	expect(checkpoint.status == "lost" and checkpoint.reason.contains("Ход 2") and checkpoint.reason.contains("«clinic»"), "served_at must meet its threshold on the exact turn")
	expect(Eval.evaluate(exact, longer) == checkpoint, "lost result also fixed after deadline")
	var strict := spec.duplicate(true)
	strict.objectives[2].max = 1
	var deficit := Eval.evaluate(strict, progress)
	expect(deficit.status == "lost" and deficit.reason.contains("Недопоставка 2"), "unserved_total accumulates demand-served across turns")
	var combined := spec.duplicate(true)
	combined.objectives = [{"kind":"unserved_total","max":2}]
	var ch1 := Sim.commit(progress[0], [{"kind":"switch","id":"to_clinic","value":false}, {"kind":"switch","id":"to_hall","value":false}])
	var ch2 := Sim.commit(ch1.state, [{"kind":"switch","id":"to_clinic","value":true}, {"kind":"switch","id":"to_hall","value":true}])
	expect(Eval.evaluate(combined, [ch1.state]).status == "active", "play continues after irreversible loss budget at turn 1")
	expect(Eval.evaluate(combined, [ch1.state, ch2.state]).reason.contains("Недопоставка 5"), "loss budget counts every node, not only named objectives")
	exact.objectives = [{"kind":"served_at","node":"clinic","turn":1,"min":2}]
	expect(Eval.evaluate(exact, [ch1.state]).status == "active", "missed early checkpoint does not shorten timeline")
	expect(Eval.evaluate(exact, [ch1.state, ch2.state]).reason.contains("Ход 1"), "later success doesn't erase missed checkpoint")
	var early_met := spec.duplicate(true)
	early_met.objectives = [{"kind":"served_total","node":"hall","min":1}]
	expect(Eval.evaluate(early_met, [progress[1]]).status == "active", "no premature win")


func validation() -> void:
	var spec := scenario()
	var progress := baseline(spec)
	for val in [null, -1, 0, 0.5, "2", true, 1000001]:
		var broken := spec.duplicate(true)
		broken.horizon = val
		invalid(broken, progress, "invalid deadline: " + str(val))
	for goal in [null, {}, {"kind":"typo"}, {"kind":"served_at","node":"typo","turn":2,"min":1},
			{"kind":"served_at","node":"clinic","turn":3,"min":1}, {"kind":"served_at","node":"clinic","turn":0,"min":1},
			{"kind":"served_at","node":"clinic","turn":1,"min":"1"}, {"kind":"served_total","node":"hall","min":-1},
			{"kind":"unserved_total","max":0.5}]:
		var broken := spec.duplicate(true)
		broken.objectives.append(goal)
		invalid(broken, [], "reject invalid objectives even with no snapshots: " + str(goal))
	var empty := spec.duplicate(true)
	empty.objectives = []
	invalid(empty, progress, "empty objectives do not award victory")
	for trial in [[progress[2]], [progress[0], progress[2]], [progress[1], progress[1]], [progress[1], progress[0]], [null], [[]]]:
		invalid(spec, trial, "wrong or incomplete committed history")
	for val in [null, -1, 0.5, "2", true, 3]:
		var bad := progress.duplicate(true)
		bad[2].nodes.clinic.served = val
		invalid(spec, bad, "invalid served value: " + str(val))
	var wrong := progress.duplicate(true)
	wrong[2].nodes.erase("hall")
	invalid(spec, wrong, "missing node cannot hide a deficit")
	wrong = progress.duplicate(true)
	wrong[2].nodes.hall.erase("demand")
	invalid(spec, wrong, "missing demand")
	wrong = progress.duplicate(true)
	wrong[1].schema_version = 2
	invalid(spec, wrong, "invalid snapshot version")


func _initialize() -> void:
	goal_semantics()
	validation()
	if failures:
		printerr("MISSION FAIL: %d/%d" % [failures, cases])
		quit(1)
	else:
		print("MISSION PASS: %d checks (conjunction, deadline, deficits, history, validation)" % cases)
		quit(0)

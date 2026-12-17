extends SceneTree

const Sim = preload("res://core/grid_sim.gd")
var failures := []
var cases := 0


func expect(condition: bool, label: String) -> void:
	cases += 1
	if not condition:
		failures.append(label)
		printerr("FAIL: ", label)


func reserve_map() -> Dictionary:
	return {
		"schema_version": 1,
		"nodes": [{"id":"plant","supply":4,"buffer_capacity":2}, {"id":"relay"}, {"id":"ward","demand":1,"buffer_capacity":2}],
		"links": [{"id":"west","a":"plant","b":"relay","capacity":3},{"id":"bridge","a":"ward","b":"relay","capacity":3}],
		"timeline": [{"turn":2,"kind":"capacity","id":"bridge","value":1},{"turn":2,"kind":"demand","id":"ward","value":3}]
	}


func buf(id: String, mode: String) -> Dictionary:
	return {"kind":"buffer", "id":id, "value":mode}


func family_and_replay() -> void:
	var spec := reserve_map()
	var map_before := spec.duplicate(true)
	var start: Dictionary = Sim.build_state(spec)
	var untouched := start.duplicate(true)
	var action := [buf("ward","charge")]
	var action_before := action.duplicate(true)
	var pred: Dictionary = Sim.preview(start, action)
	var actual: Dictionary = Sim.commit(start, action)
	expect(actual.ok and pred == actual, "preview/commit equal")
	if not actual.ok:
		return
	expect(start == untouched and spec == map_before and action == action_before, "input preserved across success")
	expect(actual.state.nodes.ward.charge == 2 and actual.state.nodes.ward.served == 1, "remote buffer precharged beyond two links")
	expect(actual.state.links.bridge.flow == -3 and actual.state.links.bridge.used == 3, "charge crosses physical bridge (reverse sign)")
	pred.state.nodes.ward.charge = 20
	pred.state.timeline[0].value = 99999
	expect(actual.state.nodes.ward.charge == 2 and start == untouched and spec == map_before, "deep result isolation")
	var peak: Dictionary = Sim.commit(actual.state, [buf("ward","discharge")])
	expect(peak.ok and peak.state.nodes.ward.served == 3 and peak.state.nodes.ward.charge == 0, "early local reserve clears later remote peak")
	expect(peak.events[0].kind == "timeline" and peak.state.links.bridge.used == 1, "event before command & flow")
	var later: Dictionary = Sim.commit(peak.state, [])
	expect(later.state.nodes.ward.served == 1 and later.state.links.bridge.capacity == 1, "timeline persists; charge finite")
	var wrong_preparation: Dictionary = Sim.commit(start, [buf("plant","charge")])
	var wrong_peak: Dictionary = Sim.commit(wrong_preparation.state, [buf("plant","discharge")])
	expect(wrong_preparation.state.nodes.plant.charge == 2 and wrong_peak.state.nodes.ward.served == 1, "equal source-side reserve cannot cross bottleneck")
	expect(wrong_peak.events.back().cause == "capacity" and wrong_peak.events.back().link == "bridge", "causal line on path to residual supply")
	var restored = JSON.parse_string(JSON.stringify(actual.state))
	expect(Sim.commit(restored, [buf("ward","discharge")]) == peak, "JSON resume matches uninterrupted")
	var reordered := spec.duplicate(true)
	reordered.links.reverse()
	reordered.nodes.reverse()
	reordered.timeline.reverse()
	var replay1: Dictionary = Sim.commit(Sim.build_state(reordered), action)
	expect(replay1 == actual and Sim.commit(replay1.state, [buf("ward","discharge")]) == peak, "input order and replay stability")
	var again := Sim.commit(start, action)
	expect(JSON.stringify(actual) == JSON.stringify(again), "identical replay bytes")


func validation() -> void:
	var spec := reserve_map()
	var state := Sim.build_state(spec)
	var original := state.duplicate(true)
	for bad in [null, {}, {"kind":"typo","id":"plant","value":1}, {"kind":"switch","id":"bridge","value":1}, buf("relay","charge"),buf("ward","bad"),{"kind":"priority","id":"absent","value":2},{"kind":"priority","id":"plant","value":0.1},{"kind":"priority","id":"plant","value":true}]:
		var failed := Sim.commit(state, [buf("ward","charge"),bad])
		expect(not failed.ok and failed.state == original and failed.events.is_empty() and not failed.error.is_empty(), "invalid batch atomic: " + str(bad))
		failed.state.timeline.clear()
	expect(state == original, "errors leave input unaliased")
	var too_many := Sim.commit(state,[buf("ward","charge"),buf("ward","idle"),buf("ward","discharge")])
	expect(not too_many.ok and too_many.state == original, "two-action ceiling, not partial")
	expect(Sim.commit(state,[buf("ward","charge"),buf("ward","idle")]).ok, "two actions legal")
	for version in [null,-1,0,2,"1",true,1.1]:
		var bad_spec := spec.duplicate(true)
		bad_spec.schema_version = version
		expect(Sim.build_state(bad_spec).is_empty(), "schema version: " + str(version))
	var bad := spec.duplicate(true)
	bad.timeline.append(bad.timeline[0].duplicate())
	expect(Sim.build_state(bad).is_empty(), "contradictory timeline data rejected")
	bad = spec.duplicate(true)
	bad.links[1].a = "typo"
	expect(Sim.build_state(bad).is_empty(), "dangling edge")
	bad = spec.duplicate(true)
	bad.nodes[1].id = "plant"
	expect(Sim.build_state(bad).is_empty(), "duplicate node")
	bad = spec.duplicate(true)
	bad.nodes[0].charge = 3
	expect(Sim.build_state(bad).is_empty(), "overfull buffer rejected")
	bad = state.duplicate(true)
	bad.nodes.ward.erase("charge")
	expect(not Sim.preview(bad,[]).ok, "missing snapshot charge not treated as zero")
	bad = state.duplicate(true)
	bad.schema_version = 2
	expect(not Sim.preview(bad,[]).ok, "incompatible snapshot")
	bad = state.duplicate(true)
	bad.links.bridge.used = -1
	expect(not Sim.preview(bad,[]).ok, "invalid line usage")
	bad = state.duplicate(true)
	bad.turn = 1000000
	expect(not Sim.preview(bad,[]).ok, "cannot overflow turn limit")


func allocation() -> void:
	var spec := {"schema_version":1,
		"nodes":[{"id":"s","supply":2},{"id":"j"},{"id":"a","demand":2},{"id":"z","demand":2}],
		"links":[{"id":"trunk","a":"s","b":"j","capacity":2},{"id":"aj","a":"a","b":"j","capacity":2},{"id":"jz","a":"j","b":"z","capacity":2}]}
	var s := Sim.build_state(spec)
	var first := Sim.commit(s, [])
	expect(first.state.nodes.a.served == 2 and first.state.nodes.z.served == 0, "ID tie break on scarce shared trunk")
	expect(first.events.back().cause == "supply", "exhausted generation distinguished from blocked residual donor")
	var prefer := Sim.commit(s,[{"kind":"priority","id":"z","value":2}])
	expect(prefer.state.nodes.z.served == 2 and prefer.state.nodes.a.served == 0, "priority supersedes ID")
	var closed := Sim.commit(s,[{"kind":"switch","id":"trunk","value":false}])
	expect(closed.events.back().cause == "switch" and closed.events.back().link == "trunk", "switch witness")
	spec.timeline = [{"turn":1,"kind":"capacity","id":"trunk","value":0}]
	var outage := Sim.preview(Sim.build_state(spec), [{"kind":"switch","id":"trunk","value":true}])
	expect(outage.events.back().cause == "outage" and outage.state.links.trunk.used == 0, "switch cannot override physical outage")
	# Prefer local generation to a buffer; a battery never charges another.
	var store := {"schema_version":1,"nodes":[{"id":"s","supply":1,"charge":2,"buffer_capacity":2,"mode":"discharge"},{"id":"r","demand":1,"buffer_capacity":2,"mode":"charge"}],"links":[{"id":"l","a":"s","b":"r","capacity":3}]}
	var idle_battery := Sim.preview(Sim.build_state(store), [])
	expect(idle_battery.state.nodes.s.charge == 2 and idle_battery.state.nodes.r.charge == 0, "no wasteful discharge or battery-to-battery loop")
	# Donor discovery probes all paths, not just a single shortest one.
	var multi := {"schema_version":1,"nodes":[{"id":"p","supply":5},{"id":"r","demand":4},{"id":"x"}],
		"links":[{"id":"direct","a":"p","b":"r","capacity":1},{"id":"px","a":"p","b":"x","capacity":3},{"id":"xr","a":"x","b":"r","capacity":3}]}
	var split := Sim.commit(Sim.build_state(multi), [])
	expect(split.state.nodes.r.served == 4 and split.state.links.direct.used == 1 and split.state.links.px.used == 3 and split.state.links.xr.used == 3, "additional path carries unmet demand")

# Exhaust a small integer family instead of proving conservation on one example.
func resources_sweep() -> void:
	for gen in range(4):
		for demand in range(4):
			for cap in range(4):
				var data := {"schema_version":1,
					"nodes":[{"id":"s","supply":gen},{"id":"c","demand":demand,"buffer_capacity":2,"charge":1}],
					"links":[{"id":"wire","a":"s","b":"c","capacity":cap}]}
				var before := Sim.build_state(data)
				var send := mini(demand, mini(gen, cap))
				var discharge := Sim.commit(before, [buf("c","discharge")])
				var d = discharge.state.nodes.c
				var draw := mini(demand - send, 1)
				expect(d.served == send + draw and d.charge == 1-draw and discharge.state.links.wire.used == send, "sweep discharge %d/%d/%d" % [gen,demand,cap])
				var charge := Sim.commit(before, [buf("c","charge")])
				var c = charge.state.nodes.c
				var spare := mini(1, mini(gen, cap) - send)
				expect(c.served == send and c.charge == 1+spare and charge.state.links.wire.used == send+spare, "sweep charge %d/%d/%d" % [gen,demand,cap])


func _initialize() -> void:
	family_and_replay()
	validation()
	allocation()
	resources_sweep()
	if failures.is_empty():
		print("GRID PASS: ",cases," checks (pure transition, validation, replay, priority, reserve, causality)")
		quit(0)
	else:
		printerr("GRID FAIL: %d/%d" % [failures.size(), cases])
		quit(1)

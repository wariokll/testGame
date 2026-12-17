extends SceneTree
# Source-only evidence; the candidate is not yet enrolled in the campaign.
const Grid := preload("res://core/grid_sim.gd")
const Mission := preload("res://core/mission_eval.gd")
const Dispatch := preload("res://ui/dispatch.tscn")
const SCENARIO := "res://data/canals_trial/canals_crossing.json"

var errors := 0
var runs := 0
var turns := 0

func _initialize() -> void:
	call_deferred("_run")

func require_that(passed: bool, message: String) -> void:
	if not passed:
		errors += 1
		printerr("FAIL: ",message)

func command(kind: String,id: String,value) -> Dictionary:
	return {"kind":kind,"id":id,"value":value}

func replay(screen,spec: Dictionary,steps: Array,expected: Dictionary) -> void:
	var state := Grid.build_state(spec)
	var history := []
	var shortages := []
	var flows := []
	var action_count := 0
	var label: String = expected.name
	screen.configure(spec,Grid,{"positions":spec.positions})
	require_that(not state.is_empty() and not screen.brief.text.is_empty() and "Перемычка" in screen.forecast.text, label+" starts with visible planned outage")
	for k in range(steps.size()):
		var cmds: Array = steps[k]
		var starting_state := state.duplicate(true)
		var forecast := Grid.preview(state,cmds)
		var actual := Grid.commit(state,cmds)
		require_that(forecast.ok and forecast == actual and state == starting_state, label+" reducer agrees with preview")
		if not actual.ok:
			return
		for c in cmds:
			var idx: int = screen.options.find(c)
			require_that(idx >= 0 and not screen.add.disabled,label+" action offered: "+str(c))
			if idx < 0:
				return
			screen.select.select(idx)
			screen.add.pressed.emit()
		screen.preview_button.pressed.emit()
		require_that(screen.projected == forecast and screen.state == starting_state and not screen.commit_button.disabled,label+" visible preview")
		if k == int(expected.get("miss_turn", 0)) - 1:
			var id: String = expected.missed
			var shortage := false
			for event in actual.events:
				if event.kind == "shortage" and event.id == id and event.cause == "supply":
					shortage = event.served == 0 and event.demand == 1
			require_that(shortage,label+" recorded the actual shortage")
			var window := ("Ход %d:" if k + 1 == int(spec.horizon) else "Окно хода %d:") % (k + 1)
			require_that(window in screen.report_text.text and expected.label in screen.dock_summary.text, label+" preview names the missed checkpoint")
		screen.commit_button.pressed.emit()
		state = actual.state
		history.append(state)
		require_that(state == screen.state and screen.outcome == Mission.evaluate(spec,history),label+" committed")
		var loss := 0
		for n in state.nodes.values():
			loss += n.demand - n.served
		shortages.append(loss)
		flows.append(state.links.tie.flow)
		action_count += cmds.size()
		turns += 1
	require_that(shortages == [0,1,0,2] and flows == [1,0,-1,0],label+" equal losses with bidirectional transport")
	require_that(action_count == expected.action_count and screen.outcome.status == expected.status,label+" terminal verdict")
	if expected.has("missed"):
		require_that("«%s» получил 0" % expected.missed in screen.outcome.reason and expected.label in screen.report_text.text,label+" machine verdict and localized player diagnosis")
	else:
		require_that(state.nodes.gate.served == 1 and state.nodes.cold.served == 1,label+" both districts kept their last window")
	runs += 1

func action_deletions(spec: Dictionary,plan: Array) -> int:
	# A no-op is still a valid command in the reducer, even if not offered by
	# Dispatch; a bypass with the remaining commands must still fail to win.
	var mutations := 0
	for k in range(plan.size()):
		for i in range(plan[k].size()):
			var changed: Array = plan.duplicate(true)
			changed[k].remove_at(i)
			var state := Grid.build_state(spec)
			var history := []
			for cmds in changed:
				var result := Grid.commit(state,cmds)
				if not result.ok:
					break
				state = result.state
				history.append(state)
			require_that(history.size() == plan.size() and Mission.evaluate(spec,history).status == "lost","omitting %s at shift %d must actually lose" % [str(plan[k][i]),k + 1])
			mutations += 1
	return mutations

func _run() -> void:
	var spec = JSON.parse_string(FileAccess.get_file_as_string(SCENARIO))
	require_that(typeof(spec) == TYPE_DICTIONARY, "missing or invalid map JSON")
	if typeof(spec) != TYPE_DICTIONARY:
		quit(1)
		return
	require_that(spec.id == "canals_crossing" and spec.horizon == 4 and spec.objectives.size() == 6 and Mission.evaluate(spec,[]).status == "active","candidate identity and objectives")
	var screen := Dispatch.instantiate()
	root.size = Vector2i(960,720)
	root.add_child(screen)
	var charge_south := command("buffer","south_station","charge")
	var use_south := command("buffer","south_station","discharge")
	var radio_high := command("priority","south_radio",3)
	var radio_low := command("priority","south_radio",1)
	var charge_north := command("buffer","north_station","charge")
	var use_north := command("buffer","north_station","discharge")
	var gate_high := command("priority","gate",3)
	var cold_off := command("switch","cold_feed",false)
	var cold_on := command("switch","cold_feed",true)
	var pump_off := command("switch","pump_feed",false)
	var priorities := [[charge_south],[use_south,radio_high],[charge_north,radio_low],[use_north,gate_high]]
	var sections := [[charge_south],[use_south,cold_off],[charge_north,cold_on],[use_north,pump_off]]
	replay(screen,spec,priorities,{"name":"timed priority","status":"won","action_count":7})
	replay(screen,spec,sections,{"name":"timed isolation and restoration","status":"won","action_count":7})
	replay(screen,spec,[[charge_south],[use_south],[charge_north],[use_north,gate_high]],
		{"name":"keep familiar cold priority","status":"lost","action_count":5,"miss_turn":2,"missed":"south_radio","label":"Связь"})
	replay(screen,spec,[[charge_south],[use_south,radio_high],[charge_north],[use_north,gate_high]],
		{"name":"keep newer radio priority indefinitely","status":"lost","action_count":6,"miss_turn":4,"missed":"cold","label":"Холодильник"})
	var mutations := action_deletions(spec,priorities) + action_deletions(spec,sections)
	print("Canals crossing: ",runs," UI plans, ",turns," turns, ",mutations," individual action-omission losses; errors=",errors)
	screen.queue_free()
	await process_frame
	quit(0 if errors == 0 else 1)

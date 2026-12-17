extends SceneTree
# Generator acceptance: real Grid + Mission for all seeds, Dispatch for reference seeds.
const Grid := preload("res://core/grid_sim.gd")
const Mission := preload("res://core/mission_eval.gd")
const Screen := preload("res://ui/dispatch.tscn")

var failures := 0
var runs := 0
var ui_runs := 0
var turns := 0
var shapes := {}

func _initialize() -> void:
	call_deferred("_run")

func require_that(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ",message)

func remap_pair(spec: Dictionary, evidence: Array) -> Array:
	var copy: Dictionary = spec.duplicate(true)
	var plans: Array = evidence.duplicate(true)
	var nm := {}
	var lm := {}
	for group in ["nodes","links"]:
		var ids := []
		for row in copy[group]:
			ids.append(row.id)
		ids.sort()
		for row in copy[group]:
			var n: String = group.left(1) + str(100 - ids.find(row.id))
			if group == "nodes":
				nm[row.id] = n
			else:
				lm[row.id] = n
			row.id = n
	var positions := {}
	for id in copy.positions:
		positions[nm[id]] = copy.positions[id]
	copy.positions = positions
	for link in copy.links:
		link.a = nm[link.a]
		link.b = nm[link.b]
	for evt in copy.timeline:
		evt.id = (lm if evt.kind == "capacity" else nm)[evt.id]
	for obj in copy.objectives:
		if obj.has("node"):
			obj.node = nm[obj.node]
	for variant in plans:
		for step in variant[1]:
			for cmd in step:
				cmd.id = (lm if cmd.kind == "switch" else nm)[cmd.id]
		if variant[2] != null:
			variant[2][0] = nm[variant[2][0]]
		if variant[3] != null:
			var mapped := {}
			for id in variant[3]:
				mapped[lm[id]] = variant[3][id]
			variant[3] = mapped
	return [copy,plans]

func apply_plan(spec: Dictionary, row: Array, screen = null) -> void:
	var state := Grid.build_state(spec)
	var history := []
	var sum_loss := 0
	var title: String = "%s/%s" % [spec.id,row[0]]
	var turns_to_apply: Array = row[1]
	var expected_miss = row[2]
	var expected_flows = row[3]
	var expected_loss = row[4]
	require_that(not state.is_empty() and turns_to_apply.size() == int(spec.horizon),title+" init")
	if state.is_empty():
		return
	if screen != null:
		screen.configure(spec,Grid,{"positions":spec.positions})
	for t in range(turns_to_apply.size()):
		var commands: Array = turns_to_apply[t]
		var previous := state.duplicate(true)
		var forecast := Grid.preview(state,commands)
		var actual := Grid.commit(state,commands)
		require_that(forecast.ok and forecast == actual and state == previous,title+" preview/reducer")
		if not actual.ok:
			return
		if screen != null:
			for c in commands:
				# The pure reducer permits explicit no-ops; the UI doesn't
				# list them. Normalize only that case, never a changed plan.
				if c.kind == "buffer" and state.nodes[c.id].mode == c.value:
					continue
				require_that(screen.queue_command(c),title+" unavailable UI action "+str(c))
			screen.preview_button.pressed.emit()
			require_that(screen.projected.ok and screen.projected.state == forecast.state,title+" UI preview")
			screen.commit_button.pressed.emit()
			require_that(screen.state == actual.state,title+" UI commit")
		state = actual.state
		history.append(state)
		for n in state.nodes.values():
			sum_loss += n.demand - n.served
		if expected_flows != null:
			for id in expected_flows:
				require_that(state.links[id].flow == expected_flows[id][t],title+" flow "+id)
		turns += 1
	var outcome := Mission.evaluate(spec,history)
	if expected_miss == null:
		require_that(outcome.status == "won",title+" witness fails: "+str(outcome))
	else:
		var reason: String = "Ход %d: «%s»" % [expected_miss[1],expected_miss[0]]
		require_that(outcome.status == "lost" and outcome.reason.begins_with(reason),title+" wrong loss: "+str(outcome))
	if expected_loss != null:
		require_that(sum_loss == expected_loss,title+" wrong loss count")
	if screen != null:
		require_that(screen.outcome == outcome,title+" UI verdict differs")
		ui_runs += 1
	runs += 1

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("Expected the generated evidence file after --")
		quit(1)
		return
	var cases = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if not cases is Array or cases.size() != 24:
		printerr("Expected 24 finite-domain candidates")
		quit(1)
		return
	root.size = Vector2i(960,720)
	var screen := Screen.instantiate()
	root.add_child(screen)
	for row in cases:
		var spec: Dictionary = row.spec
		var plans: Array = row.plans
		require_that(Mission.evaluate(spec,[]).status == "active","schema and objectives")
		var degree := {}
		for n in spec.nodes:
			degree[n.id] = 0
		for e in spec.links:
			degree[e.a] += 1
			degree[e.b] += 1
		var shape: Array = degree.values()
		shape.sort()
		if shapes.has(row.family):
			require_that(shape == shapes[row.family],row.family+" accidental topology drift")
		else:
			shapes[row.family] = shape
		var other := remap_pair(spec,plans)
		for i in range(plans.size()):
			apply_plan(spec,plans[i],screen if row.reference else null)
			apply_plan(other[0],other[1][i])
	require_that(shapes == {"two_islands":[1,1,1,1,3,3],"relay_triangle":[1,1,1,1,3,3,4]},"families must have structurally distinct graphs")
	print("Canals procedural acceptance: ",runs," replays, ",ui_runs," via Dispatch, ",turns," turns, errors=",failures)
	screen.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)

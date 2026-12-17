extends SceneTree
# Source-only compact UI and separate save proof for an unenrolled contract.
const Grid := preload("res://core/grid_sim.gd")
const Mission := preload("res://core/mission_eval.gd")
const Save := preload("res://core/campaign_save.gd")
const Screen := preload("res://ui/dispatch.tscn")
const PACK := "res://data/canals_relay_trial/"
const TRIAL_SLOT := "user://contour_canals_relay_trial.json"
const LIVE := [
	{"dir":"res://data/campaign/","manifest":"depot.json","slot":"user://contour_campaign.json"},
	{"dir":"res://data/depot_relief/","manifest":"manifest.json","slot":"user://contour_depot_relief.json"},
	{"dir":"res://data/canals_trial/","manifest":"manifest.json","slot":"user://contour_canals.json"}
]
var failures := 0
var runs := 0
var confirmed_turns := 0

func _initialize() -> void:
	call_deferred("_exercise")

func expect(value: bool, message: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL: ",message)

func load_json(path: String):
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func load_chapter(folder: String, manifest_file: String) -> Dictionary:
	var manifest = load_json(folder + manifest_file)
	var maps := {}
	for id in manifest.scenarios:
		maps[id] = load_json(folder+id+".json")
	return Save.prepare(manifest,maps)

func act(kind: String,id: String,value) -> Dictionary:
	return {"kind":kind,"id":id,"value":value}

func settle() -> void:
	await process_frame
	await process_frame

func check_geometry(screen, viewport: Rect2) -> void:
	var graph: Control = screen.graph
	var extent := Rect2(Vector2.ZERO,graph.size)
	var rectangles: Dictionary = graph.station_boxes(graph.size)
	var paint: Array = graph.paint_list(graph.size)
	var painted_names := {}
	for op in paint:
		if op[0] == "text":
			painted_names[op[2]] = true
	expect(rectangles.size() == 7 and graph.state.links.size() == 7,"all seven plates and seven wires")
	expect(screen.body_scroll.get_global_rect().encloses(graph.get_global_rect()) and graph.get_parent().get_global_rect().encloses(graph.get_global_rect()),"compact graph inside its panel")
	expect(viewport.encloses(screen.commit_button.get_global_rect()) and viewport.encloses(screen.preview_button.get_global_rect()),"commit and preview remain within the window")
	for id in rectangles:
		expect(extent.encloses(rectangles[id]) and painted_names.has(graph.labels[id]),"whole plate and caption: "+id)
		for other in rectangles:
			if id != other:
				expect(not rectangles[id].grow(1).intersects(rectangles[other]),"overlap: "+id+"/"+other)
	for e in graph.state.links.values():
		var route: PackedVector2Array = graph.wire_route(e,rectangles,graph.size)
		expect(route.size() >= 2 and route[0] == rectangles[e.a].get_center() and route[-1] == rectangles[e.b].get_center(),"wire endpoints: "+e.id)
		for id in rectangles:
			if id == e.a or id == e.b:
				continue
			for i in range(1,route.size()):
				var rect: Rect2 = rectangles[id]
				for side in [[rect.position,Vector2(rect.end.x,rect.position.y)],[Vector2(rect.end.x,rect.position.y),rect.end],[rect.end,Vector2(rect.position.x,rect.end.y)],[Vector2(rect.position.x,rect.end.y),rect.position]]:
					expect(Geometry2D.segment_intersects_segment(route[i-1],route[i],side[0],side[1]) == null,"wire crosses unrelated plate: "+e.id+"/"+id)

func replay(screen,spec: Dictionary,steps: Array,miss: String,viewport: Rect2) -> void:
	screen.configure(spec,Grid,{"positions":spec.positions})
	await settle()
	var required_label := "Насос" if spec.objectives[4].node == "pump" else "Связь"
	expect("Ход 3: %s ≥ 2" % required_label in screen.objective_label.text,"only altered objective is visible before commands")
	expect("Плановый обрыв, ход 2:" in screen.forecast.text and "Восток — Запад" in screen.forecast.text,"initial scheduled isolation is named")
	check_geometry(screen,viewport)
	var start_diagram: Rect2 = screen.graph.get_global_rect()
	var start_confirm: Rect2 = screen.commit_button.get_global_rect()
	if runs == 0:
		print("Relay compact graph=", start_diagram, ", confirm=",start_confirm)
	var state := Grid.build_state(spec)
	var history := []
	var losses := []
	var flows := {}
	for id in ["head_east","east_west","west_head"]:
		flows[id] = []
	for t in range(steps.size()):
		var commands: Array = steps[t]
		var forecast := Grid.preview(state,commands)
		var resolved := Grid.commit(state,commands)
		expect(forecast.ok and forecast == resolved and int(state.turn) == t,"reducer preview is pure and exact")
		if not forecast.ok:
			return
		for c in commands:
			var idx: int = screen.options.find(c)
			expect(idx >= 0 and not screen.add.disabled,"action selectable before its event: "+str(c))
			if idx < 0:
				return
			screen.select.select(idx)
			screen.add.pressed.emit()
		screen.preview_button.pressed.emit()
		await settle()
		expect(screen.state == state and screen.projected == forecast and not screen.commit_button.disabled,"Dispatch prediction matches reducer")
		expect(screen.graph.get_global_rect() == start_diagram and screen.commit_button.get_global_rect() == start_confirm,"diagram/dock stable in forecast")
		if t == 2:
			expect("обрыв «Верхняя — Восток»" in screen.forecast.text,"East isolation forecast before confirmation")
			if miss.is_empty():
				expect(screen.dock_confirmed.text.is_empty() and not screen.dock_heading.text.contains("ПРОПУСК ОКНА"),"expected window passes without a false warning")
			else:
				expect("Окно хода 3: %s, 0 из 2" % required_label in screen.dock_summary.text,"projected miss names service and amount")
				var outage := false
				var reserve_went_to_competitor := false
				var competitor := "pump" if miss == "radio" else "radio"
				for event in resolved.events:
					if event.kind == "shortage" and event.id == miss:
						outage = event.cause == "outage" and event.link == "east_west"
					if event.kind == "discharge" and event.id == "east":
						reserve_went_to_competitor = event.to == competitor and event.amount == 2
				expect(outage and reserve_went_to_competitor,"event log proves both the physical cut and which service took the reserve")
				expect(screen.dock_confirmed.text.is_empty() and "Если подтвердить: На пути обрыв: «Восток — Запад»." in screen.dock_evidence.text,"forecast names the observed line without claiming the miss was confirmed")
		screen.commit_button.pressed.emit()
		await settle()
		state = resolved.state
		history.append(state)
		expect(screen.state == state and screen.outcome == Mission.evaluate(spec,history),"Dispatch confirms real state")
		if t == 2 and not miss.is_empty():
			expect("Промах 3: %s 0/2" % required_label in screen.dock_confirmed.text,"accepted miss is separate from preview")
		var loss := 0
		for n in state.nodes.values():
			loss += n.demand - n.served
		losses.append(loss)
		for id in flows:
			flows[id].append(state.links[id].flow)
		confirmed_turns += 1
	expect(losses == [0,0,2,2],"diagonal and cross-plans have identical loss")
	expect(flows == {"head_east":[2,0,0,0],"east_west":[2,0,0,0],"west_head":[0,0,2,0]},"two-edge transfer then reverse leg")
	if miss.is_empty():
		expect(screen.outcome.status == "won","expected plan wins")
	else:
		expect(screen.outcome.status == "lost" and "Ход 3: «%s» получил 0" % miss in screen.outcome.reason and required_label in screen.report_text.text,"terminal diagnosis names exactly the missed address")
	runs += 1

func bytes_at(path: String):
	return FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else null

func save_proof(trial: Dictionary, plan: Array, do_disk: bool) -> void:
	var progress := Save.new_progress(trial)
	var previous := {}
	var existing := {}
	for item in LIVE:
		existing[item.slot] = bytes_at(item.slot)
		var current := load_chapter(item.dir,item.manifest)
		expect(current.ok,"existing chapter still valid: "+item.dir)
		if current.ok:
			expect(not Save.restore(current.content,progress).ok,"trial checkpoint not accepted by prior chapter")
			expect(not Save.restore(trial,Save.new_progress(current.content)).ok,"prior chapter cannot open as trial")
	if do_disk:
		expect(not FileAccess.file_exists(TRIAL_SLOT),"test requires a fresh isolated trial slot")
		if FileAccess.file_exists(TRIAL_SLOT):
			return
	for commands in plan:
		var step := Save.confirm(trial,progress,commands)
		expect(step.ok,"accept valid trial checkpoint")
		if not step.ok:
			return
		progress = step.progress
		if do_disk:
			var saved := Save.save_file(trial,progress,previous,TRIAL_SLOT)
			var loaded := Save.load_file(trial,TRIAL_SLOT)
			expect(saved.ok and loaded.ok and loaded.progress == progress and loaded.state == step.state,"reload separately saved checkpoint, all commands retained")
			if not saved.ok:
				return
		previous = progress
	var end := Save.advance(trial,progress)
	expect(end.ok and end.outcome.status == "complete","one-map trial completes independently")
	if do_disk and end.ok:
		var done := Save.save_file(trial,end.progress,previous,TRIAL_SLOT)
		var reopened := Save.load_file(trial,TRIAL_SLOT)
		expect(done.ok and reopened.ok and reopened.outcome.status == "complete","separate final trial checkpoint")
	for item in LIVE:
		expect(bytes_at(item.slot) == existing[item.slot],"normal slot unchanged")

func _exercise() -> void:
	var prepared := load_chapter(PACK,"manifest.json")
	expect(prepared.ok,"candidate manifest ready")
	if not prepared.ok:
		quit(1)
		return
	var spec: Dictionary = prepared.content.specs.canals_relay_signal
	var counter: Dictionary = spec.duplicate(true)
	var switch_row := 4
	var original: Dictionary = counter.objectives[switch_row]
	expect(original.kind == "served_at" and original.node == "radio" and original.min == 2 and original.turn == 3,"pivot is exactly third-shift address")
	counter.objectives[switch_row].node = "pump"
	var comparison = counter.duplicate(true)
	comparison.objectives[switch_row].node = "radio"
	expect(spec == comparison,"counterfactual changes only one visible target, no changes to any other field")
	var priority_early := act("priority","radio",3)
	var priority_recover := act("priority","radio",1)
	var carry := [[act("buffer","west","charge")],[act("buffer","west","discharge"),act("buffer","east","charge")],
		[act("buffer","east","discharge"),act("buffer","head","charge")],[act("buffer","head","discharge")]]
	var signal_plan: Array = carry.duplicate(true)
	signal_plan[0].append(priority_early)
	signal_plan[3].append(priority_recover)
	# Current default priority is pump. The other plan moves the same energy
	# without those rank changes; changing only the customer flips the verdicts.
	var viewport := Rect2(0,0,800,600)
	root.size = Vector2i(800,600)
	var screen := Screen.instantiate()
	root.add_child(screen)
	await replay(screen,spec,signal_plan,"",viewport)
	await replay(screen,spec,carry,"radio",viewport)
	await replay(screen,counter,carry,"",viewport)
	await replay(screen,counter,signal_plan,"pump",viewport)
	var do_disk := "--isolated-slot" in OS.get_cmdline_user_args()
	if do_disk and not OS.get_environment("XDG_DATA_HOME").begins_with("/tmp/"):
		expect(false,"--isolated-slot requires separately set XDG_DATA_HOME below /tmp")
	else:
		save_proof(prepared.content,signal_plan,do_disk)
	print("Canals relay candidate: ",runs," UI plans, ",confirmed_turns," turns, 800x600, separate disk slot=",do_disk,"; errors=",failures)
	screen.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)

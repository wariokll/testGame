extends SceneTree
# Exercise source candidates in the real dispatcher; no game slots are opened.
const Grid := preload("res://core/grid_sim.gd")
const Mission := preload("res://core/mission_eval.gd")
const Save := preload("res://core/campaign_save.gd")
const Screen := preload("res://ui/dispatch.tscn")
const DATA := "res://data/canals_outage_trial/"
const VIEW := Rect2(0,0,800,600)
var failures := 0
var runs := 0
var turns := 0

func _initialize() -> void:
	call_deferred("_exercise")

func require_that(ok: bool, note: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ",note)

func read_json(path: String):
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func order(kind: String, id: String, value) -> Dictionary:
	return {"kind":kind,"id":id,"value":value}

func sw(id: String,value: bool) -> Dictionary:
	return order("switch",id,value)

func rank(id: String,value: int) -> Dictionary:
	return order("priority",id,value)

func buf(id: String,value: String) -> Dictionary:
	return order("buffer",id,value)

func settle() -> void:
	await process_frame
	await process_frame

func geometry(screen, count: int) -> void:
	var g: Control = screen.graph
	var extent := Rect2(Vector2.ZERO,g.size)
	var boxes: Dictionary = g.station_boxes(g.size)
	var caption := {}
	for op in g.paint_list(g.size):
		if op[0] == "text":
			caption[op[2]] = true
	require_that(boxes.size() == count and screen.body_scroll.get_global_rect().encloses(g.get_global_rect()),"all compact plates are visible")
	for id in boxes:
		require_that(extent.encloses(boxes[id]) and caption.has(g.labels[id]),"unclipped full caption "+id)
		for other in boxes:
			if id != other:
				require_that(not boxes[id].grow(1).intersects(boxes[other]),"overlapping plates "+id+"/"+other)
	for e in g.state.links.values():
		var route: PackedVector2Array = g.wire_route(e,boxes,g.size)
		require_that(route.size() >= 2 and route[0] == boxes[e.a].get_center() and route[-1] == boxes[e.b].get_center(),"wire endpoints "+e.id)
		for id in boxes:
			if id == e.a or id == e.b:
				continue
			var r: Rect2 = boxes[id]
			var corners := [r.position,Vector2(r.end.x,r.position.y),r.end,Vector2(r.position.x,r.end.y)]
			for k in range(1,route.size()):
				for i in range(4):
					require_that(Geometry2D.segment_intersects_segment(route[k-1],route[k],corners[i],corners[(i+1)%4]) == null,"wire crosses unrelated plate "+e.id+"/"+id)
	require_that(VIEW.encloses(screen.preview_button.get_global_rect()) and VIEW.encloses(screen.commit_button.get_global_rect()),"forecast and confirmation stay in the viewport")

func replay(screen, spec: Dictionary, turns_to_take: Array, expected: Dictionary) -> void:
	screen.configure(spec,Grid,{"positions":spec.positions})
	await settle()
	var note: String = spec.id + "/" + expected.name
	geometry(screen,spec.nodes.size())
	var graph_rect: Rect2 = screen.graph.get_global_rect()
	var confirm_rect: Rect2 = screen.commit_button.get_global_rect()
	if expected.status == "won":
		print("Episode compact %s graph=%s confirm=%s" % [spec.id,graph_rect,confirm_rect])
	if spec.id == "canals_outage_reserve":
		require_that("Плановый обрыв, ход 2" in screen.forecast.text and "Ввод щита" in screen.forecast.text and "Ввод тележки" in screen.forecast.text,note+" both future supply cuts are visible at the start")
	else:
		require_that("Рынок за контракт: ≥ 9" in screen.objective_label.text,note+" cumulative order shown from the start")
	var state := Grid.build_state(spec)
	require_that(not state.is_empty() and turns_to_take.size() == spec.horizon,note+" state and horizon")
	if state.is_empty():
		return
	var history := []
	var ledger_loss := 0
	var observed := []
	var where := []
	var transfers := []
	var total_before := 0
	for t in range(turns_to_take.size()):
		var actions: Array = turns_to_take[t]
		require_that(not actions.is_empty(),note+" blank shift")
		var before := state.duplicate(true)
		var forecast := Grid.preview(state,actions)
		var true_turn := Grid.commit(state,actions)
		require_that(forecast.ok and forecast == true_turn and state == before,note+" deterministic, pure forecast")
		if not forecast.ok:
			return
		for c in actions:
			var idx: int = screen.options.find(c)
			require_that(idx >= 0 and not screen.add.disabled,note+" action offered "+str(c))
			if idx < 0:
				return
			screen.select.select(idx)
			screen.add.pressed.emit()
		screen.preview_button.pressed.emit()
		await settle()
		require_that(screen.state == state and screen.projected == forecast and not screen.commit_button.disabled,note+" UI prediction")
		require_that(screen.graph.get_global_rect() == graph_rect and screen.commit_button.get_global_rect() == confirm_rect,note+" chart and dock keep position")
		if spec.id == "canals_outage_reserve" and t == 3:
			require_that("обрыв «Обход»" in screen.forecast.text,note+" mid-repair cut visible before commitment")
		if spec.id == "canals_outage_orders" and t == 1:
			require_that("Мельница: выработка → 2" in screen.forecast.text,note+" side supply visible before commitment")
		if t + 1 == int(expected.get("miss_turn",0)):
			require_that("Окно хода %d: %s" % [t+1,expected.miss_label] in screen.dock_summary.text and screen.dock_confirmed.text.is_empty(),note+" preview names the not-yet confirmed missed deadline")
		if t == 5 and state.nodes.has("market"):
			require_that("Рынок: %d/9 → %d" % [total_before,total_before + forecast.state.nodes.market.served] in screen.dock_total.text,note+" forecast shows cumulative total independently")
		screen.commit_button.pressed.emit()
		await settle()
		state = true_turn.state
		history.append(state)
		require_that(screen.state == state and screen.outcome == Mission.evaluate(spec,history),note+" UI commit uses the actual reducer")
		if t + 1 == int(expected.get("miss_turn",0)):
			require_that("Промах %d: %s" % [t+1,expected.miss_label] in screen.dock_confirmed.text,note+" confirmed deadline separate")
		for n in state.nodes.values():
			ledger_loss += n.demand - n.served
		if state.nodes.has("market"):
			observed.append(state.nodes.market.served)
			total_before += state.nodes.market.served
		else:
			where.append([state.nodes.bay.charge,state.nodes.mobile.charge])
			transfers.append(state.links.detour.flow)
		turns += 1
	require_that(ledger_loss == expected.loss and screen.outcome.status == expected.status,note+" final, got loss "+str(ledger_loss)+", "+str(screen.outcome))
	if expected.has("reason"):
		require_that(expected.reason in screen.outcome.reason,note+" terminal reason "+screen.outcome.reason)
	if expected.has("market"):
		require_that(observed == expected.market,note+" market trajectory "+str(observed))
	if expected.has("where"):
		require_that(where == expected.where and transfers == expected.transfers,note+" reserve path "+str(where)+" flows "+str(transfers))
	print(note," loss=",ledger_loss," outcome=",screen.outcome.status," market=",observed," reserve=",where)
	runs += 1

func check_replay_chain(prepared: Dictionary, plans: Array) -> void:
	var progress := Save.new_progress(prepared)
	for plan in plans:
		for chosen in plan:
			var node := Save.confirm(prepared,progress,chosen)
			require_that(node.ok,"episode checkpoint")
			if not node.ok:
				return
			var roundtrip = JSON.parse_string(JSON.stringify(node.progress))
			var restored := Save.restore(prepared,roundtrip)
			require_that(restored.ok and restored.state == node.state and restored.outcome == node.outcome,"standalone replay after checkpoint serialization")
			progress = node.progress
		var next := Save.advance(prepared,progress)
		require_that(next.ok,"advance only after success")
		if not next.ok:
			return
		progress = next.progress
	require_that(Save.restore(prepared,progress).outcome.status == "complete","episodic campaign ends")

func _exercise() -> void:
	var manifest = read_json(DATA+"manifest.json")
	var specs := {}
	for id in manifest.scenarios:
		specs[id] = read_json(DATA+id+".json")
	var prepared := Save.prepare(manifest,specs)
	require_that(prepared.ok and manifest.id == "canals_outage_trial_v1" and manifest.scenarios.size() == 2,"independent manifest")
	if not prepared.ok:
		quit(1)
		return
	root.size = Vector2i(800,600)
	var screen := Screen.instantiate()
	root.add_child(screen)
	var fan := rank("vent",3)
	var local := [[buf("bay","charge")],[sw("lamp_feed",false)],[buf("bay","discharge")],[fan],
		[sw("clinic_feed",false),sw("lamp_feed",true)],[sw("lamp_feed",false),sw("clinic_feed",true)]]
	var portable := [[buf("mobile","charge")],[sw("detour",true),rank("clinic",3)],[buf("mobile","discharge")],[fan],
		[rank("clinic",0)],[rank("clinic",3)]]
	var early_burn := [[buf("bay","charge")],[rank("clinic",3)],[buf("bay","discharge")],[buf("bay","idle"),fan],
		[buf("bay","discharge"),rank("clinic",0)],[rank("clinic",3)]]
	var reserve_map: Dictionary = specs.canals_outage_reserve
	await replay(screen,reserve_map,local,{"name":"local cutoff","loss":6,"status":"won",
		"where":[[3,0],[3,0],[2,0],[2,0],[1,0],[0,0]],"transfers":[0,0,0,0,0,0]})
	await replay(screen,reserve_map,portable,{"name":"portable metering","loss":6,"status":"won",
		"where":[[0,3],[0,3],[0,2],[0,2],[0,1],[0,0]],"transfers":[0,0,1,0,1,1]})
	await replay(screen,reserve_map,early_burn,{"name":"spend early to avoid blackout","loss":6,"status":"lost",
		"miss_turn":6,"miss_label":"Холодильник","reason":"Ход 6: «clinic» получил 0",
		"where":[[3,0],[3,0],[1,0],[1,0],[0,0],[0,0]],"transfers":[0,0,0,0,0,0]})
	var steady := [[rank("market",3)],[sw("archive_alt",true)],[rank("pump",4)],
		[rank("archive",5)],[rank("pump",2)],[rank("archive",0),sw("market_alt",true)]]
	var flex := [[rank("pump",0)],[sw("archive_alt",true)],[rank("pump",3),rank("archive",0)],
		[sw("market_alt",true)],[rank("archive",4),rank("pump",0)],[rank("pump",2),rank("archive",0)]]
	var miss_total := steady.duplicate(true)
	miss_total[2].append(rank("market",1))
	miss_total[4].append(rank("market",3))
	var miss_window := [[rank("market",3)],[sw("archive_alt",true)],[rank("pump",2),rank("archive",0)],
		[rank("archive",4)],[rank("pump",1)],[rank("archive",0),sw("market_alt",true)]]
	var order_map: Dictionary = specs.canals_outage_orders
	await replay(screen,order_map,steady,{"name":"bank supply early","loss":12,"status":"won","market":[2,2,1,1,1,2]})
	await replay(screen,order_map,flex,{"name":"pay back early shortage later","loss":12,"status":"won","market":[1,2,1,2,1,2]})
	await replay(screen,order_map,miss_total,{"name":"all deadlines, miss total","loss":12,"status":"lost",
		"market":[2,2,0,1,1,2],"reason":"«market» получил за контракт 8"})
	await replay(screen,order_map,miss_window,{"name":"exceed total, miss date","loss":12,"status":"lost",
		"market":[2,2,2,2,1,2],"miss_turn":3,"miss_label":"Шлюз","reason":"Ход 3: «pump» получил 1"})
	check_replay_chain(prepared.content,[local,steady])
	check_replay_chain(prepared.content,[portable,flex])
	print("Canals repair episode: ",runs," UI plans, ",turns," turns, two complete serialized routes, 800x600; errors=",failures)
	screen.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)

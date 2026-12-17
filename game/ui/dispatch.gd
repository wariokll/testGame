extends Control
## Thin shell over GRID_SCHEMA v1. Use configure() before adding this scene to
## the tree, or to start a new contract. Nothing mutates committed snapshots.
signal turn_committed(snapshot: Dictionary, commands: Array, events: Array)
signal mission_finished(status: String, reason: String)

const Diagram := preload("res://ui/grid_diagram.gd")
const Fixture := preload("res://ui/dispatch_fixture.gd")
const BG := Color("#0c171c")
const SURFACE := Color("#172a30")
const INK := Color("#edf5f2")
const DIM := Color("#b4c8c8")
const MINT := Color("#87efc3")
const GOLD := Color("#ffd199")
const BORDER := Color("#385159")

const EVALUATOR_PATH := "res://core/mission_eval.gd"
var evaluator: Script
var reducer: Script
var spec: Dictionary = {}
var presentation: Dictionary = {}
var state: Dictionary = {}
var history: Array = []
var draft: Array = []
var projected: Dictionary = {}
var outcome := {"status":"active","reason":""}
var summary := ""
var commands_locked := false
var options: Array = []
var names: Dictionary = {}

var layout: BoxContainer
var body_scroll: ScrollContainer
var dock_row: BoxContainer
var dock_heading: Label
var dock_summary: Label
var title_label: Label
var kicker: Label
var brief: Label
var turn_tag: Label
var graph_heading: Label
var graph: Control
var legend: Label
var ledger: Label
var objective_label: Label
var forecast: Label
var select: OptionButton
var add: Button
var undo: Button
var preview_button: Button
var commit_button: Button
var restart_button: Button
var plan_label: Label
var plan_items: Label
var report_title: Label
var report_text: Label

func configure(new_spec: Dictionary, new_reducer: Script, view: Dictionary = {}) -> void:
	spec = new_spec.duplicate(true)
	reducer = new_reducer
	presentation = view.duplicate(true)
	if is_node_ready():
		_reset_contract()

func _ready() -> void:
	if reducer == null:
		spec = Fixture.spec()
		reducer = Fixture
		presentation = Fixture.presentation()
	_build_ui()
	resized.connect(_fit)
	_fit()
	_reset_contract()

## Install only a validated CampaignSave result. Preview/draft state is never
## carried across contract selections or save restoration.
func restore_checkpoint(checkpoint: Dictionary) -> void:
	state = checkpoint.state.duplicate(true)
	history = checkpoint.history.duplicate(true)
	outcome = checkpoint.outcome.duplicate(true)
	draft.clear()
	projected.clear()
	summary = _result_text({"state":state,"events":checkpoint.events},outcome,_served_at_alerts(history)) if state.turn > 0 else ""
	_refresh()

func set_commands_locked(value: bool) -> void:
	if commands_locked != value:
		commands_locked = value
		_refresh()

func _fit() -> void:
	if layout != null:
		layout.vertical = size.x < 720
		dock_row.vertical = size.x < 640
		graph.custom_minimum_size.y = 213 if size.y < 650 else 248

func _reset_contract() -> void:
	evaluator = null
	if not presentation.has("evaluate") and ResourceLoader.exists(EVALUATOR_PATH, "Script"):
		evaluator = load(EVALUATOR_PATH) as Script
	names = presentation.get("labels", spec.get("labels", {})).duplicate(true)
	for key in ["nodes","links"]:
		var rows = spec.get(key,[])
		if typeof(rows) != TYPE_ARRAY:
			continue
		for row in rows:
			if typeof(row) != TYPE_DICTIONARY or not row.has("id"):
				continue
			if not names.has(row.id):
				names[row.id] = row.get("label",row.get("name",row.id))
	state = reducer.build_state(spec)
	history.clear()
	draft.clear()
	projected.clear()
	summary = ""
	outcome = {"status":"active","reason":""}
	if state.is_empty():
		outcome = {"status":"lost","reason":"Сценарий не принят: описание сети не прошло проверку."}
	elif not presentation.has("evaluate"):
		outcome = _evaluate([])
	_refresh()

func _box(fill: Color, stroke: Color, pad := 0, radius := 6) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = stroke
	s.set_border_width_all(1)
	s.set_corner_radius_all(radius)
	for side in [SIDE_TOP,SIDE_BOTTOM,SIDE_LEFT,SIDE_RIGHT]:
		s.set_content_margin(side,pad)
	return s

func _label(parent: Control, txt: String, points: int, color: Color, wrap := false) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size",points)
	l.add_theme_color_override("font_color",color)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l

func _v(parent: Control, separation: int) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation",separation)
	parent.add_child(col)
	return col

func _panel(parent: Control) -> VBoxContainer:
	var shell := PanelContainer.new()
	shell.add_theme_stylebox_override("panel",_box(SURFACE,BORDER,16))
	shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(shell)
	return _v(shell,8)

func _button(parent: Control, caption: String, handler: Callable, strong := false) -> Button:
	var btn := Button.new()
	btn.text = caption
	btn.custom_minimum_size.y = 34
	btn.add_theme_stylebox_override("normal",_box(MINT if strong else Color("#223a40"),MINT if strong else BORDER,5))
	btn.add_theme_stylebox_override("hover",_box(Color("#bef7da") if strong else Color("#2c4c51"),MINT,5))
	btn.add_theme_stylebox_override("pressed",_box(Color("#67cbaa") if strong else Color("#395e5b"),MINT,5))
	btn.add_theme_stylebox_override("disabled",_box(Color("#243239"),Color("#3b484c"),5))
	var focus_style := _box(Color.TRANSPARENT,GOLD,0)
	focus_style.set_border_width_all(2)
	btn.add_theme_stylebox_override("focus",focus_style)
	for key in ["font_color","font_hover_color","font_pressed_color","font_focus_color"]:
		btn.add_theme_color_override(key,BG if strong else INK)
	btn.add_theme_color_override("font_disabled_color",Color("#93a6aa"))
	btn.add_theme_font_size_override("font_size",15)
	btn.pressed.connect(handler)
	parent.add_child(btn)
	return btn

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = BG
	add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shell := _v(self,0)
	shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	body_scroll = ScrollContainer.new()
	body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# Keep column widths while changing report text or opening the ledger.
	body_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	body_scroll.follow_focus = true
	shell.add_child(body_scroll)
	var edge := MarginContainer.new()
	edge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_scroll.add_child(edge)
	for key in ["margin_left","margin_right","margin_top","margin_bottom"]:
		edge.add_theme_constant_override(key,12)
	var page := _v(edge,6)
	var brand := HBoxContainer.new()
	page.add_child(brand)
	var wordmark := _label(brand,"К О Н Т У Р",21,MINT)
	wordmark.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	turn_tag = _label(brand,"",15,GOLD)
	kicker = _label(page,"",12,DIM)
	title_label = _label(page,"",26,INK,true)
	brief = _label(page,"",14,DIM,true)

	layout = BoxContainer.new()
	layout.add_theme_constant_override("separation",12)
	page.add_child(layout)
	var left := _v(layout,10)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.8
	var map_card := _panel(left)
	graph_heading = _label(map_card,"",14,MINT)
	# At narrow widths only the schematic scrolls sideways. Its labels keep
	# their physical size; the command console still fits below the map.
	var pan := ScrollContainer.new()
	pan.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	map_card.add_child(pan)
	graph = Diagram.new()
	graph.custom_minimum_size = Vector2(376,213)
	graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pan.add_child(graph)
	legend = _label(map_card,"Стрелка: поток · ×: нет ёмкости · рычаг: выключено · △: недопоставка. На линии: занято / ёмкость. Б: заряд / запас. Остров может питаться от резерва.",13,DIM,true)
	var details := _button(map_card,"Ведомость узлов и связей",_toggle_ledger)
	details.alignment = HORIZONTAL_ALIGNMENT_LEFT
	ledger = _label(map_card,"",14,INK,true)
	ledger.hide()

	var right := _panel(layout)
	right.custom_minimum_size.x = 244
	_label(right,"ПУЛЬТ ДИСПЕТЧЕРА",13,MINT)
	plan_label = _label(right,"",18,INK,true)
	select = OptionButton.new()
	select.fit_to_longest_item = false
	select.clip_text = true
	select.custom_minimum_size.y = 33
	right.add_child(select)
	var row := HBoxContainer.new()
	right.add_child(row)
	add = _button(row,"Добавить",_add_selected)
	undo = _button(row,"Отменить",undo_last)
	for btn in [add,undo]:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(HSeparator.new())
	_label(right,"ОПУБЛИКОВАННЫЕ СОБЫТИЯ",12,GOLD)
	forecast = _label(right,"",14,INK,true)
	plan_items = _label(right,"",14,DIM,true)
	objective_label = _label(right,"",14,DIM,true)
	right.add_child(HSeparator.new())
	report_title = _label(right,"",14,GOLD)
	report_text = _label(right,"",15,INK,true)
	restart_button = _button(right,"Начать контракт заново",_restart_local)

	# Sibling of the scroller: the player can read the immediate forecast and
	# accept from any scroll position, while the full report stays in the body.
	var dock := PanelContainer.new()
	dock.add_theme_stylebox_override("panel",_box(SURFACE,BORDER,9,0))
	shell.add_child(dock)
	dock_row = BoxContainer.new()
	dock_row.add_theme_constant_override("separation",10)
	dock.add_child(dock_row)
	var immediate := _v(dock_row,2)
	immediate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock_heading = _label(immediate,"",12,GOLD)
	dock_heading.clip_text = true
	dock_heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	dock_summary = _label(immediate,"",13,INK,true)
	dock_summary.max_lines_visible = 2
	dock_summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	dock_summary.custom_minimum_size.y = 41
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dock_row.add_child(buttons)
	preview_button = _button(buttons,"Предпросмотр",preview_turn)
	commit_button = _button(buttons,"Подтвердить ход",confirm_turn,true)

func _restart_local() -> void:
	if not commands_locked and not presentation.get("external_restart",false):
		_reset_contract()

func _toggle_ledger() -> void:
	ledger.visible = not ledger.visible

func _name(id) -> String:
	return str(names.get(id,id))

func _cmd(c: Dictionary) -> String:
	match c.kind:
		"switch":
			return "%s: %s" % [_name(c.id),"включить" if c.value else "отключить"]
		"priority":
			return "%s: приоритет %d" % [_name(c.id),c.value]
		"buffer":
			return "%s: %s" % [_name(c.id),{"charge":"заряжать","idle":"хранить","discharge":"отдавать"}.get(c.value,c.value)]
	return str(c)

func _add_selected() -> void:
	if select.selected >= 0 and select.selected < options.size():
		queue_command(options[select.selected])

## Player and harness enter by the same endpoint. An edit invalidates approval.
func queue_command(command: Dictionary) -> bool:
	if commands_locked:
		return false
	var canonical := command.duplicate(true)
	# JSON decodes integers as floats. Match GRID_SCHEMA semantics without
	# accepting a fractional/boolean/string priority as an existing option.
	if canonical.get("kind") == "priority" and typeof(canonical.get("value")) == TYPE_FLOAT:
		if canonical.value < 0 or canonical.value > 1000000 or canonical.value != floor(canonical.value):
			return false
		canonical.value = int(canonical.value)
	if outcome.status != "active" or draft.size() >= 2 or not options.has(canonical):
		return false
	draft.append(canonical)
	projected.clear()
	summary = ""
	_refresh()
	return true

func undo_last() -> void:
	if not commands_locked and not draft.is_empty() and outcome.status == "active":
		draft.pop_back()
		projected.clear()
		summary = ""
		_refresh()

func preview_turn() -> void:
	if commands_locked or state.is_empty() or outcome.status != "active":
		return
	projected = reducer.preview(state,draft)
	summary = ""
	_refresh()

func confirm_turn() -> void:
	if commands_locked or not projected.get("ok",false) or outcome.status != "active":
		return
	var actual: Dictionary = reducer.commit(state,draft)
	if not actual.get("ok",false) or actual != projected:
		projected.clear()
		summary = "Ход не принят: результат расчёта не совпал с предпросмотром."
		_refresh()
		return
	var commands := draft.duplicate(true)
	state = actual.state
	history.append(state.duplicate(true))
	outcome = _evaluate(history)
	summary = _result_text(actual,outcome,_served_at_alerts(history))
	draft.clear()
	projected.clear()
	_refresh()
	turn_committed.emit(state.duplicate(true),commands,actual.events.duplicate(true))
	if outcome.status in ["won","lost"]:
		mission_finished.emit(outcome.status,outcome.reason)

func _make_options() -> Array:
	if presentation.has("commands"):
		return presentation.commands.duplicate(true)
	var arr := []
	var priorities := [0,1,2,3]
	var future_demand := {}
	for event in state.get("timeline",[]):
		if event.kind == "demand" and event.value > 0:
			future_demand[event.id] = true
	for node in state.get("nodes",{}).values():
		for v in [node.priority, mini(1000000, node.priority + 1)]:
			if not priorities.has(v):
				priorities.append(v)
	priorities.sort()
	for id in state.get("links",{}):
		var on: bool = state.links[id].open
		arr.append({"kind":"switch","id":id,"value":not on})
	for id in state.get("nodes",{}):
		var n: Dictionary = state.nodes[id]
		if n.demand > 0 or n.buffer_capacity > 0 or future_demand.has(n.id):
			for priority in priorities:
				if priority != n.priority:
					arr.append({"kind":"priority","id":id,"value":priority})
		if n.buffer_capacity > 0:
			for mode in ["charge","idle","discharge"]:
				if mode != n.mode:
					arr.append({"kind":"buffer","id":id,"value":mode})
	return arr

func _evaluate(trail: Array) -> Dictionary:
	if presentation.has("evaluate"):
		return presentation.evaluate.call(trail.duplicate(true))
	if evaluator != null:
		return evaluator.evaluate(spec, trail)
	return {"status":"lost","reason":"Проверка целей контракта недоступна."}

## Only an exact served_at checkpoint in an observed snapshot can be
## called missed here. This neither scores the mission nor guesses at plans
## for future turns / aggregate thresholds.
func _served_at_alerts(trail: Array) -> PackedStringArray:
	var alerts := PackedStringArray()
	var goals = spec.get("objectives",[])
	if typeof(goals) != TYPE_ARRAY:
		return alerts
	for goal in goals:
		if typeof(goal) != TYPE_DICTIONARY or goal.get("kind") != "served_at":
			continue
		for snapshot in trail:
			if snapshot.turn == int(goal.get("turn",0)) and snapshot.turn > 0 and snapshot.nodes.has(goal.get("node","")):
				var count: int = snapshot.nodes[goal.node].served
				var required := int(goal.get("min",0))
				if count < required:
					alerts.append("Окно хода %d: %s, %d из %d ед. Подача позже не засчитывается в это окно." % [snapshot.turn,_name(goal.node),count,required])
				break
	return alerts

func _result_text(result: Dictionary, verdict: Dictionary, windows := PackedStringArray()) -> String:
	var lines := []
	if verdict.status != "active":
		var reason: String = verdict.reason
		for id in names:
			reason = reason.replace("«%s»" % id, "«%s»" % _name(id))
		lines.append(reason)
	else:
		lines.append_array(windows)
	# Lead with the outcome, not the allocator's chronological trace. Node/line
	# details remain available in the ledger even on a long dispatch.
	var fully_served := 0
	for event in result.events:
		if event.kind == "shortage":
			if not event.has("cause"):
				lines.append(event.message)
				continue
			var cause := ""
			match event.cause:
				"supply": cause = "не осталось доступной энергии"
				"outage": cause = "обрыв связи «%s»" % _name(event.link)
				"switch": cause = "связь «%s» разомкнута" % _name(event.link)
				"capacity": cause = "ёмкость связи «%s» исчерпана" % _name(event.link)
				_: cause = event.message
			lines.append("%s: получено %d/%d; %s." % [_name(event.id),event.served,event.demand,cause])
	for n in result.state.nodes.values():
		if n.demand>0 and n.served == n.demand:
			fully_served += 1
	if fully_served > 0:
		lines.append("Полное питание в этом ходе: %d служб." % fully_served)
	for event in result.events:
		if event.kind == "charge":
			lines.append("%s: заряд +%d, запас %d/%d." % [_name(event.id),event.amount,event.charge,event.capacity])
		elif event.kind == "discharge":
			lines.append("%s: из резерва в узел «%s» подано %d ед." % [_name(event.id),_name(event.to),event.amount])
	return "\n".join(lines) if not lines.is_empty() else "Ход %d: поставок службам нет." % result.state.turn

func _next_event() -> String:
	var next := int(state.get("turn",0)) + 1
	var immediate := PackedStringArray()
	var outages := PackedStringArray()
	var outage_turn := 0
	var horizon := int(spec.get("horizon",0))
	for ev in state.get("timeline",[]):
		var scheduled := int(ev.turn)
		var is_outage: bool = ev.kind == "capacity" and ev.value == 0
		if scheduled == next:
			if is_outage:
				immediate.append("обрыв «%s»" % _name(ev.id))
			else:
				var field: String = {"supply":"выработка","demand":"спрос","capacity":"ёмкость связи"}.get(ev.kind,str(ev.kind))
				immediate.append("%s: %s → %s" % [_name(ev.id),field,ev.value])
		elif scheduled > next and is_outage and (horizon == 0 or scheduled <= horizon):
			if outage_turn == 0 or scheduled < outage_turn:
				outage_turn = scheduled
				outages.clear()
			if scheduled == outage_turn:
				outages.append("«%s»" % _name(ev.id))
	var text := ""
	if not immediate.is_empty():
		text = "Ход %d: %s." % [next,"; ".join(immediate)]
	if not outages.is_empty():
		if not text.is_empty():
			text += "\n"
		text += "Плановый обрыв, ход %d: %s." % [outage_turn,", ".join(outages)]
	return text if not text.is_empty() else "Ход %d: новых событий нет." % next

func _objectives_text() -> String:
	var lines := []
	var goals = spec.get("objectives",[])
	if typeof(goals) != TYPE_ARRAY:
		return ""
	for o in goals:
		if typeof(o) != TYPE_DICTIONARY or not o.has("kind"):
			continue
		match o.kind:
			"served_at": lines.append("Ход %d: %s ≥ %d ед." % [o.get("turn",0),_name(o.get("node","?")),o.get("min",0)])
			"served_total": lines.append("%s за контракт: ≥ %d ед." % [_name(o.get("node","?")),o.get("min",0)])
			"unserved_total": lines.append("Нехватка за контракт: ≤ %d ед." % o.get("max",0))
	return "\n".join(lines)

func _refresh() -> void:
	var turn := int(state.get("turn",0))
	var projected_ok: bool = projected.get("ok",false)
	var terminal: bool = outcome.status != "active"
	var frozen := terminal or commands_locked
	var shown: Dictionary = projected.state if projected_ok else state
	kicker.text = presentation.get("eyebrow","ДИСПЕТЧЕРСКАЯ   /   КОНТРАКТ")
	title_label.text = presentation.get("title",spec.get("title","Район без названия"))
	brief.text = presentation.get("brief",spec.get("briefing",""))
	var limit := int(spec.get("horizon",0))
	turn_tag.text = "ХОД   %02d" % turn + ("  /  %02d" % limit if limit > 0 else "")
	graph_heading.text = "ПРОГНОЗ   /   ХОД %02d" % shown.turn if projected_ok else "СХЕМА   /   ПОДТВЕРЖДЕНО"
	graph.display(shown,names,presentation.get("positions",{}),projected_ok,spec)
	var details := []
	for n in shown.get("nodes",{}).values():
		var energy := "выработка %d" % n.supply if n.supply>0 else "транзит"
		if n.demand>0:
			energy = "питание %d/%d; приоритет %d" % [n.served,n.demand,n.priority]
		if n.buffer_capacity>0:
			energy += "; резерв %d/%d, %s" % [n.charge,n.buffer_capacity,{"charge":"заряд","idle":"хранение","discharge":"отдача"}.get(n.mode,n.mode)]
		details.append("%s: %s, %s." % [_name(n.id),"в сети" if graph.reachable.has(n.id) else "остров",energy])
	for e in shown.get("links",{}).values():
		var status := "разомкнута" if not e.open else ("обрыв" if e.capacity<=0 else "замкнута")
		var src = e.a if e.flow >= 0 else e.b
		var dst = e.b if e.flow >= 0 else e.a
		details.append("%s (%s %s %s): %s; занято %d/%d." % [_name(e.id),_name(src),"→" if e.flow != 0 else "↔",_name(dst),status,e.get("used",absi(e.flow)),e.capacity])
	ledger.text = "\n".join(PackedStringArray(details))
	forecast.text = "Контракт завершён." if terminal else _next_event()
	objective_label.text = _objectives_text()
	objective_label.visible = not objective_label.text.is_empty()
	plan_label.text = "План хода   %d / 2" % draft.size()
	var old_selected := select.selected
	select.clear()
	options = _make_options()
	for c in options:
		select.add_item(_cmd(c))
	if not options.is_empty():
		select.select(clampi(old_selected,0,options.size()-1))
		select.tooltip_text = "Выберите действие и нажмите «Добавить»."
	select.disabled = frozen or draft.size()>=2 or options.is_empty()
	add.disabled = select.disabled
	undo.disabled = frozen or draft.is_empty()
	var descriptions := []
	for i in draft.size():
		descriptions.append("%d. %s" % [i+1,_cmd(draft[i])])
	plan_items.text = "Без действий: оставить настройки сети." if descriptions.is_empty() else "\n".join(PackedStringArray(descriptions))
	preview_button.disabled = frozen
	commit_button.disabled = frozen or not projected_ok
	restart_button.visible = terminal and not state.is_empty() and not presentation.get("external_restart",false)
	if terminal:
		report_title.text = "КОНТРАКТ ВЫПОЛНЕН" if outcome.status == "won" else "КОНТРАКТ НЕ ВЫПОЛНЕН"
		report_text.text = outcome.reason if summary.is_empty() else summary
	elif projected_ok:
		var candidate := history.duplicate()
		candidate.append(projected.state)
		var verdict := _evaluate(candidate)
		var alerts := _served_at_alerts(candidate)
		report_title.text = {"active":"ПРОГНОЗ","won":"ПРОГНОЗ: ПОБЕДА","lost":"ПРОГНОЗ: ПОРАЖЕНИЕ"}[verdict.status]
		if verdict.status == "active" and not alerts.is_empty():
			report_title.text = "ПРОГНОЗ: ПРОПУСК ОКНА"
		report_text.text = _result_text(projected,verdict,alerts)
	elif not projected.is_empty():
		report_title.text = "ПЛАН НЕ ПРИНЯТ"
		report_text.text = str(projected.error)
	elif not summary.is_empty():
		report_title.text = "ИТОГ   /   ХОД %02d" % turn
		report_text.text = summary
	else:
		report_title.text = "ОЖИДАНИЕ ПЛАНА"
		var alerts := _served_at_alerts(history)
		report_text.text = "Предпросмотр покажет последствия. Ход начнётся только после подтверждения." if alerts.is_empty() else "\n".join(alerts)
	dock_heading.text = report_title.text
	dock_summary.text = report_text.text.get_slice("\n",0)
	dock_summary.tooltip_text = report_text.text

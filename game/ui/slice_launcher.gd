extends Control
## Public entry point: saved campaign route and independent diagnostics.

const Screen := preload("res://ui/dispatch.tscn")
const NightShift := preload("res://art/night_shift.gd")
const CatalogSigns := preload("res://art/catalog_signs.gd")
const CORE_PATH := "res://core/grid_sim.gd"
const MISSION_PATH := "res://core/mission_eval.gd"
const CAMPAIGN_MODEL_PATH := "res://core/campaign_save.gd"
const DEPOT := "depot_v1"
const RELIEF := "depot_relief_v1"
const CANALS := "canals_v1"
const RELAY := "canals_relay_trial_v1"
const OUTAGE := "canals_outage_trial_v1"
# Insert new descriptors after their prerequisite for catalog order.
# Later chapters amend the route, not a deployed manifest or its save hash.
const CHAPTERS := {
	DEPOT: {"name":"Депо", "directory":"res://data/campaign", "manifest":"depot.json",
		"slot":"user://contour_campaign.json", "after":"", "count":4, "finish":"Депо завершено"},
	RELIEF: {"name":"Дежурная бригада", "directory":"res://data/depot_relief", "manifest":"manifest.json",
		"slot":"user://contour_depot_relief.json", "after":DEPOT, "count":3, "finish":"Задания бригады выполнены"},
	CANALS: {"name":"Каналы", "directory":"res://data/canals_trial", "manifest":"manifest.json",
		"slot":"user://contour_canals.json", "after":RELIEF, "count":1, "finish":"Контракт в Каналах выполнен"},
	RELAY: {"name":"Три створки", "directory":"res://data/canals_relay_trial", "manifest":"manifest.json",
		"slot":"user://contour_canals_relay_trial.json", "after":CANALS, "count":1, "finish":"Сигнал доставлен в срок"},
	OUTAGE: {"name":"Ремонтный рейс", "directory":"res://data/canals_outage_trial", "manifest":"manifest.json",
		"slot":"user://contour_canals_outage_trial.json", "after":RELAY, "count":2, "finish":"Ремонтный рейс завершён"},
}
const STATUS := "Диагностический прототип, не часовой срез"
const CATALOG := [
	{"id":"reserve_a","family":"Депо · Запас на одну смену","variant":"A"},
	{"id":"reserve_b","family":"Депо · Запас на одну смену","variant":"B"},
	{"id":"priority_a","family":"Депо · Очередь на подачу","variant":"A"},
	{"id":"priority_b","family":"Депо · Очередь на подачу","variant":"B"},
	{"id":"isolation_a","family":"Депо · Две бригады","variant":"A"},
	{"id":"isolation_b","family":"Депо · Две бригады","variant":"B"},
]
const BG := NightShift.BG
const SURFACE := NightShift.SURFACE
const INK := NightShift.INK
const DIM := NightShift.DIM
const MINT := NightShift.MINT
const GOLD := NightShift.GOLD
const BORDER := NightShift.BORDER

# Default path is intentionally fixed in the release scene; tests can supply a
# temporary directory without editing installed contracts.
var contract_directory := "res://data/scenarios"
var contract_buttons := {}
var menu: ScrollContainer
var cards: GridContainer
var menu_error: Label
var mission: VBoxContainer
var mission_tag: Label
var back_button: Button
var repeat_button: Button
var dispatch: Control
var active_contract_id := ""
var grid_model: Script
var mission_model: Script
var campaign_model: Script
var campaign_content: Dictionary = {}
var checkpoint: Dictionary = {}
var pending_checkpoint: Dictionary = {}
var pending_action := ""
var campaign_mode := false
var campaign_fault := ""
var session_stale := false
var campaign_warning := ""
# Tests may override paths before _ready. Production paths remain explicit
# in the descriptor and never come from save bytes.
var chapter_slot_overrides := {}
var chapter_directory_overrides := {}
var campaign_save_path: String:
	get: return _slot(DEPOT)
	set(value): chapter_slot_overrides[DEPOT] = value
var relief_save_path: String:
	get: return _slot(RELIEF)
	set(value): chapter_slot_overrides[RELIEF] = value
var relief_directory: String:
	get: return _directory(RELIEF)
	set(value): chapter_directory_overrides[RELIEF] = value
var canals_save_path: String:
	get: return _slot(CANALS)
	set(value): chapter_slot_overrides[CANALS] = value
var canals_directory: String:
	get: return _directory(CANALS)
	set(value): chapter_directory_overrides[CANALS] = value
var active_chapter := DEPOT
var chapter_cache := {}
var chapter_entries := {}
var catalog_focus_chapter := DEPOT
var reveal_ticket := 0
var relief_entry: Button
var relief_status: Label
var canals_entry: Button
var canals_status: Label
var next_chapter: Button
var bridge_status: Label
var finish_title: Label
var finish_eyebrow: Label
var campaign_entry: Button
var campaign_status: Label
var campaign_advance: Button
var campaign_reset: Button
var campaign_retry: Button
var campaign_reload: Button
var campaign_notice: PanelContainer
var campaign_notice_text: Label
var campaign_finish: PanelContainer
var campaign_finish_text: Label

func _ready() -> void:
	var bg := NightShift.backdrop()
	add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_build_menu()
	_build_mission()
	resized.connect(_fit)
	_fit()
	_refresh_catalog()
	_refresh_campaign_entry()
	if not _load_models():
		_show_error("Модель сети или проверка целей не найдена. Проверьте полноту сборки.")
	else:
		_focus_chapter(catalog_focus_chapter)

func _fit() -> void:
	cards.columns = 2 if size.x >= 680 else 1

func _label(parent: Control, content: String, points: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = content
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size",points)
	label.add_theme_color_override("font_color",tint)
	parent.add_child(label)
	return label

func _panel(parent: Control, fill: Color, stroke: Color, padding := 16) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",NightShift.face(fill,stroke,padding))
	parent.add_child(panel)
	return panel

func _column(parent: Control, sep: int) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation",sep)
	parent.add_child(col)
	return col

func _button(parent: Control, caption: String, cb: Callable, strong := false) -> Button:
	var btn := Button.new()
	btn.text = caption
	btn.custom_minimum_size.y = 42
	NightShift.button(btn,strong,8)
	btn.pressed.connect(cb)
	parent.add_child(btn)
	return btn

func _build_menu() -> void:
	menu = ScrollContainer.new()
	menu.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	menu.follow_focus = true
	add_child(menu)
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var frame := MarginContainer.new()
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["top","bottom","left","right"]:
		frame.add_theme_constant_override("margin_"+side,24)
	menu.add_child(frame)
	NightShift.center_menu(frame,self)
	var col := _column(frame,14)
	var banner := _panel(col,SURFACE,BORDER,20)
	NightShift.frame(banner,"banner")
	var lead := _column(banner,9)
	_label(lead,"К О Н Т У Р     /     Д Е П О",15,MINT)
	_label(lead,"Диспетчерская",33,INK)
	_label(lead,"Учебный прототип. Длительность прохождения не измерена.",15,GOLD)
	for i in range(CHAPTERS.size()):
		var id: String = CHAPTERS.keys()[i]
		var chapter: Dictionary = CHAPTERS[id]
		var plate := _panel(col,SURFACE,BORDER,16)
		var card := _column(plate,8)
		var eyebrow := _label(card,"ГЛАВА %02d  /  КОНТРАКТОВ: %02d" % [i+1,chapter.count],13,MINT)
		var title := _label(card,chapter.name,24,INK)
		CatalogSigns.attach(plate,id,eyebrow,title)
		if id == DEPOT:
			_label(card,"Следующий контракт открывается после победы. Игра сохраняет только подтверждённые ходы.",15,DIM)
		var status := _label(card,"",15,INK if id==DEPOT else DIM)
		var button := _button(card,"Начать главу «%s»" % chapter.name,_enter_campaign.bind(id),true)
		chapter_entries[id] = {"button":button,"status":status}
		if id == DEPOT:
			_button(card,"К диагностическим картам",_focus_diagnostics)
	campaign_entry = chapter_entries[DEPOT].button
	campaign_status = chapter_entries[DEPOT].status
	relief_entry = chapter_entries[RELIEF].button
	relief_status = chapter_entries[RELIEF].status
	canals_entry = chapter_entries[CANALS].button
	canals_status = chapter_entries[CANALS].status

	_label(col,"ДИАГНОСТИКА  /  06 НЕЗАВИСИМЫХ КОНТРАКТОВ",13,MINT)
	_label(col,"Выберите отдельную карту для проверки сети. Диагностика не сохраняет прогресс и не меняет кампанию.",15,DIM)
	menu_error = _label(_panel(col,Color("#332a25"),GOLD),"",15,INK)
	menu_error.get_parent().hide()
	cards = GridContainer.new()
	cards.add_theme_constant_override("h_separation",10)
	cards.add_theme_constant_override("v_separation",10)
	col.add_child(cards)
	for entry in CATALOG:
		var panel := _panel(cards,SURFACE,BORDER,12)
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var card := _column(panel,6)
		_label(card,"ВАРИАНТ  %s" % entry.variant,12,MINT)
		var title := _label(card,entry.family,19,INK)
		var btn := _button(card,"Открыть вариант %s" % entry.variant,_open_contract.bind(entry.id))
		btn.tooltip_text = "%s — вариант %s" % [entry.family,entry.variant]
		contract_buttons[entry.id] = {"title":title,"button":btn,"entry":entry}

func _focus_diagnostics() -> void:
	_focus_catalog_control(contract_buttons[CATALOG[0].id].button)

func _build_mission() -> void:
	mission = VBoxContainer.new()
	mission.add_theme_constant_override("separation",0)
	add_child(mission)
	mission.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bar := _panel(mission,BG,BORDER,9)
	# Keep the 42px buttons while freeing four pixels for the compact map.
	var bar_style := bar.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	bar_style.set_content_margin(SIDE_TOP,7)
	bar_style.set_content_margin(SIDE_BOTTOM,7)
	bar.add_theme_stylebox_override("panel",bar_style)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation",7)
	bar.add_child(actions)
	back_button = _button(actions,"К списку",_return_to_menu)
	back_button.tooltip_text = "Завершить текущую попытку и вернуться к каталогу."
	repeat_button = _button(actions,"Повторить",_repeat)
	repeat_button.tooltip_text = "Начать этот же контракт с нуля."
	campaign_advance = _button(actions,"Следующий контракт",_advance_campaign,true)
	campaign_reset = _button(actions,"Повторить с начала",_reset_campaign_contract)
	campaign_reset.tooltip_text = "Заново начать этот контракт. Победы на предыдущих картах сохранятся."
	campaign_advance.hide()
	campaign_reset.hide()
	mission_tag = _label(actions,"",13,DIM)
	mission_tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mission_tag.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	campaign_notice = _panel(mission,Color("#332a25"),GOLD,12)
	var notice := _column(campaign_notice,7)
	campaign_notice_text = _label(notice,"",15,INK)
	campaign_retry = _button(notice,"Повторить запись",_write_campaign_checkpoint,true)
	campaign_reload = _button(notice,"Загрузить последнюю точку",_reload_campaign_checkpoint,true)
	campaign_notice.hide()
	campaign_finish = _panel(mission,SURFACE,BORDER,24)
	var finish := _column(campaign_finish,10)
	finish_eyebrow = _label(finish,"",13,MINT)
	finish_title = _label(finish,"",28,INK)
	campaign_finish_text = _label(finish,"",16,INK)
	next_chapter = _button(finish,"К следующей главе",_follow_next_chapter,true)
	bridge_status = _label(finish,"",15,GOLD)
	campaign_finish.hide()
	mission.hide()

func _load_models() -> bool:
	if grid_model == null and ResourceLoader.exists(CORE_PATH,"Script"):
		grid_model = load(CORE_PATH) as Script
	if mission_model == null and ResourceLoader.exists(MISSION_PATH,"Script"):
		mission_model = load(MISSION_PATH) as Script
	return grid_model != null and grid_model.can_instantiate() and mission_model != null and mission_model.can_instantiate()

func _read_json(path: String) -> Dictionary:
	var filename := path.get_file()
	if not FileAccess.file_exists(path):
		return {"error":"файл %s не найден." % filename}
	var handle := FileAccess.open(path,FileAccess.READ)
	if handle == null:
		return {"error":"не удалось прочитать %s." % filename}
	var json := JSON.new()
	if json.parse(handle.get_as_text()) != OK:
		return {"error":"некорректный JSON в %s, строка %d." % [filename,json.get_error_line()]}
	if typeof(json.data) != TYPE_DICTIONARY:
		return {"error":"%s должен содержать объект JSON." % filename}
	return {"data":json.data,"error":""}

func _read_contract(contract_id: String, directory := "") -> Dictionary:
	if directory.is_empty():
		directory = contract_directory
	var read := _read_json(directory.path_join(contract_id+".json"))
	if not read.error.is_empty():
		return read
	var spec: Dictionary = read.data
	if spec.get("id","") != contract_id:
		return {"error":"ID сценария не совпадает с именем файла %s.json." % contract_id}
	if typeof(spec.get("title")) != TYPE_STRING or spec.title.strip_edges().is_empty() or typeof(spec.get("briefing","")) != TYPE_STRING or typeof(spec.get("labels",{})) != TYPE_DICTIONARY:
		return {"error":"название или описание контракта повреждено."}
	return {"spec":spec,"error":""}

func _refresh_catalog() -> void:
	for id in contract_buttons:
		var rec: Dictionary = contract_buttons[id]
		var result := _read_contract(id)
		rec.title.text = result.spec.title if result.error.is_empty() else rec.entry.family
		rec.button.text = ("Открыть вариант %s" if result.error.is_empty() else "Ошибка файла · %s") % rec.entry.variant
		rec.button.tooltip_text = "%s — вариант %s" % [rec.title.text,rec.entry.variant]
		rec.button.accessibility_name = "%s: %s" % [rec.title.text,rec.button.text]

func _show_error(reason: String) -> void:
	menu_error.text = reason
	menu_error.get_parent().visible = not reason.is_empty()
	if not reason.is_empty():
		menu.ensure_control_visible.call_deferred(menu_error)

func _open_contract(contract_id: String) -> void:
	if dispatch != null or campaign_mode or not contract_buttons.has(contract_id):
		return
	var rec: Dictionary = contract_buttons[contract_id]
	var read := _read_contract(contract_id)
	var err: String = read.error
	if err.is_empty() and not _load_models():
		err = "модель сети или проверка целей не найдена; запустить контракт нельзя."
	if err.is_empty() and grid_model.build_state(read.spec).is_empty():
		err = "описание сети не соответствует схеме Grid 1."
	if err.is_empty():
		var grade: Dictionary = mission_model.evaluate(read.spec,[])
		if grade.status != "active":
			err = grade.reason
	if not err.is_empty():
		_show_error("%s / вариант %s: %s" % [rec.title.text,rec.entry.variant,err])
		_refresh_catalog()
		return
	_show_error("")
	_show_dispatch(read.spec,{"eyebrow":"КОНТРАКТ   /   ВАРИАНТ %s" % rec.entry.variant})
	mission_tag.text = STATUS
	repeat_button.show()
	back_button.disabled = false
	back_button.text = "К списку"
	back_button.tooltip_text = "Завершить текущую попытку и вернуться к каталогу."
	back_button.grab_focus()

func _show_dispatch(spec: Dictionary, view: Dictionary) -> void:
	active_contract_id = spec.id
	menu.hide()
	mission.show()
	dispatch = Screen.instantiate()
	dispatch.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dispatch.configure(spec,grid_model,view)
	mission.add_child(dispatch)

func _close_dispatch() -> void:
	if dispatch != null:
		mission.remove_child(dispatch)
		dispatch.queue_free()
		dispatch = null
	active_contract_id = ""
	mission.hide()

func _return_to_menu() -> void:
	if not pending_checkpoint.is_empty():
		return
	var old := active_contract_id
	_close_dispatch()
	campaign_finish.hide()
	campaign_notice.hide()
	campaign_advance.hide()
	campaign_reset.hide()
	menu.show()
	if campaign_mode:
		campaign_mode = false
		campaign_fault = ""
		session_stale = false
		campaign_warning = ""
		checkpoint = {}
		var was := active_chapter
		active_chapter = DEPOT
		_refresh_campaign_entry()
		_focus_chapter(was if not chapter_entries[was].button.disabled else catalog_focus_chapter)
	elif contract_buttons.has(old):
		_focus_catalog_control(contract_buttons[old].button)

func _repeat() -> void:
	if campaign_mode:
		return
	var id := active_contract_id
	_return_to_menu()
	_open_contract(id)

func _slot(id: String) -> String:
	return chapter_slot_overrides.get(id,CHAPTERS[id].slot)

func _directory(id: String) -> String:
	return chapter_directory_overrides.get(id,CHAPTERS[id].directory)

func _successor(id: String) -> String:
	for which in CHAPTERS:
		if CHAPTERS[which].after == id:
			return which
	return ""

func _valid_content_id(id) -> bool:
	if typeof(id)!=TYPE_STRING or id.is_empty() or id.length()>96:
		return false
	for ch in id:
		if not "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-".contains(ch):
			return false
	return true

func _prepare_chapter(id: String) -> Dictionary:
	if chapter_cache.has(id):
		return {"ok":true,"content":chapter_cache[id]}
	if not CHAPTERS.has(id) or not _load_models():
		return {"ok":false,"error":"Неизвестная глава или отсутствует модель сети."}
	if campaign_model == null and ResourceLoader.exists(CAMPAIGN_MODEL_PATH,"Script"):
		campaign_model = load(CAMPAIGN_MODEL_PATH) as Script
	if campaign_model == null or not campaign_model.can_instantiate():
		return {"ok":false,"error":"Модуль контрольных точек не найден."}
	var directory := _directory(id)
	var spec: Dictionary = CHAPTERS[id]
	var read := _read_json(directory.path_join(spec.manifest))
	if not read.error.is_empty():
		return {"ok":false,"error":read.error}
	var manifest: Dictionary = read.data
	if manifest.get("id","") != id or typeof(manifest.get("scenarios"))!=TYPE_ARRAY or manifest.scenarios.size()!=spec.count:
		return {"ok":false,"error":"Манифест не соответствует главе «%s»." % spec.name}
	var by_id := {}
	for contract_id in manifest.scenarios:
		if not _valid_content_id(contract_id) or by_id.has(contract_id):
			return {"ok":false,"error":"Некорректное или повторное имя контракта в манифесте."}
		var entry := _read_contract(contract_id,directory)
		if not entry.error.is_empty():
			return {"ok":false,"error":entry.error}
		by_id[contract_id] = entry.spec
	var ready: Dictionary = campaign_model.prepare(manifest,by_id)
	if ready.ok:
		chapter_cache[id] = ready.content
	return ready

func _read_chapter_slot(id: String) -> Dictionary:
	if not CHAPTERS.has(id):
		return {"ok":false,"code":"content","error":"Неизвестная глава."}
	for prior in CHAPTERS:
		if prior == id:
			break
		if _slot(prior).to_lower() == _slot(id).to_lower():
			return {"ok":false,"code":"io","error":"Главам нужны разные файлы сохранений."}
	var ready := _prepare_chapter(id)
	if not ready.ok:
		return {"ok":false,"code":"content","error":ready.error}
	return campaign_model.load_file(ready.content,_slot(id))

func _is_complete(record: Dictionary) -> bool:
	return record.get("ok",false) and record.outcome.status == "complete"

func _prerequisite_error(id: String) -> String:
	return "Для продолжения нужна подтверждённая итоговая точка главы «%s». Сохранения не изменены." % CHAPTERS[id].name

func _entry_gate(id: String) -> String:
	# Walk prerequisites in order without ever reading locked successor
	# content, and re-check disk on each actual entry, not button state.
	var required: Array[String] = []
	var prior: String = CHAPTERS[id].after
	while not prior.is_empty():
		if not CHAPTERS.has(prior) or required.has(prior):
			return "Не удалось определить последовательность глав."
		required.push_front(prior)
		prior = CHAPTERS[prior].after
	for required_id in required:
		if not _is_complete(_read_chapter_slot(required_id)):
			return _prerequisite_error(required_id)
	return ""

func _focus_chapter(id: String) -> void:
	_focus_catalog_control(chapter_entries[id].button)

func _input(event: InputEvent) -> void:
	# User input beats a pending programmatic reveal. In particular a
	# wheel or a drag need not change keyboard focus to move the viewport.
	if not is_instance_valid(menu) or not menu.is_visible_in_tree():
		return
	if (event.is_pressed() or event is InputEventPanGesture or event is InputEventScreenDrag
			or (event is InputEventMouseMotion and event.button_mask != 0)
			or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.25)):
		reveal_ticket += 1

func _focus_catalog_control(button: Button) -> void:
	reveal_ticket += 1
	var ticket := reveal_ticket
	button.grab_focus()
	# Reflow can span both the viewport and nested card containers. A
	# same-frame deferred ensure used startup dimensions and scrolled
	# past the already visible first chapter.
	await get_tree().process_frame
	if (ticket != reveal_ticket or not is_instance_valid(button) or not button.has_focus()
			or not menu.is_visible_in_tree() or not button.is_visible_in_tree()):
		return
	if not menu.get_global_rect().encloses(button.get_global_rect()):
		menu.ensure_control_visible(button)

func _refresh_campaign_entry() -> void:
	var checked := {}
	catalog_focus_chapter = DEPOT
	for id in CHAPTERS:
		var chapter: Dictionary = CHAPTERS[id]
		var controls: Dictionary = chapter_entries[id]
		var gate: String = chapter.after
		var previous: Dictionary = checked.get(gate,{})
		controls.button.disabled = not gate.is_empty() and not _is_complete(previous)
		if controls.button.disabled:
			controls.button.text = "Глава пока недоступна"
			controls.status.text = "Откроется после завершения главы «%s»." % CHAPTERS[gate].name
			if not previous.is_empty() and not previous.ok and previous.code!="missing":
				controls.status.text = _prerequisite_error(gate)
			continue
		var record := _read_chapter_slot(id)
		checked[id] = record
		if record.ok or record.code=="missing":
			catalog_focus_chapter = id
		_display_slot(id,record,controls.button,controls.status)
	campaign_content = chapter_cache.get(DEPOT,{})

func _display_slot(id: String, record: Dictionary, entry: Button, status: Label) -> void:
	var title: String = CHAPTERS[id].name
	if not record.ok:
		if record.code == "missing":
			entry.text = "Начать «%s»" % title
			status.text = "Сохранённой попытки пока нет."
		else:
			entry.text = "Проверить «%s» снова" % title
			status.text = "«%s» недоступно: %s Сохранение не изменено." % [title,record.error]
		return
	var content: Dictionary = chapter_cache[id]
	if record.outcome.status == "complete":
		entry.text = "Открыть итог «%s»" % title
		status.text = "Все победы сохранены: %d из %d." % [record.progress.completed.size(),content.manifest.scenarios.size()]
	else:
		var spec: Dictionary = content.specs[record.progress.scenario_id]
		entry.text = "Продолжить «%s»" % title
		var stage := "Ходы: %d / %d." % [record.state.turn,spec.horizon]
		if record.outcome.status == "won":
			stage = "Победа сохранена."
		elif record.outcome.status == "lost":
			stage = "Поражение сохранено. Контракт можно повторить."
		status.text = "%d / %d · %s. %s" % [record.progress.completed.size()+1,content.manifest.scenarios.size(),spec.title,stage]
	if record.has("warning"):
		status.text += " "+str(record.warning)

func _follow_next_chapter() -> void:
	if not campaign_mode or not _is_complete(checkpoint):
		return
	var next := _successor(active_chapter)
	if not next.is_empty():
		_enter_campaign(next)

func _enter_campaign(id := DEPOT) -> void:
	if not CHAPTERS.has(id):
		return
	var bridge: bool = campaign_mode and id==_successor(active_chapter) and _is_complete(checkpoint)
	if dispatch != null or (campaign_mode and not bridge) or not pending_checkpoint.is_empty() or session_stale:
		return
	var problem := _entry_gate(id)
	if not problem.is_empty():
		if bridge:
			bridge_status.text = problem
		else:
			_refresh_campaign_entry()
		return
	var current := _read_chapter_slot(id)
	if not current.ok and current.code == "missing":
		var content: Dictionary = chapter_cache[id]
		current = campaign_model.save_file(content,campaign_model.new_progress(content),{},_slot(id))
	if not current.ok:
		if bridge:
			bridge_status.text = "%s Сохранения не изменены." % current.error
		else:
			_display_slot(id,current,chapter_entries[id].button,chapter_entries[id].status)
		return
	active_chapter = id
	campaign_content = chapter_cache[id]
	checkpoint = current
	campaign_mode = true
	campaign_fault = ""
	session_stale = false
	campaign_warning = current.get("warning","")
	_open_campaign_checkpoint()

func _open_campaign_checkpoint() -> void:
	_close_dispatch()
	campaign_finish.hide()
	repeat_button.hide()
	back_button.text = "К меню"
	back_button.tooltip_text = "Вернуться в меню. Подтверждённые ходы сохранены, черновик не переносится."
	if checkpoint.outcome.status == "complete":
		menu.hide()
		mission.show()
		var titles := PackedStringArray()
		for item in checkpoint.progress.completed:
			titles.append("%d. %s" % [titles.size()+1,campaign_content.specs[item.scenario_id].title])
		campaign_finish_text.text = "%s\n\n%s\n\nФинальная точка сохранена." % [checkpoint.outcome.reason,"\n".join(titles)]
		var title: String = CHAPTERS[active_chapter].name
		finish_title.text = CHAPTERS[active_chapter].finish
		finish_eyebrow.text = "%s  /  ИТОГ" % title.to_upper()
		var next := _successor(active_chapter)
		next_chapter.visible = not next.is_empty()
		bridge_status.text = ""
		bridge_status.visible = next_chapter.visible
		if next_chapter.visible:
			var candidate_title: String = CHAPTERS[next].name
			# Do not prepare unopened successor data if prerequisite saves
			# have changed after this ending was opened.
			var gate_error := _entry_gate(next)
			if not gate_error.is_empty():
				bridge_status.text = gate_error
				next_chapter.text = "Проверить продолжение снова"
			else:
				var candidate := _read_chapter_slot(next)
				if not candidate.ok and candidate.code != "missing":
					bridge_status.text = "%s Сохранения не изменены." % candidate.error
					next_chapter.text = "Проверить продолжение снова"
				elif candidate.ok:
					next_chapter.text = ("Итог главы «%s»" if _is_complete(candidate) else "Продолжить главу «%s»") % candidate_title
				else:
					next_chapter.text = "К главе «%s»" % candidate_title
		campaign_finish.show()
		mission_tag.text = "%s   /   %d ИЗ %d" % [title.to_upper(),titles.size(),titles.size()]
	else:
		var spec: Dictionary = campaign_content.specs[checkpoint.progress.scenario_id]
		var position: int = checkpoint.progress.completed.size()+1
		var view := {"eyebrow":"%s   /   КОНТРАКТ %02d ИЗ %02d" % [str(CHAPTERS[active_chapter].name).to_upper(),position,campaign_content.manifest.scenarios.size()],
			"external_restart":true}
		if typeof(spec.get("positions")) == TYPE_DICTIONARY:
			view.positions = spec.positions
		_show_dispatch(spec,view)
		dispatch.restore_checkpoint(checkpoint)
		dispatch.turn_committed.connect(_on_campaign_turn)
	_sync_campaign_controls()
	if campaign_advance.visible:
		campaign_advance.grab_focus()
	elif campaign_reset.visible:
		campaign_reset.grab_focus()
	elif next_chapter.is_visible_in_tree():
		next_chapter.grab_focus()
	else:
		back_button.grab_focus()

func _sync_campaign_controls() -> void:
	var waiting := not pending_checkpoint.is_empty()
	var blocked := waiting or not campaign_fault.is_empty()
	back_button.disabled = waiting
	var status: String = checkpoint.outcome.status
	campaign_advance.visible = status == "won"
	campaign_advance.disabled = blocked
	var last: bool = checkpoint.progress.completed.size()+1 == campaign_content.manifest.scenarios.size()
	campaign_advance.text = "Завершить «%s»" % CHAPTERS[active_chapter].name if last else "Следующий контракт"
	campaign_reset.visible = status == "lost"
	campaign_reset.disabled = blocked
	campaign_notice.visible = blocked or not campaign_warning.is_empty()
	campaign_retry.visible = waiting
	campaign_reload.visible = session_stale
	campaign_notice_text.text = campaign_fault if blocked else campaign_warning
	if waiting:
		campaign_notice_text.text = "Точка не записана: %s Повторите запись. При закрытии игры останется последняя сохранённая точка." % campaign_fault
	if dispatch != null:
		dispatch.set_commands_locked(blocked)
		mission_tag.text = "%s · Ход %d сохранён" % [CHAPTERS[active_chapter].name,checkpoint.state.turn]

func _on_campaign_turn(snapshot: Dictionary, commands: Array, events: Array) -> void:
	if not campaign_mode or not pending_checkpoint.is_empty() or not campaign_fault.is_empty():
		return
	var next: Dictionary = campaign_model.confirm(campaign_content,checkpoint.progress,commands)
	if not next.ok or next.state != snapshot or next.events != events:
		campaign_fault = "Ход не сохранён. Открыта предыдущая точка: %s" % (
			next.error if not next.ok else "расчёт не совпал с подтверждённым ходом.")
		dispatch.restore_checkpoint(checkpoint)
		_sync_campaign_controls()
		return
	_stage_campaign_checkpoint(next,"turn")

func _advance_campaign() -> void:
	if not campaign_mode or not pending_checkpoint.is_empty() or not campaign_fault.is_empty() or checkpoint.outcome.status != "won":
		return
	var next: Dictionary = campaign_model.advance(campaign_content,checkpoint.progress)
	_stage_campaign_checkpoint(next,"switch")

func _reset_campaign_contract() -> void:
	if not campaign_mode or not pending_checkpoint.is_empty() or not campaign_fault.is_empty() or checkpoint.outcome.status != "lost":
		return
	var next: Dictionary = campaign_model.reset_current(campaign_content,checkpoint.progress)
	_stage_campaign_checkpoint(next,"switch")

func _stage_campaign_checkpoint(next: Dictionary, action: String) -> void:
	if not next.ok:
		campaign_fault = next.error
		_sync_campaign_controls()
		return
	pending_checkpoint = next
	pending_action = action
	_write_campaign_checkpoint()

func _write_campaign_checkpoint() -> void:
	if not campaign_mode or pending_checkpoint.is_empty():
		return
	var saved: Dictionary = campaign_model.save_file(campaign_content,pending_checkpoint.progress,checkpoint.progress,_slot(active_chapter))
	if not saved.ok:
		campaign_fault = saved.error
		if saved.code == "stale_checkpoint":
			# Do not replay a player's decisions on a different state. This
			# instance loses only its uncommitted candidate, never disk turns.
			pending_checkpoint = {}
			pending_action = ""
			session_stale = true
			if dispatch!=null:
				dispatch.restore_checkpoint(checkpoint)
		_sync_campaign_controls()
		if session_stale:
			campaign_reload.grab_focus()
		else:
			campaign_retry.grab_focus()
		return
	var action := pending_action
	var retry_had_focus := campaign_retry.has_focus()
	pending_checkpoint = {}
	pending_action = ""
	campaign_fault = ""
	checkpoint = saved
	campaign_warning = saved.get("warning","")
	if action == "turn":
		_sync_campaign_controls()
		if campaign_advance.visible:
			campaign_advance.grab_focus()
		elif campaign_reset.visible:
			campaign_reset.grab_focus()
		elif retry_had_focus:
			back_button.grab_focus()
	else:
		_open_campaign_checkpoint()

func _reload_campaign_checkpoint() -> void:
	if not campaign_mode or not session_stale:
		return
	var current := _read_chapter_slot(active_chapter)
	if not current.ok:
		campaign_fault = "Последняя точка не открылась: %s" % current.error
		_sync_campaign_controls()
		return
	checkpoint = current
	campaign_fault = ""
	session_stale = false
	campaign_warning = current.get("warning","")
	_open_campaign_checkpoint()

extends Control
## Public entry point: saved Depot chain and independent diagnostic contracts.

const Screen := preload("res://ui/dispatch.tscn")
const DispatchStyle := preload("res://ui/dispatch.gd")
const CORE_PATH := "res://core/grid_sim.gd"
const MISSION_PATH := "res://core/mission_eval.gd"
const CAMPAIGN_MODEL_PATH := "res://core/campaign_save.gd"
const CAMPAIGN_DIRECTORY := "res://data/campaign"
const CAMPAIGN_ID := "depot_v1"
const STATUS := "Диагностический прототип, не часовой срез"
const CATALOG := [
	{"id":"reserve_a","family":"Депо · Запас на одну смену","variant":"A"},
	{"id":"reserve_b","family":"Депо · Запас на одну смену","variant":"B"},
	{"id":"priority_a","family":"Депо · Очередь на подачу","variant":"A"},
	{"id":"priority_b","family":"Депо · Очередь на подачу","variant":"B"},
	{"id":"isolation_a","family":"Депо · Две бригады","variant":"A"},
	{"id":"isolation_b","family":"Депо · Две бригады","variant":"B"},
]
const BG := DispatchStyle.BG
const SURFACE := DispatchStyle.SURFACE
const INK := DispatchStyle.INK
const DIM := DispatchStyle.DIM
const MINT := DispatchStyle.MINT
const GOLD := DispatchStyle.GOLD
const BORDER := DispatchStyle.BORDER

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
# An alternate flat user:// slot can be selected before entering a scene.
var campaign_save_path := "user://contour_campaign.json"
var campaign_entry: Button
var campaign_status: Label
var campaign_advance: Button
var campaign_reset: Button
var campaign_retry: Button
var campaign_notice: PanelContainer
var campaign_notice_text: Label
var campaign_finish: PanelContainer
var campaign_finish_text: Label

func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = BG
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
		campaign_entry.grab_focus()

func _fit() -> void:
	cards.columns = 2 if size.x >= 680 else 1

func _style(fill: Color, stroke: Color, padding: int, radius := 5) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = stroke
	s.set_corner_radius_all(radius)
	s.set_border_width_all(1)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		s.set_content_margin(side,padding)
	return s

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
	panel.add_theme_stylebox_override("panel",_style(fill,stroke,padding))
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
	btn.add_theme_font_size_override("font_size",15)
	btn.add_theme_color_override("font_color",BG if strong else INK)
	btn.add_theme_color_override("font_hover_color",BG if strong else INK)
	btn.add_theme_color_override("font_focus_color",BG if strong else INK)
	btn.add_theme_color_override("font_pressed_color",BG if strong else INK)
	btn.add_theme_stylebox_override("normal",_style(MINT if strong else SURFACE, MINT if strong else BORDER,8))
	btn.add_theme_stylebox_override("hover",_style(Color("#bef7da") if strong else Color("#2c4c51"),MINT,8))
	btn.add_theme_stylebox_override("pressed",_style(Color("#67cbaa") if strong else Color("#395e5b"),MINT,8))
	var focus_style := _style(Color.TRANSPARENT,GOLD,0)
	focus_style.set_border_width_all(2)
	btn.add_theme_stylebox_override("focus",focus_style)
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
	var col := _column(frame,14)
	var lead := _column(_panel(col,SURFACE,BORDER,20),9)
	_label(lead,"К О Н Т У Р     /     Д Е П О",15,MINT)
	_label(lead,"Диспетчерская",33,INK)
	_label(lead,"Учебный прототип. Длительность прохождения не измерена.",15,GOLD)
	var depot := _column(_panel(col,SURFACE,BORDER,16),8)
	_label(depot,"УЧЕБНАЯ ЦЕПОЧКА  /  04 КОНТРАКТА",13,MINT)
	_label(depot,"Депо",24,INK)
	_label(depot,"Следующий контракт открывается после победы. Игра сохраняет только подтверждённые ходы.",15,DIM)
	campaign_status = _label(depot,"",15,INK)
	campaign_entry = _button(depot,"Начать «Депо»",_enter_campaign,true)
	_button(depot,"К диагностическим картам",_focus_diagnostics)

	_label(col,"ДИАГНОСТИКА  /  06 НЕЗАВИСИМЫХ КОНТРАКТОВ",13,MINT)
	_label(col,"Выберите отдельную карту для проверки сети. Диагностика не сохраняет прогресс и не меняет цепочку «Депо».",15,DIM)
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
	var first: Button = contract_buttons[CATALOG[0].id].button
	first.grab_focus()
	menu.ensure_control_visible(first)

func _build_mission() -> void:
	mission = VBoxContainer.new()
	mission.add_theme_constant_override("separation",0)
	add_child(mission)
	mission.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bar := _panel(mission,BG,BORDER,9)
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
	campaign_notice.hide()
	campaign_finish = _panel(mission,SURFACE,BORDER,24)
	var finish := _column(campaign_finish,10)
	_label(finish,"ДЕПО  /  ИТОГ",13,MINT)
	_label(finish,"Депо завершено",28,INK)
	campaign_finish_text = _label(finish,"",16,INK)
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
		checkpoint = {}
		_refresh_campaign_entry()
		campaign_entry.grab_focus()
	elif contract_buttons.has(old):
		contract_buttons[old].button.grab_focus()

func _repeat() -> void:
	if campaign_mode:
		return
	var id := active_contract_id
	_return_to_menu()
	_open_contract(id)

func _prepare_campaign() -> String:
	if not campaign_content.is_empty():
		return ""
	if not _load_models():
		return "Модель сети или проверка целей не найдена."
	if campaign_model == null and ResourceLoader.exists(CAMPAIGN_MODEL_PATH,"Script"):
		campaign_model = load(CAMPAIGN_MODEL_PATH) as Script
	if campaign_model == null or not campaign_model.can_instantiate():
		return "Модуль контрольных точек не найден."
	var read := _read_json(CAMPAIGN_DIRECTORY.path_join("depot.json"))
	if not read.error.is_empty():
		return read.error
	var manifest: Dictionary = read.data
	if manifest.get("id","") != CAMPAIGN_ID or typeof(manifest.get("scenarios")) != TYPE_ARRAY or manifest.scenarios.size() != 4:
		return "Манифест «Депо» должен перечислять четыре контракта depot_v1."
	var by_id := {}
	for id in manifest.scenarios:
		if typeof(id) != TYPE_STRING or id.is_empty() or by_id.has(id):
			return "Неизвестный или повторный контракт в манифесте «Депо»."
		for ch in id:
			if not "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-".contains(ch):
				return "Некорректное имя контракта в манифесте «Депо»."
		var entry := _read_contract(id,CAMPAIGN_DIRECTORY)
		if not entry.error.is_empty():
			return entry.error
		by_id[id] = entry.spec
	var ready: Dictionary = campaign_model.prepare(manifest,by_id)
	if not ready.ok:
		return ready.error
	campaign_content = ready.content
	return ""

func _read_campaign_slot() -> Dictionary:
	var err := _prepare_campaign()
	if not err.is_empty():
		return {"ok":false,"code":"content","error":err}
	return campaign_model.load_file(campaign_content,campaign_save_path)

func _refresh_campaign_entry() -> void:
	var record := _read_campaign_slot()
	if not record.ok:
		if record.code == "missing":
			campaign_entry.text = "Начать «Депо»"
			campaign_status.text = "Сохранённой попытки пока нет."
		else:
			_campaign_entry_error(record.error)
		return
	if record.outcome.status == "complete":
		campaign_entry.text = "Открыть итог «Депо»"
		campaign_status.text = "Учебная цепочка завершена. Все четыре победы сохранены."
	else:
		var spec: Dictionary = campaign_content.specs[record.progress.scenario_id]
		campaign_entry.text = "Продолжить «Депо»"
		var stage := "Ходы: %d / %d." % [record.state.turn,spec.horizon]
		if record.outcome.status == "won":
			stage = "Победа сохранена."
		elif record.outcome.status == "lost":
			stage = "Поражение сохранено. Контракт можно повторить."
		campaign_status.text = "%d / %d · %s. %s" % [
			record.progress.completed.size()+1,campaign_content.manifest.scenarios.size(),spec.title,stage]

func _campaign_entry_error(message: String) -> void:
	campaign_entry.text = "Проверить «Депо» снова"
	campaign_status.text = "«Депо» недоступно: %s Сохранение не изменено." % message

func _enter_campaign() -> void:
	if dispatch != null or campaign_mode:
		return
	var current := _read_campaign_slot()
	if not current.ok and current.code == "missing":
		var fresh: Dictionary = campaign_model.new_progress(campaign_content)
		current = campaign_model.save_file(campaign_content,fresh,campaign_save_path)
	if not current.ok:
		_campaign_entry_error(current.error)
		return
	checkpoint = current
	campaign_mode = true
	campaign_fault = ""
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
		campaign_finish.show()
		mission_tag.text = "ДЕПО   /   4 ИЗ 4"
	else:
		var spec: Dictionary = campaign_content.specs[checkpoint.progress.scenario_id]
		var position: int = checkpoint.progress.completed.size()+1
		var view := {"eyebrow":"ДЕПО   /   КОНТРАКТ %02d ИЗ %02d" % [position,campaign_content.manifest.scenarios.size()],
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
	campaign_advance.text = "Завершить «Депо»" if last else "Следующий контракт"
	campaign_reset.visible = status == "lost"
	campaign_reset.disabled = blocked
	campaign_notice.visible = blocked
	campaign_retry.visible = waiting
	campaign_notice_text.text = campaign_fault
	if waiting:
		campaign_notice_text.text = "Точка не записана: %s Повторите запись. При закрытии игры останется последняя сохранённая точка." % campaign_fault
	if dispatch != null:
		dispatch.set_commands_locked(blocked)
		mission_tag.text = "Депо · Ход %d сохранён" % checkpoint.state.turn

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
	var saved: Dictionary = campaign_model.save_file(campaign_content,pending_checkpoint.progress,campaign_save_path)
	if not saved.ok:
		campaign_fault = saved.error
		_sync_campaign_controls()
		campaign_retry.grab_focus()
		return
	var action := pending_action
	var retry_had_focus := campaign_retry.has_focus()
	pending_checkpoint = {}
	pending_action = ""
	campaign_fault = ""
	checkpoint = saved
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

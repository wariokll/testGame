extends Control
## Public entry point for the six real diagnostic contracts. Never falls back
## to the independent Dispatch fixture, even if a resource is not packaged.

const Screen := preload("res://ui/dispatch.tscn")
const DispatchStyle := preload("res://ui/dispatch.gd")
const CORE_PATH := "res://core/grid_sim.gd"
const MISSION_PATH := "res://core/mission_eval.gd"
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
	if not _load_models():
		_show_error("Модель сети или проверка целей не найдена. Проверьте полноту сборки.")
	else:
		contract_buttons[CATALOG[0].id].button.grab_focus()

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
	_label(lead,STATUS,16,GOLD)
	_label(lead,"Откройте любой из шести коротких контрактов. Они проверяют разные состояния сети и не образуют кампанию. Возврат в список завершает текущую попытку.",15,DIM)

	_label(col,"КАТАЛОГ  /  06 КОНТРАКТОВ",13,MINT)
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
	mission_tag = _label(actions,"",13,DIM)
	mission_tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mission_tag.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mission.hide()

func _load_models() -> bool:
	if grid_model == null and ResourceLoader.exists(CORE_PATH,"Script"):
		grid_model = load(CORE_PATH) as Script
	if mission_model == null and ResourceLoader.exists(MISSION_PATH,"Script"):
		mission_model = load(MISSION_PATH) as Script
	return grid_model != null and grid_model.can_instantiate() and mission_model != null and mission_model.can_instantiate()

func _read_contract(contract_id: String) -> Dictionary:
	var path := contract_directory.path_join(contract_id+".json")
	if not FileAccess.file_exists(path):
		return {"error":"файл %s.json не найден." % contract_id}
	var handle := FileAccess.open(path,FileAccess.READ)
	if handle == null:
		return {"error":"не удалось прочитать %s.json." % contract_id}
	var json := JSON.new()
	if json.parse(handle.get_as_text()) != OK:
		return {"error":"некорректный JSON в %s.json, строка %d." % [contract_id,json.get_error_line()]}
	if typeof(json.data) != TYPE_DICTIONARY:
		return {"error":"%s.json должен содержать объект сценария." % contract_id}
	var spec: Dictionary = json.data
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
	if dispatch != null or not contract_buttons.has(contract_id):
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
	active_contract_id = contract_id
	menu.hide()
	mission.show()
	dispatch = Screen.instantiate()
	dispatch.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dispatch.configure(read.spec,grid_model,{"eyebrow":"КОНТРАКТ   /   ВАРИАНТ %s" % rec.entry.variant})
	mission.add_child(dispatch)
	mission_tag.text = STATUS
	back_button.grab_focus()

func _close_dispatch() -> void:
	if dispatch != null:
		mission.remove_child(dispatch)
		dispatch.queue_free()
		dispatch = null
	active_contract_id = ""
	mission.hide()

func _return_to_menu() -> void:
	var old := active_contract_id
	_close_dispatch()
	menu.show()
	if contract_buttons.has(old):
		contract_buttons[old].button.grab_focus()

func _repeat() -> void:
	var id := active_contract_id
	_return_to_menu()
	_open_contract(id)

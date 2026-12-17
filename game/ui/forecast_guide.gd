extends RefCounted
## Voluntary, scene-local help: no draft, evaluator, or save dependency.
const NightShift := preload("res://art/night_shift.gd")
const EARLY_CONTRACTS := ["depot_reserve","depot_priority","depot_section","relief_signal","relief_lab"]
const TOPICS := [
	{"title":"Ход, служба, факт и минимум", "text":"«Ход 2 · служба · 1 из 2» значит: в эту смену служба получит 1, а для окна нужно 2. Подача позже не закроет это окно. Если в отчёте указан спрос, это не обязательно минимум заказа."},
	{"title":"Общий итог и отдельное окно", "text":"Меньше общих потерь не всегда лучше: можно уложиться в лимит и всё равно пропустить обязательную поставку конкретной службе."},
	{"title":"Сравните свои прогнозы", "text":"Сделайте предпросмотр, измените черновик и сравните новый результат. Если одна цель стала ближе, проверьте другие окна и накопленные минимумы. Один прогноз не доказывает, что другой план невозможен."},
]

var scroll: ScrollContainer
var toggle: Button
var panel: PanelContainer
var close: Button
var previous_scroll := 0
var navigation_ticket := 0

func mount(body_scroll: ScrollContainer, report_column: Control, dock_header: Control) -> void:
	scroll = body_scroll
	toggle = _button("Как читать?",0)
	toggle.custom_minimum_size.x = 78
	toggle.tooltip_text = "Необязательная справка о прогнозе"
	toggle.pressed.connect(_toggle)
	dock_header.add_child(toggle)
	toggle.hide()

	panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel",NightShift.face(NightShift.INSTRUMENT,NightShift.BORDER,9))
	panel.accessibility_name = "Как читать прогноз"
	report_column.add_child(panel)
	var notes := VBoxContainer.new()
	notes.add_theme_constant_override("separation",4)
	panel.add_child(notes)
	var heading := HBoxContainer.new()
	notes.add_child(heading)
	var title := _label("Справка",NightShift.MINT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(title)
	close = _button("Закрыть",4)
	close.accessibility_name = "Закрыть справку о прогнозе"
	close.pressed.connect(_close_help)
	heading.add_child(close)
	for topic in TOPICS:
		notes.add_child(_label(topic.title,NightShift.GOLD))
		notes.add_child(_label(topic.text,NightShift.INK))
	panel.hide()

func select_contract(id: String) -> void:
	navigation_ticket += 1
	panel.hide()
	toggle.text = "Как читать?"
	toggle.visible = id in EARLY_CONTRACTS

func _label(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size",13)
	label.add_theme_color_override("font_color",color)
	return label

func _button(text: String, padding: int) -> Button:
	var button := Button.new()
	button.text = text
	NightShift.button(button,false,padding)
	button.add_theme_font_size_override("font_size",12)
	return button

func _toggle() -> void:
	if not toggle.visible:
		return
	if panel.visible:
		_close_help()
		return
	previous_scroll = scroll.scroll_vertical
	panel.show()
	toggle.text = "Скрыть справку"
	navigation_ticket += 1
	_reveal.call_deferred(navigation_ticket)

func _close_help() -> void:
	panel.hide()
	toggle.text = "Как читать?"
	toggle.grab_focus()
	navigation_ticket += 1
	_return_to_report.call_deferred(navigation_ticket)

func _reveal(ticket: int) -> void:
	if not is_instance_valid(panel) or not panel.is_inside_tree() or ticket != navigation_ticket:
		return
	await panel.get_tree().process_frame
	if is_instance_valid(panel) and panel.is_visible_in_tree() and ticket == navigation_ticket:
		close.grab_focus()
		# Scroll the regular body, keeping the forecast/confirm dock fixed.
		var offset := panel.global_position.y - scroll.global_position.y
		scroll.scroll_vertical = roundi(scroll.scroll_vertical + offset)

func _return_to_report(ticket: int) -> void:
	if not is_instance_valid(scroll) or not scroll.is_inside_tree() or ticket != navigation_ticket:
		return
	await scroll.get_tree().process_frame
	if is_instance_valid(toggle) and toggle.has_focus() and ticket == navigation_ticket:
		scroll.scroll_vertical = previous_scroll

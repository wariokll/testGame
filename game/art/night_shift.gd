extends RefCounted
## Visual vocabulary for the Chassis, Surface, Instrument and Primary roles.
## This module owns only drawing and Control styling; no game state or input.
const BG := Color("#0c171c")
const SURFACE := Color("#14242c")
const INSTRUMENT := Color("#172c35")
const INK := Color("#edf5f2")
const DIM := Color("#b4c8c8")
const MINT := Color("#87efc3")
const GOLD := Color("#ffd199")
const BORDER := Color("#385159")
const DISABLED := Color("#9eafb5")
const CHASSIS := Color("#202f37")
const HAIRLINE := Color("#29414a")
const HERO_METAL := Color("#19323b")
const HERO_TRACE := Color("#46646b")

static func face(fill: Color, stroke: Color, pad := 0, radius := 3) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = stroke
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		style.set_content_margin(side,pad)
	return style

static func primary_text(primary: bool) -> Color:
	return BG if primary else INK

static func button_face(state: String, primary: bool, pad: int) -> StyleBoxFlat:
	match state:
		"normal":
			var style := face(MINT if primary else CHASSIS,MINT if primary else BORDER,pad)
			style.border_width_bottom = 2
			return style
		"hover": return face(Color("#bcf3db") if primary else Color("#2a454d"),MINT,pad)
		"pressed": return face(Color("#70c9a6") if primary else Color("#395e5b"),MINT,pad)
		"disabled": return face(Color("#1b2b32"),HAIRLINE,pad)
		"focus":
			var focus := face(Color.TRANSPARENT,GOLD,0)
			focus.set_border_width_all(2)
			return focus
	return face(CHASSIS,BORDER,pad)

static func button(control: BaseButton, primary: bool, padding: int) -> void:
	for state in ["normal","hover","pressed","disabled","focus","hover_pressed"]:
		control.add_theme_stylebox_override(state,button_face("pressed" if state=="hover_pressed" else state,primary,padding))
	for key in ["font_color","font_hover_color","font_pressed_color","font_focus_color","font_hover_pressed_color"]:
		control.add_theme_color_override(key,primary_text(primary))
	control.add_theme_color_override("font_disabled_color",DISABLED)
	control.add_theme_font_size_override("font_size",15)

static func selector(control: OptionButton) -> void:
	button(control,false,6)
	var menu := control.get_popup()
	menu.add_theme_stylebox_override("panel",face(INSTRUMENT,BORDER,5))
	menu.add_theme_stylebox_override("hover",face(Color("#2a454d"),MINT))
	menu.add_theme_color_override("font_color",INK)
	menu.add_theme_color_override("font_hover_color",INK)
	menu.add_theme_color_override("font_disabled_color",DISABLED)

static func frame(panel: PanelContainer, role: String) -> void:
	var rim := BORDER
	var fill := SURFACE
	var top := 1
	var pad := 16
	match role:
		"banner":
			fill=HERO_METAL; rim=BORDER; top=2; pad=20
		"instrument":
			fill=INSTRUMENT; rim=Color("#57767e"); top=2
		"dock":
			fill=Color("#1a2931"); rim=BORDER; top=2; pad=9
	var style := face(fill,rim,pad,0 if role=="dock" else 4)
	style.border_width_top=top
	panel.add_theme_stylebox_override("panel",style)
	if role=="banner":
		panel.draw.connect(_banner_trace.bind(panel))
		panel.resized.connect(panel.queue_redraw)

static func backdrop() -> ColorRect:
	var base := ColorRect.new()
	base.color=BG
	base.mouse_filter=Control.MOUSE_FILTER_IGNORE
	base.draw.connect(_background_grid.bind(base))
	base.resized.connect(base.queue_redraw)
	return base

static func _background_grid(base: Control) -> void:
	var size := base.size
	# Restrained background scan: the dense instrument grid stays inside the map.
	for x in range(0,int(size.x),44):
		base.draw_line(Vector2(x,0),Vector2(x,size.y),Color("#101e24"))
	for y in range(0,int(size.y),44):
		base.draw_line(Vector2(0,y),Vector2(size.x,y),Color("#101e24"))

static func menu_margin(width: float) -> int:
	# Keep reading line length comfortable in the desktop operations index.
	return maxi(24,floori((width-1120.)*.5))

static func center_menu(frame: MarginContainer, viewport: Control) -> void:
	var apply := func() -> void:
		var margin := menu_margin(viewport.size.x)
		frame.add_theme_constant_override("margin_left",margin)
		frame.add_theme_constant_override("margin_right",margin)
	viewport.resized.connect(apply)
	apply.call()

static func banner_art(size: Vector2) -> Array:
	if size.x<620.0: return []
	var x := size.x - 250.0
	var y := size.y * .52
	return [
		[Vector2(x,y),Vector2(x+42,y),Vector2(x+65,y-22),Vector2(x+108,y-22),Vector2(x+128,y+18),Vector2(x+158,y+18),Vector2(x+184,y-6),Vector2(x+222,y-6)],
		[Vector2(x+41,y+18),Vector2(x+68,y+18),Vector2(x+80,y+31),Vector2(x+172,y+31),Vector2(x+198,y+9),Vector2(x+222,y+9)],
		[Vector2(x+60,y-31),Vector2(x+222,y-31)],
	]

static func _banner_trace(panel: Control) -> void:
	var art := banner_art(panel.size)
	for trace in art:
		panel.draw_polyline(PackedVector2Array(trace),HERO_TRACE,1.3,true)
	if not art.is_empty():
		for point in [art[0][0],art[0][3],art[0][-1],art[1][0]]:
			panel.draw_circle(point,2.4,HERO_TRACE,true,-1,true)

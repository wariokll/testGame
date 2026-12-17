extends RefCounted
## Etched sign plates for the campaign catalog. They don't create controls or
## reserve layout space. Geometry is also available to the offline proof tool.

const HERO_GUARD := 526.0
const TRACE := Color("#6a9c98")
const BRIGHT := Color("#bee6d8")
const BADGE_FACE := Color("#101e26")
const BADGE_EDGE := Color("#436367")
const DISTRICTS := {
	"depot_v1": [
		[13,26, 29,26, 38,17, 47,31, 56,12, 65,31, 74,21, 94,21],
		[34,37, 73,37],
	],
	"depot_relief_v1": [
		[13,30, 28,30, 42,15, 69,15, 83,30, 94,30],
		[28,30, 43,30], [65,30, 83,30],
		[43,24, 64,24, 64,36, 43,36, 43,24],
		[68,27, 68,33], [48,27, 48,33], [53,27, 53,33], [58,27, 58,33],
	],
	"canals_v1": [
		[15,16, 89,16, 82,10], [89,16, 82,22],
		[92,32, 18,32, 25,26], [18,32, 25,38],
		[33,24, 38,24], [49,24, 54,24], [65,24, 70,24],
	],
	"canals_relay_trial_v1": [
		[12,30, 24,30, 34,16], [36,30, 46,30, 55,16],
		[58,30, 68,30, 78,16], [80,30, 94,30],
		[36,27, 38,30, 36,33, 34,30, 36,27],
		[58,27, 60,30, 58,33, 56,30, 58,27],
		[80,27, 82,30, 80,33, 78,30, 80,27],
	],
}

static func _line(coords: Array, origin: Vector2, scale: Vector2, color: Color, width: float) -> Array:
	var points := PackedVector2Array()
	for i in range(0,coords.size(),2):
		points.append(origin+Vector2(coords[i],coords[i+1])*scale)
	return ["line",points,color,width]

static func hero(size: Vector2) -> Array:
	var width := minf(406.0,size.x-HERO_GUARD-22.)
	if width<164.0 or size.y<83.: return []
	var height := minf(83.,size.y-24.)
	var origin:=Vector2(size.x-width-22.,(size.y-height)*.5)
	var scale:=Vector2(width/244.,height/83.)
	var ops := [
		# Two feeds, one broken loop, and a single trace bending across it.
		_line([0,24, 50,24, 64,9, 108,9],origin,scale,TRACE,1.3),
		_line([8,64, 46,64, 57,76, 125,76, 139,61],origin,scale,TRACE,1.3),
		_line([109,9, 159,9, 178,28, 178,46],origin,scale,BRIGHT,1.75),
		_line([178,58, 158,76, 108,76, 86,55, 86,31, 108,9],origin,scale,BRIGHT,1.75),
		_line([18,48, 77,48, 99,48, 114,33, 132,54, 152,37, 200,37, 216,20, 244,20],origin,scale,BRIGHT,1.75),
		_line([180,58, 217,58, 230,70, 244,70],origin,scale,TRACE,1.3),
		_line([199,46, 221,46, 236,33],origin,scale,TRACE,1.0),
	]
	for pt: Vector2 in [Vector2(18,48),Vector2(86,31),Vector2(178,58),Vector2(244,20)]:
		ops.append(["dot",origin+pt*scale,2.4,BRIGHT])
	for pt: Vector2 in [Vector2(0,24),Vector2(8,64),Vector2(244,70)]:
		ops.append(["dot",origin+pt*scale,1.8,TRACE])
	return ops

static func plate(size: Vector2) -> Rect2:
	return Rect2(size.x-124.,15.,104.,48.) if size.x>=238. and size.y>=78. else Rect2()

static func district_ops(id: String, area: Rect2) -> Array:
	if not DISTRICTS.has(id) or not area.has_area(): return []
	var origin := area.position
	var scale := area.size / Vector2(104.,48.)
	var rim := _line([8,1, 103,1, 103,39, 95,47, 1,47, 1,9, 8,1],origin,scale,BADGE_EDGE,1.25)
	var ops := [["fill",rim[1],BADGE_FACE],rim]
	# With no color there are still four different electrical diagrams.
	for path in DISTRICTS[id]:
		ops.append(_line(path,origin,scale,BRIGHT,2.0))
	return ops

static func ink_end(label: Label, panel: PanelContainer) -> float:
	var font := label.get_theme_font("font")
	var points := label.get_theme_font_size("font_size")
	if label.text.is_empty() or font==null: return 0.
	return label.global_position.x-panel.global_position.x + font.get_string_size(label.text,HORIZONTAL_ALIGNMENT_LEFT,-1,points).x

static func district_area(panel: PanelContainer, eyebrow: Label, title: Label) -> Rect2:
	var candidate := plate(panel.size)
	var text_end := maxf(ink_end(eyebrow,panel),ink_end(title,panel))
	if not candidate.has_area() or text_end+14.>candidate.position.x: return Rect2()
	return candidate

static func paint(canvas: CanvasItem, ops: Array) -> void:
	for op: Array in ops:
		match op[0]:
			"line": canvas.draw_polyline(op[1],op[2],op[3],true)
			"dot": canvas.draw_circle(op[1],op[2],op[3],true,-1,true)
			"fill": canvas.draw_colored_polygon(op[1],op[2])

static func attach(panel: PanelContainer, id: String, eyebrow: Label, title: Label) -> void:
	if not DISTRICTS.has(id): return
	panel.set_meta("catalog_sign",id)
	panel.draw.connect(_district.bind(panel,id,eyebrow,title))
	panel.resized.connect(panel.queue_redraw)
	eyebrow.resized.connect(panel.queue_redraw)
	title.resized.connect(panel.queue_redraw)

static func _district(panel: PanelContainer, id: String, eyebrow: Label, title: Label) -> void:
	paint(panel,district_ops(id,district_area(panel,eyebrow,title)))

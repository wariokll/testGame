extends Control
## Geometry is schematic, not geographical. No graph mutations happen in the view.

const INK := Color("#e6f4f3")
const QUIET := Color("#abc2c4")
const LIVE := Color("#7de9bf")
const GOLD := Color("#ffcd84")
const FIELD := Color("#11242a")
var state: Dictionary = {}
var labels: Dictionary = {}
var coordinates: Dictionary = {}
var reachable: Dictionary = {}
var preview_mode := false

func display(snapshot: Dictionary, names: Dictionary, positions: Dictionary, proposed: bool) -> void:
	state = snapshot
	labels = names
	coordinates = positions
	preview_mode = proposed
	reachable = connected_to_source(snapshot)
	queue_redraw()

static func connected_to_source(snapshot: Dictionary) -> Dictionary:
	var reached := {}
	for n in snapshot.get("nodes", {}).values():
		if n.supply > 0:
			reached[n.id] = true
	var changed := true
	while changed:
		changed = false
		for e in snapshot.get("links", {}).values():
			if not e.open or e.capacity <= 0:
				continue
			if reached.has(e.a) == reached.has(e.b):
				continue
			reached[e.a] = true
			reached[e.b] = true
			changed = true
	return reached

func _draw() -> void:
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, size), FIELD)
	for x in range(10, int(size.x), 18):
		for y in range(10, int(size.y), 18):
			draw_rect(Rect2(x, y, 1, 1), Color("#32464a"))
	if state.is_empty():
		return
	var nodes: Dictionary = state.nodes
	var ids: Array = nodes.keys()
	if ids.is_empty():
		return
	ids.sort()
	var centers := {}
	var inset := Vector2(63, 39)
	for i in ids.size():
		var id = ids[i]
		var point: Vector2
		if coordinates.has(id):
			var xy = coordinates[id]
			point = Vector2(xy[0], xy[1])
		else:
			var angle := -PI/2 + TAU * float(i) / float(ids.size())
			point = Vector2(.5 + .49 * cos(angle), .5 + .49 * sin(angle))
		centers[id] = inset + point.clamp(Vector2.ZERO, Vector2.ONE) * (size - inset * 2)
	# Paint wires first, so they never obscure a station label.
	var tags := []
	for e in state.links.values():
		var a: Vector2 = centers[e.a]
		var b: Vector2 = centers[e.b]
		var flow: int = e.flow
		var active: bool = e.open and e.capacity > 0
		var line_color := (LIVE if flow != 0 else QUIET) if active else GOLD
		if active:
			draw_line(a, b, Color("#0c1a21"), 7, true)
			draw_line(a, b, line_color, 2.5 if flow != 0 else 1.25, true)
		else:
			draw_dashed_line(a, b, GOLD, 2.0, 7.0, true, true)
		var p := a.lerp(b, .5)
		var delta := (b - a).normalized()
		var normal := delta.orthogonal()
		if flow != 0:
			var direction := delta * (1 if flow > 0 else -1)
			var tip := p + direction * 13.0
			draw_colored_polygon(PackedVector2Array([tip, tip-direction*10 + normal*4, tip-direction*10 - normal*4]), line_color)
		elif not active:
			draw_line(p-Vector2(4,4), p+Vector2(4,4), line_color, 2.5, true)
			draw_line(p-Vector2(-4,4), p+Vector2(-4,4), line_color, 2.5, true)
		var count := "%s/%s" % [e.get("used", absi(flow)), e.capacity]
		tags.append([p+Vector2(0,-11), count, line_color])
	for tag in tags:
		var w := font.get_string_size(tag[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		draw_rect(Rect2(tag[0]-Vector2(w*.5+3,10), Vector2(w+6,15)), FIELD)
		draw_string(font, tag[0]-Vector2(w*.5,0), tag[1], HORIZONTAL_ALIGNMENT_LEFT,-1,11,tag[2])
	for id in ids:
		var n: Dictionary = nodes[id]
		var p: Vector2 = centers[id]
		var connected := reachable.has(id)
		var ring := LIVE if connected else GOLD
		var box := Rect2(p - Vector2(55, 24), Vector2(110, 48))
		draw_rect(box, Color("#142e34") if connected else Color("#332c29"))
		draw_rect(box, ring, false, 1.5)
		var icon := box.position + Vector2(11, 12)
		if n.buffer_capacity > 0:
			draw_rect(Rect2(icon-Vector2(5,5),Vector2(10,10)), ring, false, 1.5)
			draw_rect(Rect2(icon+Vector2(5,-2),Vector2(2,4)),ring)
		elif n.supply > 0:
			draw_colored_polygon(PackedVector2Array([icon+Vector2(0,-6),icon+Vector2(6,5),icon+Vector2(-6,5)]),ring)
		elif n.demand > 0:
			draw_circle(icon, 4.5, ring, true, -1, true)
		else:
			draw_polyline(PackedVector2Array([icon+Vector2(0,-5), icon+Vector2(5,0),icon+Vector2(0,5),icon+Vector2(-5,0),icon+Vector2(0,-5)]),ring,1.5,true)
		var name_text := str(labels.get(id, id))
		while name_text.length()>1 and font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT,-1,13).x > 85:
			name_text = name_text.left(name_text.length()-2) + "…"
		draw_string(font, box.position+Vector2(21,17),name_text,HORIZONTAL_ALIGNMENT_LEFT,87,13,INK)
		var line := "в сети" if connected else "остров"
		if n.buffer_capacity > 0:
			line += " · %d/%d" % [n.charge, n.buffer_capacity]
		elif n.demand > 0:
			line += " · %d/%d" % [n.served, n.demand]
		draw_string(font,box.position+Vector2(6,37),line,HORIZONTAL_ALIGNMENT_LEFT,99,12,ring)

extends Control
## Dispatch instrument panel. Build once per snapshot/resize, paint at native scale.
## Nodes, links and numerical values are read-only views of the selected snapshot.
const Glyph := preload("res://art/panel_glyphs.gd")
const FIELD := Color("#0e2027")
const GRID := Color("#1d343c")
const SEAM := Color("#35515a")
const PLATE := Color("#1c333b")
const WELL := Color("#122830")
const INK := Color("#f0f5eb")
const MUTED := Color("#b5c8c9")
const LIVE := Color("#8be0bf")
const AMBER := Color("#ffd299")
const HOT := Color("#ffad8b")
const CARD := Vector2(110,44)
var state: Dictionary = {}
var labels: Dictionary = {}
var coordinates: Dictionary = {}
var roles: Dictionary = {}
var reachable: Dictionary = {}
var preview_mode := false
var _dirty := true
var _last_size := Vector2.ZERO
var _canvas: Array = []

func display(snapshot: Dictionary, names: Dictionary, positions: Dictionary, proposed: bool, blueprint: Dictionary = {}) -> void:
	state = snapshot
	labels = names
	coordinates = positions
	preview_mode = proposed
	roles = equipment_roles(blueprint)
	reachable = connected_to_source(snapshot)
	_dirty = true
	queue_redraw()

static func equipment_roles(spec: Dictionary) -> Dictionary:
	# A generator remains a generator when a scheduled outage drops output to zero.
	# Likewise an offline service with known future demand is not a junction.
	var result := {}
	for n in spec.get("nodes",[]):
		result[n.id] = {"storage": n.get("buffer_capacity",0)>0, "source": n.get("supply",0)>0, "load": n.get("demand",0)>0}
	for event in spec.get("timeline",[]):
		if result.has(event.id) and event.get("value",0)>0:
			if event.kind == "supply": result[event.id].source = true
			elif event.kind == "demand": result[event.id].load = true
	return result

static func connected_to_source(snapshot: Dictionary) -> Dictionary:
	var reached := {}
	for n in snapshot.get("nodes", {}).values():
		if n.supply > 0: reached[n.id] = true
	var changed := true
	while changed:
		changed = false
		for e in snapshot.get("links", {}).values():
			if not e.open or e.capacity <= 0 or reached.has(e.a) == reached.has(e.b): continue
			reached[e.a] = true
			reached[e.b] = true
			changed = true
	return reached

static func line_state(e: Dictionary) -> String:
	# Both flags remain present in the ledger. A zero-capacity line cannot carry
	# anything even if the player closes the switch.
	if e.capacity <= 0: return "fault"
	if not e.open: return "switch"
	return "flow" if e.flow != 0 else "idle"

static func node_shortage(n: Dictionary, turn: int) -> bool:
	return turn > 0 and n.served < n.demand

static func role_of(n: Dictionary, declared: Dictionary) -> String:
	if declared.get("storage",n.buffer_capacity>0): return "storage"
	if declared.get("source",n.supply>0): return "source"
	if declared.get("load",n.demand>0): return "load"
	return "junction"

func _w(text: String, points: int) -> float:
	return ThemeDB.fallback_font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,points).x

func _fit_text(value: String, limit: float, points: int) -> String:
	if _w(value,points)<=limit: return value
	var prefix := value
	while not prefix.is_empty() and _w(prefix+"…",points)>limit: prefix=prefix.left(-1)
	return prefix+"…"

func _name_lines(value: String) -> Array:
	for font_size in [12,11]:
		if _w(value,font_size)<=CARD.x-30: return [font_size,[value]]
		var words:=value.split(" ",false)
		if words.size()>1:
			for split in range(1,words.size()):
				var first: String=" ".join(words.slice(0,split))
				var second: String=" ".join(words.slice(split))
				if _w(first,font_size)<=CARD.x-30 and _w(second,font_size)<=CARD.x-30:
					return [font_size,[first,second]]
	return [11,[_fit_text(value,CARD.x-30,11)]]

func _rect(out: Array, rect: Rect2, color: Color) -> void:
	out.append(["rect",rect,color])

func _stroke(out: Array, pts: Array, color: Color, pen: float) -> void:
	out.append(["stroke",PackedVector2Array(pts),color,pen])

func _fill(out: Array, pts: Array, color: Color) -> void:
	out.append(["fill",PackedVector2Array(pts),color])

func _text(out: Array, origin: Vector2, value: String, points: int, color: Color) -> void:
	out.append(["text",origin,value,points,color])

func _dashes(out: Array, a: Vector2, b: Vector2, ink: Color, segment: float, gap: float) -> void:
	var direction := a.direction_to(b)
	var length := a.distance_to(b)
	var at := 0.0
	while at < length:
		_stroke(out,[a+direction*at,a+direction*minf(at+segment,length)],ink,1.8)
		at += segment+gap

func station_boxes(extent: Vector2) -> Dictionary:
	var result := {}
	var ids: Array = state.get("nodes",{}).keys()
	ids.sort()
	var inset := CARD*.5 + Vector2(7,8)
	for i in ids.size():
		var id = ids[i]
		var point: Vector2
		if coordinates.has(id):
			var xy = coordinates[id]
			point = Vector2(xy[0],xy[1])
		else:
			var angle := -PI/2 + TAU * float(i) / float(ids.size())
			point = Vector2(.5+ .49*cos(angle), .5+ .49*sin(angle))
		var center := inset+point.clamp(Vector2.ZERO,Vector2.ONE)*(extent-inset*2)
		result[id] = Rect2((center-CARD*.5).round(),CARD)
	return result

func _free(box: Rect2, occupied: Array, extent: Vector2) -> bool:
	if not Rect2(Vector2.ZERO,extent).encloses(box.grow(1)): return false
	for obstacle: Rect2 in occupied:
		if obstacle.intersects(box.grow(1)): return false
	return true

# Visibility graph over the corners of unrelated plates. These are control
# points for the *drawing*, not changes to the network. A direct edge must not
# enter an unrelated station and falsely look like a connection through it.
func wire_route(edge: Dictionary, boxes: Dictionary, extent: Vector2) -> PackedVector2Array:
	var start: Vector2=boxes[edge.a].get_center()
	var finish: Vector2=boxes[edge.b].get_center()
	var obstacles: Array[Rect2]=[]
	var points: Array[Vector2]=[start,finish]
	var bounds:=Rect2(Vector2(2,2),extent-Vector2(4,4))
	for id in boxes:
		if id==edge.a or id==edge.b: continue
		var r: Rect2=boxes[id]
		obstacles.append(r.grow(2))
		var c:=r.grow(5)
		for point: Vector2 in [c.position,Vector2(c.end.x,c.position.y),c.end,Vector2(c.position.x,c.end.y)]:
			if bounds.has_point(point): points.append(point)
	if _clear_segment(start,finish,obstacles):
		return PackedVector2Array([start,finish])
	var cost:=PackedFloat32Array()
	var parent:=PackedInt32Array()
	var done:=PackedByteArray()
	cost.resize(points.size()); cost.fill(INF); cost[0]=0
	parent.resize(points.size()); parent.fill(-1)
	done.resize(points.size())
	for iteration in points.size():
		var at:=-1
		var best:=INF
		for i in points.size():
			if done[i]==0 and cost[i]<best: at=i; best=cost[i]
		if at<0: break
		if at==1:
			var route:=PackedVector2Array()
			while at>=0:
				route.insert(0,points[at]); at=parent[at]
			return route
		done[at]=1
		for i in points.size():
			if done[i]!=0 or not _clear_segment(points[at],points[i],obstacles): continue
			var next:=best+points[at].distance_to(points[i])+2.0
			if next<cost[i]: cost[i]=next; parent[i]=at
	return PackedVector2Array([start,finish])

func _clear_segment(a: Vector2,b: Vector2,obstacles: Array[Rect2]) -> bool:
	for r in obstacles:
		var lo:=0.0
		var hi:=1.0
		for axis in 2:
			var delta:=b[axis]-a[axis]
			if is_zero_approx(delta):
				if a[axis]<r.position[axis] or a[axis]>r.end[axis]: lo=2.0
			else:
				var entry: float=(r.position[axis]-a[axis])/delta
				var exit_at: float=(r.end[axis]-a[axis])/delta
				lo=maxf(lo,minf(entry,exit_at))
				hi=minf(hi,maxf(entry,exit_at))
		if lo<=hi: return false
	return true

func _sample(route: PackedVector2Array, t: float) -> Array:
	var total:=0.0
	for i in range(1,route.size()): total+=route[i-1].distance_to(route[i])
	var remaining:=total*t
	for i in range(1,route.size()):
		var d:=route[i-1].direction_to(route[i])
		var length:=route[i-1].distance_to(route[i])
		if remaining<=length or i==route.size()-1: return [route[i-1]+d*remaining,d]
		remaining-=length
	return [route[0],Vector2.RIGHT]

func _edge(out: Array, edge: Dictionary, route: PackedVector2Array) -> void:
	var kind := line_state(edge)
	for i in range(1,route.size()):
		var a:=route[i-1]
		var b:=route[i]
		match kind:
			"fault": _dashes(out,a,b,HOT,2.5,4.0)
			"switch": _dashes(out,a,b,AMBER,8.0,5.0)
			"flow": _stroke(out,[a,b],LIVE,2.8)
			_: _stroke(out,[a,b],MUTED,1.4)

func _edge_tag(out: Array, e: Dictionary, route: PackedVector2Array, occupied: Array, extent: Vector2) -> void:
	var middle:=_sample(route,.5)
	var mid: Vector2=middle[0]
	var d: Vector2=middle[1]
	var normal:=Vector2(-d.y,d.x)
	var kind := line_state(e)
	var col := HOT if kind=="fault" else (AMBER if kind=="switch" else (LIVE if kind=="flow" else MUTED))
	var label := "%d/%d" % [e.get("used",absi(e.flow)),e.capacity]
	var extra := 0 if kind=="idle" else 10
	var span := Vector2(ceilf(_w(label,11))+6+extra,15)
	var anchor := mid
	var badge := Rect2(mid-span*.5,span)
	var found := false
	for offset in [0,8,-8,15,-15,23,-23,34,-34,44,-44]:
		for t in [.5,.42,.58,.32,.68]:
			var point:=_sample(route,float(t))
			var sample: Vector2=point[0]
			var dir: Vector2=point[1]
			var side:=Vector2(-dir.y,dir.x)
			var candidate := Rect2((sample+side*float(offset)-span*.5).round(),span)
			if _free(candidate,occupied,extent):
				badge=candidate
				anchor=sample
				d=dir; normal=side
				found=true
				break
		if found: break
	if not found:
		# Only for exceptionally dense/custom graphs: never paint unreadable text
		# over station labels. Every value is still available in the named ledger.
		return
	occupied.append(badge)
	if anchor.distance_to(badge.get_center())>9.:
		_stroke(out,[anchor,badge.get_center()],SEAM,1.)
	_rect(out,badge,FIELD)
	_stroke(out,[badge.position+Vector2(1,badge.size.y-1),badge.end-Vector2(1,1)],SEAM,1.)
	var p := badge.position+Vector2(7,7)
	if kind=="flow":
		var direction := d * (1 if e.flow>0 else -1)
		_fill(out,[p+direction*4.5,p-direction*3.+normal*3.,p-direction*3.-normal*3.],col)
	elif kind=="fault" or kind=="switch":
		Glyph.stamp(out,kind,p-Vector2(5,5),10,col,1.4)
	_text(out,badge.position+Vector2(3+extra,11),label,11,col)

func _node(out: Array, n: Dictionary, box: Rect2) -> void:
	var p := box.position
	var connected := reachable.has(n.id)
	var missing := node_shortage(n,int(state.get("turn",0)))
	var declared: Dictionary = roles.get(n.id,{})
	var role := role_of(n,declared)
	var rim := HOT if missing else (LIVE if connected else AMBER)
	# Chamfered metal face with engraved gutter; status key occupies the corner.
	var points := [p,p+Vector2(CARD.x-8,0),p+Vector2(CARD.x,8),p+CARD,p+Vector2(0,44)]
	_fill(out,points,PLATE)
	_stroke(out,points+[p],rim,1.35)
	_rect(out,Rect2(p+Vector2(3,3),Vector2(23,38)),WELL)
	Glyph.stamp(out,role,p+Vector2(6,5),17,INK,1.7)
	if missing:
		Glyph.stamp(out,"shortage",p+Vector2(7,25),15,HOT,1.4)
	elif not connected:
		Glyph.stamp(out,"island",p+Vector2(7,26),15,AMBER,1.45)
	else:
		_stroke(out,[p+Vector2(8,33),p+Vector2(14,33),p+Vector2(17,30),p+Vector2(22,30)],LIVE,1.4)
	var name := str(labels.get(n.id,n.id))
	var title:=_name_lines(name)
	var lines: Array=title[1]
	if lines.size()==1: _text(out,p+Vector2(28,17),lines[0],title[0],INK)
	else:
		_text(out,p+Vector2(28,13),lines[0],title[0],INK)
		_text(out,p+Vector2(28,26),lines[1],title[0],INK)
	var stats: String
	if role=="storage":
		stats="Б %d/%d" % [n.charge,n.buffer_capacity]
		if n.demand>0:
			stats=(("%d/%d · " % [n.served,n.demand]) if state.turn>0 else ("–/%d · " % n.demand)) + stats
	elif n.demand>0:
		stats=("%d/%d" % [n.served,n.demand]) if state.turn>0 else ("запрос %d" % n.demand)
	elif role=="source": stats="+%d" % n.supply
	else: stats="в сети" if connected else "остров"
	_text(out,p+Vector2(28,39 if lines.size()>1 else 35),_fit_text(stats,CARD.x-30,11),11,rim)
	if missing and not connected:
		# Compound status: shortage triangle plus two island cuts in the icon gutter.
		_stroke(out,[p+Vector2(1,28),p+Vector2(5,24)],AMBER,1.5)
		_stroke(out,[p+Vector2(1,34),p+Vector2(5,30)],AMBER,1.5)

func paint_list(extent: Vector2) -> Array:
	var out: Array=[]
	_rect(out,Rect2(Vector2.ZERO,extent),FIELD)
	# Only two levels of instrument markings, both below data traces.
	for x in range(12,int(extent.x)-3,24):
		for y in range(11,int(extent.y)-3,24):
			_rect(out,Rect2(x,y,1,1),SEAM)
	for x in range(24,int(extent.x)-9,24):
		var length := 5 if x % 96 == 0 else 2
		for mark in [0.0,extent.y-1.0]:
			var normal := 1.0 if mark==0.0 else -1.0
			_stroke(out,[Vector2(x,mark),Vector2(x,mark+length*normal)],GRID,1.)
	for y in [4.0,extent.y-4.0]:
		var sign_y := 1.0 if y==4.0 else -1.0
		for x in [4.0,extent.x-4.0]:
			var sign_x := 1.0 if x==4.0 else -1.0
			var corner := [Vector2(x,y+5*sign_y),Vector2(x,y),Vector2(x+8*sign_x,y)]
			if preview_mode:
				# A steady two-weight instrument lamp, never a flash/strobe.
				_stroke(out,corner,Color("#4e4235"),4.0)
			_stroke(out,corner,AMBER if preview_mode else SEAM,1.5)
	if state.is_empty(): return out
	var boxes := station_boxes(extent)
	var occupied: Array = boxes.values().duplicate()
	var edges: Array = state.links.keys()
	edges.sort()
	var routes: Dictionary={}
	for id in edges:
		routes[id]=wire_route(state.links[id],boxes,extent)
		_edge(out,state.links[id],routes[id])
	for id in edges: _edge_tag(out,state.links[id],routes[id],occupied,extent)
	for id in boxes: _node(out,state.nodes[id],boxes[id])
	return out

func _draw() -> void:
	if _dirty or _last_size != size:
		_canvas = paint_list(size)
		_dirty = false
		_last_size = size
	for op: Array in _canvas:
		match op[0]:
			"rect": draw_rect(op[1],op[2])
			"stroke": draw_polyline(op[1],op[2],op[3],true)
			"fill": draw_colored_polygon(op[1],op[2])
			"text": draw_string(ThemeDB.fallback_font,op[1],op[2],HORIZONTAL_ALIGNMENT_LEFT,-1,op[3],op[4])

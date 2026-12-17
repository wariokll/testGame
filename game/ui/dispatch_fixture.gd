extends RefCounted
## Scripted rehearsal for starting dispatch.tscn by itself. This is NOT the game
## reducer: only the two switches on this exact diagram are controllable.

static func spec() -> Dictionary:
	return {
		"schema_version": 1,
		"nodes": [{"id":"plant","supply":2},{"id":"hub"},{"id":"spur"},
			{"id":"clinic","demand":2},{"id":"tank","buffer_capacity":1,"charge":1}],
		"links": [{"id":"main","a":"plant","b":"hub","capacity":2},
			{"id":"feed","a":"plant","b":"spur","capacity":2},
			{"id":"tie","a":"spur","b":"hub","capacity":2,"open":false},
			{"id":"ward","a":"hub","b":"clinic","capacity":2},
			{"id":"dock","a":"hub","b":"tank","capacity":1}],
		"timeline": [{"turn":2,"kind":"capacity","id":"main","value":0}]}

static func presentation() -> Dictionary:
	return {
		"title":"Основной ввод", "eyebrow":"УЧЕБНЫЙ СТЕНД   /   01",
		"brief":"Дайте клинике 2 ед. на каждом из двух ходов. На втором ходу основной ввод оборвётся.",
		"labels":{"plant":"ГЭС","hub":"Шины","spur":"Обход","clinic":"Клиника","tank":"Резерв",
			"main":"Основной ввод","tie":"Перемычка","ward":"Клиника","dock":"Резерв","feed":"Обход"},
		"positions":{"plant":[0,.62],"hub":[.54,.59],"spur":[.24,.04],"clinic":[1,.12],"tank":[1,.94]},
		"commands":[{"kind":"switch","id":"main","value":true},{"kind":"switch","id":"main","value":false},
			{"kind":"switch","id":"tie","value":true},{"kind":"switch","id":"tie","value":false}],
		"evaluate":Callable(load("res://ui/dispatch_fixture.gd"),"evaluate")}

static func evaluate(history: Array) -> Dictionary:
	var state: Dictionary = history.back()
	if state.turn == 0:
		return {"status":"active","reason":""}
	if state.nodes.clinic.served < 2:
		var main_reason := "основной ввод оборван" if state.links.main.capacity == 0 else "основной ввод отключён"
		return {"status":"lost","reason":"Клиника: получено %d из 2 ед.; %s, перемычка отключена." % [state.nodes.clinic.served,main_reason]}
	if state.turn == 2:
		return {"status":"won","reason":"Клиника получила 2 из 2 единиц на обоих ходах."}
	return {"status":"active","reason":""}

static func build_state(s: Dictionary) -> Dictionary:
	var built := {"schema_version":1,"turn":0,"nodes":{},"links":{},"timeline":s.timeline.duplicate(true)}
	for n in s.nodes:
		var row: Dictionary = n.duplicate(true)
		row.merge({"priority":0,"supply":0,"demand":0,"buffer_capacity":0,"charge":0,"mode":"idle","served":0})
		built.nodes[n.id] = row
	for e in s.links:
		var link: Dictionary = e.duplicate(true)
		link.merge({"open":true,"flow":0,"used":0})
		built.links[e.id] = link
	return built

static func preview(state: Dictionary, commands: Array) -> Dictionary:
	return commit(state,commands)

static func commit(state: Dictionary, commands: Array) -> Dictionary:
	var next := state.duplicate(true)
	var events := []
	next.turn += 1
	if next.turn == 2:
		next.links.main.capacity = 0
		events.append({"kind":"capacity","id":"main","turn":2,"message":"Обрыв основного ввода: пропускная способность 0."})
	if commands.size() > 2:
		return {"ok":false,"state":state,"events":[],"error":"Доступны два действия."}
	for c in commands:
		if c.get("kind") != "switch" or c.get("id") not in ["main","tie"] or typeof(c.get("value")) != TYPE_BOOL:
			return {"ok":false,"state":state,"events":[],"error":"На стенде доступны только ввод и перемычка."}
		next.links[c.id].open = c.value
	var main_on: bool = next.links.main.open and next.links.main.capacity > 0
	var bypass: bool = not main_on and next.links.tie.open
	var served := 2 if main_on or bypass else 0
	next.nodes.clinic.served = served
	for e in next.links.values():
		var transmitting: bool = (e.id=="main" and main_on) or (e.id in ["feed","tie"] and bypass) or (e.id=="ward" and served>0)
		e.flow = 2 if transmitting else 0
		e.used = e.flow
	if served < 2:
		events.append({"kind":"shortage","id":"clinic","turn":next.turn,"message":"Клиника отделена от ГЭС: оба пути не проводят ток."})
	return {"ok":true,"state":next,"events":events,"error":""}

extends RefCounted
## Pure, integer turn reducer. No SceneTree, clock, RNG or global mutable data.

const VERSION := 1
const MAX_VALUE := 1000000
const MODES := ["idle", "charge", "discharge"]
const NODE_NUMBERS := ["supply", "demand", "priority", "buffer_capacity", "charge"]
const NODE_KEYS := ["id", "supply", "demand", "priority", "buffer_capacity", "charge", "mode", "served"]
const LINK_KEYS := ["id", "a", "b", "capacity", "open", "flow", "used"]

# Godot's JSON parser returns floats even for integers. Normalize only exact,
# finite values in the documented small range, never silently round quantity.
static func _integer(v, low := 0, high := MAX_VALUE) -> bool:
	return (typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT) and v >= low and v <= high and int(v) == v


static func _id(v) -> bool:
	return typeof(v) == TYPE_STRING and not v.strip_edges().is_empty()


static func _ids(map: Dictionary) -> Array:
	var result := map.keys()
	result.sort()
	return result


static func _node(row: Dictionary) -> Dictionary:
	if not _id(row.get("id")):
		return {}
	var n := {"id": row.id, "served": 0}
	for key in NODE_NUMBERS:
		var v = row.get(key, 0)
		if not _integer(v):
			return {}
		n[key] = int(v)
	n.mode = row.get("mode", "idle")
	if not MODES.has(n.mode) or n.charge > n.buffer_capacity or (n.buffer_capacity == 0 and n.mode != "idle"):
		return {}
	return n


static func _link(row: Dictionary, nodes: Dictionary) -> Dictionary:
	if not _id(row.get("id")) or not nodes.has(row.get("a")) or not nodes.has(row.get("b")):
		return {}
	if row.a == row.b or not _integer(row.get("capacity")) or typeof(row.get("open", true)) != TYPE_BOOL:
		return {}
	return {"id": row.id, "a": row.a, "b": row.b, "capacity": int(row.capacity),
		"open": row.get("open", true), "flow": 0, "used": 0}


static func _timeline(rows: Array, nodes: Dictionary, links: Dictionary) -> Dictionary:
	# Return a wrapper to distinguish valid [] from invalid rows.
	var result := []
	var seen := {}
	for row in rows:
		if typeof(row) != TYPE_DICTIONARY or not row.has_all(["turn", "kind", "id", "value"]):
			return {}
		if not _integer(row.turn, 1) or not _integer(row.value):
			return {}
		if row.kind == "capacity":
			if not links.has(row.id):
				return {}
		elif row.kind in ["demand", "supply"]:
			if not nodes.has(row.id):
				return {}
		else:
			return {}
		var t := int(row.turn)
		var key := JSON.stringify([t, row.kind, row.id])
		if seen.has(key):
			return {}
		seen[key] = true
		result.append({"turn": t, "kind": row.kind, "id": row.id, "value": int(row.value)})
	result.sort_custom(func(x, y):
		if x.turn != y.turn:
			return x.turn < y.turn
		if x.kind != y.kind:
			return x.kind < y.kind
		return x.id < y.id)
	return {"rows": result}


static func build_state(spec: Dictionary) -> Dictionary:
	if not _integer(spec.get("schema_version"), VERSION, VERSION):
		return {}
	if typeof(spec.get("nodes")) != TYPE_ARRAY or spec.nodes.is_empty() or typeof(spec.get("links")) != TYPE_ARRAY:
		return {}
	if typeof(spec.get("timeline", [])) != TYPE_ARRAY:
		return {}
	var nodes := {}
	for row in spec.nodes:
		if typeof(row) != TYPE_DICTIONARY:
			return {}
		var n := _node(row)
		if n.is_empty() or nodes.has(n.id):
			return {}
		nodes[n.id] = n
	var links := {}
	for row in spec.links:
		if typeof(row) != TYPE_DICTIONARY:
			return {}
		var edge := _link(row, nodes)
		if edge.is_empty() or links.has(edge.id):
			return {}
		links[edge.id] = edge
	var events := _timeline(spec.get("timeline", []), nodes, links)
	if events.is_empty():
		return {}
	return {"schema_version": VERSION, "turn": 0, "nodes": nodes, "links": links, "timeline": events.rows}


# Validate imported snapshots and rebuild owned dictionaries in one pass. Missing
# snapshot fields must NOT receive map defaults (e.g. lost charge on restore).
static func _snapshot(s: Dictionary) -> Dictionary:
	if not _integer(s.get("schema_version"), VERSION, VERSION) or not _integer(s.get("turn")):
		return {}
	if typeof(s.get("nodes")) != TYPE_DICTIONARY or s.nodes.is_empty() or typeof(s.get("links")) != TYPE_DICTIONARY or typeof(s.get("timeline")) != TYPE_ARRAY:
		return {}
	var nodes := {}
	for key in s.nodes:
		var row = s.nodes[key]
		if typeof(row) != TYPE_DICTIONARY or not row.has_all(NODE_KEYS) or row.id != key:
			return {}
		var n := _node(row)
		if n.is_empty() or not _integer(row.served, 0, n.demand):
			return {}
		n.served = int(row.served)
		nodes[key] = n
	var links := {}
	for key in s.links:
		var row = s.links[key]
		if typeof(row) != TYPE_DICTIONARY or not row.has_all(LINK_KEYS) or row.id != key:
			return {}
		var e := _link(row, nodes)
		if e.is_empty() or not _integer(row.used, 0, e.capacity):
			return {}
		if not _integer(row.flow, -int(row.used), int(row.used)) or (not e.open and row.used != 0):
			return {}
		if (int(row.used) - int(row.flow)) % 2 != 0:
			return {}
		e.used = int(row.used)
		e.flow = int(row.flow)
		links[key] = e
	var entries := _timeline(s.timeline, nodes, links)
	if entries.is_empty():
		return {}
	return {"schema_version": VERSION, "turn": int(s.turn), "nodes": nodes, "links": links, "timeline": entries.rows}


static func preview(state: Dictionary, commands: Array) -> Dictionary:
	return _step(state, commands)


static func commit(state: Dictionary, commands: Array) -> Dictionary:
	return _step(state, commands)


static func _reject(state: Dictionary, why: String) -> Dictionary:
	return {"ok": false, "state": state.duplicate(true), "events": [], "error": why}


static func _emit(events: Array, t: int, kind: String, id: String, message: String, data := {}) -> void:
	var record := {"kind": kind, "id": id, "turn": t, "message": message}
	record.merge(data)
	events.append(record)


static func _command(s: Dictionary, cmd, events: Array) -> String:
	if typeof(cmd) != TYPE_DICTIONARY or not cmd.has_all(["kind", "id", "value"]) or not _id(cmd.id):
		return "Команда требует kind, id и value."
	var target: Dictionary
	var field: String
	var v = cmd.value
	match cmd.kind:
		"switch":
			if not s.links.has(cmd.id) or typeof(v) != TYPE_BOOL:
				return "Переключателю нужны существующая связь и true/false."
			target = s.links[cmd.id]
			field = "open"
		"buffer":
			if not s.nodes.has(cmd.id) or s.nodes[cmd.id].buffer_capacity == 0 or not MODES.has(v):
				return "Указан неверный накопитель или режим."
			target = s.nodes[cmd.id]
			field = "mode"
		"priority":
			if not s.nodes.has(cmd.id) or not _integer(v):
				return "Приоритет требует существующий узел и целое число в допустимых пределах."
			target = s.nodes[cmd.id]
			field = "priority"
			v = int(v)
		_:
			return "Неизвестный вид команды."
	var old = target[field]
	target[field] = v
	var label := {"switch": "Состояние линии", "buffer": "Режим накопителя", "priority": "Приоритет"}
	_emit(events, s.turn, "action", cmd.id, "%s %s: %s → %s." % [label[cmd.kind], cmd.id, old, v],
		{"action": cmd.kind, "before": old, "after": v})
	return ""


static func _step(input: Dictionary, commands: Array) -> Dictionary:
	if commands.size() > 2:
		return _reject(input, "За ход доступны не более двух действий.")
	var s := _snapshot(input)
	if s.is_empty():
		return _reject(input, "Несовместимый или повреждённый снимок сети (нужна схема 1).")
	if s.turn >= MAX_VALUE:
		return _reject(input, "Достигнут предел номера хода.")
	s.turn += 1
	var events := []
	var labels := {"capacity": "Пропускная способность", "demand": "Спрос", "supply": "Подача"}
	for e in s.timeline:
		if e.turn > s.turn:
			break
		if e.turn != s.turn:
			continue
		var target = s.links[e.id] if e.kind == "capacity" else s.nodes[e.id]
		var old = target[e.kind]
		target[e.kind] = e.value
		_emit(events, s.turn, "timeline", e.id, "%s %s: %d → %d." % [labels[e.kind], e.id, old, e.value],
			{"change": e.kind, "before": old, "after": e.value})
	for cmd in commands:
		var err := _command(s, cmd, events)
		if not err.is_empty():
			return _reject(input, err)
	_dispatch(s, events)
	return {"ok": true, "state": s, "events": events, "error": ""}


static func _dispatch(s: Dictionary, events: Array) -> void:
	var order := _ids(s.nodes)
	order.sort_custom(func(a, b):
		var pa: int = s.nodes[a].priority
		var pb: int = s.nodes[b].priority
		return (a < b) if pa == pb else pa > pb)
	var adj := {}
	var generation := {}
	var reserves := {}
	for id in order:
		var n = s.nodes[id]
		n.served = 0
		adj[id] = []
		generation[id] = n.supply
		reserves[id] = n.charge if n.mode == "discharge" else 0
	for key in _ids(s.links):
		var e = s.links[key]
		e.flow = 0
		e.used = 0
		adj[e.a].append(key)
		adj[e.b].append(key)
	for id in order:
		var n = s.nodes[id]
		if n.demand == 0:
			continue
		n.served = _draw(s, id, n.demand, generation, adj, false, events)
		n.served += _draw(s, id, n.demand - n.served, reserves, adj, true, events)
		if n.served < n.demand:
			_shortage(s, id, adj, generation, reserves, events)
		else:
			_emit(events, s.turn, "served", id, "%s: поставлено %d из %d." % [id, n.served, n.demand],
				{"served": n.served, "demand": n.demand})
	for id in order:
		var n = s.nodes[id]
		if n.mode != "charge" or n.charge == n.buffer_capacity:
			continue
		var amount := _draw(s, id, n.buffer_capacity - n.charge, generation, adj, false, events)
		n.charge += amount
		_emit(events, s.turn, "charge", id, "%s: накоплено +%d; запас %d/%d." % [id, amount, n.charge, n.buffer_capacity],
			{"amount": amount, "charge": n.charge, "capacity": n.buffer_capacity})


# Find closest available donor by BFS from sink (neighbors ordered by line ID).
# prev[donor] points DOWNSTREAM to the sink. Physical capacity is shared in
# both directions. Earlier transfers remain reserved; this is not max-flow.
static func _trace(s: Dictionary, sink: String, supply: Dictionary, adj: Dictionary, ignore_limits: bool) -> Dictionary:
	var queue := [sink]
	var prev := {sink: ""}
	var index := 0
	while index < queue.size():
		var at: String = queue[index]
		index += 1
		if supply[at] > 0:
			return {"donor": at, "prev": prev}
		for key in adj[at]:
			var e = s.links[key]
			if not ignore_limits and (not e.open or e.used >= e.capacity):
				continue
			var other: String = e.b if e.a == at else e.a
			if not prev.has(other):
				prev[other] = key
				queue.append(other)
	return {}


static func _draw(s: Dictionary, sink: String, wanted: int, supply: Dictionary, adj: Dictionary, from_buffer: bool, events: Array) -> int:
	var total := 0
	while total < wanted:
		var path := _trace(s, sink, supply, adj, false)
		if path.is_empty():
			break
		var donor: String = path.donor
		var at := donor
		var amount := mini(wanted - total, supply[donor])
		while at != sink:
			var e = s.links[path.prev[at]]
			amount = mini(amount, e.capacity - e.used)
			at = e.a if at == e.b else e.b
		at = donor
		while at != sink:
			var e = s.links[path.prev[at]]
			e.used += amount
			e.flow += amount if at == e.a else -amount
			at = e.a if at == e.b else e.b
		supply[donor] -= amount
		total += amount
		if from_buffer:
			s.nodes[donor].charge -= amount
			_emit(events, s.turn, "discharge", donor, "%s: из запаса %d для %s." % [donor, amount, sink],
				{"amount": amount, "to": sink, "charge": s.nodes[donor].charge})
	return total


# Diagnostic witness: an actual path to a source with remaining energy if
# capacity/switches are ignored. Show a blocked line ON THAT path, not an
# arbitrary saturated line elsewhere, nor a promise that one edit fixes it.
static func _shortage(s: Dictionary, id: String, adj: Dictionary, generation: Dictionary, reserves: Dictionary, events: Array) -> void:
	var available := {}
	for key in generation:
		available[key] = generation[key] + reserves[key]
	var path := _trace(s, id, available, adj, true)
	var cause := "supply"
	var blocker := ""
	var reason := "в этой части сети не осталось доступной подачи или запаса в режиме разряда"
	if not path.is_empty():
		var at: String = path.donor
		while at != id:
			var e = s.links[path.prev[at]]
			if not e.open or e.used >= e.capacity:
				blocker = e.id
				if not e.open:
					cause = "switch"
					reason = "на пути от %s отключена связь %s" % [path.donor, e.id]
				elif e.capacity == 0:
					cause = "outage"
					reason = "на пути от %s связь %s не пропускает поток (ёмкость 0)" % [path.donor, e.id]
				else:
					cause = "capacity"
					reason = "на пути от %s исчерпана ёмкость %s (%d/%d)" % [path.donor, e.id, e.used, e.capacity]
				break
			at = e.a if at == e.b else e.b
	var n = s.nodes[id]
	_emit(events, s.turn, "shortage", id, "%s: поставлено %d из %d; %s." % [id, n.served, n.demand, reason],
		{"served": n.served, "demand": n.demand, "cause": cause, "link": blocker})

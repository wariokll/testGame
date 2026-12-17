extends RefCounted
## Pure objective evaluator over a prefix of committed Grid v1 snapshots.
## The caller owns history and replaces it on reset. Never pass a preview.

const GRID_VERSION := 1
const GRID_LIMIT := 1000000
# Keep objective thresholds round-trip safe through Godot's float JSON parser.
const TOTAL_LIMIT := 9007199254740991


static func _integer(value, low: int, high: int) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and value >= low and value <= high and int(value) == value


static func _id(value) -> bool:
	return typeof(value) == TYPE_STRING and not value.strip_edges().is_empty()


static func _out(status: String, reason: String) -> Dictionary:
	return {"status": status, "reason": reason}


static func _invalid(reason: String) -> Dictionary:
	return _out("lost", "Ошибка контракта: " + reason)


static func _check_objective(goal, node_ids: Dictionary, horizon: int) -> String:
	if typeof(goal) != TYPE_DICTIONARY or typeof(goal.get("kind")) != TYPE_STRING:
		return "отсутствует вид цели."
	match goal.kind:
		"served_at", "served_total":
			if not _id(goal.get("node")) or not node_ids.has(goal.node):
				return "ссылка на неизвестный узел."
			if goal.kind == "served_at":
				if not _integer(goal.get("turn"), 1, horizon):
					return "ход цели вне срока контракта."
				if not _integer(goal.get("min"), 0, GRID_LIMIT):
					return "неверный минимум поставки за ход."
			elif not _integer(goal.get("min"), 0, TOTAL_LIMIT):
				return "неверный минимум суммарной поставки."
		"unserved_total":
			if not _integer(goal.get("max"), 0, TOTAL_LIMIT):
				return "неверный предел недопоставки."
		_:
			return "неизвестный вид цели «%s»." % goal.kind
	return ""


static func _check_snapshot(snapshot: Dictionary, node_ids: Dictionary, turn: int) -> String:
	if not _integer(snapshot.get("schema_version"), GRID_VERSION, GRID_VERSION):
		return "снимок хода %d не соответствует схеме сети 1." % turn
	if typeof(snapshot.get("nodes")) != TYPE_DICTIONARY or snapshot.nodes.size() != node_ids.size():
		return "в снимке хода %d неполный или неверный состав узлов." % turn
	for id in node_ids:
		var row = snapshot.nodes.get(id)
		if typeof(row) != TYPE_DICTIONARY or row.get("id") != id:
			return "в снимке хода %d нет записи узла «%s»." % [turn, id]
		if not _integer(row.get("demand"), 0, GRID_LIMIT) or not _integer(row.get("served"), 0, int(row.demand)):
			return "в снимке хода %d неверные спрос или поставка для «%s»." % [turn, id]
	return ""


## Supports an optional initial turn 0, then exactly contiguous committed turns.
## Turns after the horizon are irrelevant; the outcome is fixed at the deadline.
## Only the scoring projection (turn, version, nodes/id/demand/served) is read.
static func evaluate(spec: Dictionary, committed_snapshots: Array) -> Dictionary:
	if not _integer(spec.get("horizon"), 1, GRID_LIMIT):
		return _invalid("срок должен быть целым числом ходов от 1 до %d." % GRID_LIMIT)
	if typeof(spec.get("nodes")) != TYPE_ARRAY or spec.nodes.is_empty():
		return _invalid("нет списка узлов сценария.")
	if typeof(spec.get("objectives")) != TYPE_ARRAY or spec.objectives.is_empty():
		return _invalid("нет целей сценария.")
	var horizon := int(spec.horizon)
	var node_ids := {}
	for row in spec.nodes:
		if typeof(row) != TYPE_DICTIONARY or not _id(row.get("id")) or node_ids.has(row.id):
			return _invalid("неверный или повторный ID узла сценария.")
		node_ids[row.id] = true
	var objectives: Array = spec.objectives
	for i in range(objectives.size()):
		var err := _check_objective(objectives[i], node_ids, horizon)
		if not err.is_empty():
			return _invalid("цель %d: %s" % [i + 1, err])

	var checkpoints := {}
	for goal in objectives:
		if goal.kind == "served_at":
			var turn := int(goal.turn)
			if not checkpoints.has(turn):
				checkpoints[turn] = {}
			checkpoints[turn][goal.node] = 0

	var last := 0
	var total := {}
	for id in node_ids:
		total[id] = 0
	var unserved := 0
	for i in range(committed_snapshots.size()):
		# Do not include an accidentally continued simulation past the deadline.
		if last == horizon:
			break
		var snapshot = committed_snapshots[i]
		if typeof(snapshot) != TYPE_DICTIONARY or not _integer(snapshot.get("turn"), 0, GRID_LIMIT):
			return _invalid("некорректный снимок №%d." % [i + 1])
		var turn := int(snapshot.turn)
		if turn != last + 1 and not (i == 0 and turn == 0):
			return _invalid("пропуск, повтор или неверный порядок ходов у снимка №%d." % [i + 1])
		var err := _check_snapshot(snapshot, node_ids, turn)
		if not err.is_empty():
			return _invalid(err)
		if turn == 0:
			continue
		for id in node_ids:
			var row: Dictionary = snapshot.nodes[id]
			var served := int(row.served)
			if checkpoints.has(turn) and checkpoints[turn].has(id):
				checkpoints[turn][id] = served
			total[id] += served
			unserved += int(row.demand) - served
		last = turn

	# Failures on earlier turns remain evidence, but this prototype deliberately
	# finishes the full timeline so players can see downstream consequences.
	if last < horizon:
		return _out("active", "Ходов выполнено %d из %d." % [last, horizon])
	for goal in objectives:
		match goal.kind:
			"served_at":
				var turn := int(goal.turn)
				if checkpoints[turn][goal.node] < int(goal.min):
					return _out("lost", "Ход %d: «%s» получил %d, требуется минимум %d." % [turn, goal.node, checkpoints[turn][goal.node], int(goal.min)])
			"served_total":
				if total[goal.node] < int(goal.min):
					return _out("lost", "«%s» получил за контракт %d, требуется минимум %d." % [goal.node, total[goal.node], int(goal.min)])
			"unserved_total":
				if unserved > int(goal.max):
					return _out("lost", "Недопоставка %d превысила лимит %d." % [unserved, int(goal.max)])
	return _out("won", "Все цели выполнены за %d ходов." % horizon)

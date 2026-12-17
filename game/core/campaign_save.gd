extends RefCounted
## Local per-slot campaign checkpoints. Simulation always comes from Grid v1.

const Grid = preload("res://core/grid_sim.gd")
const Mission = preload("res://core/mission_eval.gd")
const SCHEMA_VERSION := 1
# Bump if identical authored data / commands can produce different results.
const RULES_REVISION := 1
const SAVE_PATH := "user://contour_campaign.json"
const MAX_BYTES := 4 * 1024 * 1024
const MAX_JSON_INTEGER := 9007199254740991
const SAVE_KEYS := ["schema_version", "campaign_id", "scenario_id", "seed", "content_hash", "completed", "turns"]


static func _integer(value, low: int, high: int) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and value >= low and value <= high and int(value) == value


static func _id(value) -> bool:
	return typeof(value) == TYPE_STRING and not value.strip_edges().is_empty()


static func _error(code: String, message: String) -> Dictionary:
	return {"ok": false, "code": code, "error": message, "progress": {}, "state": {},
		"history": [], "events": [], "outcome": {}}


static func _success(data: Dictionary) -> Dictionary:
	return {"ok": true, "code": "", "error": "", "progress": data.progress, "state": data.state,
		"history": data.history, "events": data.events, "outcome": data.outcome}


# The content API is JSON-native; reject Variants that JSON.stringify would
# silently coerce to strings, and bound depth before recursing.
static func _json_value(value, depth := 0) -> bool:
	if depth > 64:
		return false
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_STRING:
			return true
		TYPE_INT, TYPE_FLOAT:
			return is_finite(float(value)) and absf(float(value)) <= MAX_JSON_INTEGER
		TYPE_ARRAY:
			for item in value:
				if not _json_value(item, depth + 1):
					return false
		TYPE_DICTIONARY:
			for key in value:
				if typeof(key) != TYPE_STRING or not _json_value(value[key], depth + 1):
					return false
		_:
			return false
	return true


static func _hash(manifest: Dictionary, specs: Dictionary) -> String:
	return JSON.stringify({"rules_revision": RULES_REVISION, "manifest": manifest, "specs": specs},
		"", true, true).sha256_text()


static func prepare(manifest: Dictionary, specs_by_id: Dictionary) -> Dictionary:
	if not _json_value(manifest) or not _json_value(specs_by_id):
		return _error("invalid_content", "Кампания должна состоять из конечных JSON-данных.")
	if not _integer(manifest.get("schema_version"), 1, 1) or not _id(manifest.get("id")):
		return _error("invalid_content", "Неверная версия или ID кампании.")
	if typeof(manifest.get("scenarios")) != TYPE_ARRAY or manifest.scenarios.is_empty():
		return _error("invalid_content", "Нет упорядоченного списка контрактов.")
	if manifest.scenarios.size() != specs_by_id.size():
		return _error("invalid_content", "Неполный или избыточный набор контрактов кампании.")
	var seen := {}
	for id in manifest.scenarios:
		if not _id(id) or seen.has(id) or not specs_by_id.has(id):
			return _error("invalid_content", "Отсутствующий или повторный ID контракта в кампании.")
		seen[id] = true
		var spec = specs_by_id[id]
		if typeof(spec) != TYPE_DICTIONARY or spec.get("id") != id:
			return _error("invalid_content", "ID контракта «%s» не совпадает с каталогом." % id)
		if not _integer(spec.get("seed", 0), 0, MAX_JSON_INTEGER):
			return _error("invalid_content", "Неверный seed контракта «%s»." % id)
		if Grid.build_state(spec).is_empty():
			return _error("invalid_content", "Неверная сеть контракта «%s»." % id)
		var objectives := Mission.evaluate(spec, [])
		if objectives.status != "active":
			return _error("invalid_content", "«%s»: %s" % [id, objectives.reason])
	# Normalize the representation once (e.g. int vs JSON-decoded float).
	var canonical = JSON.parse_string(JSON.stringify({"manifest": manifest, "specs": specs_by_id}, "", true, true))
	var content := {"manifest": canonical.manifest, "specs": canonical.specs, "hash": _hash(canonical.manifest, canonical.specs)}
	return {"ok": true, "content": content, "code": "", "error": ""}


static func _check_content(content: Dictionary) -> Dictionary:
	if typeof(content.get("manifest")) != TYPE_DICTIONARY or typeof(content.get("specs")) != TYPE_DICTIONARY:
		return _error("invalid_content", "Контент кампании не подготовлен.")
	var checked := prepare(content.manifest, content.specs)
	if not checked.ok:
		return checked
	if checked.content.hash != content.get("hash"):
		return _error("invalid_content", "Проверенный контент кампании был изменён.")
	return checked


static func _seed(content: Dictionary, id: String) -> int:
	return int(content.specs[id].get("seed", 0)) if not id.is_empty() else 0


static func new_progress(content: Dictionary) -> Dictionary:
	var check := _check_content(content)
	if not check.ok:
		return {}
	var id: String = check.content.manifest.scenarios[0]
	return {"schema_version": SCHEMA_VERSION, "campaign_id": check.content.manifest.id,
		"scenario_id": id, "seed": _seed(check.content, id), "content_hash": check.content.hash,
		"completed": [], "turns": []}


static func _turn_commands(commands) -> bool:
	if typeof(commands) != TYPE_ARRAY or commands.size() > 2:
		return false
	for command in commands:
		if typeof(command) != TYPE_DICTIONARY or command.size() != 3 or not command.has_all(["kind", "id", "value"]):
			return false
		if not _id(command.kind) or not _id(command.id):
			return false
		if typeof(command.value) not in [TYPE_BOOL, TYPE_STRING, TYPE_INT, TYPE_FLOAT]:
			return false
	return true


# Rebuild the save envelope and decisions with integer numeric fields after
# successful validation, so a freshly loaded checkpoint equals a live one.
static func _normalized_commands(commands: Array) -> Array:
	var result := []
	for cmd in commands:
		result.append({"kind": cmd.kind, "id": cmd.id, "value": int(cmd.value) if cmd.kind == "priority" else cmd.value})
	return result


static func _normalized_turns(turns: Array) -> Array:
	var result := []
	for commands in turns:
		result.append(_normalized_commands(commands))
	return result


static func _normalized_progress(progress: Dictionary) -> Dictionary:
	var done := []
	for entry in progress.completed:
		done.append({"scenario_id": entry.scenario_id, "turns": _normalized_turns(entry.turns)})
	return {"schema_version": SCHEMA_VERSION, "campaign_id": progress.campaign_id,
		"scenario_id": progress.scenario_id, "seed": int(progress.seed), "content_hash": progress.content_hash,
		"completed": done, "turns": _normalized_turns(progress.turns)}


static func _replay(spec: Dictionary, turns: Array) -> Dictionary:
	if turns.size() > int(spec.horizon):
		return _error("invalid_progress", "В контракте «%s» ходы после срока." % spec.id)
	var current := Grid.build_state(spec)
	var history := [current]
	var events := []
	for i in range(turns.size()):
		if not _turn_commands(turns[i]):
			return _error("invalid_action", "«%s», ход %d: повреждённый список действий." % [spec.id, i + 1])
		var result := Grid.commit(current, turns[i])
		if not result.ok:
			return _error("invalid_action", "«%s», ход %d: %s" % [spec.id, i + 1, result.error])
		current = result.state
		history.append(current)
		events = result.events
	return {"ok": true, "state": current, "history": history, "events": events, "outcome": Mission.evaluate(spec, history)}


static func restore(content: Dictionary, progress: Dictionary) -> Dictionary:
	var check := _check_content(content)
	if not check.ok:
		return check
	return _restore_prepared(check.content, progress)


static func _restore_prepared(content: Dictionary, progress: Dictionary) -> Dictionary:
	if not _integer(progress.get("schema_version"), 0, MAX_JSON_INTEGER):
		return _error("invalid_progress", "У сохранения нет корректного номера версии.")
	if int(progress.schema_version) != SCHEMA_VERSION:
		return _error("incompatible_version", "Эта версия сохранения не поддерживается.")
	if not progress.has_all(SAVE_KEYS) or progress.size() != SAVE_KEYS.size():
		return _error("invalid_progress", "Неполные или неизвестные поля сохранения.")
	if progress.campaign_id != content.manifest.id or progress.content_hash != content.hash:
		return _error("content_mismatch", "Сохранение относится к другой кампании или версии её данных.")
	if typeof(progress.scenario_id) != TYPE_STRING or typeof(progress.completed) != TYPE_ARRAY or typeof(progress.turns) != TYPE_ARRAY:
		return _error("invalid_progress", "Неверное описание текущего контракта или истории.")
	var ids: Array = content.manifest.scenarios
	var count: int = progress.completed.size()
	if count > ids.size():
		return _error("invalid_progress", "В истории слишком много завершённых контрактов.")
	var expected: String = ids[count] if count < ids.size() else ""
	if progress.scenario_id != expected:
		return _error("invalid_progress", "Текущий контракт не следует за завершёнными в списке кампании.")
	if not _integer(progress.seed, 0, MAX_JSON_INTEGER) or int(progress.seed) != _seed(content, expected):
		return _error("invalid_progress", "Seed не соответствует текущему контракту.")
	for i in range(count):
		var entry = progress.completed[i]
		var id: String = ids[i]
		if typeof(entry) != TYPE_DICTIONARY or entry.size() != 2 or entry.get("scenario_id") != id or typeof(entry.get("turns")) != TYPE_ARRAY:
			return _error("invalid_progress", "Нарушен порядок завершённых контрактов (ожидался «%s»)." % id)
		var result := _replay(content.specs[id], entry.turns)
		if not result.ok:
			return result
		if result.outcome.status != "won":
			return _error("invalid_progress", "В истории нет подтверждённой победы в контракте «%s»." % id)

	if expected.is_empty():
		if not progress.turns.is_empty():
			return _error("invalid_progress", "Неожиданные ходы после окончания кампании.")
		return _success({"progress": _normalized_progress(progress), "state": {}, "history": [], "events": [],
			"outcome": {"status": "complete", "reason": "Все контракты кампании выполнены."}})
	var result := _replay(content.specs[expected], progress.turns)
	if not result.ok:
		return result
	result.progress = _normalized_progress(progress)
	return _success(result)


## Append only an accepted turn. A loss is a valid checkpoint, not an I/O error.
static func confirm(content: Dictionary, progress: Dictionary, commands: Array) -> Dictionary:
	var current := restore(content, progress)
	if not current.ok:
		return current
	if current.outcome.status != "active":
		return _error("not_active", "Нельзя подтвердить ход после завершения контракта.")
	if not _turn_commands(commands):
		return _error("invalid_action", "Неверный список действий.")
	var result := Grid.commit(current.state, commands)
	if not result.ok:
		return _error("invalid_action", result.error)
	var id: String = progress.scenario_id
	current.progress.turns.append(_normalized_commands(commands))
	current.state = result.state
	current.history.append(result.state)
	current.events = result.events
	current.outcome = Mission.evaluate(content.specs[id], current.history)
	return current


static func _switch_to(content: Dictionary, progress: Dictionary) -> Dictionary:
	var ids: Array = content.manifest.scenarios
	var index: int = progress.completed.size()
	progress.scenario_id = ids[index] if index < ids.size() else ""
	progress.seed = _seed(content, progress.scenario_id)
	progress.turns = []
	return restore(content, progress)


static func advance(content: Dictionary, progress: Dictionary) -> Dictionary:
	var current := restore(content, progress)
	if not current.ok:
		return current
	if current.outcome.status != "won":
		return _error("not_won", "Следующий контракт открывается только после победы.")
	current.progress.completed.append({"scenario_id": current.progress.scenario_id, "turns": current.progress.turns})
	return _switch_to(content, current.progress)


static func reset_current(content: Dictionary, progress: Dictionary) -> Dictionary:
	var current := restore(content, progress)
	if not current.ok:
		return current
	if current.outcome.status == "complete":
		return _error("not_active", "После финала нет текущего контракта для перезапуска.")
	return _switch_to(content, current.progress)


static func previous(content: Dictionary, progress: Dictionary) -> Dictionary:
	var current := restore(content, progress)
	if not current.ok:
		return current
	if current.progress.completed.is_empty():
		return _error("no_previous", "Предыдущего контракта ещё нет.")
	current.progress.completed.pop_back()
	return _switch_to(content, current.progress)


# Runtime path is a flat filename inside the private Godot user directory.
# No res:// or raw paths, nor path fragments taken from a checkpoint.
static func _path_ok(path: String) -> bool:
	if not path.begins_with("user://"):
		return false
	var name := path.trim_prefix("user://")
	if name.length() <= 5 or name.length() > 120 or not name.ends_with(".json"):
		return false
	for ch in name:
		if not "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-.".contains(ch):
			return false
	return not name.begins_with(".")


static func _load_candidate(content: Dictionary, path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		if DirAccess.dir_exists_absolute(path):
			return _error("io", "Вместо файла сохранения найден каталог.")
		return _error("missing", "Сохранение ещё не создано.")
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _error("io", "Не удалось открыть сохранение.")
	var size := file.get_length()
	if size < 2 or size > MAX_BYTES:
		return _error("corrupt_json", "Некорректный размер файла сохранения.")
	var bytes := file.get_buffer(size)
	file.close()
	if bytes.size() != size:
		return _error("io", "Сохранение прочитано не полностью.")
	var parser := JSON.new()
	if parser.parse(bytes.get_string_from_utf8()) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _error("corrupt_json", "JSON сохранения повреждён; исходный файл оставлен без изменений.")
	return restore(content, parser.data)


static func _occupied(path: String) -> bool:
	return FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)


static func _recovery_hint(path: String) -> String:
	return "Если ошибка сохраняется, закройте все экземпляры игры. В папке сохранений сначала сохраните копии «%s» и «%s.previous». Инструкция: CAMPAIGN_SAVE.md." % [path.get_file(),path.get_file()]


static func load_file(content: Dictionary, path := SAVE_PATH) -> Dictionary:
	if not _path_ok(path):
		return _error("invalid_path", "Сохранение должно быть JSON-файлом в user://.")
	var primary := _load_candidate(content,path)
	if primary.ok or primary.code not in ["missing","io"] or DirAccess.dir_exists_absolute(path):
		return primary
	# On Windows Godot's replace removes an existing target before rename.
	# During a portable swap, readers may briefly see only the old checkpoint.
	var old := _load_candidate(content,path+".previous")
	if old.ok:
		old.warning = "Открыта последняя сохранённая копия. Если запись занята, дождитесь её завершения."
		return old
	# A writer may have installed the new primary and removed the sidecar
	# between the two read attempts. No read ever creates or cleans files.
	var retry := _load_candidate(content,path)
	if retry.ok or retry.code not in ["missing","io"]:
		return retry
	if old.code != "missing":
		return _error("recovery_required","Не читается резервная точка. "+_recovery_hint(path))
	return primary if primary.code=="io" and retry.code=="missing" else retry


static func _acquire_write_lock(path: String) -> Dictionary:
	# Do not test existence before acquiring. Both backends perform one
	# exclusive OS mkdir: POSIX mkdir / Windows CreateDirectoryW.
	var lock := path+".lock"
	var result := DirAccess.make_dir_absolute(lock)
	if result==OK:
		return {"ok":true,"lock":lock}
	if result==ERR_ALREADY_EXISTS or _occupied(lock):
		return _error("write_busy","Слот занят другим экземпляром игры или не был освобождён после сбоя. "+_recovery_hint(path))
	return _error("io","Не удалось создать блокировку записи. Исходная точка не изменена.")


static func _save_locked(content: Dictionary, ready: Dictionary, previous: Dictionary, path: String) -> Dictionary:
	var backup := path+".previous"
	if _occupied(backup):
		return _error("recovery_required","Найдена резервная точка после прерванной записи. "+_recovery_hint(path))
	var old := _load_candidate(content,path)
	if not old.ok and old.code!="missing":
		return old
	if old.ok != (not previous.is_empty()) or (old.ok and old.progress!=previous):
		return _error("stale_checkpoint","Этот экземпляр открыл более раннюю точку. Загрузите последнее сохранение; эта попытка записи не применена.")
	var data := (JSON.stringify(ready.progress,"",true,true)+"\n").to_utf8_buffer()
	if data.size()>MAX_BYTES:
		return _error("io","Сохранение превысило допустимый размер.")
	var temp := "%s.tmp-%d-%d" % [path,OS.get_process_id(),Time.get_ticks_usec()]
	var file := FileAccess.open(temp,FileAccess.WRITE)
	if file==null:
		return _error("io","Не удалось создать временное сохранение.")
	var wrote := file.store_buffer(data)
	file.flush()
	var write_error := file.get_error()
	file.close()
	if not wrote or write_error!=OK:
		DirAccess.remove_absolute(temp)
		return _error("io","Не удалось записать временное сохранение; предыдущее оставлено без изменений.")
	# Never rename onto an existing target. On Windows this matters even
	# when MoveFile subsequently fails after target deletion. While the
	# primary is absent, readonly readers recover the old bytes above.
	if old.ok and DirAccess.rename_absolute(path,backup)!=OK:
		DirAccess.remove_absolute(temp)
		return _error("io","Не удалось сохранить прежнюю точку перед заменой; запись не применена.")
	if _occupied(path) or DirAccess.rename_absolute(temp,path)!=OK:
		DirAccess.remove_absolute(temp)
		if old.ok and not _occupied(path) and DirAccess.rename_absolute(backup,path)!=OK:
			return _error("recovery_required","Новая точка не записана. Прежняя точка сохранена в резервной копии. "+_recovery_hint(path))
		return _error("io","Не удалось установить новую точку; запись не применена.")
	if old.ok and DirAccess.remove_absolute(backup)!=OK:
		ready.warning = "Точка сохранена, но резервный файл не удалён. "+_recovery_hint(path)
	return ready


## previous_progress is the exact last loaded/saved progress, or {} to
## require a new slot. Test it inside the same lock as the durable write.
static func save_file(content: Dictionary, progress: Dictionary, previous_progress: Dictionary, path := SAVE_PATH) -> Dictionary:
	if not _path_ok(path):
		return _error("invalid_path","Сохранение должно быть JSON-файлом в user://.")
	var ready := restore(content,progress)
	if not ready.ok:
		return ready
	var previous := {}
	if not previous_progress.is_empty():
		var checked := restore(content,previous_progress)
		if not checked.ok:
			return checked
		previous = checked.progress
	var lock := _acquire_write_lock(path)
	if not lock.ok:
		return lock
	var result := _save_locked(content,ready,previous,path)
	# We release only our own successfully created empty directory. Never
	# infer that a lock is abandoned based on age or PID.
	if DirAccess.remove_absolute(lock.lock)!=OK:
		var message := _recovery_hint(path)
		if result.ok:
			result.warning = (str(result.get("warning",""))+" Точка сохранена, но блокировка записи не освобождена. "+message).strip_edges()
		else:
			result.error += " Блокировка записи не освобождена. "+message
	return result

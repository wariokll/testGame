extends SceneTree
## Run: godot --headless --path game --script res://ui/dispatch_smoke.gd
const Screen := preload("res://ui/dispatch.tscn")
var failed := false
var outcomes := []
var confirmed := []

func _initialize() -> void:
	call_deferred("_exercise")

func expect(condition: bool, label: String) -> void:
	if not condition:
		failed = true
		push_error("dispatch_smoke: "+label)

func _exercise() -> void:
	var ui = Screen.instantiate()
	root.add_child(ui)
	ui.mission_finished.connect(func(s,r): outcomes.append([s,r]))
	ui.turn_committed.connect(func(s,c,e): confirmed.append([s,c,e]))
	await process_frame
	expect(ui.state.turn==0 and ui.state.nodes.size()==5,"five-node initial scene")
	expect(ui.commit_button.disabled,"no unpreviewed commit")
	ui.confirm_turn()
	expect(ui.history.is_empty(),"commit handler guard")
	ui._toggle_ledger()
	expect(ui.ledger.visible and ui.ledger.text.contains("резерв 1/1") and ui.ledger.text.contains("разомкнута"),"text alternative")
	var pristine: Dictionary = ui.state.duplicate(true)
	# Exercise the exact OptionButton -> Add -> Preview -> Confirm button signals.
	var off := {"kind":"switch","id":"main","value":false}
	ui.select.select(ui.options.find(off))
	ui.add.pressed.emit()
	ui.preview_button.pressed.emit()
	expect(ui.state==pristine and ui.history.is_empty() and not ui.commit_button.disabled,"preview without side effects")
	expect(ui.report_title.text.contains("ПОРАЖЕНИЕ") and ui.report_text.text.contains("основной ввод отключён"),"causal loss forecast")
	expect(ui.ledger.text.contains("остров"),"disconnected indicator")
	ui.undo.pressed.emit()
	expect(ui.commit_button.disabled and ui.graph.state==pristine,"edit invalidates old projection")
	ui.preview_button.pressed.emit()
	ui.commit_button.pressed.emit()
	expect(ui.state.turn==1 and confirmed.size()==1,"wait advances once")
	expect(ui.forecast.text.contains("обрыв «Основной ввод»"),"published disruption")
	ui.preview_button.pressed.emit()
	expect(ui.report_text.text.contains("основной ввод оборван"),"event distinguished from player's switch")
	ui.commit_button.pressed.emit()
	expect(ui.state.turn==2 and ui.commit_button.disabled and ui.restart_button.visible,"loss locks further turns")
	expect(outcomes.size()==1 and outcomes[0][0]=="lost" and confirmed.size()==2,"one lost signal")
	ui.confirm_turn()
	expect(confirmed.size()==2,"double-submit guard")
	ui.restart_button.pressed.emit()
	var bypass := {"kind":"switch","id":"tie","value":true}
	expect(ui.queue_command(bypass),"queue public entry")
	ui.preview_button.pressed.emit()
	var prediction: Dictionary = ui.projected.state.duplicate(true)
	ui.commit_button.pressed.emit()
	expect(ui.state==prediction,"UI preview equals commit")
	ui.preview_button.pressed.emit()
	ui.commit_button.pressed.emit()
	expect(ui.report_title.text=="КОНТРАКТ ВЫПОЛНЕН" and outcomes.size()==2 and outcomes[1][0]=="won","two-turn alternate route wins")
	print("dispatch_smoke: 5 nodes, forecast/undo, commit guard, outage/loss and bypass/win via player controls: ", "FAIL" if failed else "PASS")
	ui.queue_free()
	await process_frame
	quit(1 if failed else 0)

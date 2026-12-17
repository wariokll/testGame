extends SceneTree
## Analysis harness, not part of a game export. No replay/solution files are read.
const Grid := preload("res://core/grid_sim.gd")
const Mission := preload("res://core/mission_eval.gd")
const Dispatch := preload("res://ui/dispatch.gd")
const MANIFEST := "res://data/campaign/depot.json"
const BEAM := 10
const RETRIES := 2
var menu = Dispatch.new()
var previews := 0
var broken := false

func fail(message: String) -> void:
	printerr(message)
	broken = true

func _initialize() -> void:
	call_deferred("_exercise")

func _exercise() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_valid_int():
		printerr("Expected one integer seed after --")
		menu.free()
		quit(2)
		return
	var base_seed := int(args[0])
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	var report := {"schema":1,"seed":base_seed,"manifest_sha256":FileAccess.get_sha256(MANIFEST),"missions":{},"profiles":{},"human_active_seconds":null}
	for profile in ["novice","intermediate","expert"]:
		# Later contracts are also probed if blocked. They are never counted as
		# campaign progress without the prerequisite wins.
		var chain := true
		var reached := 0
		var rows := []
		for i in range(manifest.scenarios.size()):
			var id: String = manifest.scenarios[i]
			var path := "res://data/campaign/%s.json" % id
			report.missions[id] = FileAccess.get_sha256(path)
			var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
			var attempts := []
			for k in range(RETRIES):
				previews = 0
				var rng := RandomNumberGenerator.new()
				rng.seed = base_seed + i * 1009 + k * 65537
				attempts.append(attempt(spec,profile,rng))
				if broken or attempts.back().outcome.status == "won": break
			if broken:
				menu.free()
				quit(1)
				return
			var won: bool = attempts.back().outcome.status == "won"
			rows.append({"mission":id,"reachable_on_route":chain,"attempts":attempts})
			if chain and won: reached += 1
			chain = chain and won
		report.profiles[profile] = {"cleared_prefix":reached,"campaign_won":chain,"missions":rows}
	menu.free()
	print("DEPOT_BOTS ",JSON.stringify(report))
	quit()

func permute(a: Array,rng: RandomNumberGenerator) -> void:
	for i in range(a.size()-1,0,-1):
		var j := rng.randi_range(0,i)
		var tmp = a[i]
		a[i] = a[j]
		a[j] = tmp

func plans(state: Dictionary,profile: String,rng: RandomNumberGenerator) -> Array:
	menu.state = state
	var choices: Array = menu._make_options()
	var top := 0
	for n in state.nodes.values(): top = maxi(top,int(n.priority))
	var atoms := []
	for cmd in choices:
		var id: String = cmd.id
		if cmd.kind == "priority":
			# Raise above the present ordering or demote; not an enumeration
			# of every legal rank. A failed search is not an impossibility proof.
			if cmd.value != 0 and cmd.value != mini(1000000,top + 1): continue
			var offers: bool = state.nodes[id].demand > 0
			for e in state.timeline:
				if e.kind == "demand" and e.id == id and int(e.turn) == int(state.turn)+1 and e.value > 0: offers = true
			if not offers: continue
		atoms.append(cmd)
	permute(atoms,rng)
	var limit := atoms.size() if profile != "novice" else mini(4,atoms.size())
	var out := [[]]
	for i in range(limit): out.append([atoms[i]])
	if profile != "novice":
		var pairs := []
		for i in range(atoms.size()):
			for j in range(i+1,atoms.size()):
				if atoms[i].kind == atoms[j].kind and atoms[i].id == atoms[j].id: continue
				pairs.append([atoms[i],atoms[j]])
		if profile == "intermediate":
			permute(pairs,rng)
			pairs.resize(mini(12,pairs.size()))
		out.append_array(pairs)
	return out

func grade(spec: Dictionary,trail: Array,cost: int) -> float:
	var state: Dictionary = trail.back()
	var loss := 0
	var reserve := 0
	var violation := 0
	var fulfilled := 0
	for snapshot in trail:
		for n in snapshot.nodes.values(): loss += int(n.demand) - int(n.served)
	for n in state.nodes.values(): reserve += int(n.charge)
	for obj in spec.objectives:
		match obj.kind:
			"served_at":
				if int(obj.turn) <= state.turn: violation += maxi(0,int(obj.min)-int(trail[int(obj.turn)-1].nodes[obj.node].served))
			"unserved_total":
				violation += maxi(0,loss-int(obj.max))
			"served_total":
				var amount := 0
				for snapshot in trail: amount += int(snapshot.nodes[obj.node].served)
				fulfilled += mini(int(obj.min),amount)
				if state.turn == int(spec.horizon): violation += maxi(0,int(obj.min)-amount)
	return -float(violation)*10000.0 + fulfilled*8.0 + reserve*3.0 - loss*2.0 - cost*0.25

func ranked(a: Dictionary,b: Dictionary) -> bool:
	if a.grade != b.grade: return a.grade > b.grade
	return a.tie < b.tie

func choose(spec: Dictionary,state: Dictionary,history: Array,profile: String,rng: RandomNumberGenerator) -> Array:
	# Bounded beam, limited to four forecast steps even on larger future maps.
	var depth := mini(4,int(spec.horizon)-int(state.turn)) if profile == "expert" else 1
	var width := BEAM if profile == "expert" else 1
	var beam := [{"state":state,"trail":history,"path":[],"spent":0,"grade":0,"tie":0}]
	for _i in range(depth):
		var next := []
		var seq := 0
		for branch in beam:
			for cmds in plans(branch.state,profile,rng):
				previews += 1
				var next_turn := Grid.preview(branch.state,cmds)
				if not next_turn.ok:
					fail("Illegal candidate advertised by UI: "+str(next_turn.error))
					return []
				var trail: Array = branch.trail + [next_turn.state]
				var path: Array = branch.path + [cmds]
				var spent: int = branch.spent + cmds.size()
				var value := grade(spec,trail,spent)
				if next_turn.state.turn == int(spec.horizon):
					var outcome := Mission.evaluate(spec,trail)
					if outcome.status == "won": value += 1000000000.0
				next.append({"state":next_turn.state,"trail":trail,"path":path,"spent":spent,"grade":value,"tie":seq})
				seq += 1
		next.sort_custom(ranked)
		beam.clear()
		for branch in next:
			# Different choice sequences can have the same committed state &
			# score evidence. Deduplicate identical histories only, not losses.
			var duplicate := false
			for selected in beam:
				if selected.trail == branch.trail:
					duplicate = true
					break
			if not duplicate: beam.append(branch)
			if beam.size() == width: break
	return beam[0].path

func attempt(spec: Dictionary,profile: String,rng: RandomNumberGenerator) -> Dictionary:
	var state := Grid.build_state(spec)
	var history := []
	var trace := []
	var cached := []
	var mechanics := {}
	var demand_sum := 0
	var delivery_sum := 0
	var actions := 0
	for _i in range(int(spec.horizon)):
		if cached.is_empty(): cached = choose(spec,state,history,profile,rng)
		if broken or cached.is_empty(): return {}
		var commands: Array = cached.pop_front()
		menu.state = state
		var options: Array = menu._make_options()
		for cmd in commands:
			if cmd not in options:
				fail("Policy selected unavailable control")
				return {}
		var current := Grid.commit(state,commands)
		if not current.ok:
			fail("Commit rejected selected action: "+str(current.error))
			return {}
		state = current.state
		history.append(state)
		var supply := {}
		var loss := 0
		for n in state.nodes.values():
			supply[n.id] = {"served":n.served,"demand":n.demand,"charge":n.charge}
			loss += int(n.demand)-int(n.served)
			demand_sum += int(n.demand)
			delivery_sum += int(n.served)
		for cmd in commands:
			var family: String = cmd.kind
			mechanics[family] = int(mechanics.get(family,0))+1
			actions += 1
		trace.append({"turn":state.turn,"commands":commands,"supply":supply,"unserved":loss,"state_digest":JSON.stringify(state).sha256_text()})
	var outcome := Mission.evaluate(spec,history)
	if outcome.reason.begins_with("Ошибка контракта:"): fail(outcome.reason)
	return {"seed":rng.seed,"outcome":outcome,"turns":trace.size(),"actions":actions,"mechanics":mechanics,"previews":previews,"demand":demand_sum,"served":delivery_sum,"trace":trace}

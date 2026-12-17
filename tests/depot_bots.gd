extends SceneTree
## Analysis harness, not part of a game export. No replay/solution files are read.
const Grid := preload("res://core/grid_sim.gd")
const Mission := preload("res://core/mission_eval.gd")
const Dispatch := preload("res://ui/dispatch.gd")
const DEPOT_MANIFEST := "res://data/campaign/depot.json"
const RELIEF_MANIFEST := "res://data/depot_relief/manifest.json"
const CANALS_MANIFEST := "res://data/canals_trial/manifest.json"
const SUITES := {
	"depot":[DEPOT_MANIFEST],
	"depot-relief":[DEPOT_MANIFEST, RELIEF_MANIFEST],
	"depot-relief-canals":[DEPOT_MANIFEST, RELIEF_MANIFEST, CANALS_MANIFEST],
}
const SHORTAGE_CAUSES := ["switch","outage","capacity","supply"]
const BEAM := 10
const FALLBACK_BEAM := 64
const RETRIES := 2
var menu = Dispatch.new()
var previews := 0
var broken := false
var observed_pair := {}

func fail(message: String) -> void:
	printerr(message)
	broken = true

func _initialize() -> void:
	call_deferred("_exercise")

func _exercise() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].is_valid_int() or not SUITES.has(args[1]):
		printerr("Expected an integer seed and one of ", SUITES.keys(), " after --")
		menu.free()
		quit(2)
		return
	var base_seed := int(args[0])
	var suite := args[1]
	var chapter_paths: Array = SUITES[suite]
	var profiles := ["novice","intermediate","expert"]
	if chapter_paths.size() > 1: profiles.append("novice_pair")
	var report := {"schema":2,"suite":suite,"seed":base_seed,"manifest_sha256":{},"missions":{},"profiles":{},"human_active_seconds":null}
	var chapters := load_chapters(chapter_paths, report)
	for profile: String in profiles:
		if broken: break
		# Later contracts are also probed if blocked. They are never counted as
		# campaign progress without the prerequisite wins.
		var chain := true
		var reached := 0
		var rows := []
		var milestones := []
		var index := 0
		for chapter in chapters:
			var opened := chain
			var cleared := 0
			var diagnostic_attempts := 0
			for spec in chapter.missions:
				var attempts := []
				for k in range(RETRIES):
					previews = 0
					var rng := RandomNumberGenerator.new()
					rng.seed = base_seed + index * 1009 + k * 65537
					attempts.append(attempt(spec,profile,rng))
					if broken or attempts.back().outcome.status == "won": break
				if broken: break
				var won: bool = attempts.back().outcome.status == "won"
				rows.append({"mission":spec.id,"chapter":chapter.id,"reachable_on_route":chain,"attempts":attempts})
				if chain and won: cleared += 1
				if not chain: diagnostic_attempts += attempts.size()
				chain = chain and won
				index += 1
			reached += cleared
			milestones.append({"id":chapter.id,"opened":opened,"completed":chain,"cleared_prefix":cleared,"diagnostic_attempts":diagnostic_attempts})
			if broken: break
		report.profiles[profile] = {"cleared_prefix":reached,"campaign_won":chain,"chapters":milestones,"missions":rows}
	menu.free()
	if broken:
		quit(1)
		return
	print("DEPOT_BOTS ",JSON.stringify(report))
	quit()

## Accept an explicit ordered chapter list. Variant campaigns belong in
## separate suites; never autodiscover/sort files or merge duplicate IDs.
func load_chapters(paths: Array,report: Dictionary) -> Array:
	var chapters := []
	var seen_mission_ids := {}
	for path: String in paths:
		var manifest = JSON.parse_string(FileAccess.get_file_as_string(path))
		if typeof(manifest) != TYPE_DICTIONARY or manifest.get("schema_version") != 1 or typeof(manifest.get("scenarios")) != TYPE_ARRAY or manifest.scenarios.is_empty():
			fail("Invalid campaign manifest: " + path)
			return []
		var chapter_id = manifest.get("id")
		if not valid_route_id(chapter_id) or report.manifest_sha256.has(chapter_id):
			fail("Invalid or repeated chapter id: " + str(chapter_id))
			return []
		var rows := []
		for id in manifest.scenarios:
			if not valid_route_id(id) or seen_mission_ids.has(id):
				fail("Invalid or repeated mission id: " + str(id))
				return []
			var mission_path := path.get_base_dir().path_join(id + ".json")
			var spec = JSON.parse_string(FileAccess.get_file_as_string(mission_path))
			if typeof(spec) != TYPE_DICTIONARY or spec.get("id") != id or Grid.build_state(spec).is_empty():
				fail("Invalid scenario: " + mission_path)
				return []
			var initialized := Mission.evaluate(spec,[])
			if initialized.status != "active":
				fail("Invalid objectives: " + mission_path + " " + initialized.reason)
				return []
			seen_mission_ids[id] = true
			report.missions[id] = FileAccess.get_sha256(mission_path)
			rows.append(spec)
		chapters.append({"id":chapter_id,"missions":rows})
		report.manifest_sha256[chapter_id] = FileAccess.get_sha256(path)
	return chapters

func valid_route_id(id) -> bool:
	if typeof(id) != TYPE_STRING or id.is_empty(): return false
	for c: String in id:
		if c not in "abcdefghijklmnopqrstuvwxyz0123456789_": return false
	return true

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
	var limited := profile in ["novice","novice_pair"]
	var limit := mini(4,atoms.size()) if limited else atoms.size()
	var out := [[]]
	for i in range(limit): out.append([atoms[i]])
	if not limited:
		var pairs := []
		for i in range(atoms.size()):
			for j in range(i+1,atoms.size()):
				if atoms[i].kind == atoms[j].kind and atoms[i].id == atoms[j].id: continue
				pairs.append([atoms[i],atoms[j]])
		if profile == "intermediate":
			permute(pairs,rng)
			pairs.resize(mini(12,pairs.size()))
		out.append_array(pairs)
	if profile == "novice_pair":
		var pair := one_reactive_pair(state,atoms)
		if not pair.is_empty(): out.append(pair)
	return out

# Inspect the public baseline forecast, not an oracle for later turns. Compare
# at most one repair pair, chosen from named causes/available controls. A
# physical outage itself cannot be toggled away; try a currently viable path.
func one_reactive_pair(state: Dictionary,atoms: Array) -> Array:
	previews += 1
	var baseline := Grid.preview(state,[])
	for e in baseline.events:
		if e.kind != "shortage" or not e.get("cause") in SHORTAGE_CAUSES: continue
		var a := {}
		var a_score := 0
		var b := {}
		var b_score := 0
		for cmd in atoms:
			var score := 0
			if cmd.kind == "switch" and cmd.value and baseline.state.links[cmd.id].capacity > 0:
				score = 8 if cmd.id == e.get("link") else 3
			elif cmd.kind == "buffer":
				if cmd.value == "discharge" and state.nodes[cmd.id].charge > 0:
					score = 7 if cmd.id == e.id else 4
			elif cmd.kind == "priority" and cmd.id == e.id and cmd.value > state.nodes[e.id].priority:
				score = 2
			if score > a_score:
				a = cmd
				a_score = score
		if a.is_empty(): continue
		for cmd in atoms:
			if cmd.kind == a.kind and cmd.id == a.id: continue
			var partner := 0
			if cmd.kind == "switch" and cmd.value and baseline.state.links[cmd.id].capacity > 0:
				partner = 2
			elif cmd.kind == "buffer":
				if cmd.value == "discharge" and state.nodes[cmd.id].charge > 0: partner = 5
				elif cmd.value == "charge" and state.nodes[cmd.id].charge < state.nodes[cmd.id].buffer_capacity:
					partner = 6 if cmd.id == e.id else 3
			elif cmd.kind == "priority" and cmd.id == e.id and cmd.value > state.nodes[e.id].priority:
				partner = 4
			if partner > b_score:
				b = cmd
				b_score = partner
		if not b.is_empty():
			var pair := [a,b]
			observed_pair = {"cause":e.cause,"link":e.get("link",""),"node":e.id,"demand":e.demand,"served":e.served,"candidate":pair}
			return pair
	return []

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

func choose(spec: Dictionary,state: Dictionary,history: Array,profile: String,rng: RandomNumberGenerator,beam_limit: int = BEAM) -> Array:
	# Bounded beam, limited to four forecast steps even on larger future maps.
	var depth := mini(4,int(spec.horizon)-int(state.turn)) if profile == "expert" else 1
	var width := beam_limit if profile == "expert" else 1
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
	# Widen only if the ordinary expert beam cannot find a full win inside its
	# horizon. The broader beam still uses the same legal candidates and aims.
	if profile == "expert" and beam_limit == BEAM and depth == int(spec.horizon)-int(state.turn):
		if Mission.evaluate(spec,beam[0].trail).status != "won":
			return choose(spec,state,history,profile,rng,FALLBACK_BEAM)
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
		observed_pair = {}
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
		var row := {"turn":state.turn,"commands":commands,"supply":supply,"unserved":loss,"state_digest":JSON.stringify(state).sha256_text()}
		if profile == "novice_pair": row["repair_pair"] = observed_pair
		trace.append(row)
	var outcome := Mission.evaluate(spec,history)
	if outcome.reason.begins_with("Ошибка контракта:"): fail(outcome.reason)
	return {"seed":rng.seed,"outcome":outcome,"turns":trace.size(),"actions":actions,"mechanics":mechanics,"previews":previews,"demand":demand_sum,"served":delivery_sum,"trace":trace}

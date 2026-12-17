extends SceneTree
## Source-only. Optional: -- --proof-dir=/absolute/folder (already exists).
## SVG is a vector inspection of the exact Godot drawing commands, NOT a window capture.
const Grid := preload("res://core/grid_sim.gd")
const Diagram := preload("res://ui/grid_diagram.gd")
const Glyph := preload("res://art/panel_glyphs.gd")
const Dispatch := preload("res://ui/dispatch.tscn")
var errors := 0
var checks := 0
var proofs := ""
var layouts := 0

func guard(ok: bool, label: String) -> void:
	checks+=1
	if not ok:
		errors+=1
		printerr("diagram_art: "+label)

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--proof-dir="): proofs=arg.trim_prefix("--proof-dir=")
	call_deferred("_run")

func ink(c: Color) -> String: return "#"+c.to_html(false)

func numbers(v: Vector2) -> String: return "%.2f,%.2f" % [v.x,v.y]

func vector_proof(ops: Array, extent: Vector2, filename: String) -> void:
	var doc: Array[String] = ['<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">' % [extent.x,extent.y,extent.x,extent.y]]
	for op: Array in ops:
		match op[0]:
			"rect":
				var r: Rect2=op[1]
				doc.append('<rect x="%.2f" y="%.2f" width="%.2f" height="%.2f" fill="%s"/>' % [r.position.x,r.position.y,r.size.x,r.size.y,ink(op[2])])
			"fill","stroke":
				var coords: Array[String] = []
				for pt in op[1]: coords.append(numbers(pt))
				var pts := " ".join(coords)
				if op[0]=="fill": doc.append('<polygon points="%s" fill="%s"/>' % [pts,ink(op[2])])
				else: doc.append('<polyline points="%s" fill="none" stroke="%s" stroke-width="%.2f"/>' % [pts,ink(op[2]),op[3]])
			"text":
				doc.append('<text x="%.2f" y="%.2f" font-family="DejaVu Sans,sans-serif" font-size="%d" fill="%s">%s</text>' % [op[1].x,op[1].y,op[3],ink(op[4]),str(op[2]).xml_escape()])
	doc.append('</svg>')
	var f := FileAccess.open(proofs.path_join(filename),FileAccess.WRITE)
	if f==null:
		guard(false,"cannot write optional vector proof")
		return
	f.store_string("\n".join(doc)+"\n")
	f.close()

func hits(r: Rect2, a: Vector2, b: Vector2) -> bool:
	if r.has_point(a) or r.has_point(b): return true
	var corners: Array[Vector2]=[r.position,Vector2(r.end.x,r.position.y),r.end,Vector2(r.position.x,r.end.y)]
	for i in 4:
		if Geometry2D.segment_intersects_segment(a,b,corners[i],corners[(i+1)%4])!=null: return true
	return false

func _run() -> void:
	for symbol in ["source","storage","load","junction","fault","switch","shortage","island"]:
		var marks: Array = []
		Glyph.stamp(marks,symbol,Vector2(3,3),18,Color.WHITE)
		guard(not marks.is_empty(),symbol+": visible vector paths")
		for path in marks:
			for pt in path[1]:
				guard(Rect2(3,3,19,19).has_point(pt),symbol+": valid normalized footprint")
	guard(Diagram.line_state({"open":false,"capacity":0,"flow":0})=="fault","zero capacity independent of manual switch")
	guard(Diagram.line_state({"open":false,"capacity":2,"flow":0})=="switch","intentionally disabled is distinct")
	guard(Diagram.line_state({"open":true,"capacity":1,"flow":0})=="idle","idle connected line is not a fault")
	guard(Diagram.line_state({"open":true,"capacity":1,"flow":-1})=="flow","reverse flow still has an arrow")
	var rows: Array=[]
	for group in ["scenarios","campaign","depot_relief"]:
		for file in DirAccess.get_files_at("res://data/"+group):
			if not file.ends_with(".json"): continue
			var data=JSON.parse_string(FileAccess.get_file_as_string("res://data/"+group+"/"+file))
			if typeof(data)==TYPE_DICTIONARY and data.has("nodes"): rows.append(data)
	for viewport in [Vector2i(800,600),Vector2i(960,720)]:
		root.size=viewport
		for spec: Dictionary in rows:
			var ui=Dispatch.instantiate()
			ui.configure(spec,Grid,{"positions":spec.get("positions",{})})
			root.add_child(ui)
			await process_frame
			await process_frame
			var graph: Control = ui.graph
			var map_bounds:=Rect2(Vector2.ZERO,graph.size)
			var before=ui.state.duplicate(true)
			var boxes: Dictionary=graph.station_boxes(graph.size)
			var ids:=boxes.keys()
			for n in spec.nodes:
				var station_name: String=n.get("label",n.id)
				var title: Array=graph._name_lines(station_name)
				guard(" ".join(title[1])==station_name,spec.id+": full stock station name "+station_name)
			for i in ids.size():
				guard(map_bounds.encloses(boxes[ids[i]]),spec.id+": station stays on the map")
				for j in range(i+1,ids.size()):
					guard(not boxes[ids[i]].intersects(boxes[ids[j]]),spec.id+": nonintersecting nameplates "+str(ids[i])+"/"+str(ids[j]))
			guard(graph.get_parent().get_global_rect().encloses(graph.get_global_rect()),spec.id+": native chart fits map scroller")
			guard(Rect2(Vector2.ZERO,viewport).encloses(ui.commit_button.get_global_rect()),spec.id+": native confirmation stays in viewport")
			for wire in before.links.values():
				var path: PackedVector2Array=graph.wire_route(wire,boxes,graph.size)
				guard(path[0]==boxes[wire.a].get_center() and path[-1]==boxes[wire.b].get_center(),spec.id+": correct wire terminals")
				for k in range(1,path.size()):
					for other in ids:
						if other==wire.a or other==wire.b: continue
						guard(not hits(boxes[other].grow(1),path[k-1],path[k]),spec.id+": wire "+str(wire.id)+" avoids unrelated "+str(other))
			var cold: Array=graph.paint_list(graph.size)
			guard(not cold.is_empty() and not graph.preview_mode and ui.state==before,spec.id+": initial painting is pure")
			for n in before.nodes.values(): guard(not Diagram.node_shortage(n,0),spec.id+": no fictitious deficit before first turn")
			ui.preview_button.pressed.emit()
			var hot: Array=graph.paint_list(graph.size)
			guard(graph.preview_mode and ui.state==before and graph.state.turn==1,spec.id+": preview does not mutate the current turn")
			if spec.id=="relief_signal":
				guard(Diagram.role_of(graph.state.nodes.plant,graph.roles.plant)=="source","generator silhouette")
				guard(Diagram.role_of(graph.state.nodes.signal,graph.roles.signal)=="storage","combined service/storage silhouette")
				guard(Diagram.node_shortage(graph.state.nodes.signal,graph.state.turn),"actual first-turn shortage")
				guard(not graph.reachable.has("signal"),"island and unserved both shown")
			if not proofs.is_empty() and spec.id in ["depot_final","relief_signal","depot_priority"]:
				var slug: String = "%s-%dx%d" % [spec.id,viewport.x,viewport.y]
				vector_proof(cold,graph.size,slug+"-before.svg")
				vector_proof(hot,graph.size,slug+"-preview.svg")
			ui.commit_button.pressed.emit()
			guard(not graph.preview_mode and graph.state==ui.state,spec.id+": commit returns to confirm style")
			root.remove_child(ui)
			ui.queue_free()
			layouts+=1
	guard(rows.size()>=10,"test must exercise both diagnostics and chapters")
	print("DIAGRAM ART: %d layouts, %d checks, %d errors" % [layouts,checks,errors])
	quit(1 if errors else 0)

extends SceneTree
## Source-only test. Optional -- --proof-dir=<existing path> writes SVG evidence.
## SVG comes from real Control geometry and the paint lists, not a native capture.
const Launcher := preload("res://ui/slice_launcher.tscn")
const Art := preload("res://art/catalog_signs.gd")
const Night := preload("res://art/night_shift.gd")
var errors := 0
var checks := 0
var plates := 0
var proof_dir := ""

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--proof-dir="): proof_dir=arg.trim_prefix("--proof-dir=")
	call_deferred("_exercise")

func check(value: bool, label: String) -> void:
	checks+=1
	if not value:
		printerr("catalog signs: "+label)
		errors+=1

func settle() -> void:
	await process_frame
	await process_frame
	await process_frame

func luminance(c: Color) -> float:
	var l := c.srgb_to_linear()
	return .2126*l.r+.7152*l.g+.0722*l.b

func contrast(a: Color, b: Color) -> float:
	var luma:=luminance(a)
	var alt:=luminance(b)
	return (maxf(luma,alt)+.05)/(minf(luma,alt)+.05)

func footprint(op: Array, include_stroke := true) -> Rect2:
	if op[0]=="dot":
		var r := Vector2.ONE*float(op[2])
		return Rect2(op[1]-r,r*2.)
	var points: PackedVector2Array=op[1]
	var bounds:=Rect2(points[0],Vector2.ZERO)
	for pt: Vector2 in points: bounds=bounds.expand(pt)
	if include_stroke and op[0]=="line": bounds=bounds.grow(op[3]*.5)
	return bounds

func click(at: Vector2) -> void:
	for down in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index=MOUSE_BUTTON_LEFT
		event.position=at
		event.global_position=at
		event.pressed=down
		root.push_input(event,true)

func _exercise() -> void:
	var signatures := {}
	check(contrast(Art.BRIGHT,Art.BADGE_FACE)>=4.5,"greyscale plate strokes at least 4.5:1")
	check(contrast(Art.BRIGHT,Night.HERO_METAL)>=4.5,"bright title traces at least 4.5:1")
	for id in Art.DISTRICTS:
		var shape := Art.district_ops(id,Rect2(0,0,104,48))
		var silhouette: Array = []
		for op: Array in shape.slice(2):
			silhouette.append(Array(op[1]))
		signatures[JSON.stringify(silhouette)] = true
		check(not silhouette.is_empty(),id+": sign has a silhouette")
	check(signatures.size()==4,"all four marks differ independently of color")
	check(Art.district_ops("future_unknown_id",Rect2(0,0,104,48)).is_empty(),"unknown chapter stays undecorated")
	check(Art.hero(Vector2(620,130)).is_empty(),"title composition withdraws when left space is tight")
	for viewport in [Vector2i(800,600),Vector2i(960,720),Vector2i(1366,768)]:
		root.size=viewport
		var app := Launcher.instantiate()
		var slot:="user://catalog_signs_%d_%d.json" % [OS.get_process_id(),viewport.x]
		app.campaign_save_path=slot
		root.add_child(app)
		await settle()
		var frame: MarginContainer=app.menu.get_child(0)
		var col: VBoxContainer=frame.get_child(0)
		var banner: PanelContainer=col.get_child(0)
		var lead: VBoxContainer=banner.get_child(0)
		var right_text:=0.
		for label: Label in lead.get_children():
			right_text=maxf(right_text,Art.ink_end(label,banner))
		var heading := Art.hero(banner.size)
		check(not heading.is_empty(),str(viewport)+": title composition shown")
		for op: Array in heading:
			var bounds := footprint(op)
			check(bounds.position.x>=right_text+8. and Rect2(Vector2.ZERO,banner.size).encloses(bounds),
				str(viewport)+": title paths avoid type and panel edge")
		for id in app.chapter_entries:
			var action: Button=app.chapter_entries[id].button
			var card: VBoxContainer=action.get_parent()
			var panel: PanelContainer=card.get_parent()
			var eyebrow: Label=card.get_child(0)
			var title: Label=card.get_child(1)
			var area:=Art.district_area(panel,eyebrow,title)
			var paint_list := Art.district_ops(id,area)
			if id==app.OUTAGE and not Art.DISTRICTS.has(id):
				check(paint_list.is_empty() and not panel.has_meta("catalog_sign") and panel.get_child_count()==1,
					str(viewport)+": undecorated fifth card uses the non-interactive fallback")
				check(is_equal_approx(action.size.y,42.),str(viewport)+": fifth card keeps the same action target")
				continue
			check(panel.get_meta("catalog_sign","")==id and paint_list.size()>2,str(viewport)+": attached correct sign "+id)
			check(panel.get_child_count()==1 and area.position.x>Art.ink_end(title,panel)+10.,str(viewport)+": no overlay controls and leaves name alone "+id)
			check(area.end.y<action.global_position.y-panel.global_position.y,str(viewport)+": mark clear of action "+id)
			check(is_equal_approx(action.size.y,42.),str(viewport)+": action target retains original height "+id)
			for op: Array in paint_list:
				check(area.encloses(footprint(op)),str(viewport)+": stroke inside plate "+id)
			plates+=1
		check(app.campaign_entry.has_focus() and app.menu.get_global_rect().encloses(app.campaign_entry.get_global_rect()),
			str(viewport)+": starting focus is visible")
		var before: Rect2=app.campaign_entry.get_global_rect()
		var start_scroll: int=app.menu.scroll_vertical
		app.campaign_entry.get_parent().get_parent().queue_redraw()
		await settle()
		check(before==app.campaign_entry.get_global_rect() and start_scroll==app.menu.scroll_vertical,
			str(viewport)+": redraw preserves geometry and scroll")
		if not proof_dir.is_empty() and viewport.x in [800,1366]:
			layout_proof(app,banner,heading,viewport)
		click(before.get_center())
		await settle()
		check(app.campaign_mode and app.dispatch!=null and app.active_contract_id=="depot_reserve",
			str(viewport)+": real button pointer input opens first contract")
		app.queue_free()
		await process_frame
		if FileAccess.file_exists(slot):
			check(DirAccess.remove_absolute(ProjectSettings.globalize_path(slot))==OK,"remove unique art-test slot")
	if not proof_dir.is_empty():
		plates_proof()
	print("CATALOG ART: 3 viewports, 4 sign geometries, %d live plates, %d checks, %d errors" % [plates,checks,errors])
	quit(1 if errors else 0)

func ink(c: Color) -> String: return "#"+c.to_html(false)

func rect(r: Rect2,c: Color, rim := "") -> String:
	return '<rect x="%.2f" y="%.2f" width="%.2f" height="%.2f" fill="%s"%s/>' % [
		r.position.x,r.position.y,r.size.x,r.size.y,ink(c),"" if rim.is_empty() else ' stroke="%s"' % rim]

func type_line(p: Vector2,value: String,points: int,c: Color,width := 0.) -> String:
	var metric := '' if width<=0 else ' textLength="%.2f" lengthAdjust="spacingAndGlyphs"' % width
	return '<text x="%.2f" y="%.2f" font-family="DejaVu Sans,sans-serif" font-size="%d" fill="%s"%s>%s</text>' % [
		p.x,p.y,points,ink(c),metric,value.xml_escape()]

func paint_ops(out: Array[String], ops: Array, origin: Vector2) -> void:
	for op: Array in ops:
		if op[0]=="dot":
			var p: Vector2=origin+op[1]
			out.append('<circle cx="%.2f" cy="%.2f" r="%.2f" fill="%s"/>' % [p.x,p.y,op[2],ink(op[3])])
			continue
		var coords: Array[String]=[]
		for pt: Vector2 in op[1]: coords.append("%.2f,%.2f" % [(pt+origin).x,(pt+origin).y])
		if op[0]=="fill":
			out.append('<polygon points="%s" fill="%s"/>' % [" ".join(coords),ink(op[2])])
		else:
			out.append('<polyline points="%s" fill="none" stroke="%s" stroke-width="%.2f" stroke-linejoin="round"/>' % [
				" ".join(coords),ink(op[2]),op[3]])

func begin(view: Vector2i) -> Array[String]:
	return ['<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">' % [view.x,view.y,view.x,view.y],
		rect(Rect2(Vector2.ZERO,Vector2(view)),Night.BG)]

func save_svg(lines: Array[String],file: String) -> void:
	lines.append("</svg>")
	var output := FileAccess.open(proof_dir.path_join(file),FileAccess.WRITE)
	check(output!=null,"write local proof "+file)
	if output!=null:
		output.store_string("\n".join(lines)+"\n")
		output.close()

func clip_label(out: Array[String],label: Label) -> void:
	var font:=label.get_theme_font("font")
	var points:=label.get_theme_font_size("font_size")
	var r:=label.get_global_rect()
	var y:=r.position.y+points
	# Wrap using the same actual font widths; SVG rasterization differs.
	for para in label.text.split("\n"):
		var line:=""
		for word in para.split(" ",false):
			var next: String=word if line.is_empty() else line+" "+word
			if not line.is_empty() and font.get_string_size(next,HORIZONTAL_ALIGNMENT_LEFT,-1,points).x>r.size.x:
				out.append(type_line(Vector2(r.position.x,y),line,points,label.get_theme_color("font_color"),
					font.get_string_size(line,HORIZONTAL_ALIGNMENT_LEFT,-1,points).x))
				line=word
				y+=points+4.
			else:
				line=next
		out.append(type_line(Vector2(r.position.x,y),line,points,label.get_theme_color("font_color"),
			font.get_string_size(line,HORIZONTAL_ALIGNMENT_LEFT,-1,points).x))
		y+=points+4.

func paint_card(out: Array[String],panel: PanelContainer, decoration: Array) -> void:
	var body:=panel.get_global_rect()
	var theme: StyleBoxFlat=panel.get_theme_stylebox("panel")
	out.append(rect(body,theme.bg_color,ink(theme.border_color)))
	paint_ops(out,decoration,body.position)
	for child in panel.get_child(0).get_children():
		if child is Label:
			clip_label(out,child)
		elif child is Button:
			var action: Button=child
			var r:=action.get_global_rect()
			var button: StyleBoxFlat=action.get_theme_stylebox("disabled" if action.disabled else "normal")
			var points:=action.get_theme_font_size("font_size")
			var width:=action.get_theme_font("font").get_string_size(action.text,HORIZONTAL_ALIGNMENT_LEFT,-1,points).x
			out.append(rect(r,button.bg_color,ink(Night.GOLD if action.has_focus() else button.border_color)))
			out.append(type_line(r.get_center()+Vector2(-width*.5,points*.34),action.text,points,
				action.get_theme_color("font_disabled_color" if action.disabled else "font_color"),width))

func layout_proof(app: Control,banner: PanelContainer,hero: Array,view: Vector2i) -> void:
	var out := begin(view)
	paint_card(out,banner,hero)
	for id in app.chapter_entries:
		var card: VBoxContainer=app.chapter_entries[id].button.get_parent()
		var panel: PanelContainer=card.get_parent()
		var area:=Art.district_area(panel,card.get_child(0),card.get_child(1))
		paint_card(out,panel,Art.district_ops(id,area))
	save_svg(out,"catalog-%dx%d.svg" % [view.x,view.y])

func plates_proof() -> void:
	var out:=begin(Vector2i(568,136))
	var labels := ["Депо","Дежурная бригада","Каналы","Три створки"]
	for i in Art.DISTRICTS.size():
		var id: String=Art.DISTRICTS.keys()[i]
		var x := 20.+i*140.
		var r:=Rect2(x,21,104,48)
		paint_ops(out,Art.district_ops(id,r),Vector2.ZERO)
		out.append(type_line(Vector2(x,98),labels[i],13,Night.INK))
	save_svg(out,"catalog-four-marks.svg")

extends SceneTree
## Source-only UI checks. Optional --proof-dir takes a local existing folder.
## --capture tries a native Viewport PNG and requires a graphical display.
const Launcher := preload("res://ui/slice_launcher.tscn")
const Art := preload("res://art/night_shift.gd")
const Diagram := preload("res://ui/grid_diagram.gd")
var proof := ""
var capture := false
var fails := 0
var checks := 0
var panels := 0
var documents: Array[String] = []

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--proof-dir="): proof=arg.trim_prefix("--proof-dir=")
		if arg=="--capture": capture=true
	call_deferred("_run")

func verify(ok: bool, note: String) -> void:
	checks+=1
	if not ok:
		fails+=1
		printerr("night_shift: "+note)

func luminance(c: Color) -> float:
	var channels := c.srgb_to_linear()
	return .2126*channels.r+.7152*channels.g+.0722*channels.b

func contrast(a: Color, b: Color) -> float:
	var la:=luminance(a)
	var lb:=luminance(b)
	return (maxf(la,lb)+.05)/(minf(la,lb)+.05)

func _settle() -> void:
	await process_frame
	await process_frame
	await process_frame

func _run() -> void:
	for primary in [false,true]:
		for check_state in ["normal","hover","pressed"]:
			verify(contrast(Art.primary_text(primary),Art.button_face(check_state,primary,5).bg_color)>=4.5,
				"4.5:1 button "+check_state)
	verify(contrast(Art.DISABLED,Art.button_face("disabled",true,5).bg_color)>=4.5,"disabled caption")
	for tint in [Art.INK,Art.DIM,Art.MINT,Art.GOLD]:
		for surface in [Art.SURFACE,Art.INSTRUMENT,Art.HERO_METAL]:
			verify(contrast(tint,surface)>=4.5,"panel text AA contrast target")
	verify(Art.banner_art(Vector2(550,96)).is_empty(),"decoration leaves small banners alone")
	for size in [Vector2i(800,600),Vector2i(960,720),Vector2i(1366,768)]:
		root.size=size
		var app := Launcher.instantiate()
		root.add_child(app)
		await _settle()
		var view:=Rect2(Vector2.ZERO,Vector2(size))
		var tier:=str(size)
		verify(view.encloses(app.campaign_entry.get_global_rect()) and app.campaign_entry.has_focus(),
			tier+": primary menu action visible/focused")
		var frame: MarginContainer=app.menu.get_child(0)
		verify(frame.get_theme_constant("margin_left")==Art.menu_margin(size.x) and
			frame.get_theme_constant("margin_right")==Art.menu_margin(size.x),tier+": desktop reading width")
		var normal: StyleBoxFlat=app.campaign_entry.get_theme_stylebox("normal")
		verify(normal.bg_color==Art.MINT,tier+": primary menu action in common palette")
		if not proof.is_empty() and size.x==1366: await proof_frame(app,"night-shift-menu-1366",size)
		app.contract_buttons.isolation_a.button.pressed.emit()
		await _settle()
		var ui=app.dispatch
		var graph_rect: Rect2=ui.graph.get_global_rect()
		var action_rect: Rect2=ui.commit_button.get_global_rect()
		var current: Array=ui.graph.paint_list(ui.graph.size)
		verify(ui.body_scroll.get_global_rect().encloses(graph_rect),tier+": full instrument in view")
		verify(graph_rect.size.x >= ui.select.size.x*1.35,tier+": graph receives visual priority")
		verify(view.encloses(action_rect) and view.encloses(ui.preview_button.get_global_rect()),tier+": sticky actions visible")
		verify(ui.commit_button.get_theme_stylebox("normal").bg_color==normal.bg_color,tier+": both views share primary role")
		verify(ui.select.get_popup().get_theme_stylebox("panel").bg_color==Art.INSTRUMENT,tier+": dropdown panel styled")
		for cta: Button in [ui.preview_button,ui.commit_button]:
			var font:=cta.get_theme_font("font")
			var font_size:=cta.get_theme_font_size("font_size")
			var face: StyleBoxFlat=cta.get_theme_stylebox("normal")
			var required:=font.get_string_size(cta.text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x
			var available:=cta.size.x-face.get_content_margin(SIDE_LEFT)-face.get_content_margin(SIDE_RIGHT)
			verify(available+0.2>=required,tier+": whole button caption fits "+cta.text)
		# At minimum height the legend may be below the fold, not clipped
		# permanently. Exercise the vertical scroller with a pure view action.
		var old_scroll: int=ui.body_scroll.scroll_vertical
		ui.body_scroll.ensure_control_visible(ui.legend)
		await _settle()
		verify(ui.body_scroll.get_global_rect().encloses(ui.legend.get_global_rect()),
			tier+": full legend reachable by scrolling")
		verify(action_rect==ui.commit_button.get_global_rect(),tier+": confirmation stays pinned while reading legend")
		ui.body_scroll.scroll_vertical=old_scroll
		await _settle()
		ui.preview_button.pressed.emit()
		await _settle()
		var preview: Array=ui.graph.paint_list(ui.graph.size)
		verify(ui.graph.preview_mode and current!=preview and ui.state.turn==0,tier+": lamp denotes a preview")
		verify(ui.graph.get_global_rect()==graph_rect and ui.commit_button.get_global_rect()==action_rect,tier+": preview does not move graph or action")
		if not proof.is_empty() and size.x==800: await proof_frame(app,"night-shift-dispatch-800",size)
		ui.commit_button.pressed.emit()
		await _settle()
		verify(not ui.graph.preview_mode and ui.state.turn==1,tier+": lamp switches off on confirm")
		app.back_button.pressed.emit()
		await _settle()
		panels+=2
		app.queue_free()
		await process_frame
	print("NIGHT SHIFT: %d compositions, %d checks, %d errors" % [panels,checks,fails])
	quit(1 if fails else 0)

func svg_color(c: Color) -> String: return "#"+c.to_html(false)

func rect(r: Rect2, color: Color, edge := Color.TRANSPARENT, border := 0., radius := 0.) -> String:
	return '<rect x="%.2f" y="%.2f" width="%.2f" height="%.2f" rx="%.1f" fill="%s" stroke="%s" stroke-width="%.1f"/>' % [
		r.position.x,r.position.y,maxf(0,r.size.x),maxf(0,r.size.y),radius,
		svg_color(color) if color.a>0 else "none",svg_color(edge) if edge.a>0 else "none",border]

func label(p: Vector2, value: String, font_size: int, color: Color) -> void:
	documents.append('<text x="%.2f" y="%.2f" font-family="DejaVu Sans,sans-serif" font-size="%d" fill="%s">%s</text>' % [p.x,p.y,font_size,svg_color(color),value.xml_escape()])

func trace(origin: Vector2, points, color: Color, thickness := 1., fill := false) -> void:
	var coords: Array[String]=[]
	for p: Vector2 in points:
		p+=origin
		coords.append("%.2f,%.2f" % [p.x,p.y])
	if fill: documents.append('<polygon points="%s" fill="%s"/>' % [" ".join(coords),svg_color(color)])
	else: documents.append('<polyline points="%s" fill="none" stroke="%s" stroke-width="%.1f"/>' % [" ".join(coords),svg_color(color),thickness])

func proof_frame(app: Control, name: String, dim: Vector2i) -> void:
	if capture and DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		var screen := root.get_texture().get_image()
		verify(screen!=null and not screen.is_empty() and screen.save_png(proof.path_join(name+".png"))==OK,"native screenshot saved")
		return
	if capture:
		verify(false,"native screenshot requires graphical DisplayServer")
		return
	# Offline geometric proof using live Control rectangles/theme and the exact
	# map drawing list. Antialiasing and font rasterization are SVG, not Godot.
	documents = ['<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">' % [dim.x,dim.y,dim.x,dim.y]]
	documents.append(rect(Rect2(Vector2.ZERO,Vector2(dim)),Art.BG))
	_walk(app)
	documents.append("</svg>")
	var file := FileAccess.open(proof.path_join(name+".svg"),FileAccess.WRITE)
	if file==null:
		verify(false,"could not save layout proof")
		return
	file.store_string("\n".join(documents))
	file.close()

func _paint_label(c: Label, r: Rect2) -> void:
	var points:=c.get_theme_font_size("font_size")
	var font:=c.get_theme_font("font")
	var tint:=c.get_theme_color("font_color")
	var p:=r.position+Vector2(0,points)
	var max_y:=r.end.y+2
	for paragraph in c.text.split("\n"):
		var line:=""
		for word in paragraph.split(" ",false):
			var merged: String=word if line.is_empty() else line+" "+word
			if not line.is_empty() and font.get_string_size(merged,HORIZONTAL_ALIGNMENT_LEFT,-1,points).x>r.size.x:
				if p.y<=max_y: label(p,line,points,tint)
				p.y+=points+4; line=word
			else: line=merged
		if p.y<=max_y: label(p,line,points,tint)
		p.y+=points+4

func _walk(t: Node) -> void:
	if t is Control:
		var c:=t as Control
		if not c.is_visible_in_tree(): return
		var r:=c.get_global_rect()
		var o:=r.position
		# Decorative archive proof; never used by the game runtime.
		if c is ColorRect:
			documents.append(rect(r,c.color))
		elif c is PanelContainer:
			var face: StyleBoxFlat=c.get_theme_stylebox("panel")
			documents.append(rect(r,face.bg_color,face.border_color,face.border_width_top,face.corner_radius_top_left))
			if face.bg_color==Art.HERO_METAL:
				for path in Art.banner_art(r.size): trace(o,path,Art.HERO_TRACE,1.3)
		elif c is Button:
			var face: StyleBoxFlat=c.get_theme_stylebox("disabled" if c.disabled else "normal")
			var points:=c.get_theme_font_size("font_size")
			var tint:=c.get_theme_color("font_disabled_color" if c.disabled else "font_color")
			var caption: String=c.text
			if c is OptionButton: caption=c.get_item_text(c.selected)+"  ▾" if c.selected>=0 else "…"
			var width:=c.get_theme_font("font").get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,points).x
			var clip := "button_"+str(c.get_instance_id())
			documents.append(rect(r,face.bg_color,Art.GOLD if c.has_focus() else face.border_color,2 if c.has_focus() else 1,3))
			documents.append('<clipPath id="%s">%s</clipPath><g clip-path="url(#%s)">' % [clip,rect(r.grow(-3),Color.WHITE),clip])
			var origin:=r.get_center()+Vector2(-width*.5,points*.34)
			# Use the actual engine advance width in the geometry proof rather
			# than letting the SVG renderer's different fallback exceed it.
			if width>0:
				documents.append('<text x="%.2f" y="%.2f" font-family="DejaVu Sans,sans-serif" font-size="%d" fill="%s" textLength="%.2f" lengthAdjust="spacingAndGlyphs">%s</text>' % [
					origin.x,origin.y,points,svg_color(tint),width,caption.xml_escape()])
			documents.append("</g>")
		elif c is Label: _paint_label(c,r)
		elif c is HSeparator:
			trace(Vector2.ZERO,[r.position,r.end],Art.HAIRLINE)
		elif c is Diagram:
			for op: Array in c.paint_list(c.size):
				match op[0]:
					"rect": documents.append(rect(Rect2(op[1].position+o,op[1].size),op[2]))
					"stroke": trace(o,op[1],op[2],op[3])
					"fill": trace(o,op[1],op[2],1.,true)
					"text": label(o+op[1],op[2],op[3],op[4])
		if c is ScrollContainer:
			var id := "clip_"+str(c.get_instance_id())
			documents.append('<clipPath id="%s">%s</clipPath><g clip-path="url(#%s)">' % [id,rect(r,Color.WHITE),id])
			for child in t.get_children(): _walk(child)
			documents.append("</g>")
			return
	for child in t.get_children(): _walk(child)

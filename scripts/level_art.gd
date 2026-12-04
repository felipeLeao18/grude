class_name LevelArt
extends RefCounted
## Draws the level's world (called from level._draw): terrain with a lit
## goo lip, ink thorns, the plate / gate pairs in a shared colour and shape,
## checkpoint flags, the glowing exit door and the SOLTAR tally over clumps.

const SHAPES := {"a": 0, "b": 1, "c": 2, "d": 3}


static func _solid(lv, x: int, y: int) -> bool:
	if y < 0 or y >= lv.grid.size():
		return y >= lv.grid.size()   # below the map counts as ground
	var row: String = lv.grid[y]
	if x < 0 or x >= row.length():
		return false
	return row[x] == "#"


static func _hash(x: int, y: int) -> int:
	return absi((x * 73856093) ^ (y * 19349663)) % 997


## Static terrain (rock, thorns, one-way ledges). Drawn ONCE (see level.gd
## Terrain), and baked so that drawing it costs almost nothing per frame:
## the map is cut into Bake.CHUNK squares, each its own canvas item (Godot
## skips the ones off screen), and inside a square every colour of rock is
## ONE triangle list (one draw call instead of one per corner or speck).
static func draw_terrain(ci: CanvasItem, lv) -> void:
	var T: float = Clump.SIZE
	var bb: Rect2 = lv.bounds
	ci.draw_rect(Rect2(bb.position.x - 600, bb.end.y - 1, bb.size.x + 1200, 800), Look.INK)
	var grid: PackedStringArray = lv.grid
	var ink_box := Look.box(Look.INK, 3.0)
	var lip_box := Look.box(Look.LIP, 3.0, 2.0, Look.INK)
	# tiles never overlap, so drawing layer by layer (all ink, then specks,
	# then lips) looks exactly like drawing tile by tile
	var bk := Bake.new(ci, [Look.INK, Look.INK_2, Look.LIP, Look.LIP_2, Look.HAZARD])
	for y in grid.size():
		var row: String = grid[y]
		for x in row.length():
			var ch := row[x]
			var p := Vector2(x * T, y * T)
			match ch:
				"#":
					_tile(bk, lv, x, y, p, T)
				"^":
					_spikes(bk, p, T)
				"-":
					var r := Rect2(p + Vector2(1, 0), Vector2(T - 2, 7))
					var it := bk.item_at(p)
					ink_box.draw(it, Rect2(r.position + Vector2(0, 2), r.size))
					lip_box.draw(it, r)
	bk.commit()


## Static art baked into culled squares, one triangle list per colour layer.
## Shapes are filed under the square holding their anchor point; a shape that
## pokes into the next square is fine (each item's bounds come from its own
## geometry). The canvas items are children of `owner` and die with it.
class Bake:
	const CHUNK := 384.0
	const CIRCLE_SEGS := 64          # same tessellation as CanvasItem.draw_circle
	var owner: CanvasItem
	var colors: Array
	var _layers := {}                # Vector2i -> Array (per layer) of Array[Vector2] triangles
	var _items := {}                 # Vector2i -> RID
	var _after := {}                 # Vector2i -> Array of [a, b, colour, width]: lines over the layers

	func _init(o: CanvasItem, layer_colors: Array) -> void:
		owner = o
		colors = layer_colors
		_free_all(o)
		if not o.tree_exiting.is_connected(Bake._free_all.bind(o)):
			o.tree_exiting.connect(Bake._free_all.bind(o))

	static func _free_all(o: CanvasItem) -> void:
		for r in o.get_meta("bake_rids", []):
			RenderingServer.free_rid(r)
		o.set_meta("bake_rids", [])

	static func key(p: Vector2) -> Vector2i:
		return Vector2i(floori(p.x / CHUNK), floori(p.y / CHUNK))

	## The canvas item of the square holding `p`, for direct RenderingServer
	## drawing (styleboxes, lines). Drawn under the layers of that square.
	func item_at(p: Vector2) -> RID:
		var k := key(p)
		if not _items.has(k):
			var it := RenderingServer.canvas_item_create()
			RenderingServer.canvas_item_set_parent(it, owner.get_canvas_item())
			_items[k] = it
			var rids: Array = owner.get_meta("bake_rids", [])
			rids.append(it)
			owner.set_meta("bake_rids", rids)
		return _items[k]

	func _tris(layer: int, at: Vector2) -> Array:
		var k := key(at)
		if not _layers.has(k):
			var a := []
			for i in colors.size():
				a.append([])
			_layers[k] = a
		return _layers[k][layer]

	func rect(layer: int, r: Rect2, at: Vector2) -> void:
		var a := r.position
		var b := Vector2(r.end.x, r.position.y)
		var c := r.end
		var d := Vector2(r.position.x, r.end.y)
		_tris(layer, at).append_array([a, b, c, a, c, d])

	## Convex fan around pts[0] (a quarter disc, or any convex polygon).
	func fan(layer: int, pts: PackedVector2Array, at: Vector2) -> void:
		var t := _tris(layer, at)
		for i in range(1, pts.size() - 1):
			t.append_array([pts[0], pts[i], pts[i + 1]])

	## A line drawn over every layer of its square (lines batch on their own).
	func line_over(a: Vector2, b: Vector2, col: Color, width: float, at: Vector2) -> void:
		var k := key(at)
		if not _after.has(k):
			_after[k] = []
		_after[k].append([a, b, col, width])

	func circle(layer: int, c: Vector2, r: float, at: Vector2) -> void:
		var t := _tris(layer, at)
		var step := TAU / CIRCLE_SEGS
		var prev := c + Vector2(r, 0)
		for i in range(1, CIRCLE_SEGS + 1):
			var a := i * step
			var cur := c + Vector2(cos(a) * r, sin(a) * r)
			t.append_array([c, prev, cur])
			prev = cur

	func commit() -> void:
		for k in _layers.keys():
			var it := item_at(Vector2(k) * CHUNK)
			var ls: Array = _layers[k]
			for i in ls.size():
				var tri: Array = ls[i]
				if tri.is_empty():
					continue
				var pts := PackedVector2Array(tri)
				var idx := PackedInt32Array()
				idx.resize(pts.size())
				for j in pts.size():
					idx[j] = j
				RenderingServer.canvas_item_add_triangle_array(it, idx, pts, PackedColorArray([colors[i]]))
		for k in _after.keys():
			var it := item_at(Vector2(k) * CHUNK)
			for l in _after[k]:
				RenderingServer.canvas_item_add_line(it, l[0], l[1], l[2], l[3])
		_layers.clear()
		_after.clear()


## Everything that moves or changes: exit glow, flags, plates, gates, tallies.
static func draw(lv) -> void:


	var T: float = Clump.SIZE
	var t: float = lv._t
	# only what the camera can see: big maps have plates and gates far away
	var view := view_rect(lv, 16.0)
	if lv.exit_rect.size != Vector2.ZERO and view.intersects(lv.exit_rect.grow(90.0)):
		_exit(lv, lv.exit_rect, t)
	for cpc0 in lv.checkpoints:
		var cpc: Vector2 = cpc0
		var p := cpc - Vector2(T, T) * 0.5
		if not view.intersects(Rect2(p, Vector2(T, T)).grow(64.0)):
			continue
		var on: bool = lv.checkpoint.distance_to(cpc) < 2.0
		_flag(lv, p, T, t, on)
		# partly reached: show who is still missing (it needs the whole team)
		var got: int = lv.cp_touched.get(cpc, {}).size()
		if not on and got > 0:
			var txt := "%d/%d" % [got, lv.blobs.size()]
			var w := Look.text_w(txt, 9) + 12.0
			var at := p + Vector2(T * 0.5, -30.0)
			lv.draw_style_box(Look.box(Look.WHITE, 8.0, 2.0, Look.INK), Rect2(at - Vector2(w * 0.5, 8), Vector2(w, 16)))
			Look.text_c(lv, at, txt, 9, Look.INK)
	for k in lv.plates.keys():
		_plate(lv, k, lv.plates[k], T, t, view)
	for k in lv.gates.keys():
		_gate(lv, k, lv.gates[k], T, t, view)
	_tallies(lv, t)


## The world rect the camera shows right now (zoom and shake included),
## grown by `margin`. Everything when there is no camera yet.
static func view_rect(ci: CanvasItem, margin: float) -> Rect2:
	var xf := ci.get_canvas_transform()
	var vs := ci.get_viewport_rect().size
	if xf.get_scale().x <= 0.0:
		return Rect2(-1e7, -1e7, 2e7, 2e7)
	var inv := xf.affine_inverse()
	var r := Rect2(inv * Vector2.ZERO, Vector2.ZERO).expand(inv * vs)
	return r.grow(margin)


static func _tile(bk: Bake, lv, x: int, y: int, p: Vector2, T: float) -> void:
	var up := _solid(lv, x, y - 1)
	var dn := _solid(lv, x, y + 1)
	var lf := _solid(lv, x - 1, y)
	var rt := _solid(lv, x + 1, y)
	var mask := 0
	if not up and not lf: mask |= 1
	if not up and not rt: mask |= 2
	if not dn and not rt: mask |= 4
	if not dn and not lf: mask |= 8
	_cut_rect(bk, 0, Rect2(p, Vector2(T, T)), 7.0, mask, p)
	var h := _hash(x, y)
	# specks inside the rock
	if h % 3 == 0:
		bk.circle(1, p + Vector2(5 + h % 13, 9 + (h / 7) % 11), 1.6, p)
	if h % 5 == 1:
		bk.circle(1, p + Vector2(4 + (h / 3) % 15, 6 + (h / 11) % 14), 2.4, p)
	# lit goo lip along the top edge, with the odd drip
	if not up:
		var lm := (1 if not lf else 0) | (2 if not rt else 0)
		_cut_rect(bk, 2, Rect2(p, Vector2(T, 6)), 6.0, lm, p)
		bk.rect(3, Rect2(p + Vector2(0 if lf else 4, 1.5), Vector2(T - (0 if lf else 4) - (0 if rt else 4), 1.5)), p)
		if h % 4 == 0 and lf and rt:
			var dx := 5.0 + float(h % 14)
			var len := 3.0 + float(h % 5)
			bk.rect(2, Rect2(p + Vector2(dx - 2.5, 5), Vector2(5, len)), p)
			bk.circle(2, p + Vector2(dx, 5 + len), 2.5, p)


## Rect with the masked corners rounded (1 tl, 2 tr, 4 br, 8 bl), drawn
## without edge feathering so neighbouring tiles join with no seam.
static func _cut_rect(bk: Bake, layer: int, r: Rect2, rad: float, mask: int, at: Vector2) -> void:
	if mask == 0:
		bk.rect(layer, r, at)
		return
	rad = minf(rad, minf(r.size.x, r.size.y))
	var top_r := rad if mask & 3 else 0.0
	var bot_r := rad if mask & 12 else 0.0
	bk.rect(layer, Rect2(r.position.x, r.position.y + top_r, r.size.x, r.size.y - top_r - bot_r), at)
	var corners := [[1, r.position, Vector2(1, 1)], [2, Vector2(r.end.x, r.position.y), Vector2(-1, 1)],
		[4, r.end, Vector2(-1, -1)], [8, Vector2(r.position.x, r.end.y), Vector2(1, -1)]]
	# top and bottom strips between the corners
	if top_r > 0.0:
		var l := rad if mask & 1 else 0.0
		var rr := rad if mask & 2 else 0.0
		bk.rect(layer, Rect2(r.position.x + l, r.position.y, r.size.x - l - rr, top_r), at)
	if bot_r > 0.0:
		var l := rad if mask & 8 else 0.0
		var rr := rad if mask & 4 else 0.0
		bk.rect(layer, Rect2(r.position.x + l, r.end.y - bot_r, r.size.x - l - rr, bot_r), at)
	for c in corners:
		var bit: int = c[0]
		var cpos: Vector2 = c[1]
		var d: Vector2 = c[2]
		var band := top_r if bit <= 2 else bot_r
		if band <= 0.0:
			continue
		if mask & bit:
			# quarter disc
			var cen := cpos + d * rad
			var pts := PackedVector2Array([cen])
			var a0 := d.angle() + PI   # points back toward the corner
			for i in 9:
				var a := a0 - PI * 0.25 + PI * 0.5 * i / 8.0
				pts.append(cen + Vector2(cos(a), sin(a)) * rad)
			bk.fan(layer, pts, at)
		else:
			bk.rect(layer, Rect2(cpos + Vector2(minf(d.x, 0.0), minf(d.y, 0.0)) * rad, Vector2(rad, rad)), at)


## Thorns: the base strip on the square's canvas item, the thorns in the
## ink and hazard layers, the shine line over them.
static func _spikes(bk: Bake, p: Vector2, T: float) -> void:
	Look.box(Look.INK, 2.0).draw(bk.item_at(p), Rect2(p + Vector2(0, T - 5), Vector2(T, 5)))
	for i in 3:
		var x0 := p.x + i * T / 3.0
		var tip := Vector2(x0 + T / 6.0, p.y + T * 0.36)
		var a := Vector2(x0 + 0.5, p.y + T - 3)
		var b := Vector2(x0 + T / 3.0 - 0.5, p.y + T - 3)
		bk.fan(0, PackedVector2Array([a, tip, b]), p)
		# red, hot tip
		var k := 0.45
		bk.fan(4, PackedVector2Array([tip, tip.lerp(a, k), tip.lerp(b, k)]), p)
		bk.line_over(tip.lerp(a, 0.1), tip.lerp(a, 0.75), Color(1, 1, 1, 0.35), 1.0, p)


static func _flag(lv: CanvasItem, p: Vector2, T: float, t: float, on: bool) -> void:
	var base := p + Vector2(T * 0.3, T)
	lv.draw_style_box(Look.box(Look.INK, 2.0), Rect2(base + Vector2(-5, -3), Vector2(10, 3)))
	lv.draw_line(base, base + Vector2(0, -T - 6), Look.INK, 2.0)
	var top := base + Vector2(1, -T - 6)
	var col := Look.EXIT if on else Color("cfc8b8")
	var pts := PackedVector2Array()
	for i in 6:
		var u := i / 5.0
		pts.append(top + Vector2(u * 15.0, sin(t * 6.0 - u * 3.0) * 1.6 * u))
	for i in 6:
		var u := 1.0 - i / 5.0
		pts.append(top + Vector2(u * 15.0, 10.0 - u * 3.0 + sin(t * 6.0 - u * 3.0) * 1.6 * u))
	lv.draw_colored_polygon(pts, col)
	var out := PackedVector2Array(pts)
	out.append(pts[0])
	lv.draw_polyline(out, Look.INK, 1.5)
	if on:
		for i in 3:
			var a := t * 2.0 + i * TAU / 3.0
			Look.dot(lv, top + Vector2(7, 4) + Vector2(cos(a), sin(a)) * 13.0, 1.4, Look.EXIT)


## Coloured emblem shared by a plate and its gate (also differs by shape).
static func emblem(ci: CanvasItem, at: Vector2, letter: String, r: float, col: Color) -> void:
	match SHAPES.get(letter, 0):
		0:
			Look.dot(ci, at, r, col)
		1:
			ci.draw_colored_polygon(PackedVector2Array([at + Vector2(0, -r * 1.1), at + Vector2(r, r * 0.8), at + Vector2(-r, r * 0.8)]), col)
		2:
			ci.draw_rect(Rect2(at - Vector2(r, r) * 0.85, Vector2(r, r) * 1.7), col)
		3:
			ci.draw_colored_polygon(PackedVector2Array([at + Vector2(0, -r * 1.2), at + Vector2(r, 0), at + Vector2(0, r * 1.2), at + Vector2(-r, 0)]), col)


static func _plate(lv: CanvasItem, k: String, pl: Dictionary, T: float, t: float, view: Rect2) -> void:
	for a: Rect2 in pl.get("areas", [pl.area]):
		if view.intersects(a.grow(48.0)):
			_plate_piece(lv, k, pl, a, t)


static func _plate_piece(lv: CanvasItem, k: String, pl: Dictionary, a: Rect2, t: float) -> void:
	var col: Color = Look.LINK.get(k, Look.LINK.a)
	var pressed: bool = pl.weight >= pl.need
	var h := 3.0 if pressed else 7.0
	# housing
	var house := Rect2(a.position.x + 1, a.end.y - 4, a.size.x - 2, 4)
	lv.draw_style_box(Look.box(Look.INK, 2.0), house)
	# button
	var btn := Rect2(a.position.x + 4, a.end.y - 3 - h, a.size.x - 8, h + 1)
	lv.draw_style_box(Look.corner_box(Look.INK, 4, 3), btn.grow(1.5))
	lv.draw_style_box(Look.corner_box(col.lightened(0.15) if pressed else col, 4, 3), btn)
	if not pressed:
		lv.draw_rect(Rect2(btn.position + Vector2(3, 1.5), Vector2(btn.size.x - 6, 1.5)), Color(1, 1, 1, 0.4))
	# tally pill above
	var txt := "%d/%d" % [pl.weight, pl.need]
	var bob := 0.0 if pressed else sin(t * 4.0) * 1.5
	var w := Look.text_w(txt, 9) + 22.0
	var at := Vector2(a.get_center().x, a.end.y - 26 + bob)
	var pill := Rect2(at - Vector2(w * 0.5, 8), Vector2(w, 16))
	lv.draw_colored_polygon(PackedVector2Array([at + Vector2(-3, 7), at + Vector2(3, 7), at + Vector2(0, 11)]), Look.INK)
	lv.draw_style_box(Look.box(col if pressed else Look.WHITE, 8.0, 2.0, Look.INK), pill)
	emblem(lv, pill.position + Vector2(9, 8), k, 3.6, Look.WHITE if pressed else col)
	Look.text_c(lv, at + Vector2(5, 0), txt, 9, Look.WHITE if pressed else Look.INK)


static func _gate(lv: CanvasItem, k: String, g: Dictionary, T: float, t: float, view: Rect2) -> void:
	var col: Color = Look.LINK.get(k, Look.LINK.a)
	var open: float = g.open
	var cells: Array = g.cells
	if cells.is_empty():
		return
	for c in cells:
		var full := Rect2(c + Vector2(1, 1), Vector2(T - 2, T - 2))
		if not view.intersects(full.grow(8.0)):
			continue
		# ghost outline where the gate was
		if open > 0.0:
			var dash := Color(col, 0.55 * open)
			for i in 4:
				var u := full.position.x + 2 + i * (full.size.x / 4.0)
				lv.draw_line(Vector2(u, full.position.y), Vector2(u + 3, full.position.y), dash, 1.5)
				lv.draw_line(Vector2(u, full.end.y), Vector2(u + 3, full.end.y), dash, 1.5)
		# the block slides up into itself as it opens
		var hh := full.size.y * (1.0 - open)
		if hh < 0.5:
			continue
		var r := Rect2(full.position, Vector2(full.size.x, hh))
		lv.draw_style_box(Look.box(Look.INK, 4.0), r.grow(1.0))
		lv.draw_style_box(Look.box(col, 3.0), r.grow(-1.0))
		# diagonal stripes
		var x := r.position.x - r.size.y
		while x < r.end.x:
			var p0 := Vector2(maxf(x, r.position.x + 1), r.position.y + 1 + maxf(r.position.x + 1 - x, 0.0))
			var p1 := Vector2(minf(x + r.size.y, r.end.x - 1), r.position.y + 1 + minf(r.size.y - 2, r.end.x - 1 - x))
			if p1.x > p0.x and p1.y > p0.y:
				lv.draw_line(p0, p1, Color(1, 1, 1, 0.22), 3.0)
			x += 9.0
	# emblem on the middle block
	if open < 0.5:
		var mid: Vector2 = cells[cells.size() / 2] + Vector2(T, T) * 0.5
		Look.dot(lv, mid, 7.0, Look.INK)
		Look.dot(lv, mid, 5.5, Look.WHITE)
		emblem(lv, mid, k, 3.4, col)


static func _exit(lv: CanvasItem, er: Rect2, t: float) -> void:
	var outer := er.grow_individual(5, 14, 5, 0)
	var inner := er.grow_individual(-1, 9, -1, 0)
	var rad := minf(outer.size.x * 0.5, 26.0)
	# rays behind
	var c := inner.get_center() + Vector2(0, -6)
	for i in 10:
		var a := t * 0.4 + i * TAU / 10.0
		var d := Vector2(cos(a), sin(a))
		var n := Vector2(-d.y, d.x)
		lv.draw_colored_polygon(PackedVector2Array([c + n * 4.0, c + d * 70.0 + n * 12.0, c + d * 70.0 - n * 12.0, c - n * 4.0]),
			Color(Look.EXIT, 0.10))
	lv.draw_style_box(Look.corner_box(Look.INK, int(rad), 3), Rect2(outer.position + Vector2(0, 3), outer.size))
	lv.draw_style_box(Look.corner_box(Look.INK, int(rad), 3), outer)
	lv.draw_style_box(Look.corner_box(Look.EXIT_IN, int(rad - 4), 3), inner)
	# warm glow rising inside
	var pulse := 0.5 + 0.5 * sin(t * 3.0)
	lv.draw_style_box(Look.corner_box(Color(Look.EXIT, 0.25 + 0.15 * pulse), int(rad - 8), 3), inner.grow_individual(-5, -6, -5, 0))
	for i in 6:
		var u := fmod(t * 0.5 + i * 0.37, 1.0)
		var px := inner.position.x + inner.size.x * fmod(i * 0.61 + 0.2, 1.0)
		var py := inner.end.y - u * inner.size.y * 0.9
		Look.dot(lv, Vector2(px, py), 2.0 * (1.0 - u) + 0.5, Color(1, 1, 1, 0.8 * (1.0 - u)))
	# doorstep
	lv.draw_style_box(Look.box(Look.LIP, 2.0, 2.0, Look.INK), Rect2(outer.position.x - 4, outer.end.y - 4, outer.size.x + 8, 5))
	# sign
	var at := Vector2(outer.get_center().x, outer.position.y - 11)
	var w := Look.text_w("SAÍDA", 11) + 18.0
	lv.draw_line(at + Vector2(-w * 0.3, 6), outer.position + Vector2(outer.size.x * 0.5 - w * 0.3, 4), Look.INK, 2.0)
	lv.draw_line(at + Vector2(w * 0.3, 6), outer.position + Vector2(outer.size.x * 0.5 + w * 0.3, 4), Look.INK, 2.0)
	lv.draw_style_box(Look.box(Look.INK, 7.0), Rect2(at - Vector2(w * 0.5, 7) + Vector2(0, 2), Vector2(w, 16)))
	lv.draw_style_box(Look.box(Look.EXIT, 7.0, 2.0, Look.INK), Rect2(at - Vector2(w * 0.5, 9), Vector2(w, 17)))
	Look.text_c(lv, at - Vector2(0, 0.5), "SAÍDA", 11, Look.INK)


## Over every clump where someone holds SOLTAR: one dot per member, filled
## in its colour when that member holds. Shows who is still missing.
static func _tallies(lv, t: float) -> void:
	if Game.solo:
		return
	for c in lv.clumps:
		if not is_instance_valid(c) or c.members.size() < 2:
			continue
		var held: Dictionary = c._held
		var n: int = c.members.size()
		var on := 0
		var top := INF
		var cx := 0.0
		for m in c.members:
			if held.get(m, false):
				on += 1
			top = minf(top, m.global_position.y)
			cx += m.global_position.x
		if on == 0:
			continue
		cx /= n
		var gap := 11.0
		var w := n * gap + 10.0
		var at := Vector2(cx, top - Clump.SIZE * 0.5 - 44.0)
		var r := Rect2(at - Vector2(w * 0.5, 7), Vector2(w, 14))
		lv.draw_style_box(Look.box(Look.INK, 7.0), Rect2(r.position + Vector2(0, 2), r.size))
		lv.draw_style_box(Look.box(Look.WHITE, 7.0, 2.0, Look.INK), r)
		var order: Array = c.members.duplicate()
		order.sort_custom(func(a, b): return a.global_position.x < b.global_position.x)
		var i := 0
		for m in order:
			var p := Vector2(r.position.x + 5 + gap * 0.5 + i * gap, at.y)
			if held.get(m, false):
				Look.dot(lv, p, 4.0, Look.INK)
				Look.dot(lv, p, 3.0, m.color)
			else:
				lv.draw_arc(p, 3.2, 0, TAU, 12, Color(Look.INK, 0.5 + 0.5 * sin(t * 10.0)), 1.5)
			i += 1

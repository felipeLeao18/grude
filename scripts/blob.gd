class_name Blob
extends Node2D
## One character. Lives inside a Clump (alone or stuck to others).
## Draws itself: a soft square of goo with a face and its own little tuft
## (so the four read apart even without colour), a player tag at the start,
## a button bubble while holding SOLTAR and, in solo, the "you" arrow.

const COLORS := [
	Color("ff5d8f"),  # rosa
	Color("26c6da"),  # ciano
	Color("ffc93c"),  # amarelo
	Color("7ed957"),  # verde
]

var idx := 0
var color := Color.WHITE
var holding := false       # holding "soltar"
var active := false        # solo: the one you control
var face := 1.0            # -1 left, 1 right
var squash := Vector2.ONE
var tag := true            # show "J1" over the head for the first seconds (co-op)
var _blink := 0.0
var _t := 0.0
var _hold_a := 0.0         # eased 0..1 hold glow
var _act_a := 0.0          # eased 0..1 active marker
var _was_active := false
var _swap_pop := 0.0       # little burst when this one becomes active
var _n_last := 0           # clump size last frame: grows on a stick, shrinks on a pop
var _splat := 0.0          # 1 -> 0 flash after a stick or pop
var _body: StyleBoxFlat
const PUPIL := Color("1b1730")
var _belly: StyleBoxFlat


func setup(i: int) -> void:
	idx = i
	color = COLORS[i % COLORS.size()]
	_blink = Look.rng.randf_range(1.0, 4.0)
	_body = Look.box(color, 8.0, 2.0, color.darkened(0.55))
	_belly = Look.box(color.darkened(0.12), 7.0).duplicate()   # its corners change below
	_belly.corner_radius_top_left = 0
	_belly.corner_radius_top_right = 0


func _process(dt: float) -> void:
	_t += dt
	_blink -= dt
	if _blink < -0.12:
		_blink = Look.rng.randf_range(2.0, 5.0)
	squash = squash.lerp(Vector2.ONE, clampf(dt * 12.0, 0.0, 1.0))
	_hold_a = move_toward(_hold_a, 1.0 if _held() else 0.0, dt * 16.0)
	_act_a = move_toward(_act_a, 1.0 if active else 0.0, dt * 6.0)
	if active and not _was_active:
		_swap_pop = 1.0
	_was_active = active
	_swap_pop = move_toward(_swap_pop, 0.0, dt * 3.0)
	var p := get_parent()
	var n: int = p.members.size() if p != null and "members" in p else 1
	if _n_last > 0 and n != _n_last:
		_splat = 1.0
	_n_last = n
	_splat = move_toward(_splat, 0.0, dt * 3.5)
	# desempenho: redraw only when the picture changes. A body at rest looks
	# the same frame after frame (moving it is the node's transform, not a
	# redraw); drawing four of them every frame was the biggest _draw cost
	# what moves smoothly is compared in steps of 1/32 px (alphas in 1/255,
	# see Look.q): a fast machine stops redrawing a body that only crept a
	# hundredth of a pixel. _draw uses the exact values
	var h := Clump.SIZE * 0.5
	_qs = Look.qv(squash * h, 32.0, dt)
	_q_grow = Look.q(2.5 + 1.5 * (0.5 + 0.5 * sin(_t * 18.0)), 32.0, dt) if _hold_a > 0.0 else 0.0
	_q_glow = Look.q(15.0 + 2.0 * sin(_t * 5.0), 32.0, dt) if _act_a > 0.0 else 0.0
	_q_bob = Look.q(sin(_t * 6.0) * 2.0, 32.0, dt) if _act_a > 0.0 else 0.0
	var tag_on := tag and not Game.solo and _t < 4.0
	_q_tag_a = Look.q(clampf(4.0 - _t, 0.0, 1.0) * clampf(_t * 4.0, 0.0, 1.0), 255.0, dt) if tag_on else 0.0
	_q_tag_bob = Look.q(sin(_t * 5.0) * 1.5, 32.0, dt) if tag_on else 0.0
	var look := _look_now()
	if look != _last_look:
		_last_look = look
		queue_redraw()


var _last_look: Array = []
var _qs := Vector2(12, 12)   # half size of the body (px, in 1/32 steps; the seams compare it too)
var _q_grow := 0.0           # hold halo growth
var _q_glow := 0.0           # solo ground glow radius
var _q_bob := 0.0            # solo arrow bob
var _q_tag_a := 0.0          # co-op "J1" tag fade and bob
var _q_tag_bob := 0.0


## Everything the picture depends on (see _draw): redrawn only when it changes.
func _look_now() -> Array:
	return [_qs, _blink < 0.0, face, _splat, _covered(), _held(), _flying(), Game.solo, active, tag,
		_hold_a, _act_a, _swap_pop, _q_grow, _q_glow, _q_bob, _q_tag_a, _q_tag_bob,
		Look.glyph_for(idx, "soltar") if _hold_a > 0.0 else ""]


func kick(s: Vector2) -> void:
	squash = s


## Holding SOLTAR, even when covered by someone on top (the clump knows).
func _held() -> bool:
	var p := get_parent()
	if p != null and "_held" in p:
		return bool(p._held.get(self, false))
	return holding


func _covered() -> bool:
	var p := get_parent()
	if p == null or not ("_home" in p) or not p.has_method("cells"):
		return false
	if not p._home.has(self):
		return false
	var c := Vector2i((p._home[self] / Clump.SIZE).round())
	# desempenho: the clump's map of this frame (cells() built a new one per blob)
	var cl: Dictionary = p.draw_cells if "draw_cells" in p and not p.draw_cells.is_empty() else p.cells()
	return cl.has(c + Vector2i(0, -1))


func _flying() -> bool:
	var p := get_parent()
	return p != null and "flying" in p and bool(p.flying)


func _draw() -> void:
	if _body == null:
		setup(idx)
	var h := Clump.SIZE * 0.5
	var sx := h * squash.x
	var sy := h * squash.y
	var off := Vector2(0, h - sy)          # squash keeps the feet on the ground
	var body := Rect2(off + Vector2(-sx, -sy), Vector2(sx * 2, sy * 2))
	var dark := color.darkened(0.55)
	var covered := _covered()
	var held := _held()
	var solo_idle := Game.solo and not active and tag
	# desempenho: one clear rect (no pixels) gives Godot this body's box, so
	# the dots below skip their own (they are meshes: see Look.dot)
	draw_rect(body.grow(12.0), Color(0, 0, 0, 0))

	# hold: a pulsing white halo around the body, everyone in the clump shows it
	if _hold_a > 0.0:
		var pulse := 0.5 + 0.5 * sin(_t * 18.0)
		draw_style_box(Look.box(Color(1, 1, 1, 0.9 * _hold_a), 10.0), body.grow(2.5 + 1.5 * pulse))
	# solo active: a soft ground glow
	if _act_a > 0.0:
		draw_set_transform(Vector2(0, h + 1), 0.0, Vector2(1.0, 0.3))
		Look.dot(self, Vector2.ZERO, 15.0 + 2.0 * sin(_t * 5.0), Color(color, 0.4 * _act_a), false)   # desempenho: was draw_circle
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# tuft on top (drawn first so the body overlaps its root)
	if not covered:
		_tuft(off + Vector2(0, -sy), dark)

	draw_style_box(_body, body)
	var belly := Rect2(body.position + Vector2(2, sy * 1.15), Vector2(sx * 2 - 4, sy * 0.85 - 2))
	draw_style_box(_belly, belly)
	# shine
	draw_style_box(Look.box(Color(1, 1, 1, 0.55), 2.0), Rect2(body.position + Vector2(4, 3.5), Vector2(sx * 0.6, 3)))
	Look.dot(self, body.position + Vector2(4 + sx * 0.6 + 3.0, 5.0), 1.4, Color(1, 1, 1, 0.55), false)

	if _splat > 0.0:
		# stick / pop: the body flashes light and sparks fly off
		draw_style_box(Look.box(Color(1, 1, 1, 0.55 * _splat), 8.0), body)
		var k := 1.0 - _splat
		for i in 5:
			var a := i * TAU / 5.0 + idx * 0.7 - PI * 0.5
			var at := off + Vector2(cos(a), sin(a)) * (16.0 + 14.0 * k)
			_spark(at, 3.5 * _splat + 1.0, Color(color.lightened(0.2), _splat), Color(Look.INK, _splat))

	# face
	var ey := off.y - sy * 0.18
	var ex := 4.6
	var look := Vector2(face * 1.4, 0.3)
	var lid := 0.0
	if solo_idle:
		lid = 0.5           # sleepy: not the one you control
	if held:
		lid = maxf(lid, 0.3)
	for side in [-1.0, 1.0]:
		var c := Vector2(side * ex + face * 1.6, ey)
		if _blink < 0.0:
			draw_line(c + Vector2(-2.6, 0.5), c + Vector2(2.6, 0.5), dark, 1.6)
			continue
		Look.dot(self, c, 3.6, Color.WHITE, false)
		Look.dot(self, c + look, 2.0, PUPIL, false)
		Look.dot(self, c + look + Vector2(-0.7, -0.8), 0.6, Color.WHITE, false)
		if lid > 0.0:
			var lh := 7.4 * lid
			draw_rect(Rect2(c + Vector2(-3.9, -3.9), Vector2(7.8, lh)), color)
			draw_line(c + Vector2(-3.6, -3.9 + lh), c + Vector2(3.6, -3.9 + lh), dark, 1.2)
	# cheeks
	for side in [-1.0, 1.0]:
		Look.dot(self, Vector2(side * 8.0 + face * 1.0, ey + 4.6), 1.9, Color(1.0, 0.42, 0.5, 0.4), false)
	# mouth
	var m := Vector2(face * 1.6, ey + 5.2)
	if _flying():
		Look.dot(self, m, 1.9, dark, false)
	elif held:
		draw_line(m + Vector2(-2.2, 0), m + Vector2(2.2, 0), dark, 1.4)
	else:
		draw_arc(m + Vector2(0, -1.4), 2.3, 0.4, PI - 0.4, 8, dark, 1.3)

	# hold bubble: the button to keep pressed, over the head
	if _hold_a > 0.0 and not covered:
		var at := off + Vector2(0, -sy - 16.0 - 2.0 * _hold_a)
		var g := Look.glyph_for(idx, "soltar")
		var sz := 9
		var w := Look.cap_w(g, sz) + 6.0
		var bub := Rect2(at - Vector2(w * 0.5, 9.5), Vector2(w, 19))
		Look.tri(self, at + Vector2(-4, 8), at + Vector2(4, 8), at + Vector2(0, 13), Color(Look.INK, _hold_a))  # desempenho: was draw_colored_polygon
		draw_style_box(Look.box(Color(1, 1, 1, _hold_a), 9.0, 2.0, Color(Look.INK, _hold_a)), bub)
		Look.cap(self, at, g, sz, _hold_a)

	# solo: the "you" arrow
	if _act_a > 0.0 and not covered:
		var bob := sin(_t * 6.0) * 2.0
		var lift := 22.0 * _hold_a
		var sc := _act_a * (1.0 + 0.5 * _swap_pop)
		var tip := off + Vector2(0, -sy - 8 + bob - lift)
		var pts := PackedVector2Array([tip, tip + Vector2(-7, -8) * sc, tip + Vector2(-3, -8) * sc,
			tip + Vector2(-3, -15) * sc, tip + Vector2(3, -15) * sc, tip + Vector2(3, -8) * sc, tip + Vector2(7, -8) * sc])
		var outl := PackedVector2Array(pts)
		outl.append(pts[0])
		draw_polyline(outl, Look.INK, 4.5, true)
		draw_colored_polygon(pts, Color.WHITE)
		Look.tri(self, tip + Vector2(0, -3) * sc, tip + Vector2(-3.5, -7) * sc, tip + Vector2(3.5, -7) * sc, color)  # desempenho: was draw_colored_polygon
		if _swap_pop > 0.0:
			draw_arc(off + Vector2(0, -2), 18.0 + 14.0 * (1.0 - _swap_pop), 0, TAU, 24, Color(color, _swap_pop), 2.5)
	elif tag and not Game.solo and _t < 4.0 and not covered and _hold_a <= 0.0:
		# co-op: who is who, for the first seconds
		var a := clampf(4.0 - _t, 0.0, 1.0) * clampf(_t * 4.0, 0.0, 1.0)
		var at := off + Vector2(0, -sy - 15 + sin(_t * 5.0) * 1.5)
		var txt := "J%d" % (idx + 1)
		var w := Look.text_w(txt, 9) + 9.0
		Look.tri(self, at + Vector2(-3, 6), at + Vector2(3, 6), at + Vector2(0, 10), Color(Look.INK, a))  # desempenho: was draw_colored_polygon
		draw_style_box(Look.box(Color(color.darkened(0.3), a), 6.0, 2.0, Color(Look.INK, a)), Rect2(at - Vector2(w * 0.5, 7.5), Vector2(w, 15)))
		Look.text_c(self, at, txt, 9, Color(1, 1, 1, a))


func _spark(at: Vector2, r: float, col: Color, edge: Color) -> void:
	var pts := PackedVector2Array()
	for i in 8:
		var a := i * TAU / 8.0
		pts.append(at + Vector2(cos(a), sin(a)) * (r if i % 2 == 0 else r * 0.4))
	var o := PackedVector2Array(pts)
	o.append(pts[0])
	draw_polyline(o, edge, 1.5)
	draw_colored_polygon(pts, col)


## Each character has its own tuft: sprout, curl, ears, antenna.
func _tuft(top: Vector2, dark: Color) -> void:
	var x := face * 1.5
	match idx % 4:
		0:   # sprout
			draw_line(top + Vector2(x, 1), top + Vector2(x, -4), dark, 1.6)
			Look.tri(self, top + Vector2(x, -4), top + Vector2(x + 5, -8.5), top + Vector2(x + 7.5, -4), Color("5cc86b"))  # desempenho: was draw_colored_polygon
			Look.tri(self, top + Vector2(x, -3), top + Vector2(x - 5, -6.5), top + Vector2(x - 5.5, -2.5), Color("3f9a4f"))  # desempenho: was draw_colored_polygon
		1:   # curl
			draw_arc(top + Vector2(x, -3.5), 3.2, PI * 0.5, PI * 2.2, 12, dark, 3.6)
			draw_arc(top + Vector2(x, -3.5), 3.2, PI * 0.5, PI * 2.2, 12, color, 1.6)
		2:   # ears
			for s in [-1.0, 1.0]:
				Look.dot(self, top + Vector2(s * 6.5, 1.5), 4.2, dark, false)
				Look.dot(self, top + Vector2(s * 6.5, 1.5), 2.8, color, false)
		3:   # antenna
			draw_line(top + Vector2(x, 1), top + Vector2(x + 2, -6), dark, 1.6)
			Look.dot(self, top + Vector2(x + 2, -7), 2.7, dark, false)
			Look.dot(self, top + Vector2(x + 2, -7), 1.6, Look.WHITE, false)

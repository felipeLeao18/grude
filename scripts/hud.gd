extends Control
## Screen-space HUD for a level, all drawn by hand so button names show as
## real button caps: level pill, exit tally with each character's face,
## hint bar, controls, the death splat and the win banner with confetti.

var level: Node
var title := ""
var name_txt := ""
var hint := ""
var status := ""
var _t := 0.0
var _hint_t := 0.0
var _death_t := 0.0
var _was_flash := false
var _win_t := -1.0
var _confetti: Array = []
var _deaths_seen := 0
var _last_look: Array = []
var _hop := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(dt: float) -> void:
	_t += dt
	_hint_t += dt
	var fl: float = level._flash if level else 0.0
	if fl > 0.0 and not _was_flash:
		_death_t = 0.0
	_was_flash = fl > 0.0
	_death_t += dt
	if level and level._done and _win_t < 0.0:
		_win_t = 0.0
		_burst()
	if _win_t >= 0.0:
		_win_t += dt
	for c in _confetti:
		c.v.y += 260.0 * dt
		c.v.x *= 1.0 - 1.5 * dt
		c.p += c.v * dt
		c.r += c.w * dt
	# redraw only while something moves or changes: most frames the HUD is
	# still, and rebuilding its boxes and text every frame was its whole cost
	var sig := _look_now()
	if sig != _last_look or _animating(fl):
		_last_look = sig
		queue_redraw()


## Everything the still HUD shows, to notice when it changes.
func _look_now() -> Array:
	_hop = false
	var out: Array = [title, name_txt, hint, status, get_viewport_rect().size, Game.solo]
	if level:
		var er: Rect2 = level.exit_rect
		for b in level.blobs:
			var ok: bool = is_instance_valid(b) and er.size != Vector2.ZERO and er.grow(4).has_point(b.global_position)
			_hop = _hop or ok
			out.append(ok)
			out.append(is_instance_valid(b) and b.active)
		out.append(level.boss != null)
	return out


func _animating(fl: float) -> bool:
	# (a little past each animation's end, so its last frame is the rest pose)
	return (fl > 0.0 or _death_t <= 0.8 or _win_t >= 0.0
		or (hint != "" and _hint_t <= 0.5)   # hint sliding in (done at 0.33 s)
		or _hop)                              # a face in the exit hops


func _burst() -> void:
	var s := get_viewport_rect().size
	for i in 90:
		var from := Vector2(s.x * (0.5 + Look.rng.randf_range(-0.12, 0.12)), s.y * 0.45)
		var a := Look.rng.randf_range(-PI * 0.95, -PI * 0.05)
		var sp := Look.rng.randf_range(160.0, 420.0)
		_confetti.append({"p": from, "v": Vector2(cos(a), sin(a)) * sp, "r": Look.rng.randf() * TAU,
			"w": Look.rng.randf_range(-9.0, 9.0), "c": Blob.COLORS[i % 4] if i % 5 != 4 else Look.EXIT,
			"s": Look.rng.randf_range(3.0, 5.5)})


func _draw() -> void:
	var s := get_viewport_rect().size
	_draw_title()
	_draw_tally(s)
	_draw_status(s)
	_draw_hint(s)
	_draw_death(s)
	_draw_win(s)


func _draw_title() -> void:
	var f := Look.font(true)
	var num := title
	var nw := Look.text_w(num, 10) + 14.0
	var tw := Look.text_w(name_txt, 13) + 18.0
	var r := Rect2(8, 8, nw + tw, 24)
	draw_style_box(Look.box(Color(Look.INK, 0.92), 12.0), Rect2(r.position + Vector2(0, 2), r.size))
	draw_style_box(Look.box(Look.WHITE, 12.0, 2.0, Look.INK), r)
	draw_style_box(Look.box(Look.INK, 10.0), Rect2(r.position + Vector2(3, 3), Vector2(nw - 2, 18)))
	Look.text_c(self, r.position + Vector2(3 + (nw - 2) * 0.5, 12), num, 10, Look.WHITE)
	draw_string(f, r.position + Vector2(nw + 8, 17), name_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Look.INK)


## Faces of every character, ticked when inside the exit.
func _draw_tally(s: Vector2) -> void:
	if level == null or level.boss != null:   # the boss bar sits there
		return
	var bl: Array = level.blobs
	var n := bl.size()
	if n == 0:
		return
	var er: Rect2 = level.exit_rect
	var gap := 22.0
	var w := n * gap + 58.0
	var r := Rect2(s.x * 0.5 - w * 0.5, 8, w, 24)
	draw_style_box(Look.box(Color(Look.INK, 0.92), 12.0), Rect2(r.position + Vector2(0, 2), r.size))
	draw_style_box(Look.box(Look.WHITE, 12.0, 2.0, Look.INK), r)
	# little door icon
	var d := r.position + Vector2(14, 13)
	draw_style_box(Look.corner_box(Look.INK, 6, 3), Rect2(d + Vector2(-7, -9), Vector2(14, 17)))
	draw_style_box(Look.corner_box(Look.EXIT, 4, 3), Rect2(d + Vector2(-4.5, -6.5), Vector2(9, 14.5)))
	var inside := 0
	for i in n:
		var b = bl[i]
		var ok: bool = is_instance_valid(b) and er.size != Vector2.ZERO and er.grow(4).has_point(b.global_position)
		if ok:
			inside += 1
		var c := r.position + Vector2(36 + i * gap, 12)
		var col: Color = Blob.COLORS[i % 4]
		var hop := -2.0 * absf(sin(_t * 8.0 + i)) if ok else 0.0
		draw_style_box(Look.box(col if ok else Color(col, 0.35), 4.0, 1.5, Color(col.darkened(0.5), 1.0 if ok else 0.4)),
			Rect2(c + Vector2(-7, -7 + hop), Vector2(14, 14)))
		Look.dot(self, c + Vector2(-2.5, -1 + hop), 1.6, Color(1, 1, 1, 1.0 if ok else 0.6))
		Look.dot(self, c + Vector2(2.5, -1 + hop), 1.6, Color(1, 1, 1, 1.0 if ok else 0.6))
		if Game.solo and is_instance_valid(b) and b.active:
			draw_colored_polygon(PackedVector2Array([c + Vector2(0, 13), c + Vector2(-3, 17), c + Vector2(3, 17)]), Look.INK)
	Look.text_c(self, Vector2(r.end.x - 13, r.position.y + 12), "%d/%d" % [inside, n], 9, Look.INK, 0, Color.TRANSPARENT, true)


func _draw_status(s: Vector2) -> void:
	if status == "":
		return
	var sz := 9
	var w := Look.rich_w(status, sz) + 16.0
	var r := Rect2(s.x - 8 - w, 8, w, 24)
	draw_style_box(Look.box(Color(Look.WHITE, 0.85), 12.0, 2.0, Color(Look.INK, 0.25)), r)
	Look.rich(self, r.get_center(), status, sz, Look.INK)


func _draw_hint(s: Vector2) -> void:
	if hint == "" or _win_t >= 0.0:
		return
	var sz := 11
	var w := Look.rich_w(hint, sz) + 28.0
	var r := Rect2(s.x * 0.5 - w * 0.5, s.y - 36, w, 28)
	var a := clampf(_hint_t * 3.0, 0.0, 1.0)
	var slide := (1.0 - a) * 20.0
	r.position.y += slide
	draw_style_box(Look.box(Color(Look.INK, 0.9 * a), 14.0), Rect2(r.position + Vector2(0, 3), r.size))
	draw_style_box(Look.box(Color(Look.WHITE, a), 14.0, 2.0, Color(Look.INK, a)), r)
	Look.rich(self, r.get_center(), hint, sz, Look.INK, a)


func _draw_death(s: Vector2) -> void:
	var fl: float = level._flash if level else 0.0
	if fl <= 0.0 and _death_t > 0.6:
		return
	var k := clampf(_death_t / 0.55, 0.0, 1.0)
	# hard red flash that drains away, with dark edges closing in
	var a := (1.0 - k) * 0.55
	draw_rect(Rect2(Vector2.ZERO, s), Color(Look.HAZARD, a))
	var edge := 26.0 + 40.0 * k
	var ec := Color(Look.INK, 0.55 * (1.0 - k * 0.5))
	draw_rect(Rect2(0, 0, s.x, edge * 0.6), ec)
	draw_rect(Rect2(0, s.y - edge * 0.6, s.x, edge * 0.6), ec)
	if fl > 0.0:
		# stamp
		var sc := 1.0 + 0.6 * pow(1.0 - minf(_death_t / 0.12, 1.0), 2.0)
		var c := s * 0.5
		draw_set_transform(c, -0.08, Vector2(sc, sc))
		var w := Look.text_w("ESPLAFT!", 34) + 30.0
		draw_style_box(Look.box(Look.WHITE, 10.0, 3.0, Look.INK), Rect2(Vector2(-w * 0.5, -26), Vector2(w, 50)))
		Look.text_c(self, Vector2(0, -1), "ESPLAFT!", 34, Look.HAZARD, 6, Look.INK)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_win(s: Vector2) -> void:
	if _win_t < 0.0:
		return
	var k := clampf(_win_t / 0.35, 0.0, 1.0)
	draw_rect(Rect2(Vector2.ZERO, s), Color(Look.WHITE, 0.35 * k))
	# ribbon across the screen
	var cy := s.y * 0.45
	var bh := 70.0 * (1.0 - pow(1.0 - k, 3.0))
	draw_rect(Rect2(0, cy - bh * 0.5 + 4, s.x, bh), Color(Look.INK, 0.6))
	draw_rect(Rect2(0, cy - bh * 0.5, s.x, bh), Look.INK)
	var stripe := 0
	for x in range(-40, int(s.x) + 40, 28):
		var xx := float(x) + fmod(_win_t * 40.0, 28.0)
		draw_colored_polygon(PackedVector2Array([Vector2(xx, cy - bh * 0.5), Vector2(xx + 12, cy - bh * 0.5),
			Vector2(xx + 2, cy - bh * 0.5 + 6), Vector2(xx - 10, cy - bh * 0.5 + 6)]), Blob.COLORS[stripe % 4])
		draw_colored_polygon(PackedVector2Array([Vector2(xx, cy + bh * 0.5 - 6), Vector2(xx + 12, cy + bh * 0.5 - 6),
			Vector2(xx + 2, cy + bh * 0.5), Vector2(xx - 10, cy + bh * 0.5)]), Blob.COLORS[(stripe + 2) % 4])
		stripe += 1
	# title bounces in, letter by letter
	var word := "GRUDOU!"
	var sz := 46
	var f := Look.font(true)
	var total := Look.text_w(word, sz) + (word.length() - 1) * 2.0
	var x0 := s.x * 0.5 - total * 0.5
	for i in word.length():
		var ch := word[i]
		var lt := clampf((_win_t - 0.08 * i) / 0.3, 0.0, 1.0)
		var bounce := 1.0 - pow(1.0 - lt, 3.0)
		var over := sin(lt * PI) * 0.35
		var cw := f.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		var y := cy + sz * 0.36 - 30.0 * (1.0 - bounce) + sin(_win_t * 6.0 + i) * 2.0 * bounce
		var col: Color = Blob.COLORS[i % 4] if i < word.length() - 1 else Look.EXIT
		var at := Vector2(x0 + cw * 0.5, y - sz * 0.36)
		draw_set_transform(at, sin(_win_t * 4.0 + i) * 0.06, Vector2.ONE * (bounce + over))
		draw_string_outline(f, Vector2(-cw * 0.5, sz * 0.36), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, 10, Look.WHITE)
		draw_string(f, Vector2(-cw * 0.5, sz * 0.36), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		x0 += cw + 2.0
	var d: int = level._deaths if level else 0
	var tail := "sem nenhum esplaft!" if d == 0 else "%d esplaft%s" % [d, "" if d == 1 else "s"]
	var sub := "fase %d completa  ·  %s" % [Game.level_index + 1, tail]
	# capitulo2: the boss closes chapter 1; the last level closes the game (for now)
	if level and level.boss != null:
		sub = "fim do capítulo 1  ·  %s" % tail
	elif Game.level_index + 1 >= Game.levels.size():
		sub = "fim do jogo, por enquanto  ·  %s" % tail

	Look.text_c(self, Vector2(s.x * 0.5, cy + bh * 0.5 + 16), sub, 12, Look.INK, 5, Look.WHITE)
	for c in _confetti:
		draw_set_transform(c.p, c.r, Vector2(1.0, 0.55 + 0.45 * absf(sin(c.r * 2.0))))
		draw_rect(Rect2(-c.s * 0.5, -c.s * 0.5, c.s, c.s * 0.6), c.c)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

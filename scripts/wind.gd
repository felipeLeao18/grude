class_name Wind
extends Node2D
## Capítulo 2: VENTO. Air cells in the grid blow: '|' sobe, '>' empurra para
## a direita, '<' para a esquerda. A vent grille is drawn on the rock the
## wind comes out of.
##
## The push depends only on WHERE the members are, HOW MANY are stuck
## together and how fast they already go (stateless: nothing extra to sync
## online). "Coverage" = the share of the clump's members inside that wind.
##
## UPDRAFT '|': an upward acceleration, UP[n] x coverage.
##   1 alone 2600 (more than gravity: floats up to the top of the column)
##   2 stuck 1050 (sinks: a jump goes ~3.8 tiles instead of 2.4, falls glide)
##   3 stuck  560, 4 stuck 340 (a little higher, a little slower: heavy)
##   A group never gets more than 70% of the gravity it feels back, so no
##   group can hover (not even holding jump at the apex).
## SIDE WIND '>' '<': drags the body toward the wind's own speed (260 px/s),
##   at a rate DRAG[n] x coverage. Against the wind the drag fights the walk:
##   on the ground alone you are blown back hard, and any clump that is all
##   inside the band (a row of 2, 3 or 4, a 2x2 square) is pushed back
##   slowly; in the air everyone loses ground. A TALL clump only has its feet
##   in a low band (a tower in a band one tile tall: half the drag; a tower
##   of 3-4 in a band two tiles tall: 2/3 or 1/2) and walks against it.
##   With the wind every jump goes far.
##
## Level hook: level._build calls Wind.make(level). Clump._physics_process
## asks push() once per frame (capitulo2 hooks).

const UP := [0.0, 2600.0, 1050.0, 560.0, 340.0]   # updraft accel by clump size
const DRAG := [0.0, 14.0, 9.0, 9.5, 9.5]          # side-wind drag rate by clump size (rows of any size are held back)
## FLOOR WIND ("vento rasteiro": a side-wind cell lying on rock) grabs by the
## feet too, so a row hopping through it never gets out of it, and it pulls a
## little harder: a flat clump (all in it) is pushed back, a tall one (half or
## two thirds in it) walks against it.
const LOW_DRAG := [0.0, 14.0, 10.5, 16.0, 16.0]
const FOOT := 10.0
const RISE := 300.0          # a floater rises at most this fast
const RISE_GROUP := 200.0    # a group is helped by the updraft only below this rise speed
const GROUP_LIFT := 0.7      # a group gets back at most this share of its gravity
const WIND_V := 260.0        # side wind speed
const BRAKE := 1.6           # updraft on a falling floater
const GRIP := 2500.0         # a body at rest on the ground holds if DRAG x WIND_V is under this
const DIRS := {"|": Vector2(0, -1), ">": Vector2(1, 0), "<": Vector2(-1, 0)}
const AIR := Color("dff3f1")
const STREAK := Color("5fb3c4")
const STREAK_2 := Color("fffdf8")

var level: Node
var cells := {}          # Vector2i -> Vector2 direction
var low := {}            # Vector2i -> true: side wind lying on rock (floor wind)
var regions: Array = []  # [Rect2 (px), Vector2 dir]
var vents: Array = []    # [Rect2 (px) of the rock face, Vector2 dir]
var _t := 0.0
var _inside := {}        # Clump -> was in the wind (cosmetic: whoosh + puff)
var _trace := 0          # --trace N: log every clump every N frames (scenario authoring)
var _overview := false   # --overview: camera shows the whole map (screenshots)


static func make(lv: Node) -> Wind:
	var tr := 0
	var a := OS.get_cmdline_user_args()
	var i := a.find("--trace")
	if i >= 0 and i + 1 < a.size():
		tr = int(a[i + 1])
	var found := false
	for row in lv.grid:
		for ch in DIRS.keys():
			if String(row).contains(ch):
				found = true
	var ov := a.has("--overview")
	if not found and tr <= 0 and not ov:
		return null
	if not Sfx._streams.has("vento"):
		# a soft rising breath of noise (Sfx recipes live there; this one is ours)
		Sfx._streams["vento"] = Sfx._make(0.42, func(t: float, d: float) -> float:
			var sw := sin(PI * t / d)
			var flt := 0.55 + 0.45 * sin(TAU * lerpf(5.0, 11.0, t / d) * t)
			return Sfx._noise() * 0.42 * sw * sw * flt)
	var w := Wind.new()
	w.level = lv
	w._trace = tr
	w._overview = ov
	if ov:
		w.process_priority = 1000   # after the zoom feel (Clump.fx), so the whole map stays framed
	w._parse()
	lv.add_child(w)
	return w


func _parse() -> void:
	var T: float = Clump.SIZE
	var grid: PackedStringArray = level.grid
	for y in grid.size():
		var row: String = grid[y]
		for x in row.length():
			var ch := row[x]
			if DIRS.has(ch):
				cells[Vector2i(x, y)] = DIRS[ch]
			elif ch >= "a" and ch <= "d" and y > 0 and x < grid[y - 1].length() and grid[y - 1][x] == "|":
				cells[Vector2i(x, y)] = DIRS["|"]   # a plate under an updraft sits in it
			elif ch in ["A", "B", "D", "-"] and y + 1 < grid.size() and x < grid[y + 1].length() and grid[y + 1][x] == "|":
				cells[Vector2i(x, y)] = DIRS["|"]   # an open gate (or a thin ledge) across an updraft lets it through
			elif ch >= "a" and ch <= "d":
				# a plate laid inside a side-wind band (the same wind on both ends of
				# the plate) is in that wind: a lone body is blown off it
				var x0 := x
				var x1 := x
				while x0 > 0 and row[x0 - 1] == ch:
					x0 -= 1
				while x1 + 1 < row.length() and row[x1 + 1] == ch:
					x1 += 1
				if x0 > 0 and x1 + 1 < row.length() and row[x0 - 1] == row[x1 + 1] and row[x0 - 1] in ["<", ">"]:
					cells[Vector2i(x, y)] = DIRS[row[x0 - 1]]
	# a run of plates and gates laid across a side wind (the same wind on both
	# ends) is in that wind: a loner blown onto the plate is pinned against
	# the closed gate, and blown on through it once it opens
	for y in grid.size():
		var row: String = grid[y]
		var x := 0
		while x < row.length():
			if not "abcdABD".contains(row[x]):
				x += 1
				continue
			var x1 := x
			while x1 + 1 < row.length() and "abcdABD".contains(row[x1 + 1]):
				x1 += 1
			if x > 0 and x1 + 1 < row.length() and row[x - 1] == row[x1 + 1] and row[x - 1] in ["<", ">"]:
				for k in range(x, x1 + 1):
					cells[Vector2i(k, y)] = DIRS[row[x - 1]]
			x = x1 + 1
	for c: Vector2i in cells.keys():
		if cells[c].x != 0.0 and _solid(c + Vector2i(0, 1)):
			low[c] = true
	# regions: vertical runs for updrafts, horizontal runs for side wind,
	# then merged with identical neighbours so each draws as one block
	var done := {}
	for c: Vector2i in cells.keys():
		if done.has(c):
			continue
		var d: Vector2 = cells[c]
		var vert := d.y != 0.0
		# grow a run along the wind
		var a := c
		var b := c
		var step := Vector2i(0, 1) if vert else Vector2i(1, 0)
		while cells.get(a - step, Vector2.ZERO) == d and not done.has(a - step):
			a -= step
		while cells.get(b + step, Vector2.ZERO) == d and not done.has(b + step):
			b += step
		var k := a
		while true:
			done[k] = true
			if k == b:
				break
			k += step
		regions.append([Rect2(Vector2(a) * T, Vector2(b - a + Vector2i.ONE) * T), d])
		# the vent: the solid tile the wind comes out of
		var src := (b + Vector2i(0, 1)) if vert else (a - Vector2i(1, 0) if d.x > 0.0 else b + Vector2i(1, 0))
		if _solid(src):
			vents.append([Rect2(Vector2(src) * T, Vector2(T, T)), d])
	z_index = 0
	# drawn once: the pale air under the rock (z -2), the grilles over it
	for part in 2:
		var st := Static.new()
		st.w = self
		st.part = part
		st.z_index = -2 if part == 0 else 1
		add_child(st)


func _solid(c: Vector2i) -> bool:
	var grid: PackedStringArray = level.grid
	if c.y < 0 or c.y >= grid.size():
		return false
	var row: String = grid[c.y]
	return c.x >= 0 and c.x < row.length() and row[c.x] == "#"


## Wind under one point (a member's centre).
func at(p: Vector2) -> Vector2:
	return cells.get(Vector2i((p / Clump.SIZE).floor()), Vector2.ZERO)


## What one body feels: the updraft at its centre, and a side wind at its
## centre or, failing that, at its head (HEAD px up). A floater resting at
## the top of a column with a side wind right above it is caught by its head
## every frame, so it is blown out of the column instead of bobbing in and
## out of the wind (and slipping across it by holding against it).
const HEAD := 10.0
func feel(p: Vector2) -> Vector2:
	var d := at(p)
	if d.x == 0.0:
		var h := at(p - Vector2(0, HEAD))
		if h.x != 0.0:
			d.x = h.x
		else:
			var fp := p + Vector2(0, FOOT)
			if low.has(Vector2i((fp / Clump.SIZE).floor())):
				d.x = at(fp).x
	return d


## Is the side wind this body feels floor wind?
func _low(p: Vector2) -> bool:
	if low.is_empty():
		return false
	var T: float = Clump.SIZE
	if low.has(Vector2i((p / T).floor())):
		return true
	return at(p).x == 0.0 and at(p - Vector2(0, HEAD)).x == 0.0 and low.has(Vector2i(((p + Vector2(0, FOOT)) / T).floor()))


## What the wind does to this clump right now: y = updraft acceleration
## (negative = up), x = signed side-wind drag rate (see the header).
func push(c: Clump) -> Vector2:
	if cells.is_empty():
		return Vector2.ZERO
	var n := c.members.size()
	if n == 0:
		return Vector2.ZERO
	var sum := Vector2.ZERO
	var sum_low := 0.0
	for m in c.members:
		var p := c.rest_pos(m)
		var f := feel(p)
		if f.x != 0.0 and _low(p):
			sum_low += f.x
			f.x = 0.0
		sum += f
	if sum == Vector2.ZERO and sum_low == 0.0:
		return Vector2.ZERO
	var k := mini(n, 4)
	return Vector2(sum.x / n * DRAG[k] + sum_low / n * LOW_DRAG[k], sum.y / n * UP[k])


## Applies the push to a clump's velocity. g = the gravity it felt this frame.
## On the ground a body at rest holds against a side wind if the wind's pull
## on it (DRAG x WIND_V) is under the floor's grip: a pair standing still
## holds, a lone body is pushed along.
func affect(c: Clump, v: Vector2, a: Vector2, dt: float, g: float) -> Vector2:
	return _apply(c.members.size(), c.is_on_floor(), v, a, dt, g)


## The same push for one lone body flying at p (the pop aim preview,
## Clump._simulate), so the dotted arc bends with the wind like the real throw.
func lone(p: Vector2, v: Vector2, dt: float, g: float) -> Vector2:
	var d := feel(p)
	if d == Vector2.ZERO:
		return v
	return _apply(1, false, v, Vector2(d.x * DRAG[1], d.y * UP[1]), dt, g)


func _apply(n: int, on_floor: bool, v: Vector2, a: Vector2, dt: float, g: float) -> Vector2:
	if a.y < 0.0:
		if n <= 1:
			if v.y > -RISE:
				# a falling floater is braked harder than a rising one is lifted,
				# so it settles at the top of the column instead of bobbing
				var lift := a.y * (BRAKE if v.y > 0.0 else 1.0)
				v.y = maxf(v.y + lift * dt, -RISE)
		elif v.y > -RISE_GROUP:
			v.y += maxf(a.y, -GROUP_LIFT * g) * dt
	if a.x != 0.0:
		var hold := on_floor and absf(v.x) < 1.0 and absf(a.x) * WIND_V < GRIP
		if not hold:
			var target := signf(a.x) * WIND_V
			v.x += (target - v.x) * minf(absf(a.x) * dt, 1.0)
	return v


func _physics_process(_dt: float) -> void:
	if level == null:
		return
	# cosmetic only: a whoosh and a puff when a clump catches the wind
	var seen := {}
	for c in level.clumps:
		if not is_instance_valid(c) or c.is_queued_for_deletion():
			continue
		var a := push(c)
		var inn := a.length() > 1.0
		seen[c] = inn
		if inn and not _inside.get(c, false):
			var n: int = c.members.size()
			Sfx.play("vento", 1.25 - 0.18 * (n - 1), -3.0 - 4.0 * (n - 1))
			var dir := a.normalized()
			Clump.fx(level).dust(c.global_position + Vector2(0, Clump.SIZE * 0.5), 4, 70.0 / n, dir.x)
	_inside = seen
	_fit_overview()
	if _trace > 0 and Game.frame % _trace == 0:
		var parts := []
		for c in level.clumps:
			if is_instance_valid(c) and not c.is_queued_for_deletion():
				var who := ""
				for m in c.members:
					who += str(m.idx)
				var tp: Vector2 = c.global_position / Clump.SIZE
				parts.append("%s@%.1f,%.1f%s" % [who, tp.x, tp.y, "" if c.is_on_floor() else "~"])
		Game.log_event("rastro: " + " ".join(parts))


func _process(dt: float) -> void:
	_t += dt
	_fit_overview()
	if not cells.is_empty():
		queue_redraw()


## --overview: the camera frames the whole map (for screenshots).
func _fit_overview() -> void:
	if not _overview or level.get("_cam") == null:
		return
	var cam: Camera2D = level._cam
	var cols := 0
	for row in level.grid:
		cols = maxi(cols, String(row).length())
	var b := Rect2(Vector2.ZERO, Vector2(cols, level.grid.size()) * Clump.SIZE)
	var vs := get_viewport_rect().size
	var z := minf(vs.x / b.size.x, vs.y / b.size.y)
	cam.position_smoothing_enabled = false
	cam.drag_horizontal_enabled = false
	cam.drag_vertical_enabled = false
	cam.zoom = Vector2(z, z)
	cam.position = b.get_center()
	cam.force_update_scroll()


# --- drawing -------------------------------------------------------------------

## Moving streaks: the only part redrawn each frame (a few lines per region).
func _draw() -> void:
	var T: float = Clump.SIZE
	var cam := get_viewport().get_camera_2d()
	var view := Rect2()
	if cam:
		var vs := get_viewport_rect().size / cam.zoom
		view = Rect2(cam.get_screen_center_position() - vs * 0.5, vs).grow(T * 2)
	for rg in regions:
		var r: Rect2 = rg[0]
		var d: Vector2 = rg[1]
		if view.size != Vector2.ZERO and not view.intersects(r):
			continue
		var vert := d.y != 0.0
		var length := r.size.y if vert else r.size.x
		var across := r.size.x if vert else r.size.y
		var lanes := int(across / T) * 2
		var spd := 150.0
		for i in lanes:
			var h := (i * 37 + int(r.position.x * 0.7 + r.position.y * 1.3)) % 97
			var off := across * (i + 0.5) / lanes + float(h % 7) - 3.0
			for j in 2:
				var seg := 9.0 + float(h % 6)
				var s := fposmod(_t * spd * (0.85 + 0.03 * (h % 9)) + h * 5.3 + j * length * 0.5, length + seg) - seg
				var a0 := clampf(s, 0.0, length)
				var a1 := clampf(s + seg, 0.0, length)
				if a1 - a0 < 1.0:
					continue
				var fade := clampf(minf(a0, length - a1) / (T * 0.8), 0.0, 1.0)
				var p0: Vector2
				var p1: Vector2
				if vert:
					p0 = Vector2(r.position.x + off, r.end.y - a0)
					p1 = Vector2(r.position.x + off, r.end.y - a1)
				else:
					var sx := r.position.x if d.x > 0.0 else r.end.x
					p0 = Vector2(sx + d.x * a0, r.position.y + off)
					p1 = Vector2(sx + d.x * a1, r.position.y + off)
				# one soft rounded streak: a white core with a thin teal rim
				draw_line(p0, p1, Color(STREAK, 0.35 * fade), 5.0, true)
				Look.dot(self, p0, 2.5, Color(STREAK, 0.35 * fade))
				Look.dot(self, p1, 2.5, Color(STREAK, 0.35 * fade))
				draw_line(p0, p1, Color(STREAK_2, 0.9 * fade), 2.5, true)


## Pale air and the vent grilles: drawn once.
class Static extends Node2D:
	var w: Wind
	var part := 0

	func _draw() -> void:
		var T: float = Clump.SIZE
		if part == 1:
			_grilles(T)
			return
		for rg in w.regions:
			var r: Rect2 = rg[0]
			var d: Vector2 = rg[1]
			draw_rect(r, Color(AIR, 0.6))
			# little chevrons on the far edge say which way it blows
			var vert := d.y != 0.0
			var n := int((r.size.x if vert else r.size.y) / T)
			for i in n:
				var c: Vector2
				if vert:
					c = Vector2(r.position.x + T * (i + 0.5), r.position.y + T * 0.45)
				else:
					c = Vector2(r.end.x - T * 0.45 if d.x > 0.0 else r.position.x + T * 0.45, r.position.y + T * (i + 0.5))
				var f := d * 4.0
				var s := Vector2(-d.y, d.x) * 5.0
				draw_polyline(PackedVector2Array([c - f + s, c + f, c - f - s]), Color(STREAK, 0.5), 2.0, true)
		_divides(T)

	## DIVISA: where '<' meets '>' in one band the air splits. A dashed post and
	## two big arrows pointing away from it say so, readable in a still frame.
	func _divides(T: float) -> void:
		for c: Vector2i in w.cells.keys():
			if w.cells[c] != Vector2(-1, 0) or w.cells.get(c + Vector2i(1, 0), Vector2.ZERO) != Vector2(1, 0):
				continue
			var x := (c.x + 1) * T
			var y := c.y * T
			for k in 3:
				draw_line(Vector2(x, y + T * k / 3.0 + 2.0), Vector2(x, y + T * (k + 0.6) / 3.0 + 2.0), Look.INK_2, 3.0)
			for sg in [-1.0, 1.0]:
				var tip := Vector2(x + sg * T * 0.8, y + T * 0.5)
				var back := Vector2(x + sg * T * 0.3, y + T * 0.5)
				var wg := Vector2(0, T * 0.26)
				draw_polyline(PackedVector2Array([back - wg, tip, back + wg]), Look.INK_2, 3.0, true)

	func _grilles(T: float) -> void:
		for v in w.vents:
			var r: Rect2 = v[0]
			var d: Vector2 = v[1]
			# grille on the rock face the wind leaves from
			var face: Rect2
			if d.y != 0.0:
				face = Rect2(r.position + Vector2(2, 0), Vector2(T - 4, 9))
			elif d.x > 0.0:
				face = Rect2(r.end - Vector2(9, T - 2), Vector2(9, T - 4))
			else:
				face = Rect2(r.position + Vector2(0, 2), Vector2(9, T - 4))
			draw_style_box(Look.box(Look.INK_2, 3.0, 2.0, Look.INK), face)
			for i in 3:
				var t := (i + 1) / 4.0
				if d.y != 0.0:
					var x := face.position.x + face.size.x * t
					draw_line(Vector2(x, face.position.y + 2), Vector2(x, face.end.y - 2), STREAK, 2.0)
				else:
					var y := face.position.y + face.size.y * t
					draw_line(Vector2(face.position.x + 2, y), Vector2(face.end.x - 2, y), STREAK, 2.0)

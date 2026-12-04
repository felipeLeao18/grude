extends Node2D
## Behind the level: warm paper, two rows of soft goo hills in parallax and
## a few bubbles drifting up. Quiet on purpose, so bodies and hazards pop.
##
## desempenho: nothing here is rebuilt per frame. The paper dots are one
## prebuilt mesh square stamped over the view, and each row of hills is one
## prebuilt mesh (a long strip in the hill's own frame) moved by the camera:
## per frame this node only issues a handful of draw commands.

const DOT_STEP := 32.0
const DOT_CELL := 384.0          # a multiple of 2 * DOT_STEP: the stagger repeats
const DOT_SEGS := 12             # a 1.3 px speck: 12 sides is already round
const HILL_STEP := 8.0           # hill outline sampled every 8 px, as before
const HILL_DEEP := 20000.0       # hill fill reaches this far below its line
# [parallax, base above the ground, wavelength, height, colour, seed]
const HILLS := [[0.75, 70.0, 90.0, 46.0, 0, 1.7], [0.45, 30.0, 70.0, 34.0, 1, 3.1]]

var level: Node
var _t := 0.0
var _bubbles: Array = []
var _dots: ArrayMesh
var _hill_mesh: Array = [null, null]
var _hill_span: Array = [Vector2.ZERO, Vector2.ZERO]   # x range (hill frame) each mesh covers


func _ready() -> void:
	z_index = -20
	if Game.capture:
		# scripted runs: the same bubbles, blinks, dust and shake every run,
		# so two captures of the same frame can be compared pixel by pixel
		# (only looks use random numbers; the simulation never does)
		Look.rng.seed = 1000 + Game.level_index
	for i in 14:
		var bb := {"x": Look.rng.randf(), "y": Look.rng.randf(), "r": Look.rng.randf_range(3.0, 9.0), "s": Look.rng.randf_range(6.0, 14.0)}
		# desempenho: each bubble is its own canvas item, drawn ONCE (an arc
		# is a polygon Godot builds and uploads on every call); per frame it
		# only moves
		var n := Bubble.new()
		n.r = bb.r
		n.visible = false
		add_child(n)
		bb.node = n
		_bubbles.append(bb)
	if "--perf" in OS.get_cmdline_user_args():
		add_child(preload("res://scripts/perf_probe.gd").new())   # --perf: frame-time recorder (measuring only)


func _process(dt: float) -> void:
	_t += dt
	queue_redraw()


func _draw() -> void:
	var cam := get_viewport().get_camera_2d()
	if cam == null or level == null:
		return
	var vs := get_viewport_rect().size / cam.zoom
	var c := cam.get_screen_center_position()
	var view := Rect2(c - vs * 0.5, vs).grow(40)
	var b: Rect2 = level.bounds
	var ground := b.end.y
	# Godot sizes this item's on-screen box from its commands, and a mesh
	# counts without its transform: this clear rect (no pixels) says "the view"
	draw_rect(view, Color(0, 0, 0, 0))
	# dotted paper: one prebuilt square of dots (a mesh that lives on the
	# GPU), stamped over the view: one draw call per square, no upload
	if _dots == null:
		_build_dots()
	var cx0 := floori(view.position.x / DOT_CELL)
	var cy0 := floori(view.position.y / DOT_CELL)
	for cy in range(cy0, floori(view.end.y / DOT_CELL) + 1):
		for cx in range(cx0, floori(view.end.x / DOT_CELL) + 1):
			draw_mesh(_dots, null, Transform2D(0.0, Vector2(cx, cy) * DOT_CELL))
	# far hills, slow parallax; then the near row
	for i in HILLS.size():
		_hills(i, view, c, ground)
	# bubbles (children drawn once: see Bubble)
	for bb in _bubbles:
		var bx: float = view.position.x + fmod(bb.x * view.size.x + c.x * 0.6, view.size.x)
		var by: float = view.end.y - fmod(bb.y * view.size.y + _t * bb.s, view.size.y)
		bb.node.position = Vector2(bx, by)
		bb.node.visible = true


## One bubble: a thin ring and a highlight, recorded once at the origin.
class Bubble extends Node2D:
	var r := 3.0

	func _draw() -> void:
		draw_arc(Vector2.ZERO, r, 0, TAU, 18, Color(Look.LIP, 0.22), 1.5)
		Look.dot(self, Vector2(-r * 0.35, -r * 0.35), r * 0.22, Color(1, 1, 1, 0.5), false)


## One DOT_CELL square of paper dots (every other row shifted half a step),
## as one mesh of small discs (built once, kept on the GPU).
func _build_dots() -> void:
	var pts := PackedVector2Array()
	var idx := PackedInt32Array()
	var n := int(DOT_CELL / DOT_STEP)
	for j in n:
		for i in n:
			var c := Vector2(i * DOT_STEP + (DOT_STEP * 0.5 if j % 2 == 1 else 0.0), j * DOT_STEP)
			var hub := pts.size()
			pts.append(c)
			for k in DOT_SEGS + 1:
				var a := k * TAU / DOT_SEGS
				pts.append(c + Vector2(cos(a), sin(a)) * 1.3)
			for k in DOT_SEGS:
				idx.append_array([hub, hub + 1 + k, hub + 2 + k])
	var cols := PackedColorArray()
	cols.resize(pts.size())
	cols.fill(Color(Look.PAPER_3, 0.55))
	_dots = _mesh(pts, cols, idx)


static func _mesh(pts: PackedVector2Array, cols: PackedColorArray, idx: PackedInt32Array) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pts
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


## A row of hills lives in a frame that moves `par` of the camera sideways
## and part of its height: the shape itself never changes, so it is built
## once (over the x range the camera can reach) and only moved per frame.
func _hills(i: int, view: Rect2, c: Vector2, ground: float) -> void:
	var h: Array = HILLS[i]
	var par: float = h[0]
	var base: float = ground - float(h[1])
	var amp: float = h[3]
	var shift := c.x * par
	var by := base + (c.y - base) * par * 0.3
	if by - amp > view.end.y:
		return   # far below the view (tall maps): nothing to see
	var need := Vector2(view.position.x - shift, view.end.x - shift + HILL_STEP)
	var span: Vector2 = _hill_span[i]
	if _hill_mesh[i] == null or need.x < span.x or need.y > span.y:
		_build_hill(i, need)
	draw_mesh(_hill_mesh[i], null, Transform2D(0.0, Vector2(shift, by)))


## The hill line from x0 to x1 (hill frame, y = 0 at its base) filled down
## to HILL_DEEP, as one strip of quads. Built a screen wider than asked on
## each side, so a moving camera rebuilds it rarely (never in most levels).
func _build_hill(i: int, need: Vector2) -> void:
	var h: Array = HILLS[i]
	var wl: float = h[2]
	var amp: float = h[3]
	var col: Color = Look.PAPER_2 if int(h[4]) == 0 else Look.PAPER_3
	var sd: float = h[5]
	var wide := 2048.0
	if _hill_mesh[i] != null:
		need = Vector2(minf(need.x, _hill_span[i].x), maxf(need.y, _hill_span[i].y))
	var x0 := floorf((need.x - wide) / HILL_STEP) * HILL_STEP
	var x1 := ceilf((need.y + wide) / HILL_STEP) * HILL_STEP
	var pts := PackedVector2Array()
	var idx := PackedInt32Array()
	var x := x0
	while x <= x1:
		var u := x / wl
		var yy := -amp * (0.55 + 0.45 * sin(u + sd)) * (0.7 + 0.3 * sin(u * 0.37 + sd * 2.0))
		pts.append(Vector2(x, yy))
		pts.append(Vector2(x, HILL_DEEP))
		x += HILL_STEP
	for k in pts.size() / 2 - 1:
		var a := k * 2
		idx.append_array([a, a + 2, a + 3, a, a + 3, a + 1])
	var cols := PackedColorArray()
	cols.resize(pts.size())
	cols.fill(col)
	_hill_mesh[i] = _mesh(pts, cols, idx)
	_hill_span[i] = Vector2(x0, x1)

class_name Look
extends RefCounted
## Shared look of Grude: palette, fonts and small drawing helpers
## (button caps, pills) used by the level, the HUD, the blobs and the lobby.

const PAPER := Color("fbf1e2")       # background
const PAPER_2 := Color("f3e2c9")     # far hills
const PAPER_3 := Color("ead2b0")     # near hills
const INK := Color("2e2847")         # terrain, text
const INK_2 := Color("3d3660")       # terrain specks
const LIP := Color("9d93cf")         # lit top of the terrain
const LIP_2 := Color("c7c0ea")
const HAZARD := Color("e63946")
const EXIT := Color("ffb703")        # exit glow / active checkpoint
const EXIT_IN := Color("fff0b8")
const WHITE := Color("fffdf8")
# plate / gate pairs, by letter: never a player colour
const LINK := {"a": Color("8f5bd9"), "b": Color("f3722c"), "c": Color("3a6ee8"), "d": Color("8d6e4e")}

static var _fonts := {}


## heavy: titles, banners, button caps. Falls back to the engine font.
static func font(heavy := true) -> Font:
	var k := "h" if heavy else "b"
	if not _fonts.has(k):
		var f := SystemFont.new()
		if heavy:
			f.font_names = PackedStringArray(["Segoe UI Black", "Arial Rounded MT Bold", "Nunito Black", "Helvetica Neue", "Arial Black", "DejaVu Sans"])
			f.font_weight = 900
		else:
			f.font_names = PackedStringArray(["Segoe UI", "Nunito", "Helvetica Neue", "Arial", "DejaVu Sans"])
			f.font_weight = 700
		f.fallbacks = [ThemeDB.fallback_font]
		_fonts[k] = f
	return _fonts[k]


## Random numbers for looks only (blinks, dust, drops, shake, confetti,
## bubbles). Kept apart from the global generator, which the sound player
## also draws from at wall-clock pace: scripted captures seed this one and
## then repeat pixel for pixel. The simulation never uses random numbers.
static var rng := RandomNumberGenerator.new()


static var _box_cache := {}
static var _disc: ArrayMesh


## Same disc as CanvasItem.draw_circle (64 segments), but drawn from one
## shared mesh that stays on the GPU: draw_circle builds and uploads a new
## polygon every call, and the blobs, aim arcs and goo drops draw hundreds a
## frame. Follows draw_set_transform like any other draw call.
## `rect`: also draw a clear rect where the dot is (see the end). A caller
## that already drew something covering its dots (a body, one rect around a
## whole spray of drops) passes false and saves one command per dot.
static func dot(ci: CanvasItem, at: Vector2, r: float, col: Color, rect := true) -> void:
	ci.draw_mesh(disc(), null, Transform2D(0.0, Vector2(r, r), 0.0, at), col)
	if not rect:
		return
	# Godot sizes an item's on-screen box from a mesh WITHOUT the mesh's own
	# transform, so a dot far from the node's origin could be culled; this
	# clear rect (no pixels change) tells it where the dot really is
	ci.draw_rect(Rect2(at - Vector2(r, r), Vector2(r, r) * 2.0), Color(0, 0, 0, 0))


## A filled triangle as one primitive: the same pixels as draw_colored_polygon
## with three points, without the polygon Godot builds and uploads per call.
static func tri(ci: CanvasItem, a: Vector2, b: Vector2, c: Vector2, col: Color) -> void:
	ci.draw_primitive(PackedVector2Array([a, b, c]), PackedColorArray([col]), PackedVector2Array())


## The unit disc behind dot() (64 sides, white), for drawing straight into a
## RenderingServer canvas item.
static func disc() -> ArrayMesh:
	if _disc == null:
		var pts := PackedVector2Array([Vector2.ZERO])
		var idx := PackedInt32Array()
		for i in 65:
			var a := i * TAU / 64.0
			pts.append(Vector2(cos(a), sin(a)))
		for i in 64:
			idx.append_array([0, i + 1, i + 2])
		var cols := PackedColorArray()
		cols.resize(pts.size())
		cols.fill(Color.WHITE)
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = pts
		arr[Mesh.ARRAY_COLOR] = cols
		arr[Mesh.ARRAY_INDEX] = idx
		_disc = ArrayMesh.new()
		_disc.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return _disc


## For "redraw only when the picture changes" tests: `v` in steps of
## 1/`steps` when frames are short (more than ~1.5 drawn frames per physics
## tick, `dt` < 1/90 s), exact otherwise. A fast machine then skips redraws
## for changes under 1/32 px that nobody can see; at 60 fps every change
## still redraws, so a capture is the same pixel for pixel. Use it only in
## the test, never for what _draw draws.
static func q(v: float, steps: float, dt: float) -> float:
	return roundf(v * steps) / steps if dt < 1.0 / 90.0 else v


static func qv(v: Vector2, steps: float, dt: float) -> Vector2:
	return (v * steps).round() / steps if dt < 1.0 / 90.0 else v


## Rounded box. Cached: the same arguments give the SAME StyleBoxFlat, so
## per-frame drawing allocates nothing. Never modify the result in place;
## duplicate() it first.
static func box(fill: Color, radius: float, border := 0.0, border_col := Color.TRANSPARENT) -> StyleBoxFlat:
	var k := [fill, radius, border, border_col]
	var s: StyleBoxFlat = _box_cache.get(k)
	if s != null:
		return s
	if _box_cache.size() > 2048:
		_box_cache.clear()   # fading alphas make many keys; keep the cache small
	s = StyleBoxFlat.new()
	s.bg_color = fill
	s.set_corner_radius_all(int(radius))
	s.anti_aliasing = true
	s.anti_aliasing_size = 0.8
	if border > 0.0:
		s.set_border_width_all(int(border))
		s.border_color = border_col
	_box_cache[k] = s
	return s


static func text_w(text: String, size: int, heavy := true) -> float:
	return font(heavy).get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


## Draws text centred on `at` (at.y = baseline middle of the cap height).
static func text_c(ci: CanvasItem, at: Vector2, text: String, size: int, col: Color,
		outline := 0, out_col := Color.TRANSPARENT, heavy := true) -> void:
	var f := font(heavy)
	var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var base := at + Vector2(-w * 0.5, size * 0.36)
	if outline > 0:
		ci.draw_string_outline(f, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, outline, out_col)
	ci.draw_string(f, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


## Width a button cap takes for this glyph.
static func cap_w(glyph: String, size: int) -> float:
	if _round_btn(glyph):
		return size * 1.45
	return maxf(text_w(glyph, size) + size * 0.9, size * 1.45)


static func _round_btn(glyph: String) -> bool:
	return glyph in ["A", "B", "X", "Y"]


static func _btn_col(glyph: String) -> Color:
	match glyph:
		"A": return Color("3fae49")
		"B": return Color("e04848")
		"X": return Color("3b82e0")
		"Y": return Color("e7b416")
	return INK


## A button as the player sees it: face buttons of a pad are coloured
## circles, keys are keycaps. `at` is the centre. Returns its width.
static func cap(ci: CanvasItem, at: Vector2, glyph: String, size: int, alpha := 1.0) -> float:
	var w := cap_w(glyph, size)
	var h := size * 1.45
	var r := Rect2(at - Vector2(w, h) * 0.5, Vector2(w, h))
	if _round_btn(glyph):
		var c := _btn_col(glyph)
		dot(ci, at + Vector2(0, 2), h * 0.5, Color(INK, 0.9 * alpha))
		dot(ci, at, h * 0.5, Color(INK, alpha))
		dot(ci, at, h * 0.5 - 1.5, Color(c, alpha), false)   # inside the two above
		dot(ci, at + Vector2(-h * 0.12, -h * 0.14), h * 0.16, Color(1, 1, 1, 0.3 * alpha), false)
		text_c(ci, at, glyph, size, Color(WHITE, alpha), 0, Color.TRANSPARENT)
	else:
		ci.draw_style_box(box(Color(INK, alpha), h * 0.28), Rect2(r.position + Vector2(0, 2), r.size))
		ci.draw_style_box(box(Color(WHITE, alpha), h * 0.28, 2.0, Color(INK, alpha)), r)
		text_c(ci, at, glyph, size, Color(INK, alpha))
	return w


## Text with [glyph] markers turned into button caps, centred on `at`.
static func rich_w(s: String, size: int) -> float:
	var w := 0.0
	for seg in split_caps(s):
		w += (cap_w(seg[1], size) + 4.0) if seg[0] else text_w(seg[1], size, false)
	return w


static func rich(ci: CanvasItem, at: Vector2, s: String, size: int, col: Color, alpha := 1.0) -> void:
	var x := at.x - rich_w(s, size) * 0.5
	var f := font(false)
	for seg in split_caps(s):
		if seg[0]:
			var cw := cap_w(seg[1], size)
			cap(ci, Vector2(x + 2.0 + cw * 0.5, at.y), seg[1], size, alpha)
			x += cw + 4.0
		else:
			ci.draw_string(f, Vector2(x, at.y + size * 0.36), seg[1], HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(col, alpha))
			x += text_w(seg[1], size, false)


## "Segurem [X] juntos" -> [[false,"Segurem "],[true,"X"],[false," juntos"]]
static func split_caps(s: String) -> Array:
	var out := []
	var i := 0
	while i < s.length():
		var a := s.find("[", i)
		if a < 0:
			out.append([false, s.substr(i)])
			break
		var b := s.find("]", a)
		if b < 0:
			out.append([false, s.substr(i)])
			break
		if a > i:
			out.append([false, s.substr(i, a - i)])
		out.append([true, s.substr(a + 1, b - a - 1)])
		i = b + 1
	return out


## Button name for the person steering this character.
static func glyph_for(char_i: int, action: String) -> String:
	if Game.solo or Inp.scripted:
		return Inp.main_glyph(action)
	if char_i >= 0 and char_i < Inp.players.size():
		return Inp.glyph(Inp.players[char_i], action)
	return Inp.main_glyph(action)


static var _boxes := {}


## Cached box with only some corners rounded: mask bits 1 tl, 2 tr, 4 br, 8 bl.
static func corner_box(col: Color, r: int, mask: int) -> StyleBoxFlat:
	var k := "%s|%d|%d" % [col.to_html(), r, mask]
	if not _boxes.has(k):
		var s := StyleBoxFlat.new()
		s.bg_color = col
		s.anti_aliasing = true
		s.anti_aliasing_size = 0.8
		s.corner_radius_top_left = r if mask & 1 else 0
		s.corner_radius_top_right = r if mask & 2 else 0
		s.corner_radius_bottom_right = r if mask & 4 else 0
		s.corner_radius_bottom_left = r if mask & 8 else 0
		_boxes[k] = s
	return _boxes[k]

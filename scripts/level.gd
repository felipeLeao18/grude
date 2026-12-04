extends Node2D
## Loads a level from res://levels/NN.txt, builds it, and runs the rules:
## sticking, popping, plates and gates, spikes, checkpoints and the exit.
##
## Level file:
##   nome: Grudar e soltar
##   controle: linha de controles no começo (só fases iniciais; ensina botão, nunca a solução)
##   dica: empurrão vago, só aparece depois de Balance.HINT_AFTER mortes ou Balance.HINT_AFTER_S
##         segundos sem checkpoint novo (empacar nem sempre mata);
##         {pulo} {soltar} {troca} viram botões
##   placa a: todos          (or a number: weight needed)
##   ---
##   grid rows. '#' chão, '^' espinho, 'S' início, 'E' saída, 'C' checkpoint,
##   'a'-'d' placa, 'A','B','D' portão aberto pela placa de mesma letra ('C' é checkpoint),
##   '-' plataforma que só segura por cima.
##   capitulo2: vento (scripts/wind.gd) '|' sobe, '>' sopra pra direita, '<' pra esquerda:
##   o ar marcado empurra quem está dentro; sozinho voa, grudado pesa. Placa (ou placa
##   e portão em sequência) com o mesmo vento lateral dos dois lados fica dentro dele:
##   sozinho é soprado da placa, ou preso nela contra o portão fechado.

const T := Clump.SIZE
const COL_BG := Color("fbf1e2")
const COL_TILE := Color("2e2847")
const COL_TILE_TOP := Color("9d93cf")
const COL_SPIKE := Color("e63946")
const COL_PLATE := Color("8f5bd9")
const COL_GATE := Color("8f5bd9")
const COL_EXIT := Color("ffb703")

var frozen := false
var grid: PackedStringArray = []
var meta := {}
var plates := {}       # letter -> {cells:[], need:int, weight:int, area:Rect2, areas:[Rect2]}
var gates := {}        # letter -> {bodies:[], open:float}
var spikes: Array[Rect2] = []
var exit_rect := Rect2()
var spawns: Array[Vector2] = []
var checkpoints: Array[Vector2] = []
var checkpoint := Vector2.ZERO
var cp_touched := {}    # checkpoint -> {character idx: true} who has touched it
var bounds := Rect2()
var blobs: Array = []
var clumps: Array = []

var _merges: Array = []
var _pops: Array = []
var _cam: Camera2D
var _hud: CanvasLayer
var _title: Label
var _hint: Label
var _stuck := 0          # deaths/restarts since the team last reached a new checkpoint
var _stuck_t := 0.0      # seconds since the team last reached a new checkpoint
var _banner: Label
var _status: Label
var _done := false
var _flash := 0.0
var _t := 0.0
var _deaths := 0
var boss: Node = null          # boss level only ('T' in the grid marks it)
var _boss_at := Vector2.INF
var wind: Wind = null          # capitulo2: vento, null when the level has none


func _ready() -> void:
	RenderingServer.set_default_clear_color(COL_BG)
	# desempenho: scripted runs start the first level on frame 8 in every
	# frame-rate mode. Uncapped, the slow first frame runs 8 physics ticks
	# before the level exists; --fixed-fps 60 runs one, which shifted every
	# script by 7 frames (lvl10_coop won only uncapped)
	if Game.capture and Net.mode == Net.Mode.OFF and Game.frame < 8:
		Game.frame = 8
	_load(Game.levels[Game.level_index])
	_build()
	var terrain := Terrain.new()
	terrain.lv = self
	terrain.z_index = -1
	add_child(terrain)
	_make_hud()
	if _boss_at != Vector2.INF:
		boss = load("res://scripts/boss.gd").new()   # load, not preload: only the boss level depends on it
		boss.level = self
		boss.home = _boss_at
		add_child(boss)
	_spawn_all(spawns[0] if spawns.size() > 0 else Vector2(64, 64))
	checkpoint = spawns[0]
	_cam = Camera2D.new()
	add_child(_cam)
	_cam.position = _center()
	_cam.make_current()
	Game.log_event("fase %d: %s" % [Game.level_index + 1, meta.get("nome", "?")])


# --- loading -----------------------------------------------------------------

func _load(path: String) -> void:
	# grids: "---" is the base, "--- 3" is used from 3 characters up (see Balance)
	var f := FileAccess.open(path, FileAccess.READ)
	var grids := {}
	var cur := -1
	while not f.eof_reached():
		var line := f.get_line()
		var s := line.strip_edges()
		if s.begins_with("---"):
			var num := s.substr(3).strip_edges()
			cur = int(num) if num.is_valid_int() else 0
			grids[cur] = PackedStringArray()
			continue
		if cur < 0:
			var i := line.find(":")
			if i > 0:
				meta[line.substr(0, i).strip_edges()] = line.substr(i + 1).strip_edges()
		elif s != "":
			grids[cur].append(line)
	var best := 0
	for k in grids.keys():
		if k <= Balance.room() and k >= best:
			best = k
	grid = grids.get(best, grids.get(0, PackedStringArray()))
	meta["dica"] = Balance.pick_meta(meta, "dica")
	meta["controle"] = Balance.pick_meta(meta, "controle")
	Game.log_event("sala: %d personagens, grade %s" % [Balance.room(), "base" if best == 0 else str(best)])


func _need_for(letter: String) -> int:
	var v := Balance.pick_meta(meta, "placa " + letter)
	return Balance.plate_need(v if v != "" else "1")


func _build() -> void:
	var w := 0
	for row in grid:
		w = max(w, row.length())
	bounds = Rect2(0, 0, w * T, grid.size() * T)
	var solid := StaticBody2D.new()
	solid.collision_layer = 1
	add_child(solid)
	var exits: Array[Vector2] = []
	for y in grid.size():
		var row: String = grid[y]
		var run_start := -1
		for x in w + 1:
			var ch := row[x] if x < row.length() else "."
			var p := Vector2(x * T, y * T)
			if ch == "#":
				if run_start < 0:
					run_start = x
			elif run_start >= 0:
				_add_box(solid, Rect2(run_start * T, y * T, (x - run_start) * T, T))
				run_start = -1
			match ch:
				"^":
					spikes.append(Rect2(p + Vector2(3, T * 0.45), Vector2(T - 6, T * 0.55)))
				"S":
					spawns.append(p + Vector2(T * 0.5, T * 0.5))
				"C":
					checkpoints.append(p + Vector2(T * 0.5, T * 0.5))
				"E":
					exits.append(p)
				"T":
					_boss_at = p + Vector2(T * 0.5, T * 0.5)
				"-":
					var b := StaticBody2D.new()
					add_child(b)
					var cs := CollisionShape2D.new()
					var r := RectangleShape2D.new()
					r.size = Vector2(T, 6)
					cs.shape = r
					cs.position = p + Vector2(T * 0.5, 3)
					cs.one_way_collision = true
					b.add_child(cs)
			if ch >= "a" and ch <= "d":
				if not plates.has(ch):
					plates[ch] = {"cells": [], "need": _need_for(ch), "weight": 0}
				plates[ch].cells.append(p)
			if ch >= "A" and ch <= "D" and ch != "C":  # C is a checkpoint, never a gate
				var l := ch.to_lower()
				if not gates.has(l):
					gates[l] = {"bodies": [], "cells": [], "open": 0.0}
				var gb := StaticBody2D.new()
				add_child(gb)
				_add_box(gb, Rect2(p, Vector2(T, T)))
				gates[l].bodies.append(gb)
				gates[l].cells.append(p)
	wind = Wind.make(self)   # capitulo2: vento cells ('|' '<' '>')
	if exits.size() > 0:
		exit_rect = Rect2(exits[0], Vector2(T, T))
		for e in exits:
			exit_rect = exit_rect.merge(Rect2(e, Vector2(T, T)))
	for k in plates.keys():
		var r := Rect2(plates[k].cells[0], Vector2(T, T))
		for c in plates[k].cells:
			r = r.merge(Rect2(c, Vector2(T, T)))
		plates[k].area = r
		# a plate may come in pieces (same letter in two rooms): one rect per run.
		# Pieces one tile apart (a plate running under its own door) stay one.
		var runs: Array[Rect2] = []
		for c in plates[k].cells:
			var cr := Rect2(c, Vector2(T, T))
			var joined := false
			for i in runs.size():
				if runs[i].grow_individual(T + 1, 1, T + 1, 1).intersects(cr):
					runs[i] = runs[i].merge(cr)
					joined = true
					break
			if not joined:
				runs.append(cr)
		plates[k].areas = runs


func _add_box(body: StaticBody2D, r: Rect2) -> void:
	var cs := CollisionShape2D.new()
	var s := RectangleShape2D.new()
	s.size = r.size
	cs.shape = s
	cs.position = r.get_center()
	body.add_child(cs)


# --- characters --------------------------------------------------------------

func _spawn_all(at: Vector2) -> void:
	for c in clumps:
		if is_instance_valid(c):
			c.queue_free()
	clumps.clear()
	blobs.clear()
	var n := Game.characters()
	for i in n:
		var b := Blob.new()
		b.setup(i)
		blobs.append(b)
		var pos := at + Vector2((i - (n - 1) * 0.5) * (T + 12), 0)
		if i < spawns.size() and at == spawns[0]:
			pos = spawns[i]
		var c := _new_clump(pos)
		c.add_member(b, Vector2.ZERO)
		c.no_stick = 0.6
	_update_active()


func _new_clump(pos: Vector2) -> Clump:
	var c := Clump.new()
	c.level = self
	c.position = pos
	add_child(c)
	clumps.append(c)
	return c


func request_merge(a: Clump, b: Clump) -> void:
	_merges.append([a, b])


func request_pop(c: Clump) -> void:
	if not _pops.has(c):
		_pops.append(c)


func _do_merge(ra, rb) -> void:
	# untyped on purpose: a request may point at a clump freed by a pop
	if not is_instance_valid(ra) or not is_instance_valid(rb) or ra == rb:
		return
	if ra.is_queued_for_deletion() or rb.is_queued_for_deletion():
		return
	var a: Clump = ra
	var b: Clump = rb
	if a.members.size() < b.members.size():
		var tmp := a
		a = b
		b = tmp
	var na := a.members.size()
	var nb := b.members.size()
	var occupied := a.cells()
	# keep b's shape, aligned to a's grid next to the closest pair
	var best := INF
	var shift := Vector2.ZERO
	var axis := Vector2.RIGHT
	var touch_a: Blob = null
	for ma in a.members:
		for mb in b.members:
			var d: Vector2 = b.rest_pos(mb) - a.rest_pos(ma)
			if d.length() < best:
				best = d.length()
				var snapped := Vector2(signf(d.x) * T, 0) if absf(d.x) >= absf(d.y) else Vector2(0, signf(d.y) * T)
				shift = (a.rest_pos(ma) + snapped) - b.rest_pos(mb)
				axis = snapped / T
				touch_a = ma
	var contact := Vector2.ZERO
	if touch_a:
		contact = a.rest_pos(touch_a) + axis * T * 0.5
	var moving: Array = b.members.duplicate()
	for mb in moving:
		var g: Vector2 = b.rest_pos(mb) + shift
		var local := a.to_local(g)
		var cell := Vector2i((local / T).round())
		if occupied.has(cell):
			cell = _free_near(occupied, cell)
		occupied[cell] = mb
		b.take_member(mb)
		a.add_member(mb, Vector2(cell) * T)
	# splat: everyone squishes along the contact line, the touching pair most
	var hit := absf(axis.x) > 0.5
	for m in a.members:
		var s := 0.28 if (m == touch_a or moving.has(m)) else 0.14
		if hit:
			m.kick(Vector2(1.0 - s, 1.0 + s * 0.9))
		else:
			m.kick(Vector2(1.0 + s * 1.2, 1.0 - s))
	a.velocity = (a.velocity * na + b.velocity * nb) / (na + nb)
	a.flying = false
	clumps.erase(b)
	b.queue_free()
	if contact != Vector2.ZERO:
		var fx := Clump.fx(self)
		var col: Color = touch_a.color.lerp(moving[0].color, 0.5)
		fx.goo(contact, col, 6, 120.0)
		fx.ring(contact, Color(col.darkened(0.3), 0.8), 10.0)
		fx.punch(contact, 0.05 + 0.02 * a.members.size(), 0.05)
	sfx("grudou")
	Game.log_event("grudou: %d juntos" % a.members.size())


func _free_near(occ: Dictionary, cell: Vector2i) -> Vector2i:
	# nearest free cell, sideways/up first so a merge never buries someone
	for r in range(1, 5):
		for d in [Vector2i(r, 0), Vector2i(-r, 0), Vector2i(0, -r), Vector2i(0, r),
				Vector2i(r, -r), Vector2i(-r, -r), Vector2i(r, r), Vector2i(-r, r)]:
			if not occ.has(cell + d):
				return cell + d
	return cell + Vector2i(0, -5)


func _do_pop(rc) -> void:
	if not is_instance_valid(rc) or rc.is_queued_for_deletion() or rc.members.size() < 2:
		return
	var c: Clump = rc
	var cen := c.centroid()
	var n := c.members.size()
	# bigger clumps pop harder
	var k := 1.0 + Clump.POP_GROW * (n - 2)
	var plan := Clump.pop_plan(c)     # same throws the aim preview showed
	var far := 1.0
	for m in c.members:
		far = maxf(far, (c.rest_pos(m) - cen).length())
	var ring_col := Color(0, 0, 0, 0)
	for m in c.members:
		ring_col += m.color / float(n)
	var top := 0.0
	var born: Array = []
	var cell_of := {}
	var cl: Dictionary = c.cells()
	for kc in cl.keys():
		cell_of[cl[kc]] = kc
	var born_cell := {}
	for m in c.members.duplicate():
		var g: Vector2 = c.rest_pos(m)
		var v: Vector2 = plan[m]
		top = maxf(top, v.length())
		c.take_member(m)
		var nc := _new_clump(g)
		nc.add_member(m, Vector2.ZERO)
		nc.no_stick = 0.35
		nc.launch(v)
		born.append(nc)
		born_cell[nc] = [cell_of.get(m, Vector2i.ZERO), m.color]
		m.holding = false
		# stretch along the throw; members that barely move get a flat recoil
		if v.length() > 200.0:
			var along := absf(v.normalized().y)
			m.kick(Vector2(1.0 - 0.35 * along + 0.3 * (1.0 - along), 1.0 + 0.4 * along - 0.3 * (1.0 - along)))
		else:
			m.kick(Vector2(1.35, 0.7))
		Clump.fx(self).goo(g, m.color, 4, 160.0 * k)
	for nc in born:
		nc.ghost(born)
	# goo strands between the bodies that were stuck side by side
	for i in born.size():
		for j in range(i + 1, born.size()):
			var ci: Vector2i = born_cell[born[i]][0]
			var cj: Vector2i = born_cell[born[j]][0]
			if absi(ci.x - cj.x) + absi(ci.y - cj.y) == 1:
				Clump.fx(self).strand(born[i], born[j], born_cell[born[i]][1], born_cell[born[j]][1])
	clumps.erase(c)
	c.queue_free()
	var fx := Clump.fx(self)
	# the burst ring starts outside the bodies, in their goo colour, so the
	# bodies and their take-off stay readable
	fx.ring(cen, Color(ring_col.darkened(0.15), 0.75), far + T * 0.7 + 3.0 * n, 3.0, 1.0)
	fx.shake = 2.0 + 1.2 * n
	fx.punch(cen + Vector2(0, -T), 0.12 + 0.04 * (n - 2), 0.12)
	sfx("soltou", 1.15 - 0.08 * (n - 2), 1.0 * (n - 2))
	Game.log_event("soltou: %d voaram" % n)
	Game.log_event("força da soltura: %.0f (x%.2f)" % [top, k])


func _update_active() -> void:
	for b in blobs:
		b.active = Game.solo and b.idx == Game.active_char


# --- per frame -----------------------------------------------------------------

func _physics_process(dt: float) -> void:
	if Net.puppet:   # online hook: a client only draws the host's state (scripts/net_puppet.gd)
		Net.puppet_tick(self, dt)
		return
	_t += dt
	# merges/pops requested by clumps this frame
	for p in _pops:
		_do_pop(p)
	_pops.clear()
	for m in _merges:
		_do_merge(m[0], m[1])
	_merges.clear()
	clumps = clumps.filter(func(c): return is_instance_valid(c) and not c.is_queued_for_deletion())

	if _flash > 0.0:
		_flash -= dt
		if _flash <= 0.0:
			frozen = false
			_spawn_all(checkpoint)
		queue_redraw()
		return
	if _done:
		return
	var was_t := _stuck_t
	_stuck_t += dt
	if was_t < Balance.HINT_AFTER_S and _stuck_t >= Balance.HINT_AFTER_S:
		_nudge()

	# menu / restart / switch
	for slot in _slots():
		if Inp.just(slot, "reset"):
			_die("reiniciou")
			return
		if Inp.just(slot, "start") and not Game.capture:
			Game.to_lobby()
			return
	if Game.solo and Inp.just(0, "troca") and (boss == null or boss.troca_ok()):
		Game.active_char = (Game.active_char + 1) % blobs.size()
		_update_active()
		sfx("troca")

	# hazards
	for b in blobs:
		if not is_instance_valid(b):
			continue
		var g: Vector2 = b.global_position
		if g.y > bounds.end.y + 120:
			_die("caiu")
			return
		var br := Rect2(g - Vector2(10, 10), Vector2(20, 22))
		for s in spikes:
			if br.intersects(s):
				_die("espinho")
				return
		# a checkpoint only counts once EVERY character has touched it, so a
		# lone flier plus a reset cannot pull the team past a puzzle
		for cp in checkpoints:
			if cp == checkpoint or cp.x <= checkpoint.x or g.distance_to(cp) >= T * 1.5:
				continue
			var seen: Dictionary = cp_touched.get(cp, {})
			seen[b.idx] = true
			cp_touched[cp] = seen
			if seen.size() >= blobs.size():
				checkpoint = cp
				_stuck = 0
				_stuck_t = 0.0
				_show_hint("")
				sfx("checkpoint")
				Game.log_event("checkpoint")

	# plates and gates
	for k in plates.keys():
		var pl: Dictionary = plates[k]
		# a clump counts with its full weight, once
		var w := _plate_weight(pl)
		pl.weight = w
		if gates.has(k):
			var g: Dictionary = gates[k]
			var want := 1.0 if w >= pl.need else 0.0
			if want != float(g.get("want", 0.0)):
				sfx("portao" if want > 0.5 else "portao_fecha")
				g.want = want
			g.open = move_toward(g.open, want, dt * 4.0)
			for body in g.bodies:
				for cs in body.get_children():
					# desempenho: only when it changes (was a deferred call per shape per frame)
					if cs.disabled != (g.open > 0.5):
						cs.set_deferred("disabled", g.open > 0.5)
		if w > int(pl.get("last_w", 0)):
			sfx("placa", 1.0 + 0.12 * w, -4.0)
		pl.last_w = w

	# exit: everyone inside
	if exit_rect.size != Vector2.ZERO:
		var inside := 0
		for b in blobs:
			if is_instance_valid(b) and exit_rect.grow(4).has_point(b.global_position):
				inside += 1
		if inside == blobs.size() and blobs.size() > 0:
			_win()

	_camera(dt)
	_update_hud()
	queue_redraw()


func _plate_weight(pl: Dictionary) -> int:
	var seen := {}
	var w := 0
	for b in blobs:
		if not is_instance_valid(b):
			continue
		var feet: Vector2 = b.global_position + Vector2(0, T * 0.5 + 2)
		var par: Node = b.get_parent()
		var on := false
		for zone: Rect2 in pl.areas:
			if zone.grow(1).has_point(feet):
				on = true
		if on and par is Clump and not seen.has(par):
			seen[par] = true
			w += par.members.size()
	return w


func _slots() -> Array:
	if Game.solo:
		return [0]
	var a := []
	for i in Game.characters():
		a.append(i)
	return a


func _die(why: String) -> void:
	if _flash > 0.0:
		return
	_deaths += 1
	_stuck += 1
	# the puzzle is for the players to crack: the nudge only shows once they
	# are visibly stuck, and it is a nudge, not the solution
	if _stuck == Balance.HINT_AFTER:
		_nudge()
	frozen = true
	_flash = 0.55
	sfx("morreu")
	Game.log_event("morreu: " + why)


func _win() -> void:
	_done = true
	frozen = true
	_banner.text = "GRUDOU!"
	_banner.visible = true
	sfx("venceu")
	var num := Game.level_index + 1
	if boss != null:
		num = int(Game.levels[Game.level_index].get_file().get_basename())   # boss level: its file number
	Game.log_event("venceu fase %d (mortes: %d)" % [num, _deaths])
	# the last level (the boss) holds its ending card a while longer
	await get_tree().create_timer(1.6 if boss == null else 7.0).timeout
	Game.next_level()


func _center() -> Vector2:
	var c := Vector2.ZERO
	var n := 0
	for b in blobs:
		if is_instance_valid(b) and b.is_inside_tree():
			c += b.global_position
			n += 1
	return c / n if n > 0 else bounds.get_center()


func _camera(dt: float) -> void:
	var r := Rect2()
	var first := true
	for b in blobs:
		if not (is_instance_valid(b) and b.is_inside_tree()):
			continue
		if first:
			r = Rect2(b.global_position, Vector2.ZERO)
			first = false
		else:
			r = r.expand(b.global_position)
	r = r.grow_individual(140, 110, 140, 70)
	if boss != null:
		r = bounds.grow_individual(8, 40, 8, 8)   # the whole arena stays in view
	var vs := get_viewport_rect().size
	var z := minf(vs.x / r.size.x, vs.y / r.size.y)
	z = clampf(z, 0.55, 1.15)
	_cam.zoom = _cam.zoom.lerp(Vector2(z, z), clampf(dt * 3.0, 0, 1))
	var half := vs / _cam.zoom * 0.5
	var target := r.get_center()
	if bounds.size.x > half.x * 2:
		target.x = clampf(target.x, bounds.position.x + half.x, bounds.end.x - half.x)
	else:
		target.x = bounds.get_center().x
	if bounds.size.y > half.y * 2:
		target.y = clampf(target.y, bounds.position.y + half.y, bounds.end.y - half.y)
	else:
		target.y = bounds.get_center().y
	_cam.position = _cam.position.lerp(target, clampf(dt * 5.0, 0, 1))


# --- drawing -------------------------------------------------------------------

## The static rock is its own canvas item, drawn once: Godot keeps its draw
## list, so big maps cost nothing per frame. The level redraws only what moves.
class Terrain extends Node2D:
	var lv: Node

	func _draw() -> void:
		LevelArt.draw_terrain(self, lv)


func _draw() -> void:
	LevelArt.draw(self)


func _label(at: Vector2, text: String, col: Color) -> void:
	Look.text_c(self, at, text, 11, col, 4, Look.WHITE)


# --- HUD -----------------------------------------------------------------------

func _make_hud() -> void:
	RenderingServer.set_default_clear_color(COL_BG)
	var bd := preload("res://scripts/backdrop.gd").new()
	bd.level = self
	add_child(bd)
	_hud = CanvasLayer.new()
	_hud.layer = 5
	add_child(_hud)
	# plain labels keep the text (and _win still flips the banner);
	# the hand-drawn HUD shows it all
	_title = _mk_label(14, COL_TILE, Vector2(12, 8))
	_title.text = "Fase %d — %s" % [Game.level_index + 1, meta.get("nome", "")]
	_title.visible = false
	_hint = _mk_label(12, COL_TILE, Vector2.ZERO)
	_hint.text = _fmt(meta.get("controle", ""))
	_hint.visible = false
	_status = _mk_label(11, COL_TILE, Vector2.ZERO)
	_status.visible = false
	_banner = _mk_label(48, COL_EXIT, Vector2.ZERO)
	_banner.modulate = Color(1, 1, 1, 0)
	_banner.visible = false
	var hud := preload("res://scripts/hud.gd").new()
	hud.name = "Hud"
	hud.level = self
	hud.title = "FINAL" if _boss_at != Vector2.INF else "FASE %d" % (Game.level_index + 1)
	hud.name_txt = String(meta.get("nome", ""))
	hud.hint = _hint.text
	_hud.add_child(hud)


## Show the level's vague nudge (once per stuck stretch), if it has one.
func _nudge() -> void:
	if String(meta.get("dica", "")) != "":
		_show_hint(_fmt(meta.dica))


func _show_hint(text: String) -> void:
	_hint.text = text
	var hud := _hud.get_node_or_null("Hud")
	if hud and hud.hint != text:
		hud.hint = text
		hud._hint_t = 0.0


func _mk_label(size: int, col: Color, pos: Vector2) -> Label:
	var l := Label.new()
	l.position = pos
	l.add_theme_font_override("font", Look.font(false))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	_hud.add_child(l)
	return l


func _fmt(s: String) -> String:
	for a in ["pulo", "soltar", "troca", "reset"]:
		var act: String = "jump" if a == "pulo" else String(a)
		s = s.replace("{%s}" % a, "[%s]" % Inp.main_glyph(act))
	return s


func _update_hud() -> void:
	var parts := []
	if Game.solo:
		parts.append("[%s] troca" % Inp.main_glyph("troca"))
	parts.append("[%s] reinicia" % Inp.main_glyph("reset"))
	_status.text = "   ".join(parts)
	var hud := _hud.get_node_or_null("Hud")
	if hud:
		hud.status = _status.text


func sfx(name: String, pitch := 1.0, db := 0.0) -> void:
	Sfx.play(name, pitch, db)
	# cues that have no visual effect of their own get one here
	match name:
		"checkpoint":
			var fx := Clump.fx(self)
			fx.goo(checkpoint + Vector2(0, -Clump.SIZE * 0.5), Look.EXIT, 12, 170.0)
			fx.ring(checkpoint, Color(Look.EXIT, 0.9), 22.0, 4.0, 0.3)
		"troca":
			for b in blobs:
				if is_instance_valid(b) and b.active:
					Clump.fx(self).goo(b.global_position + Vector2(0, -Clump.SIZE * 0.6), b.color, 6, 110.0)
		"venceu":
			var fx := Clump.fx(self)
			for b in blobs:
				if is_instance_valid(b):
					fx.goo(b.global_position, b.color, 8, 200.0)
			fx.ring(exit_rect.get_center(), Color(Look.EXIT, 0.9), 50.0, 5.0, 0.3)

extends RefCounted
## Online, client side: plays the host's snapshots on this machine's copy of
## the level. Nothing here decides anything: the level's rules, the clumps'
## physics and the boss all stay off (Net.puppet), and the bodies, gates,
## plates, checkpoint, death flash, win and boss are set from the host's
## state, drawn Net.INTERP ticks behind the newest one so motion stays smooth.
## Sticks and pops are seen as changes in who is in which clump, and get the
## same splats the host's level makes. Sounds and the host's shots arrive as
## events stamped with the host tick and play when the view reaches them.

const NetState = preload("res://scripts/net_state.gd")
const T := Clump.SIZE

var net
var seq := 0
var _buf: Array = []           # snapshots, oldest first
var _events: Array = []        # [tick, [kind, ...]]
var _by_id := {}               # clump id -> Clump
var _topo_tick := -1           # snapshot tick whose clump layout is applied
var _first := true
var _prev_flash := 0.0
var _prev_done := false
var _prev_deaths := 0
var _hint := -1
var _hint_raw := ""
var _ps := {}                  # Clump -> {floor, flying, vy}
var _lv: Node


func push(s: Array) -> void:
	if s.size() != 7 or typeof(s[0]) != TYPE_INT or typeof(s[1]) != TYPE_INT:
		return
	if int(s[0]) != seq:
		return    # another level's state
	if not (s[2] is Array and s[3] is Array and s[4] is Array and s[5] is Array and s[6] is Array):
		return
	if not _valid_clumps(s[2]) or s[5].size() != 9:
		return
	var t := int(s[1])
	if not _buf.is_empty() and t <= int(_buf[-1][1]):
		return
	_buf.append(s)
	if _buf.size() > 60:
		_buf.pop_front()


func event(t: int, e: Array) -> void:
	_events.append([t, e])


func _valid_clumps(cl: Array) -> bool:
	if cl.size() > Net.MAX_CHARS:
		return false
	for c in cl:
		if not (c is Array) or c.size() != 9 or not (c[8] is Array) or c[8].size() % 5 != 0:
			return false
		for j in 8:
			if typeof(c[j]) != TYPE_INT and typeof(c[j]) != TYPE_FLOAT:
				return false
		for v in c[8]:
			if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
				return false
	return true


func tick(lv: Node, dt: float) -> void:
	_lv = lv
	lv._t += dt
	var rt: float = net.render_tick()
	_play_events(rt)
	if not _buf.is_empty():
		# the newest snapshot at or before the render point, and the next one
		var i0 := 0
		for i in _buf.size():
			if float(_buf[i][1]) <= rt:
				i0 = i
		var s0: Array = _buf[i0]
		var s1: Array = _buf[i0 + 1] if i0 + 1 < _buf.size() else s0
		var a := 0.0
		if s1 != s0:
			a = clampf((rt - float(s0[1])) / float(int(s1[1]) - int(s0[1])), 0.0, 1.0)
		# old ones are no longer needed
		while i0 > 2:
			_buf.pop_front()
			i0 -= 1
		if int(s0[1]) != _topo_tick:
			_apply_layout(lv, s0)
			_topo_tick = int(s0[1])
		_apply_motion(lv, s0, s1, a, dt)
		_apply_world(lv, s0, s1, a)
		if lv.boss != null and is_instance_valid(lv.boss):
			if s0[6].size() > 0:
				NetState.boss_apply(lv.boss, s0[6], s1[6], a)
			lv.boss.queue_redraw()
			if lv.boss._marks:
				lv.boss._marks.queue_redraw()
	lv._camera(dt)
	lv._update_hud()
	lv.queue_redraw()


func _play_events(rt: float) -> void:
	var keep: Array = []
	for e in _events:
		if float(e[0]) > rt:
			keep.append(e)
			continue
		var ev: Array = e[1]
		match String(ev[0]):
			"sfx":
				var nm: String = ev[1]
				if nm in ["checkpoint", "troca", "venceu"] and _lv != null:
					_lv.sfx(nm, ev[2], ev[3])     # these come with their own splash
				else:
					Sfx.play(nm, ev[2], ev[3])
			"shot":
				Game.save_named(String(ev[1]).validate_filename())
	_events = keep


# --- who is stuck to whom ------------------------------------------------------

func _apply_layout(lv: Node, s: Array) -> void:
	var cl: Array = s[2]
	var by_idx := {}
	for b in lv.blobs:
		if is_instance_valid(b):
			by_idx[b.idx] = b
	# before: each body's clump id and cell, and each clump's size
	var before := {}       # idx -> [id, cell]
	var size_before := {}  # id -> n
	var pos_before := {}   # id -> Vector2 centre
	for c in lv.clumps:
		if not is_instance_valid(c):
			continue
		var id := int(c.get_meta("nid", -1))
		size_before[id] = c.members.size()
		pos_before[id] = c.centroid()
		for m in c.members:
			before[m.idx] = [id, Vector2i((c._home.get(m, m.position) / T).round())]
	var respawn: bool = _prev_flash > 0.0 or _first
	# make the clumps of this snapshot
	var want := {}         # Clump -> true
	var order: Array = []
	for e in cl:
		var id := int(e[0])
		var c: Clump = _by_id.get(id)
		if c == null or not is_instance_valid(c):
			c = lv._new_clump(Vector2(float(e[1]), float(e[2])))
			lv.clumps.erase(c)
			c.set_meta("nid", id)
			c.collision_mask = 1       # puppets never shove each other
			c.collision_layer = 0
			_by_id[id] = c
		want[c] = true
		order.append(c)
	# move every body to its clump and cell
	var moved_in := {}     # Clump -> [Blob]
	for e in cl:
		var c: Clump = _by_id[int(e[0])]
		var mem: Array = e[8]
		for j in range(0, mem.size(), 5):
			var b = by_idx.get(int(mem[j]))
			if b == null:
				continue
			var cell := Vector2(float(mem[j + 1]), float(mem[j + 2])) * T
			var par = b.get_parent()
			if par == c and c._home.get(b, Vector2.INF) == cell:
				continue
			if par is Clump:
				par.take_member(b)
			elif par != null:
				par.remove_child(b)
			c.add_member(b, cell)
			if not moved_in.has(c):
				moved_in[c] = []
			moved_in[c].append(b)
	# clumps that are gone
	for c in lv.clumps:
		if is_instance_valid(c) and not want.has(c):
			for m in c.members.duplicate():
				c.take_member(m)
			_by_id.erase(int(c.get_meta("nid", -1)))
			_ps.erase(c)
			c.queue_free()
	lv.clumps = order
	if not respawn:
		_splats(lv, cl, before, size_before, pos_before, moved_in)
	_first = false


## The host's level splats on a stick and bursts on a pop; here they are
## read from the layout change.
func _splats(lv: Node, cl: Array, before: Dictionary, size_before: Dictionary, pos_before: Dictionary, moved_in: Dictionary) -> void:
	var fx = Clump.fx(lv)
	# pops: a clump of 2+ is gone and its bodies now fly alone
	var popped := {}   # old id -> [Clump...]
	for e in cl:
		var c: Clump = _by_id[int(e[0])]
		if c.members.size() != 1:
			continue
		var m = c.members[0]
		var was = before.get(m.idx)
		if was == null or int(size_before.get(was[0], 1)) < 2 or _by_id.has(int(was[0])):
			continue
		if not popped.has(was[0]):
			popped[was[0]] = []
		popped[was[0]].append(c)
	for id in popped.keys():
		var born: Array = popped[id]
		var n := born.size()
		var cen: Vector2 = pos_before.get(id, born[0].global_position)
		var k := 1.0 + Clump.POP_GROW * (n - 2)
		var far := 1.0
		var ring := Color(0, 0, 0, 0)
		for c in born:
			far = maxf(far, (c.global_position - cen).length())
			ring += c.members[0].color / float(n)
		for c in born:
			var m = c.members[0]
			var v: Vector2 = c.velocity
			if v.length() > 200.0:
				var along := absf(v.normalized().y)
				m.kick(Vector2(1.0 - 0.35 * along + 0.3 * (1.0 - along), 1.0 + 0.4 * along - 0.3 * (1.0 - along)))
			else:
				m.kick(Vector2(1.35, 0.7))
			fx.goo(c.global_position, m.color, 4, 160.0 * k)
		for i in born.size():
			for j in range(i + 1, born.size()):
				var ci: Vector2i = before[born[i].members[0].idx][1]
				var cj: Vector2i = before[born[j].members[0].idx][1]
				if absi(ci.x - cj.x) + absi(ci.y - cj.y) == 1:
					fx.strand(born[i], born[j], born[i].members[0].color, born[j].members[0].color)
		fx.ring(cen, Color(ring.darkened(0.15), 0.75), far + T * 0.7 + 3.0 * n, 3.0, 1.0)
		fx.shake = 2.0 + 1.2 * n
		fx.punch(cen + Vector2(0, -T), 0.12 + 0.04 * (n - 2), 0.12)
	# sticks: a clump took bodies from another clump
	for c in moved_in.keys():
		if not is_instance_valid(c) or c.members.size() < 2:
			continue
		var newcomers: Array = moved_in[c]
		var all_new: bool = newcomers.size() == c.members.size()
		var touch: Vector2 = Vector2.ZERO
		var stayed: Array = c.members.filter(func(m): return not newcomers.has(m))
		if all_new and newcomers.size() >= 2:
			stayed = [newcomers[0]]
		if stayed.is_empty():
			continue
		touch = (stayed[0].global_position + newcomers[-1].global_position) * 0.5
		for m in c.members:
			var s := 0.28 if newcomers.has(m) else 0.14
			m.kick(Vector2(1.0 - s, 1.0 + s * 0.9))
		var col: Color = stayed[0].color.lerp(newcomers[-1].color, 0.5)
		fx.goo(touch, col, 6, 120.0)
		fx.ring(touch, Color(col.darkened(0.3), 0.8), 10.0)
		fx.punch(touch, 0.05 + 0.02 * c.members.size(), 0.05)


# --- motion --------------------------------------------------------------------

func _apply_motion(lv: Node, s0: Array, s1: Array, a: float, dt: float) -> void:
	var next := {}
	for e in s1[2]:
		next[int(e[0])] = e
	for e in s0[2]:
		var c: Clump = _by_id.get(int(e[0]))
		if c == null or not is_instance_valid(c):
			continue
		var p := Vector2(float(e[1]), float(e[2]))
		var v := Vector2(float(e[3]), float(e[4]))
		var tug := float(e[6])
		var e1 = next.get(int(e[0]))
		if e1 != null:
			var p1 := Vector2(float(e1[1]), float(e1[2]))
			if p.distance_to(p1) < 80.0:
				p = p.lerp(p1, a)
				v = v.lerp(Vector2(float(e1[3]), float(e1[4])), a)
				tug = lerpf(tug, float(e1[6]), a)
		_place(c, p)
		c.velocity = v
		c.tug = tug
		c._charge = float(e[7])
		var flying := (int(e[5]) & 1) != 0
		# per body: held, marker, active, facing, pull
		var mem: Array = e[8]
		c._held.clear()
		c._pull.clear()
		var by_idx := {}
		for m in c.members:
			by_idx[m.idx] = m
		for j in range(0, mem.size(), 5):
			var m = by_idx.get(int(mem[j]))
			if m == null:
				continue
			var bits := int(mem[j + 3])
			c._held[m] = (bits & 1) != 0
			m.holding = (bits & 2) != 0
			m.active = (bits & 4) != 0
			m.face = -1.0 if (bits & 8) != 0 else 1.0
			c._pull[m] = float(mem[j + 4])
		_feel(lv, c, flying, v)


## Puts a puppet clump at the host's spot. A tiny slide first lets Godot see
## the floor under it, so the bodies' standing/air poses read right.
func _place(c: Clump, p: Vector2) -> void:
	var d := p - c.global_position
	if d.length() > 64.0:
		c.global_position = p
		d = Vector2.ZERO
	c.velocity = d * 60.0 + Vector2(0, 40.0)
	c.move_and_slide()
	c.global_position = p


## Trails, take-off and landing squash: what the clump's own physics would
## have done on the host, rebuilt from the motion.
func _feel(lv: Node, c: Clump, flying: bool, v: Vector2) -> void:
	var st: Dictionary = _ps.get(c, {"floor": true, "flying": false, "vy": 0.0})
	var on_floor := c.is_on_floor()
	if flying and not st.flying:
		c.flying = true
		c._fly_from = c.global_position
		c._trail.clear()
		c._trail.append(c.global_position)
		c._trail_fade = 0.0
	if flying:
		c._trail.append(c.global_position)
		if c._trail.size() > 120:
			c._trail.pop_front()
	if not flying and st.flying:
		c._trail_fade = 0.7
		c._trail.append(c.global_position)
	c.flying = flying
	if st.floor and not on_floor and v.y < -150.0 and not flying:
		for m in c.members:
			m.kick(Vector2(0.72, 1.32))     # take-off
		c._dust(Vector2(0, T * 0.5), 5, 70.0)
	if on_floor and not st.floor:
		var s := clampf(float(st.vy) / Clump.MAX_FALL, 0.15, 1.0)
		if st.flying:
			s = maxf(s, 0.6)
			Clump.fx(lv).punch(c.global_position, 0.05 + 0.05 * s, 0.03)
		for m in c.members:
			m.kick(Vector2(1.0 + 0.45 * s, 1.0 - 0.38 * s))
		if s > 0.35:
			c._dust(Vector2(0, T * 0.5), int(4 + 8 * s), 60.0 + 90.0 * s)
	c._was_floor = on_floor
	_ps[c] = {"floor": on_floor, "flying": flying, "vy": v.y}


# --- gates, plates, checkpoint, death, win, hint -------------------------------------

func _apply_world(lv: Node, s0: Array, s1: Array, a: float) -> void:
	var g1 := {}
	for g in s1[3]:
		if g is Array and g.size() == 3:
			g1[String(g[0])] = g
	for g in s0[3]:
		if not (g is Array) or g.size() != 3 or not lv.gates.has(String(g[0])):
			continue
		var gd: Dictionary = lv.gates[String(g[0])]
		var o := float(g[1])
		if g1.has(String(g[0])):
			o = lerpf(o, float(g1[String(g[0])][1]), a)
		gd.open = o
		gd.want = float(g[2])
		for body in gd.bodies:
			for cs in body.get_children():
				cs.set_deferred("disabled", o > 0.5)
	for p in s0[4]:
		if p is Array and p.size() == 2 and lv.plates.has(String(p[0])):
			lv.plates[String(p[0])].weight = int(p[1])
			lv.plates[String(p[0])].last_w = int(p[1])
	var m: Array = s0[5]
	lv.checkpoint = Vector2(float(m[0]), float(m[1]))
	var touched: Array = m[2] if m[2] is Array else []
	var ct := {}
	for i in range(0, touched.size() - 2, 3):
		var who := {}
		if touched[i + 2] is Array:
			for idx in touched[i + 2]:
				who[int(idx)] = true
		ct[Vector2(float(touched[i]), float(touched[i + 1]))] = who
	lv.cp_touched = ct
	var flash := float(m[3])
	lv._flash = flash
	lv.frozen = bool(m[8])
	var deaths := int(m[5])
	if deaths > _prev_deaths:
		Game.log_event("morreu (no anfitrião)")
	lv._deaths = deaths
	_prev_deaths = deaths
	var done := bool(m[4])
	if done and not _prev_done:
		lv._done = true
		lv._banner.text = "GRUDOU!"
		lv._banner.visible = true
		var num: int = Game.level_index + 1
		if lv.boss != null:
			num = int(Game.levels[Game.level_index].get_file().get_basename())
		Game.log_event("venceu fase %d (mortes: %d)" % [num, deaths])
	_prev_done = done
	_prev_flash = flash
	var hc := int(m[6])
	var hr := String(m[7]).left(200)
	if hc != _hint or hr != _hint_raw:
		_hint = hc
		_hint_raw = hr
		var txt := ""
		match hc:
			1:
				txt = lv._fmt(String(lv.meta.get("controle", "")))
			2:
				txt = lv._fmt(String(lv.meta.get("dica", "")))
			3:
				txt = hr
		lv._show_hint(txt)

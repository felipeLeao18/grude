extends RefCounted
## Online: what the host sends 30 times a second (see scripts/net.gd), and the
## boss's state packed generically from its script variables.
##
## snapshot = [level_seq, tick, clumps, gates, plates, misc, boss]
##   clumps: [[id, x, y, vx, vy, flags, tug, charge, members], ...]
##           flags: 1 flying, 2 on floor
##           members (flat, 5 per body): idx, cell x, cell y, bits, pull
##           bits: 1 holds SOLTAR, 2 hold marker shown, 4 active (solo), 8 faces left
##   gates:  [[letter, open, want], ...]      plates: [[letter, weight], ...]
##   misc:   [checkpoint x, y, touched, flash, done, deaths, hint code, hint text, frozen]
##           touched (flat): x, y, [idx...] per checkpoint
##           hint code: 0 none, 1 the "controle" line, 2 the "dica", 3 raw text
##   boss:   [] or the values of BOSS_VARS, in the boss script's property order

## boss variables never sent: node links, per-body tables, host-only bookkeeping
const BOSS_SKIP := ["level", "_marks", "_deco", "_bar", "_quiet", "_alone", "_shove", "_dbg", "_stop",
	"_dead_wait", "_closest", "_lock_t"]


static func export_level(lv: Node, net) -> Array:
	var cl: Array = []
	for c in lv.clumps:
		if not is_instance_valid(c) or c.is_queued_for_deletion():
			continue
		if not c.has_meta("nid"):
			c.set_meta("nid", net.next_nid())
		var mem: Array = []
		for m in c.members:
			var home: Vector2 = c._home.get(m, m.position)
			var cell := Vector2i((home / Clump.SIZE).round())
			var bits := 0
			if bool(c._held.get(m, false)):
				bits |= 1
			if m.holding:
				bits |= 2
			if m.active:
				bits |= 4
			if m.face < 0.0:
				bits |= 8
			mem.append_array([m.idx, cell.x, cell.y, bits, snappedf(float(c._pull.get(m, 0.0)), 0.01)])
		var flags := (1 if c.flying else 0) | (2 if c.is_on_floor() else 0)
		var p: Vector2 = c.global_position
		cl.append([int(c.get_meta("nid")), p.x, p.y, c.velocity.x, c.velocity.y, flags,
			snappedf(c.tug, 0.01), snappedf(c._charge, 0.001), mem])
	var gates: Array = []
	for k in lv.gates.keys():
		var g: Dictionary = lv.gates[k]
		gates.append([String(k), snappedf(float(g.open), 0.001), float(g.get("want", 0.0))])
	var plates: Array = []
	for k in lv.plates.keys():
		plates.append([String(k), int(lv.plates[k].get("weight", 0))])
	var touched: Array = []
	for cp in lv.cp_touched.keys():
		touched.append_array([cp.x, cp.y, lv.cp_touched[cp].keys()])
	var hint_code := 0
	var hint_raw := ""
	var ht: String = lv._hint.text if lv._hint else ""
	if ht == "":
		hint_code = 0
	elif ht == lv._fmt(String(lv.meta.get("controle", ""))):
		hint_code = 1
	elif ht == lv._fmt(String(lv.meta.get("dica", ""))):
		hint_code = 2
	else:
		hint_code = 3
		hint_raw = ht
	var misc: Array = [lv.checkpoint.x, lv.checkpoint.y, touched, lv._flash, lv._done, lv._deaths,
		hint_code, hint_raw, lv.frozen]
	var boss: Array = []
	if lv.boss != null and is_instance_valid(lv.boss):
		boss = boss_export(lv.boss)
	return [net.level_seq, net.tick, cl, gates, plates, misc, boss]


static var _boss_vars: Array = []


static func boss_vars(boss: Object) -> Array:
	if _boss_vars.is_empty():
		for p in boss.get_property_list():
			if not (int(p.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE):
				continue
			var n: String = p.name
			if BOSS_SKIP.has(n):
				continue
			if int(p.type) == TYPE_OBJECT or int(p.type) == TYPE_CALLABLE or int(p.type) == TYPE_SIGNAL:
				continue
			_boss_vars.append(n)
	return _boss_vars


static func boss_export(boss: Object) -> Array:
	var out: Array = []
	for n in boss_vars(boss):
		out.append(clean(boss.get(n)))
	return out


## Plain data only: nodes become null, tables keyed by nodes are left out.
static func clean(v):
	match typeof(v):
		TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			return null
		TYPE_ARRAY:
			var a: Array = []
			for x in v:
				a.append(clean(x))
			return a
		TYPE_DICTIONARY:
			var d := {}
			for k in v.keys():
				if typeof(k) == TYPE_OBJECT:
					continue
				d[k] = clean(v[k])
			return d
	return v


## Client: set the boss between two snapshots (floats and points glide).
static func boss_apply(boss: Object, a0: Array, a1: Array, t: float) -> void:
	var names := boss_vars(boss)
	if a0.size() != names.size():
		return
	var glide := a1.size() == names.size()
	for i in names.size():
		var n: String = names[i]
		var v = a0[i]
		var cur = boss.get(n)
		if typeof(cur) != typeof(v) and not (cur is Array and v is Array) and not (cur is Dictionary and v is Dictionary):
			if not (typeof(cur) == TYPE_FLOAT and typeof(v) == TYPE_INT):
				continue    # never trust a type the boss does not expect
		if glide:
			var w = a1[i]
			if typeof(v) == TYPE_FLOAT and typeof(w) == TYPE_FLOAT:
				v = lerp_angle(v, w, t) if n == "ang" else lerpf(v, w, t)
			elif typeof(v) == TYPE_VECTOR2 and typeof(w) == TYPE_VECTOR2:
				v = v.lerp(w, t)
			elif v is Array and w is Array and v.size() == w.size() and v.size() > 0 and typeof(v[0]) == TYPE_VECTOR2:
				var a: Array = []
				for j in v.size():
					a.append(v[j].lerp(w[j], t) if typeof(w[j]) == TYPE_VECTOR2 else v[j])
				v = a
		if cur is Array and v is Array and cur.is_typed():
			cur.assign(v)
			continue
		boss.set(n, v)

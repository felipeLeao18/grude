extends Node
## TEST HELPER for the boss level only: a scripted team that plays A Tesourona
## and RECORDS its inputs as a scenario file (tools/README.md format), so the
## lvl10_*.txt runs can be regenerated when the fight is tuned. Only loaded
## when the BOSS_BOT environment variable names the output file. It never
## runs in the real game.
##
## It plays the fight the way the room asks for, switching SHAPES between the
## stuck windows (SHAPES below): a tower that pops under the tent or runs and
## pops at the torn edge or pops in the gap, and a row that jumps and pops
## beside the tent / back from the edge, or pops flat from a régua. A tower
## pops apart for the high blade, a row just ducks it; everyone sticks again
## for the PICOTE. Solo: the active character builds the shape with an idle
## one and parks the extra ones by the right wall.
##
## It runs before Game applies script events (priority -95 vs -90), so a
## recorded line "k pN act v" replays exactly.

var boss
var level
var out: FileAccess
var keys := {}          # slot -> {act: bool}
var units: Array = []   # each: [bottom_idx, top_idx] (towers) or [idx] (lone)
var homes: Array = []   # default x per unit
var jump_until := {}    # body idx -> frame to stop holding jump
var jump_rel := {}      # body idx -> frame it was released (must stay up 1 frame)
var steer := {}         # body idx -> [dir, until_frame]
var hit_tries := {}     # unit index -> frame of last hit attempt
var solo_park: Array = []   # [idx, x]
var troca_cool := 0
var last_hp := 6
var bottom_pin := {}    # body idx -> frame: hold still (after a rasgo pop)
var gap_lock := {}      # unit index -> true: took the gap this DESMONTE
var shape := {}         # unit index -> "tower" | "row" (2-body units)
var seek := {}          # body idx -> [x, until_frame]: steer a thrown body to x
var throw_t := {}       # unit index -> frame of the last row throw
var after_high := false # room of 2: wait for the PICOTE to stick again (shows it working)

## The shape of unit 0 for each stuck window (MAX_HP - hp); the second unit
## (co-op 4) takes the other one, so both shapes show up in every window.
const SHAPES := ["tower", "row", "tower", "row", "tower", "row"]
## Co-op 3, one unit of three: a tower of 3 (built at the start), then an L
## (a tower with the third stuck to its foot: the top flies up and away from
## it) and rows of 3. A tower of 3 is too slow to rebuild during a PICOTE.
const SHAPES3 := ["L", "row", "row", "row", "row", "row"]


func _ready() -> void:
	process_physics_priority = -95
	out = FileAccess.open(OS.get_environment("BOSS_BOT"), FileAccess.WRITE)
	out.store_line("# recorded by scripts/boss_bot.gd (%s %d)" % ["solo" if Game.solo else "coop", Balance.room()])
	var n: int = Game.characters()
	var cx: float = boss.cx
	if n == 2:
		units = [[1, 0]]
		homes = [cx - 60.0]
	elif n == 3:
		if Game.solo:
			units = [[1, 0]]
			homes = [cx - 60.0]
			solo_park = [[2, boss.right_x - 12.0]]
		else:
			# everyone in one shape: a tower of 3, an L or a row of 3
			units = [[2, 1, 0]]
			homes = [cx - 60.0]
	else:
		if Game.solo:
			units = [[1, 0]]
			homes = [cx - 60.0]
			solo_park = [[3, boss.right_x - 12.0], [2, boss.right_x - 46.0]]
		else:
			units = [[1, 0], [3, 2]]
			homes = [cx - 150.0, cx + 150.0]
	# a different (but still deterministic) team: shifts where everyone waits
	var seed := int(OS.get_environment("BOT_SEED")) if OS.get_environment("BOT_SEED") != "" else 0
	for k in homes.size():
		homes[k] += float((seed * (k + 3)) % 7 - 3) * 12.0


## Coop 3-4: when towers have fallen apart, pair the loose bodies again by
## who stands next to whom (nobody walks through anybody to reach a partner).
## The top is the one with room on its outer side.
func _repair_units() -> void:
	var keep: Array = []
	var free: Array = []
	for u in units:
		if u.size() == 2 and _formed(u):
			keep.append(u)
		else:
			free.append_array(u)
	if free.size() < 2:
		return
	for i in free:
		if not _grounded(i) or _c(i).members.size() > 1 or _h(i) > 20.0:
			return
	free.sort_custom(func(a, b): return _p(a).x < _p(b).x)
	var pairs: Array = []
	var lone := -1
	if free.size() == 3:
		var d01 := _p(free[1]).x - _p(free[0]).x
		var d12 := _p(free[2]).x - _p(free[1]).x
		if d01 <= d12:
			pairs = [[free[0], free[1]]]
			lone = free[2]
		else:
			pairs = [[free[1], free[2]]]
			lone = free[0]
	elif free.size() == 4:
		pairs = [[free[0], free[1]], [free[2], free[3]]]
	else:
		pairs = [[free[0], free[1]]]
	var out: Array = keep.duplicate()
	for pr in pairs:
		var a: int = pr[0]
		var b: int = pr[1]
		# bottom = the one nearer the middle; the top comes from the outside
		var bottom := a if absf(_p(a).x - boss.cx) < absf(_p(b).x - boss.cx) else b
		var top := b if bottom == a else a
		var side := signf(_p(top).x - _p(bottom).x)
		var want := _p(bottom).x + side * 32.0
		if want < boss.left_x + 14.0 or want > boss.right_x - 14.0:
			var t2 := bottom
			bottom = top
			top = t2
		# the same two as before: keep who is the bottom (no flip mid-build)
		for old in units:
			if old.size() == 2 and a in old and b in old:
				bottom = old[0]
				top = old[1]
		out.append([bottom, top])
	if lone >= 0:
		out.append([lone])
		# the lone body keeps its own side: homes follow who is where
		var px := _p(pairs[0][0]).x
		if _p(lone).x > px:
			homes = [boss.cx - 120.0, boss.cx + 150.0]
		else:
			homes = [boss.cx + 120.0, boss.cx - 150.0]
	out.sort_custom(func(a, b): return _p(a[0]).x < _p(b[0]).x)
	# same order as the homes (left to right), lone last in coop 3
	if Balance.room() == 3:
		out.sort_custom(func(a, b): return a.size() > b.size())
	units = out


func _blob(i: int):
	for b in level.blobs:
		if is_instance_valid(b) and b.idx == i:
			return b
	return null


func _p(i: int) -> Vector2:
	return boss._pos(_blob(i))


func _h(i: int) -> float:
	return boss.floor_y - _p(i).y


func _c(i: int) -> Clump:
	return _blob(i).get_parent()


func _formed(u: Array) -> bool:
	var c := _c(u[0])
	if c.members.size() != u.size():
		return false
	for i in u:
		if _c(i) != c:
			return false
	if u.size() == 2:
		if _shape_of(u) == "row":
			return absf(_p(u[0]).y - _p(u[1]).y) < 3.0 and absf(absf(_p(u[0]).x - _p(u[1]).x) - 24.0) < 3.0
		return absf(_p(u[0]).x - _p(u[1]).x) < 3.0 and _p(u[1]).y < _p(u[0]).y
	if u.size() == 3:
		var x0 := INF
		var x1 := -INF
		var y0 := INF
		var y1 := -INF
		for i in u:
			x0 = minf(x0, _p(i).x)
			x1 = maxf(x1, _p(i).x)
			y0 = minf(y0, _p(i).y)
			y1 = maxf(y1, _p(i).y)
		match _shape_of(u):
			"row":
				return y1 - y0 < 3.0
			"tower":
				return x1 - x0 < 3.0
			"L":
				return absf(x1 - x0 - 24.0) < 3.0 and absf(y1 - y0 - 24.0) < 3.0
	return true


## The shape this unit wants now (2-body units): from SHAPES and the window.
func _shape_of(u: Array) -> String:
	var w: int = clampi(boss.MAX_HP - boss.hp, 0, SHAPES.size() - 1)
	if u.size() == 3:
		return SHAPES3[w] if OS.get_environment("BOT_SHAPE") == "" else OS.get_environment("BOT_SHAPE")
	if u.size() != 2:
		return "lone"
	var ui := units.find(u)
	var s0: String = SHAPES[w]
	if OS.get_environment("BOT_SHAPE") != "":
		s0 = OS.get_environment("BOT_SHAPE")
	if ui <= 0:
		return s0
	return "row" if s0 == "tower" else "tower"


func _is_row(u: Array) -> bool:
	return _shape_of(u) == "row"


## Unit x: the middle of its bodies (a tower: the bottom's x).
func _ux(ui: int) -> float:
	var sx := 0.0
	for i in units[ui]:
		sx += _p(i).x
	return sx / units[ui].size()


func _grounded(i: int) -> bool:
	return _c(i).is_on_floor()


func _mv(from: float, to: float, tol := 3.0) -> int:
	if absf(to - from) <= tol:
		return 0
	return 1 if to > from else -1


## On a régua (standing up there).
func _on_reg(i: int) -> bool:
	return _h(i) > 40.0 and _grounded(i)


func _reg_near(x: float) -> Dictionary:
	var best := {}
	var bd := INF
	for r in boss.regs:
		var rx: float = (r.x0 + r.x1) * 0.5
		if absf(rx - x) < bd:
			bd = absf(rx - x)
			best = r
	return best


func _physics_process(_dt: float) -> void:
	if boss == null or not is_instance_valid(boss):
		return
	var f: int = Game.frame
	var cmd := {}     # body idx -> {dir, jump, soltar}
	for b in level.blobs:
		if is_instance_valid(b):
			cmd[b.idx] = {"dir": 0, "jump": false, "soltar": false}
	if level._flash > 0.0 or level._done:
		_emit(cmd, f, -1)
		return
	if boss.hp != last_hp:
		last_hp = boss.hp
		seek.clear()
		throw_t.clear()
	var want_active := -1
	# --- solo: park the extra characters by the right wall first ------------
	if Game.solo and not boss.danger():
		for pk in solo_park:
			if absf(_p(pk[0]).x - float(pk[1])) > 4.0 or not _grounded(pk[0]):
				want_active = pk[0]
				break
	if not Game.solo and units.size() > 1 and not boss.danger():
		_repair_units()
	for ui in units.size():
		var u: Array = units[ui]
		_unit(ui, u, cmd, f)
	_safety(cmd, f)
	if Game.solo:
		if want_active >= 0:
			var j: int = want_active
			for k in cmd.keys():
				cmd[k] = {"dir": 0, "jump": false, "soltar": false}
			var pk_x := 0.0
			for pk in solo_park:
				if pk[0] == j:
					pk_x = pk[1]
			cmd[j].dir = _mv(_p(j).x, pk_x, 2.0)
			_low_jump(j, cmd, f)
		elif not (Game.active_char in units[0]) and boss.danger():
			# caught mid-parking by an attack (TROCA is locked): jump the low pass
			var j: int = Game.active_char
			for k in cmd.keys():
				cmd[k] = {"dir": 0, "jump": false, "soltar": false}
			_low_jump(j, cmd, f)
			_safety(cmd, f)
			_emit(cmd, f, -1)
			return
		else:
			# the tower's jumper while it is not built, else anyone in it
			var u: Array = units[0]
			if _formed(u):
				if not (Game.active_char in u):
					want_active = u[1]
				else:
					want_active = Game.active_char
			else:
				want_active = u[1]
			# a body flying from a pop steers itself: stay on it until it lands
			if _c(Game.active_char).flying and _c(Game.active_char).members.size() == 1:
				want_active = Game.active_char
	_emit(cmd, f, want_active)


## Plays one unit (a tower [bottom, top] or a lone body [i]).
func _unit(ui: int, u: Array, cmd: Dictionary, f: int) -> void:
	var st: String = boss.state
	var formed := _formed(u)
	var lone := u.size() == 1
	var x := _ux(ui)
	if boss._dbg and f % 10 == 0:
		Game.log_event("bot u%d %s %s formed=%s" % [ui, str(u), _shape_of(u), str(formed)])
	var target: float = homes[ui]
	var build := not lone
	var hold_build := false
	# steering after a pop (each body on its own)
	var steering := false
	for i in u:
		if steer.has(i) and f < steer[i][1]:
			cmd[i].dir = steer[i][0]
			steering = true
		if seek.has(i) and f < seek[i][1] and _c(i).members.size() == 1 and not _grounded(i) and _c(i).velocity.y < 60.0:
			cmd[i].dir = _mv(_p(i).x, float(seek[i][0]), 3.0)
			steering = true
	# a row throw in progress (jumped, now pops on the way up)
	if throw_t.has(ui) and formed and not lone and f - int(throw_t[ui]) < 16:
		var dt_f: int = f - int(throw_t[ui])
		if dt_f >= 3:
			for i in u:
				cmd[i].soltar = true
		_apply_jumps(u, cmd, f)
		return
	# --- threats -------------------------------------------------------------
	var sweeping: bool = st in ["varrida_go", "varrida_tele", "varrida"]
	var high: bool = sweeping and boss.hi_pass
	if Balance.room() == 2:
		if high:
			after_high = true
		elif st == "picote_tele" and boss.st > 0.5:
			after_high = false
		if after_high and st in ["rise", "rest", "varrida_go", "varrida_tele", "varrida", "picote_tele"]:
			hold_build = true
	if sweeping:
		hold_build = true
		if high and not lone and formed and not _is_row(u):
			# pop apart before the high pass (a row just ducks it); get off a régua first
			if _on_reg(u[0]):
				target = boss.cx
			elif _grounded(u[0]):
				for i in u:
					cmd[i].soltar = true
				_plan_split(u, f)
				return
		if not boss.hi_pass:
			for i in u:
				_low_jump(i, cmd, f)
		if not high:
			# a low pass: keep still, the jump does the rest
			target = x

		else:
			target = x
			for i in u:
				if _on_reg(i):
					cmd[i].dir = _mv(_p(i).x, boss.cx, 1.0)
	if st in ["corte_tele", "corte_dive", "corte_track"]:
		hold_build = true
		target = x
		if st != "corte_track":
			var zr: Rect2 = boss._corte_zone(boss.floor_y - boss._corte_h())
			var lo := zr.position.x - 20.0
			var hi := zr.end.x + 20.0
			var any_in := false
			for i in u:
				if _p(i).x > lo and _p(i).x < hi:
					any_in = true
			if any_in:
				target = _dodge(ui, lo, hi)
				if not formed and not lone:
					# loose bodies each step out on their own
					for i in u:
						var bx := _p(i).x
						if bx > lo and bx < hi:
							# each loose body out of its own nearer side
							var go := -1.0 if bx < (lo + hi) * 0.5 else 1.0
							if go < 0.0 and lo - boss.left_x < 30.0:
								go = 1.0
							if go > 0.0 and boss.right_x - hi < 30.0:
								go = -1.0
							cmd[i].dir = int(go)
					_apply_jumps(u, cmd, f)
					return
			if boss.phase() >= 1 and st == "corte_tele" and formed and not lone:
				# jump together as she stabs: the wave only splits clumps on the floor
				if boss.dur - boss.st <= 0.05 and _grounded(u[0]):
					for i in u:
						_press_jump(i, f, 22)
	if st in ["rasgo_go", "rasgo_tele", "rasgo_slam"]:
		hold_build = true
		var s: float = boss.rasgo_s
		var wall: float = boss.right_x if s > 0.0 else boss.left_x
		var edge: float = wall - s * boss.STRIP_W
		target = edge - s * (64.0 if (not lone and ui == _rasgo_hitter()) else 190.0 + 40.0 * ui)
		if not lone and ui != _rasgo_hitter():
			target = edge - s * 200.0
		if lone:
			# off the strip and clear of where the tower stops after its pop;
			# the tower hops over a lone body in its way
			if (x - (edge - s * 110.0)) * s > 0.0:
				target = edge - s * 130.0
			else:
				target = x
	if st.begins_with("desmonte") and st != "desmonte_stuck" and st != "desmonte_back":
		hold_build = st == "desmonte" or st == "desmonte_grind"
		var spot := _desmonte_spot(ui)
		if spot.kind == "reg" and Balance.room() == 3 and u.size() == 2 and not _on_reg(u[0]):
			# not enough time to get up the régua: the gap holds a tower too
			var rem: float = boss.dur - boss.st
			if st == "desmonte_go":
				rem += 0.7 + 1.5 * boss._tele_mul()
			elif st == "desmonte_split":
				rem += 1.5 * boss._tele_mul()
			var rr: Dictionary = spot.reg
			var need := absf(x - (rr.x0 + rr.x1) * 0.5) / 150.0 + (0.9 if formed else 1.8)
			if (need > rem and (formed or rem < 1.6)) or gap_lock.has(ui):
				spot = {"kind": "gap", "reg": {}}
				gap_lock[ui] = true
		if spot.kind == "gap":
			target = boss.gap_x
			if formed or lone:
				for i in u:
					cmd[i].dir = _mv(x, target, 1.0)
				_apply(u, cmd, f, formed)
				return
		else:
			var r: Dictionary = spot.reg
			var rx: float = (r.x0 + r.x1) * 0.5
			target = rx
			if (formed or lone) and r.body != null and not _on_reg(u[0]):
				if absf(x - rx) < 5.0 and _grounded(u[0]):
					for i in u:
						_press_jump(i, f, 24)
			if _on_reg(u[0]):
				for i in u:
					cmd[i].dir = _mv(x, rx, 2.0)
				_apply(u, cmd, f, formed)
				return
	# --- the screw -------------------------------------------------------------
	if st == "stuck" and not lone and formed:
		if boss.stuck_kind == "rasgo":
			if ui == _rasgo_hitter():
				if _is_row(u):
					_row_throw(ui, u, cmd, f, boss.pivot, -boss.rasgo_s)
				else:
					_rasgo_run(ui, u, cmd, f)
				return
			target = boss.right_x - 200.0 if boss.rasgo_s < 0.0 else boss.left_x + 200.0
		elif ui == _corte_hitter() and _is_row(u):
			_row_throw(ui, u, cmd, f, boss.pivot, 0.0)
			return
		elif ui == _corte_hitter():
			var px: float = _under_x(u, boss.pivot.x)
			if absf(x - px) <= 3.0 and _grounded(u[0]) and absf(_c(u[0]).velocity.x) < 20.0:
				for i in u:
					cmd[i].soltar = true
				_plan_split(u, f, true)
				return
			target = px
	if st == "stuck" and boss.stuck_kind == "rasgo" and (lone or ui != _rasgo_hitter()):
		var s2: float = boss.rasgo_s
		var wall2: float = boss.right_x if s2 > 0.0 else boss.left_x
		target = wall2 - s2 * 330.0
	if st == "stuck" and boss.stuck_kind == "corte" and (lone or ui != _corte_hitter()):
		# clear the hitter's path: wait on the far side of the screw
		var px2: float = boss.pivot.x
		var hx := _ux(_corte_hitter())
		if absf(x - px2) < 70.0 or signf(x - px2) == signf(hx - px2):
			target = px2 + signf(px2 - hx) * 140.0
			target = clampf(target, boss.left_x + 20.0, boss.right_x - 20.0)
	if not st.begins_with("desmonte"):
		gap_lock.clear()
	if st == "desmonte_stuck":
		var spot2 := _desmonte_spot(ui)
		target = x
		if formed and not lone:
			var fi: float = boss._roam_i(boss.st)
			var resting: bool = fi == float(int(fi))
			var ci: int = mini(int(fi), boss.roam.size() - 1)
			var sp: Vector2 = boss.roam[ci]
			var nxt: Vector2 = boss.roam[mini(ci + (0 if resting else 1), boss.roam.size() - 1)]
			var settled: bool = resting and boss.st - int(fi) * (boss.ROAM_DWELL + boss.ROAM_MOVE) > 0.05
			if _is_row(u) and _on_reg(u[0]):
				# a row on a régua: pop flat when the screw rests beside it
				var r2: Dictionary = spot2.reg
				target = (r2.x0 + r2.x1) * 0.5
				var is_reg_stop: bool = absf(sp.y - (boss.floor_y - boss._reg_h())) < 4.0
				if settled and is_reg_stop and absf(sp.x - target) < 110.0 and absf(x - target) < 4.0 and absf(_c(u[0]).velocity.x) < 10.0:
					for i in u:
						cmd[i].soltar = true
					seek[_near_end(u, sp.x)] = [sp.x, f + 40]
					return
			elif not _is_row(u) and not _on_reg(u[0]):
				# a tower on the floor: under whichever stop is next, pop there
				target = nxt.x
				if settled and absf(sp.x - x) < 6.0 and _grounded(u[0]) and absf(_c(u[0]).velocity.x) < 20.0:
					for i in u:
						cmd[i].soltar = true
					_plan_split(u, f, true)
					return
	# coming down off a régua once she is back together
	if not st.begins_with("desmonte") and _on_reg(u[0]) and st != "stun" and st != "defeat":
		target = boss.cx
	# --- build and walk --------------------------------------------------------
	if lone and (st in ["stun", "rise", "rest", "return", "furia", "stuck"] or (sweeping and st != "varrida")):
		# keep clear of the tower (a bounce off the screw must not glue us)
		for k in units.size():
			if k == ui:
				continue
			for j in units[k]:
				var dx := x - _p(j).x
				if absf(dx) < 110.0:
					var away := signf(dx) if dx != 0.0 else 1.0
					if (away > 0.0 and boss.right_x - x < 30.0) or (away < 0.0 and x - boss.left_x < 30.0):
						away = -away
					target = x + away * 40.0
	if not formed and build and not hold_build and not steering:
		_build(u, cmd, f)
		return
	if steering:
		_apply_jumps(u, cmd, f)
		return
	for i in u:
		if bottom_pin.has(i) and f < bottom_pin[i]:
			cmd[i].dir = 0
			continue
		if formed or lone:
			cmd[i].dir = _mv(x, target)
			if formed and not lone and cmd[i].dir != 0:
				_hop_over(u, cmd[i].dir, f)
		else:
			# loose bodies wait for the build (never walk into each other)
			cmd[i].dir = 0
			if _on_reg(i):
				cmd[i].dir = _mv(_p(i).x, boss.cx, 1.0)
	_apply_jumps(u, cmd, f)


## Per clump, after the units: whatever the plan, never stand where the next
## cut lands, and never stay glued in a shape no unit wants.
func _safety(cmd: Dictionary, f: int) -> void:
	var st: String = boss.state
	for c in boss._live_clumps():
		var ids: Array = c.members.map(func(m): return m.idx)
		if Game.solo and not (Game.active_char in ids):
			continue
		var cen: Vector2 = c.centroid()
		var top := 0.0
		for i in ids:
			top = maxf(top, _h(i))
		var is_unit := false
		for u in units:
			if u.size() == ids.size() and _formed(u) and _c(u[0]) == c:
				is_unit = true
		var n: int = ids.size()
		# low pass about to start with us under the lying blade: jump as it sets off
		if st in ["varrida_go", "varrida_tele"] and not boss.hi_pass:
			var sw: float = boss.left_x if boss.sweep_dir > 0.0 else boss.right_x
			var start_px: float = sw + boss.sweep_dir * (boss.HANDLE + 24.0)
			if boss._dupla_back():
				start_px = sw - boss.sweep_dir * (boss.BLADE - 12.0)
			var reach: float = start_px + boss.sweep_dir * (boss.BLADE + 62.0)
			var inside := false
			for i in ids:
				if (_p(i).x - boss.sweep_dir * 11.0 - reach) * boss.sweep_dir < 0.0:
					inside = true
			if inside:
				for i in ids:
					cmd[i].dir = 0
				if st == "varrida_tele" and boss.dur - boss.st <= 0.12 and c.is_on_floor():
					for i in ids:
						_press_jump(i, f, 26)
				for i in ids:
					if jump_until.has(i) and f < jump_until[i]:
						cmd[i].jump = true
		# the torn strip: off it before she slams
		if st in ["rasgo_go", "rasgo_tele", "rasgo_slam"]:
			var s: float = boss.rasgo_s
			var wall: float = boss.right_x if s > 0.0 else boss.left_x
			var edge: float = wall - s * boss.STRIP_W
			for i in ids:
				if (_p(i).x + s * 11.0 - (edge - s * 6.0)) * s > 0.0:
					for k in ids:
						cmd[k].dir = int(-s)
					break
		# high pass: nobody stays up on a régua
		if boss.hi_pass and st.begins_with("varrida") and top > 40.0 and c.is_on_floor():
			for i in ids:
				cmd[i].dir = 1 if cen.x < boss.cx else -1
		# high pass coming: anything sticking up pops
		var high: bool = st in ["varrida_go", "varrida_tele"] and boss.hi_pass
		if high and n >= 2 and top > 25.0 and c.is_on_floor():
			for i in ids:
				cmd[i].soltar = true
			if n == 2 and not steer.has(ids[0]) or (steer.has(ids[0]) and f >= steer[ids[0]][1]):
				var by_h := ids.duplicate()
				by_h.sort_custom(func(a, b): return _h(a) < _h(b))
				_plan_split(by_h, f)
		# a tent: the whole clump steps out together
		if st == "corte_tele" and not is_unit:
			var zr: Rect2 = boss._corte_zone(boss.floor_y - boss._corte_h())
			var lo := zr.position.x - 20.0
			var hi := zr.end.x + 20.0
			var inside := false
			for i in ids:
				if _p(i).x > lo and _p(i).x < hi:
					inside = true
			if inside:
				var go := -1 if cen.x < (lo + hi) * 0.5 else 1
				if go < 0 and lo - boss.left_x < 40.0:
					go = 1
				if go > 0 and boss.right_x - hi < 40.0:
					go = -1
				for i in ids:
					cmd[i].dir = go
		# glued in a shape no unit wants (and nothing is coming): pop
		if n >= 2 and not is_unit and st in ["rest", "rise", "return", "stun", "furia", "intro", "corte_pull"] and c.is_on_floor():
			var mine := false
			for u in units:
				if u.size() >= n and ids.all(func(i): return i in u):
					mine = true
			if not mine:
				for i in ids:
					cmd[i].soltar = true
		# a clump moves as one: settle split votes
		if n >= 2:
			var d := 0
			for i in ids:
				if cmd[i].dir != 0:
					d = cmd[i].dir
					break
			for i in ids:
				cmd[i].dir = d
			var j := false
			for i in ids:
				j = j or cmd[i].jump
			for i in ids:
				cmd[i].jump = j


## A tower walking into a lone body jumps over it (a 2-tower clears 61 px).
func _hop_over(u: Array, d: int, f: int) -> void:
	if not _grounded(u[0]):
		return
	var x := _p(u[0]).x
	for b in level.blobs:
		if not is_instance_valid(b) or b.idx in u:
			continue
		var c: Clump = b.get_parent()
		if c.members.size() != 1 or not c.is_on_floor():
			continue
		var dx: float = (boss._pos(b).x - x) * d
		var rel: float = (_c(u[0]).velocity.x - c.velocity.x) * d
		if dx > 22.0 and rel > 20.0 and (dx - 22.0) / rel < 0.2:
			for i in u:
				_press_jump(i, f, 26)
			return


func _apply(u: Array, cmd: Dictionary, f: int, _formed_: bool) -> void:
	_apply_jumps(u, cmd, f)


func _apply_jumps(u: Array, cmd: Dictionary, f: int) -> void:
	for i in u:
		if jump_until.has(i) and f < jump_until[i]:
			cmd[i].jump = true


func _press_jump(i: int, f: int, frames: int) -> void:
	if jump_until.has(i) and f < jump_until[i]:
		return
	if jump_rel.has(i) and f - jump_rel[i] < 2:
		return
	jump_until[i] = f + frames
	jump_rel[i] = f + frames


## Jump the low pass when its tip is close.
func _low_jump(i: int, cmd: Dictionary, f: int) -> void:
	var st: String = boss.state
	if boss.hi_pass:
		return
	if st == "varrida":
		# the whole clump jumps on its front body's cue (everyone presses)
		var d: float = boss.sweep_dir
		var tip: float = boss.pivot.x + d * boss.BLADE
		var c := _c(i)
		var dist := INF
		var low := INF
		for m in c.members:
			var p: Vector2 = boss._pos(m)
			dist = minf(dist, (p.x - d * 11.0 - tip) * d)
			low = minf(low, boss.floor_y - p.y)
		if dist > -4.0 and dist < 58.0 and c.is_on_floor() and low < 30.0:
			for m in c.members:
				_press_jump(m.idx, f, 24)
	if jump_until.has(i) and f < jump_until[i]:
		cmd[i].jump = true


## After a pop: the top drifts one way, the bottom the other.
func _plan_split(u: Array, f: int, hit := false) -> void:
	if u.size() < 2:
		return
	if hit:
		return
	var x := _p(u[0]).x
	# the top drifts away from the nearest other body (toward the middle when
	# alone or by a wall); the bottom stays put
	var away := -1.0 if x > boss.cx else 1.0
	var near := INF
	for b in level.blobs:
		if not is_instance_valid(b) or b.idx in u:
			continue
		var dx: float = boss._pos(b).x - x
		if absf(dx) < absf(near):
			near = dx
	if absf(near) < 220.0:
		away = -signf(near)
	if not boss.regs.is_empty():
		# never walk under a régua (the top could land up there)
		for r in boss.regs:
			var rx: float = (r.x0 + r.x1) * 0.5
			if signf(rx - x) == away and absf(rx - x) < 150.0:
				away = -away
				break
	# the bottom walks out from under (precise); the top comes straight down
	var room: float = (boss.right_x - x) if away > 0.0 else (x - boss.left_x)
	if room < 70.0:
		away = -away
	steer[u[0]] = [int(away), f + 16]
	steer[u[1]] = [0, f + 30]


func _dodge(ui: int, lo: float, hi: float) -> float:
	var x := _ux(ui)
	var left_room: float = lo - boss.left_x
	var right_room: float = boss.right_x - hi
	# away from the other units if there is room on that side
	var others := 0.0
	var n := 0
	for k in units.size():
		if k != ui:
			others += _ux(k)
			n += 1
	var go := -1.0 if x < (lo + hi) * 0.5 else 1.0
	if n > 0:
		go = -1.0 if others / n > x else 1.0
	if go < 0.0 and left_room < 40.0:
		go = 1.0
	if go > 0.0 and right_room < 40.0:
		go = -1.0
	return lo - 14.0 if go < 0.0 else hi + 14.0


func _corte_hitter() -> int:
	var best := 0
	var bd := INF
	for k in units.size():
		if units[k].size() < 2:
			continue
		var d := absf(_ux(k) - boss.pivot.x)
		if d < bd:
			bd = d
			best = k
	return best


func _rasgo_hitter() -> int:
	var s: float = boss.rasgo_s
	var best := 0
	var bd := -INF
	for k in units.size():
		if units[k].size() < 2:
			continue
		var d := _ux(k) * s
		if d > bd:
			bd = d
			best = k
	return best


## Where the unit's x must be for its pop to pass through a screw at sx: a
## tower right under it; an L a bit toward its foot (the top flies away from
## the foot as it rises).
func _under_x(u: Array, sx: float) -> float:
	if u.size() == 3 and _shape_of(u) == "L":
		var sd := signf(_p(u[0]).x - _p(u[1]).x)
		return sx + 28.0 * sd
	return sx


func _near_end(u: Array, sx: float) -> int:
	var best: int = u[0]
	for i in u:
		if absf(_p(i).x - sx) < absf(_p(best).x - sx):
			best = i
	return best


## A row throws its near end at the screw: it stands ROW_D px beside it
## (on `side`, or the side it is on), jumps, and pops on the way up; the
## thrown end steers onto the screw.
const ROW_D := 85.0
const ROW_D3 := 70.0


func _row_throw(ui: int, u: Array, cmd: Dictionary, f: int, at: Vector2, side: float) -> void:
	var x := _ux(ui)
	var sd := side
	if sd == 0.0:
		sd = signf(x - at.x) if absf(x - at.x) > 1.0 else 1.0
	var off := 12.0 * (u.size() - 1) + (ROW_D if u.size() <= 2 else ROW_D3)
	var want := at.x + sd * off
	if want < boss.left_x + 40.0 or want > boss.right_x - 40.0:
		sd = -sd
		want = at.x + sd * off
	var c := _c(u[0])
	if absf(x - want) > 3.0 or absf(c.velocity.x) > 15.0 or not c.is_on_floor():
		for i in u:
			cmd[i].dir = _mv(x, want, 2.0)
		if absf(x - want) <= 3.0:
			for i in u:
				cmd[i].dir = 0
		if not _formed(u) or absf(x - want) > 3.0:
			_hop_over(u, int(signf(want - x)), f)
		_apply_jumps(u, cmd, f)
		return
	if throw_t.has(ui) and f - int(throw_t[ui]) < 60:
		return
	throw_t[ui] = f
	for i in u:
		_press_jump(i, f, 24)
	seek[_near_end(u, at.x)] = [at.x, f + 50]
	_apply_jumps(u, cmd, f)


## RASGO: run at the torn edge and pop there; the top keeps the run.
func _rasgo_run(ui: int, u: Array, cmd: Dictionary, f: int) -> void:
	var s: float = boss.rasgo_s
	var wall: float = boss.right_x if s > 0.0 else boss.left_x
	var edge: float = wall - s * boss.STRIP_W
	var x := _ux(ui)
	var start: float = edge - s * 64.0
	var key := "r%d" % ui
	if not hit_tries.has(key) or f - int(hit_tries[key]) > 200:
		# walk back to the run-up spot first
		if (x - start) * s > 2.0 or absf(_c(u[0]).velocity.x) > 5.0 and (x - start) * s > -2.0:
			for i in u:
				cmd[i].dir = _mv(x, start, 1.0)
			if absf(x - start) <= 2.0:
				for i in u:
					cmd[i].dir = 0
			if (x - start) * s <= 2.0 and absf(x - start) <= 2.0 and absf(_c(u[0]).velocity.x) < 5.0:
				hit_tries[key] = f
			return
		hit_tries[key] = f
	for i in u:
		cmd[i].dir = int(s)
	if (x - (edge - s * 42.0)) * s >= 0.0:
		for i in u:
			cmd[i].soltar = true
		bottom_pin[u[0]] = f + 30
		steer[u[0]] = [int(-s), f + 30]
		steer[u[1]] = [0, f + 20]


## Which spot a unit takes for DESMONTE: {kind: "gap"|"reg", reg}.
func _desmonte_spot(ui: int) -> Dictionary:
	var room: int = Balance.room()
	var u: Array = units[ui]
	if u.size() == 1:
		# lone (coop 3): the régua on its side of the tower
		var tx: float = boss.cx
		for k in units.size():
			if units[k].size() == 2:
				tx = _ux(k)
		var side2: float = boss.left_x if _ux(ui) < tx else boss.right_x
		return {"kind": "reg", "reg": _reg_near(side2)}
	if room == 2 or Game.solo or room == 4 or u.size() == 3:
		# a tower fits the gap, a row fits a régua
		if _is_row(u):
			return {"kind": "reg", "reg": _reg_near(_ux(ui))}
		return {"kind": "gap", "reg": {}}
	if room == 3:
		# the régua on the tower's side of the lone body (nobody crosses)
		var lx: float = boss.cx
		for k in units.size():
			if units[k].size() == 1:
				lx = _ux(k)
		var side_x: float = boss.left_x if _ux(ui) < lx else boss.right_x
		return {"kind": "reg", "reg": _reg_near(side_x)}
	# coop 4: the tower nearer the gap holds it, the other goes up a régua
	var other := 1 - ui
	if absf(_ux(ui) - boss.gap_x) <= absf(_ux(other) - boss.gap_x) and ui == 1:
		return {"kind": "gap", "reg": {}}
	if absf(_ux(ui) - boss.gap_x) < absf(_ux(other) - boss.gap_x):
		return {"kind": "gap", "reg": {}}
	return {"kind": "reg", "reg": _reg_near(_ux(ui))}


## Build the unit's shape. A tower: the top walks beside the bottom, jumps,
## drifts over and lands. A row: both walk into each other on the floor.
func _build(u: Array, cmd: Dictionary, f: int) -> void:
	if u.size() == 3:
		_build3(u, cmd, f)
		return
	if Game.solo and boss.danger() and Game.active_char == u[0] and not _is_row(u):
		# TROCA is locked: the one we control jumps on the other instead
		u.reverse()
	var b: int = u[0]
	var t: int = u[1]
	var pb := _p(b)
	var pt := _p(t)
	if _c(b) == _c(t):
		# stuck the wrong way (or wrong way up): pop and try again
		for i in u:
			cmd[i].soltar = true
		return
	if _c(b).members.size() > 1 or _c(t).members.size() > 1:
		for i in u:
			if _c(i).members.size() > 1 and (not Game.solo or Game.active_char in _c(i).members.map(func(m): return m.idx)):
				cmd[i].soltar = true
		return
	if _is_row(u):
		# walk into each other, both on the floor (never land on the other)
		if _grounded(b) and _grounded(t) and _h(b) < 30.0 and _h(t) < 30.0:
			var d := _mv(pb.x, pt.x, 0.0)
			cmd[b].dir = d
			cmd[t].dir = -d
		_apply_jumps(u, cmd, f)
		return
	var side := signf(pt.x - pb.x)
	if side == 0.0:
		side = -1.0
	if _grounded(t) and _h(t) < 30.0:
		var want := pb.x + side * 32.0
		if absf(pt.x - want) > 3.0:
			cmd[t].dir = _mv(pt.x, want, 2.0)
		elif absf(_c(t).velocity.x) < 10.0 and _grounded(b):
			_press_jump(t, f, 24)
	else:
		# in the air: once the feet are above the bottom's head, drift over it
		if _h(t) > 42.0 or (_c(t).velocity.y > 0.0 and _h(t) > 30.0):
			cmd[t].dir = _mv(pt.x, pb.x, 1.0)
	_apply_jumps(u, cmd, f)


## Co-op 3: build a row of 3 (everyone walks to the middle one), an L (a
## tower of [u1, u2] first, then u0 walks into its foot) or a tower of 3 (a
## tower of [u1, u2] first, then it jumps onto u0). u = [foot, mid, top].
func _build3(u: Array, cmd: Dictionary, f: int) -> void:
	var sh := _shape_of(u)
	var cs := {}
	for i in u:
		cs[_c(i)] = true
	if cs.size() == 1:
		# all three stuck, the wrong way: apart and again
		for i in u:
			cmd[i].soltar = true
		return
	if sh == "row":
		for i in u:
			if _c(i).members.size() > 1:
				var ys := _c(i).members.map(func(m): return boss._pos(m).y)
				if absf(ys.max() - ys.min()) > 3.0:
					cmd[i].soltar = true     # a stack: we want a row
					return
		var xs := u.map(func(i): return _p(i).x)
		xs.sort()
		var mid: float = xs[1]
		for i in u:
			if _grounded(i) and _h(i) < 30.0:
				cmd[i].dir = _mv(_p(i).x, mid, 0.0)
		_apply_jumps(u, cmd, f)
		return
	var pair := [u[1], u[2]]
	var foot: int = u[0]
	if _c(foot).members.size() > 1:
		cmd[foot].soltar = true
		for i in _c(foot).members:
			cmd[i.idx].soltar = true
		return
	if not _formed2_tower(pair):
		_build_tower2(pair, cmd, f)
		return
	var px := _p(u[1]).x
	var fx := _p(foot).x
	var side := signf(px - fx) if px != fx else 1.0
	if sh == "L":
		# the foot walks into the tower's bottom
		if _grounded(foot):
			cmd[foot].dir = _mv(fx, px, 0.0)
		_apply_jumps(u, cmd, f)
		return
	# tower of 3: the tower stands beside the foot, jumps and drifts over it
	var want := fx + side * 30.0
	if _grounded(u[1]) and _h(u[1]) < 20.0:
		if absf(px - want) > 3.0:
			for i in pair:
				cmd[i].dir = _mv(px, want, 2.0)
		elif absf(_c(u[1]).velocity.x) < 10.0:
			for i in pair:
				_press_jump(i, f, 24)
	elif _h(u[1]) > 40.0 or (_c(u[1]).velocity.y > 0.0 and _h(u[1]) > 30.0):
		for i in pair:
			cmd[i].dir = _mv(px, fx, 1.0)
	_apply_jumps(u, cmd, f)


func _formed2_tower(pair: Array) -> bool:
	var c := _c(pair[0])
	return c == _c(pair[1]) and c.members.size() == 2 and absf(_p(pair[0]).x - _p(pair[1]).x) < 3.0 and _p(pair[1]).y < _p(pair[0]).y


## The 2-tower part of a build: pair[1] jumps onto pair[0].
func _build_tower2(pair: Array, cmd: Dictionary, f: int) -> void:
	var b: int = pair[0]
	var t: int = pair[1]
	if _c(b) == _c(t) or _c(b).members.size() > 1 or _c(t).members.size() > 1:
		for i in pair:
			if _c(i).members.size() > 1:
				cmd[i].soltar = true
		return
	var pb := _p(b)
	var pt := _p(t)
	var side := signf(pt.x - pb.x)
	if side == 0.0:
		side = -1.0
	if _grounded(t) and _h(t) < 30.0:
		var want := pb.x + side * 32.0
		if absf(pt.x - want) > 3.0:
			cmd[t].dir = _mv(pt.x, want, 2.0)
		elif absf(_c(t).velocity.x) < 10.0 and _grounded(b):
			_press_jump(t, f, 24)
	elif _h(t) > 42.0 or (_c(t).velocity.y > 0.0 and _h(t) > 30.0):
		cmd[t].dir = _mv(pt.x, pb.x, 1.0)
	_apply_jumps(pair, cmd, f)


## Writes the per-slot inputs for this frame, as script lines.
func _emit(cmd: Dictionary, f: int, want_active: int) -> void:
	var want := {}   # slot -> {act: bool}
	if Game.solo:
		var a: int = Game.active_char
		var c: Dictionary = cmd.get(a, {"dir": 0, "jump": false, "soltar": false})
		want[0] = {"left": c.dir < 0, "right": c.dir > 0, "jump": c.jump, "soltar": c.soltar, "troca": false}
		if want_active >= 0 and want_active != a and not boss.danger() and f >= troca_cool:
			if not bool(keys.get(0, {}).get("troca", false)):
				want[0] = {"left": false, "right": false, "jump": false, "soltar": false, "troca": true}
				troca_cool = f + 3
	else:
		for i in cmd.keys():
			var c: Dictionary = cmd[i]
			want[i] = {"left": c.dir < 0, "right": c.dir > 0, "jump": c.jump, "soltar": c.soltar}
	for slot in want.keys():
		if not keys.has(slot):
			keys[slot] = {}
		for act in want[slot].keys():
			var v: bool = want[slot][act]
			if bool(keys[slot].get(act, false)) != v:
				keys[slot][act] = v
				if not Inp.overrides.has(slot):
					Inp.overrides[slot] = {}
				Inp.overrides[slot][act] = v
				out.store_line("%d p%d %s %d" % [f, slot, act, 1 if v else 0])
	out.flush()

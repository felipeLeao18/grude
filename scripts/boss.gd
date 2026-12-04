extends Node2D
## A Tesourona: the boss of the last level. A giant pair of scissors that
## wants to cut the team apart. Its finger loops are its eyes.
##
## Six screws (two per phase). Her weak spot is the screw (the pivot), lit
## only while she is stuck after the signature attack of the phase, and it
## only feels a body FLYING FROM A POP: a walk, a lone jump or a group jump
## never scores. Each stuck window takes a TOWER throw or a ROW throw, and
## the arena decides which is handier (see the reach table by _corte_h):
##   phase 1  CORTE    a tent stabbed over whoever stood still or alone the
##                     longest. Tower: hop in under the top and pop straight up.
##                     Row: stand beside the tent, jump and pop on the way up:
##                     the near end arcs onto the screw.
##   phase 2  RASGO    tears the floor by the wall the team is at; the screw
##                     hangs over the deadly strip. Tower: run and pop at the
##                     edge (the top keeps the run). Row: jump and pop from
##                     60-100 px back. A hit knocks the thrower back over the edge.
##   phase 3  DESMONTE unscrews herself: the halves grind in from both walls.
##                     Safe: the one-body-wide gap (a tower fits, a row does
##                     not) and the two réguas by the walls (a row fits). Then
##                     the loose screw roams between the gap (a tower in it
##                     pops) and a low stop beside each régua (a row standing
##                     on the régua pops flat into it, or a tower under it),
##                     starting with the stop nearest the team: the shape you
##                     survived in is the shape that hits first.
## The other attacks punish where you stand and what shape you are in:
##   VARRIDA baixa  a blade skims the floor: jump.
##   VARRIDA alta   a blade at head height: a tower (and anyone on a régua)
##                  is cut, a lone body or a row on the floor ducks it.
##   DUPLA          (phase 3) the high pass, then straight back low from the
##                  wall: unstick, then jump.
##   PICOTE         right after every high pass: a mark locks on everyone who
##                  is ALONE and snips; stuck to anyone, you are safe. So no
##                  one plays the fight as a lone body, and a row (which
##                  ducks the high blade) and a tower (which reaches straight
##                  up and fits the gap) each have a reason.
##   CORTE separa   (phase 2+) the stab's shockwave runs along the FLOOR and
##                  pops apart every clump standing on it: jump together as
##                  she stabs.
## So the fight is a rhythm of stick and unstick, and of tower and row.
##
## Fairness: attacks only punish where you stand or what shape you are in,
## never chance. In solo only the clump you control can be hurt and can hit;
## a body thrown from it by a pop counts too while it flies. Idle bodies sit
## in a bubble: never hurt, never scoring. TROCA is locked during each
## wind-up and attack. Wind-ups and stuck windows are longer in solo and in
## bigger rooms. A death respawns the team and restarts the current step; she
## keeps the screws she lost.

const T := Clump.SIZE
const MAX_HP := 6
const BLADE := 150.0           # blade length, pivot to tip
const HIT_R := 28.0            # body centre to screw centre for a hit
const SWEEP_LO := [0.0, 20.0]  # VARRIDA low pass kill band over the floor (px)
const SWEEP_HI := [30.0, 60.0] # VARRIDA high pass: a lone body (24) or a row ducks, a tower (48) is cut
const CLOSE_H := 38.0          # DESMONTE kill band over the floor (px)
const GAP := 36.0              # DESMONTE safe gap: one body wide
const STRIP_W := 120.0         # RASGO: torn floor from the wall
const RASGO_D := 80.0          # RASGO: screw distance from the wall
const HANDLE := 56.0           # VARRIDA: the handle behind the pivot cuts too
const REG_H := 48.0            # régua (wooden ruler shelf) top over the floor
const REG_W := 72.0
const REG_IN := 62.0           # régua centre distance from the wall (phase 3 only)
const ROAM_DWELL := 1.3        # DESMONTE: the loose screw rests this long at each stop
const ROAM_MOVE := 0.75        # ...and glides this long to the next one
const STEEL := Color("d9d4ee")
const STEEL_D := Color("a59fc4")
const LOOP := Color("e63946")
const SCREW := Color("ffb703")
const LOW_COL := Color("f3722c")    # low sweep: orange, jump
const PAPER_COL := Color("fffaf0")
const WOOD := Color("e9b872")
const WOOD_D := Color("b9824a")

# per hit taken (0..5): the attacks of that step, the last one leaves her stuck.
# "alta" (unstick) is always followed by "picote" (stick again): the rhythm.
const SEQ := [
	["varrida", "corte"],
	["alta", "picote", "corte"],
	["corte", "alta", "picote", "rasgo"],
	["varrida", "alta", "picote", "corte", "rasgo"],
	["dupla", "picote", "desmonte"],
	["corte", "dupla", "picote", "desmonte"],
]
const PICOTE_T := 2.0          # PICOTE wind-up (before the room/solo multiplier)
const PICOTE_W := 44.0         # PICOTE: width of the column each snip cuts
const PICOTE_LOCK := 0.2       # PICOTE: the marks stop following, then snip
const REG_STOP_IN := 44.0      # DESMONTE: the régua stop hangs this far inside the régua's inner end
const TELE_CORTE := [1.05, 0.95, 0.9]
const TELE_SWEEP := [1.15, 1.05, 0.95]
const SWEEP_V := [500.0, 540.0, 580.0]
const STUCK_T := [3.4, 3.6, 5.4]
const REST_T := [0.9, 0.75, 0.65]
const PHASE_NAME := ["ELA CORTA", "ELA SEPARA", "ELA SE DESMONTA"]

var level: Node
const REST_DROP := 56.0        # idle hover sits this far below home (face clear of the HUD)
var home := Vector2.ZERO        # from the 'T' marker: hover height
var hp := MAX_HP
var stage := 0                  # phase shown on the HUD (changes at the fury, not at the hit)
var state := "intro"
var st := 0.0                   # time in state
var dur := 0.0                  # length of the current state
var pivot := Vector2.ZERO
var ang := PI * 0.5             # where the blades point
var open := 0.12                # half opening of the blades (rad)
var flash := 0.0                # white hit flash
var red := 0.0                  # wind-up red flash
var heat := 0.0                 # 0..1 per phase: blades glow hotter
var shake := 0.0
var spin := 0.0
var seq_i := 0
var target_x := 0.0
var sweep_dir := 1.0
var hi_pass := false            # VARRIDA: currently the high pass
var dupla := false              # VARRIDA: the high pass comes back low
var _picks: Array = []          # PICOTE: locked x of each lone body
var stuck_kind := ""            # "corte" | "rasgo"
var rasgo_s := 1.0              # RASGO: +1 right wall, -1 left wall
var gap_x := 0.0                # DESMONTE: centre of the safe gap
var floor_y := 0.0
var left_x := 0.0               # inner faces of the walls
var right_x := 0.0
var top_y := 0.0                # ceiling
var cx := 0.0
var regs: Array = []            # réguas (phase 3): {x0, x1, y, drop_t, body}
var garland_cut := -9.0         # paper-doll garland on the back wall: time it was snipped
# DESMONTE: two loose halves and the screw
var halves := [Vector2.ZERO, Vector2.ZERO]   # tip positions
var screw := Vector2.ZERO
var roam: Array = []            # DESMONTE stuck: the screw's stops (gap, régua, gap, régua...)
var reasm := 1.0                # 0 -> 1 while the loose halves snap back
var _reasm_from := [Vector2.ZERO, Vector2.ZERO]
var _from := Vector2.ZERO
var _from_ang := 0.0
var _from_open := 0.0
var _t := 0.0
var _look := Vector2.ZERO
var _marks: Node2D
var _deco: Node2D
var _bar: Control
var _hit_t := -9.0
var _dead_wait := false
var _pips := []                 # per lost pip: time it broke
var _won_t := 0.0
var _start_t := 0.0
var _quiet := {}                # blob -> seconds standing still
var _alone := {}                # blob -> seconds alone
var _closest := 9999.0          # closest body to the screw in this window (log)
# status banner (bottom): a queue, so messages never overwrite each other
var _calls: Array = []          # waiting: {txt, col, at}
var call_txt := ""
var call_col := SCREW
var call_t := -9.0
# short words that pop up in the world where things happen
var popups: Array = []          # {txt, at, col, t}
var _lock_t := -9.0             # solo: last time TROCA was refused
var _stop := 0                  # hit-stop frames left
var _dbg := OS.get_environment("BOSS_DBG") != ""
var _shove: Array = []          # [blob, dir]: pushed apart the frame after a wave pop


func _ready() -> void:
	z_index = -1                    # behind the bodies and the tiles: stuck blades sink in
	_measure()
	pivot = Vector2(cx, home.y - 220.0)
	screw = pivot
	gap_x = cx
	if OS.get_environment("BOSS_HP") != "":
		# testing only: start the fight further along
		hp = clampi(int(OS.get_environment("BOSS_HP")), 1, MAX_HP)
		stage = phase()
		for i in MAX_HP - hp:
			_pips.append(-9.0)
	_go("intro", 2.4)
	if stage >= 2:
		_drop_regs(true)
	_deco = Deco.new()
	_deco.boss = self
	_deco.z_index = -8              # over the paper backdrop, behind everything else
	_deco.z_as_relative = false
	add_child(_deco)
	_marks = Marks.new()
	_marks.boss = self
	_marks.z_index = 5              # relative: over the bodies
	add_child(_marks)
	var layer := CanvasLayer.new()
	layer.layer = 6
	add_child(layer)
	_bar = Bar.new()
	_bar.boss = self
	layer.add_child(_bar)
	Game.log_event("chefe: A Tesourona chegou (vida %d)" % hp)
	if OS.get_environment("BOSS_BOT") != "":
		# testing only: a scripted team that records a scenario file
		var bot: Node = load("res://scripts/boss_bot.gd").new()
		bot.boss = self
		bot.level = level
		add_child(bot)


func _measure() -> void:
	var g: PackedStringArray = level.grid
	var col := int(home.x / T)
	var row := int(home.y / T)
	floor_y = level.bounds.end.y
	for y in range(row, g.size()):
		if col < g[y].length() and g[y][col] == "#":
			floor_y = y * T
			break
	top_y = 0.0
	for y in range(row, -1, -1):
		if col < g[y].length() and g[y][col] == "#":
			top_y = (y + 1) * T
			break
	var r: String = g[row]
	left_x = 0.0
	right_x = level.bounds.end.x
	for x in range(col, -1, -1):
		if r[x] == "#":
			left_x = (x + 1) * T
			break
	for x in range(col, r.length()):
		if r[x] == "#":
			right_x = x * T
			break
	cx = (left_x + right_x) * 0.5


# --- réguas: two wooden rulers fall by the walls when phase 3 starts ---------

func _one_way(x: float, y: float, w: float) -> StaticBody2D:
	var b := StaticBody2D.new()
	var cs := CollisionShape2D.new()
	var r := RectangleShape2D.new()
	r.size = Vector2(w, 6)
	cs.shape = r
	cs.position = Vector2(x, y + 3)
	cs.one_way_collision = true
	b.add_child(cs)
	level.add_child.call_deferred(b)
	return b


## Far from every phase 3 screw: a lone body on one can hide from the grind
## but never reach the gap's screw. The high blade still cuts it.
func _drop_regs(now := false) -> void:
	if not regs.is_empty():
		return
	for x in [left_x + REG_IN, right_x - REG_IN]:
		regs.append({"x0": x - REG_W * 0.5, "x1": x + REG_W * 0.5, "y": floor_y - REG_H,
			"drop_t": -9.0 if now else _t, "body": null})
		if now:
			regs[-1].body = _one_way(x, floor_y - REG_H, REG_W)
	if not now:
		Sfx.play("tesoura_varal")


func _regs_tick() -> void:
	for r in regs:
		if r.body == null and _t - float(r.drop_t) >= 0.45:
			var x: float = (r.x0 + r.x1) * 0.5
			r.body = _one_way(x, r.y, REG_W)
			var fx := Clump.fx(level)
			fx.shake = maxf(fx.shake, 5.0)
			fx.dust(Vector2(r.x0 + 10.0, floor_y), 6, 120.0, -1.0)
			fx.dust(Vector2(r.x1 - 10.0, floor_y), 6, 120.0, 1.0)
			Sfx.play("tesoura_crava", 1.4)


## How far a régua has fallen in (0 = up at the ceiling, 1 = landed).
func _reg_k(r: Dictionary) -> float:
	return clampf((_t - float(r.drop_t)) / 0.45, 0.0, 1.0)


# --- tuning by room ------------------------------------------------------------

func _tele_mul() -> float:
	return (1.0 + 0.08 * (Balance.room() - 2)) * (1.3 if Game.solo else 1.0)


func _stuck_mul() -> float:
	return (1.0 + 0.15 * (Balance.room() - 2)) * (1.45 if Game.solo else 1.0)


## THE RULE: the screw only feels a body FLYING from a pop (Clump.flying).
## A walk, a lone jump or a group jump never scores, so every hit is a
## throw, and the throw's shape is the choice. Reach of the throws (body
## centre over the floor; a hit needs the screw within HIT_R = 28):
##   2-tower pop: the top goes straight up, 37 -> 130 (3-tower 61 -> 186)
##   2-row {pulo} then {soltar} on the way up: each end flies 50-150 px out
##     and peaks at 115-122 (3-row: 133)
##   2-row {soltar} standing: each end flies out low, 30 px over its start
##   running tower {soltar}: the top keeps the run, up and across
## Every screw sits where at least one tower throw AND one row throw pass, and
## the arena (a torn strip, a régua, the gap) decides which one is handier.

## Phase 1 tent screw: a tower that hops in under it pops straight up, or a
## row standing beside the tent jumps and pops: the near end arcs onto it.
func _corte_h() -> float:
	return 118.0


## Phase 2 screw over the torn floor, 40 px past the edge: a tower runs and
## pops at the edge (the top keeps the run), or a row 60-100 px back from the
## edge jumps and pops (the near end arcs over the strip).
func _rasgo_h() -> float:
	return 126.0


## Phase 3: the loose screw roams. Over the gap: a tower in the gap pops, or a
## row beside it jumps and pops. Beside a régua (REG_STOP_IN inside its inner
## end, low): a row standing on the régua pops (the inner end flies out flat
## into it), or a tower on the floor right under it pops.
func _gap_h() -> float:
	return 118.0


func _reg_h() -> float:
	return 88.0


func phase() -> int:
	return clampi((MAX_HP - hp) / 2, 0, 2)


func vulnerable() -> bool:
	return state == "stuck" or state == "desmonte_stuck"


## The bottom banner, all fight long: [text, colour]. During attacks it says
## how to survive, in the stuck windows how to land the hit for THIS room
## size, and between attacks what the phase is about. The level's static
## hint only shows before she arrives.
func banner() -> Array:
	match state:
		"corte_track", "corte_tele", "corte_dive":
			if phase() >= 1:
				return ["CORTE! SAIAM DA TENDA E PULEM JUNTOS", Look.HAZARD]
			return ["CORTE! SAIAM DE BAIXO DA TENDA", Look.HAZARD]
		"varrida_go", "varrida_tele", "varrida":
			if hi_pass:
				if dupla:
					return ["ALTA E VOLTA BAIXA: DESGRUDEM, DEPOIS PULEM", Look.HAZARD]
				return ["LÂMINA ALTA: DESGRUDEM E FIQUEM NO CHÃO", Look.HAZARD]
			return ["LÂMINA BAIXA: PULEM!", LOW_COL]
		"picote_tele", "picote_lock":
			return ["PICOTE: QUEM ESTIVER SOZINHO É CORTADO. GRUDEM!", Look.HAZARD]
		"rasgo_go", "rasgo_tele", "rasgo_slam":
			return ["ELA VAI RASGAR O CHÃO: SAIAM DA FAIXA", Look.HAZARD]
		"desmonte_go", "desmonte_split", "desmonte_tele", "desmonte", "desmonte_grind":
			return ["SÓ O VÃO E AS RÉGUAS SALVAM: TORRE NO VÃO, FILA NA RÉGUA", Look.HAZARD]
		"stuck":
			return [how_to(), SCREW]
		"desmonte_stuck":
			return [how_to(), SCREW]
		"intro":
			return ["A TESOURONA QUER SEPARAR VOCÊS!", Look.HAZARD]
		"defeat":
			return ["A TESOURONA FOI DESMONTADA!", Look.EXIT]
		"furia":
			return ["FASE %d: %s!" % [stage + 1, PHASE_NAME[stage]], Look.HAZARD]
	# between attacks: what this phase wants from you
	return [PHASE_TIP[stage], Look.INK.lerp(Look.WHITE, 0.75)]


const PHASE_TIP := [
	"SÓ QUEM VOA DE UM SOLTAR ACERTA O PARAFUSO",
	"A ONDA SEPARA QUEM ESTÁ NO CHÃO; O PICOTE CORTA QUEM ESTÁ SOZINHO",
	"ELA SE DESMONTA: TORRE CABE NO VÃO, FILA CABE NA RÉGUA",
]


## How to reach the screw right now. Every window takes a tower throw or a
## row throw (see THE RULE above the heights), in any room size.
func how_to() -> String:
	if state == "desmonte_stuck":
		return "PARAFUSO SOLTO! TORRE EMBAIXO OU FILA NA RÉGUA: SOLTAR!"
	if stuck_kind == "rasgo":
		return "PARAFUSO! TORRE CORRE E SOLTA NA BEIRA, OU FILA: PULO E SOLTAR"
	return "PARAFUSO! TORRE EMBAIXO E SOLTAR, OU FILA AO LADO: PULO E SOLTAR"


## Wind-ups and attacks: TROCA is locked in solo, idle bubbles glow.
func danger() -> bool:
	return state in ["corte_tele", "corte_dive", "varrida_go", "varrida_tele", "varrida",
		"rasgo_go", "rasgo_tele", "rasgo_slam", "picote_tele", "picote_lock",
		"desmonte_split", "desmonte_tele", "desmonte", "desmonte_grind"]


## level.gd asks before a solo TROCA.
func troca_ok() -> bool:
	if danger():
		if _t - _lock_t > 0.25:
			Sfx.play("tesoura_trava")
			for b in level.blobs:
				if is_instance_valid(b) and b.active:
					popup("TROCA TRAVADA!", b.global_position + Vector2(0, -40), Look.HAZARD)
			Game.log_event("chefe: troca travada")
		_lock_t = _t
		return false
	return true


func _go(s: String, d: float) -> void:
	state = s
	st = 0.0
	dur = d
	_from = pivot
	_from_ang = ang
	_from_open = open


## Bottom banner: queued, each message stays up at least a moment.
func _call(txt: String, col: Color, delay := 0.0) -> void:
	_calls.append({"txt": txt, "col": col, "at": _t + delay})


func _calls_tick() -> void:
	if _calls.is_empty():
		return
	var shown := _t - call_t
	var c: Dictionary = _calls[0]
	if _t < c.at:
		return
	if call_txt != "" and shown < 1.1:
		return
	_calls.pop_front()
	call_txt = c.txt
	call_col = c.col
	call_t = _t


## A short word in the world (PLIM!, SEPAROU!...).
func popup(txt: String, at: Vector2, col: Color) -> void:
	popups.append({"txt": txt, "at": at, "col": col, "t": _t})


# --- who can be cut, who can hit -----------------------------------------------

func _in_active(c) -> bool:
	if not (c is Clump):
		return false
	for m in c.members:
		if m.active:
			return true
	return false


## Coop: everyone. Solo: the clump of the character you control, plus any
## body flying from a pop (only your clump can pop, so it is one you threw).
## Idle bodies sit in a bubble, and TROCA is locked while an attack is coming.
## The same bodies are the only ones that can hit the screw.
func _hurtable() -> Array:
	var out := []
	for b in level.blobs:
		if not is_instance_valid(b) or not b.is_inside_tree():
			continue
		if Game.solo and not _in_active(b.get_parent()) and not _thrown(b):
			continue
		out.append(b)
	return out


## Solo: a body launched by a pop, until it lands.
func _thrown(b) -> bool:
	var c = b.get_parent()
	return c is Clump and c.flying


## Where a body really is: its cell in the clump, not the visual squash and
## sink (those follow the render rate, the fight must not).
func _pos(b) -> Vector2:
	var c = b.get_parent()
	if c is Clump:
		return c.rest_pos(b)
	return b.global_position


func _body(b) -> Rect2:
	return Rect2(_pos(b) - Vector2(10, 10), Vector2(20, 22))


func _cut(r: Rect2, why: String) -> bool:
	for b in _hurtable():
		if _body(b).intersects(r):
			Clump.fx(level).goo(b.global_position, b.color, 10, 220.0)
			Sfx.play("tesoura_corte", 1.2)
			Game.log_event("chefe: cortou J%d em %d,%d%s" % [b.idx + 1, int(_pos(b).x), int(floor_y - _pos(b).y),
				" (passou a %d px do parafuso)" % int(_closest) if vulnerable() else ""])
			level._die(why)
			return true
	return false


## Bodies the PICOTE goes for: hurtable and alone in their clump.
func _lone_bodies() -> Array:
	var out := []
	for b in _hurtable():
		var c = b.get_parent()
		if c is Clump and c.members.size() == 1:
			out.append(b)
	return out


## PICOTE snip: a column at each locked mark; only a body still alone in it
## is cut (one that stuck to someone in time is safe, even standing there).
func _cut_lone() -> bool:
	for b in _lone_bodies():
		for x in _picks:
			var r := Rect2(float(x) - PICOTE_W * 0.5, top_y, PICOTE_W, floor_y - top_y)
			if _body(b).intersects(r):
				return _cut(_body(b), "tesoura: picote")
	return false


func _live_clumps() -> Array:
	var out := []
	for c in level.clumps:
		if is_instance_valid(c) and not c.is_queued_for_deletion() and not c.members.is_empty():
			out.append(c)
	return out


## CORTE goes for whoever has been standing still or alone the longest, so
## nobody can park somewhere and wait. Solo: the clump you control.
func _target_clump():
	var best = null
	var bs := -1.0
	for c in _live_clumps():
		var s := 0.0
		if Game.solo:
			if not _in_active(c):
				continue
			s = 99.0
		else:
			for m in c.members:
				s = maxf(s, float(_quiet.get(m, 0.0)) + 1.5 * float(_alone.get(m, 0.0)))
			s += 0.01 * c.members.size()       # ties: the bigger clump
		if s > bs:
			best = c
			bs = s
	return best


func _target() -> Vector2:
	var c = _target_clump()
	if c == null:
		return Vector2(cx, floor_y)
	return c.centroid()


## Where the team is (solo: the body you control).
func _team_x() -> float:
	if Game.solo:
		return _target().x
	var s := 0.0
	var n := 0
	for b in level.blobs:
		if is_instance_valid(b) and b.is_inside_tree():
			s += _pos(b).x
			n += 1
	return s / n if n > 0 else cx


func _track_idle(dt: float) -> void:
	for c in _live_clumps():
		var moving: bool = c.velocity.length() > 30.0
		for m in c.members:
			_quiet[m] = 0.0 if moving else float(_quiet.get(m, 0.0)) + dt
			_alone[m] = float(_alone.get(m, 0.0)) + dt if c.members.size() == 1 else 0.0


## On the main floor (not up on a régua or a varal).
func _on_ground(c: Clump) -> bool:
	if not c.is_on_floor():
		return false
	var low := -INF
	for m in c.members:
		low = maxf(low, _pos(m).y)
	return low > floor_y - 20.0


# --- per frame -----------------------------------------------------------------

func _physics_process(dt: float) -> void:
	if Net.puppet:   # online hook: on a client the state comes from the host (scripts/net_state.gd boss_apply)
		return
	_t += dt
	_calls_tick()
	popups = popups.filter(func(p): return _t - p.t < 1.0)
	if _stop > 0:
		# hit-stop: everything holds still for a few frames
		_stop -= 1
		if _stop == 0 and level._flash <= 0.0:
			level.frozen = false
		queue_redraw()
		_marks.queue_redraw()
		return
	flash = move_toward(flash, 0.0, dt * 3.0)
	red = move_toward(red, 0.0, dt * 4.0)
	shake = move_toward(shake, 0.0, dt * 10.0)
	heat = move_toward(heat, stage * 0.5, dt * 0.8)
	_regs_tick()
	# the wave's pop has happened (the level pops first): push the freed
	# bodies away from the stab, so even a tower lands apart
	for sv in _shove:
		var bb = sv[0]
		if is_instance_valid(bb) and bb.get_parent() is Clump and bb.get_parent().members.size() == 1:
			var cc: Clump = bb.get_parent()
			cc.velocity.x += sv[1] * (240.0 if not cc.is_on_floor() else 120.0)
	_shove.clear()
	var tg := _target()
	_look = _look.lerp((tg - pivot).limit_length(1.0), clampf(dt * 8.0, 0, 1))
	queue_redraw()
	_marks.queue_redraw()
	if level._flash > 0.0:
		# someone was cut: wait for the respawn
		if not _dead_wait:
			_dead_wait = true
			Game.log_event("chefe: espera o time voltar")
		return
	if _dead_wait:
		_dead_wait = false
		seq_i = 0
		_quiet.clear()
		_alone.clear()
		_reassemble_now()
		# the step starts over; the screws she lost stay lost
		_calls.clear()
		_call("DE NOVO! ELA AINDA TEM %d PARAFUSO%s" % [hp, "" if hp == 1 else "S"], Look.HAZARD, 0.3)
		Game.log_event("chefe: o time voltou, fase %d recomeça (vida %d)" % [phase() + 1, hp])
		_go("return", 0.9)
	if level._done and state != "defeat":
		return
	if state != "defeat" and level.frozen:
		return
	_track_idle(dt)
	if _dbg and Game.frame % 10 == 0:
		var ps := []
		for b in level.blobs:
			if is_instance_valid(b):
				ps.append("J%d:%d,%d" % [b.idx + 1, int(_pos(b).x), int(floor_y - _pos(b).y)])
		Game.log_event("dbg pos %s %s" % [state, " ".join(ps)])
	st += dt
	var k := clampf(st / maxf(dur, 0.001), 0.0, 1.0)
	match state:
		"intro":
			pivot = Vector2(cx, lerpf(home.y - 220.0, home.y, _ease_out(minf(st / 1.2, 1.0))))
			open = 0.12 + 0.35 * absf(sin(st * 9.0)) * clampf((st - 1.0) * 2.0, 0.0, 1.0)
			if st > 1.15 and st - dt <= 1.15:
				Sfx.play("tesoura_ri")
				shake = 4.0
				Clump.fx(level).shake = 5.0
				_call("A TESOURONA QUER SEPARAR VOCÊS!", Look.HAZARD)
			if k >= 1.0:
				_start_t = _t
				_next()
		"return":
			pivot = _from.lerp(Vector2(cx, home.y + REST_DROP), _ease_out(k))
			ang = lerp_angle(_from_ang, PI * 0.5, k)
			open = lerpf(open, 0.12, 0.2)
			if k >= 1.0:
				_go("rest", 1.2 * _tele_mul())
		"rest":
			_hover(dt, tg.x)
			if k >= 1.0:
				_next()
		# --- CORTE -----------------------------------------------------------
		"corte_track":
			_hover(dt * 2.5, tg.x)
			if k >= 1.0:
				# by a wall the far blade sinks into it (drawn behind the tiles):
				# the tent stays centred on the target, so the way out is never
				# longer than half a tent
				target_x = clampf(tg.x, left_x + T, right_x - T)
				_go("corte_tele", TELE_CORTE[phase()] * _tele_mul())
				Sfx.play("tesoura_arma")
				Game.log_event("chefe: corte mira x=%d (alvo em x=%d)" % [int(target_x), int(tg.x)])
		"corte_tele":
			pivot.x = lerpf(pivot.x, target_x, clampf(dt * 14.0, 0, 1))
			# winds up from her resting height: the face stays clear of the HUD
			pivot.y = home.y + REST_DROP - 20.0 * _ease_out(k)
			open = lerpf(0.12, 0.85, _ease_out(k))
			shake = 1.0 + 3.0 * k
			red = maxf(red, 0.5 + 0.5 * absf(sin(st * 14.0)))
			if k >= 1.0:
				pivot.x = target_x
				_go("corte_dive", 0.17)
				Sfx.play("tesoura_corte")
		"corte_dive":
			var sy: float = floor_y - _corte_h()
			pivot.y = lerpf(_from.y, sy, k * k)
			open = lerpf(0.85, _stuck_open(), k)
			if _cut(_corte_zone(pivot.y), "tesoura: corte"):
				return
			if k >= 1.0:
				pivot.y = sy
				_impact()
		"corte_pull":
			# phase 2+: the stab is not a weak moment, she pulls right out
			shake = 1.5
			if k >= 1.0:
				_go("rise", 0.45)
		"stuck":
			_check_hit(pivot)
			if stuck_kind == "rasgo" and state == "stuck" and _cut(_strip(), "tesoura: rasgo"):
				return
			shake = 2.5 if st > dur - 0.6 else 0.0
			if k >= 1.0 and state == "stuck":
				Game.log_event("chefe: soltou sem levar (mais perto: %d px)" % int(_closest))
				_call("ESCAPOU! FIQUEM ESPERTOS...", Look.INK.lerp(Look.WHITE, 0.6))
				_go("rise", 0.45)
		"rise":
			pivot = _from.lerp(Vector2(clampf(_from.x, left_x + T * 3, right_x - T * 3), home.y + REST_DROP), _ease_out(k))
			ang = lerp_angle(_from_ang, PI * 0.5, _ease_out(k))
			open = lerpf(open, 0.12, 0.2)
			if k >= 1.0:
				_go("rest", REST_T[phase()] * _tele_mul())
		# --- PICOTE ----------------------------------------------------------
		"picote_tele":
			# she hangs back and snips the air: a mark follows everyone alone
			pivot = pivot.lerp(Vector2(cx, home.y + REST_DROP - 10.0), clampf(dt * 5.0, 0, 1))
			ang = lerp_angle(ang, PI * 0.5, clampf(dt * 8.0, 0, 1))
			open = 0.08 + 0.3 * absf(sin(st * 16.0))
			shake = 1.0 + 1.5 * k
			if fmod(st, 0.32) < dt:
				Sfx.play("tesoura_picota", 1.3 + 0.5 * k, -8.0)
			if k >= 1.0:
				_picks.clear()
				for b in _lone_bodies():
					_picks.append(_pos(b).x)
				_go("picote_lock", PICOTE_LOCK)
				Sfx.play("tesoura_trava", 1.9)
				Game.log_event("chefe: picote travou em %d sozinho(s), time em %s" % [_picks.size(), _team_str()])
		"picote_lock":
			open = lerpf(open, 0.9, clampf(dt * 12.0, 0, 1))
			red = 1.0
			if k >= 1.0:
				open = 0.05
				var fx := Clump.fx(level)
				for x in _picks:
					fx.dust(Vector2(x, floor_y), 6, 140.0, 0.0)
					fx.ring(Vector2(x, floor_y - 30.0), Color(Look.HAZARD, 0.8), 26.0, 4.0, 0.2)
				Sfx.play("tesoura_picota", 1.0)
				if _picks.is_empty():
					Sfx.play("tesoura_trava", 0.8)
					for c in _live_clumps():
						if not Game.solo or _in_active(c):
							popup("GRUDADOS!", c.centroid() + Vector2(0, -44), Look.EXIT)
					Game.log_event("chefe: picote não achou ninguém sozinho")
				else:
					fx.shake = 4.0
					if _cut_lone():
						return
					Game.log_event("chefe: picote errou (todos grudaram a tempo)")
				_go("rise", 0.45)
		# --- VARRIDA ---------------------------------------------------------
		"varrida_go":
			var wall := left_x if sweep_dir > 0.0 else right_x
			# far enough from the wall that the handle loop (an eye) never sinks into it
			var want := Vector2(wall + sweep_dir * (HANDLE + 24.0), floor_y - _sweep_y())
			if _dupla_back():
				# DUPLA's return: the blade comes out of the wall, tip first
				want.x = wall - sweep_dir * (BLADE - 12.0)
			pivot = _from.lerp(want, _ease_in_out(k))
			ang = lerp_angle(_from_ang, 0.0 if sweep_dir > 0.0 else PI, _ease_in_out(k))
			open = 0.15
			if k >= 1.0:
				var tl: float = TELE_SWEEP[phase()] * _tele_mul() * (0.8 if _dupla_back() else 1.0)
				_go("varrida_tele", tl)
				Sfx.play("tesoura_arma", 0.85 if not hi_pass else 1.15)
				Game.log_event("chefe: varrida %s %s, time em %s" % [("alta" if hi_pass else "baixa") + (" (dupla)" if dupla else ""), "para a direita" if sweep_dir > 0.0 else "para a esquerda", _team_str()])
		"varrida_tele":
			open = 0.04 + 0.22 * absf(sin(st * 16.0))
			shake = 1.0 + 2.0 * k
			red = maxf(red, 0.5 + 0.5 * absf(sin(st * 14.0)))
			if k >= 1.0:
				_go("varrida", 9.0)
				Sfx.play("tesoura_varre", 1.25 if hi_pass else 0.9)
				Game.log_event("chefe: varrida já (x=%d), time em %s" % [int(pivot.x), _team_str()])
		"varrida":
			pivot.x += sweep_dir * SWEEP_V[phase()] * dt
			open = 0.02 + 0.07 * absf(sin(st * 30.0))
			var tipx := pivot.x + sweep_dir * BLADE
			var band: Array = SWEEP_HI if hi_pass else SWEEP_LO
			# the blade (and its heel); as it sets off, the corner behind it by
			# the wall is swept too: nothing hides behind the handle
			var backx := pivot.x - sweep_dir * 14.0
			if st < 0.12:
				backx = left_x if sweep_dir > 0.0 else right_x
			var r := Rect2(minf(backx, tipx), floor_y - band[1], absf(tipx - backx), band[1] - band[0])
			if int(st * 60.0) % 3 == 0:
				Clump.fx(level).dust(Vector2(tipx, floor_y - (band[0] + band[1]) * 0.5), 2, 90.0, -sweep_dir)
			if _cut(r, "tesoura: varrida %s" % ("alta" if hi_pass else "baixa")):
				return
			if (sweep_dir > 0.0 and tipx >= right_x) or (sweep_dir < 0.0 and tipx <= left_x):
				Sfx.play("tesoura_crava", 1.3)
				Clump.fx(level).shake = 4.0
				Game.log_event("chefe: varrida acabou")
				if dupla and hi_pass:
					# straight back low, from the wall it just hit
					hi_pass = false
					sweep_dir = -sweep_dir
					_go("varrida_go", 0.35)
				else:
					hi_pass = false
					dupla = false
					_go("rise", 0.5)
		# --- RASGO -----------------------------------------------------------
		"rasgo_go":
			var wall := right_x if rasgo_s > 0.0 else left_x
			var want := Vector2(wall - rasgo_s * (STRIP_W + 40.0), home.y - 10.0)
			pivot = _from.lerp(want, _ease_in_out(k))
			ang = lerp_angle(_from_ang, PI * 0.5 + rasgo_s * 0.5, k)
			open = lerpf(_from_open, 0.6, k)
			if k >= 1.0:
				_go("rasgo_tele", 1.3 * _tele_mul())
				Sfx.play("tesoura_arma", 0.75)
				Game.log_event("chefe: rasgo na parede %s, time em %s" % ["direita" if rasgo_s > 0.0 else "esquerda", _team_str()])
		"rasgo_tele":
			shake = 1.0 + 3.0 * k
			open = 0.6 + 0.2 * absf(sin(st * 12.0))
			red = maxf(red, 0.5 + 0.5 * absf(sin(st * 14.0)))
			if k >= 1.0:
				_go("rasgo_slam", 0.22)
				Sfx.play("tesoura_rasga")
		"rasgo_slam":
			var pose := _rasgo_pose()
			pivot = _from.lerp(pose[0], k * k)
			ang = lerp_angle(_from_ang, pose[1], k)
			open = lerpf(_from_open, pose[2], k)
			if k > 0.5 and _cut(_strip(), "tesoura: rasgo"):
				return
			if k >= 1.0:
				pivot = pose[0]
				ang = pose[1]
				open = pose[2]
				var fx := Clump.fx(level)
				fx.shake = 8.0
				var wall := right_x if rasgo_s > 0.0 else left_x
				for i in 5:
					fx.dust(Vector2(lerpf(wall, wall - rasgo_s * STRIP_W, i / 4.0), floor_y), 4, 140.0, -rasgo_s)
				fx.ring(Vector2(wall - rasgo_s * STRIP_W, floor_y - 4.0), Color(Look.WHITE, 0.9), 30.0, 5.0, 0.2)
				Sfx.play("tesoura_crava")
				stuck_kind = "rasgo"
				_stuck()
		# --- DESMONTE --------------------------------------------------------
		"desmonte_go":
			pivot = _from.lerp(Vector2(gap_x, home.y), _ease_in_out(k))
			ang = lerp_angle(_from_ang, PI * 0.5, k)
			open = 0.12 + 0.6 * k
			shake = 2.0 * k
			if k >= 1.0:
				halves = [pivot + Vector2.from_angle(ang + open) * BLADE, pivot + Vector2.from_angle(ang - open) * BLADE]
				screw = pivot
				_go("desmonte_split", 0.7)
				Sfx.play("tesoura_desmonta")
				Game.log_event("chefe: desmonte, vão em x=%d, time em %s" % [int(gap_x), _team_str()])
		"desmonte_split":
			var e := _ease_in_out(k)
			halves[0] = halves[0].lerp(_half_start(0), e)
			halves[1] = halves[1].lerp(_half_start(1), e)
			screw = screw.lerp(Vector2(gap_x, home.y + 60.0), e)
			if k >= 1.0:
				halves[0] = _half_start(0)
				halves[1] = _half_start(1)
				_go("desmonte_tele", 1.5 * _tele_mul())
				Sfx.play("tesoura_arma", 0.7)
		"desmonte_tele":
			shake = 1.0 + 2.5 * k
			red = maxf(red, 0.5 + 0.5 * absf(sin(st * 14.0)))
			screw = screw.lerp(Vector2(gap_x, floor_y - _gap_h()), clampf(dt * 3.0, 0, 1))
			if k >= 1.0:
				_go("desmonte", 9.0)
				Sfx.play("tesoura_varre", 0.8)
				Game.log_event("chefe: lâminas fechando, time em %s" % _team_str())
		"desmonte", "desmonte_grind":
			var v := 430.0 * dt
			var stop0 := gap_x - GAP * 0.5
			var stop1 := gap_x + GAP * 0.5
			halves[0].x = minf(halves[0].x + v, stop0)
			halves[1].x = maxf(halves[1].x - v, stop1)
			screw = screw.lerp(Vector2(gap_x, floor_y - _gap_h()), clampf(dt * 4.0, 0, 1))
			if _cut(_close_zone(0), "tesoura: desmonte") or _cut(_close_zone(1), "tesoura: desmonte"):
				return
			if state == "desmonte":
				if halves[0].x >= stop0 and halves[1].x <= stop1:
					Sfx.play("tesoura_crava")
					Clump.fx(level).shake = 6.0
					Clump.fx(level).ring(Vector2(gap_x, floor_y - 8.0), Color(Look.WHITE, 0.9), 40.0, 5.0, 0.2)
					_go("desmonte_grind", 0.55)
			else:
				# the halves grind on the floor a moment: a jump cannot wait it out
				shake = 2.0
				if int(st * 60.0) % 2 == 0:
					Clump.fx(level).dust(Vector2(stop0, floor_y - 6.0), 2, 120.0, -1.0)
					Clump.fx(level).dust(Vector2(stop1, floor_y - 6.0), 2, 120.0, 1.0)
				if k >= 1.0:
					_closest = 9999.0
					_make_roam()
					_go("desmonte_stuck", STUCK_T[phase()] * _stuck_mul())
					_call("O PARAFUSO SOLTOU! ELE PARA NO VÃO E DO LADO DAS RÉGUAS", SCREW)
					Sfx.play("tesoura_desmonta", 1.3)
					Game.log_event("chefe: desmonte fechou, parafuso solto em x=%d, altura %d (vão) / %d (régua), roteiro %s (%.1fs)" % [int(gap_x), int(_gap_h()), int(_reg_h()), _roam_str(), dur])
					Game.log_event("chefe: time em %s" % _team_str())
		"desmonte_stuck":
			var was := _roam_i(st - dt)
			screw = _roam_at(st)
			if _roam_i(st) != was and int(_roam_i(st)) % 2 == 0:
				Sfx.play("tesoura_trava", 1.6)
			# the halves slide back to the walls: the floor is free while she is loose
			var e2 := clampf(dt * 5.0, 0, 1)
			halves[0] = halves[0].lerp(_half_start(0), e2)
			halves[1] = halves[1].lerp(_half_start(1), e2)
			_check_hit(screw)
			shake = 2.5 if st > dur - 0.6 else 0.0
			if k >= 1.0 and state == "desmonte_stuck":
				Game.log_event("chefe: se montou de novo (mais perto: %d px)" % int(_closest))
				_call("ESCAPOU! ELA SE MONTOU DE NOVO.", Look.INK.lerp(Look.WHITE, 0.6))
				Sfx.play("tesoura_volta")
				_go("desmonte_back", 0.7)
		"desmonte_back":
			var e := _ease_in_out(k)
			var to := Vector2(cx, home.y)
			screw = screw.lerp(to, e)
			halves[0] = halves[0].lerp(to + Vector2.from_angle(PI * 0.5 + 0.12) * BLADE, e)
			halves[1] = halves[1].lerp(to + Vector2.from_angle(PI * 0.5 - 0.12) * BLADE, e)
			if k >= 1.0:
				pivot = to
				ang = PI * 0.5
				open = 0.12
				Sfx.play("tesoura_corte", 0.7)
				_go("rest", REST_T[phase()] * _tele_mul())
		# --- hit / phase change / defeat --------------------------------------
		"stun":
			reasm = minf(1.0, reasm + dt / 0.45)
			spin += dt * 9.0 * (1.0 - k)
			ang = PI * 0.5 + sin(spin) * 0.6 * (1.0 - k)
			pivot = _from.lerp(Vector2(cx, home.y + REST_DROP), _ease_out(k))
			open = 0.5 * absf(sin(st * 5.0)) * (1.0 - k)
			if k >= 1.0:
				ang = PI * 0.5
				seq_i = 0
				if phase() != stage:
					stage = phase()
					_go("furia", 2.4 if stage >= 2 else 1.6)
					Sfx.play("tesoura_furia", 1.0 + 0.1 * stage)
					Game.log_event("chefe: fúria, fase %d" % (stage + 1))
					_call("FASE %d: %s!" % [stage + 1, PHASE_NAME[stage]], Look.HAZARD)
				else:
					Sfx.play("tesoura_ri", 1.1)
					_call("FALTAM %d PARAFUSOS" % hp if hp > 1 else "SÓ MAIS UM PARAFUSO!", Look.EXIT)
					_go("rest", 0.8 * _tele_mul())
		"furia":
			# rises, snips furiously, glows hotter: the next phase is meaner
			var fx_x := cx
			pivot = pivot.lerp(Vector2(fx_x, home.y + REST_DROP * 0.6), clampf(dt * 6.0, 0, 1))
			open = 0.1 + 0.55 * absf(sin(st * 22.0))
			ang = PI * 0.5 + sin(st * 11.0) * 0.12
			red = maxf(red, 0.6 * absf(sin(st * 10.0)))
			shake = 3.0
			if int(st * 60.0) % 5 == 0:
				Clump.fx(level).goo(pivot + Vector2.from_angle(ang) * BLADE * 0.8, Look.EXIT, 2, 220.0)
			if st - dt < 0.75 and st >= 0.75:
				Clump.fx(level).shake = 7.0
				for i in 2:
					Clump.fx(level).ring(pivot, Color(Look.HAZARD, 0.8), 80.0 + 40.0 * i, 6.0, 0.1 * i)
			if stage >= 2 and st - dt < 0.75 and st >= 0.75:
				# snips the paper-doll garland in two...
				garland_cut = _t
				Sfx.play("tesoura_varal")
				popup("SEPAROU OS BONEQUINHOS!", Vector2(cx, top_y + 70.0), Look.HAZARD)
			if stage >= 2 and st >= 1.3 and regs.is_empty():
				# ...and the rulers fall off her mat, by the walls
				_drop_regs()
				Game.log_event("chefe: réguas caíram")
				for r in regs:
					popup("RÉGUA!", Vector2((r.x0 + r.x1) * 0.5, floor_y - REG_H - 40.0), WOOD)
			if k >= 1.0:
				ang = PI * 0.5
				seq_i = 0
				_go("rest", 0.5 * _tele_mul())
		"defeat":
			shake = 6.0 * (1.0 - k)
			if st > 0.9:
				# falls apart: blades drop, the screw pops off
				var f := st - 0.9
				halves[0] += Vector2(-150.0, -420.0 + 900.0 * f) * dt
				halves[1] += Vector2(150.0, -420.0 + 900.0 * f) * dt
				screw += Vector2(0.0, -520.0 + 900.0 * f) * dt
				spin += dt * 7.0
			if st - dt < 0.9 and st >= 0.9:
				halves = [pivot + Vector2.from_angle(ang + open) * BLADE, pivot + Vector2.from_angle(ang - open) * BLADE]
				screw = pivot
				Sfx.play("tesoura_cai")
				Clump.fx(level).shake = 10.0
				for i in 3:
					Clump.fx(level).ring(pivot, Color(Look.EXIT, 0.9), 60.0 + 30.0 * i, 6.0, 0.1 * i)
				Clump.fx(level).goo(pivot, SCREW, 24, 320.0)
			if k >= 1.0 and not level._done:
				Game.log_event("chefe: derrotada! (%.0f s de luta)" % (_t - _start_t))
				_won_t = _t
				Sfx.play("tesoura_fim")
				level._win()


func _next() -> void:
	var seq: Array = SEQ[clampi(MAX_HP - hp, 0, SEQ.size() - 1)]
	var a: String = seq[seq_i % seq.size()]
	seq_i += 1
	match a:
		"corte":
			_go("corte_track", 0.45)
		"varrida", "alta", "dupla":
			# comes from the far side, so the team sees it crossing at them.
			# DUPLA: the high pass first (unstick), then straight back low
			# from the wall (jump): never a low pass that leaves a tower no
			# time to come apart before a high one
			hi_pass = a == "alta" or a == "dupla"
			dupla = a == "dupla"
			sweep_dir = 1.0 if _team_x() > cx else -1.0
			_go("varrida_go", 0.7)
			if dupla:
				_call("ALTA E VOLTA BAIXA!", Look.HAZARD)
			elif hi_pass:
				_call("LÂMINA ALTA: TORRE NÃO PASSA!", Look.HAZARD)
		"picote":
			# whoever is alone gets snipped: everyone sticks to someone
			_picks.clear()
			_go("picote_tele", PICOTE_T * _tele_mul())
			Sfx.play("tesoura_arma", 1.35)
			_call("PICOTE! GRUDEM EM ALGUÉM!", Look.HAZARD)
			Game.log_event("chefe: picote mira, time em %s" % _team_str())
		"rasgo":
			# tears the floor by the wall the team is at: get off the strip
			rasgo_s = 1.0 if _team_x() > cx else -1.0
			_go("rasgo_go", 0.7)
			_call("ELA VAI RASGAR O CHÃO!", Look.HAZARD)
		"desmonte":
			# the first time in the middle; the last time on the side the team is NOT
			gap_x = cx
			if hp <= 1:
				gap_x = cx + (-60.0 if _team_x() > cx else 60.0)
			_go("desmonte_go", 0.6)
			_call("SÓ CABE UM DE LARGURA NO VÃO!", Look.HAZARD, 0.4)


func _hover(dt: float, tx: float) -> void:
	tx = clampf(tx, left_x + T * 3.0, right_x - T * 3.0)
	pivot.x = move_toward(pivot.x, tx, dt * 140.0)
	# rests a little lower than home so her face clears the top HUD bar
	pivot.y = lerpf(pivot.y, home.y + REST_DROP + sin(_t * 2.2) * 5.0, clampf(dt * 4.0, 0, 1))
	ang = lerp_angle(ang, PI * 0.5 + sin(_t * 1.7) * 0.06, clampf(dt * 6.0, 0, 1))
	open = lerpf(open, 0.12 + 0.06 * sin(_t * 3.0), clampf(dt * 6.0, 0, 1))


## DUPLA's second pass (low, back from the wall).
func _dupla_back() -> bool:
	return dupla and not hi_pass


func _sweep_y() -> float:
	return (SWEEP_HI[0] + SWEEP_HI[1]) * 0.5 if hi_pass else 10.0


## CORTE stuck pose: the blades stand open like a tent, tips in the floor.
func _stuck_open() -> float:
	return acos(clampf(minf(_corte_h() + 10.0, BLADE - 8.0) / BLADE, 0.0, 1.0))


func _spread() -> float:
	return BLADE * sin(_stuck_open())


## Under the tent: everything between the blade tips, below the screw.
func _corte_zone(top: float) -> Rect2:
	var hw := maxf(_spread(), 56.0) + 10.0
	return Rect2(target_x - hw, top, hw * 2.0, floor_y - top)


## RASGO pose: [pivot, ang, open]. One blade down to the far end of the torn
## strip, the other up into the wall.
func _rasgo_pose() -> Array:
	var wall := right_x if rasgo_s > 0.0 else left_x
	var p := Vector2(wall - rasgo_s * RASGO_D, floor_y - _rasgo_h())
	var a_floor := (Vector2(wall - rasgo_s * STRIP_W, floor_y + 4.0) - p).angle()
	var a_wall := (Vector2(wall + rasgo_s * 10.0, p.y - 140.0) - p).angle()
	var mid := lerp_angle(a_floor, a_wall, 0.5)
	var half := absf(angle_difference(a_floor, a_wall)) * 0.5
	# _half() draws blade 0 at ang+open and blade 1 at ang-open
	if absf(angle_difference(mid + half, a_floor)) < 0.01:
		return [p, mid, half]
	return [p, mid, -half]


## RASGO: the torn floor by the wall (deadly while the blade lies in it).
func _strip() -> Rect2:
	var wall := right_x if rasgo_s > 0.0 else left_x
	var x0 := minf(wall, wall - rasgo_s * STRIP_W)
	# the deadly part starts a few px inside the drawn edge: jumping off the
	# very edge is never a death
	var r := Rect2(x0, floor_y - 6.0, STRIP_W, 10.0)
	return r.grow_individual(-4.0, 0.0, 0.0, 0.0) if rasgo_s > 0.0 else r.grow_individual(0.0, 0.0, -4.0, 0.0)


func _half_start(i: int) -> Vector2:
	if i == 0:
		return Vector2(minf(left_x + BLADE + 66.0, gap_x - GAP * 0.5), floor_y - 13.0)
	return Vector2(maxf(right_x - BLADE - 66.0, gap_x + GAP * 0.5), floor_y - 13.0)


## DESMONTE stuck: the screw's stops: over the gap (a tower there pops, a
## row beside it jumps and pops) and low beside each régua (a row standing on
## the régua pops flat into it, a tower under it pops). It starts at the stop
## nearest the team, so the shape you survived in is the one that hits first.
func _make_roam() -> void:
	var gp := Vector2(gap_x, floor_y - _gap_h())
	var rl := Vector2(left_x + REG_IN + REG_W * 0.5 + REG_STOP_IN, floor_y - _reg_h())
	var rr := Vector2(right_x - REG_IN - REG_W * 0.5 - REG_STOP_IN, floor_y - _reg_h())
	var tx := _team_x()
	var near := rl if tx < cx else rr
	var far := rr if near == rl else rl
	if absf(tx - gp.x) <= absf(tx - near.x):
		roam = [gp, near, gp, far, gp, near, gp, far]
	else:
		roam = [near, gp, far, gp, near, gp, far, gp]


func _roam_i(t: float) -> float:
	# integer part: the stop it rests at / leaves; fraction: glide progress
	var seg := ROAM_DWELL + ROAM_MOVE
	var i := floori(maxf(t, 0.0) / seg)
	var u := maxf(t, 0.0) - i * seg
	if u < ROAM_DWELL:
		return float(i)
	return i + _ease_in_out((u - ROAM_DWELL) / ROAM_MOVE)


func _roam_at(t: float) -> Vector2:
	if roam.is_empty():
		return Vector2(gap_x, floor_y - _gap_h())
	var f := _roam_i(t)
	var i := mini(int(f), roam.size() - 1)
	var j := mini(i + 1, roam.size() - 1)
	var p: Vector2 = (roam[i] as Vector2).lerp(roam[j], f - int(f))
	# a little wobble so it reads as loose (a couple of px: the heights are tuned)
	return p + Vector2(0, 2.0 * sin(_t * 7.0))


func _roam_str() -> String:
	var out := []
	for i in mini(roam.size(), 4):
		var p: Vector2 = roam[i]
		out.append("%d" % int(p.x))
	return ">".join(out)


## DESMONTE: the régua a stop hangs beside (or null for the gap stop).
func _reg_beside(sp: Vector2):
	if absf(sp.y - (floor_y - _reg_h())) > 4.0:
		return null
	var best = null
	var bd := INF
	for r in regs:
		var d := absf((r.x0 + r.x1) * 0.5 - sp.x)
		if d < bd:
			bd = d
			best = r
	return best


func _close_zone(i: int) -> Rect2:
	if i == 0:
		return Rect2(left_x, floor_y - CLOSE_H, halves[0].x - left_x, CLOSE_H)
	return Rect2(halves[1].x, floor_y - CLOSE_H, right_x - halves[1].x, CLOSE_H)


func _impact() -> void:
	var fx := Clump.fx(level)
	fx.shake = 7.0
	var hw := _spread()
	for sx in [-1.0, 1.0]:
		var tip := Vector2(target_x + sx * hw, floor_y)
		fx.punch(tip, 0.03, 0.05)
		fx.dust(tip, 10, 160.0, sx)
	fx.ring(Vector2(target_x, floor_y - 4.0), Color(Look.WHITE, 0.9), hw, 5.0, 0.2)
	Sfx.play("tesoura_crava")
	if phase() == 0:
		stuck_kind = "corte"
		_stuck()
		return
	# phase 2+: the stab sends a shockwave along the floor that pops apart
	# every clump standing on it; a clump in the air or up on a régua stays stuck
	Sfx.play("tesoura_separa")
	for i in 3:
		fx.ring(Vector2(target_x, floor_y - 6.0), Color(LOOP, 0.75 - 0.2 * i), 120.0 + 150.0 * i, 5.0, 0.1 + 0.1 * i)
	var split := 0
	for c in _live_clumps():
		if Game.solo and not _in_active(c):
			continue
		if c.members.size() >= 2 and _on_ground(c):
			level.request_pop(c)
			split += 1
			var side := signf(c.centroid().x - target_x)
			if side == 0.0:
				side = 1.0
			for m in c.members:
				_shove.append([m, side])
			popup("SEPAROU!", c.centroid() + Vector2(0, -40), LOOP)
	Game.log_event("chefe: onda separou %d grupo(s), time em %s" % [split, _team_str()])
	_go("corte_pull", 0.5)


func _stuck() -> void:
	_closest = 9999.0
	_go("stuck", STUCK_T[phase()] * _stuck_mul())
	_call("CRAVOU! SÓ QUEM VOA ACERTA O PARAFUSO!", SCREW)
	Game.log_event("chefe: cravou (%s) parafuso em x=%d altura %d (%.1fs)" % [stuck_kind, int(pivot.x), int(floor_y - pivot.y), dur])
	Game.log_event("chefe: time em %s" % _team_str())


func _team_str() -> String:
	var parts := []
	for c in _live_clumps():
		parts.append("%d@%d%s" % [c.members.size(), int(c.centroid().x), "" if c.is_on_floor() else "^"])
	return " ".join(parts)


## Only a body flying from a pop scores (see THE RULE above the heights). In
## solo the idle (bubbled) ones never score, so parking one is worth nothing.
func _check_hit(at: Vector2) -> void:
	for b in _hurtable():
		if not _thrown(b):
			continue
		var d: float = _pos(b).distance_to(at)
		if _dbg and d < _closest:
			Game.log_event("dbg: J%d em %d,%d a %d px" % [b.idx + 1, int(_pos(b).x), int(floor_y - _pos(b).y), int(d)])
		_closest = minf(_closest, d)
		if d < HIT_R:
			_hit(b, at)
			return


func _hit(b, at: Vector2) -> void:
	hp -= 1
	_pips.append(_t)
	_hit_t = _t
	flash = 1.0
	shake = 8.0
	var fx := Clump.fx(level)
	fx.shake = 6.0
	fx.punch(at, 0.04, 0.08)
	fx.ring(at, Color(SCREW, 0.95), 46.0, 6.0, 0.2)
	fx.ring(at, Color(Look.WHITE, 0.9), 26.0, 4.0, 0.1)
	fx.goo(at, SCREW, 16, 260.0)
	fx.goo(at, b.color, 8, 200.0)
	Sfx.play("tesoura_ai", 1.0 + 0.06 * (MAX_HP - hp))
	popup("PLIM!" if hp > 0 else "DESMONTADA!", at + Vector2(0, -34), Look.EXIT)
	# a short hit-stop sells the clonk
	_stop = 5
	level.frozen = true
	# the body that hit bounces off the screw, back toward safe ground
	var c = b.get_parent()
	if c is Clump:
		var away := signf(_pos(b).x - at.x + 0.01)
		c.velocity = Vector2(away * 120.0, 160.0)
		if stuck_kind == "rasgo" and state == "stuck":
			# over the torn strip: knocked back up and over the edge
			c.velocity = Vector2(-rasgo_s * 240.0, -140.0)
	var shape := ""
	if c is Clump:
		shape = "%s de %d" % ["sozinho" if c.members.size() == 1 else "grupo", c.members.size()]
	Game.log_event("chefe: acertou! vida %d (J%d, %s, %s, %s, altura %d)" % [hp, b.idx + 1, state,
		stuck_kind if state == "stuck" else ("vão" if absf(at.x - gap_x) < 8.0 else "régua"), shape, int(floor_y - at.y)])
	_calls.clear()
	call_txt = ""
	if state == "desmonte_stuck":
		# the loose halves snap back to the screw (animated in "stun")
		_reasm_from = [halves[0], halves[1]]
		reasm = 0.0
		pivot = screw
		ang = PI * 0.5
		open = 0.12
	if hp <= 0:
		if reasm < 1.0:
			reasm = 1.0
			pivot = screw
		_call("A TESOURONA FOI DESMONTADA!", Look.EXIT, 0.2)
		_go("defeat", 2.6)
		spin = 0.0
		return
	_go("stun", 1.4)


func _reassemble_now() -> void:
	if state.begins_with("desmonte"):
		pivot = screw
		ang = PI * 0.5
	hi_pass = false
	dupla = false
	reasm = 1.0


static func _ease_out(x: float) -> float:
	return 1.0 - pow(1.0 - x, 3.0)


static func _ease_in_out(x: float) -> float:
	return x * x * (3.0 - 2.0 * x)


# --- drawing -------------------------------------------------------------------

func _split() -> bool:
	return state.begins_with("desmonte") and state != "desmonte_go" or (state == "defeat" and st >= 0.9)


func _tint(c: Color) -> Color:
	var o := c
	if red > 0.0:
		o = o.lerp(Look.HAZARD, 0.35 * red)
	if flash > 0.0:
		o = o.lerp(Color.WHITE, flash)
	return o


func _draw() -> void:  # desempenho: circles via Look.dot (one GPU mesh, same pixels)
	_draw_regs()
	var sh := Vector2(Look.rng.randf_range(-1, 1), Look.rng.randf_range(-1, 1)) * shake   # desempenho: looks-only random (Look.rng)
	if _split():
		var a0 := 0.0
		var a1 := PI
		if state == "defeat":
			a0 = PI * 0.5 + spin
			a1 = PI * 0.5 - spin
		# loose halves: blade toward the gap, handle (an eye) at the back
		_half(halves[0] - Vector2.from_angle(a0) * BLADE + sh, a0, 1.0, true)
		_half(halves[1] - Vector2.from_angle(a1) * BLADE + sh, a1, -1.0, true)
		_screw(screw + sh)
		return
	var p := pivot + sh
	if reasm < 1.0:
		# hit while unscrewed: the halves fly back onto the screw
		var e := _ease_out(reasm)
		var a0 := lerp_angle(0.0, ang + open, e)
		var a1 := lerp_angle(PI, ang - open, e)
		var t0: Vector2 = (_reasm_from[0] as Vector2).lerp(p + Vector2.from_angle(ang + open) * BLADE, e)
		var t1: Vector2 = (_reasm_from[1] as Vector2).lerp(p + Vector2.from_angle(ang - open) * BLADE, e)
		_half(t0 - Vector2.from_angle(a0) * BLADE, a0, 1.0, true)
		_half(t1 - Vector2.from_angle(a1) * BLADE, a1, -1.0, true)
		_screw(p)
		return
	_half(p, ang + open, 1.0, false)
	_half(p, ang - open, -1.0, false)
	_screw(p)


## Réguas: wooden rulers on two little legs, with tick marks. They fall in
## from the ceiling when phase 3 starts.
func _draw_regs() -> void:
	for r in regs:
		var x0: float = r.x0
		var x1: float = r.x1
		var k := _reg_k(r)
		var y: float = lerpf(top_y - 20.0, r.y, k * k)
		if k < 1.0:
			# a falling ruler: a speed streak above it
			draw_rect(Rect2(x0 + 6.0, y - 40.0, x1 - x0 - 12.0, 36.0), Color(WOOD, 0.25))
		for lx in [x0 + 10.0, x1 - 10.0]:
			draw_rect(Rect2(lx - 3.0, y + 6.0, 6.0, floor_y - r.y - 6.0), Look.INK)
			draw_rect(Rect2(lx - 1.5, y + 6.0, 3.0, floor_y - r.y - 8.0), WOOD_D)
		draw_style_box(Look.box(Look.INK, 3.0), Rect2(x0, y - 1.0, x1 - x0, 10.0))
		draw_rect(Rect2(x0 + 2.0, y + 1.0, x1 - x0 - 4.0, 6.0), WOOD)
		var tx := x0 + 4.0
		var i := 0
		while tx < x1 - 3.0:
			draw_line(Vector2(tx, y + 1.0), Vector2(tx, y + (4.5 if i % 4 == 0 else 2.8)), WOOD_D, 1.0)
			tx += 4.0
			i += 1


## One half: a blade from `p` along `a` and its handle loop (an eye) behind.
func _half(p: Vector2, a: float, side: float, loose: bool) -> void:
	var u := Vector2.from_angle(a)
	var n := Vector2(-u.y, u.x) * side
	var L := BLADE
	# handle arm and loop
	var back := -u
	var loop_c := p + back * 46.0 + n * -13.0
	draw_line(p, loop_c, _tint(Look.INK), 12.0)
	draw_line(p, loop_c, _tint(LOOP.darkened(0.15)), 7.0)
	Look.dot(self, loop_c, 19.0, _tint(Look.INK))
	Look.dot(self, loop_c, 16.0, _tint(LOOP))
	Look.dot(self, loop_c, 11.0, _tint(Look.INK))
	Look.dot(self, loop_c, 9.5, _tint(Look.WHITE))
	# pupil looks at the team; a stunned eye spins
	var lk := _look * 4.0
	if state == "stun" or state == "defeat":
		lk = Vector2.from_angle(_t * 14.0 * side) * 4.0
	Look.dot(self, loop_c + lk, 4.6, _tint(Color("1b1730")))
	Look.dot(self, loop_c + lk + Vector2(-1.4, -1.4), 1.3, Color.WHITE)
	# angry brow over the eye (toward the "top" of the scissors); angrier per phase
	var brow_n := -u
	var bc := loop_c + brow_n * 14.0
	var bt := Vector2(-brow_n.y, brow_n.x)
	var tilt := bt * 8.0 + brow_n * ((3.0 + 2.0 * stage) * side)
	if state != "stun" and state != "defeat":
		draw_line(bc - tilt, bc + tilt, _tint(Look.INK), 4.0 + stage)
	# blade: wide at the pivot, sharp tip, a bright cutting edge
	var pts := PackedVector2Array([
		p - u * 8.0 + n * 10.0,
		p + u * (L * 0.35) + n * 13.0,
		p + u * L,
		p + u * (L * 0.45) - n * 3.0,
		p - u * 8.0 - n * 6.0,
	])
	var out := PackedVector2Array(pts)
	out.append(pts[0])
	var steel := STEEL.lerp(Color("ffb4a8"), heat * 0.6)
	draw_colored_polygon(pts, _tint(steel))
	draw_colored_polygon(PackedVector2Array([p + u * 4.0 + n * 8.0, p + u * (L * 0.35) + n * 10.5, p + u * (L * 0.8) + n * 2.5]), _tint(STEEL_D.lerp(LOOP, heat * 0.4)))
	var edge := Color(1, 1, 1, 0.85).lerp(Color(Look.EXIT, 1.0), heat)
	draw_line(p + u * 6.0 - n * 3.5, p + u * (L * 0.92) - n * 0.4, edge, 2.0 + heat)
	draw_polyline(out, _tint(Look.INK), 3.0, true)
	if loose:
		Look.dot(self, p, 6.0, _tint(Look.INK))
		Look.dot(self, p, 3.0, _tint(STEEL_D))


func _screw(p: Vector2) -> void:
	var v := vulnerable()
	if v:
		var pulse := 0.5 + 0.5 * sin(_t * 10.0)
		Look.dot(self, p, 22.0 + 6.0 * pulse, Color(SCREW, 0.3 + 0.2 * pulse))
	Look.dot(self, p, 12.0, _tint(Look.INK))
	Look.dot(self, p, 9.5, _tint(SCREW if v else STEEL_D))
	var r := _t * 3.0 if v else 0.7
	var d := Vector2.from_angle(r) * 6.5
	draw_line(p - d, p + d, _tint(Look.INK), 2.5)
	draw_line(p - d.orthogonal(), p + d.orthogonal(), _tint(Look.INK), 2.5)


## The workshop behind the fight: a cutting mat on the back wall, a ruler
## along the floor and a garland of paper dolls holding hands (until she
## snips it before the last phase).
class Deco extends Node2D:
	var boss
	# desempenho: each paper doll is its own canvas item, drawn ONCE and only
	# moved per frame (a doll never changes shape); the strings between them
	# are drawn once too and hidden when she snips the garland. Same order as
	# the old single pass: doll, its eyes, the string to the next doll.
	const N := 9
	var _dolls: Array[RID] = []
	var _strings: Array[RID] = []

	func _ready() -> void:
		# the mat, pins and ruler never move: drawn once, by a child shown
		# under the garland
		var still := DecoStill.new()
		still.boss = boss
		still.show_behind_parent = true
		add_child(still)
		var b = boss
		var x0: float = b.left_x
		var x1: float = b.right_x
		var gy0: float = b.top_y + 34.0
		var disc := Look.disc()
		for k in N:
			var col: Color = Blob.COLORS[k % 4]
			var it := RenderingServer.canvas_item_create()
			RenderingServer.canvas_item_set_parent(it, get_canvas_item())
			RenderingServer.canvas_item_set_draw_index(it, k * 2)
			Look.box(Color(col, 0.55), 5.0, 1.5, Color(Look.INK, 0.35)).draw(it, Rect2(-8.0, -8.0, 16.0, 15.0))
			for ex in [-3.0, 3.0]:
				RenderingServer.canvas_item_add_mesh(it, disc.get_rid(), Transform2D(0.0, Vector2(1.6, 1.6), 0.0, Vector2(ex, -2.0)), Color(Look.WHITE, 0.9))
			_dolls.append(it)
			if k < N - 1:
				var f := (k + 0.5) / N
				var f2 := (k + 1.5) / N
				var st := RenderingServer.canvas_item_create()
				RenderingServer.canvas_item_set_parent(st, get_canvas_item())
				RenderingServer.canvas_item_set_draw_index(st, k * 2 + 1)
				RenderingServer.canvas_item_add_line(st, Vector2(lerpf(x0 + 40.0, x1 - 40.0, f) + 8.0, gy0 + 22.0 * sin(PI * f)),
					Vector2(lerpf(x0 + 40.0, x1 - 40.0, f2) - 8.0, gy0 + 22.0 * sin(PI * f2)), Color(Look.INK, 0.3), 2.0)
				_strings.append(st)
		_place()

	func _exit_tree() -> void:
		for r in _dolls + _strings:
			RenderingServer.free_rid(r)
		_dolls.clear()
		_strings.clear()

	func _process(_dt: float) -> void:
		_place()

	## paper-doll garland: blobs holding hands, sagging between two pins
	func _place() -> void:
		var b = boss
		var x0: float = b.left_x
		var x1: float = b.right_x
		var y0: float = b.top_y
		var fy: float = b.floor_y
		var t: float = b._t
		var cut_k := clampf((t - b.garland_cut) / 0.8, 0.0, 1.0) if b.garland_cut > 0.0 else 0.0
		var gy0 := y0 + 34.0
		for k in N:
			var f := (k + 0.5) / N
			var x := lerpf(x0 + 40.0, x1 - 40.0, f)
			var sag := 22.0 * sin(PI * f)
			var y := gy0 + sag
			if cut_k > 0.0:
				# snipped in the middle: each half hangs from its pin
				var side := 0.0 if f < 0.5 else 1.0
				var from_pin := absf(f - side)
				y = gy0 + lerpf(sag, from_pin * (fy - y0) * 0.55, cut_k)
				x = lerpf(x, lerpf(x0 + 40.0, x1 - 40.0, side) + (f - side) * 50.0, cut_k)
			var sw := sin(t * 2.0 + k) * 1.5
			RenderingServer.canvas_item_set_transform(_dolls[k], Transform2D(0.0, Vector2(x + sw, y)))
		for st in _strings:
			RenderingServer.canvas_item_set_visible(st, cut_k <= 0.0)


## desempenho: the still part of the workshop (mat, pins, ruler), drawn once.
## Nothing in it overlaps the garland, so drawing it under the garland looks
## exactly like the old single pass.
class DecoStill extends Node2D:
	var boss

	func _draw() -> void:
		var b = boss
		var x0: float = b.left_x
		var x1: float = b.right_x
		var y0: float = b.top_y
		var fy: float = b.floor_y
		# cutting mat: soft green panel with a grid and diagonal guides
		var mat := Rect2(x0 + 18.0, y0 + 64.0, x1 - x0 - 36.0, fy - y0 - 120.0)
		draw_style_box(Look.box(Color("cfe3cf", 0.55), 10.0, 2.0, Color("9cc29c", 0.6)), mat)
		var gx := mat.position.x + 12.0
		var i := 0
		while gx < mat.end.x - 4.0:
			draw_line(Vector2(gx, mat.position.y + 3.0), Vector2(gx, mat.end.y - 3.0), Color("9cc29c", 0.45 if i % 4 == 0 else 0.2), 1.0)
			gx += 12.0
			i += 1
		var gy := mat.position.y + 12.0
		i = 0
		while gy < mat.end.y - 4.0:
			draw_line(Vector2(mat.position.x + 3.0, gy), Vector2(mat.end.x - 3.0, gy), Color("9cc29c", 0.45 if i % 4 == 0 else 0.2), 1.0)
			gy += 12.0
			i += 1
		# a dashed "cut here" line with a little scissors drawn on it
		var cy := mat.position.y + 26.0
		var dx := mat.position.x + 20.0
		while dx < mat.end.x - 20.0:
			draw_line(Vector2(dx, cy), Vector2(dx + 7.0, cy), Color(Look.INK, 0.25), 2.0)
			dx += 13.0
		var gy0 := y0 + 34.0
		for px in [x0 + 26.0, x1 - 26.0]:
			Look.dot(self, Vector2(px, gy0 - 4.0), 4.0, Look.HAZARD)
			Look.dot(self, Vector2(px - 1.0, gy0 - 5.0), 1.4, Look.WHITE)
		# ruler along the floor
		var rx := x0 + 4.0
		i = 0
		while rx < x1 - 2.0:
			var h := 7.0 if i % 10 == 0 else (4.5 if i % 5 == 0 else 2.5)
			draw_line(Vector2(rx, fy - 1.0), Vector2(rx, fy - 1.0 - h), Color(Look.INK, 0.28), 1.0)
			rx += 6.0
			i += 1


## Telegraphs, bubbles, popups and the stuck timer, drawn over the tiles and bodies.
class Marks extends Node2D:
	var boss

	func _draw() -> void:
		var b = boss
		var t: float = b._t
		var fy: float = b.floor_y
		var blink := 0.5 + 0.5 * sin(t * 18.0)
		match b.state:
			"corte_tele":
				var x: float = b.target_x
				var k: float = clampf(b.st / maxf(b.dur, 0.01), 0.0, 1.0)
				var top: float = fy - b._corte_h()
				var zr: Rect2 = b._corte_zone(top)
				# by a wall the tent is drawn up to the wall face
				var zx0: float = maxf(zr.position.x, b.left_x)
				var zx1: float = minf(zr.end.x, b.right_x)
				zr = Rect2(zx0, zr.position.y, zx1 - zx0, zr.size.y)
				# the tent she will stab: red, blinking
				var tent := PackedVector2Array([Vector2(zr.position.x, fy), Vector2(x, top), Vector2(zr.end.x, fy)])
				draw_colored_polygon(tent, Color(Look.HAZARD, 0.14 + 0.2 * blink))
				draw_rect(Rect2(zr.position.x, fy - 5.0, zr.size.x, 5.0), Color(Look.HAZARD, 0.6 + 0.4 * blink))
				_dash(Vector2(zr.position.x, fy), Vector2(x, top), Color(Look.HAZARD, 0.9))
				_dash(Vector2(zr.end.x, fy), Vector2(x, top), Color(Look.HAZARD, 0.9))
				_word(Vector2(x, fy - 22.0), "SAI!", Look.HAZARD)
				if b.phase() >= 1:
					# the shockwave will run along the whole floor: zigzags both ways
					var off := fmod(t * 160.0, 40.0)
					for sx in [-1.0, 1.0]:
						var xx: float = x + sx * (zr.size.x * 0.5 + 8.0 + off)
						while xx > b.left_x and xx < b.right_x:
							var c := Vector2(xx, fy - 7.0)
							draw_polyline(PackedVector2Array([c + Vector2(-4 * sx, -5), c + Vector2(4 * sx, 0), c + Vector2(-4 * sx, 5)]), Color(LOOP, 0.45 + 0.4 * blink), 2.5)
							xx += sx * 40.0
					var wx: float = b.left_x if x > b.cx else b.right_x
					_word(Vector2(wx, fy - 70.0), "NO CHÃO ELA SEPARA: PULEM JUNTOS!", LOOP)
				_bang(Vector2(x, top - 20.0 - 6.0 * k), k)
			"varrida_tele":
				var dir: float = b.sweep_dir
				var hi: bool = b.hi_pass
				var band: Array = SWEEP_HI if hi else SWEEP_LO
				var col: Color = Look.HAZARD if hi else LOW_COL
				var y0: float = fy - band[1]
				var hh: float = band[1] - band[0]
				var w: float = b.right_x - b.left_x
				draw_rect(Rect2(b.left_x, y0, w, hh), Color(col, 0.12 + 0.18 * blink))
				draw_rect(Rect2(b.left_x, y0 + hh - 3.0, w, 3.0), Color(col, 0.5 + 0.4 * blink))
				draw_rect(Rect2(b.left_x, y0, w, 3.0), Color(col, 0.5 + 0.4 * blink))
				var off := fmod(t * 120.0, 48.0)
				var x0: float = b.left_x
				while x0 < b.right_x:
					var xx: float = x0 + (off if dir > 0.0 else 48.0 - off)
					if xx < b.right_x - 6.0:
						var c := Vector2(xx, y0 + hh * 0.5)
						draw_polyline(PackedVector2Array([c + Vector2(-5 * dir, -6), c + Vector2(4 * dir, 0), c + Vector2(-5 * dir, 6)]), Color(col, 0.95), 2.5)
					x0 += 48.0
				# what to do, drawn where you stand: up arrows over a low pass,
				# down arrows over a high pass
				var bob := 3.0 * sin(t * 9.0)
				var ax: float = b.left_x + 24.0
				while ax < b.right_x:
					if hi:
						var c := Vector2(ax, y0 - 14.0 + bob)
						draw_colored_polygon(PackedVector2Array([c + Vector2(-6, -4), c + Vector2(6, -4), c + Vector2(0, 4)]), Color(col, 0.85))
					else:
						var c := Vector2(ax, fy - 36.0 - bob)
						draw_colored_polygon(PackedVector2Array([c + Vector2(-6, 4), c + Vector2(6, 4), c + Vector2(0, -4)]), Color(col, 0.85))
					ax += 72.0
				if b.dupla and hi:
					# the return pass is shown too, faint
					draw_rect(Rect2(b.left_x, fy - SWEEP_LO[1], w, SWEEP_LO[1] - SWEEP_LO[0]), Color(LOW_COL, 0.08 + 0.06 * blink))
				var wtxt := ("DESGRUDA... E DEPOIS PULA!" if b.dupla else "ABAIXA! TORRE NÃO PASSA") if hi else "PULA!"
				_word(Vector2(b.cx, fy - (96.0 if hi else 64.0)), wtxt, col)
				_bang(b.pivot + Vector2(0, -36), clampf(b.st / maxf(b.dur, 0.01), 0.0, 1.0))
			"picote_tele", "picote_lock":
				var k: float = clampf(b.st / maxf(b.dur, 0.01), 0.0, 1.0)
				var locked: bool = b.state == "picote_lock"
				var marks: Array = []
				if locked:
					for x in b._picks:
						marks.append(Vector2(x, fy - 12.0))
				else:
					for bl in b._lone_bodies():
						marks.append(bl.global_position)
						# a line to the nearest body: stick to it
						var best = null
						var bd := INF
						for o in b.level.blobs:
							if o == bl or not is_instance_valid(o) or not o.is_inside_tree():
								continue
							var dd: float = o.global_position.distance_to(bl.global_position)
							if dd < bd:
								bd = dd
								best = o
						if best != null:
							_dash(bl.global_position, best.global_position, Color(Look.EXIT, 0.5 + 0.4 * blink))
						_word(bl.global_position + Vector2(0, -46), "GRUDA!", Look.EXIT)
				for m in marks:
					var col: Color = Look.WHITE if locked else Look.HAZARD
					# the column it will cut, darker as it closes in
					var ca := 0.45 if locked else (0.1 + 0.25 * k) * (0.5 + 0.5 * blink)
					draw_rect(Rect2(m.x - PICOTE_W * 0.5, b.top_y, PICOTE_W, fy - b.top_y), Color(Look.HAZARD, ca))
					# a crosshair that tightens on the body
					var r := 13.0 if locked else lerpf(30.0, 15.0, k)
					var spin := t * 4.0
					draw_arc(m, r, spin, spin + TAU, 24, Color(Look.INK, 0.8), 5.0)
					draw_arc(m, r, spin, spin + TAU, 24, col, 2.5)
					for i in 4:
						var u := Vector2.from_angle(i * PI * 0.5 + spin)
						draw_line(m + u * (r - 4.0), m + u * (r + 7.0), col, 2.5)
					if not locked:
						# a little pair of pinking shears over each mark
						var sc: Vector2 = m + Vector2(0, -34.0 - 4.0 * absf(sin(t * 16.0)))
						var o := 0.25 + 0.3 * absf(sin(t * 16.0))
						for sd in [-1.0, 1.0]:
							var u2 := Vector2.from_angle(PI * 0.5 + sd * o)
							draw_line(sc, sc + u2 * 14.0, Look.INK, 4.0)
							draw_line(sc, sc + u2 * 13.0, STEEL, 2.0)
						Look.dot(self, sc, 2.5, LOOP)
				_bang(b.pivot + Vector2(0, -40), k)
			"rasgo_go", "rasgo_tele":
				var sr: Rect2 = b._strip()
				var a := 0.3 if b.state == "rasgo_go" else 0.6 + 0.4 * blink
				draw_rect(Rect2(sr.position.x, fy - 40.0, sr.size.x, 40.0), Color(Look.HAZARD, 0.08 + 0.14 * blink))
				draw_rect(Rect2(sr.position.x, fy - 5.0, sr.size.x, 5.0), Color(Look.HAZARD, a))
				var edge: float = sr.position.x if b.rasgo_s > 0.0 else sr.end.x
				_dash(Vector2(edge, fy), Vector2(edge, fy - 60.0), Color(Look.HAZARD, 0.9))
				_word(Vector2(sr.get_center().x, fy - 22.0), "SAI!", Look.HAZARD)
				if b.state == "rasgo_tele":
					# where the screw will be: a ghost ring
					var pose: Array = b._rasgo_pose()
					draw_arc(pose[0], 14.0, 0, TAU, 24, Color(SCREW, 0.4 + 0.4 * blink), 2.5)
					_bang(Vector2(sr.get_center().x, fy - 60.0), clampf(b.st / maxf(b.dur, 0.01), 0.0, 1.0))
			"desmonte_split", "desmonte_tele":
				var g0: float = b.gap_x - GAP * 0.5
				var g1: float = b.gap_x + GAP * 0.5
				draw_rect(Rect2(b.left_x, fy - CLOSE_H, g0 - b.left_x, CLOSE_H), Color(Look.HAZARD, 0.12 + 0.18 * blink))
				draw_rect(Rect2(g1, fy - CLOSE_H, b.right_x - g1, CLOSE_H), Color(Look.HAZARD, 0.12 + 0.18 * blink))
				draw_rect(Rect2(b.left_x, fy - 4.0, g0 - b.left_x, 4.0), Color(Look.HAZARD, 0.5 + 0.4 * blink))
				draw_rect(Rect2(g1, fy - 4.0, b.right_x - g1, 4.0), Color(Look.HAZARD, 0.5 + 0.4 * blink))
				# the safe spots glow: the gap and the tops of the réguas
				draw_rect(Rect2(g0, fy - 150.0, GAP, 150.0), Color(Look.EXIT, 0.12 + 0.14 * blink))
				draw_rect(Rect2(g0, fy - 4.0, GAP, 4.0), Color(Look.EXIT, 0.95))
				_word(Vector2(b.gap_x, fy - 166.0), "VÃO", Look.EXIT)
				for r in b.regs:
					draw_rect(Rect2(r.x0, r.y - 4.0, r.x1 - r.x0, 4.0), Color(Look.EXIT, 0.6 + 0.4 * blink))
				if b.state == "desmonte_tele":
					_bang(b.screw + Vector2(0, -28), clampf(b.st / maxf(b.dur, 0.01), 0.0, 1.0))
			"stuck", "desmonte_stuck":
				var at: Vector2 = b.pivot if b.state == "stuck" else b.screw
				var k: float = 1.0 - clampf(b.st / maxf(b.dur, 0.01), 0.0, 1.0)
				if b.state == "desmonte_stuck":
					# its stops: a ghost ring at each, a beam down to where you stand
					# for it (the floor under the gap, the top of a régua); the
					# next stop is the bright one, with a countdown
					var f: float = b._roam_i(b.st)
					var cur: int = int(f)
					var resting: bool = f == float(cur)
					var nxt: int = cur if resting else cur + 1
					var shown := {}
					for i in range(cur, mini(cur + 3, b.roam.size())):
						var sp: Vector2 = b.roam[i]
						var key := int(sp.x)
						if shown.has(key):
							continue
						shown[key] = true
						var hot: bool = i == nxt
						var base: float = fy
						for r in b.regs:
							if sp.x > r.x0 and sp.x < r.x1:
								base = r.y
						var ca := Color(Look.EXIT, 0.9 if hot else 0.35)
						_dash(Vector2(sp.x, base - 2.0), Vector2(sp.x, sp.y + 18.0), ca)
						draw_rect(Rect2(sp.x - 14.0, base - 4.0, 28.0, 4.0), ca)
						draw_arc(sp, 15.0, 0, TAU, 24, Color(SCREW, 0.8 if hot else 0.3), 2.0)
						if hot:
							# the two shapes that reach this stop
							_tower_ghost(Vector2(sp.x, base))
							var rg = b._reg_beside(sp)
							if rg != null:
								var rx: float = (rg.x0 + rg.x1) * 0.5
								_row_ghost(Vector2(rx, rg.y), signf(sp.x - rx))
							else:
								_row_ghost(Vector2(sp.x - 97.0 * signf(sp.x - b.cx + 0.1), fy), signf(sp.x - b.cx + 0.1))
						if hot and not resting:
							_word(Vector2(sp.x, sp.y - 30.0), "AQUI!", Look.EXIT)
					if resting:
						# how long it stays: a small bar under the screw
						var seg: float = ROAM_DWELL + ROAM_MOVE
						var left: float = 1.0 - clampf((b.st - cur * seg) / ROAM_DWELL, 0.0, 1.0)
						draw_rect(Rect2(at.x - 16.0, at.y + 20.0, 32.0, 4.0), Color(Look.INK, 0.8))
						draw_rect(Rect2(at.x - 16.0, at.y + 20.0, 32.0 * left, 4.0), Look.EXIT)
				elif b.stuck_kind == "rasgo":
					# torn floor: a glowing gash with teeth; jump from its edge
					var sr: Rect2 = b._strip()
					draw_rect(Rect2(sr.position.x, fy - 4.0, sr.size.x, 4.0), Color(Look.HAZARD, 0.85))
					var xx: float = sr.position.x + 4.0
					while xx < sr.end.x - 4.0:
						draw_colored_polygon(PackedVector2Array([Vector2(xx, fy - 3.0), Vector2(xx + 4.0, fy - 9.0 - 2.0 * blink), Vector2(xx + 8.0, fy - 3.0)]), Look.HAZARD)
						xx += 10.0
					var edge: float = sr.position.x if b.rasgo_s > 0.0 else sr.end.x
					draw_rect(Rect2(edge - (14.0 if b.rasgo_s > 0.0 else 0.0), fy - 3.0, 14.0, 3.0), Color(Look.EXIT, 0.95))
					var bob := 3.0 * sin(t * 8.0)
					var c := Vector2(edge - b.rasgo_s * 28.0, fy - 46.0 + bob)
					var s: float = b.rasgo_s
					draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 8, -6), c + Vector2(s * 8, 0), c + Vector2(-s * 8, 6)]), Look.EXIT)
					_tower_ghost(Vector2(edge - s * 40.0, fy), s)
					_row_ghost(Vector2(at.x - s * 97.0, fy), s)
				else:
					# a dashed beam from the floor up to the screw: stand here
					_dash(Vector2(at.x, fy - 2.0), Vector2(at.x, at.y + 30.0), Color(Look.EXIT, 0.55))
					draw_rect(Rect2(at.x - 12.0, fy - 3.0, 24.0, 3.0), Color(Look.EXIT, 0.9))
					_tower_ghost(Vector2(at.x, fy))
					for sd in [-1.0, 1.0]:
						var gx: float = at.x + sd * 97.0
						if gx > b.left_x + 30.0 and gx < b.right_x - 30.0:
							_row_ghost(Vector2(gx, fy), -sd)
				# the target ring and timer, drawn OVER the bodies so nobody hides it
				var pulse := 0.5 + 0.5 * sin(t * 10.0)
				draw_arc(at, 15.0 + 2.0 * pulse, 0, TAU, 24, Color(Look.INK, 0.85), 4.0)
				draw_arc(at, 15.0 + 2.0 * pulse, 0, TAU, 24, Color(SCREW, 1.0), 2.0)
				for i in 4:
					var u := Vector2.from_angle(i * PI * 0.5 + t * 1.5)
					draw_line(at + u * 20.0, at + u * 26.0, Color(SCREW, 0.95), 2.5)
				draw_arc(at, 31.0, -PI * 0.5, -PI * 0.5 + TAU * k, 32, Color(Look.INK, 0.9), 5.0)
				draw_arc(at, 31.0, -PI * 0.5, -PI * 0.5 + TAU * k, 32, Color(Look.EXIT, 1.0), 3.0)
		if b.state == "stun" and b.st < 1.3:
			# dizzy stars
			for i in 4:
				var a: float = t * 5.0 + i * TAU / 4.0
				var c: Vector2 = b.pivot + Vector2(cos(a) * 34.0, -44.0 + sin(a) * 10.0)
				_star(c, 5.5, Look.EXIT)
		if Game.solo:
			_solo_marks(b, t)
		for p in b.popups:
			var age: float = t - p.t
			var sc := 1.0 + 0.5 * maxf(0.0, 1.0 - age / 0.12)
			var a := 1.0 - clampf((age - 0.7) / 0.3, 0.0, 1.0)
			var at: Vector2 = p.at + Vector2(0, -24.0 * age)
			draw_set_transform(at, 0.0, Vector2(sc, sc))
			Look.text_c(self, Vector2.ZERO, p.txt, 14, Color(p.col, a), 5, Color(Look.INK, a))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	## A warning word in the world, on a dark plate (kept inside the arena).
	func _word(at: Vector2, txt: String, col: Color) -> void:
		var w := Look.text_w(txt, 10) + 14.0
		at.x = clampf(at.x, boss.left_x + w * 0.5 + 4.0, boss.right_x - w * 0.5 - 4.0)
		draw_style_box(Look.box(Color(Look.INK, 0.88), 8.0, 1.5, col), Rect2(at - Vector2(w * 0.5, 9.0), Vector2(w, 18.0)))
		Look.text_c(self, at, txt, 10, col)

	## Solo: idle characters sit in a bubble (they cannot be hurt) and a
	## padlock over the active one shows TROCA is locked during attacks.
	func _solo_marks(b, t: float) -> void:
		var dz: bool = b.danger()
		for bl in b.level.blobs:
			if not is_instance_valid(bl) or not bl.is_inside_tree():
				continue
			var p: Vector2 = bl.global_position
			if b._in_active(bl.get_parent()) or b._thrown(bl):
				if dz and bl.active:
					var c := p + Vector2(24.0, -26.0 - 2.0 * sin(t * 9.0))
					Look.dot(self, c, 9.0, Look.INK)
					draw_arc(c + Vector2(0, -4), 4.0, PI, TAU, 10, Look.WHITE, 2.0)
					draw_rect(Rect2(c + Vector2(-5, -3), Vector2(10, 8)), Look.HAZARD if t - b._lock_t < 0.4 else Look.WHITE)
				continue
			var a := 0.5 + (0.35 * (0.5 + 0.5 * sin(t * 6.0)) if dz else 0.0)
			Look.dot(self, p, 19.0, Color(Look.LIP_2, 0.22 * a + 0.08))
			draw_arc(p, 19.0, 0, TAU, 28, Color(Look.WHITE, 0.6 + 0.4 * a), 2.0)
			draw_arc(p, 14.0, -2.4, -1.7, 6, Color(Look.WHITE, 0.9), 2.5)

	## Where a tower would stand to throw (two stacked outlines, "TORRE");
	## `run` (+1/-1) adds a run-up arrow.
	func _tower_ghost(base: Vector2, run := 0.0) -> void:
		var a := 0.35 + 0.2 * sin(boss._t * 6.0)
		for i in 2:
			var r := Rect2(base.x - 10.0, base.y - 22.0 - 24.0 * i, 20.0, 21.0)
			draw_style_box(Look.box(Color(Look.EXIT, 0.08), 5.0, 1.5, Color(Look.EXIT, a)), r)
		if run != 0.0:
			var c := base + Vector2(-run * 22.0, -60.0)
			draw_line(c, c + Vector2(run * 16.0, 0), Color(Look.EXIT, a + 0.2), 2.0)
			draw_colored_polygon(PackedVector2Array([c + Vector2(run * 20.0, 0), c + Vector2(run * 13.0, -4), c + Vector2(run * 13.0, 4)]), Color(Look.EXIT, a + 0.2))
		Look.text_c(self, base + Vector2(0, -58.0 - (8.0 if run != 0.0 else 0.0)), "TORRE", 8, Color(Look.EXIT, a + 0.3), 3, Color(Look.INK, 0.8))

	## Where a row would stand to throw (two side-by-side outlines, "FILA"),
	## with an arc toward the screw (`dir` +1/-1).
	func _row_ghost(base: Vector2, dir: float) -> void:
		var a := 0.35 + 0.2 * sin(boss._t * 6.0 + 1.5)
		for i in 2:
			var r := Rect2(base.x - 22.0 + 24.0 * i, base.y - 22.0, 20.0, 21.0)
			draw_style_box(Look.box(Color(Look.EXIT, 0.08), 5.0, 1.5, Color(Look.EXIT, a)), r)
		var pts := PackedVector2Array()
		for i in 7:
			var u := i / 6.0
			pts.append(base + Vector2(dir * (14.0 + 34.0 * u), -26.0 - 30.0 * sin(u * PI * 0.8)))
		draw_polyline(pts, Color(Look.EXIT, a + 0.15), 2.0)
		Look.text_c(self, base + Vector2(0, -34.0), "FILA", 8, Color(Look.EXIT, a + 0.3), 3, Color(Look.INK, 0.8))

	func _dash(a: Vector2, c: Vector2, col: Color) -> void:
		var d := c - a
		var n := maxi(1, int(d.length() / 10.0))
		for i in n:
			if i % 2 == 0:
				draw_line(a + d * (float(i) / n), a + d * (float(i + 1) / n), col, 2.0)

	func _bang(at: Vector2, k: float) -> void:
		var s := 1.0 + 0.25 * sin(boss._t * 20.0)
		draw_set_transform(at, 0.0, Vector2(s, s))
		Look.dot(self, Vector2.ZERO, 12.0, Look.INK)
		Look.dot(self, Vector2.ZERO, 10.0, Look.HAZARD if k < 0.999 else Look.WHITE)
		Look.text_c(self, Vector2(0, 0), "!", 14, Look.WHITE)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	func _star(c: Vector2, r: float, col: Color) -> void:
		var pts := PackedVector2Array()
		for i in 10:
			var a := -PI * 0.5 + i * TAU / 10.0
			pts.append(c + Vector2.from_angle(a) * (r if i % 2 == 0 else r * 0.45))
		draw_colored_polygon(pts, col)


## Boss health on the HUD: name plate and six screws in three pairs (one pair
## per phase), the phase pill, the status banner and the ending card.
class Bar extends Control:
	var boss

	func _ready() -> void:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	# desempenho: redraw only while something on the bar moves or changes
	# (its boxes and arcs are polygons Godot rebuilds on every draw)
	var _last_look: Array = []

	func _process(dt: float) -> void:
		var look := _look_now(dt)
		var anim := _animating()
		if look != _last_look or anim or _was_anim:   # (one more frame after an animation, for its rest pose)
			_last_look = look
			queue_redraw()
		elif boss != null:
			# _draw takes two looks-only random numbers; take them anyway, at
			# the same point of the frame, so every other effect gets the same
			# numbers as when the bar redrew every frame (captures repeat)
			_skip_jig.call_deferred()
		_was_anim = anim

	var _was_anim := false

	func _skip_jig() -> void:
		Look.rng.randf_range(-1, 1)
		Look.rng.randf_range(-1, 1)

	func _look_now(dt: float) -> Array:
		var b = boss
		if b == null:
			return []
		# the stuck window pulses the screws and the banner: compared in steps
		# (1/256 of a screw, 1/255 of alpha, see Look.q), so a fast machine
		# redraws only when it shows (_draw itself uses the exact values)
		_pulse.clear()
		_banner_a = 1.0
		if b.vulnerable():
			for i in MAX_HP:
				_pulse.append(Look.q(1.0 + 0.12 * sin(b._t * 6.0 + i), 256.0, dt))
			_banner_a = Look.q(0.8 + 0.2 * sin(b._t * 10.0), 255.0, dt)
		var ct: float = b._t - b.call_t
		var calling: bool = b.call_txt != "" and ct >= 0.0 and ct < _call_hold(b)
		return [get_viewport_rect().size, b.hp, b.stage, b.heat, b.state, b.banner(), b.call_txt, calling,
			b.level._hint.text if b.level._hint != null else "", b.level._done, _pulse.duplicate(), _banner_a]

	## How long a call shows before the banner returns (as in _draw).
	func _call_hold(b) -> float:
		return 1.8 if b._calls.is_empty() else 1.1

	var _pulse: Array[float] = []
	var _banner_a := 1.0

	func _animating() -> bool:
		var b = boss
		if b == null:
			return false
		var t: float = b._t
		if t - b._hit_t < 0.5 or b.level._done:
			return true   # hit jiggle, ending card
		var ct: float = t - b.call_t
		var hold := _call_hold(b)
		if b.call_txt != "" and ((ct >= 0.0 and ct < 0.18) or (ct >= hold - 0.25 and ct < hold)):
			return true   # call popping in, and fading out (see _draw)
		for bt in b._pips:
			if t - bt < 0.4:
				return true   # a lost screw bursting
		return false

	func _draw() -> void:
		var b = boss
		if b == null:
			return
		var s := get_viewport_rect().size
		var t: float = b._t
		if b.level._done and b.state == "defeat":
			_ending(b, s, t)
			return
		var w := 330.0
		var hit_k := clampf(1.0 - (t - b._hit_t) / 0.5, 0.0, 1.0)
		var jig := Vector2(Look.rng.randf_range(-1, 1), Look.rng.randf_range(-1, 1)) * 3.0 * hit_k   # desempenho: Look.rng
		var r := Rect2(s.x * 0.5 - w * 0.5, 6, w, 30)
		r.position += jig
		draw_style_box(Look.box(Color(Look.INK, 0.92), 14.0), Rect2(r.position + Vector2(0, 3), r.size))
		draw_style_box(Look.box(Look.WHITE.lerp(Look.HAZARD, 0.5 * hit_k), 14.0, 2.0, Look.INK), r)
		# tiny scissors badge
		var c := r.position + Vector2(17, 15)
		Look.dot(self, c, 11.0, Look.HAZARD)
		draw_line(c + Vector2(-5, -5), c + Vector2(5, 5), Look.WHITE, 2.5)
		draw_line(c + Vector2(5, -5), c + Vector2(-5, 5), Look.WHITE, 2.5)
		Look.text_c(self, Vector2(r.position.x + 88, r.position.y + 15), "A TESOURONA", 12, Look.INK)
		# six screws in pairs: lit while she still has them
		for i in MAX_HP:
			var pc := r.position + Vector2(w - 168 + i * 24 + (i / 2) * 8, 15)
			var alive: bool = i < b.hp
			Look.dot(self, pc + Vector2(0, 1.5), 9.0, Look.INK)
			if alive:
				var pulse := 1.0 + (0.12 * sin(t * 6.0 + i) if b.vulnerable() else 0.0)
				Look.dot(self, pc, 8.0 * pulse, Look.INK)
				Look.dot(self, pc, 6.5 * pulse, SCREW)
				draw_line(pc + Vector2(-4, 0), pc + Vector2(4, 0), Look.INK, 2.0)
				draw_line(pc + Vector2(0, -4), pc + Vector2(0, 4), Look.INK, 2.0)
			else:
				var lost_i: int = MAX_HP - 1 - i
				var bt: float = b._pips[lost_i] if lost_i < b._pips.size() else -9.0
				var bk := clampf((t - bt) / 0.4, 0.0, 1.0)
				Look.dot(self, pc, 8.0 + 6.0 * (1.0 - bk), Color(Look.INK, 0.25 + 0.6 * (1.0 - bk)))
				Look.dot(self, pc, 6.0, Color(Look.PAPER_3, 1.0))
				if bk < 1.0:
					draw_arc(pc, 10.0 + 14.0 * bk, 0, TAU, 20, Color(SCREW, 1.0 - bk), 3.0)
		# phase pill under the bar: the phase being fought, it changes with the fury
		if b.state != "defeat" and not b.level._done:
			var ph := "FASE %d DE 3" % (b.stage + 1)
			var pw := Look.text_w(ph, 9) + 16.0
			# beside the bar, not under it: under it the pill covered her pivot
			var pr := Rect2(r.end.x + 8.0, r.get_center().y - 8.0, pw, 16)
			draw_style_box(Look.box(Color(Look.INK, 0.85), 8.0), pr)
			Look.text_c(self, pr.get_center(), ph, 9, Look.WHITE.lerp(Look.HAZARD, b.heat * 0.6))
		# status banner: sits right on the hint bar and covers it while it shows
		var hw := 0.0
		if b.level._hint != null:
			hw = Look.rich_w(b.level._hint.text, 11) + 40.0
		var at := Vector2(s.x * 0.5, s.y - 22.0)
		var ct: float = t - b.call_t
		var hold := 1.8 if b._calls.is_empty() else 1.1
		if b.call_txt != "" and ct >= 0.0 and ct < hold:
			var fade := 1.0 - clampf((ct - (hold - 0.25)) / 0.25, 0.0, 1.0)
			if not b.banner().is_empty():
				fade = 1.0          # the attack banner takes over: no dim fade-out
			var sc := 1.0 + 0.25 * maxf(0.0, 1.0 - ct / 0.18)
			_pill(at, b.call_txt, 14, b.call_col, fade, sc, hw)
		else:
			# while she attacks or is stuck the banner says what to do now
			var ab: Array = b.banner()
			if not ab.is_empty():
				var a := 0.8 + 0.2 * sin(t * 10.0) if b.vulnerable() else 1.0
				_pill(at, ab[0], 13, ab[1], a, 1.0, hw)

	## The last level ends here: a card over the victory ribbon.
	func _ending(b, s: Vector2, t: float) -> void:
		var ka := clampf((t - b._won_t - 0.6) / 0.5, 0.0, 1.0)
		if ka <= 0.0:
			return
		var secs := int(b._won_t - b._start_t)
		var w := 250.0
		var r := Rect2(s.x * 0.5 - w * 0.5, s.y * 0.45 + 66.0 + 20.0 * (1.0 - ka), w, 62.0)
		draw_style_box(Look.box(Color(Look.INK, 0.9 * ka), 12.0), Rect2(r.position + Vector2(0, 3), r.size))
		draw_style_box(Look.box(Color(Look.WHITE, ka), 12.0, 2.0, Color(Look.EXIT, ka)), r)
		# the six screws she lost, in a row
		for i in MAX_HP:
			var pc := r.position + Vector2(w * 0.5 + (i - 2.5) * 16.0, 13.0)
			Look.dot(self, pc, 6.0, Color(Look.INK, ka))
			Look.dot(self, pc, 4.6, Color(SCREW, ka))
			draw_line(pc + Vector2(-3, 0), pc + Vector2(3, 0), Color(Look.INK, ka), 1.5)
			draw_line(pc + Vector2(0, -3), pc + Vector2(0, 3), Color(Look.INK, ka), 1.5)
		Look.text_c(self, r.position + Vector2(w * 0.5, 31), "A TESOURONA FOI DESMONTADA!", 11, Color(Look.HAZARD, ka))
		Look.text_c(self, r.position + Vector2(w * 0.5, 48), "Ninguém separa esse time.  ·  %d:%02d de luta" % [secs / 60, secs % 60], 9, Color(Look.INK, ka))
		_pill(Vector2(s.x * 0.5, s.y - 22.0), "FIM DO CAPÍTULO 1  ·  o vento te espera", 13, Look.EXIT, ka, 1.0)   # capitulo2: chapter 1 ending

	## Dark pill with bright text: readable over any background.
	func _pill(at: Vector2, txt: String, size: int, col: Color, a: float, sc: float, min_w := 0.0) -> void:
		draw_set_transform(at, 0.0, Vector2(sc, sc))
		var tw := maxf(Look.text_w(txt, size) + 26.0, min_w)
		var rr := Rect2(-tw * 0.5, -18.0, tw, 36.0)
		# the plate is always opaque: it covers the hint bar fully, only the text fades
		draw_style_box(Look.box(Color(Look.INK, 1.0 if a > 0.02 else 0.0), 16.0, 2.5, Color(col, a)), rr)
		Look.text_c(self, Vector2.ZERO, txt, size, Color(col, a))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

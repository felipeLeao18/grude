class_name Clump
extends CharacterBody2D
## A rigid group of one or more Blobs moving as one body.
## Every character is always in a clump (a lone character is a clump of 1).
##
## Rules:
## - Touching another clump sticks them together (unless one just popped).
## - Horizontal input is summed: pulling opposite ways cancels (tug of war).
## - Jump strength depends on how many members press jump together.
## - When EVERY member holds "soltar", the clump pops: members fly apart
##   from the center. Bigger clumps pop harder.
##
## Feel: snappy ground accel/turnaround, the air keeps momentum (a launched
## character is not braked when the stick is let go), the jump has an apex
## hang and a short hop on release, landings squash by impact speed.

const SIZE := 24.0
const SHAPE := Vector2(22, 23)
const SHAPE_Y := 1.5           # box sits 1.5px low: the outline rests on the floor and
                               # feet probes (plates) one pixel under the body hit
const GRAVITY := 1500.0
const FALL_MULT := 1.12        # a bit heavier on the way down
const APEX_MULT := 0.6         # floaty apex while jump is held
const MAX_FALL := 640.0
const SPEED := 165.0
const ACCEL_GROUND := 2200.0
const DECEL_GROUND := 2800.0
const ACCEL_AIR := 1300.0
const DRAG_AIR := 500.0        # no input in the air
const ACCEL_LAUNCH := 650.0    # steering while flying from a pop
const DRAG_LAUNCH := 40.0
const JUMP_V := 425.0
const COYOTE := 0.1
const JUMP_POP_KEEP := 0.35     # share of jump speed a pop may add
const BUFFER := 0.12

# pop (used by level._do_pop)
const POP_V := 400.0           # kept for compatibility
const POP_UP := 540.0          # straight up (top of a tower)
const POP_SIDE := 330.0        # sideways (ends of a row)
const POP_LIFT := 300.0        # upward arc given to sideways pops
const POP_GROW := 0.16         # +16% per extra member
const LAUNCH_TIME := 0.5
const WINDUP := 0.1            # everyone holding: swell this long, then burst

var members: Array = []        # Blob
var level: Node
var no_stick := 0.0
var launch_t := 0.0
var flying := false            # launched by a pop, until landing
var tug := 0.0                 # 0..1 how hard members pull against each other
var _coyote := 0.0
var _buffer := 0.0
var _was_floor := true
var _shapes := {}              # Blob -> CollisionShape2D
var _trail: Array = []         # recent global positions while flying
var _fly_from := Vector2.ZERO
var _peak_y := 0.0
var _pull := {}                # Blob -> input x this frame
var _t := 0.0
var _dust_t := 0.0
var _hold_t := 0.0
var _charge := 0.0
var _tug_x := 0.0
var _tug_f := 0
var _ghosts: Array = []        # siblings from the same pop: no collision for a moment
var _home := {}                # Blob -> rest position in the clump (cell * SIZE)
var _seams: Node2D             # goo seams drawn over the bodies
var _last_hold := {}           # Blob -> time of the last real SOLTAR press
var _gather := 0.0             # time spent waiting for teammates' jump
var _held := {}              # Blob -> holding SOLTAR (Blob.holding only shows it when uncovered)
var _trail_fade := 0.0         # the flown arc lingers a moment after landing
var _aim := {}                 # Blob -> [points (global), landed]: where the pop will throw it
var _aim_a := 0.0
var _aim_key := []             # desempenho: the physics state the aim was simulated for
var draw_cells := {}           # desempenho: cells() taken once per drawn frame, for drawing only


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1 | 2
	floor_snap_length = 4.0
	safe_margin = 0.5


func add_member(b: Blob, local: Vector2) -> void:
	if b.get_parent():
		b.get_parent().remove_child(b)
	b.position = local
	b.rotation = 0.0
	_home[b] = local
	add_child(b)
	if _seams == null:
		_seams = Seams.new()
		_seams.clump = self
		_seams.z_index = 1
		add_child(_seams)
	var cs := CollisionShape2D.new()
	var r := RectangleShape2D.new()
	r.size = SHAPE
	cs.shape = r
	cs.position = local + Vector2(0, SHAPE_Y)
	add_child(cs)
	_shapes[b] = cs
	members.append(b)


func take_member(b: Blob) -> void:
	members.erase(b)
	if _shapes.has(b):
		_shapes[b].queue_free()
		_shapes.erase(b)
	b.position = _home.get(b, b.position)
	b.rotation = 0.0
	_home.erase(b)
	remove_child(b)


func can_stick() -> bool:
	return no_stick <= 0.0


func cells() -> Dictionary:
	var d := {}
	for m in members:
		d[Vector2i((_home.get(m, m.position) / SIZE).round())] = m
	return d


## Where a member really is (its cell), ignoring the visual sink/stretch offset.
func rest_pos(m: Blob) -> Vector2:
	return to_global(_home.get(m, m.position))


func centroid() -> Vector2:
	var c := Vector2.ZERO
	for m in members:
		c += rest_pos(m)
	return c / max(1, members.size())


## Siblings of one pop pass through each other until no_stick runs out,
## so inner members of a row are not blocked by the outer ones.
func ghost(others: Array) -> void:
	for o in others:
		if o != self:
			add_collision_exception_with(o)
			_ghosts.append(o)


## Called by the level right after a pop throws this (single) clump.
func launch(v: Vector2) -> void:
	velocity = v
	launch_t = LAUNCH_TIME
	flying = v.length() > 150.0
	_fly_from = global_position
	_peak_y = global_position.y
	_trail.clear()
	_trail.append(global_position)
	_trail_fade = 0.0
	_was_floor = false


## The throw each member gets from a pop (Blob -> Vector2). level._do_pop
## uses it, and so does the aim preview, so the dotted arc is the real one.
## Outer members fly the most; a tower's top goes up, a row's ends go out.
static func pop_plan(c: Clump) -> Dictionary:
	var out := {}
	var n := c.members.size()
	if n == 0:
		return out
	var cen := c.centroid()
	var k := 1.0 + POP_GROW * (n - 2)     # bigger clumps pop harder
	var far := 1.0
	for m in c.members:
		far = maxf(far, (c.rest_pos(m) - cen).length())
	for m in c.members:
		var d: Vector2 = c.rest_pos(m) - cen
		var reach := clampf(d.length() / far, 0.0, 1.0)
		var v := Vector2.ZERO
		if d.length() < 2.0:
			v = Vector2(0, -260.0)              # centre of a row: a little hop
		else:
			var u := d.normalized()
			var up := maxf(-u.y, 0.0)
			var side := absf(u.x)
			v.x = u.x * POP_SIDE * reach
			v.y = -(up * POP_UP + side * POP_LIFT * (1.0 if u.y < 0.35 else 0.5)) * reach
		v *= k
		v.x += c.velocity.x
		# keep some of an upward jump, never shove down; capped so jump+pop
		# at the same instant is not a super throw
		v.y += maxf(minf(c.velocity.y, 0.0), -JUMP_V * JUMP_POP_KEEP)
		out[m] = v
	return out


## Fly a launch the way _physics_process will (steering with `dir`), against
## the level's tiles and closed gates. Returns [points, landed].
func _simulate(p: Vector2, v: Vector2, dir: float) -> Array:
	var pts := PackedVector2Array([p])
	var dt := 1.0 / 60.0
	var hb := SHAPE * 0.5
	var target := dir * SPEED
	var wd: Wind = level.get("wind") if level != null else null   # capitulo2: vento
	for i in 110:
		if dir == 0.0:
			v.x = move_toward(v.x, 0.0, DRAG_LAUNCH * dt)
		elif signf(dir) == signf(v.x) and absf(v.x) > absf(target):
			v.x = move_toward(v.x, target, DRAG_LAUNCH * dt)
		else:
			v.x = move_toward(v.x, target, ACCEL_LAUNCH * dt)
		var g := GRAVITY
		if v.y >= 0.0:
			g *= FALL_MULT
			if absf(v.y) < 70.0:
				g *= APEX_MULT
		v.y = minf(v.y + g * dt, MAX_FALL)
		if wd != null:
			v = wd.lone(p, v, dt, g)   # capitulo2: the arc bends with the wind like the throw
		var nx := p + Vector2(v.x * dt, 0.0)
		if _solid_box(nx + Vector2(0, SHAPE_Y), hb):
			v.x = 0.0
		else:
			p = nx
		var ny := p + Vector2(0.0, v.y * dt)
		if _solid_box(ny + Vector2(0, SHAPE_Y), hb):
			if v.y > 0.0:
				pts.append(p)
				return [pts, true]
			v.y = 0.0
		else:
			p = ny
		pts.append(p)
		if level != null and p.y > level.bounds.end.y + 48.0:
			break
	return [pts, false]


func _solid_box(c: Vector2, hb: Vector2) -> bool:
	if level == null:
		return false
	var grid: PackedStringArray = level.grid
	var x0 := int(floor((c.x - hb.x) / SIZE))
	var x1 := int(floor((c.x + hb.x - 0.01) / SIZE))
	var y0 := int(floor((c.y - hb.y) / SIZE))
	var y1 := int(floor((c.y + hb.y - 0.01) / SIZE))
	for y in range(y0, y1 + 1):
		if y < 0 or y >= grid.size():
			continue
		var row: String = grid[y]
		for x in range(x0, x1 + 1):
			if x < 0 or x >= row.length():
				continue
			var ch := row[x]
			if ch == "#":
				return true
			if ch >= "A" and ch <= "D":
				var gt = level.gates.get(ch.to_lower())
				if gt != null and float(gt.open) < 0.5:
					return true
	return false


## While anyone holds SOLTAR, show where each member would be thrown: a
## marching dotted arc that bends with the stick, ending on a landing mark.
func _update_aim(holders: int) -> void:
	# desempenho: the arcs only change when the physics does. Simulated once
	# per physics tick (110 steps per member), not once per drawn frame
	var key := [Engine.get_physics_frames(), holders, members.size(), global_position, velocity, flying]
	if key == _aim_key:
		return
	_aim_key = key
	_aim.clear()
	var n := members.size()
	if flying and n == 1 and level != null and velocity.y < 120.0:
		# mid-flight the rest of the arc and the landing mark stay up, so the
		# throw reads from take-off to touchdown (and steering bends it live)
		_aim_a = 0.6
		var m: Blob = members[0]
		_aim[m] = _simulate(global_position, velocity, _pull.get(m, 0.0))
		return
	if n < 2 or holders == 0 or level == null:
		_aim_a = 0.0
		return
	_aim_a = clampf(0.45 + 0.55 * float(holders) / n, 0.0, 1.0)
	var plan := Clump.pop_plan(self)
	for m in members:
		var v: Vector2 = plan[m]
		if v.length() < 200.0:
			continue
		_aim[m] = _simulate(rest_pos(m), v, _pull.get(m, 0.0))


func _physics_process(dt: float) -> void:
	if Net.puppet:   # online hook: on a client the host moves this clump (scripts/net_puppet.gd)
		return
	if level == null or level.frozen:
		return
	_t += dt
	no_stick = maxf(0.0, no_stick - dt)
	if no_stick <= 0.0 and not _ghosts.is_empty():
		for o in _ghosts:
			if is_instance_valid(o):
				remove_collision_exception_with(o)
		_ghosts.clear()
	launch_t = maxf(0.0, launch_t - dt)
	var n := members.size()

	# --- gather input from whoever controls each member -------------------
	var sumx := 0.0
	var controlled := 0
	var jumpers := 0
	var jump_hit := false
	var all_hold := n >= 2
	var any_jump_held := false
	var pos_pull := 0.0
	var neg_pull := 0.0
	_pull.clear()
	for m in members:
		var slot: int = Game.controller_of(m.idx)
		var hold := false
		if slot >= 0:
			controlled += 1
			var ax: float = Inp.axis_x(slot)
			sumx += ax
			_pull[m] = ax
			if ax > 0.0:
				pos_pull += ax
			elif ax < 0.0:
				neg_pull -= ax
			if Inp.pressed(slot, "jump"):
				jumpers += 1
				any_jump_held = true
			if Inp.just(slot, "jump"):
				jump_hit = true
			hold = Inp.pressed(slot, "soltar")
			# bigger rooms: a press keeps counting for a moment (Balance)
			if hold:
				_last_hold[m] = _t
			elif _t - float(_last_hold.get(m, -99.0)) < Balance.hold_grace():
				hold = true
		m.holding = hold and n >= 2
		if not hold:
			all_hold = false

	var frac := 0.0
	if Game.solo:
		# solo: the active character speaks for the whole clump
		if controlled > 0:
			frac = 1.0 if jumpers > 0 else 0.0
			all_hold = n >= 2 and _active_holds()
			for m in members:
				m.holding = all_hold or (m.active and m.holding)
		else:
			all_hold = false
	else:
		frac = float(jumpers) / n
	# a covered member's hold marker would sit on the face above it: the
	# seams overlay draws that one beside the body instead
	var cl0 := cells()
	_held.clear()
	for m in members:
		_held[m] = m.holding
		if m.holding and cl0.has(Vector2i((_home[m] / SIZE).round()) + Vector2i(0, -1)):
			m.holding = false

	if all_hold:
		if _charge == 0.0:
			Sfx.play("carga", 1.0 + 0.1 * n, -6.0)
		_charge += dt
		if _charge >= WINDUP:
			level.request_pop(self)
			return
	else:
		_charge = 0.0

	# --- tug of war: both sides pull, the clump strains in place -----------
	var was_tug := tug > 0.5
	tug = move_toward(tug, 1.0 if minf(pos_pull, neg_pull) > 0.3 else 0.0, dt * 6.0)
	if tug > 0.5 and not was_tug:
		_tug_x = global_position.x
		_tug_f = Game.frame
		Game.log_event("cabo de guerra: %d puxando" % _pull.size())
	elif tug <= 0.5 and was_tug:
		Game.log_event("cabo de guerra acabou: %.2f casas em %d quadros" % [(global_position.x - _tug_x) / SIZE, Game.frame - _tug_f])

	# --- horizontal --------------------------------------------------------
	var dir := clampf(sumx, -1.0, 1.0)
	var speed := SPEED * (1.0 - 0.07 * (n - 1))
	var on_floor := is_on_floor()
	var target := dir * speed
	if on_floor:
		var a := ACCEL_GROUND if dir != 0.0 else DECEL_GROUND
		if dir != 0.0 and velocity.x != 0.0 and signf(dir) != signf(velocity.x):
			a = DECEL_GROUND * 1.3      # snappy turnaround
		velocity.x = move_toward(velocity.x, target, a * dt)
	else:
		var launching := flying or launch_t > 0.0
		if dir == 0.0:
			velocity.x = move_toward(velocity.x, 0.0, (DRAG_LAUNCH if launching else DRAG_AIR) * dt)
		elif signf(dir) == signf(velocity.x) and absf(velocity.x) > absf(target):
			# already faster than run speed: keep the momentum from a pop
			velocity.x = move_toward(velocity.x, target, DRAG_LAUNCH * dt)
		else:
			velocity.x = move_toward(velocity.x, target, (ACCEL_LAUNCH if launching else ACCEL_AIR) * dt)
	if tug > 0.0:
		for m in members:
			var p: float = _pull.get(m, 0.0)
			if p != 0.0:
				m.face = signf(p)
	elif dir != 0.0:
		for m in members:
			m.face = signf(dir)

	# --- vertical ----------------------------------------------------------
	if on_floor:
		_coyote = COYOTE
	else:
		_coyote -= dt
	if jump_hit:
		_buffer = BUFFER
	else:
		_buffer -= dt
	# co-op: when only some members pressed, wait a moment for the rest so
	# "everyone jumps together" does not need the same 16 ms frame
	var wait := false
	if _buffer <= 0.0:
		_gather = 0.0
	if _buffer > 0.0 and _coyote > 0.0 and not Game.solo and n >= 2 and jumpers < n:
		_gather += dt
		wait = _gather < Balance.jump_gather()
		if wait:
			_buffer = maxf(_buffer, dt * 2.0)
			_coyote = maxf(_coyote, dt * 2.0)
	if _buffer > 0.0 and _coyote > 0.0 and not wait:
		_gather = 0.0
		var f := maxf(frac, 1.0 / n)
		velocity.y = -JUMP_V * (0.55 + 0.45 * f)
		_buffer = 0.0
		_coyote = 0.0
		for m in members:
			m.kick(Vector2(0.72, 1.32))
		_dust(Vector2(0, SIZE * 0.5), 5, 70.0)
		level.sfx("pulo", 1.0 - 0.06 * (n - 1) + 0.1 * f, -2.0)
	# capitulo2: vento — one query, the push depends only on where the members are and how many
	var wind_a: Vector2 = level.wind.push(self) if level.get("wind") != null else Vector2.ZERO
	var g := GRAVITY
	if velocity.y < 0.0:
		if not any_jump_held and launch_t <= 0.0 and not flying and wind_a.y > -GRAVITY:
			g *= 2.6                  # short hop when jump is released
		elif absf(velocity.y) < 70.0 and any_jump_held:
			g *= APEX_MULT
	else:
		g *= FALL_MULT
		if absf(velocity.y) < 70.0 and (any_jump_held or flying):
			g *= APEX_MULT
	velocity.y = minf(velocity.y + g * dt, MAX_FALL)
	if wind_a != Vector2.ZERO:
		velocity = level.wind.affect(self, velocity, wind_a, dt, g)   # capitulo2: vento

	var fall_v := velocity.y
	move_and_slide()
	on_floor = is_on_floor()

	if flying:
		_peak_y = minf(_peak_y, global_position.y)
		_trail.append(global_position)
		if _trail.size() > 120:
			_trail.pop_front()

	# --- landing -----------------------------------------------------------
	if on_floor and not _was_floor:
		var s := clampf(fall_v / MAX_FALL, 0.15, 1.0)
		if flying:
			s = maxf(s, 0.6)          # a thrown body always lands with a splat
			if level != null:
				fx(level).punch(global_position, 0.05 + 0.05 * s, 0.03)
		for m in members:
			m.kick(Vector2(1.0 + 0.45 * s, 1.0 - 0.38 * s))
		if level != null and s > 0.2:
			level.sfx("pousou", 1.1 - 0.3 * s - 0.05 * (members.size() - 1), lerpf(-12.0, 0.0, s))
		if s > 0.35:
			_dust(Vector2(0, SIZE * 0.5), int(4 + 8 * s), 60.0 + 90.0 * s)
		if flying:
			_log_flight()
			_trail_fade = 0.7
			_trail.append(global_position)
		flying = false
	_was_floor = on_floor

	# --- stick on touch ----------------------------------------------------
	for i in get_slide_collision_count():
		var c := get_slide_collision(i)
		var other := c.get_collider()
		if other is Clump and other != self and can_stick() and other.can_stick():
			level.request_merge(self, other)


## Is this member pulling away from the rest of the clump (true tug) or
## shoving into it?
func _outward(m: Blob, pl: float) -> bool:
	var cx := 0.0
	for o in members:
		cx += _home[o].x
	cx /= members.size()
	var side: float = _home[m].x - cx
	return side == 0.0 or signf(side) == signf(pl)


func _log_flight() -> void:
	var dx := (global_position.x - _fly_from.x) / SIZE
	var up := (_fly_from.y - _peak_y) / SIZE
	var tile := Vector2i((global_position / SIZE).floor())
	var who := ""
	for m in members:
		who += str(m.idx)
	Game.log_event("pousou: %s na casa %d,%d (voou %.1f casas de lado, subiu %.1f)" % [who, tile.x, tile.y, dx, up])


func _active_holds() -> bool:
	for m in members:
		if m.active:
			return Inp.pressed(0, "soltar")
	return false


func _process(dt: float) -> void:
	draw_cells = cells()   # desempenho: one map per frame for the pose, the seams and the blobs
	var n := members.size()
	var holders := 0
	for m in members:
		if _held.get(m, false):
			holders += 1
	if n >= 2 and holders > 0:
		_hold_t += dt
		if level != null:
			fx(level).lean(centroid(), 0.05 + 0.06 * float(holders) / n)
	else:
		_hold_t = 0.0
	_pose(dt, holders)
	_update_aim(holders)
	if not flying and _trail_fade > 0.0:
		_trail_fade -= dt
		if _trail_fade <= 0.0:
			_trail.clear()
	# tug of war: dust at the pullers' feet
	if tug > 0.05:
		_dust_t -= dt
		if _dust_t <= 0.0 and is_on_floor() and level != null:
			_dust_t = 0.09
			for m in members:
				var p: float = _pull.get(m, 0.0)
				if p != 0.0:
					var sd := signf(p) if _outward(m, p) else -signf(p)
					fx(level).dust(m.global_position + Vector2(sd * 10, SIZE * 0.5), 2, 60.0, sd)
	# desempenho: redraw only when the picture changes. What this node draws
	# (aim, trail, tug marks) follows the physics clock, except the trail
	# fading after a landing; the seams follow the bodies (see Look.q)
	var busy := flying or _trail_fade > 0.0 or not _aim.is_empty() or tug > 0.05
	if busy != _drew or (busy and (_t != _drawn_t or _trail_fade > 0.0)):
		queue_redraw()
	_drew = busy
	_drawn_t = _t
	if _seams:
		_seam_dt = dt
		var look := _seam_look()
		if look != _seams_look:
			_seams_look = look
			_seams.queue_redraw()


var _drew := false
var _drawn_t := -1.0
var _seams_look: Array = []
var _seam_dt := 0.0


## Everything the seams depend on (see Seams._draw).
func _seam_look() -> Array:
	if members.size() < 2:
		return []
	var out: Array = [_t, tug]
	for m in members:
		out.append(m._qs)
		out.append(Look.qv(m.position, 32.0, _seam_dt))
		out.append(_held.get(m, false))
	return out


## Living bodies: every frame each member springs toward a pose that reads
## the physics. The carrier of a tower flattens under the load and the ones
## on top sink into it; a thrown body stretches along its flight; a tug pulls
## the pair apart at the seam; holding SOLTAR coils everyone like a spring.
## Kicks (landing, merge, pop) still override the pose and spring back to it.
func _pose(dt: float, holders: int) -> void:
	var n := members.size()
	var a := clampf(dt * 12.0, 0.0, 0.9)    # Blob eases squash back to 1 at this rate
	var gain := a / (1.0 - a)                # ...so feeding this makes the pose its rest
	var cl := draw_cells
	var air := not is_on_floor()
	var charge := clampf(_charge / WINDUP, 0.0, 1.0) if holders > 0 else 0.0
	var coil := 0.0
	if n >= 2 and holders > 0:
		coil = 0.35 * float(holders) / n + 0.65 * charge
	var h := SIZE * 0.5
	for m in members:
		var c: Vector2i = Vector2i((_home[m] / SIZE).round())
		var load := 0
		var k := c + Vector2i(0, -1)
		while cl.has(k):
			load += 1
			k.y -= 1
		var under := cl.has(c + Vector2i(0, 1))
		var p := Vector2.ONE
		if load > 0:
			# carrying: flatter and wider, more with every body stacked on top
			var w := 0.1 + 0.05 * minf(load - 1, 3)
			p += Vector2(w * 1.15, -w)
		if n >= 2:
			# goo is alive: a slow breathing wobble while stuck
			var wob := sin(_t * 5.5 + c.x * 1.3 + c.y * 0.9) * 0.03
			p += Vector2(wob, -wob)
		if coil > 0.0 and _held.get(m, false):
			# coiling for the pop: carriers squash hard, the top crouches
			var q := sin(_hold_t * 40.0 + c.x) * 0.025
			if load > 0:
				p += Vector2(0.16 * coil + q, -0.17 * coil - q)
			elif under:
				p += Vector2(0.12 * coil + q, -0.12 * coil - q)
			else:
				p += Vector2(0.1 * coil + q, -0.1 * coil - q)
		if air:
			var up := clampf(-velocity.y / 520.0, -1.0, 1.0)
			if up > 0.0:
				p += Vector2(-0.2 * up, 0.28 * up)    # rising: long and thin
			else:
				p += Vector2(-0.08 * -up, 0.1 * -up)  # falling: slightly long
			if flying:
				var hs := clampf(absf(velocity.x) / 420.0, 0.0, 1.0)
				p += Vector2(0.14 * hs, -0.08 * hs)
		elif tug > 0.05:
			var pl: float = _pull.get(m, 0.0)
			if pl != 0.0:
				var j := Look.rng.randf_range(-0.03, 0.03) * tug
				if _outward(m, pl):
					p += Vector2(0.12 * tug + j, -0.1 * tug - j)   # straining away
				else:
					p += Vector2(-0.1 * tug + j, 0.1 * tug - j)    # shoving into the seam
		elif n == 1:
			# running: a light bounce in the stride
			var run := clampf(absf(velocity.x) / SPEED, 0.0, 1.0)
			var bob := absf(sin(_t * 15.0)) * 0.07 * run
			p += Vector2(-bob, bob)
		m.squash += (p - Vector2.ONE) * gain
		# lean: a lone body tilts into its motion
		var lean := 0.0
		if n == 1:
			if air:
				lean = clampf(velocity.x / 1100.0, -0.3, 0.3)
			else:
				lean = clampf(velocity.x / SPEED, -1.0, 1.0) * 0.07
		elif tug > 0.05 and not air:
			lean = -signf(_pull.get(m, 0.0)) * 0.14 * tug   # dig in and lean into the pull
		m.rotation = lerp_angle(m.rotation, lean, clampf(dt * 14.0, 0.0, 1.0))
	# bodies on top sink into (or ride up on) whatever carries them,
	# and a tug drags each puller away from the seam
	for m in members:
		var c: Vector2i = Vector2i((_home[m] / SIZE).round())
		var dy := 0.0
		var k := c + Vector2i(0, 1)
		while cl.has(k):
			dy += 2.0 * h * (1.0 - cl[k].squash.y)
			k.y += 1
		var dx := 0.0
		if tug > 0.05:
			var pl: float = _pull.get(m, 0.0)
			if pl != 0.0:
				dx = signf(pl) * (6.0 if _outward(m, pl) else 1.0) * tug
		m.position = _home[m] + Vector2(dx, clampf(dy, -8.0, 10.0))


func _dust(local: Vector2, count: int, spd: float) -> void:
	if level != null:
		fx(level).dust(global_position + local, count, spd, 0.0)


func _draw() -> void:
	_draw_aim()
	# launch trail: the whole flown arc as goo drops from the take-off splat,
	# with fading ghosts close behind the body; it lingers after landing
	if (flying or _trail_fade > 0.0) and _trail.size() > 1 and members.size() > 0:
		var col: Color = members[0].color
		var fade := 1.0 if flying else clampf(_trail_fade / 0.7, 0.0, 1.0)
		var dark := col.darkened(0.35)
		var from := to_local(_trail[0])
		draw_set_transform(from + Vector2(0, SIZE * 0.5), 0.0, Vector2(1.0, 0.35))
		Look.dot(self, Vector2.ZERO, 13.0, Color(dark, 0.35 * fade), false)   # desempenho: was draw_circle
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		var last := _trail.size() - 1
		var box := Rect2(from, Vector2.ZERO)   # desempenho: one clear rect around all drops
		for i in range(0, last, 3):
			var p := to_local(_trail[i])
			box = box.expand(p)
			Look.dot(self, p, 3.6, Color(dark, 0.7 * fade), false)
			Look.dot(self, p, 2.2, Color(col.lightened(0.2), 0.9 * fade), false)
		if flying:
			for j in range(1, mini(7, _trail.size())):
				var a := 1.0 - float(j) / 7.0
				var p := to_local(_trail[last - j])
				box = box.expand(p)
				Look.dot(self, p, 9.0 * a + 2.0, Color(col, 0.28 * a), false)
		draw_rect(box.grow(SIZE), Color(0, 0, 0, 0))
	var st := tug
	# tug: strain marks behind each puller
	if st > 0.05:
		for m in members:
			var p: float = _pull.get(m, 0.0)
			if p == 0.0 or _outward(m, p):
				continue   # pulling apart: the thinning seam tells it
			var back: Vector2 = m.position + Vector2(-signf(p) * 17, -2)
			var c := Color(m.color.darkened(0.4), 0.85 * st)
			for i in 3:
				var y := -6.0 + i * 6.0
				var l := (6.0 + 3.0 * sin(_t * 30.0 + i * 2.0)) * st
				draw_line(back + Vector2(0, y), back + Vector2(-signf(p) * l, y), c, 2.0)


func _draw_aim() -> void:
	if _aim.is_empty():
		return
	var march := int(_t * 20.0) % 4
	for m in _aim.keys():
		if not is_instance_valid(m):
			continue
		var pts: PackedVector2Array = _aim[m][0]
		var landed: bool = _aim[m][1]
		var col: Color = m.color
		var dark := col.darkened(0.4)
		var cnt := pts.size()
		var box := Rect2(to_local(pts[0]), Vector2.ZERO)   # desempenho: one clear rect around the arc
		for i in range(6 + march, cnt - 2, 4):
			var k := float(i) / cnt
			var a := _aim_a * (1.0 - 0.35 * k)
			var p := to_local(pts[i])
			box = box.expand(p)
			Look.dot(self, p, 4.2, Color(dark, 0.8 * a), false)
			Look.dot(self, p, 2.8, Color(Color.WHITE.lerp(col, 0.35), a), false)
		draw_rect(box.grow(8.0), Color(0, 0, 0, 0))
		var end := to_local(pts[cnt - 1])
		if landed:
			# landing mark: a flattened ring of goo where the feet will hit
			var foot := end + Vector2(0, SIZE * 0.5)
			draw_set_transform(foot, 0.0, Vector2(1.0, 0.38))
			draw_arc(Vector2.ZERO, 13.0, 0, TAU, 28, Color(dark, 0.9 * _aim_a), 4.0)
			draw_arc(Vector2.ZERO, 13.0, 0, TAU, 28, Color(col, _aim_a), 2.0)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			draw_line(foot + Vector2(0, -5), foot + Vector2(0, -16), Color(dark, 0.8 * _aim_a), 2.0)
			Look.tri(self, foot + Vector2(0, -2), foot + Vector2(-4, -8), foot + Vector2(4, -8), Color(dark, 0.9 * _aim_a))  # desempenho: was draw_colored_polygon


# --- goo seams -----------------------------------------------------------------

## Drawn over the bodies: where two members join, the goo fuses into one
## seam. Under a load the seam bulges out sideways; in a tug it thins into a
## pinched neck as the pair is dragged apart.
class Seams extends Node2D:
	var clump: Clump

	func _draw() -> void:
		if clump == null:
			return
		var cl: Dictionary = clump.draw_cells if not clump.draw_cells.is_empty() else clump.cells()
		var h := SIZE * 0.5
		var t: float = clump._t
		for k in cl.keys():
			var m: Blob = cl[k]
			var dn: Vector2i = k + Vector2i(0, 1)
			if cl.has(dn):
				var o: Blob = cl[dn]
				var join_y: float = o.position.y + h - 2.0 * h * o.squash.y
				var x: float = (m.position.x + o.position.x) * 0.5
				var hw: float = h * maxf(m.squash.x, o.squash.x)
				var press := clampf(o.squash.x - 1.0, 0.0, 0.5)
				var bulge := 1.0 + 13.0 * press + sin(t * 7.0 + k.x) * 0.6
				var hh := 3.0 + 4.0 * press
				_seam(Vector2(x, join_y), hw + bulge, hh, false, m.color, o.color, t, true)
			var rt: Vector2i = k + Vector2i(1, 0)
			if cl.has(rt):
				var o: Blob = cl[rt]
				var re: float = m.position.x + h * m.squash.x
				var le: float = o.position.x - h * o.squash.x
				var gap := maxf(le - re, 0.0)
				var sy := minf(m.squash.y, o.squash.y) * h
				var bottom := minf(m.position.y, o.position.y) + h
				var len := sy * (1.0 - 0.5 * clampf(gap / 8.0, 0.0, 1.0)) - 1.0
				var cy := bottom - sy
				if gap > 1.0:
					# pulled apart: an hourglass neck of goo between the two
					var ha := sy * 0.72
					var hm := maxf(ha - gap * 0.42, 3.5)
					var mx := (re + le) * 0.5
					var cm := m.color.lerp(o.color, 0.5)
					var edge := cm.darkened(0.45)
					var top := PackedVector2Array([Vector2(re - 3, cy - ha), Vector2(mx, cy - hm), Vector2(le + 3, cy - ha)])
					var bot := PackedVector2Array([Vector2(re - 3, cy + ha), Vector2(mx, cy + hm), Vector2(le + 3, cy + ha)])
					draw_polygon(PackedVector2Array([top[0], top[1], top[2], bot[2], bot[1], bot[0]]),
						PackedColorArray([m.color, cm, o.color, o.color, cm, m.color]))
					draw_polyline(top, edge, 2.0)
					draw_polyline(bot, edge, 2.0)
					continue
				_seam(Vector2((re + le) * 0.5, cy), maxf(len, 4.0), 2.5 + gap * 0.5, true, m.color, o.color, t, false)
		# hold markers of covered members, beside the body
		for k in cl.keys():
			var m: Blob = cl[k]
			if not clump._held.get(m, false) or not cl.has(k + Vector2i(0, -1)):
				continue
			var side := -1.0 if not cl.has(k + Vector2i(-1, 0)) else (1.0 if not cl.has(k + Vector2i(1, 0)) else 0.0)
			if side == 0.0:
				continue
			var at: Vector2 = m.position + Vector2(side * (h * m.squash.x + 9.0), h - h * m.squash.y)
			draw_arc(at, 5.0, 0, TAU, 16, Color.WHITE, 2.0)
			Look.dot(self, at, 3.2, m.color.darkened(0.2), false)   # inside the ring's box

	## Capsule along u (horizontal, or vertical when `vert`), first half in
	## colour a (top / left side), second half in b, a wavy join line between.
	# desempenho: the four quarter circles of a seam, as unit points built
	# once (each seam scales and places them with one native transform), and
	# the fan that fills one half (it is convex: no triangulation per frame)
	static var _quarters: Array = []
	static var _fan := PackedInt32Array()

	static func _unit_quarters() -> Array:
		if _quarters.is_empty():
			for q in 4:
				var a0 := PI * (1.0 + 0.5 * q)   # PI, 1.5 PI, 2 PI (= 0), 2.5 PI (= 0.5 PI)
				var pts := PackedVector2Array()
				for i in 9:
					var ang := fmod(a0, TAU) + PI * 0.5 * i / 8.0
					pts.append(Vector2(cos(ang), sin(ang)))
				_quarters.append(pts)
			for i in range(1, 17):
				_fan.append_array([0, i, i + 1])
		return _quarters

	func _seam(c: Vector2, hw: float, hh: float, vert: bool, a: Color, b: Color, t: float, ends: bool) -> void:
		var r := minf(hh, hw)
		var lc := -hw + r
		var rc := hw - r
		var q := _unit_quarters()
		# seam frame -> clump: across the join, or turned a quarter for a side seam
		var to := Transform2D(Vector2(0, 1), Vector2(1, 0), c) if vert else Transform2D(0.0, c)
		var on_l := to * Transform2D(Vector2(r, 0), Vector2(0, r), Vector2(lc, 0))
		var on_r := to * Transform2D(Vector2(r, 0), Vector2(0, r), Vector2(rc, 0))
		var first: PackedVector2Array = on_l * (q[0] as PackedVector2Array)
		first.append_array(on_r * (q[1] as PackedVector2Array))
		var second: PackedVector2Array = on_r * (q[2] as PackedVector2Array)
		second.append_array(on_l * (q[3] as PackedVector2Array))
		var edge := a.lerp(b, 0.5).darkened(0.45)
		if ends:
			# outline only the bulges that poke out past the bodies
			draw_arc(_map(c, Vector2(lc, 0), vert), r + 0.8, PI * 0.5, PI * 1.5, 10, edge, 2.0)
			draw_arc(_map(c, Vector2(rc, 0), vert), r + 0.8, -PI * 0.5, PI * 0.5, 10, edge, 2.0)
		# both halves in ONE triangle list (each list is a polygon Godot uploads
		# per draw; the triangles and their order are the same as two lists)
		var n := first.size()
		first.append_array(second)
		var cols := PackedColorArray()
		cols.resize(n * 2)
		cols.fill(a)
		for i in range(n, n * 2):
			cols[i] = b
		RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), _fan2(n), first, cols)
		var line := PackedVector2Array()
		var steps := 10
		for i in steps + 1:
			var u := lerpf(lc - r * 0.4, rc + r * 0.4, float(i) / steps)
			line.append(Vector2(u, sin(u * 0.45 + t * 6.0) * 0.9))
		draw_polyline(to * line, Color(a.lerp(b, 0.5).darkened(0.3), 0.6), 1.5)

	static var _fans := {}

	## The fan of one half, then the same fan over the second half's points.
	static func _fan2(n: int) -> PackedInt32Array:
		if not _fans.has(n):
			var idx := PackedInt32Array(_fan)
			for i in _fan:
				idx.append(i + n)
			_fans[n] = idx
		return _fans[n]

	func _map(c: Vector2, p: Vector2, vert: bool) -> Vector2:
		return c + (Vector2(p.y, p.x) if vert else p)


# --- effects -----------------------------------------------------------------

## One shared effects node per level: dust, goo drops, pop rings, shake.
static func fx(lv: Node) -> Fx:
	var f: Node = lv.get_node_or_null("GrudeFx")
	if f == null:
		f = Fx.new()
		f.name = "GrudeFx"
		f.z_index = 5
		lv.add_child(f)
	return f


class Fx extends Node2D:
	var parts: Array = []    # {p, v, life, max, col, r, g}
	var rings: Array = []    # {p, life, max, col, r}
	var strands: Array = []  # {a, b, life, max, ca, cb}: goo that stretches and snaps after a pop
	var shake := 0.0
	# camera feel, layered on top of the level camera: leans in while a clump
	# charges a pop, punches in on the burst, then eases back out.
	var _punch := 0.0
	var _hold := 0.0
	var _lean := 0.0
	var _lean_req := 0.0
	var _lean_at := Vector2.ZERO
	var _focus := Vector2.ZERO
	var _has_focus := false
	var _applied := 1.0
	var _drew := false

	func _ready() -> void:
		process_physics_priority = -50   # undo our zoom before the level camera runs

	## Burst of zoom toward a point (pop, merge). Strongest request wins.
	func punch(at: Vector2, amount: float, hold: float = 0.1) -> void:
		if amount >= _punch * 0.8 or not _has_focus:
			_focus = at
		_has_focus = true
		_punch = maxf(_punch, amount)
		_hold = maxf(_hold, hold)

	## Ask for a lean-in this frame (charging clump).
	func lean(at: Vector2, amount: float) -> void:
		if amount > _lean_req:
			_lean_req = amount
			_lean_at = at

	func _physics_process(_dt: float) -> void:
		var cam := get_viewport().get_camera_2d()
		if cam and _applied != 1.0:
			cam.zoom /= _applied
			_applied = 1.0

	func dust(at: Vector2, count: int, spd: float, side: float) -> void:
		for i in count:
			var dir := Vector2(Look.rng.randf_range(-1.0, 1.0), Look.rng.randf_range(-0.6, -0.1))
			if side != 0.0:
				dir.x = absf(dir.x) * side
			parts.append({"p": at + Vector2(Look.rng.randf_range(-8, 8), 0), "v": dir * spd * Look.rng.randf_range(0.5, 1.0),
				"life": 0.0, "max": Look.rng.randf_range(0.25, 0.45), "col": Color("c9b79c"), "r": Look.rng.randf_range(2.5, 4.5), "g": -40.0})

	func goo(at: Vector2, col: Color, count: int, spd: float) -> void:
		for i in count:
			var a := Look.rng.randf() * TAU
			parts.append({"p": at, "v": Vector2(cos(a), sin(a) - 0.5) * spd * Look.rng.randf_range(0.4, 1.0),
				"life": 0.0, "max": Look.rng.randf_range(0.35, 0.6), "col": col, "r": Look.rng.randf_range(2.0, 3.5), "g": 700.0})

	## A goo strand between two bodies that just popped apart: it stretches
	## thin as they fly and snaps into drops.
	func strand(a: Node2D, b: Node2D, ca: Color, cb: Color) -> void:
		strands.append({"a": a, "b": b, "life": 0.0, "max": 0.2, "ca": ca, "cb": cb})

	func _strand_ends(s: Dictionary) -> Array:
		var pa: Vector2 = s.a.global_position
		var pb: Vector2 = s.b.global_position
		var d := pb - pa
		var u := d.normalized() if d.length() > 0.1 else Vector2.UP
		return [pa + u * 8.0, pb - u * 8.0]

	## Expanding ring. `start` is the first radius as a fraction of r (a pop
	## ring starts outside the bodies so it never covers them).
	func ring(at: Vector2, col: Color, r: float, width: float = 5.0, start: float = 0.4) -> void:
		rings.append({"p": at, "life": 0.0, "max": 0.3, "col": col, "r": r, "w": width, "s": start})

	func _process(dt: float) -> void:
		for q in parts:
			q.life += dt
			q.v.y += q.g * dt
			q.v *= 1.0 - 2.5 * dt
			q.p += q.v * dt
		parts = parts.filter(func(q): return q.life < q.max)
		for r in rings:
			r.life += dt
		rings = rings.filter(func(r): return r.life < r.max)
		var keep: Array = []
		for s in strands:
			s.life += dt
			if not is_instance_valid(s.a) or not is_instance_valid(s.b):
				continue
			var e := _strand_ends(s)
			if s.life >= s.max or e[0].distance_to(e[1]) > 96.0:
				goo((e[0] + e[1]) * 0.5, s.ca.lerp(s.cb, 0.5), 5, 110.0)
				continue
			keep.append(s)
		strands = keep
		# zoom feel
		if _hold > 0.0:
			_hold -= dt
		else:
			_punch = move_toward(_punch, 0.0, dt * (0.25 + _punch * 0.9))
		var want := _lean_req
		_lean_req = 0.0
		_lean = move_toward(_lean, want, dt * (0.9 if want > _lean else 0.6))
		if _lean > 0.0 and _punch <= 0.0:
			_focus = _focus.lerp(_lean_at, clampf(dt * 8.0, 0.0, 1.0)) if _has_focus else _lean_at
			_has_focus = true
		var f := 1.0 + _punch + _lean
		var cam := get_viewport().get_camera_2d()
		if cam:
			if _applied != 1.0:
				cam.zoom /= _applied
			var zb := cam.zoom
			cam.zoom *= f
			_applied = f
			var off := Vector2.ZERO
			if f > 1.0 and _has_focus:
				var c := cam.global_position
				var shrink := 1.0 - 1.0 / f
				off.x = (_focus.x - c.x) * shrink
				# vertically the floor line stays put on screen and the view grows
				# upward, unless that would lose the action off the top
				var half := get_viewport_rect().size.y * 0.5 / zb.y
				var floor_y := c.y + half
				var lv := get_parent()
				if lv and "bounds" in lv and lv.bounds.size != Vector2.ZERO:
					floor_y = minf(floor_y, lv.bounds.end.y)
				off.y = (floor_y - c.y) * shrink
				var top := c.y + off.y - half / f
				if _focus.y - 64.0 < top:
					off.y = maxf(off.y - (top - (_focus.y - 64.0)), (_focus.y - c.y) * shrink)
			else:
				_has_focus = false
			if shake > 0.0:
				off += Vector2(Look.rng.randf_range(-1, 1), Look.rng.randf_range(-1, 1)) * shake
				shake = move_toward(shake, 0.0, dt * 30.0)
			cam.offset = off
		# desempenho: redraw while there is something to show (and once more to clear it)
		var busy := not (parts.is_empty() and rings.is_empty() and strands.is_empty())
		if busy or _drew:
			queue_redraw()
		_drew = busy

	func _draw() -> void:
		for s in strands:
			var e := _strand_ends(s)
			var a: Vector2 = e[0]
			var b: Vector2 = e[1]
			var d := b - a
			var nrm := Vector2(-d.y, d.x).normalized() if d.length() > 0.1 else Vector2.RIGHT
			var k: float = s.life / s.max
			var w0 := 8.0 * (1.0 - 0.5 * k)
			var wm := maxf(4.5 * (1.0 - k) - d.length() * 0.025, 0.8)
			var mid := (a + b) * 0.5
			var ca: Color = s.ca
			var cb: Color = s.cb
			var cm := ca.lerp(cb, 0.5)
			draw_polygon(PackedVector2Array([a + nrm * w0, mid + nrm * wm, b + nrm * w0, b - nrm * w0, mid - nrm * wm, a - nrm * w0]),
				PackedColorArray([ca, cm, cb, cb, cm, ca]))
		for r in rings:
			var k: float = r.life / r.max
			var rad: float = r.r * (r.s + (2.0 - r.s) * k)
			draw_arc(r.p, rad, 0, TAU, 40, Color(r.col, r.col.a * (1.0 - k)), r.w * (1.0 - k) + 1.0)
		if parts.is_empty():
			return
		var box := Rect2(parts[0].p, Vector2.ZERO)   # desempenho: one clear rect around every drop
		for q in parts:
			var k: float = q.life / q.max
			box = box.expand(q.p)
			Look.dot(self, q.p, q.r * (1.0 - 0.6 * k), Color(q.col, 1.0 - k), false)
		draw_rect(box.grow(6.0), Color(0, 0, 0, 0))

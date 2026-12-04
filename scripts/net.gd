extends Node
## Online co-op (autoload Net). HOST-AUTHORITATIVE: the host runs the whole
## game exactly as offline; a remote player is one more input device there
## ("net:<peer>:<i>" in Inp.players). Clients load the same level file but
## run it as a PUPPET (no physics, hazards or plates of their own): they draw
## the host's snapshots, interpolated ~100 ms behind (scripts/net_puppet.gd).
##
## Traffic (Godot high-level multiplayer over ENet, UDP port 7777):
##   client -> host  inputs, every physics tick, unreliable_ordered (channel 2):
##                   [seq, [[target_tick, [[bits, n_jump, n_troca, n_reset], ...]], ...]]
##                   the last REDUNDANCY ticks ride along, and the press
##                   COUNTERS make a tap survive lost packets (see remote_poll).
##   host -> client  snapshots at 30 Hz, unreliable_ordered (channel 1):
##                   [level_seq, tick, clumps, gates, plates, misc, boss]
##   both ways       one-off events, reliable (channel 0): hello, locals,
##                   roster, start, lobby, sfx, shot, bye.
##   both ways       ping/pong every 1/4 s, unreliable (channel 3).
## Only the host (peer 1) may send state; the host takes input for a slot only
## from the peer that owns it. Anything malformed is dropped, never trusted.
##
## Testing: --lag MS / --loss PCT delay / drop INCOMING packets here (reliable
## ones are never dropped, only delayed more, like a resend). Scripted inputs
## carry the host tick they are meant for and the host applies them on that
## tick, never earlier; --sync makes the client aim SYNC_LEAD ticks ahead so
## they arrive in time (the online run is then the offline run, frame for
## frame). Real play sends tick 0 = "apply on arrival".
## NET_DBG=1 in the environment prints input/clock traces.

const PORT := 7777
const PROTO := 3               # bump when the packet layout changes
const MAX_CHARS := 4
const MAX_LOCAL := 2           # players per remote machine
const SNAP_EVERY := 2          # physics ticks between snapshots (30 Hz)
const INTERP := 6              # ticks the client draws behind the newest state
const REDUNDANCY := 6          # input ticks repeated in every packet
const SYNC_LEAD := 18          # --sync: the client aims this many ticks ahead (300 ms)
const MAX_HOLD := 30           # host never holds an aimed input longer than this (ticks)
const STALE_MS := 250          # a remote slot with no input for this long lets go of everything
const QUIET_MS := 1000         # client: no word from the host for this long -> "sem sinal"
const GIVE_UP_MS := 6000       # ...and for this long -> the room is gone
const MAX_PENDING_PRESSES := 3 # presses a slot may have queued (a flood is cut here)
const BITS := ["left", "right", "up", "down", "jump", "soltar", "troca", "reset"]
const EDGES := ["jump", "troca", "reset"]     # counted presses (just pressed)
const NetState = preload("res://scripts/net_state.gd")
const NetPuppet = preload("res://scripts/net_puppet.gd")

enum Mode { OFF, HOST, CLIENT }

var mode := Mode.OFF
var puppet := false            # client inside a level: clumps/boss skip physics
var tick := 0                  # this machine's physics tick (host: the clock)
var lag_ms := 0
var loss := 0.0
var sync_input := false
var port := PORT               # tests may run several rooms side by side (--port)
var message := ""              # why we left (shown by the lobby)
var room_chars := 2            # client: characters in the host's room
var level_seq := 0
var level_start := 0           # host tick the current level started on
var in_level := false
var lobby_level := 0           # level picked in the online lobby (shown to clients)

# host
var _peers := {}               # peer -> {locals:int, rtt:float, gone:bool, last_seq:int, pend:{}}
var _rin := {}                 # "net:peer:i" -> {bits:int, cnt:[], used:[], out:{}, fresh:bool}
var _nid := 1                  # clump ids for snapshots
var _old_level: Node           # the scene being left when a new level starts
var _hold := false             # scripted host: the new level waits for script frame 8
var _scene_at := -1            # scripted host: tick to load the level on (its first tick is frame 8)
var gone_names: Array = []     # "J3" ... that dropped during this level

# client
var my_id := 0
var roster: Array = []         # [[peer, li, label]] per character slot (mirrored from the host)
var local_devs: Array = []     # client: this machine's devices, in local slot order
var want_devs: Array = []      # client lobby: devices that pressed join
var connected := false
var _cnt := {}                 # local slot -> [n_jump, n_troca, n_reset]
var _hist: Array = []          # recent input entries (redundancy)
var _seq := 0
var _rtts: Array = []
var rtt_ms := 0.0
var host_now := -1.0           # client's running estimate of the host tick
var _script_f := -1
var _clock_prev := 0
var _stat_tick := -1
var _stats_logged := false
var stats := {"late": 0, "jumps": 0, "stalls": 0, "lobby_sfx": 0}   # capture logs: how steady the wire was
var _was_quiet := false
var _join_ip := ""
var _connect_t := 0.0
var pup = null                 # NetPuppet while in a level
var note := ""                 # client: what the host said about our seats ("sala cheia"...)
var _last_host_ms := 0         # client: when the host last said anything

# lag / loss simulation (incoming)
var _queue: Array = []         # [release_ms, kind, sender, data]

# upnp
var upnp_state := ""           # "", "busy", "ok", "fail"
var upnp_ip := ""
var upnp_msg := ""
var _upnp_thread: Thread
var _upnp: UPNP
var _upnp_mapped := false

var _dbg := OS.get_environment("NET_DBG") != ""
var _late: Node
var _overlay: Control
var _toasts: Array = []        # [text, until_s] (until < 0: stays while in the level)
var _t := 0.0
var _ping_t := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = -110      # before Inp polls: remote inputs are fresh
	_late = Late.new()
	_late.net = self
	_late.process_physics_priority = 100  # after the level: snapshot of this tick
	add_child(_late)
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	_overlay = Overlay.new()
	_overlay.net = self
	layer.add_child(_overlay)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_failed)
	multiplayer.server_disconnected.connect(_on_server_gone)


func is_host() -> bool:
	return mode == Mode.HOST


func is_client() -> bool:
	return mode == Mode.CLIENT


# --- connect / leave -----------------------------------------------------------

## Opens the room. Returns "" or an error message (PT-BR).
func host() -> String:
	close()
	var p := ENetMultiplayerPeer.new()
	var err := p.create_server(port, 8, 4)
	if err != OK:
		return "Não deu para abrir a sala na porta %d (já tem outro jogo usando?)." % port
	multiplayer.multiplayer_peer = p
	if multiplayer is SceneMultiplayer:
		(multiplayer as SceneMultiplayer).server_relay = false
	mode = Mode.HOST
	my_id = 1
	message = ""
	note = ""
	_peers.clear()
	_rin.clear()
	gone_names.clear()
	return ""


func join(ip: String, locals: Array = []) -> String:
	close()
	ip = ip.strip_edges()
	if ip == "":
		return "Digite o IP da sala."
	var p := ENetMultiplayerPeer.new()
	var err := p.create_client(ip, port, 4)
	if err != OK:
		return "Esse endereço não funcionou."
	multiplayer.multiplayer_peer = p
	# notice a vanished host in seconds, not ENet's default ~30 s
	var hp := p.get_peer(1)
	if hp != null:
		hp.set_timeout(32, 3000, GIVE_UP_MS)
	mode = Mode.CLIENT
	connected = false
	note = ""
	_last_host_ms = Time.get_ticks_msec()
	_join_ip = ip
	_connect_t = 0.0
	want_devs = locals.duplicate()
	local_devs.clear()
	roster.clear()
	_rtts.clear()
	host_now = -1.0
	message = ""
	return ""


## Leave the room (or close it). Safe to call any time.
func close() -> void:
	if mode == Mode.OFF:
		return
	if mode == Mode.HOST:
		_upnp_release()
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	mode = Mode.OFF
	puppet = false
	in_level = false
	connected = false
	pup = null
	_queue.clear()
	_peers.clear()
	_rin.clear()
	roster.clear()
	_toasts.clear()
	gone_names.clear()
	# the slots of other machines are gone with the room
	var keep: Array = []
	for d in Inp.players:
		if not Inp.is_net(d):
			keep.append(d)
	Inp.players = keep


## A client leaves on purpose (Start in a level, or Voltar in the lobby).
func leave(why: String) -> void:
	if mode == Mode.CLIENT and connected:
		_send_rel(1, "bye", [])
	close()
	message = why
	if not Game.capture:
		get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func _on_peer_connected(id: int) -> void:
	if mode == Mode.HOST:
		_peers[id] = {"locals": 0, "rtt": 0.0, "gone": false, "last_seq": -1, "pend": {}, "hello": false,
			"playing": false, "in_ms": 0}
		# a client that vanishes is dropped in seconds (its inputs go stale sooner, see remote_poll)
		var ep := multiplayer.multiplayer_peer as ENetMultiplayerPeer
		if ep != null:
			var pp := ep.get_peer(id)
			if pp != null:
				pp.set_timeout(32, 3000, GIVE_UP_MS)


func _on_peer_disconnected(id: int) -> void:
	if mode != Mode.HOST or not _peers.has(id):
		return
	_peers[id].gone = true
	var names: Array = []
	for i in Inp.players.size():
		var d = Inp.players[i]
		if Inp.is_net(d) and int(String(d).split(":")[1]) == id:
			names.append("J%d" % (i + 1))
	if not names.is_empty():
		Game.log_event("online: %s saiu" % " e ".join(names))
	if in_level:
		# their characters stand still; the host chooses to go on or not
		for n in names:
			gone_names.append(n)
		if not names.is_empty():
			toast("%s saiu" % " e ".join(names), -1.0)
	else:
		_drop_peer_slots(id)
		_peers.erase(id)
		_send_roster()
		if not names.is_empty():
			toast("%s saiu" % " e ".join(names), 3.0)
		Sfx.play("menu", 0.7)


func _on_connected() -> void:
	connected = true
	_last_host_ms = Time.get_ticks_msec()
	my_id = multiplayer.get_unique_id()
	_send_rel(1, "hello", [PROTO])
	if not want_devs.is_empty():
		_send_rel(1, "locals", [want_devs.size()])


func _on_failed() -> void:
	close()
	message = "Não conectou em %s. Confira o IP, e se a porta %d está aberta do lado de quem criou a sala." % [_join_ip, PORT]
	if Game.capture:
		Game.log_event("online: falhou a conexão")
		Game._finish()


func _on_server_gone() -> void:
	var was := in_level
	var silent := connected and Time.get_ticks_msec() - _last_host_ms > QUIET_MS
	if Game.capture:
		log_stats()
	close()
	message = "A sala parou de responder (o anfitrião caiu?)." if silent else "A sala fechou: o anfitrião saiu."
	if Game.capture:
		Game.log_event("online: " + ("anfitrião parou de responder" if silent else "anfitrião saiu"))
		Game._finish()
		return
	if was or get_tree().current_scene == null or not get_tree().current_scene.has_method("net_room_closed"):
		get_tree().change_scene_to_file("res://scenes/lobby.tscn")
	else:
		get_tree().current_scene.net_room_closed()


## Client: the host has been silent for a while (shown as "sem sinal").
func _quiet_too_long() -> bool:
	return mode == Mode.CLIENT and connected and Time.get_ticks_msec() - _last_host_ms > GIVE_UP_MS


func host_quiet() -> bool:
	return mode == Mode.CLIENT and connected and Time.get_ticks_msec() - _last_host_ms > QUIET_MS


## Host: let the reject message travel, then drop the peer.
func _kick_later(id: int) -> void:
	if _peers.has(id):
		_peers[id].gone = true
	get_tree().create_timer(0.4, true, true, true).timeout.connect(func():
		if mode == Mode.HOST and multiplayer.multiplayer_peer is ENetMultiplayerPeer:
			if (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(id) != null:
				multiplayer.multiplayer_peer.disconnect_peer(id)
		_peers.erase(id))


func _drop_peer_slots(id: int) -> void:
	var keep: Array = []
	for d in Inp.players:
		if Inp.is_net(d) and int(String(d).split(":")[1]) == id:
			_rin.erase(d)
			continue
		keep.append(d)
	Inp.players = keep


# --- RPC entry points (everything goes through the delay queue) --------------

@rpc("any_peer", "call_remote", "reliable", 0)
func _r_rel(kind, data) -> void:
	_enqueue(kind, multiplayer.get_remote_sender_id(), data, true)


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _r_snap(data) -> void:
	_enqueue("snap", multiplayer.get_remote_sender_id(), data, false)


@rpc("any_peer", "call_remote", "unreliable_ordered", 2)
func _r_input(data) -> void:
	_enqueue("input", multiplayer.get_remote_sender_id(), data, false)


@rpc("any_peer", "call_remote", "unreliable", 3)
func _r_ping(kind, data) -> void:
	_enqueue(kind, multiplayer.get_remote_sender_id(), data, false)


func _enqueue(kind, sender: int, data, reliable: bool) -> void:
	if typeof(kind) != TYPE_STRING:
		return
	var delay := float(lag_ms)
	if loss > 0.0 and randf() < loss:
		if not reliable:
			return
		delay += float(lag_ms) * 2.0 + 30.0    # a lost reliable packet is resent
	var at := Time.get_ticks_msec() + int(delay)
	# reliable ones stay in order behind a "resent" one
	if reliable:
		for q in _queue:
			if q[4]:
				at = maxi(at, q[0])
	_queue.append([at, kind, sender, data, reliable])


func _send_rel(to: int, kind: String, data) -> void:
	if multiplayer.multiplayer_peer == null or mode == Mode.OFF:
		return
	if to == 0:
		_r_rel.rpc(kind, data)
	else:
		_r_rel.rpc_id(to, kind, data)


func _physics_process(dt: float) -> void:
	tick += 1
	_t += dt
	if mode == Mode.OFF:
		return
	# release what the (simulated) wire delivered by now
	var now := Time.get_ticks_msec()
	var i := 0
	while i < _queue.size():
		var q: Array = _queue[i]
		if q[0] <= now:
			_queue.remove_at(i)
			_handle(String(q[1]), int(q[2]), q[3])
		else:
			i += 1
	if mode == Mode.HOST:
		_apply_aimed()
		if _scene_at >= 0 and tick >= _scene_at:
			_scene_at = -1
			get_tree().change_scene_to_file("res://scenes/level.tscn")
		if _hold:
			_hold_level()
		if _dbg and tick % 60 == 0:
			for id in _peers.keys():
				print("NETDBG host t=%d peer %d seq=%d pend=%d applied=%s rin=%s players=%s" % [tick, id, _peers[id].last_seq, _peers[id].pend.size(), str(_peers[id].get("applied", -1)), str(_rin), str(Inp.players)])
	else:
		if host_now >= 0.0:
			host_now += 1.0
		if not connected:
			_connect_t += dt
			if _connect_t > 8.0:
				_on_failed()
				return
		elif _quiet_too_long():
			_on_server_gone()
			return
		if host_quiet() != _was_quiet:
			_was_quiet = not _was_quiet
			Game.log_event("online: sem sinal do anfitrião" if _was_quiet else "online: o anfitrião voltou")
			if _was_quiet and Game.capture:
				Game.save_named("sem_sinal")
	_ping_t += dt
	if _ping_t >= 0.25 and mode == Mode.CLIENT and connected:
		_ping_t = 0.0
		_r_ping.rpc_id(1, "ping", [Time.get_ticks_msec(), int(rtt_ms)])


func _handle(kind: String, sender: int, data) -> void:
	if mode == Mode.HOST:
		if not _peers.has(sender) or _peers[sender].gone:
			return
		if not _peers[sender].hello and kind != "hello" and kind != "ping":
			return     # nothing counts before a hello with the right version
		match kind:
			"input":
				_on_input(sender, data)
			"ping":
				if data is Array and data.size() == 2:
					_peers[sender].rtt = float(data[1])
					_peers[sender].pings = int(_peers[sender].get("pings", 0)) + 1
					_r_ping.rpc_id(sender, "pong", [data[0], tick])
			"hello":
				if not (data is Array) or data.size() < 1 or typeof(data[0]) != TYPE_INT or int(data[0]) != PROTO:
					_send_rel(sender, "reject", ["Versão diferente do jogo: atualizem os dois."])
					_kick_later(sender)
					return
				if _peers[sender].hello:
					return
				_peers[sender].hello = true
				_send_roster()
				if in_level:
					_send_rel(sender, "note", ["Partida em andamento: vocês entram quando o anfitrião voltar ao lobby."])
			"locals":
				if data is Array and data.size() == 1 and typeof(data[0]) == TYPE_INT:
					_set_locals(sender, clampi(int(data[0]), 0, MAX_LOCAL))
			"bye":
				pass   # the disconnect follows
	elif mode == Mode.CLIENT:
		if sender != 1:
			return   # state only from the host
		_last_host_ms = Time.get_ticks_msec()
		match kind:
			"snap":
				if pup != null and data is Array:
					pup.push(data)
					if data.size() > 1 and typeof(data[1]) == TYPE_INT:
						_clock_sample(float(data[1]))
			"pong":
				if data is Array and data.size() == 2:
					var r := float(Time.get_ticks_msec() - int(data[0]))
					_rtts.append(r)
					if _rtts.size() > 9:
						_rtts.pop_front()
					rtt_ms = _rtts.min()
					_clock_sample(float(data[1]))
			"roster":
				_on_roster(data)
			"start":
				_on_start(data)
			"lobby":
				if in_level:
					Game.to_lobby()
			"sfx":
				if data is Array and data.size() == 4 and typeof(data[0]) == TYPE_STRING:
					if pup != null and in_level:
						pup.event(int(data[3]), ["sfx", String(data[0]).left(24), float(data[1]), float(data[2])])
					elif not in_level:
						stats.lobby_sfx += 1
						Sfx.play(String(data[0]).left(24), float(data[1]), float(data[2]))
			"note":
				if data is Array and data.size() == 1 and typeof(data[0]) == TYPE_STRING:
					note = String(data[0]).left(120)
					if note != "":
						Game.log_event("online: aviso: " + note)
			"shot":
				if data is Array and data.size() == 2 and pup != null:
					pup.event(int(data[1]), ["shot", String(data[0])])
			"reject":
				close()
				message = String(data[0]) if data is Array and data.size() > 0 else "A sala recusou."
				if Game.capture:
					Game._finish()
				else:
					get_tree().change_scene_to_file("res://scenes/lobby.tscn")


# --- clock (client) ----------------------------------------------------------

func _oneway_ticks() -> float:
	return rtt_ms * 0.5 / 1000.0 * 60.0


func _clock_sample(host_tick: float) -> void:
	if _rtts.is_empty():
		return
	var s := host_tick + _oneway_ticks()
	if host_now < 0.0 or absf(s - host_now) > 8.0:
		host_now = s
	else:
		host_now += (s - host_now) * 0.1


## Host tick the client is drawing now (interpolation point).
func render_tick() -> float:
	return host_now - _oneway_ticks() - INTERP


func render_frame() -> int:
	if not in_level or host_now < 0.0:
		return -1
	return int(floor(render_tick())) - level_start


## Script clock for captures: host = its level clock; client = the host tick
## its input will arrive on (plus a lead with --sync).
func script_frame() -> int:
	if not in_level:
		return -1
	if mode == Mode.HOST:
		return tick - level_start
	if host_now < 0.0 or _rtts.is_empty():
		return -1
	var f := int(floor(host_now + _oneway_ticks() + (SYNC_LEAD if sync_input else 0))) - level_start
	if _script_f >= 0 and f != _script_f + 1 and _stat_tick != tick:
		if f > _script_f + 1:
			stats.jumps += 1
		else:
			stats.stalls += 1
	_stat_tick = tick
	_script_f = maxi(_script_f, f)
	return _script_f


# --- lobby / roster (host) -----------------------------------------------------

func _set_locals(peer: int, k: int) -> void:
	if in_level:
		_peers[peer].want = k      # joined mid-level: seated back in the lobby
		return
	var have: Array = []
	for d in Inp.players:
		if Inp.is_net(d) and int(String(d).split(":")[1]) == peer:
			have.append(d)
	var room_left := MAX_CHARS - Inp.players.size() + have.size()
	var asked := k
	k = mini(k, room_left)
	if k < asked:
		if k == 0:
			_send_rel(peer, "note", ["Sala cheia: já são %d personagens. Dá para assistir daqui." % MAX_CHARS])
		else:
			_send_rel(peer, "note", ["Sala cheia: só coube %d daqui." % k])
	else:
		_send_rel(peer, "note", [""])
	# keep the order: drop the extra ones, append new ones
	while have.size() > k:
		var d = have.pop_back()
		Inp.players.erase(d)
		_rin.erase(d)
	while have.size() < k:
		var d := "net:%d:%d" % [peer, have.size()]
		have.append(d)
		Inp.players.append(d)
		Sfx.play("entrou", 1.0 + 0.12 * (Inp.players.size() - 1))
	_peers[peer].locals = k
	_send_roster()


func roster_of_host() -> Array:
	var out: Array = []
	var hl := 0
	for d in Inp.players:
		if Inp.is_net(d):
			var parts := String(d).split(":")
			out.append([int(parts[1]), int(parts[2]), "Online"])
		else:
			out.append([1, hl, Inp.dev_name(d)])
			hl += 1
	return out


func _send_roster() -> void:
	if mode != Mode.HOST:
		return
	var names: Array = []
	for p in Game.levels:
		names.append(p.get_file().get_basename())
	for id in _peers.keys():
		if _peers[id].hello and not _peers[id].gone:
			_send_rel(id, "roster", [roster_of_host(), lobby_level])


## The lobby changed the level or someone joined locally on the host.
func host_changed() -> void:
	_send_roster()


func _on_roster(data) -> void:
	if not (data is Array) or data.size() != 2 or not (data[0] is Array):
		return
	var r: Array = []
	var mine := 0
	for e in data[0]:
		if not (e is Array) or e.size() != 3:
			return
		r.append([int(e[0]), int(e[1]), String(e[2]).left(40)])
		if int(e[0]) == my_id:
			mine += 1
	roster = r
	lobby_level = clampi(int(data[1]), 0, maxi(0, Game.levels.size() - 1))
	# the host may have taken fewer of our players than asked (room full):
	# only the seats in its roster play
	local_devs = want_devs.slice(0, mini(mine, want_devs.size()))


## Client lobby: a device on this machine wants in (or out).
func client_set_wants(devs: Array) -> void:
	want_devs = devs.duplicate()
	if connected:
		_send_rel(1, "locals", [want_devs.size()])


# --- level start / end -----------------------------------------------------------

## Ticks a scripted host waits before loading the level, so the start
## message and the client's first inputs have time to travel.
func start_delay() -> int:
	var worst := 0.0
	for id in _peers.keys():
		worst = maxf(worst, float(_peers[id].rtt))
	return int(ceil(worst / 1000.0 * 60.0)) + SYNC_LEAD + 6


func host_start_level(i: int, delay := 0) -> void:
	var from_lobby := not in_level
	_old_level = level_node()
	_hold = Game.capture
	level_seq += 1
	# script frame 8 = the level's first tick, as in an offline capture
	level_start = tick + delay - 8
	# scripted: the scene is swapped in at the end of tick (start + 7), so its
	# first tick is frame 8. Loading it earlier and holding it would let the
	# physics space step a few extra times before the level runs, and the
	# engine's broadphase then answers in a different order than offline
	# (float-level differences that grow into a different run)
	_scene_at = level_start + 7 if Game.capture else -1
	in_level = true
	_nid = 1
	gone_names.clear()
	_clear_level_toasts()
	for k in _rin.keys():
		var st: Dictionary = _rin[k]
		st.used = st.cnt.duplicate()      # presses from before the level do not count
		st.out = {}
	for id in _peers.keys():
		var pi: Dictionary = _peers[id]
		pi.pend = {}
		pi.applied = -1
		# from the lobby every seated (or watching) peer comes along; on to
		# the next level only those already playing (a mid-game joiner waits)
		if pi.hello and not pi.gone and (from_lobby or pi.playing):
			pi.playing = true
			_send_rel(id, "start", [i, Inp.players.size(), level_start, level_seq, roster_of_host()])
	Game.log_event("online: fase %d com %d personagens (%d por aqui)" % [i + 1, Inp.players.size(), _host_locals()])


## Scripted host: however long the scene took to load, the level's first
## tick is script frame 8, exactly like an offline capture (so a script
## lines up with the level the same way on both).
func _hold_level() -> void:
	var lv := level_node()
	if lv == null or lv == _old_level:
		return
	# a node switched on during a physics frame first runs on the NEXT one:
	# switch on one tick early so the level's first tick is script frame 8
	var on := tick + 1 >= level_start + 8
	var nodes: Array = [lv]
	nodes.append_array(lv.clumps)
	if lv.boss != null:
		nodes.append(lv.boss)
	for n in nodes:
		if is_instance_valid(n):
			n.set_physics_process(on)
	if on:
		_hold = false


func _host_locals() -> int:
	var n := 0
	for d in Inp.players:
		if not Inp.is_net(d):
			n += 1
	return n


func host_to_lobby() -> void:
	for id in _peers.keys():
		if _peers[id].playing:
			_send_rel(id, "lobby", [])
		_peers[id].playing = false
	# drop the slots of whoever left during the level
	for id in _peers.keys():
		if _peers[id].gone:
			_drop_peer_slots(id)
			_peers.erase(id)
	gone_names.clear()
	in_level = false
	for id in _peers.keys():
		if _peers[id].has("want"):
			_set_locals(id, int(_peers[id].want))
			_peers[id].erase("want")
	_send_roster()


func left_level() -> void:
	in_level = false
	puppet = false
	pup = null
	_clear_level_toasts()
	if mode == Mode.CLIENT:
		Inp.players = []


func _on_start(data) -> void:
	if not (data is Array) or data.size() != 5:
		return
	var i := int(data[0])
	var n := clampi(int(data[1]), 1, MAX_CHARS)
	_on_roster([data[4], lobby_level])
	note = ""
	room_chars = n
	level_start = int(data[2])
	level_seq = int(data[3])
	in_level = true
	_script_f = -1
	_clock_prev = 0
	_hist.clear()
	# this screen's slots: our own devices for our characters, the rest remote
	var map: Array = []
	var li := 0
	for e in roster:
		if int(e[0]) == my_id and li < local_devs.size():
			map.append(local_devs[li])
			li += 1
		else:
			map.append("net:%d:%d" % [int(e[0]), int(e[1])])
	Inp.players = map
	pup = NetPuppet.new()
	pup.net = self
	pup.seq = level_seq
	puppet = true
	Game.solo = false
	Game.level_index = clampi(i, 0, Game.levels.size() - 1)
	Game.active_char = 0
	get_tree().change_scene_to_file("res://scenes/level.tscn")


## Host-only: a level scene asks if it is running online (for logs/UI).
func level_node() -> Node:
	var s := get_tree().current_scene
	if s != null and "clumps" in s and "plates" in s:
		return s
	return null


# --- inputs ----------------------------------------------------------------------

## Client: send this tick's state of our local slots (Late node, after polling).
func _send_input() -> void:
	if _dbg and mode == Mode.CLIENT and tick % 60 == 0:
		print("NETDBG client t=%d connected=%s in_level=%s local=%s want=%s roster=%s my=%d" % [tick, connected, in_level, str(local_devs), str(want_devs), str(roster), my_id])
	if mode != Mode.CLIENT or not connected or not in_level or local_devs.is_empty():
		return
	var slots: Array = []
	for li in local_devs.size():
		var s: Dictionary = Inp.dev_state(local_devs[li])
		var bits := 0
		for b in BITS.size():
			if bool(s.get(BITS[b], false)):
				bits |= 1 << b
		if not _cnt.has(li):
			_cnt[li] = [0, 0, 0]
		var prev: Dictionary = Inp._prev.get(Inp._key(local_devs[li]), {})
		for e in EDGES.size():
			if bool(s.get(EDGES[e], false)) and not bool(prev.get(EDGES[e], false)):
				_cnt[li][e] += 1
		slots.append([bits, _cnt[li][0], _cnt[li][1], _cnt[li][2]])
		# Start on a client: leave the room (the host's game goes on)
		if bool(s.get("start", false)) and not bool(prev.get("start", false)) and not Game.capture:
			leave("Você saiu da sala.")
			return
	# the state polled this tick holds the script events of the previous
	# tick's clock: aim it at the host tick right after that one. Real play
	# sends 0: "apply as soon as it arrives" (no added delay)
	var target := level_start + _clock_prev + 1 if Game.capture else 0
	_clock_prev = maxi(0, Game._last_fired)
	_hist.push_front([target, slots])
	if _hist.size() > REDUNDANCY:
		_hist.pop_back()
	_seq += 1
	if _dbg and _seq % 60 == 0:
		print("NETDBG client seq=%d target=%d host_now=%.1f rtt=%.0f slots=%s" % [_seq, target, host_now, rtt_ms, str(slots)])
	_r_input.rpc_id(1, [_seq, _hist])


func _on_input(peer: int, data) -> void:
	if not (data is Array) or data.size() != 2 or typeof(data[0]) != TYPE_INT or not (data[1] is Array):
		return
	var pi: Dictionary = _peers[peer]
	if int(data[0]) <= int(pi.last_seq):
		return    # stale
	var entries: Array = data[1]
	if entries.is_empty() or entries.size() > 16:
		return
	for e in entries:
		if not (e is Array) or e.size() != 2 or typeof(e[0]) != TYPE_INT or not (e[1] is Array):
			return
		if e[1].size() > MAX_LOCAL:
			return
		for sl in e[1]:
			if not (sl is Array) or sl.size() != 4:
				return
			for v in sl:
				if typeof(v) != TYPE_INT:
					return
	pi.last_seq = int(data[0])
	pi.in_ms = Time.get_ticks_msec()
	if int(entries[0][0]) <= 0:
		# real play: the newest state counts as soon as it arrives
		_apply_slots(peer, entries[0][1])
		return
	# scripted: each state is applied on the host tick it was aimed at, or as
	# soon as it arrives if that tick already passed (never EARLIER: a client
	# clock running ahead must not make its presses land before the level
	# is there to see them). An aim far in the future is not trusted.
	for e in entries:
		var t := mini(int(e[0]), tick + MAX_HOLD)
		if t > int(pi.get("applied", -1)):
			pi.pend[t] = e[1]
	while pi.pend.size() > 64:
		pi.pend.erase(pi.pend.keys().min())


func _apply_aimed() -> void:
	for peer in _peers.keys():
		var pi: Dictionary = _peers[peer]
		if pi.pend.is_empty():
			continue
		var best := -1
		for t in pi.pend.keys():
			if t <= tick and t > best:
				best = t
		if best < 0:
			continue
		if best < tick:
			stats.late += 1     # the aimed tick passed before it arrived
		_apply_slots(peer, pi.pend[best])
		pi.applied = best
		for t in pi.pend.keys():
			if t <= best:
				pi.pend.erase(t)


func _apply_slots(peer: int, slots: Array) -> void:
	for li in slots.size():
		var dev := "net:%d:%d" % [peer, li]
		if not Inp.players.has(dev):
			continue    # only slots this peer owns
		var s: Array = slots[li]
		if not _rin.has(dev):
			# first word from this slot: presses from before do not count
			_rin[dev] = {"bits": 0, "cnt": [s[1], s[2], s[3]], "used": [s[1], s[2], s[3]], "out": {}}
		var st: Dictionary = _rin[dev]
		st.bits = int(s[0])
		for e in EDGES.size():
			# counters only go up, and only a few presses may wait in line
			st.cnt[e] = clampi(int(s[e + 1]), int(st.cnt[e]), int(st.used[e]) + MAX_PENDING_PRESSES)


## Inp.poll asks once per tick for a remote device's state. A press the wire
## squeezed between two packets (or lost) still shows as one pressed tick.
func remote_poll(dev: String) -> Dictionary:
	if not _rin.has(dev):
		return {}
	var parts := dev.split(":")
	var peer := int(parts[1])
	if not _peers.has(peer) or _peers[peer].gone:
		return {}
	var st: Dictionary = _rin[dev]
	var out := {}
	if Time.get_ticks_msec() - int(_peers[peer].get("in_ms", 0)) > STALE_MS:
		# no word from that machine for a while (dropped, Wi-Fi stall): let go
		# of every button instead of walking on with the last ones held
		if not st.get("stale", false) and in_level:
			Game.log_event("online: J%d sem entrada há %d ms: soltou tudo" % [Inp.players.find(dev) + 1, STALE_MS])
		st.stale = true
		st.bits = 0
		st.out = {}
		return {}
	st.stale = false
	for b in BITS.size():
		out[BITS[b]] = (int(st.bits) & (1 << b)) != 0
	var last: Dictionary = st.out
	for e in EDGES.size():
		var a: String = EDGES[e]
		if int(st.cnt[e]) > int(st.used[e]):
			if not bool(last.get(a, false)):
				out[a] = true
				st.used[e] = int(st.used[e]) + 1
			else:
				out[a] = false     # one released tick, so the next press is an edge
	out["start"] = false            # only the host's own players leave the level
	st.out = out
	return out


# --- host: snapshots and events ----------------------------------------------------

func _send_snapshot() -> void:
	if mode != Mode.HOST or not in_level or _peers.is_empty():
		return
	if tick < level_start or (tick - level_start) % SNAP_EVERY != 0:
		return
	var lv := level_node()
	if lv == null or lv == _old_level:
		return     # still the previous level's scene: not this level's state
	var snap: Array = NetState.export_level(lv, self)
	for id in _peers.keys():
		if not _peers[id].gone and _peers[id].playing:
			_r_snap.rpc_id(id, snap)


func next_nid() -> int:
	_nid += 1
	return _nid


## Sfx.play hook: the host's sounds play on every screen too.
## In a level only the peers in it hear it; in the lobby, everyone who said hello.
func on_sfx(name: String, pitch: float, db: float) -> void:
	if mode != Mode.HOST or _peers.is_empty():
		return
	for id in _peers.keys():
		var pi: Dictionary = _peers[id]
		if pi.gone or not pi.hello or (in_level and not pi.playing):
			continue
		_send_rel(id, "sfx", [name, pitch, db, tick])


func relay_shot(name: String) -> void:
	if mode != Mode.HOST:
		return
	for id in _peers.keys():
		if _peers[id].playing and not _peers[id].gone:
			_send_rel(id, "shot", [name + "_cliente", tick])


# --- puppet (client) -----------------------------------------------------------------

## level.gd hands its physics tick to the puppet while online as a client.
func puppet_tick(lv: Node, dt: float) -> void:
	if pup != null:
		pup.tick(lv, dt)


## Host capture: every client has pinged a few times (the clock is set).
func peers_ready() -> bool:
	if _peers.is_empty():
		return false
	for id in _peers.keys():
		if _peers[id].gone or not _peers[id].hello or int(_peers[id].get("pings", 0)) < 4:
			return false
	return true


func waited_out() -> bool:
	return _t > 60.0


# --- UI helpers --------------------------------------------------------------------

func toast(text: String, secs: float) -> void:
	_toasts.append([text, _t + secs if secs > 0.0 else -1.0])


func _clear_level_toasts() -> void:
	_toasts = _toasts.filter(func(x): return x[1] >= 0.0)


func log_stats() -> void:
	if mode != Mode.OFF and not _stats_logged:
		_stats_logged = true
		Game.log_lines.append("online: entradas atrasadas %d, relógio pulou %d, parou %d, ping %d ms, sons ouvidos fora da fase %d" % [stats.late, stats.jumps, stats.stalls, ping_ms(), stats.lobby_sfx])


func ping_ms() -> int:
	if mode == Mode.CLIENT:
		return int(rtt_ms)
	var worst := 0.0
	for id in _peers.keys():
		worst = maxf(worst, float(_peers[id].rtt))
	return int(worst)


func ping_text() -> String:
	if mode == Mode.CLIENT:
		return "online · %d ms" % int(rtt_ms) if connected and not _rtts.is_empty() else "online · conectando"
	if mode == Mode.HOST:
		var worst := 0.0
		var n := 0
		for id in _peers.keys():
			if not _peers[id].gone:
				worst = maxf(worst, float(_peers[id].rtt))
				n += 1
		if n == 0:
			return "sala aberta · ninguém online ainda"
		return "online · %d ms" % int(worst)
	return ""


static func lan_ips() -> Array:
	var out: Array = []
	for a in IP.get_local_addresses():
		var s := String(a)
		if s.count(".") != 3 or s.begins_with("127.") or s.begins_with("169.254."):
			continue
		if s.begins_with("192.168.") or s.begins_with("10.") or _is_172(s) or s.begins_with("26.") or s.begins_with("25."):
			out.append(s)
	return out


## Tailscale (CGNAT 100.64.0.0/10) address of this machine, or "".
static func tailscale_ip() -> String:
	for a in IP.get_local_addresses():
		var s := String(a)
		if s.count(".") == 3 and s.begins_with("100."):
			var b := int(s.split(".")[1])
			if b >= 64 and b <= 127:
				return s
	return ""


static func _is_172(s: String) -> bool:
	if not s.begins_with("172."):
		return false
	var b := int(s.split(".")[1])
	return b >= 16 and b <= 31


# --- UPNP (background thread) ---------------------------------------------------

func upnp_start() -> void:
	if upnp_state == "busy" or upnp_state == "ok":
		return
	upnp_state = "busy"
	upnp_ip = ""
	upnp_msg = ""
	_upnp_thread = Thread.new()
	_upnp_thread.start(_upnp_work)


func _upnp_work() -> void:
	var u := UPNP.new()
	var err := u.discover(2000, 2, "InternetGatewayDevice")
	if err != UPNP.UPNP_RESULT_SUCCESS:
		call_deferred("_upnp_done", null, "", "o roteador não respondeu ao UPnP")
		return
	var gw := u.get_gateway()
	if gw == null or not gw.is_valid_gateway():
		call_deferred("_upnp_done", null, "", "nenhum roteador com UPnP achado")
		return
	var r := u.add_port_mapping(PORT, PORT, "Grude", "UDP", 0)
	if r != UPNP.UPNP_RESULT_SUCCESS:
		call_deferred("_upnp_done", null, "", "o roteador recusou abrir a porta")
		return
	call_deferred("_upnp_done", u, u.query_external_address(), "")


func _upnp_done(u, ip: String, why: String) -> void:
	if _upnp_thread != null:
		_upnp_thread.wait_to_finish()
		_upnp_thread = null
	if mode != Mode.HOST:
		if u != null:
			u.delete_port_mapping(PORT, "UDP")
		upnp_state = ""
		return
	if u != null and ip != "":
		_upnp = u
		_upnp_mapped = true
		upnp_state = "ok"
		upnp_ip = ip
	else:
		upnp_state = "fail"
		upnp_msg = why


func _upnp_release() -> void:
	if _upnp_mapped and _upnp != null:
		_upnp.delete_port_mapping(PORT, "UDP")
	_upnp_mapped = false
	_upnp = null
	upnp_state = ""


func _exit_tree() -> void:
	if _upnp_thread != null:
		_upnp_thread.wait_to_finish()
	_upnp_release()


## Runs after the level each tick: snapshots (host) and inputs (client).
class Late extends Node:
	var net

	func _physics_process(_dt: float) -> void:
		net._send_snapshot()
		net._send_input()


## Ping in a corner and short notices ("J3 saiu"), over every scene.
class Overlay extends Control:
	var net

	func _ready() -> void:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(_dt: float) -> void:
		net._toasts = net._toasts.filter(func(x): return x[1] < 0.0 or x[1] > net._t)
		visible = net.is_host() or net.is_client() or not net._toasts.is_empty()
		if visible:
			queue_redraw()

	func _draw() -> void:
		var s := get_viewport_rect().size
		var pt: String = net.ping_text()
		if pt != "":
			var w := Look.text_w(pt, 9, false) + 18.0
			var r := Rect2(Vector2(s.x - w - 6.0, s.y - 22.0), Vector2(w, 16))
			draw_style_box(Look.box(Color(Look.WHITE, 0.85), 8.0, 1.5, Color(Look.INK, 0.6)), r)
			draw_circle(r.position + Vector2(9, 8), 3.0, Color("2a9d8f") if (net.connected or net.is_host()) and not net.host_quiet() else Look.HAZARD)
			Look.text_c(self, r.position + Vector2(w * 0.5 + 5.0, 7.5), pt, 9, Look.INK, 0, Color.TRANSPARENT, false)
		var y := s.y - 56.0      # above the ping, clear of the HUD and the title
		if net.host_quiet():
			var secs: float = (Time.get_ticks_msec() - net._last_host_ms) / 1000.0
			var q := "sem sinal do anfitrião... (%d s)" % int(secs)
			var wq := Look.text_w(q, 12, false) + 30.0
			var rq := Rect2(Vector2(s.x * 0.5 - wq * 0.5, 40.0), Vector2(wq, 26))
			draw_style_box(Look.box(Look.INK, 13.0), Rect2(rq.position + Vector2(0, 3), rq.size))
			draw_style_box(Look.box(Look.WHITE, 13.0, 2.5, Look.HAZARD), rq)
			Look.text_c(self, rq.get_center(), q, 12, Look.INK, 0, Color.TRANSPARENT, false)
		for tt in net._toasts:
			var txt: String = tt[0]
			if tt[1] < 0.0 and net.is_host() and net.in_level:
				txt += "  ·  [%s] volta ao lobby, ou continuem" % Inp.main_glyph("start")
			var w2 := Look.rich_w(txt, 11) + 26.0
			var r2 := Rect2(Vector2(s.x * 0.5 - w2 * 0.5, y), Vector2(w2, 22))
			draw_style_box(Look.box(Look.INK, 11.0), Rect2(r2.position + Vector2(0, 3), r2.size))
			draw_style_box(Look.box(Look.WHITE, 11.0, 2.0, Look.INK), r2)
			Look.rich(self, r2.get_center(), txt, 11, Look.INK)
			y -= 28.0

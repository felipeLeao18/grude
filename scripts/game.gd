extends Node
## Session state, level order, and the scripted capture runner used by
## tests and the gauntlet critics.
##
## Capture usage (after `--` on the Godot command line):
##   --level 2 --coop 3                 three scripted players
##   --level 2 --solo 3                 solo mode with three characters
##   --script res://tools/scen/x.txt    scripted inputs (see tools/README.md)
##   --shots 30,120,240 --out C:/path   save PNGs at those physics frames
##   --quit 300                         quit at that frame
## Online capture (two windows, see tools/net/README.md):
##   host:   --level 1 --coop 2 --net-host --local 1 --script host.txt --out A
##   client: --net-join 127.0.0.1 --local 1 --script client.txt --out B
##   both:   --lag 120 --loss 2 (simulated, on incoming packets)  --sync

var solo := false
var char_count := 2
var level_index := 0
var active_char := 0
var levels: Array[String] = []

var capture := false
var _script_events: Array = []   # [frame, kind, a, b, c]
var _shots: Array[int] = []
var _out_dir := ""
var _quit_at := -1
var frame := 0
var _shot_names := {}
var log_lines: PackedStringArray = []
var _last_fired := -1          # script events fire for frames in (_last_fired, now]
var net_local := 0             # online capture: scripted local slots on this machine
var _stall_at := -1            # online capture, client: freeze the whole game at this frame...
var _stall_ms := 0             # ...for this long (a Wi-Fi stall), or
var _crash_at := -1            # ...die on the spot at this frame (tools/net/robust.py)


func _ready() -> void:
	process_physics_priority = -90
	_find_levels()
	var args := _parse_args()
	if args.has("lag"):
		Net.lag_ms = int(args.lag)
	if args.has("loss"):
		Net.loss = float(args.loss) / 100.0
	if args.has("sync"):
		Net.sync_input = true
	if args.has("port"):
		Net.port = clampi(int(args.port), 1024, 65535)
	if args.has("net-host"):
		# online capture, host: one physics tick per drawn frame, like a lone window
		# offline. A busy second window would otherwise make the engine run
		# two ticks in one frame, and the drawn pose (which the hazard and
		# plate checks read) would then differ from the offline run's
		Engine.max_physics_steps_per_frame = 1
	if args.has("net-join"):
		# online capture, client side: the host decides level and room
		capture = true
		Inp.scripted = true
		solo = false
		net_local = int(args.get("local", "1"))
		for i in net_local:
			Inp.overrides[i] = {}
		if args.has("script"):
			_load_script(String(args.script))
		_out_dir = String(args.get("out", "user://shots"))
		DirAccess.make_dir_recursive_absolute(_out_dir)
		var locals: Array = []
		for i in net_local:
			locals.append("p%d" % i)
		_stall_at = int(args.get("stall-at", "-1"))
		_stall_ms = int(args.get("stall-ms", "2000"))
		_crash_at = int(args.get("crash-at", "-1"))
		if args.has("quit-after"):
			# a client that may never get a level (full room, late joiner)
			get_tree().create_timer(float(args["quit-after"]), true, true, true).timeout.connect(_finish)
		var err: String = Net.join(String(args.get("net-join")), locals)
		if err != "":
			log_event("online: falhou a conexão (%s)" % err)
			call_deferred("_finish")
		return
	if args.has("level"):
		capture = true
		Inp.scripted = true
		level_index = int(args.level) - 1
		if args.has("solo"):
			solo = true
			char_count = int(args.solo)
			Inp.overrides[0] = {}
		else:
			solo = false
			char_count = int(args.get("coop", "2"))
			for i in char_count:
				Inp.overrides[i] = {}
		if args.has("net-host"):
			# online capture, host side: the first --local slots are scripted
			# here, the rest join from the client; the level starts when full
			net_local = int(args.get("local", "1"))
			Inp.overrides.clear()
			Inp.players.clear()
			for i in net_local:
				Inp.overrides[i] = {}
				Inp.players.append("p%d" % i)
			Net.host()
		if args.has("script"):
			_load_script(String(args.script))
		if args.has("shots"):
			for s in String(args.shots).split(","):
				_shots.append(int(s))
		_out_dir = String(args.get("out", "user://shots"))
		DirAccess.make_dir_recursive_absolute(_out_dir)
		_quit_at = int(args.get("quit", "-1"))
		if not args.has("net-host"):
			call_deferred("start_level", level_index)


func _find_levels() -> void:
	levels.clear()
	var d := DirAccess.open("res://levels")
	if d == null:
		return
	for f in d.get_files():
		if f.ends_with(".txt"):
			levels.append("res://levels/" + f)
	levels.sort()


func _parse_args() -> Dictionary:
	var out := {}
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k: String = a[i]
		if k.begins_with("--"):
			var v := "1"
			if i + 1 < a.size() and not String(a[i + 1]).begins_with("--"):
				v = a[i + 1]
				i += 1
			out[k.substr(2)] = v
		i += 1
	return out


func characters() -> int:
	if Net.is_client():
		return Net.room_chars      # online: the host's room
	if solo or capture:
		return char_count
	return Inp.players.size()


## Which player slot controls this character, or -1 if nobody right now.
func controller_of(char_i: int) -> int:
	if solo:
		return 0 if char_i == active_char else -1
	return char_i


func start_level(i: int) -> void:
	level_index = clampi(i, 0, levels.size() - 1)
	active_char = 0
	if Net.is_host():
		# clients load the same level. Scripted runs: the host waits out the
		# trip so the client's script starts on the same tick as the host's
		# (Net swaps the scene in on the right tick then)
		var wait: int = Net.start_delay() if capture else 0
		Net.host_start_level(level_index, wait)
		if capture:
			return
	get_tree().change_scene_to_file("res://scenes/level.tscn")


func next_level() -> void:
	if level_index + 1 < levels.size():
		start_level(level_index + 1)
	else:
		if capture:
			log_lines.append("fim do jogo")
			return
		to_lobby()


func to_lobby() -> void:
	if Net.is_host():
		Net.host_to_lobby()
	Net.left_level()
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func log_event(s: String) -> void:
	log_lines.append("[%d] %s" % [frame, s])
	if capture:
		print("[%d] %s" % [frame, s])


# --- scripted capture ------------------------------------------------------

func _load_script(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("script not found: " + path)
		return
	var t := 0
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		var p := line.split(" ", false)
		# "+30 ..." is relative to the previous event; "120 ..." is absolute.
		var tf: String = p[0]
		if tf.begins_with("+"):
			t += int(tf.substr(1))
		else:
			t = int(tf)
		p.remove_at(0)
		_script_events.append([t, p])
	_script_events.sort_custom(func(x, y): return x[0] < y[0])


func _physics_process(_dt: float) -> void:
	if not capture:
		return
	var online := Net.mode != Net.Mode.OFF
	if online:
		# online: the script runs on the host's level clock (the client's
		# clock runs ahead by the trip, so its inputs land on time)
		if Net.is_host() and not Net.in_level:
			_host_wait()
			return
		var nf: int = Net.script_frame()
		if Net.is_client() and _quit_at >= 0 and Net.render_frame() >= _quit_at:
			_finish()
			return
		if nf < 0:
			return
		frame = nf
		if Net.is_client() and _crash_at >= 0 and frame >= _crash_at:
			log_event("online: teste: o cliente morre aqui")
			_write_log()
			OS.kill(OS.get_process_id())
		if Net.is_client() and _stall_at >= 0 and frame >= _stall_at:
			log_event("online: teste: o cliente trava %d ms" % _stall_ms)
			_stall_at = -1
			OS.delay_msec(_stall_ms)
	elif _last_fired < 0 and Net.level_node() == null:
		# offline: the clock waits for the first level (level._ready starts it
		# on frame 8). Uncapped, the slow first frame ran ~8 ticks with no level
		# and fired (and released) the script's early taps into nothing, so a
		# "5 p0 troca tap" only counted with --fixed-fps 60
		return
	for e in _script_events:
		if e[0] <= _last_fired or e[0] > frame:
			continue
		var p: PackedStringArray = e[1]
		match p[0]:
			"shot":
				var nm: String = p[1] if p.size() > 1 else "f%d" % e[0]
				_shot_names[frame] = nm
				if not _shots.has(frame):
					_shots.append(frame)
				if Net.is_host():
					Net.relay_shot(nm)
			"quit":
				_quit_at = e[0]
			_:
				# "p0 right 1"  -> press;  "p0 right 0" -> release;  "p1 jump tap" -> 1 frame
				var slot := int(p[0].substr(1))
				var act: String = p[1]
				var val: String = p[2] if p.size() > 2 else "1"
				if not Inp.overrides.has(slot):
					Inp.overrides[slot] = {}
				if val == "tap":
					Inp.overrides[slot][act] = true
					_release_later(slot, act)
				else:
					Inp.overrides[slot][act] = val == "1"
	_last_fired = maxi(_last_fired, frame)   # online: the next level's clock starts over, the script does not
	if _shots.has(frame):
		_save_shot(frame)
		_shots.erase(frame)     # online: the next level's clock starts over
	if _quit_at >= 0 and frame >= _quit_at and not Net.is_client():
		_finish()
		return
	# online too: the rest of this tick (the level, its log lines) reads the
	# next frame number, exactly as offline; the next tick sets it again
	frame += 1


## Online capture, host: start once the client's players are in and the
## clock has a few pings to go by.
var _wait_t := 0
func _host_wait() -> void:
	if Inp.players.size() >= char_count and Net.peers_ready():
		_wait_t += 1
		if _wait_t == 60:
			start_level(level_index)
	elif Net.waited_out():
		log_event("online: ninguém entrou")
		_finish()


func _finish() -> void:
	Net.log_stats()
	_write_log()
	Net.close()
	get_tree().quit()


## Online capture: the client saves the host's shot once its view shows that tick.
func save_named(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(_out_dir.path_join("%s.png" % name))


func _release_later(slot: int, act: String) -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	Inp.overrides[slot][act] = false


func _save_shot(f: int) -> void:
	var name: String = _shot_names.get(f, "f%d" % f)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(_out_dir.path_join("%s.png" % name))


func _write_log() -> void:
	var f := FileAccess.open(_out_dir.path_join("log.txt"), FileAccess.WRITE)
	if f:
		f.store_string("\n".join(log_lines))

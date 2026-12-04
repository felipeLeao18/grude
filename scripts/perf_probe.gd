extends Node
## Frame-time recorder for measuring (desempenho). Off unless the game runs
## with `--perf` after `--`. Every drawn frame's real duration is kept; each
## second prints one "perf:" line (average FPS, worst frame, frames over
## twice the median) and every frame over HITCH_MS prints a "tranco:" line
## with the physics frame, so a stall can be matched to a pop or a death in
## log.txt. On exit writes perf.txt to the --out folder with the totals.
##   "$GODOT" --path . --disable-vsync -- --level 8 --coop 4 --script ... --out DIR --perf

const HITCH_MS := 25.0          # a frame this long is a visible stutter at 60 Hz
const SKIP_S := 2.0             # loading and shader warm-up: not counted

var _last := 0
var _start := 0
var _sec: Array[float] = []     # frame times (ms) of the current second
var _all: Array[float] = []     # every counted frame time (ms)
var _secs: Array[float] = []    # average FPS of every counted second
var _hitches: Array[String] = []
var _sec_start := 0
var _gpu := 0.0                 # summed GPU / CPU render time (ms) of this second
var _cpu := 0.0
var _gpu_all := 0.0
var _cpu_all := 0.0
var _vp: RID
var _proc_all := 0.0            # summed Godot "process" time (scripts + engine idle step), ms
var _phys_all := 0.0            # summed physics step time, ms (one per tick, read per frame)
var _calls_all := 0.0           # summed draw calls


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -1000
	_start = Time.get_ticks_usec()
	_last = _start
	_sec_start = _start
	_vp = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp, true)
	# where a frame's time goes, without timers in other scripts: marks at the
	# start/end of the physics step and of _process, and around the draw
	var ps := Mark.new()
	ps.probe = self
	ps.what = 0
	ps.process_physics_priority = -1000
	add_child(ps)
	var pe := Mark.new()
	pe.probe = self
	pe.what = 1
	pe.process_physics_priority = 1000
	pe.process_priority = 1000
	add_child(pe)
	RenderingServer.frame_pre_draw.connect(func():
		_pre = Time.get_ticks_usec()
		if _proc_end > 0:
			_gap_us += _pre - _proc_end)
	RenderingServer.frame_post_draw.connect(func(): _draw_us += Time.get_ticks_usec() - _pre)


var _pre := 0
var _draw_us := 0.0             # frame_pre_draw .. frame_post_draw (the render), summed
var _phys_us := 0.0             # scripted physics steps, summed
var _proc_us := 0.0             # every _process, summed
var _phys_t0 := 0
var _proc_t0 := 0
var _proc_end := 0
var _gap_us := 0.0              # end of _process .. render start: the _draw() calls (deferred redraws)
var _br := [0.0, 0.0, 0.0, 0.0]      # whole-run sums of the three, for perf.txt


class Mark extends Node:
	var probe
	var what := 0
	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
	func _physics_process(_dt: float) -> void:
		if what == 0:
			probe._phys_t0 = Time.get_ticks_usec()
		else:
			probe._phys_us += Time.get_ticks_usec() - probe._phys_t0
	func _process(_dt: float) -> void:
		if what == 1:
			probe._proc_end = Time.get_ticks_usec()
			probe._proc_us += probe._proc_end - probe._proc_t0


func _process(_dt: float) -> void:
	var now := Time.get_ticks_usec()
	_proc_t0 = now
	var ms := (now - _last) / 1000.0
	_last = now
	if (now - _start) / 1e6 < SKIP_S:
		_sec_start = now
		_phys_us = 0.0
		_proc_us = 0.0
		_draw_us = 0.0
		_gap_us = 0.0
		return
	_sec.append(ms)
	_all.append(ms)
	var g := RenderingServer.viewport_get_measured_render_time_gpu(_vp)
	var c := RenderingServer.viewport_get_measured_render_time_cpu(_vp)
	_gpu += g
	_cpu += c
	_gpu_all += g
	_cpu_all += c
	_proc_all += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	_phys_all += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	_calls_all += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	if ms > HITCH_MS:
		var line := "tranco: %.1f ms no quadro de física %d" % [ms, Game.frame]
		_hitches.append(line)
		print(line)
	if now - _sec_start >= 1000000:
		var fps := _sec.size() / ((now - _sec_start) / 1e6)
		var s := _sec.duplicate()
		s.sort()
		var med: float = s[s.size() / 2]
		var over := 0
		for v in s:
			if v > med * 2.0:
				over += 1
		_secs.append(fps)
		print("perf: %.0f fps, pior %.1f ms, mediana %.2f ms, %d acima de 2x, desenho cpu %.2f gpu %.2f ms" % [fps, s[s.size() - 1], med, over, _cpu / s.size(), _gpu / s.size()])
		var n := float(s.size())
		print("perf us/quadro: fisica %.0f, process %.0f, _draw %.0f, render %.0f" % [_phys_us / n, _proc_us / n, _gap_us / n, _draw_us / n])
		_br[3] += _gap_us
		_gap_us = 0.0
		_br[0] += _phys_us
		_br[1] += _proc_us
		_br[2] += _draw_us
		_phys_us = 0.0
		_proc_us = 0.0
		_draw_us = 0.0
		_gpu = 0.0
		_cpu = 0.0
		# temporary section timers: any code can add microseconds to an Engine
		# meta named "pf_<what>"; printed here as microseconds per drawn frame
		var parts := []
		for k in Engine.get_meta_list():
			if String(k).begins_with("pf_"):
				parts.append("%s %.0f" % [String(k).substr(3), float(Engine.get_meta(k)) / s.size()])
				Engine.set_meta(k, 0)
		if not parts.is_empty():
			print("perf us/quadro: ", ", ".join(parts))
		_sec.clear()
		_sec_start = now


func _exit_tree() -> void:
	if _all.is_empty() or Game._out_dir == "":
		return
	var s := _all.duplicate()
	s.sort()
	var total := 0.0
	for v in s:
		total += v
	var lo := 1e9
	for f in _secs:
		lo = minf(lo, f)
	var out := FileAccess.open(Game._out_dir.path_join("perf.txt"), FileAccess.WRITE)
	if out == null:
		return
	out.store_line("quadros %d" % s.size())
	out.store_line("fps_medio %.1f" % (s.size() / (total / 1000.0)))
	out.store_line("fps_pior_segundo %.1f" % (lo if lo < 1e9 else 0.0))
	out.store_line("mediana_ms %.2f" % s[s.size() / 2])
	out.store_line("p99_ms %.2f" % s[mini(s.size() - 1, int(s.size() * 0.99))])
	out.store_line("pior_ms %.2f" % s[s.size() - 1])
	out.store_line("render_cpu_ms %.3f" % (_cpu_all / s.size()))
	out.store_line("render_gpu_ms %.3f" % (_gpu_all / s.size()))
	out.store_line("process_ms %.3f" % (_proc_all / s.size()))
	out.store_line("physics_ms %.3f" % (_phys_all / s.size()))
	out.store_line("draw_calls %.0f" % (_calls_all / s.size()))
	out.store_line("us_fisica %.0f" % (_br[0] / s.size()))
	out.store_line("us_process %.0f" % (_br[1] / s.size()))
	out.store_line("us_draw %.0f" % (_br[3] / s.size()))
	out.store_line("us_render %.0f" % (_br[2] / s.size()))
	out.store_line("trancos %d" % _hitches.size())
	for h in _hitches:
		out.store_line(h)

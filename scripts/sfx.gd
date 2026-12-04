extends Node
## Sound effects, synthesized at startup (no audio files needed).
## Sfx.play("grudou", pitch, volume_db)
##
## Every sound is a short recipe of tones and noise so the whole set shares
## one soft, gooey voice. Pitch is randomized a little on each play so
## repeated sounds do not machine-gun.

const RATE := 22050
const VOICES := 12

var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0
var _last_play := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	_build()


## desempenho: a sound still playing when the game quits kept its stream
## alive past the engine's cleanup ("2 ObjectDB instances were leaked at
## exit" at the end of scripted runs): stop and drop them on the way out.
## (The players have already left the tree here, so `playing` cannot tell:
## the last play time does.)
func _exit_tree() -> void:
	for p in _players:
		p.stop()
	if Time.get_ticks_msec() - _last_any < 1500:
		OS.delay_msec(150)   # the audio thread drops a stopped sound after a mix or two


var _last_any := -100000


func play(name: String, pitch := 1.0, db := 0.0) -> void:
	if not _streams.has(name):
		return
	# the same sound within 40 ms just once (e.g. four landings in one frame)
	var now := Time.get_ticks_msec()
	if now - int(_last_play.get(name, -1000)) < 40:
		return
	_last_play[name] = now
	_last_any = now
	Net.on_sfx(name, pitch, db)   # online hook: the host's sounds play on the clients too
	var p := _players[_next]
	_next = (_next + 1) % _players.size()
	p.stream = _streams[name]
	p.pitch_scale = clampf(pitch * randf_range(0.95, 1.05), 0.3, 3.0)
	p.volume_db = db
	p.play()


# --- recipes -------------------------------------------------------------------

func _build() -> void:
	# jump: quick rising chirp
	_streams.pulo = _make(0.13, func(t: float, d: float) -> float:
		var f := lerpf(330.0, 720.0, pow(t / d, 0.6))
		return _sq(t, f, 0.35) * 0.32 * _env(t, d, 0.005, 0.6))
	# stick: wet "bloop" that drops in pitch, with a squelch of noise
	_streams.grudou = _make(0.2, func(t: float, d: float) -> float:
		var f := lerpf(260.0, 95.0, t / d)
		var wob := 1.0 + 0.15 * sin(t * 90.0)
		return (sin(TAU * f * wob * t) * 0.6 + _noise() * 0.18 * _env(t, 0.06, 0.001, 0.3)) * _env(t, d, 0.004, 0.5))
	# pop: noise burst plus a "boing" that springs upward
	_streams.soltou = _make(0.32, func(t: float, d: float) -> float:
		var f := 140.0 + 700.0 * pow(t / d, 0.5)
		var boing := sin(TAU * f * t + 3.0 * sin(TAU * 18.0 * t)) * 0.45
		var burst := _noise() * 0.5 * exp(-t * 45.0)
		return (boing + burst) * _env(t, d, 0.002, 0.45))
	# landing: soft thud
	_streams.pousou = _make(0.09, func(t: float, d: float) -> float:
		var f := lerpf(140.0, 55.0, t / d)
		return (sin(TAU * f * t) * 0.7 + _noise() * 0.25 * exp(-t * 80.0)) * _env(t, d, 0.002, 0.7))
	# swap (solo): two-note blip
	_streams.troca = _make(0.14, func(t: float, d: float) -> float:
		var f := 660.0 if t < 0.06 else 990.0
		return _sq(t, f, 0.25) * 0.22 * _env(t, d, 0.003, 0.4))
	# checkpoint: bright arpeggio
	_streams.checkpoint = _make(0.36, func(t: float, d: float) -> float:
		var notes := [523.25, 659.25, 783.99]
		var i := mini(int(t / 0.09), 2)
		var lt: float = t - i * 0.09
		return (sin(TAU * notes[i] * t) * 0.5 + _sq(t, notes[i] * 2.0, 0.5) * 0.08) * exp(-lt * 9.0) * _env(t, d, 0.003, 0.2))
	# death: sad descending warble
	_streams.morreu = _make(0.5, func(t: float, d: float) -> float:
		var f := lerpf(420.0, 90.0, pow(t / d, 0.7)) * (1.0 + 0.04 * sin(t * 60.0))
		return (_sq(t, f, 0.5) * 0.28 + _noise() * 0.12 * exp(-t * 20.0)) * _env(t, d, 0.004, 0.3))
	# win: short happy jingle
	_streams.venceu = _make(0.9, func(t: float, d: float) -> float:
		var notes := [523.25, 659.25, 783.99, 1046.5]
		var step := 0.12
		var i := mini(int(t / step), 3)
		var lt: float = t - i * step
		var hold := 3.0 if i == 3 else 12.0
		var f: float = notes[i]
		return (sin(TAU * f * t) * 0.45 + sin(TAU * f * 2.0 * t) * 0.12 + _sq(t, f * 0.5, 0.5) * 0.06) * exp(-lt * hold) * _env(t, d, 0.003, 0.15))
	# plate pressed: click down
	_streams.placa = _make(0.08, func(t: float, d: float) -> float:
		return (sin(TAU * 900.0 * t) * exp(-t * 70.0) * 0.5 + _noise() * 0.2 * exp(-t * 120.0)) * _env(t, d, 0.001, 0.5))
	# gate opening: low slide up
	_streams.portao = _make(0.4, func(t: float, d: float) -> float:
		var f := lerpf(80.0, 160.0, t / d)
		return (_sq(t, f, 0.5) * 0.18 + sin(TAU * f * 2.0 * t) * 0.15) * _env(t, d, 0.03, 0.4))
	# gate closing: low slide down
	_streams.portao_fecha = _make(0.3, func(t: float, d: float) -> float:
		var f := lerpf(150.0, 70.0, t / d)
		return (_sq(t, f, 0.5) * 0.16 + sin(TAU * f * 2.0 * t) * 0.12) * _env(t, d, 0.02, 0.4))
	# all holding SOLTAR: charge tick
	_streams.carga = _make(0.07, func(t: float, d: float) -> float:
		return sin(TAU * 1200.0 * t) * 0.18 * _env(t, d, 0.002, 0.5))
	# lobby: join and start
	_streams.entrou = _make(0.18, func(t: float, d: float) -> float:
		var f := 520.0 if t < 0.07 else 780.0
		return (sin(TAU * f * t) * 0.45 + _sq(t, f, 0.5) * 0.08) * _env(t, d, 0.003, 0.4))
	_streams.comecar = _make(0.45, func(t: float, d: float) -> float:
		var f := lerpf(392.0, 784.0, minf(1.0, t / 0.25))
		return (sin(TAU * f * t) * 0.4 + _sq(t, f * 0.5, 0.5) * 0.1) * _env(t, d, 0.004, 0.35))
	_streams.menu = _make(0.05, func(t: float, d: float) -> float:
		return sin(TAU * 700.0 * t) * 0.3 * _env(t, d, 0.002, 0.5))
	# --- boss: A Tesourona ---
	# wind-up: metal ringing that rises and trembles
	_streams.tesoura_arma = _make(0.5, func(t: float, d: float) -> float:
		var f := lerpf(500.0, 1100.0, t / d)
		var trem := 0.6 + 0.4 * sin(TAU * 22.0 * t)
		return (sin(TAU * f * t) * 0.3 + sin(TAU * f * 1.51 * t) * 0.15 + _noise() * 0.05) * trem * _env(t, d, 0.02, 0.6))
	# snip: a sharp hiss and a bright metal "tchic"
	_streams.tesoura_corte = _make(0.22, func(t: float, d: float) -> float:
		var hiss := _noise() * 0.55 * exp(-t * 30.0)
		var ping := (sin(TAU * 2350.0 * t) * 0.3 + sin(TAU * 3470.0 * t) * 0.18) * exp(-t * 22.0)
		return (hiss + ping) * _env(t, d, 0.001, 0.4))
	# blades stuck in the floor: heavy thud plus a clang
	_streams.tesoura_crava = _make(0.45, func(t: float, d: float) -> float:
		var thud := sin(TAU * lerpf(110.0, 40.0, t / d) * t) * 0.7 * exp(-t * 12.0)
		var clang := (sin(TAU * 620.0 * t) * 0.2 + sin(TAU * 931.0 * t) * 0.14) * exp(-t * 7.0)
		return (thud + clang + _noise() * 0.3 * exp(-t * 40.0)) * _env(t, d, 0.001, 0.5))
	# hit on the screw: a clonk and a squeal that drops
	_streams.tesoura_ai = _make(0.6, func(t: float, d: float) -> float:
		var clonk := (sin(TAU * 880.0 * t) * 0.35 + sin(TAU * 1320.0 * t) * 0.2) * exp(-t * 14.0)
		var f := lerpf(1300.0, 300.0, pow(t / d, 0.6)) * (1.0 + 0.05 * sin(t * 70.0))
		var squeal := _sq(t, f, 0.3) * 0.16 * clampf(t * 12.0, 0.0, 1.0)
		return (clonk + squeal + _noise() * 0.25 * exp(-t * 50.0)) * _env(t, d, 0.001, 0.45))
	# sweep: noise that swells and passes
	_streams.tesoura_varre = _make(0.55, func(t: float, d: float) -> float:
		var k := t / d
		var sw := sin(PI * k)
		var n := _noise() * 0.4 * sw
		return (n + sin(TAU * lerpf(300.0, 900.0, k) * t) * 0.12 * sw) * _env(t, d, 0.01, 0.8))
	# laugh: chattering snips, tchic-tchic-tchic
	_streams.tesoura_ri = _make(0.7, func(t: float, d: float) -> float:
		var i := int(t / 0.11)
		var lt: float = t - i * 0.11
		var f := 1900.0 + 260.0 * float(i % 2) - 90.0 * i
		return ((sin(TAU * f * t) * 0.3 + _noise() * 0.35) * exp(-lt * 38.0)) * _env(t, d, 0.002, 0.3))
	# unscrewing: a ratchet that speeds up
	_streams.tesoura_desmonta = _make(0.55, func(t: float, d: float) -> float:
		var rate := lerpf(18.0, 45.0, t / d)
		var ph := fmod(t * rate, 1.0)
		return ((_noise() * 0.5 + sin(TAU * 1500.0 * t) * 0.2) * exp(-ph * 14.0)) * _env(t, d, 0.005, 0.6))
	# defeat: a big crash and a long falling clang
	_streams.tesoura_cai = _make(1.3, func(t: float, d: float) -> float:
		var crash := _noise() * 0.6 * exp(-t * 6.0)
		var f := lerpf(700.0, 160.0, pow(t / d, 0.5))
		var ring := (sin(TAU * f * t) * 0.25 + sin(TAU * f * 1.37 * t) * 0.15) * exp(-t * 2.0)
		return (crash + ring) * _env(t, d, 0.002, 0.35))
	# fury: snips chattering faster and higher, over a metal scrape
	_streams.tesoura_furia = _make(1.2, func(t: float, d: float) -> float:
		var rate := lerpf(8.0, 22.0, t / d)
		var ph := fmod(t * rate, 1.0)
		var snip := (sin(TAU * lerpf(1700.0, 2600.0, t / d) * t) * 0.3 + _noise() * 0.35) * exp(-ph * 16.0)
		var scrape := (_noise() * 0.18 + sin(TAU * lerpf(180.0, 340.0, t / d) * t) * 0.2) * (0.5 + 0.5 * sin(TAU * 9.0 * t))
		return (snip + scrape) * _env(t, d, 0.01, 0.3))
	# a screw going back in: a quick ratchet that ends on a click
	_streams.tesoura_volta = _make(0.6, func(t: float, d: float) -> float:
		var ph := fmod(t * 26.0, 1.0)
		var r := (_noise() * 0.4 + sin(TAU * 1200.0 * t) * 0.2) * exp(-ph * 18.0)
		var click := sin(TAU * 900.0 * t) * 0.4 * exp(-maxf(0.0, t - 0.48) * 40.0) * (1.0 if t > 0.48 else 0.0)
		return (r + click) * _env(t, d, 0.003, 0.2))
	# PICOTE: pinking shears, a quick zig-zag of three tiny snips
	_streams.tesoura_picota = _make(0.26, func(t: float, d: float) -> float:
		var i := int(t / 0.075)
		var lt: float = t - i * 0.075
		var f := 2900.0 - 380.0 * float(i % 2)
		return ((sin(TAU * f * t) * 0.25 + _noise() * 0.45) * exp(-lt * 70.0)) * _env(t, d, 0.001, 0.3))
	# TROCA refused during an attack: a dull double click
	_streams.tesoura_trava = _make(0.16, func(t: float, d: float) -> float:
		var lt := t if t < 0.07 else t - 0.07
		return (sin(TAU * 260.0 * t) * 0.5 + _noise() * 0.2) * exp(-lt * 60.0) * _env(t, d, 0.001, 0.3))

	# floor torn open: a long ripping scrape that ends in a crunch
	_streams.tesoura_rasga = _make(0.6, func(t: float, d: float) -> float:
		var k := t / d
		var rip := _noise() * 0.5 * (0.6 + 0.4 * sin(TAU * lerpf(30.0, 70.0, k) * t))
		var grind := _sq(t, lerpf(140.0, 90.0, k), 0.35) * 0.18
		var crunch := _noise() * 0.6 * exp(-maxf(0.0, t - 0.42) * 25.0) * (1.0 if t > 0.42 else 0.0)
		return (rip * (1.0 - k * 0.6) + grind + crunch) * _env(t, d, 0.004, 0.5))
	# string snipped, paper flutters down
	_streams.tesoura_varal = _make(0.8, func(t: float, d: float) -> float:
		var snip := (sin(TAU * 2600.0 * t) * 0.3 + _noise() * 0.4) * exp(-t * 40.0)
		var snip2 := (sin(TAU * 2300.0 * t) * 0.3 + _noise() * 0.4) * exp(-maxf(0.0, t - 0.12) * 40.0) * (1.0 if t > 0.12 else 0.0)
		var flutter := _noise() * 0.2 * (0.5 + 0.5 * sin(TAU * 14.0 * t)) * clampf((t - 0.15) * 4.0, 0.0, 1.0)
		return (snip + snip2 + flutter) * _env(t, d, 0.001, 0.5))
	# shockwave that separates: a low boom with a stretchy "plop" of goo
	_streams.tesoura_separa = _make(0.55, func(t: float, d: float) -> float:
		var boom := sin(TAU * lerpf(90.0, 35.0, t / d) * t) * 0.7 * exp(-t * 7.0)
		var plop := sin(TAU * lerpf(300.0, 700.0, minf(1.0, t / 0.2)) * t) * 0.25 * exp(-t * 9.0)
		return (boom + plop + _noise() * 0.25 * exp(-t * 30.0)) * _env(t, d, 0.002, 0.4))
	# the end: a bright little fanfare of rising snips that lands on a chord
	_streams.tesoura_fim = _make(1.6, func(t: float, d: float) -> float:
		var notes := [523.0, 659.0, 784.0, 1047.0]
		var i := mini(int(t / 0.14), 3)
		var lt: float = t - i * 0.14
		var f: float = notes[i]
		var lead := (sin(TAU * f * t) * 0.3 + _sq(t, f * 0.5, 0.5) * 0.06) * exp(-lt * (6.0 if i < 3 else 1.6))
		var snip := (_noise() * 0.25 + sin(TAU * 2400.0 * t) * 0.15) * exp(-lt * 45.0) * (1.0 if i < 3 else 0.0)
		var chord := 0.0
		if t > 0.42:
			chord = (sin(TAU * 523.0 * t) + sin(TAU * 659.0 * t) + sin(TAU * 784.0 * t)) * 0.09 * (0.8 + 0.2 * sin(TAU * 5.0 * t))
		return (lead + snip + chord) * _env(t, d, 0.004, 0.5))

func _make(dur: float, gen: Callable) -> AudioStreamWAV:
	var n := int(dur * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t := float(i) / RATE
		var v := clampf(float(gen.call(t, dur)), -1.0, 1.0)
		data.encode_s16(i * 2, int(v * 32000.0))
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = RATE
	s.stereo = false
	s.data = data
	return s


static func _sq(t: float, f: float, duty: float) -> float:
	return 1.0 if fmod(t * f, 1.0) < duty else -1.0


static func _noise() -> float:
	return randf_range(-1.0, 1.0)


## attack, then exponential-ish decay to the end
static func _env(t: float, d: float, attack: float, curve: float) -> float:
	if t < attack:
		return t / attack
	var k := clampf((t - attack) / maxf(0.001, d - attack), 0.0, 1.0)
	return pow(1.0 - k, 1.0 / maxf(0.05, curve))

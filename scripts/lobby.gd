extends Control
## Entry screen. A small menu first: "Jogar aqui" (everyone on this machine,
## as always), "Criar sala online" and "Entrar numa sala" (scripts/net.gd).
## On the join screens each device presses its jump button to take a seat
## (up to 4 in all). One player on this machine alone = solo mode (choose
## 2-4 characters, swap with "troca"); online always needs 2 or more.
## Drawn by hand: goo title, one card per seat with its character, and the
## real button caps of whoever is joining or starting.
##
## Capture (no one at the keys): -- --lobby-shot C:/out --join kbL,kbR,0 [--chars 3]
##   --lobby-mode menu|host|join  shows that screen instead (for screenshots)
##   --seat kbL  (host: sits a local device)   --lobby-connect IP  (client room)
##   --lobby-at F  shot frame (default 50)   --lobby-keep 1  keep running after it

enum Mode { MENU, LOCAL, HOST, JOIN, ROOM }
const MAX := 4
const CFG := "user://online.cfg"
const MENU_ITEMS := ["Jogar aqui", "Criar sala online", "Entrar numa sala"]
const MENU_SUB := ["todo mundo nesta máquina", "você abre, os amigos entram", "digite o IP de quem abriu"]

var mode := Mode.MENU
var _menu_i := 0
var _level := 0
var _t := 0.0
var _blobs: Array = []        # one Blob per card
var _joined_at := {}          # card -> time it filled
var _names: Array = []        # level names
var _shot_dir := ""
var _frame := 0
var _ip: LineEdit
var _err := ""                # this screen's own notice
var _shot_at := 50
var _shot_keep := false       # capture: keep running after the shot (online pairs)
var _hide_ip := true          # host screen: IPs hidden (streaming), remembered in CFG
var _key_i := 0               # gamepad keypad on the join screen
var _key_col := 0
const KEYS := ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", ".", "apaga", "Entrar"]


func _ready() -> void:
	RenderingServer.set_default_clear_color(Look.PAPER)
	if Game.capture:
		# a scripted level run is about to replace this scene: keep its setup
		set_physics_process(false)
		visible = false
		return
	Game.solo = false
	set_anchors_preset(Control.PRESET_FULL_RECT)
	for i in MAX:
		var b := Blob.new()
		b.setup(i)
		b.tag = false
		b.visible = false
		add_child(b)
		_blobs.append(b)
	for p in Game.levels:
		var nm := ""
		var f := FileAccess.open(p, FileAccess.READ)
		while f and not f.eof_reached():
			var line := f.get_line()
			if line.begins_with("nome:"):
				nm = line.substr(5).strip_edges()
				break
			if line.strip_edges() == "---":
				break
		_names.append(nm)
	_level = clampi(Net.lobby_level, 0, maxi(0, Game.levels.size() - 1))
	_hide_ip = _cfg_get("hide_ip", true)
	_make_ip_field()
	# back from a level: online rooms stay open
	if Net.is_host():
		_set_mode(Mode.HOST)
	elif Net.is_client():
		_set_mode(Mode.ROOM)
	else:
		Inp.players.clear()
		_set_mode(Mode.MENU)
	_capture_args()


func _capture_args() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k: String = a[i]
		var v: String = a[i + 1] if i + 1 < a.size() else ""
		match k:
			"--lobby-shot":
				_shot_dir = v
			"--join":
				_set_mode(Mode.LOCAL)
				for d in v.split(","):
					Inp.players.append(d if d.begins_with("kb") else int(d))
			"--chars":
				Game.char_count = int(v)
			"--lobby-mode":
				match v:
					"menu":
						_set_mode(Mode.MENU)
					"host":
						_set_mode(Mode.HOST)
					"join":
						_set_mode(Mode.JOIN)
			"--lobby-at":
				_shot_at = int(v)
			"--lobby-keep":
				_shot_keep = true
			"--lobby-pad":
				_force_pad = true
			"--lobby-ip":
				_ip.text = v
				_ip.caret_column = v.length()
			"--lobby-show-ip":
				_hide_ip = false
			"--seat":
				_seat_local(v if v.begins_with("kb") else int(v))
			"--lobby-connect":
				# a client sitting with the arrows side of the keyboard
				Net.join(v, ["kbR"])
				_set_mode(Mode.ROOM)
		i += 1


func _set_mode(m: Mode) -> void:
	var was := mode
	mode = m
	_err = ""
	_ip.visible = m == Mode.JOIN
	if m == Mode.JOIN:
		_ip.text = _last_ip()
		_ip.caret_column = _ip.text.length()
		_ip.grab_focus()
	else:
		_ip.release_focus()
	if m == Mode.HOST and not Net.is_host():
		var e := Net.host()
		if e != "":
			mode = Mode.MENU
			_err = e
			return
		Net.upnp_start()
	if m == Mode.MENU and was != Mode.MENU:
		Inp.players.clear()


# --- per frame ---------------------------------------------------------------

func _physics_process(dt: float) -> void:
	_t += dt
	_frame += 1
	match mode:
		Mode.MENU:
			_menu_tick()
		Mode.LOCAL:
			_local_tick()
		Mode.HOST:
			_host_tick()
		Mode.JOIN:
			_join_tick()
		Mode.ROOM:
			_room_tick()
	_refresh()
	if _shot_dir != "" and _frame == _shot_at:
		_save_shot()


func _menu_tick() -> void:
	for dev in Inp.all_devices():
		if Inp.dev_just(dev, "down"):
			_menu_i = (_menu_i + 1) % MENU_ITEMS.size()
			Sfx.play("menu")
		elif Inp.dev_just(dev, "up"):
			_menu_i = (_menu_i + MENU_ITEMS.size() - 1) % MENU_ITEMS.size()
			Sfx.play("menu", 0.9)
	for dev in Inp.all_devices():
		var ok := Inp.dev_just(dev, "start") or (not (dev is String) and Inp.dev_just(dev, "jump"))
		if not ok:
			continue
		Sfx.play("comecar", 1.2)
		Net.message = ""
		match _menu_i:
			0:
				_set_mode(Mode.LOCAL)
				_seat_local(dev)
			1:
				_set_mode(Mode.HOST)
				if mode == Mode.HOST:
					_seat_local(dev)
			2:
				_set_mode(Mode.JOIN)
		return


func _seat_local(dev) -> void:
	if not Inp.players.has(dev) and Inp.players.size() < MAX:
		Inp.players.append(dev)
		if Net.is_host():
			Net.host_changed()


## Everyone on this machine (as before the online part).
func _local_tick() -> void:
	for dev in Inp.all_devices():
		if Inp.dev_just(dev, "back"):
			if Inp.players.has(dev):
				Inp.players.erase(dev)
				Sfx.play("menu", 0.7)
			elif Inp.players.is_empty():
				_set_mode(Mode.MENU)
				Sfx.play("menu", 0.7)
			return
	for dev in Inp.all_devices():
		if Inp.dev_just(dev, "jump"):
			if not Inp.players.has(dev) and Inp.players.size() < MAX:
				Inp.players.append(dev)
				Sfx.play("entrou", 1.0 + 0.12 * (Inp.players.size() - 1))
			elif Inp.players.has(dev):
				_hello(Inp.players.find(dev))
	if Inp.players.size() > 0:
		var p0 = Inp.players[0]
		if Inp.players.size() == 1:
			if Inp.dev_just(p0, "right") and Game.char_count < 4:
				Game.char_count += 1
				Sfx.play("entrou", 1.0 + 0.12 * (Game.char_count - 1))
			if Inp.dev_just(p0, "left") and Game.char_count > 2:
				Game.char_count -= 1
				Sfx.play("menu", 0.8)
		if Inp.dev_just(p0, "down"):
			_pick_level()
		for d in Inp.players:
			if Inp.dev_just(d, "start"):
				Sfx.play("comecar")
				Game.solo = Inp.players.size() == 1
				Game.start_level(_level)
				return


func _hello(bi: int) -> void:
	if bi >= 0 and bi < _blobs.size():
		_blobs[bi].kick(Vector2(0.75, 1.3))   # hop hello
		Sfx.play("pulo", 1.0 + 0.1 * bi, -4.0)


func _pick_level() -> void:
	_level = (_level + 1) % maxi(1, Game.levels.size())
	Net.lobby_level = _level
	Sfx.play("menu")
	if Net.is_host():
		Net.host_changed()


func _local_players() -> Array:
	return Inp.players.filter(func(d): return not Inp.is_net(d))


## Host of an online room: locals sit like at home, remote players appear
## as their requests arrive (Net), the host starts.
func _host_tick() -> void:
	for dev in Inp.all_devices():
		# troca (Y / Tab / Shift) shows or hides the IPs; Back (pad) copies
		if Inp.dev_just(dev, "troca"):
			_hide_ip = not _hide_ip
			_cfg_set("hide_ip", _hide_ip)
			Sfx.play("menu", 1.1 if _hide_ip else 0.9)
		if not (dev is String) and Inp.dev_just(dev, "reset"):
			_copy_ip()
	for dev in Inp.all_devices():
		if Inp.dev_just(dev, "back"):
			if Inp.players.has(dev):
				Inp.players.erase(dev)
				Net.host_changed()
				Sfx.play("menu", 0.7)
			elif _local_players().is_empty():
				Net.close()
				_set_mode(Mode.MENU)
				Sfx.play("menu", 0.7)
			return
	for dev in Inp.all_devices():
		if Inp.dev_just(dev, "jump"):
			if not Inp.players.has(dev) and Inp.players.size() < MAX:
				Inp.players.append(dev)
				Net.host_changed()
				Sfx.play("entrou", 1.0 + 0.12 * (Inp.players.size() - 1))
			elif Inp.players.has(dev):
				_hello(Inp.players.find(dev))
	var locals := _local_players()
	if locals.is_empty():
		return
	if Inp.dev_just(locals[0], "down"):
		_pick_level()
	for d in locals:
		if Inp.dev_just(d, "start"):
			if Inp.players.size() < 2:
				_err = "Online precisa de pelo menos 2 personagens: espere alguém entrar."
				Sfx.play("menu", 0.6)
				return
			Sfx.play("comecar")
			Game.solo = false
			Game.start_level(_level)
			return


func _join_tick() -> void:
	for dev in Inp.all_devices():
		if Inp.dev_just(dev, "back"):
			_set_mode(Mode.MENU)
			Sfx.play("menu", 0.7)
			return
	# gamepads type on a little keypad: the stick/d-pad picks a key, A types it
	for j in Input.get_connected_joypads():
		var row := _key_i / 4
		var col := _key_i % 4
		if Inp.dev_just(j, "left") and row < 3:
			col = (col + 3) % 4
		if Inp.dev_just(j, "right") and row < 3:
			col = (col + 1) % 4
		if Inp.dev_just(j, "up"):
			row = (row + 3) % 4
		if Inp.dev_just(j, "down"):
			row = (row + 1) % 4
		if row < 3:
			_key_col = col
		var ni := 12 if row == 3 else row * 4 + _key_col
		if ni != _key_i:
			_key_i = ni
			Sfx.play("menu", 1.0 + 0.03 * ni, -8.0)
		if Inp.dev_just(j, "soltar"):
			_type_key("apaga")
		if Inp.dev_just(j, "jump"):
			if _type_key(KEYS[_key_i]):
				return
		if Inp.dev_just(j, "start"):
			_connect(_ip.text)
			return


## Keypad key: a digit or dot goes in at the caret. Returns true if it connected.
func _type_key(k: String) -> bool:
	var c := clampi(_ip.caret_column, 0, _ip.text.length())
	match k:
		"Entrar":
			_connect(_ip.text)
			return true
		"apaga":
			if c > 0:
				_ip.text = _ip.text.substr(0, c - 1) + _ip.text.substr(c)
				_ip.caret_column = c - 1
		_:
			if _ip.text.length() < _ip.max_length:
				_ip.text = _ip.text.substr(0, c) + k + _ip.text.substr(c)
				_ip.caret_column = c + 1
	Sfx.play("pulo", 1.2, -10.0)
	return false


func _connect(ip: String) -> void:
	ip = ip.strip_edges()
	var e := Net.join(ip, [])
	if e != "":
		_err = e
		Sfx.play("menu", 0.6)
		return
	_save_ip(ip)
	Sfx.play("comecar", 1.1)
	_set_mode(Mode.ROOM)


## Client in someone's room: up to 2 players from this machine take seats.
func _room_tick() -> void:
	if not Net.is_client():
		# the connection failed or the room closed
		var why := Net.message
		_set_mode(Mode.JOIN)
		_err = why
		return
	var wants: Array = Net.want_devs.duplicate()
	for dev in Inp.all_devices():
		if Inp.dev_just(dev, "back"):
			if wants.has(dev):
				wants.erase(dev)
				Net.client_set_wants(wants)
				Sfx.play("menu", 0.7)
			elif wants.is_empty():
				Net.leave("")
				_set_mode(Mode.MENU)
				Sfx.play("menu", 0.7)
			return
	for dev in Inp.all_devices():
		if Inp.dev_just(dev, "jump") and Net.connected:
			if not wants.has(dev) and wants.size() >= Net.MAX_LOCAL:
				_err = "Até %d jogadores por máquina." % Net.MAX_LOCAL
				Sfx.play("menu", 0.6)
			elif not wants.has(dev) and Net.roster.size() >= MAX:
				_err = "Sala cheia: já são %d personagens. Dá para assistir daqui." % MAX
				Sfx.play("menu", 0.6)
			elif not wants.has(dev):
				_err = ""
				wants.append(dev)
				Net.client_set_wants(wants)
				Sfx.play("entrou", 1.0 + 0.12 * Net.roster.size())
			elif wants.has(dev):
				_hello(_room_seat_of(Net.local_devs.find(dev)))


func _room_seat_of(li: int) -> int:
	var k := 0
	for i in Net.roster.size():
		if int(Net.roster[i][0]) == Net.my_id:
			if k == li:
				return i
			k += 1
	return -1


func net_room_closed() -> void:
	var why := Net.message
	_set_mode(Mode.MENU)
	_err = why


# --- remembered address -----------------------------------------------------------

func _last_ip() -> String:
	return String(_cfg_get("ip", ""))


func _save_ip(ip: String) -> void:
	_cfg_set("ip", ip)


func _cfg_get(key: String, def):
	var c := ConfigFile.new()
	if c.load(CFG) == OK:
		return c.get_value("online", key, def)
	return def


func _cfg_set(key: String, v) -> void:
	var c := ConfigFile.new()
	c.load(CFG)
	c.set_value("online", key, v)
	c.save(CFG)


## Host: the address friends type (public if the router opened the port).
func _share_ip() -> String:
	if Net.upnp_state == "ok" and Net.upnp_ip != "":
		return Net.upnp_ip
	if Net.tailscale_ip() != "":
		return Net.tailscale_ip()
	var lan: Array = Net.lan_ips()
	return String(lan[0]) if not lan.is_empty() else ""


func _copy_ip() -> void:
	var ip := _share_ip()
	if ip == "":
		return
	DisplayServer.clipboard_set(ip)
	Net.toast("IP copiado: é só colar para os amigos (Ctrl+V)", 2.5)
	Sfx.play("menu", 1.2)


func _unhandled_key_input(e: InputEvent) -> void:
	if mode == Mode.HOST and e is InputEventKey and e.pressed and not e.echo 			and e.keycode == KEY_C and (e.ctrl_pressed or e.meta_pressed):
		_copy_ip()


func _make_ip_field() -> void:
	_ip = LineEdit.new()
	_ip.placeholder_text = "ex.: 192.168.0.12"
	_ip.alignment = HORIZONTAL_ALIGNMENT_LEFT    # centred, the caret sat in the middle of the placeholder
	_ip.max_length = 64
	_ip.size = Vector2(240, 30)
	_ip.position = Vector2(320 - 120, 172)
	_ip.add_theme_font_override("font", Look.font(true))
	_ip.add_theme_font_size_override("font_size", 16)
	_ip.add_theme_color_override("font_color", Look.INK)
	_ip.add_theme_color_override("font_placeholder_color", Color(Look.INK, 0.35))
	_ip.add_theme_color_override("caret_color", Look.INK)
	var nb := Look.box(Look.WHITE, 12.0, 3.0, Look.INK)
	var fb := Look.box(Color(0, 0, 0, 0), 12.0, 3.0, Blob.COLORS[0])
	for b in [nb, fb]:
		b.content_margin_left = 14.0
		b.content_margin_right = 14.0
	_ip.add_theme_stylebox_override("normal", nb)
	_ip.add_theme_stylebox_override("focus", fb)
	_ip.text_submitted.connect(func(t): _connect(t))
	_ip.visible = false
	add_child(_ip)


func _save_shot() -> void:
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(_shot_dir)
	var nm: String = "lobby" if mode == Mode.LOCAL else "lobby_" + String(["menu", "local", "host", "join", "room"][mode])
	get_viewport().get_texture().get_image().save_png(_shot_dir.path_join(nm + ".png"))
	print("lobby: %d jogadores" % Inp.players.size())
	if _shot_keep:
		return
	Net.close()
	get_tree().quit()


# --- seats -------------------------------------------------------------------------

## What each card shows: null (empty) or {label, sub, online}.
func _seat(i: int):
	if i < 0:
		return null
	match mode:
		Mode.LOCAL:
			var solo := Inp.players.size() == 1
			if solo:
				if i >= Game.char_count:
					return null
				if i > 0:
					return {"label": "personagem %d" % (i + 1), "sub": "J1 controla", "online": false, "small": true}
				return {"label": "J1", "sub": Inp.dev_name(Inp.players[0]), "online": false}
			if i >= Inp.players.size():
				return null
			return {"label": "J%d" % (i + 1), "sub": Inp.dev_name(Inp.players[i]), "online": false}
		Mode.HOST:
			if i >= Inp.players.size():
				return null
			var d = Inp.players[i]
			return {"label": "J%d" % (i + 1), "sub": "Online" if Inp.is_net(d) else Inp.dev_name(d), "online": Inp.is_net(d)}
		Mode.ROOM:
			if i >= Net.roster.size():
				return null
			var e: Array = Net.roster[i]
			if int(e[0]) == Net.my_id:
				var li := int(e[1])
				var dn: String = Inp.dev_name(Net.local_devs[li]) if li < Net.local_devs.size() else ""
				return {"label": "J%d" % (i + 1), "sub": "Você · " + dn, "online": false}
			return {"label": "J%d" % (i + 1), "sub": "Anfitrião" if int(e[0]) == 1 else "Online", "online": true}
	return null


func _filled(i: int) -> bool:
	return _seat(i) != null


func _card_rect(i: int) -> Rect2:
	var s := get_viewport_rect().size
	var w := 118.0
	var gap := 14.0
	var total := MAX * w + (MAX - 1) * gap
	return Rect2(s.x * 0.5 - total * 0.5 + i * (w + gap), 110, w, 134)


func _cards_on() -> bool:
	return mode == Mode.LOCAL or mode == Mode.HOST or mode == Mode.ROOM


func _refresh() -> void:
	for i in MAX:
		var b: Blob = _blobs[i]
		var on := _cards_on() and _filled(i)
		if on and not b.visible:
			b.kick(Vector2(1.5, 0.55))
			_joined_at[i] = _t
		b.visible = on
		var r := _card_rect(i)
		b.position = r.position + Vector2(r.size.x * 0.5, 78)
		b.scale = Vector2.ONE * 2.2
		b.face = 1.0 if sin(_t * 0.7 + i * 1.7) > -0.3 else -1.0
	queue_redraw()


var _force_pad := false       # capture: --lobby-pad 1 draws the gamepad layout


func _pad() -> bool:
	return _force_pad or not Input.get_connected_joypads().is_empty()


# --- drawing -------------------------------------------------------------------------

func _draw() -> void:
	var s := get_viewport_rect().size
	_draw_backdrop(s)
	_draw_title(s)
	match mode:
		Mode.MENU:
			_draw_menu(s)
		Mode.JOIN:
			_draw_join(s)
		_:
			for i in MAX:
				_draw_card(i)
			_draw_footer(s)


func _draw_backdrop(s: Vector2) -> void:
	var step := 32.0
	var y := 0.0
	while y < s.y:
		var x := fmod(y / step, 2.0) * step * 0.5
		while x < s.x:
			draw_circle(Vector2(x, y), 1.3, Color(Look.PAPER_3, 0.55))
			x += step
		y += step
	# goo floor
	var pts := PackedVector2Array()
	for i in 41:
		var x := s.x * i / 40.0
		pts.append(Vector2(x, s.y - 34 + sin(x * 0.03 + _t * 1.5) * 3.0 + sin(x * 0.011) * 4.0))
	pts.append(Vector2(s.x, s.y))
	pts.append(Vector2(0, s.y))
	draw_colored_polygon(pts, Look.PAPER_2)


func _draw_title(s: Vector2) -> void:
	var word := "GRUDE"
	var sz := 66
	var f := Look.font(true)
	var widths: Array[float] = []
	var total := 0.0
	for ch in word:
		var w := f.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		widths.append(w)
		total += w - 2.0
	var x := s.x * 0.5 - total * 0.5
	var base := 74.0
	for i in word.length():
		var col: Color = Blob.COLORS[i % 4] if i < 4 else Blob.COLORS[0]
		var wob := sin(_t * 3.0 + i * 0.9)
		var at := Vector2(x + widths[i] * 0.5, base - 22 + wob * 2.0)
		draw_set_transform(at, wob * 0.04, Vector2(1.0 + wob * 0.03, 1.0 - wob * 0.03))
		var o := Vector2(-widths[i] * 0.5, 22)
		draw_string_outline(f, o + Vector2(0, 4), word[i], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, 14, Look.INK)
		draw_string_outline(f, o, word[i], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, 12, Look.INK)
		draw_string(f, o, word[i], HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)
		# goo drip under each letter
		var dx := o.x + widths[i] * (0.35 + 0.3 * fmod(i * 0.37, 1.0))
		var len := 6.0 + 5.0 * (0.5 + 0.5 * sin(_t * 1.3 + i * 2.1))
		draw_rect(Rect2(dx - 3.5, o.y - 4, 7, len + 2), Look.INK)
		draw_circle(Vector2(dx, o.y - 2 + len), 5.0, Look.INK)
		draw_rect(Rect2(dx - 2, o.y - 6, 4, len + 2), col)
		draw_circle(Vector2(dx, o.y - 2 + len), 3.5, col)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		x += widths[i] - 2.0
	var tag := "encostou, grudou."
	match mode:
		Mode.HOST:
			tag = "sala online · você é o anfitrião"
		Mode.ROOM:
			tag = "sala online"
		Mode.JOIN:
			tag = "entrar numa sala online"
	Look.text_c(self, Vector2(s.x * 0.5, 96), tag, 12, Look.INK, 0, Color.TRANSPARENT, false)


func _draw_menu(s: Vector2) -> void:
	for i in MENU_ITEMS.size():
		var on := i == _menu_i
		var c := Vector2(s.x * 0.5, 140 + i * 44)
		var w := 250.0
		var pulse := 1.0 + (0.03 * sin(_t * 5.0) if on else 0.0)
		draw_set_transform(c, 0.0, Vector2(pulse, pulse))
		var r := Rect2(Vector2(-w * 0.5, -17), Vector2(w, 34))
		draw_style_box(Look.box(Look.INK, 17.0), Rect2(r.position + Vector2(0, 4), r.size))
		var fill: Color = Blob.COLORS[i] if on else Look.WHITE
		draw_style_box(Look.box(fill, 17.0, 3.0, Look.INK), r)
		Look.text_c(self, Vector2(0, -4), MENU_ITEMS[i], 14, Look.WHITE if on else Look.INK, 4 if on else 0, Look.INK)
		Look.text_c(self, Vector2(0, 10), MENU_SUB[i], 9, Look.WHITE if on else Color(Look.INK, 0.6), 0, Color.TRANSPARENT, false)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if on:
			var bx := c.x - w * 0.5 - 18.0 + sin(_t * 6.0) * 2.0
			draw_colored_polygon(PackedVector2Array([Vector2(bx - 6, c.y - 7), Vector2(bx + 4, c.y), Vector2(bx - 6, c.y + 7)]), Look.INK)
	var keys := "[▲] [▼] escolhe   [A] ou [Start] confirma" if _pad() else "[W] [S] ou [↑] [↓] escolhe   [Enter] confirma"
	Look.rich(self, Vector2(s.x * 0.5, 284), keys, 10, Look.INK)
	_draw_notice(s, 308, _err if _err != "" else Net.message)


func _draw_notice(s: Vector2, y: float, txt: String) -> void:
	if txt == "":
		return
	var w := minf(Look.text_w(txt, 10, false) + 24.0, s.x - 20.0)
	var r := Rect2(Vector2(s.x * 0.5 - w * 0.5, y - 10), Vector2(w, 20))
	draw_style_box(Look.box(Look.WHITE, 10.0, 2.0, Look.HAZARD), r)
	Look.text_c(self, Vector2(s.x * 0.5, y), txt, 10, Look.INK, 0, Color.TRANSPARENT, false)


func _draw_join(s: Vector2) -> void:
	Look.text_c(self, Vector2(s.x * 0.5, 138), "IP de quem criou a sala", 13, Look.INK)
	Look.text_c(self, Vector2(s.x * 0.5, 156), "porta %d · Ctrl+V cola" % Net.PORT, 9, Color(Look.INK, 0.6), 0, Color.TRANSPARENT, false)
	var y := 226.0
	if _pad():
		_draw_keypad(Vector2(s.x * 0.5, 210))
		Look.rich(self, Vector2(s.x * 0.5, 300), "[A] digita   [X] apaga   [Start] entra   [B] volta", 10, Look.INK)
		_draw_notice(s, 322, _err if _err != "" else Net.message)
		return
	Look.rich(self, Vector2(s.x * 0.5, y), "[Enter] entra   [Esc] volta", 10, Look.INK)
	Look.text_c(self, Vector2(s.x * 0.5, y + 24), "Mesma rede: o IP local (192.168...). Pela internet: o IP público com a porta aberta, ou uma VPN (Tailscale 100.x, Radmin, ZeroTier).",
		9, Color(Look.INK, 0.65), 0, Color.TRANSPARENT, false)
	_draw_notice(s, 314, _err if _err != "" else Net.message)


## Gamepad keypad under the address field: 4 x 3 keys plus a wide "Entrar".
func _draw_keypad(top: Vector2) -> void:
	var kw := 40.0
	var kh := 16.0
	var gap := 4.0
	var w := 4 * kw + 3 * gap
	for i in KEYS.size():
		var r: Rect2
		if i == 12:
			r = Rect2(top + Vector2(-w * 0.5, 3 * (kh + gap)), Vector2(w, kh))
		else:
			r = Rect2(top + Vector2(-w * 0.5 + (i % 4) * (kw + gap), (i / 4) * (kh + gap)), Vector2(kw, kh))
		var on := i == _key_i
		draw_style_box(Look.box(Look.INK, 8.0), Rect2(r.position + Vector2(0, 2), r.size))
		var fill: Color = Blob.COLORS[0] if on else (Look.EXIT if i == 12 else Look.WHITE)
		draw_style_box(Look.box(fill, 8.0, 2.0, Look.INK), r)
		var small: bool = String(KEYS[i]).length() > 1
		Look.text_c(self, r.get_center() + Vector2(0, -0.5), KEYS[i], 9 if small else 12,
			Look.WHITE if on else Look.INK, 3 if on else 0, Look.INK, not small)


func _draw_card(i: int) -> void:
	var r := _card_rect(i)
	var seat = _seat(i)
	var col: Color = Blob.COLORS[i]
	if seat == null:
		# empty seat: dashed outline and how to join
		var dash := Color(Look.INK, 0.35)
		var per := 2.0 * (r.size.x + r.size.y)
		var d := fmod(_t * 12.0, 10.0)
		while d < per:
			var p0 := _perim(r, d)
			var p1 := _perim(r, minf(d + 5.0, per))
			draw_line(p0, p1, dash, 2.0)
			d += 10.0
		Look.text_c(self, r.position + Vector2(r.size.x * 0.5, 22), "J%d" % (i + 1), 13, Color(Look.INK, 0.35))
		draw_circle(r.position + Vector2(r.size.x * 0.5, 62), 14.0, Color(col, 0.25))
		Look.text_c(self, r.position + Vector2(r.size.x * 0.5, 61), "+", 20, Color(col.darkened(0.3), 0.8))
		var label := "aperte"
		if mode == Mode.HOST or mode == Mode.ROOM:
			label = "online, ou aperte"
		Look.text_c(self, r.position + Vector2(r.size.x * 0.5, 88), label, 10 if label == "aperte" else 9, Color(Look.INK, 0.6), 0, Color.TRANSPARENT, false)
		var keys := []
		if _pad():
			keys.append("A")
		if not Inp.players.has("kbL") and not Net.want_devs.has("kbL"):
			keys.append("W")
		if not Inp.players.has("kbR") and not Net.want_devs.has("kbR"):
			keys.append("↑")
		var row := "  ".join(keys.map(func(k): return "[%s]" % k))
		Look.rich(self, r.position + Vector2(r.size.x * 0.5, 108), row, 10, Look.INK, 0.85)
		return
	var pop := clampf((_t - float(_joined_at.get(i, -9.0))) / 0.25, 0.0, 1.0)
	var grow := (1.0 - pop) * 4.0
	var rr := r.grow(grow)
	draw_style_box(Look.box(Look.INK, 14.0), Rect2(rr.position + Vector2(0, 4), rr.size))
	draw_style_box(Look.box(Look.WHITE, 14.0, 3.0, Look.INK), rr)
	# colour band and spotlight
	var band := Look.corner_box(col, 12, 3)
	draw_style_box(band, Rect2(rr.position + Vector2(3, 3), Vector2(rr.size.x - 6, 26)))
	draw_set_transform(r.position + Vector2(r.size.x * 0.5, 106), 0.0, Vector2(1.0, 0.28))
	draw_circle(Vector2.ZERO, 34.0, Color(col, 0.3))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var small := bool(seat.get("small", false))
	Look.text_c(self, r.position + Vector2(r.size.x * 0.5, 16), seat.label, 10 if small else 13, Look.WHITE, 4, col.darkened(0.45))
	Look.text_c(self, r.position + Vector2(r.size.x * 0.5, r.size.y - 14), seat.sub, 10, Look.INK, 0, Color.TRANSPARENT, false)
	if seat.online:
		_online_mark(r.position + Vector2(r.size.x - 16, 16), col)


## Little "on the wire" mark: a dot with two arcs.
func _online_mark(at: Vector2, col: Color) -> void:
	draw_circle(at, 9.0, Look.INK)
	draw_circle(at, 7.5, Look.WHITE)
	draw_circle(at + Vector2(0, 3), 1.8, col.darkened(0.3))
	draw_arc(at + Vector2(0, 3), 4.0, -PI * 0.8, -PI * 0.2, 6, col.darkened(0.3), 1.6)
	draw_arc(at + Vector2(0, 3), 7.0, -PI * 0.78, -PI * 0.22, 8, col.darkened(0.3), 1.6)


func _perim(r: Rect2, d: float) -> Vector2:
	if d < r.size.x:
		return r.position + Vector2(d, 0)
	d -= r.size.x
	if d < r.size.y:
		return Vector2(r.end.x, r.position.y + d)
	d -= r.size.y
	if d < r.size.x:
		return Vector2(r.end.x - d, r.end.y)
	d -= r.size.x
	return Vector2(r.position.x, r.end.y - d)


func _draw_footer(s: Vector2) -> void:
	match mode:
		Mode.LOCAL:
			_footer_local(s)
		Mode.HOST:
			_footer_host(s)
		Mode.ROOM:
			_footer_room(s)


func _footer_local(s: Vector2) -> void:
	var y := 266.0
	if Inp.players.is_empty():
		var msg := "Aperte [A] no controle, ou [W] / [↑] no teclado, para entrar" if _pad() else "Aperte [W] ou [↑] no teclado para entrar"
		Look.rich(self, Vector2(s.x * 0.5, y + 8), msg, 12, Look.INK)
		Look.text_c(self, Vector2(s.x * 0.5, y + 34), "1 a 4 jogadores: controles, ou dois no mesmo teclado (WASD e setas). Sozinho também dá.",
			10, Color(Look.INK, 0.65), 0, Color.TRANSPARENT, false)
		Look.rich(self, Vector2(s.x * 0.5, y + 54), "[%s] volta" % ("B" if _pad() else "Esc"), 9, Color(Look.INK, 0.7))
		return
	var p0 = Inp.players[0]
	var lines := []
	if Inp.players.size() == 1:
		var lk := "◀" if not (p0 is String) else ("A" if p0 == "kbL" else "←")
		var rk := "▶" if not (p0 is String) else ("D" if p0 == "kbL" else "→")
		lines.append("Modo solo: [%s] %d personagens [%s]     no jogo, [%s] troca quem você controla" % [lk, Game.char_count, rk, Inp.glyph(p0, "troca")])
	else:
		lines.append("%d jogadores  ·  para soltar, todos seguram %s juntos" % [Inp.players.size(), _soltar_glyphs()])
	lines.append(_level_line(p0))
	for i in lines.size():
		Look.rich(self, Vector2(s.x * 0.5, y + i * 20), lines[i], 10, Look.INK)
	_start_button(s, y + 56, p0)


func _level_line(dev) -> String:
	var dk := "▼" if not (dev is String) else ("S" if dev == "kbL" else "↓")
	var nm: String = _names[_level] if _level < _names.size() else ""
	return "Fase %d · %s   [%s] muda" % [_level + 1, nm, dk]


func _start_button(s: Vector2, y: float, dev) -> void:
	var go := "[%s] COMEÇAR" % Inp.glyph(dev, "start")
	var w := Look.rich_w(go, 13) + 30.0
	var pulse := 1.0 + 0.04 * sin(_t * 5.0)
	var c := Vector2(s.x * 0.5, y)
	draw_set_transform(c, 0.0, Vector2(pulse, pulse))
	draw_style_box(Look.box(Look.INK, 16.0), Rect2(Vector2(-w * 0.5, -13 + 4), Vector2(w, 28)))
	draw_style_box(Look.box(Look.EXIT, 16.0, 3.0, Look.INK), Rect2(Vector2(-w * 0.5, -14), Vector2(w, 28)))
	Look.rich(self, Vector2.ZERO, go, 13, Look.INK)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _footer_host(s: Vector2) -> void:
	var y := 258.0
	var lan: Array = Net.lan_ips()
	var lan_txt := ", ".join(lan.slice(0, 2)) if not lan.is_empty() else "sem rede local"
	if _hide_ip and not lan.is_empty():
		lan_txt = "IP escondido"
	var l1 := "Sala aberta (porta %d)  ·  na mesma rede: %s" % [Net.PORT, lan_txt]
	var ts := Net.tailscale_ip()
	if ts != "":
		l1 += "  ·  Tailscale: %s" % ("IP escondido" if _hide_ip else ts)
	Look.text_c(self, Vector2(s.x * 0.5, y), l1, 10, Look.INK)
	var l2 := ""
	var warn := false
	match Net.upnp_state:
		"busy":
			l2 = "Pela internet: pedindo para o roteador abrir a porta..."
		"ok":
			l2 = "Pela internet: %s  (o roteador abriu a porta %d)" % ["IP escondido" if _hide_ip else Net.upnp_ip, Net.PORT]
		"fail":
			l2 = "Pela internet: %s. Amigos de outra rede: abra a porta %d (UDP) ou usem Radmin / ZeroTier." % [Net.upnp_msg, Net.PORT]
			warn = true
	if l2 != "":
		Look.text_c(self, Vector2(s.x * 0.5, y + 13), l2, 9, Look.HAZARD.darkened(0.2) if warn else Color(Look.INK, 0.75), 0, Color.TRANSPARENT, false)
	# streaming: the IPs stay hidden until asked; copying works either way
	var tg := "[%s] %s o IP" % ["Y" if _pad() else "Tab", "mostra" if _hide_ip else "esconde"]
	tg += "   [%s] copia" % ("Back" if _pad() else "Ctrl+C")
	Look.rich(self, Vector2(s.x * 0.5, y + 27), tg, 9, Color(Look.INK, 0.8))
	var locals := _local_players()
	if locals.is_empty():
		Look.rich(self, Vector2(s.x * 0.5, y + 46), "Aperte [%s] para sentar aqui também   ·   [%s] fecha a sala" % ["A" if _pad() else "W", "B" if _pad() else "Esc"], 10, Look.INK)
		_draw_notice(s, y + 68, _err)
		return
	Look.rich(self, Vector2(s.x * 0.5, y + 44), _level_line(locals[0]), 10, Look.INK)
	if _err != "":
		_draw_notice(s, y + 68, _err)
	elif Inp.players.size() < 2:
		Look.text_c(self, Vector2(s.x * 0.5, y + 68), "Esperando alguém entrar...", 11, Color(Look.INK, 0.7))
	else:
		_start_button(s, y + 68, locals[0])


func _footer_room(s: Vector2) -> void:
	var y := 262.0
	if not Net.connected:
		Look.text_c(self, Vector2(s.x * 0.5, y + 8), "Conectando em %s..." % Net._join_ip, 13, Look.INK)
		Look.rich(self, Vector2(s.x * 0.5, y + 34), "[%s] desiste" % ("B" if _pad() else "Esc"), 10, Look.INK)
		return
	var nm: String = _names[Net.lobby_level] if Net.lobby_level < _names.size() else ""
	Look.text_c(self, Vector2(s.x * 0.5, y), "Fase %d · %s   (o anfitrião escolhe)" % [Net.lobby_level + 1, nm], 10, Look.INK)
	var notice := _err if _err != "" else Net.note
	if notice != "":
		_draw_notice(s, y + 22, notice)
	elif Net.want_devs.is_empty():
		var msg := "Aperte [A] ou [W] / [↑] para sentar (até 2 nesta máquina)" if _pad() else "Aperte [W] ou [↑] para sentar (até 2 nesta máquina)"
		Look.rich(self, Vector2(s.x * 0.5, y + 22), msg, 11, Look.INK)
	else:
		Look.text_c(self, Vector2(s.x * 0.5, y + 22), "Esperando o anfitrião começar...", 12, Look.INK)
	Look.rich(self, Vector2(s.x * 0.5, y + 46), "[%s] sai da sala" % ("B" if _pad() else "Esc"), 9, Color(Look.INK, 0.7))


func _soltar_glyphs() -> String:
	var seen := []
	for d in Inp.players:
		if Inp.is_net(d):
			continue
		var g := "[%s]" % Inp.glyph(d, "soltar")
		if not seen.has(g):
			seen.append(g)
	return " / ".join(seen)

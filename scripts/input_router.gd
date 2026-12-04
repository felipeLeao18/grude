extends Node
## Reads every input device each physics frame and exposes per-player actions.
## Devices: "kbL" (WASD side), "kbR" (arrows side) or an int joypad id.
## In scripted mode (capture/tests) player slots read from `overrides` instead.
## Online: a remote player is one more device, "net:<peer>:<i>" (its <i>-th
## local player); Net feeds its state every poll (see scripts/net.gd).

const ACTIONS := ["left", "right", "up", "down", "jump", "soltar", "troca", "start", "reset", "back"]

var players: Array = []          # device per human player slot
var scripted := false
var overrides := {}              # slot -> {action: bool}

var _now := {}
var _prev := {}
# INP_TRACE=1: print every slot's button changes and the clumps' positions
# (frame-tagged), to diff an online host run against the offline one
var _trace := OS.get_environment("INP_TRACE") != ""


func _ready() -> void:
	process_priority = -100
	process_physics_priority = -100


func _physics_process(_dt: float) -> void:
	poll()


func poll() -> void:
	_prev = _now
	_now = {}
	for dev in all_devices():
		_now[_key(dev)] = _read(dev)
	for dev in players:
		if dev is String and dev.begins_with("net:"):
			_now[dev] = Net.remote_poll(dev)
	if scripted:
		for slot in overrides.keys():
			var s := {}
			for a in ACTIONS:
				s[a] = bool(overrides[slot].get(a, false))
			_now["p%d" % slot] = s
	if _trace:
		_trace_tick()


func _trace_tick() -> void:
	var lv: Node = Net.level_node()
	var fr: int = (Net.tick - Net.level_start) if Net.is_host() else Game.frame
	if lv != null and (fr < 60 or fr % 10 == 0):
		var ps := []
		for c in lv.clumps:
			if is_instance_valid(c):
				ps.append("%.3f,%.3f v%.2f,%.2f f%d pp%d" % [c.global_position.x, c.global_position.y, c.velocity.x, c.velocity.y, int(c.is_on_floor()), int(c.is_physics_processing())])
		print("POS [%d] %s" % [fr, " ".join(ps)])
	for i in players.size() if not players.is_empty() else overrides.size():
		var k := _slot_key(i)
		var a: Dictionary = _now.get(k, {})
		var b: Dictionary = _prev.get(k, {})
		for act in ACTIONS:
			if bool(a.get(act, false)) != bool(b.get(act, false)):
				print("INP [%d] slot%d %s=%d" % [fr, i, act, int(bool(a.get(act, false)))])


func all_devices() -> Array:
	var a: Array = ["kbL", "kbR"]
	a.append_array(Input.get_connected_joypads())
	return a


func _key(dev) -> String:
	return str(dev)


func _slot_key(slot: int) -> String:
	# online capture mixes scripted slots ("p0") with remote ones ("net:..")
	if slot >= 0 and slot < players.size():
		return _key(players[slot])
	if scripted:
		return "p%d" % slot
	return ""


# --- per player slot -------------------------------------------------------

func pressed(slot: int, action: String) -> bool:
	var k := _slot_key(slot)
	return bool(_now.get(k, {}).get(action, false))


func just(slot: int, action: String) -> bool:
	var k := _slot_key(slot)
	return bool(_now.get(k, {}).get(action, false)) and not bool(_prev.get(k, {}).get(action, false))


func axis_x(slot: int) -> float:
	return float(int(pressed(slot, "right")) - int(pressed(slot, "left")))


# --- per raw device (lobby) ------------------------------------------------

func dev_just(dev, action: String) -> bool:
	var k := _key(dev)
	return bool(_now.get(k, {}).get(action, false)) and not bool(_prev.get(k, {}).get(action, false))


## Raw state of one device this frame (online: the client sends it).
func dev_state(dev) -> Dictionary:
	return _now.get(_key(dev), {})


func is_net(dev) -> bool:
	return dev is String and dev.begins_with("net:")


func any_just(action: String) -> bool:
	for dev in all_devices():
		if dev_just(dev, action):
			return true
	return false


func _read(dev) -> Dictionary:
	var s := {}
	if dev is String:
		if dev == "kbL":
			s.left = Input.is_physical_key_pressed(KEY_A)
			s.right = Input.is_physical_key_pressed(KEY_D)
			s.up = Input.is_physical_key_pressed(KEY_W)
			s.down = Input.is_physical_key_pressed(KEY_S)
			s.jump = Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_SPACE)
			s.soltar = Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_E)
			s.troca = Input.is_physical_key_pressed(KEY_TAB) or Input.is_physical_key_pressed(KEY_Q)
			s.start = Input.is_physical_key_pressed(KEY_ENTER) or Input.is_physical_key_pressed(KEY_ESCAPE)
			s.reset = Input.is_physical_key_pressed(KEY_R)
			s.back = Input.is_physical_key_pressed(KEY_ESCAPE)     # menus only
		else:
			s.left = Input.is_physical_key_pressed(KEY_LEFT)
			s.right = Input.is_physical_key_pressed(KEY_RIGHT)
			s.up = Input.is_physical_key_pressed(KEY_UP)
			s.down = Input.is_physical_key_pressed(KEY_DOWN)
			s.jump = Input.is_physical_key_pressed(KEY_UP)
			s.soltar = Input.is_physical_key_pressed(KEY_DOWN)
			s.troca = Input.is_physical_key_pressed(KEY_SHIFT) and not Input.is_physical_key_pressed(KEY_TAB)
			s.start = Input.is_physical_key_pressed(KEY_KP_ENTER)
			s.reset = Input.is_physical_key_pressed(KEY_BACKSPACE)
			s.back = Input.is_physical_key_pressed(KEY_ESCAPE)
	else:
		var j: int = dev
		var ax := Input.get_joy_axis(j, JOY_AXIS_LEFT_X)
		var ay := Input.get_joy_axis(j, JOY_AXIS_LEFT_Y)
		s.left = ax < -0.4 or Input.is_joy_button_pressed(j, JOY_BUTTON_DPAD_LEFT)
		s.right = ax > 0.4 or Input.is_joy_button_pressed(j, JOY_BUTTON_DPAD_RIGHT)
		s.up = ay < -0.5 or Input.is_joy_button_pressed(j, JOY_BUTTON_DPAD_UP)
		s.down = ay > 0.5 or Input.is_joy_button_pressed(j, JOY_BUTTON_DPAD_DOWN)
		s.jump = Input.is_joy_button_pressed(j, JOY_BUTTON_A)
		s.soltar = Input.is_joy_button_pressed(j, JOY_BUTTON_X) or Input.is_joy_button_pressed(j, JOY_BUTTON_RIGHT_SHOULDER)
		s.troca = Input.is_joy_button_pressed(j, JOY_BUTTON_Y)
		s.start = Input.is_joy_button_pressed(j, JOY_BUTTON_START)
		s.reset = Input.is_joy_button_pressed(j, JOY_BUTTON_BACK)
		s.back = Input.is_joy_button_pressed(j, JOY_BUTTON_B)
	return s


# --- button names shown on screen (PT-BR, controller first) ----------------

func glyph(dev, action: String) -> String:
	if is_net(dev):
		# someone on another machine: show this screen's own buttons
		return main_glyph(action)
	if dev is String and dev.begins_with("p") and dev.length() <= 2:
		dev = "kbL"     # a scripted slot
	if dev is String:
		var L := {"jump": "W", "soltar": "S", "troca": "Tab", "start": "Enter", "reset": "R", "move": "A D"}
		var R := {"jump": "↑", "soltar": "↓", "troca": "Shift", "start": "Enter", "reset": "Backspace", "move": "← →"}
		return (L if dev == "kbL" else R).get(action, action)
	var P := {"jump": "A", "soltar": "X", "troca": "Y", "start": "Start", "reset": "Back", "move": "Analógico"}
	return P.get(action, action)


func dev_name(dev) -> String:
	if is_net(dev):
		return "Online"
	if dev is String:
		return "Teclado (WASD)" if dev == "kbL" else "Teclado (setas)"
	return "Controle %d" % (int(dev) + 1)


## Glyph for whoever is playing: if any joypad is in use, show pad buttons.
func main_glyph(action: String) -> String:
	if scripted or players.is_empty():
		return glyph(0 if not Input.get_connected_joypads().is_empty() else "kbL", action)
	var first = null
	for d in players:
		if is_net(d):
			continue
		if not (d is String):
			return glyph(d, action)
		if first == null:
			first = d
	if first == null:
		return glyph(0 if not Input.get_connected_joypads().is_empty() else "kbL", action)
	return glyph(first, action)

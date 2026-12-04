class_name Balance
extends RefCounted
## Everything that changes with how many characters are in the room.
## "Room" = characters in the level (co-op: players; solo: chosen count).
##
## Level files can scale with the room:
##   placa a: todos          everyone
##   placa a: todos-1        everyone but one
##   placa a: 2=1 3=2 4=3    value for 2, 3 and 4 characters (largest key <= room)
##   dica 4: ...             hint used from 4 characters up
##   --- 3                   grid used from 3 characters up (plain "---" is the base grid)

## Seconds a SOLTAR press keeps counting after it is released. More people
## means a harder "all at once", so bigger rooms get a little forgiveness.
const HOLD_GRACE := {2: 0.0, 3: 0.12, 4: 0.2}


static func room() -> int:
	return maxi(1, Game.characters())


## Seconds a clump waits for the rest of the team after the first jump press
## (co-op only; fires at once when everyone has pressed).
## deaths/restarts with no new checkpoint before the level's "dica" nudge shows
const HINT_AFTER := 4
## ...or this many seconds with no new checkpoint (sticking points that do not kill)
const HINT_AFTER_S := 150.0

const JUMP_GATHER := {2: 0.08, 3: 0.12, 4: 0.15}


static func jump_gather() -> float:
	if Game.solo:
		return 0.0
	return float(JUMP_GATHER.get(clampi(room(), 2, 4), 0.0))


static func hold_grace() -> float:
	if Game.solo:
		return 0.0
	return float(HOLD_GRACE.get(clampi(room(), 2, 4), 0.0))


## Reads a "placa" value for the current room.
static func plate_need(spec: String) -> int:
	return pick_int(spec, room())


static func pick_int(spec: String, n: int) -> int:
	spec = spec.strip_edges()
	if spec.begins_with("todos"):
		var rest := spec.substr(5).strip_edges()
		return maxi(1, n + (int(rest) if rest != "" else 0))
	if spec.contains("="):
		var best_k := -1
		var best_v := 1
		var low_k := 99
		var low_v := 1
		for tok in spec.split(" ", false):
			var kv := tok.split("=")
			if kv.size() != 2:
				continue
			var k := int(kv[0])
			var v := int(kv[1])
			if k <= n and k > best_k:
				best_k = k
				best_v = v
			if k < low_k:
				low_k = k
				low_v = v
		return best_v if best_k >= 0 else low_v
	return maxi(1, int(spec))


## Picks "key N" from meta: the largest N <= room, else the plain key.
static func pick_meta(meta: Dictionary, key: String) -> String:
	var n := room()
	var best := -1
	var out: String = meta.get(key, "")
	for k in meta.keys():
		var ks: String = k
		if ks.begins_with(key + " "):
			var num := ks.substr(key.length() + 1)
			if num.is_valid_int() and int(num) <= n and int(num) > best:
				best = int(num)
				out = meta[k]
	return out

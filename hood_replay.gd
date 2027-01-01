extends Node
## HOOD instant replay (single-player, client-side).
##
## F6   start / stop recording (rolling buffer of the last KEEP_SECONDS)
## F7   start / stop replay of the recorded buffer
##
## While replaying (game is paused, HUD hidden, the real characters and bodies are
## driven from the recording; everything is restored when you exit):
##   Space            pause / play
##   Left / Right     scrub -/+ 2 s        Home / End  jump to start / end
##   [ / ]            slower / faster      (0.125x .. 4x)
##   1  free-fly camera   (WASD move, Q/E down/up, mouse look, Shift fast, Ctrl slow, wheel speed)
##   2  gun camera, looking forward, canted
##   3  gun camera, looking back at the shooter, canted
##   4  orbit camera around the target (mouse to orbit, wheel to zoom)
##   T  next target character (the player first)
##   Shift+arrows / PgUp/PgDn   move the mounted camera,  Ctrl+arrows / PgUp/PgDn  rotate / roll
##   F10  print the mounted camera offsets    F11 reset them
##   H    show / hide the timeline bar
##
## Recorded: the player and nearby NPC characters (global transform + every bone pose)
## and nearby RigidBody3D/vehicles (transform), plus shot effects.
##
## Saved replays (beta):
##   F5   save the current recording to <game folder>/replays (auto name)
##   Esc menu -> "Replays" tile: browser to play / rename / delete saved replays.
## A loaded replay can't drive the original nodes (they belong to another session),
## so it drives proxy characters / vehicles / props rebuilt from the recorded scene paths.

const TAG := "[Replay] "
const VERSION := "1.1.0-beta7"
const SAVE_FORMAT := 1
const SAVE_EXT := "hreplay"
const PV_PATH := "res://scripts/core/player_views.gd"   # the game's culling viewpoint helper
const RAIL_PATH := "res://scripts/world/crowd_rail.gd"   # 0.15+: far pedestrians without an NPC
const CHAR_SCENE := "res://scenes/characters/base_character.tscn"
const KEEP_SECONDS := 60.0
const CFG_PATH := "user://hood_replay.cfg"
const MAX_REC_DEFAULT := 300.0   # recording stops by itself after this many seconds
const MAX_REC_MIN := 60.0
const MAX_REC_MAX := 1800.0
const MAX_REC_STEP := 60.0
const HZ := 30.0
const MAX_CHARS := 24
const CHAR_RADIUS := 50.0
const MAX_BODIES := 40
const BODY_RADIUS := 40.0
const MAX_VEH := 20      # vehicles are recorded separately so loose props can't crowd them out
const VEH_RADIUS := 250.0
const MAX_DOORS := 60
const DOOR_RADIUS := 80.0
const SCAN_BUDGET := 1500

enum S { IDLE, RECORDING, REPLAY }

var _state := S.IDLE
var _frames: Array = []        # {t: float, c: {id: [Transform3D, PackedFloat32Array]}, b: {id: Transform3D}}
var _clock := 0.0
var _acc := 0.0

# scene scan (incremental, so there is no hitch)
var _scan_stack: Array = []
var _found_chars: Array = []
var _found_bodies: Array = []
var _cand_chars: Array = []
var _cand_bodies: Array = []
var _found_veh: Array = []
var _found_doors: Array = []
var _cand_doors: Array = []
var _door_paths: Dictionary = {}   # instance id -> node path string
var _door_nodes: Dictionary = {}   # path string -> swing door driven in this replay
var _doors_live: Dictionary = {}   # path string -> [amount, latch, sign, pim list] before replay
var _cand_veh: Array = []
var _wheel_cache: Dictionary = {}   # vehicle id -> Array of VehicleWheel3D
var _wheels_live: Dictionary = {}   # wheel id -> local Transform3D before replay
var _skel_cache: Dictionary = {}
var _meta: Dictionary = {}      # id -> {model, scale, look} (chars) / {kind, scene, paint} (bodies)
var _standins: Dictionary = {}  # id -> stand-in / proxy node for freed nodes and loaded replays
var _wmeta: Dictionary = {}     # wheel/panel id -> [vehicle id, path relative to the vehicle]
var _held_meta: Dictionary = {} # held key -> {item: item id}
var _rec_player_id := 0         # recorded id of the local player's character
var _loaded := false            # the buffer being replayed came from a file
var _loaded_name := ""
var _stash: Dictionary = {}     # the live recording, parked while a loaded replay plays
var _wheel_nodes: Dictionary = {}  # wheel id -> node driven during this replay
var _own_hidden: Array = []     # [node, visible] of the live player, hidden for loaded replays

# world culling during replay (see _world_begin)
var _pv: Script
var _pv_focus_id := 0
var _cull_queue: Array = []
var _cull_t := 0.0
var _cull_cars: Dictionary = {}  # vehicle -> body shown before the replay
var _cull_npcs: Dictionary = {}
var _cull_ints: Dictionary = {}
var _driven: Dictionary = {}     # instance ids the replay drives (and their ancestors)

# saved replays / browser
var _replay_dir := ""
var _br_layer: CanvasLayer
var _br_list: VBoxContainer
var _br_status: Label
var _br_pause: Control           # pause window hidden while the browser is up
var _pause_win_id := 0
var _pause_tile: Control
var _pause_tile2: Control
var _br_head: HBoxContainer
var _pause_ref: Control
var _pause_poll := 0.0
var _pause_failed := false
var _saving := false

# shot effects (tracers, sounds, flashes, sparks, blood)
var _events: Array = []         # {t, kind, ...}
var _found_pool: Array = []     # pooled nodes found by the scanner (BloodBurst, MuzzleFlash)
var _pool: Array = []
var _prev_state: Dictionary = {}
var _ev_last := -1.0
var _fx: Array = []             # live replay effects: {node, kind, t0, t1, p0, p1}
var _fx_mesh: Mesh
var _fx_mat_spark: StandardMaterial3D
var _fx_mat_blood: StandardMaterial3D

# replay
var _t := 0.0
var _playing := true
var _speed := 1.0
var _mode := 1
var _live: Dictionary = {}     # id -> saved live state
var _hud_saved: Dictionary = {}
var _hud_t := 0.0
var _player: Node
var _real_cam: Camera3D
var _real_cam_visible := true
var _real_cam_xf := Transform3D.IDENTITY
var _real_cam_pim := 0
var _cam: Camera3D
var _free_pos := Vector3.ZERO
var _yaw := 0.0
var _pitch := 0.0
var _free_speed := 4.0
var _orbit_yaw := 0.0
var _orbit_pitch := -0.15
var _orbit_dist := 3.0
var _target_id := 0
var _mount: Node3D
var _mount_t := 0.0
const FP_FORWARD := 0.08 # metres the first-person view sits in front of the game camera (toward the gun)
var _fp_hid_standin := false
var _pos_adj := {2: Vector3.ZERO, 3: Vector3.ZERO, 5: Vector3.ZERO}
var _rot_adj := {2: Vector3.ZERO, 3: Vector3.ZERO, 5: Vector3.ZERO}
var _layer: CanvasLayer
var _bar_bg: ColorRect
var _bar_fill: ColorRect
var _label: Label
var _help: Label
var _rec_cam := Transform3D.IDENTITY
var _max_rec := MAX_REC_DEFAULT   # auto-stop limit in seconds (adjustable, saved in CFG_PATH)
var _rec_layer: CanvasLayer
var _no_player_t := 0.0
var _vhs_mode := 0                # VHS filter: 0 off, 1 while recording / replaying, 2 always
var _vhs_skip := false            # V in a replay turns the filter off for that replay
var _play_badge := true           # PLAY / PAUSE badge during replay
var _play_layer: CanvasLayer
var _play_icon_play: Control
var _play_icon_pause: Control
var _play_text: Label
var _play_btn: Button
var _vhs_layer: CanvasLayer
var _vhs_btn: Button
var _vhs_mat: ShaderMaterial
var _vhs_amt := {"shake": 1.0, "smear": 1.0, "noise": 1.0, "scan": 1.0}  # 0 to 2, 1 = default look
var _vhs_vals := {}
var _vhs_sliders := {}
var _rec_dot: Label
var _rec_time: Label
var _rec_val: Label               # limit readout in the browser
var _unsaved := false  # the live recording has not been written to disk yet
var _rec_fov := 75.0
var _rec_cam_ok := false
var _rec_tp := false   # the recorded view was filmed from outside (skateboard, third person)
var _base_fov := 75.0

# Rebindable keys: [id, label, default combo, scope]. A combo is a keycode plus modifier
# masks (Ctrl+F6 ...); 0 = not bound. Scope "any" works in game and in a replay, "replay"
# only in a replay, "game" only outside one (the gun camera autoload reads these too).
const KEY_ACTIONS := [
	["record", "Record on/off", KEY_F6, "any"], ["replay", "Replay on/off", KEY_F7, "any"],
	["save", "Save recording", KEY_F5, "any"], ["vhs", "VHS filter mode", KEY_F2, "any"],
	["pause", "Pause / play", KEY_SPACE, "replay"], ["back", "Scrub back 2 s", KEY_LEFT, "replay"],
	["fwd", "Scrub forward 2 s", KEY_RIGHT, "replay"], ["start", "Jump to start", KEY_HOME, "replay"],
	["end", "Jump to end", KEY_END, "replay"], ["slower", "Slower", KEY_BRACKETLEFT, "replay"],
	["faster", "Faster", KEY_BRACKETRIGHT, "replay"], ["mode1", "Free camera", KEY_1, "replay"],
	["mode2", "Gun cam forward", KEY_2, "replay"], ["mode3", "Gun cam back", KEY_3, "replay"],
	["mode4", "Orbit camera", KEY_4, "replay"], ["mode5", "First person", KEY_5, "replay"],
	["target", "Next target", KEY_T, "replay"], ["help", "Controls panel", KEY_F4, "replay"],
	["timeline", "Timeline bar", KEY_H, "replay"], ["vhs_skip", "VHS off (this replay)", KEY_V, "replay"],
	["badge", "Play badge", KEY_P, "replay"], ["offsets", "Print cam offsets", KEY_F10, "replay"],
	["reset", "Reset cam offsets", KEY_F11, "replay"],
	["gc_toggle", "Gun cam on/off", KEY_F8, "game"], ["gc_next", "Next preset", KEY_F9, "game"],
	["gc_prev", "Previous preset", KEY_MASK_SHIFT | KEY_F9, "game"],
	["gc_print", "Print offsets", KEY_F10, "game"], ["gc_reset", "Reset preset", KEY_F11, "game"],
]
const KEY_GROUPS := [["any", "RECORDING  (in game and in a replay)"], ["replay", "IN A REPLAY"],
	["game", "GUN CAMERA  (hood_gun_cam.gd)"]]
const MOD_KEYS := [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]
const CAM_ADJ_KEYS := [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_PAGEUP, KEY_PAGEDOWN]
const FLY_KEYS := [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E]
var _keys := {}          # action id -> combo
var _key_btns := {}
var _rebind_id := ""


func _keys_default() -> void:
	for a in KEY_ACTIONS:
		_keys[a[0]] = int(a[2])


func _action(id: String) -> Array:
	for a in KEY_ACTIONS:
		if a[0] == id:
			return a
	return []


func _key_label(id: String) -> String:
	var a := _action(id)
	return String(a[1]) if not a.is_empty() else id


func _key_scope(id: String) -> String:
	var a := _action(id)
	return String(a[3]) if not a.is_empty() else "any"


func _combo_name(c: int) -> String:
	return "unbound" if c == 0 else OS.get_keycode_string(c)


func _kn(id: String) -> String:
	return _combo_name(int(_keys.get(id, 0)))


func _scopes_overlap(a: String, b: String) -> bool:
	return a == b or a == "any" or b == "any"


static func _event_combo(e: InputEventKey) -> int:
	var kc := int(e.keycode) if e.keycode != KEY_NONE else int(e.physical_keycode)
	if kc == 0:
		return 0
	if e.shift_pressed:
		kc |= KEY_MASK_SHIFT
	if e.ctrl_pressed:
		kc |= KEY_MASK_CTRL
	if e.alt_pressed:
		kc |= KEY_MASK_ALT
	if e.meta_pressed:
		kc |= KEY_MASK_META
	return kc


func _match_combo(c: int, in_replay: bool) -> String:
	if c == 0:
		return ""
	for a in KEY_ACTIONS:
		var sc: String = a[3]
		if sc == "game" or (sc == "replay" and not in_replay):
			continue   # gun camera keys are handled by the GunCam autoload
		if int(_keys[a[0]]) == c:
			return a[0]
	return ""


func _action_for(e: InputEventKey, in_replay: bool) -> String:
	var found := _match_combo(_event_combo(e), in_replay)
	if found == "" and in_replay and e.shift_pressed and not (e.ctrl_pressed or e.alt_pressed \
			or e.meta_pressed) and not CAM_ADJ_KEYS.has(e.keycode):
		found = _match_combo(int(e.keycode), true)   # Shift held for fast free-fly
	return found


func _key_reserved(c: int, scope: String) -> String:
	var kc := c & KEY_CODE_MASK
	var mods := c & KEY_MODIFIER_MASK
	if kc == KEY_ESCAPE:
		return "Esc closes menus and replays"
	if CAM_ADJ_KEYS.has(kc) and (mods & (KEY_MASK_SHIFT | KEY_MASK_CTRL)) != 0:
		return "Shift/Ctrl + arrows and PgUp/PgDn move the cameras"
	if scope != "game" and FLY_KEYS.has(kc) and (mods & ~KEY_MASK_SHIFT) == 0:
		return "W A S D Q E fly the free camera in a replay"
	return ""


func _game_action_for(c: int) -> String:
	# The game's own bindings (Settings > Controls), so a clash can be pointed out.
	for act in InputMap.get_actions():
		var an := String(act)
		if an.begins_with("ui_"):
			continue
		for ev in InputMap.action_get_events(act):
			var k := ev as InputEventKey
			if k == null:
				continue
			var kc := int(k.keycode)
			if kc == 0 and k.physical_keycode != KEY_NONE:
				kc = int(DisplayServer.keyboard_get_keycode_from_physical(k.physical_keycode))
			if kc == 0 or kc != (c & KEY_CODE_MASK):
				continue
			var m := 0
			if k.shift_pressed: m |= KEY_MASK_SHIFT
			if k.ctrl_pressed: m |= KEY_MASK_CTRL
			if k.alt_pressed: m |= KEY_MASK_ALT
			if m == 0 or m == (c & KEY_MODIFIER_MASK):
				return an
	return ""


func _help_text() -> String:
	return ("REPLAY CONTROLS   (%s hide / show this)\n%s  pause / play        %s / %s  scrub 2 s\n"
		+ "%s / %s  start / end    %s / %s  slower / faster\n"
		+ "%s  free-fly (WASD, Q/E, mouse, wheel speed, Shift fast)\n"
		+ "%s  gun cam forward        %s  gun cam looking back\n"
		+ "%s  orbit (mouse, wheel)   %s  first person   %s  next target\n"
		+ "Shift + arrows / PgUp PgDn  move gun cam\n"
		+ "Ctrl + arrows / PgUp PgDn   rotate / roll gun cam\n"
		+ "%s print offsets   %s reset   %s timeline bar   %s filter   %s play icon   %s filter mode\n"
		+ "Esc / %s  exit replay.   Keys: Esc menu > Replay Settings") % [_kn("help"), _kn("pause"), _kn("back"), _kn("fwd"),
		_kn("start"), _kn("end"), _kn("slower"), _kn("faster"), _kn("mode1"), _kn("mode2"),
		_kn("mode3"), _kn("mode4"), _kn("mode5"), _kn("target"), _kn("offsets"), _kn("reset"),
		_kn("timeline"), _kn("vhs_skip"), _kn("badge"), _kn("vhs"), _kn("replay")]


func _begin_rebind(id: String) -> void:
	_rebind_id = id
	_sync_key_buttons()
	_br_msg("Press the new key or combination for \"%s\" (Ctrl, Shift and Alt work). Esc cancels." % _key_label(id))


func _br_msg(msg: String) -> void:
	if _br_status != null and is_instance_valid(_br_status):
		_br_status.text = msg


func _finish_rebind(c: int) -> void:
	var id := _rebind_id
	_rebind_id = ""
	if c == KEY_ESCAPE:
		_br_msg("Cancelled")
		_sync_key_buttons()
		return
	var scope := _key_scope(id)
	var why := _key_reserved(c, scope)
	if why != "":
		_br_msg("%s can't be used: %s. Pick another key." % [_combo_name(c), why])
	else:
		var note := ""
		for a in KEY_ACTIONS:
			if a[0] != id and int(_keys[a[0]]) == c and _scopes_overlap(scope, a[3]):
				_keys[a[0]] = 0   # one key, one action
				_save_setting("key_" + a[0], 0)
				note += "  \"%s\" was on that key and is now unbound." % a[1]
		_keys[id] = c
		_save_setting("key_" + id, c)
		var g := _game_action_for(c)
		if g != "":
			note += "  Heads up: the game also uses %s (%s)." % [_combo_name(c), g]
		_br_msg("%s is now %s.%s" % [_key_label(id), _combo_name(c), note])
		_keys_changed()
	_sync_key_buttons()


func _unbind_key(id: String) -> void:
	_rebind_id = ""
	_keys[id] = 0
	_save_setting("key_" + id, 0)
	_keys_changed()
	_sync_key_buttons()
	_br_msg("%s is now unbound." % _key_label(id))


func _reset_keys() -> void:
	_rebind_id = ""
	_keys_default()
	for a in KEY_ACTIONS:
		_save_setting("key_" + a[0], int(a[2]))
	_keys_changed()
	_sync_key_buttons()
	_br_msg("Keys reset to defaults")


func _keys_changed() -> void:
	if _help != null and is_instance_valid(_help):
		_help.text = _help_text()
	var gc := get_node_or_null(^"/root/GunCam")
	if gc != null and gc.has_method("reload_keys"):
		gc.call("reload_keys")


func _sync_key_buttons() -> void:
	for id in _key_btns:
		var b: Button = _key_btns[id]
		if is_instance_valid(b):
			b.text = "press keys..." if id == _rebind_id else _kn(id)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 1000  # run after the game's own _process so we read final poses
	get_tree().node_added.connect(_on_node_added)
	_keys_default()
	_load_settings()
	_apply_vhs.call_deferred()
	print(TAG, "loaded v", VERSION, ". %s record, %s replay, %s save replay, Esc menu -> Replays / Replay Settings" \
		% [_kn("record"), _kn("replay"), _kn("save")])


# ------------------------------------------------------------------ shot effect recording

func _script_name(n: Node) -> String:
	var s = n.get_script()
	return String(s.resource_path) if s != null else ""


func _on_node_added(n: Node) -> void:
	if _state != S.RECORDING:
		return
	if n is AudioStreamPlayer3D:
		var st = n.stream
		var rp: String = String(st.resource_path) if st != null else ""
		if rp.contains("/Weapons/") or rp.contains("explosion"):
			_events.append({"t": _clock, "kind": "snd", "stream": st, "vol": n.volume_db,
				"pitch": n.pitch_scale, "maxd": n.max_distance, "unit": n.unit_size,
				"pos": n.global_position if n.is_inside_tree() else Vector3.ZERO})
		return
	if not (n is Node3D):
		return
	if n.name == &"BulletSparks":
		_events.append({"t": _clock, "kind": "spark", "pos": n.global_position,
			"normal": -n.global_basis.z})
		return
	if _script_name(n).ends_with("/projectile.gd"):
		var ev := {"t": _clock, "kind": "proj", "p0": n.global_position, "p1": n.global_position,
			"end": _clock + 0.35, "shotgun": false}
		_events.append(ev)
		n.tree_exiting.connect(_on_proj_exit.bind(ev, n))


func _on_proj_exit(ev: Dictionary, n: Node) -> void:
	if is_instance_valid(n) and n is Node3D:
		ev["p1"] = (n as Node3D).global_position
		ev["end"] = maxf(_clock, float(ev["t"]) + 0.03)


var _gun_ms := 0            # when the recording started (engine clock)
var _gun_began: Dictionary = {}   # voice id -> start time of the shot last seen on it


func _poll_gunfire() -> void:
	# 0.15+: layered gunshots play on a fixed set of reused voices ("Gunfire" in the world's
	# viewport), so no new node appears. Each voice notes when its shot began.
	var pl := _local_player()
	var pool: Node = pl.get_viewport().get_node_or_null(^"Gunfire") if pl != null and pl.is_inside_tree() else null
	if pool == null:
		return
	for p in pool.get_children():
		if not (p is AudioStreamPlayer3D) or not p.playing or p.stream == null:
			continue
		var began := int(p.get_meta(&"began", 0))
		var vid: int = p.get_instance_id()
		if began < _gun_ms or _gun_began.get(vid, -1) == began:
			continue
		_gun_began[vid] = began
		_events.append({"t": _clock, "kind": "snd", "stream": p.stream, "vol": p.volume_db,
			"pitch": p.pitch_scale, "maxd": p.max_distance, "unit": p.unit_size,
			"pos": p.global_position, "att": p.attenuation_model, "pan": p.panning_strength})


func _poll_pooled() -> void:
	# Blood bursts and the muzzle flash are pooled/reused nodes: detect the moment
	# they switch on.
	for n in _pool:
		if not is_instance_valid(n):
			continue
		var id: int = n.get_instance_id()
		if n is CPUParticles3D:
			var on: bool = n.emitting
			if on and not _prev_state.get(id, false):
				_events.append({"t": _clock, "kind": "blood", "pos": n.global_position,
					"normal": -n.global_basis.z})
			_prev_state[id] = on
		elif n is OmniLight3D:
			var on2: bool = n.visible
			if on2 and not _prev_state.get(id, false):
				_events.append({"t": _clock, "kind": "flash", "pos": n.global_position,
					"energy": n.light_energy})
			_prev_state[id] = on2


# ------------------------------------------------------------------ input

func _input(event: InputEvent) -> void:
	if _rebind_id != "" and event is InputEventKey and event.pressed and not event.echo:
		if MOD_KEYS.has(event.keycode):
			return   # wait for the key that goes with the modifier
		get_viewport().set_input_as_handled()
		_finish_rebind(KEY_ESCAPE if event.keycode == KEY_ESCAPE else _event_combo(event))
		return
	if _browser_open():
		# The browser sits on top of the pause menu: Esc closes the browser only.
		if event is InputEventKey and event.pressed and not event.echo \
				and event.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_close_browser(true)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if _state != S.REPLAY and get_viewport().gui_get_focus_owner() is LineEdit:
			return   # typing in a text box
		var act := _action_for(event, _state == S.REPLAY)
		if act in ["save", "vhs", "record", "replay"]:
			get_viewport().set_input_as_handled()   # ours: the game and later handlers don't get it
		match act:
			"save":
				if _state != S.REPLAY:
					_save_current("")
				return
			"vhs":
				_set_vhs_mode((_vhs_mode + 1) % 3)
				_notify("VHS filter: " + VHS_NAMES[_vhs_mode])
				return
			"record":
				_toggle_record()
				return
			"replay":
				_toggle_replay()
				return
		if _state == S.REPLAY:
			# Swallow the key so the game (pause menu, chat, GunCam F8...) never sees it.
			get_viewport().set_input_as_handled()
			if event.keycode == KEY_ESCAPE:
				_stop_replay()
				return
			_replay_key(event, act)
	elif event is InputEventMouseMotion and _state == S.REPLAY:
		var looking: bool = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
		if looking:
			var r: Vector2 = event.relative * 0.0025
			if _mode == 4:
				_orbit_yaw -= r.x
				_orbit_pitch = clampf(_orbit_pitch - r.y, -1.4, 1.4)
			else:
				_yaw -= r.x
				_pitch = clampf(_pitch - r.y, -1.55, 1.55)
	elif event is InputEventMouseButton and event.pressed and _state == S.REPLAY:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_wheel(-1.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_wheel(1.0)


func _wheel(dir: float) -> void:
	if _mode == 4:
		_orbit_dist = clampf(_orbit_dist + dir * 0.3, 0.8, 15.0)
	else:
		_free_speed = clampf(_free_speed * (0.85 if dir < 0.0 else 1.18), 0.5, 60.0)


func _replay_key(event: InputEventKey, act: String) -> void:
	var dur := _duration()
	match act:
		"pause":
			_playing = not _playing
			if _playing and _t >= dur:
				_t = 0.0
		"back":
			_t = clampf(_t - 2.0, 0.0, dur)
		"fwd":
			_t = clampf(_t + 2.0, 0.0, dur)
		"start":
			_t = 0.0
		"end":
			_t = dur
		"slower":
			_speed = maxf(0.125, _speed * 0.5)
		"faster":
			_speed = minf(4.0, _speed * 2.0)
		"mode1", "mode2", "mode3", "mode4", "mode5":
			_set_mode(int(act.substr(4)))
		"target":
			_next_target()
		"help":
			if _help != null:
				_help.visible = not _help.visible
		"vhs_skip":
			_vhs_skip = not _vhs_skip
			_notify("VHS filter " + ("off" if _vhs_skip else "on") + " for this replay")
		"badge":
			_set_play_badge(not _play_badge)
		"timeline":
			if _layer != null:
				_layer.visible = not _layer.visible
		"offsets":
			if _pos_adj.has(_mode):
				print(TAG, "mode ", _mode, " pos adj=", _pos_adj[_mode], " rot adj=", _rot_adj[_mode])
		"reset":
			if _pos_adj.has(_mode):
				_pos_adj[_mode] = Vector3.ZERO
				_rot_adj[_mode] = Vector3.ZERO


# ------------------------------------------------------------------ recording

func _local_player() -> Node:
	var n := get_tree().get_first_node_in_group(&"local_player")
	return n if n != null and is_instance_valid(n) else null


func _fmt_time2(secs: float) -> String:
	var t := int(secs)
	return "%02d:%02d" % [t / 60, t % 60]


func _fmt_time(secs: float) -> String:
	var t := int(secs)
	return "%d:%02d" % [t / 60, t % 60]


func _load_settings() -> void:
	var cf := ConfigFile.new()
	if cf.load(CFG_PATH) == OK:
		_max_rec = clampf(float(cf.get_value("replay", "max_record_seconds", MAX_REC_DEFAULT)), MAX_REC_MIN, MAX_REC_MAX)
		_vhs_mode = clampi(int(cf.get_value("replay", "vhs_mode", 2 if bool(cf.get_value("replay", "vhs_filter", false)) else 0)), 0, 2)
		_play_badge = bool(cf.get_value("replay", "playback_badge", true))
		for a in KEY_ACTIONS:
			var kc := int(cf.get_value("replay", "key_" + a[0], a[2]))
			if kc >= 0 and _key_reserved(kc, a[3]) == "":
				_keys[a[0]] = kc
		for k in _vhs_amt:
			_vhs_amt[k] = clampf(float(cf.get_value("replay", "vhs_" + k, 1.0)), 0.0, 2.0)


func _save_setting(key: String, v: Variant) -> void:
	var cf := ConfigFile.new()
	cf.load(CFG_PATH)
	cf.set_value("replay", key, v)
	cf.save(CFG_PATH)


const VHS_NAMES := ["off", "while recording and replaying", "always (gameplay too)"]


func _set_vhs_mode(m: int) -> void:
	_vhs_mode = m
	_save_setting("vhs_mode", m)
	_sync_setting_buttons()
	_apply_vhs()


func _set_vhs_amt(k: String, v: float) -> void:
	_vhs_amt[k] = clampf(v, 0.0, 2.0)
	_save_setting("vhs_" + k, _vhs_amt[k])
	_push_vhs_params()
	if _vhs_vals.has(k) and is_instance_valid(_vhs_vals[k]):
		_vhs_vals[k].text = "%d%%" % roundi(_vhs_amt[k] * 100.0)


func _push_vhs_params() -> void:
	if _vhs_mat != null:
		for k in _vhs_amt:
			_vhs_mat.set_shader_parameter(k, _vhs_amt[k])


func _set_play_badge(on: bool) -> void:
	_play_badge = on
	_save_setting("playback_badge", on)
	_sync_setting_buttons()
	if _state == S.REPLAY:
		_build_play_badge()


func _sync_setting_buttons() -> void:
	if _vhs_btn != null and is_instance_valid(_vhs_btn):
		_vhs_btn.text = "  VHS FILTER: " + ["OFF", "RECORDING / REPLAY", "ALWAYS"][_vhs_mode] + "  "
	if _play_btn != null and is_instance_valid(_play_btn):
		_play_btn.text = "  PLAYBACK ICON: " + ("ON" if _play_badge else "OFF") + "  "


func _vhs_wanted() -> bool:
	match _vhs_mode:
		2:
			return true
		1:
			return _state == S.RECORDING or (_state == S.REPLAY and not _vhs_skip)
	return false


func _build_play_badge() -> void:
	if _play_layer != null and is_instance_valid(_play_layer):
		_play_layer.queue_free()
	_play_layer = null
	if not _play_badge or _state != S.REPLAY:
		return
	_play_layer = CanvasLayer.new()
	_play_layer.name = "ReplayPlayBadge"
	_play_layer.layer = 160
	_play_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_play_layer)
	var box := HBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	box.offset_right = -28
	box.offset_top = 22
	box.add_theme_constant_override(&"separation", 12)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_play_layer.add_child(box)
	var icon := Control.new()
	icon.custom_minimum_size = Vector2(30, 34)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(icon)
	_play_icon_play = Control.new()
	icon.add_child(_play_icon_play)
	for sh in [[Color(1.0, 0.0, 0.1, 0.55), Vector2(3, 0)], [Color(0.95, 0.95, 0.95), Vector2.ZERO]]:
		var tri := Polygon2D.new()
		tri.polygon = PackedVector2Array([Vector2(2, 4), Vector2(2, 30), Vector2(28, 17)])
		tri.color = sh[0]
		tri.position = sh[1]
		_play_icon_play.add_child(tri)
	_play_icon_pause = Control.new()
	icon.add_child(_play_icon_pause)
	for sh in [[Color(1.0, 0.0, 0.1, 0.55), 3.0], [Color(0.95, 0.95, 0.95), 0.0]]:
		for x in [4.0, 17.0]:
			var bar := ColorRect.new()
			bar.color = sh[0]
			bar.position = Vector2(x + float(sh[1]), 4)
			bar.size = Vector2(9, 26)
			_play_icon_pause.add_child(bar)
	_play_text = _rec_badge("PLAY", 26, Color(0.95, 0.95, 0.95))
	_play_text.custom_minimum_size = Vector2(330, 0)
	box.add_child(_play_text)
	_update_play_badge()


func _update_play_badge() -> void:
	if _play_layer == null or not is_instance_valid(_play_layer):
		return
	var dur := _duration()
	var blink_off := (not _playing) and int(Time.get_ticks_msec() / 500) % 2 == 1
	_play_icon_play.visible = _playing
	_play_icon_pause.visible = not _playing and not blink_off
	var word := "PLAY" if _playing else "PAUSE"
	if _playing and absf(_speed - 1.0) > 0.01:
		word += " " + str(_speed) + "x"
	_play_text.text = "%s [%s/%s]" % [word, _fmt_time2(_t), _fmt_time2(dur)]


const VHS_SHADER := """shader_type canvas_item;
uniform sampler2D scr : hint_screen_texture, filter_linear, repeat_disable;
uniform float shake = 1.0;
uniform float smear = 1.0;
uniform float noise = 1.0;
uniform float scan = 1.0;
float h(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment() {
	vec2 uv = SCREEN_UV;
	float res_y = 1.0 / SCREEN_PIXEL_SIZE.y;
	float t = TIME;
	float line = floor(uv.y * 240.0);
	uv.x += (h(vec2(line, floor(t * 18.0))) - 0.5) * 0.0018 * shake;
	float bar = fract(t * 0.09);
	float g = smoothstep(0.035, 0.0, abs(uv.y - bar));
	uv.x += g * 0.012 * shake * sin(uv.y * 180.0 + t * 30.0);
	float ca = (0.0028 + g * 0.006) * smear;
	vec3 c;
	c.r = texture(scr, uv + vec2(ca, 0.0)).r;
	c.g = texture(scr, uv).g;
	c.b = texture(scr, uv - vec2(ca, 0.0)).b;
	c.r = mix(c.r, texture(scr, uv + vec2(ca * 4.0, 0.0)).r, clamp(smear, 0.0, 2.0) * 0.25);
	float sc = 1.0 - 0.1 * scan * (0.5 - 0.5 * cos(uv.y * res_y * 6.28318));
	c *= sc;
	c += (h(uv * vec2(900.0, res_y) + t) - 0.5) * 0.11 * noise;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(vec3(l), c, 0.8) * vec3(1.03, 1.0, 0.94);
	c += g * 0.06;
	vec2 q = SCREEN_UV - 0.5;
	c *= 1.0 - dot(q, q) * 0.9;
	COLOR = vec4(c, 1.0);
}
"""


func _apply_vhs() -> void:
	# The filter covers the whole game screen (gameplay and replay alike).
	var have := _vhs_layer != null and is_instance_valid(_vhs_layer)
	if not _vhs_wanted():
		if have:
			_vhs_layer.queue_free()
		_vhs_layer = null
		return
	if have:
		return
	_vhs_layer = CanvasLayer.new()
	_vhs_layer.name = "ReplayVhs"
	_vhs_layer.layer = 150
	_vhs_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_vhs_layer)
	var r := ColorRect.new()
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = VHS_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	r.material = m
	_vhs_mat = m
	_push_vhs_params()
	_vhs_layer.add_child(r)


func _set_max_rec(v: float) -> void:
	_max_rec = clampf(v, MAX_REC_MIN, MAX_REC_MAX)
	var cf := ConfigFile.new()
	cf.load(CFG_PATH)
	cf.set_value("replay", "max_record_seconds", _max_rec)
	cf.save(CFG_PATH)
	if _rec_val != null and is_instance_valid(_rec_val):
		_rec_val.text = _fmt_time(_max_rec)


# VHS-style "REC [elapsed/limit]" badge in the top right while recording.
func _update_rec_hud() -> void:
	var recording := _state == S.RECORDING
	if not recording:
		if _rec_layer != null and is_instance_valid(_rec_layer):
			_rec_layer.visible = false
		return
	if _rec_layer == null or not is_instance_valid(_rec_layer):
		_build_rec_hud()
	_rec_layer.visible = true
	var near_end := _max_rec - _clock < 30.0
	_rec_dot.modulate.a = 1.0 if int(Time.get_ticks_msec() / 500) % 2 == 0 else 0.0
	_rec_time.text = "[%s/%s]" % [_fmt_time2(_clock), _fmt_time2(_max_rec)]
	_rec_time.add_theme_color_override(&"font_color",
		Color(1.0, 0.35, 0.3) if near_end else Color(0.92, 0.92, 0.92))


func _build_rec_hud() -> void:
	_rec_layer = CanvasLayer.new()
	_rec_layer.name = "ReplayRecHud"
	_rec_layer.layer = 100
	_rec_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_rec_layer)
	var box := HBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	box.offset_right = -28
	box.offset_top = 22
	box.add_theme_constant_override(&"separation", 10)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rec_layer.add_child(box)
	_rec_dot = _rec_badge("\u25CF", 30, Color(0.95, 0.1, 0.1))
	_rec_dot.custom_minimum_size = Vector2(30, 0)   # fixed slot: blinking must not move the text
	box.add_child(_rec_dot)
	box.add_child(_rec_badge("REC", 26, Color(0.95, 0.95, 0.95)))
	_rec_time = _rec_badge("[00:00/00:00]", 26, Color(0.92, 0.92, 0.92))
	_rec_time.custom_minimum_size = Vector2(230, 0)  # fixed width so the digits don't shift the badge
	box.add_child(_rec_time)


func _rec_badge(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Courier New", "DejaVu Sans Mono", "Liberation Mono", "monospace"])
	f.font_weight = 700
	l.add_theme_font_override(&"font", f)
	l.add_theme_font_size_override(&"font_size", size)
	l.add_theme_color_override(&"font_color", col)
	l.add_theme_color_override(&"font_shadow_color", Color(1.0, 0.0, 0.1, 0.55))  # red/blue smear
	l.add_theme_constant_override(&"shadow_offset_x", 3)
	l.add_theme_constant_override(&"shadow_offset_y", 0)
	l.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override(&"outline_size", 4)
	return l


func _toggle_record() -> void:
	if _state == S.REPLAY:
		return
	if _state == S.RECORDING:
		_state = S.IDLE
		print(TAG, "recording stopped: ", snappedf(_duration(), 0.1), " s, ", _frames.size(), " frames")
		_autosave()
		return
	if _local_player() == null:
		print(TAG, "no local player yet")
		return
	_autosave()
	_frames.clear()
	_meta.clear()
	_wmeta.clear()
	_rec_player_id = 0
	_events.clear()
	_prev_state.clear()
	_gun_ms = Time.get_ticks_msec()
	_gun_began.clear()
	_scan_stack.clear()
	_found_chars = []
	_found_bodies = []
	_found_veh = []
	_found_doors = []
	_cand_doors = []
	_wheel_cache.clear()
	_clear_held_cache()
	_clock = 0.0
	_acc = 0.0
	_unsaved = true
	_state = S.RECORDING
	print(TAG, "recording (last ", KEEP_SECONDS, " s kept, auto-stop at ", _fmt_time(_max_rec), ")")


func _process(delta: float) -> void:
	if _state != S.RECORDING and not (_awake.is_empty() and _rail_awake.is_empty()):
		_let_all_rest()
	_update_rec_hud()
	if _vhs_wanted() != (_vhs_layer != null and is_instance_valid(_vhs_layer)):
		_apply_vhs()
	if _state == S.RECORDING and get_tree().paused:
		pass   # since 0.14.30 single-player pauses in the Esc menu: don't record frozen frames or count that time
	elif _state == S.RECORDING:
		_scan_step()
		_poll_pooled()
		_poll_gunfire()
		_clock += delta
		if _local_player() == null:
			_no_player_t += delta
			if _no_player_t > 1.5:
				_no_player_t = 0.0
				_toggle_record()  # left the session: stop and save what was recorded
				_notify("Recording stopped: you left the game. It was saved.", true)
				return
		else:
			_no_player_t = 0.0
		if _clock >= _max_rec:
			_toggle_record()  # stops and auto-saves
			_notify("Recording stopped at the %s limit. It was saved." % _fmt_time(_max_rec), true)
			return
		_acc += delta
		if _acc >= 1.0 / HZ:
			_acc = fmod(_acc, 1.0 / HZ)
			_capture()
	elif _state == S.REPLAY:
		_replay_process(delta)
	if _state != S.REPLAY:
		_pause_menu_poll(delta)


func _scan_step() -> void:
	if _scan_stack.is_empty():
		_cand_chars = _found_chars
		_cand_bodies = _found_bodies
		_cand_veh = _found_veh
		_cand_doors = _found_doors
		_pool = _found_pool
		_found_chars = []
		_found_bodies = []
		_found_veh = []
		_found_doors = []
		_found_pool = []
		_scan_stack.append(get_tree().root)
	var budget := SCAN_BUDGET
	while budget > 0 and not _scan_stack.is_empty():
		var n = _scan_stack.pop_back()
		budget -= 1
		if n == null or not is_instance_valid(n):
			continue
		if _is_character(n):
			_found_chars.append(n)
			continue  # don't descend into the rig
		if n is VehicleBody3D:
			_found_veh.append(n)
		elif n is Node3D and _is_swing_door(n):
			_found_doors.append(n)
		elif n is RigidBody3D:
			_found_bodies.append(n)
		elif (n is CPUParticles3D and String(n.name).begins_with("BloodBurst")) \
				or (n is OmniLight3D and n.name == &"MuzzleFlash"):
			_found_pool.append(n)
		for c in n.get_children():
			_scan_stack.append(c)


func _worn_plain(n: Node) -> Array:
	# Worn clothing / armour pieces as plain data (scene paths instead of PackedScenes).
	var out: Array = []
	var wp: Variant = n.get("_worn_pieces")
	if wp is Array:
		for piece in wp:
			if not (piece is Dictionary):
				continue
			var sc: Variant = piece.get("scene")
			var path := String((sc as Resource).resource_path) if sc is Resource else ""
			if path == "":
				continue
			out.append({"slot": String(piece.get("slot", "")), "bone": String(piece.get("bone", "")),
				"scene": path, "tint": piece.get("tint", Color.WHITE), "grey": bool(piece.get("grey", false))})
			var mat: Variant = piece.get("skinned_material")   # 0.15+: gang uniforms
			if mat is Resource and String((mat as Resource).resource_path).begins_with("res://"):
				out[-1]["mat"] = String((mat as Resource).resource_path)
	return out


func _worn_pieces_from(worn: Array) -> Array:
	var pieces: Array = []
	for w in worn:
		if not (w is Dictionary):
			continue
		var path := String(w.get("scene", ""))
		if path == "" or not ResourceLoader.exists(path):
			continue
		var scn := load(path) as PackedScene
		if scn == null:
			continue
		pieces.append({"slot": StringName(String(w.get("slot", ""))), "scene": scn,
			"bone": StringName(String(w.get("bone", ""))), "tint": w.get("tint", Color.WHITE),
			"grey": bool(w.get("grey", false))})
		var mat := String(w.get("mat", ""))
		if mat.begins_with("res://") and ResourceLoader.exists(mat):
			pieces[-1]["skinned_material"] = load(mat)
	return pieces


func _is_swing_door(n: Node) -> bool:
	var s = n.get_script()
	return s != null and String(s.resource_path).ends_with("/swing_door.gd")


func _is_character(n: Node) -> bool:
	var s = n.get_script()
	return s != null and String(s.resource_path).ends_with("character_visual.gd")


func _skeleton_of(n: Node) -> Skeleton3D:
	var id := n.get_instance_id()
	var sk = _skel_cache.get(id)
	if sk == null or not is_instance_valid(sk):
		sk = n.find_child("Skeleton3D", true, false)
		_skel_cache[id] = sk
	return sk


class PreSnap extends SkeletonModifier3D:
	## Runs before the game's aim modifier and keeps the pure animation pose.
	var pose := PackedFloat32Array()

	func _process_modification() -> void:
		var sk := get_skeleton()
		if sk == null:
			return
		var n := sk.get_bone_count()
		pose.resize(n * 10)
		for i in n:
			var o := i * 10
			var p := sk.get_bone_pose_position(i)
			var q := sk.get_bone_pose_rotation(i)
			var s := sk.get_bone_pose_scale(i)
			pose[o] = p.x
			pose[o + 1] = p.y
			pose[o + 2] = p.z
			pose[o + 3] = q.x
			pose[o + 4] = q.y
			pose[o + 5] = q.z
			pose[o + 6] = q.w
			pose[o + 7] = s.x
			pose[o + 8] = s.y
			pose[o + 9] = s.z


func _presnap_of(sk: Skeleton3D) -> PreSnap:
	var m := sk.get_node_or_null(^"ReplayPreSnap") as PreSnap
	if m == null:
		m = PreSnap.new()
		m.name = "ReplayPreSnap"
		sk.add_child(m)
		sk.move_child(m, 0)  # before the game's AimOffset modifier
	return m


# ---- fishing (0.15+): a modifier on the skeleton poses the arms and carries the rod and the
# fish in code, so neither is part of the animation pose.

var _rods: Dictionary = {}   # owner key -> {"sk": skeleton, "nodes": [[node, scene path]]}


func _angler_of(sk: Skeleton3D) -> Node3D:
	if sk == null:
		return null
	for i in range(sk.get_child_count() - 1, -1, -1):
		var c := sk.get_child(i)
		if c is SkeletonModifier3D and c.get("rod") is MeshInstance3D and not c.is_queued_for_deletion():
			return c as Node3D
	return null


func _postsnap_of(sk: Skeleton3D) -> PreSnap:
	# The pose after every modifier: has to stay the last one.
	var m := sk.get_node_or_null(^"ReplayPostSnap") as PreSnap
	if m == null:
		m = PreSnap.new()
		m.name = "ReplayPostSnap"
		sk.add_child(m)
	elif m.get_index() != sk.get_child_count() - 1:
		sk.move_child(m, -1)
		m.pose = PackedFloat32Array()   # taken before the rod's modifier ran
	return m


func _rod_state(angler: Node3D) -> Array:
	# [[scene path, transform under the skeleton]] of the rod and what hangs on it.
	var out: Array = []
	for k in ["rod", "_prop"]:
		var m: Variant = angler.get(k)
		if m is Node3D and is_instance_valid(m) and (m as Node3D).visible and (m as Node).scene_file_path != "":
			out.append([String((m as Node).scene_file_path), angler.transform * (m as Node3D).transform])
	return out


const ANGLER_TP := "res://assets/FishingAnimations/angler_tp.tres"


func _own_rod(sk: Skeleton3D, bones: PackedFloat32Array) -> Array:
	# In first person the game poses only the arms on the camera. Seen from outside the body
	# would stand there empty-handed: pose it like the game poses other players' anglers.
	# Writes into a copy of bones; returns [bones, rod state], or [] when not fishing.
	var fpa: Node3D = null
	for fsk in _fp_skels:
		if fpa == null and is_instance_valid(fsk):
			fpa = _angler_of(fsk)
	if fpa == null or bones.size() != sk.get_bone_count() * 10 or not ResourceLoader.exists(ANGLER_TP):
		return []
	var rod: Node3D = fpa.get("rod")
	var lib := load(ANGLER_TP) as AnimationLibrary
	var phase: Variant = fpa.get("_phase")
	var at: Variant = fpa.get("_time")
	if lib == null or not rod.visible or phase == null or at == null or not lib.has_animation(StringName(phase)):
		return []
	var out := bones.duplicate()
	var clip := lib.get_animation(StringName(phase))
	for i in clip.get_track_count():
		var path := clip.track_get_path(i)
		if clip.track_get_type(i) != Animation.TYPE_ROTATION_3D or path.get_subname_count() == 0:
			continue
		var bone := String(path.get_subname(0))
		var bi := sk.find_bone(bone)
		if bi < 0:
			continue
		var q := clip.rotation_track_interpolate(i, minf(float(at), clip.length)).normalized()
		var o := bi * 10 + 3
		if bone in ["body", "upperleg.l", "upperleg.r"]:   # on top of the walk, as in the game
			q = Quaternion(out[o], out[o + 1], out[o + 2], out[o + 3]) \
				* (sk.get_bone_rest(bi).basis.get_rotation_quaternion().inverse() * q)
		out[o] = q.x
		out[o + 1] = q.y
		out[o + 2] = q.z
		out[o + 3] = q.w
	# [scene path, transform, bone it hangs on, (fish) point in that hand]
	var grip := Basis(Vector3.BACK, deg_to_rad(-22.0)) * Basis(Vector3.RIGHT, deg_to_rad(-185.0))
	var state: Array = [[String(rod.scene_file_path), Transform3D(grip, Vector3(-0.01, 0.068, 0)), "hand.r"]]
	var fish: Variant = fpa.get("_prop")
	if fish is Node3D and is_instance_valid(fish) and (fish as Node3D).visible:
		var jaw: Variant = fpa.get("_jaw")
		var fb := Basis(Vector3.UP, PI) * Basis(Vector3.FORWARD, -2.01)
		state.append([String((fish as Node).scene_file_path),
			Transform3D(fb, -fb.x * (float(jaw) if jaw != null else 0.0)), "hand.l", Vector3(0.01, 0.068, 0)])
	return [out, state]


func _apply_rod(key: Variant, sk: Skeleton3D, state: Variant) -> void:
	var want: Array = state if state is Array else []
	var mine: Dictionary = _rods.get(key, {})
	if want.is_empty() and mine.is_empty():
		return
	var nodes: Array = mine.get("nodes", [])
	var same: bool = mine.get("sk") == sk and nodes.size() == want.size()
	if same:
		for i in want.size():
			same = same and nodes[i][1] == want[i][0] and is_instance_valid(nodes[i][0])
	if not same:
		_free_rod(key)
		nodes = []
		for w in want:
			var path := String(w[0])
			var ps := load(path) as PackedScene if path.begins_with("res://") and ResourceLoader.exists(path) else null
			var n := ps.instantiate() as Node3D if ps != null else null
			if n == null:
				n = Node3D.new()
			n.name = "ReplayRod"
			n.process_mode = Node.PROCESS_MODE_DISABLED
			n.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
			sk.add_child(n)
			nodes.append([n, path])
		if not nodes.is_empty():
			_rods[key] = {"sk": sk, "nodes": nodes}
	for i in want.size():
		var xf: Transform3D = want[i][1]
		if (want[i] as Array).size() > 2:
			var bi := sk.find_bone(String(want[i][2]))
			if bi >= 0:
				var hand := sk.get_bone_global_pose(bi).orthonormalized()
				xf = Transform3D(xf.basis, hand * (want[i][3] as Vector3) + xf.origin) \
					if (want[i] as Array).size() > 3 else hand * xf
		(nodes[i][0] as Node3D).transform = xf


func _free_rod(key: Variant) -> void:
	for e in (_rods.get(key, {}) as Dictionary).get("nodes", []):
		if is_instance_valid(e[0]):
			if (e[0] as Node).get_parent() != null:
				(e[0] as Node).get_parent().remove_child(e[0])
			(e[0] as Node).queue_free()
	_rods.erase(key)


func _nearest(list: Array, origin: Vector3, radius: float, cap: int) -> Array:
	var scored: Array = []
	for n in list:
		if not is_instance_valid(n) or not (n is Node3D) or not n.is_inside_tree():
			continue
		var d := (n as Node3D).global_position.distance_to(origin)
		if d <= radius:
			scored.append([d, n])
	scored.sort_custom(func(a, b): return a[0] < b[0])
	var out: Array = []
	for i in mini(cap, scored.size()):
		out.append(scored[i][1])
	return out


func _capture() -> void:
	var player := _local_player()
	if player == null:
		return
	var origin: Vector3 = (player as Node3D).global_position
	# Characters the game itself hides (parked, asleep, past their view range) aren't recorded.
	var chars := _nearest(_cand_chars.filter(func(c) -> bool:
		return is_instance_valid(c) and (c as Node3D).is_visible_in_tree()), origin, CHAR_RADIUS, MAX_CHARS)
	_keep_animated(chars)
	var own = player.get("character")
	if own != null and is_instance_valid(own):
		_rec_player_id = (own as Object).get_instance_id()
		if not chars.has(own):
			chars.push_front(own)
	# "o": where the player was (the streaming / culling viewpoint for a loaded replay)
	var frame := {"t": _clock, "c": {}, "b": {}, "o": origin}
	for n in chars:
		var sk := _skeleton_of(n)
		var bones := PackedFloat32Array()
		var angler := _angler_of(sk)
		var rod: Variant = null
		if angler != null:
			rod = _rod_state(angler)
			bones = _postsnap_of(sk).pose.duplicate()
		if sk != null and bones.is_empty():
			# Living characters: record the pose *before* the game's aim modifier runs
			# (so replay can re-apply the look pitch once). Ragdolls: global pose.
			var snap := _presnap_of(sk)
			var rag: bool = n.has_method("is_ragdolling") and bool(n.call("is_ragdolling"))
			if not rag and snap.pose.size() == sk.get_bone_count() * 10:
				bones = snap.pose.duplicate()
			else:
				bones = _read_bones_global(sk)
		if rod == null and sk != null and n == own:
			var mine := _own_rod(sk, bones)
			if not mine.is_empty():
				bones = mine[0]
				rod = mine[1]
		var aim = null
		if angler != null and not _postsnap_of(sk).pose.is_empty():
			pass   # that pose has the look in it already
		elif n.get("_look_pitch") != null:
			aim = [n.get("_look_pitch"), n.get("_look_yaw"), n.get("_body_yaw"), n.get("_armed")]
		var nid: int = n.get_instance_id()
		if not _meta.has(nid):
			# Kept even after the node is freed (dead NPCs are freed ~60 s later),
			# so a stand-in character can be built for the replay.
			var mp := String(n.get("_installed_path")) if n.get("_installed_path") != null else ""
			var look: Variant = n.get("_look")
			_meta[nid] = {"kind": "c", "model": mp, "scale": (n as Node3D).scale,
				"look": _plain(look) if look is Dictionary else {},
				"worn": _worn_plain(n)}
		elif (_meta[nid].get("worn", []) as Array).is_empty():
			_meta[nid]["worn"] = _worn_plain(n)   # clothes may be put on after the first sighting
		frame["c"][nid] = [(n as Node3D).global_transform, bones, aim, _held_key_for(n, player),
			_rig_xf(n), _board_state(n)]
		if rod != null:
			frame["c"][nid].append(rod)
	var pcam := player.get("camera") as Camera3D
	if pcam != null:
		frame["cam"] = [pcam.global_transform, pcam.fov]  # exact first-person view
		frame["tp"] = _filmed_from_outside(player)
		if _clock >= _fp_next:
			_fp_next = _clock + 0.5
			_refresh_fp_nodes(pcam)
		frame["fp"] = _capture_fp()  # first-person arms / weapon animation
		for i in _fp_skels.size():
			var fpa := _angler_of(_fp_skels[i]) if is_instance_valid(_fp_skels[i]) else null
			if fpa != null:
				frame["fprod"] = [i, _rod_state(fpa)]
	for n in _nearest(_cand_bodies, origin, BODY_RADIUS, MAX_BODIES):
		var bid: int = n.get_instance_id()
		frame["b"][bid] = (n as Node3D).global_transform
		if not _meta.has(bid):
			_meta[bid] = {"kind": "b", "scene": String((n as Node).scene_file_path)}
	var wheels := {}
	for v in _nearest(_cand_veh, origin, VEH_RADIUS, MAX_VEH):
		var vid: int = v.get_instance_id()
		frame["b"][vid] = (v as Node3D).global_transform
		if not _meta.has(vid):
			var paint: Variant = v.get("paint_path")
			_meta[vid] = {"kind": "v", "scene": String((v as Node).scene_file_path),
				"paint": String(paint) if paint != null else ""}
		var wl = _wheel_cache.get(vid)
		if wl == null:
			wl = _vehicle_parts(v)
			_wheel_cache[vid] = wl
			for wn in wl:
				if is_instance_valid(wn):
					_wmeta[(wn as Object).get_instance_id()] = [vid, String((v as Node).get_path_to(wn))]
		for w in wl:
			if is_instance_valid(w):
				wheels[w.get_instance_id()] = (w as Node3D).transform  # steering, spin, suspension
	frame["w"] = wheels
	# Building / garage doors: the game animates these in _physics_process, which is
	# paused during replay, so record how far open each one is.
	var doors := {}
	for dn in _nearest(_cand_doors, origin, DOOR_RADIUS, MAX_DOORS):
		var did: int = dn.get_instance_id()
		if not _door_paths.has(did):
			_door_paths[did] = String(dn.get_path())
		doors[_door_paths[did]] = [float(dn.get("_amount")), float(dn.get("_latch_amount")),
			float(dn.get("_open_sign"))]
	frame["d"] = doors
	_frames.append(frame)
	while _frames.size() > 2 and _clock - float(_frames[0]["t"]) > KEEP_SECONDS:
		_frames.pop_front()
	while not _events.is_empty() and float(_events[0]["t"]) < float(_frames[0]["t"]):
		_events.pop_front()


var _held_items: Dictionary = {}   # key -> detached copy of the item model a character held
var _held_last: Dictionary = {}    # char id -> [child instance id, key]
var _held_cur: Dictionary = {}     # char id -> key currently shown by the replay
var _held_ours: Dictionary = {}    # char id -> model node the replay attached
var _held_by_id: Dictionary = {}   # ids whose item we set through set_held_item
var _held_saved: Dictionary = {}   # char id -> the game's own held nodes (restored on exit)


# The game stops animating NPCs that are off camera while they keep walking, so a recording
# would show them gliding in a stuck pose. While recording, the recorded NPCs count as on
# screen (Npc._cull_visual animates a body without an on-screen notifier).
var _awake: Dictionary = {}   # npc -> its on-screen notifier


func _keep_animated(chars: Array) -> void:
	var now := {}
	for c in chars:
		var vis := (c as Node).get_parent()
		var npc: Node = vis.get_parent() if vis != null else null
		if npc == null or not npc.is_in_group(&"npc"):
			continue
		now[npc] = true
		if _awake.has(npc) or not npc.has_method("_apply_cull"):
			continue
		var notifier: Variant = npc.get("_screen")
		if notifier is VisibleOnScreenNotifier3D:
			_awake[npc] = notifier
			npc.set("_screen", null)
			npc.call("_apply_cull")
	for npc in _awake.keys():
		if not now.has(npc):
			_let_rest(npc)
	_keep_rail_animated(chars)


# 0.15+: a pedestrian nobody is near has no NPC, only a row in the game's CrowdRail and a rig
# on a plain node ("picture"). Same off-camera rule, other owner.
var _rail_awake: Dictionary = {}   # row -> its on-screen notifier


func _rail() -> Node:
	if not ResourceLoader.exists(RAIL_PATH):
		return null
	var scr := load(RAIL_PATH) as Script
	var cur: Variant = scr.get("current") if scr != null else null
	return cur as Node if is_instance_valid(cur) else null


func _keep_rail_animated(chars: Array) -> void:
	var now := {}
	var rail := _rail()
	var rows: Variant = rail.get("_live") if rail != null else null
	if rows is Array and not (rows as Array).is_empty():
		var want := {}
		for c in chars:
			want[(c as Object).get_instance_id()] = true
		for row in rows:
			var vis: Variant = row.get("vis")
			if not is_instance_valid(vis) or not want.has((vis as Object).get_instance_id()):
				continue
			now[row] = true
			var notifier: Variant = row.get("screen")
			if is_instance_valid(notifier):
				_rail_awake[row] = notifier
				row.set("screen", null)
				(vis as Node).process_mode = Node.PROCESS_MODE_INHERIT
	for row in _rail_awake.keys():
		if not now.has(row):
			_let_rail_rest(row)


func _let_rail_rest(row: Object) -> void:
	var notifier: Variant = _rail_awake[row]
	_rail_awake.erase(row)
	# The rig may have gone to another row, or to a real NPC, since.
	if is_instance_valid(notifier) and row.get("screen") == null \
			and is_instance_valid(row.get("body")) and (notifier as Node).get_parent() == row.get("body"):
		row.set("screen", notifier)


func _let_rest(npc: Variant) -> void:
	var notifier: Variant = _awake[npc]
	_awake.erase(npc)
	if is_instance_valid(npc) and is_instance_valid(notifier):
		var vis: Variant = npc.get("visual")
		if vis is Node3D:
			(notifier as Node3D).visible = (vis as Node3D).visible
		npc.set("_screen", notifier)


func _let_all_rest() -> void:
	for npc in _awake.keys():
		_let_rest(npc)
	for row in _rail_awake.keys():
		_let_rail_rest(row)


func _held_key_for(n: Node, player: Node) -> String:
	if _riding(n):
		return ""   # the board is under the feet, not in the hand
	var key := _held_key(n)
	if key != "" or player == null or player.get("character") != n:
		return key
	# The local player's body holds nothing in first person (the game only shows the item
	# on the body in third person), so take the item id from the inventory instead.
	if player.has_method("_visual_held_id") and player.has_method("_hand_item_id"):
		var iid := String(player.call("_visual_held_id", player.call("_hand_item_id")))
		if iid != "":
			key = "item:" + iid
			_held_meta[key] = {"item": iid}
	return key


# ---- skateboard: the game leans, tilts and lifts the whole rig on a board, and places the
# board under the feet in code, so neither is part of the bone pose.

const BOARD_NODE := ^"Rig/Skateboard"
const BOARD_SCENE := "res://assets/items/Skateboard/Skateboard.glb"
var _boards: Dictionary = {}   # char id -> [board node the replay made, scene path]


func _riding(n: Node) -> bool:
	return n.has_method("skate_state") and String(n.call("skate_state")) != ""


func _rig_xf(n: Node) -> Variant:
	var rig := n.get_node_or_null(^"Rig") as Node3D
	return rig.transform if rig != null else null


func _board_state(n: Node) -> Variant:
	# [transform under the rig, scene path, body twist], or null when not riding.
	if not _riding(n):
		return null
	var board := n.get_node_or_null(BOARD_NODE) as Node3D
	if board == null:
		return null
	var lean: Variant = n.get("_skate_lean")
	return [board.transform, String(board.scene_file_path),
		(float(lean) if lean != null else 0.0) * _board_lean(n)]


func _board_lean(n: Node) -> float:
	# How far this board lets the rider lean (longboards more or less than the street deck).
	var stats: Variant = n.get("_skate_stats")
	var k: Variant = (stats as Object).get("lean") if stats is Object else null
	return float(k) if k != null else 1.0


func _filmed_from_outside(player: Node) -> bool:
	# The game's own camera shows the player's body: skateboard chase camera, third person,
	# knocked down or dead. Same order as the game's Player._apply_view_mode.
	if _says(player, "is_dead") or _says(player, "is_ragdolling"):
		return true
	if _says(player, "is_in_vehicle") or _says(player, "is_craft_view") \
			or _says(player, "is_at_station") \
			or player.get("_screen_cam_on") == true \
			or (player.get("_billiards_aim") == true and _says(player, "is_playing_billiards")):
		return false
	var sk: Variant = player.get("skate")
	return (sk is Object and _says(sk, "shows_body")) or _says(player, "is_inventory_view") \
		or _says(player, "is_third_person")


func _says(o: Object, method: String) -> bool:
	return o.has_method(method) and o.call(method) == true


func _frame_from_outside(f: Dictionary) -> bool:
	if f.has("tp"):
		return f["tp"] == true
	# Saved before 1.1.0-beta6: a camera well away from the player's head was a chase camera.
	var own: Variant = (f["c"] as Dictionary).get(_rec_player_id)
	return own is Array and ((own[0] as Transform3D).origin + Vector3(0, 1.2, 0)).distance_to(
		(f["cam"][0] as Transform3D).origin) > 1.8


func _apply_rig(n: Node3D, id, ra: Array, rb: Array, w: float) -> void:
	# Older saved replays have no rig / board data (4 entries): leave those as they were.
	if ra.size() < 6 or rb.size() < 6:
		return
	var rig := n.get_node_or_null(^"Rig") as Node3D
	if rig == null:
		return
	if ra[4] is Transform3D and rb[4] is Transform3D:
		rig.transform = (ra[4] as Transform3D).interpolate_with(rb[4], w)
	var near: Variant = ra[5] if w < 0.5 else rb[5]
	var both: bool = ra[5] is Array and rb[5] is Array and ra[5][1] == rb[5][1]
	var lean := 0.0
	if both:
		lean = lerpf(ra[5][2], rb[5][2], w)
	elif near is Array:
		lean = near[2]
	if n.get("_skate_lean") != null:
		var k := _board_lean(n)
		n.set("_skate_lean", lean / k if k > 0.001 else 0.0)
	var mine: Variant = _boards.get(id)
	if not (near is Array):
		if mine != null and is_instance_valid(mine[0]):
			(mine[0] as Node3D).visible = false
		return
	if mine == null or not is_instance_valid(mine[0]) or mine[1] != near[1]:
		if mine != null and is_instance_valid(mine[0]):
			(mine[0] as Node).queue_free()
		_boards[id] = [_make_board(String(near[1]), rig), near[1]]
		mine = _boards[id]
	var board := mine[0] as Node3D
	board.visible = true
	board.transform = (ra[5][0] as Transform3D).interpolate_with(rb[5][0], w) if both else near[0]


func _make_board(path: String, rig: Node3D) -> Node3D:
	var ps: PackedScene = null
	for p in [path, BOARD_SCENE]:
		if ps == null and String(p).begins_with("res://") and ResourceLoader.exists(p):
			ps = load(p) as PackedScene
	var b: Node3D = (ps.instantiate() as Node3D) if ps != null else null
	if b == null:
		b = Node3D.new()
	b.name = "ReplayBoard"
	b.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	rig.add_child(b)
	return b


func _clear_boards() -> void:
	for id in _boards:
		var b = _boards[id][0]
		if is_instance_valid(b):
			if b.get_parent() != null:
				b.get_parent().remove_child(b)
			b.queue_free()
	_boards.clear()


func _held_key(n: Node) -> String:
	# What the character holds in hand right now, as a key into _held_items.
	var ha = n.get("hand_anchor")
	if ha == null or not is_instance_valid(ha):
		return ""
	var child: Node3D = null
	for c in (ha as Node).get_children():
		if c is Node3D and not c.is_queued_for_deletion():
			child = c
			break
	if child == null:
		return ""
	var cid: int = child.get_instance_id()
	var nid: int = n.get_instance_id()
	var last = _held_last.get(nid)
	if last != null and last[0] == cid:
		return last[1]
	var mi := child as MeshInstance3D
	if mi == null:
		var ms: Array = child.find_children("*", "MeshInstance3D", true, false)
		if not ms.is_empty():
			mi = ms[0]
	var mid: int = mi.mesh.get_instance_id() if mi != null and mi.mesh != null else cid
	var key := str(mid)
	if not _held_items.has(key):
		_held_items[key] = child.duplicate()   # never added to the tree until replay
	if not _held_meta.has(key):
		# The game's item id, so a proxy character (loaded replay) can hold it via set_held_item.
		var hid: Variant = n.get("_held_id")
		_held_meta[key] = {"item": String(hid) if hid != null else ""}
	_held_last[nid] = [cid, key]
	return key


func _apply_held(n: Node, id, key: String) -> void:
	if _held_cur.get(id, "<none>") == key:
		return
	var ha = n.get("hand_anchor")
	if ha == null and n.has_method("_ensure_hand_anchor"):
		n.call("_ensure_hand_anchor")
		ha = n.get("hand_anchor")
	if ha == null or not is_instance_valid(ha):
		return
	_held_cur[id] = key
	if _held_by_id.has(id) and not key.begins_with("item:") and n.has_method("set_held_item"):
		n.call("set_held_item", &"")   # drop the item we built by id before showing the next one
	if key.begins_with("item:") and n.has_method("set_held_item"):
		# Held item known only by its game id: let the character build it.
		_held_by_id[id] = true
		n.call("set_held_item", StringName(key.substr(5)))
		return
	if _standins.has(id) and not _held_items.has(key) and n.has_method("set_held_item"):
		# Proxy (loaded replay): no copied model, let the character build the item itself.
		var item := String((_held_meta.get(key, {}) as Dictionary).get("item", "")) if key != "" else ""
		n.call("set_held_item", StringName(item))
		return
	if not _held_saved.has(id):
		var saved: Array = []
		for c in (ha as Node).get_children():
			if not c.is_queued_for_deletion():
				saved.append(c)
		for c in saved:
			(ha as Node).remove_child(c)
		_held_saved[id] = saved
	var old = _held_ours.get(id)
	if old != null and is_instance_valid(old):
		if old.get_parent() != null:
			old.get_parent().remove_child(old)
		old.queue_free()
	_held_ours.erase(id)
	if key != "" and _held_items.has(key):
		var cp := (_held_items[key] as Node).duplicate() as Node3D
		if cp != null:
			(ha as Node).add_child(cp)
			_held_ours[id] = cp


func _restore_held() -> void:
	for hid in _held_by_id:
		var hn := _node_for(hid)
		if hn != null and not _standins.has(hid) and _player != null and is_instance_valid(_player) \
				and _player.has_method("_sync_local_body_item"):
			_player.call("_sync_local_body_item")   # the game puts back what the body really holds
	_held_by_id.clear()
	for id in _held_saved:
		var old = _held_ours.get(id)
		if old != null and is_instance_valid(old):
			if old.get_parent() != null:
				old.get_parent().remove_child(old)
			old.queue_free()
		var n := _node_for(id)
		var ha = n.get("hand_anchor") if n != null else null
		for c in _held_saved[id]:
			if not is_instance_valid(c):
				continue
			if ha != null and is_instance_valid(ha) and not _standins.has(id):
				(ha as Node).add_child(c)
			else:
				c.queue_free()
	_held_saved.clear()
	_held_ours.clear()
	_held_cur.clear()


func _clear_held_cache() -> void:
	for k in _held_items:
		if is_instance_valid(_held_items[k]):
			_held_items[k].queue_free()
	_held_items.clear()
	_held_last.clear()
	_held_meta.clear()


const FP_ROOTS := ["ArmsView", "PistolView", "ShotgunView", "RifleView", "Hand", "Phone"]
const PART_NAMES := ["Door_FL", "DoorFL", "Door_FR", "DoorFR", "Trunk", "Trunk_L", "TrunkL",
		"Trunk_R", "TrunkR", "VanDoor_Left", "VanDoor_Right", "Hood", "Bonnet"]
var _fp_nodes: Array = []
var _fp_skels: Array = []
var _fp_next := 0.0
var _fp_live: Array = []


func _vehicle_parts(v: Node) -> Array:
	# Wheels (steering/spin/suspension) and door / trunk panels (open or closed).
	var out: Array = v.find_children("*", "VehicleWheel3D", true, false)
	for c in v.find_children("*", "Node3D", true, false):
		if c is CollisionObject3D or c is VehicleWheel3D:
			continue
		if not PART_NAMES.has(String(c.name)):
			continue
		var nested := false
		var p := c.get_parent()
		while p != null and p != v:
			if out.has(p):
				nested = true
				break
			p = p.get_parent()
		if not nested:
			out.append(c)
	return out


func _refresh_fp_nodes(cam: Camera3D) -> void:
	var nodes: Array = []
	var skels: Array = []
	for rn in FP_ROOTS:
		var root := cam.get_node_or_null(NodePath(rn)) as Node3D
		if root == null:
			continue
		nodes.append(root)
		for c in root.find_children("*", "Node3D", true, false):
			if c is SkeletonModifier3D or c.get_parent() is SkeletonModifier3D \
					or String(c.name).begins_with("ReplayRod"):
				continue   # the fishing rod is recorded on its own (_rod_state)
			nodes.append(c)
			if c is Skeleton3D:
				skels.append(c)
	_fp_nodes = nodes   # new arrays each time: older frames keep their own lists
	_fp_skels = skels


func _capture_fp() -> Array:
	var xfs: Array = []
	var vis := PackedByteArray()
	vis.resize(_fp_nodes.size())
	for i in _fp_nodes.size():
		var nd = _fp_nodes[i]
		if is_instance_valid(nd):
			xfs.append((nd as Node3D).transform)
			vis[i] = 1 if (nd as Node3D).visible else 0
		else:
			xfs.append(Transform3D.IDENTITY)
	var bones: Array = []
	for sk in _fp_skels:
		var b := PackedFloat32Array()
		if is_instance_valid(sk):
			if _state == S.RECORDING and _angler_of(sk) != null:
				b = _postsnap_of(sk).pose.duplicate()
			if b.is_empty():
				b = _read_bones(sk)
		bones.append(b)
	return [_fp_nodes, xfs, vis, _fp_skels, bones]


func _apply_fp(fp: Array) -> void:
	var nodes: Array = fp[0]
	var xfs: Array = fp[1]
	var vis: PackedByteArray = fp[2]
	for i in nodes.size():
		var nd = nodes[i]
		if is_instance_valid(nd):
			(nd as Node3D).transform = xfs[i]
			(nd as Node3D).visible = vis[i] != 0
	var skels: Array = fp[3]
	var bones: Array = fp[4]
	for i in skels.size():
		var sk = skels[i]
		if is_instance_valid(sk) and not (bones[i] as PackedFloat32Array).is_empty():
			_write_bones(sk, bones[i], bones[i], 0.0)


func _read_bones_global(sk: Skeleton3D) -> PackedFloat32Array:
	# Local poses derived from the *global* pose, so ragdoll physics and skeleton
	# modifiers (aim offset) are captured too, not just the animation pose.
	var n := sk.get_bone_count()
	var out := PackedFloat32Array()
	out.resize(n * 10)
	var g: Array = []
	g.resize(n)
	for i in n:
		g[i] = sk.get_bone_global_pose(i)
	# A ragdolling (dead) NPC is driven by PhysicalBone3D bodies, which the skeleton
	# pose may not reflect yet: take their world transforms as the truth.
	var sim = sk.get_node_or_null(^"Ragdoll")
	if sim != null and sim is PhysicalBoneSimulator3D and sim.active:
		var inv := sk.global_transform.affine_inverse()
		for pb in sim.get_children():
			if pb is PhysicalBone3D:
				var bi: int = pb.get_bone_id()
				if bi >= 0 and bi < n:
					g[bi] = inv * (pb as PhysicalBone3D).global_transform * (pb as PhysicalBone3D).body_offset.affine_inverse()
	for i in n:
		var par := sk.get_bone_parent(i)
		var loc: Transform3D = g[i] if par < 0 else (g[par] as Transform3D).affine_inverse() * (g[i] as Transform3D)
		var p := loc.origin
		var q := loc.basis.get_rotation_quaternion()
		var s := loc.basis.get_scale()
		var o := i * 10
		out[o] = p.x
		out[o + 1] = p.y
		out[o + 2] = p.z
		out[o + 3] = q.x
		out[o + 4] = q.y
		out[o + 5] = q.z
		out[o + 6] = q.w
		out[o + 7] = s.x
		out[o + 8] = s.y
		out[o + 9] = s.z
	return out


func _duration() -> float:
	if _frames.size() < 2:
		return 0.0
	return float(_frames[-1]["t"]) - float(_frames[0]["t"])


# ------------------------------------------------------------------ replay

func _toggle_replay() -> void:
	if _state == S.REPLAY:
		_stop_replay()
		return
	if _state == S.RECORDING:
		_state = S.IDLE
		_autosave()
	if _frames.size() < 2:
		print(TAG, "nothing recorded (", _kn("record"), " first)")
		return
	_start_replay()


func _start_replay() -> void:
	_player = _local_player()
	if _player == null:
		return
	var gc := get_node_or_null(^"/root/GunCam")
	if gc != null and gc.has_method("_set_enabled"):
		gc.call("_set_enabled", false)

	# Remember and later restore every node we're going to drive.
	_live.clear()
	var ids := {}
	for f in _frames:
		for id in f["c"]:
			ids[id] = "c"
		for id in f["b"]:
			ids[id] = "b"
	for id in ids:
		# Ids in a loaded replay belong to another session: never resolve them to live nodes.
		if _loaded or not is_instance_id_valid(id):
			continue
		var n := instance_from_id(id) as Node3D
		if n == null:
			continue
		var st := {"xf": n.global_transform, "vis": n.visible, "kind": ids[id]}
		if ids[id] == "c":
			st["lxf"] = n.transform
		# The game uses physics interpolation; with physics paused the drawn pose would
		# be stale (cars invisible / offset). Draw the transforms we set exactly.
		st["pim"] = n.physics_interpolation_mode
		n.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		if ids[id] == "c":
			# NPCs are culled by hiding their "Visual" parent; show it during replay.
			# Parked/vacated/culled NPCs hide an ancestor (Visual / Npc root) and dead
			# bodies fade to transparency 1: remember and undo that for the replay.
			var chain: Array = []
			var anc := n.get_parent()
			while anc is Node3D:
				chain.append([anc, (anc as Node3D).visible])
				(anc as Node3D).visible = true
				anc = anc.get_parent()
			st["chain"] = chain
			var trs: Array = []
			for gi in n.find_children("*", "GeometryInstance3D", true, false):
				trs.append([gi, (gi as GeometryInstance3D).transparency])
				(gi as GeometryInstance3D).transparency = 0.0
			st["tr"] = trs
			# A dead NPC's ragdoll simulator would fight the poses we write.
			var skx := _skeleton_of(n)
			if skx != null:
				var sim = skx.get_node_or_null(^"Ragdoll")
				if sim != null and sim is PhysicalBoneSimulator3D:
					st["sim"] = sim.active
					sim.active = false
			var sk := _skeleton_of(n)
			if sk != null:
				st["bones"] = _read_bones(sk)
			st["riding"] = _riding(n)
			st["rig"] = _rig_xf(n)
			st["lean"] = n.get("_skate_lean")
			# The replay shows its own board; the game's one (and the hand it hides while
			# riding) go back to how they were on exit.
			var shown: Array = []
			var gb := n.get_node_or_null(BOARD_NODE) as Node3D
			if gb != null:
				shown.append([gb, gb.visible])
				gb.visible = false
			var hand: Variant = n.get("hand_anchor")
			if hand is Node3D and is_instance_valid(hand):
				shown.append([hand, (hand as Node3D).visible])
				(hand as Node3D).visible = true
			st["shown"] = shown
		# Distance culling: the game hides far vehicle models/wheels and gives meshes a
		# visibility range. Override both for the replay and remember them.
		var vl: Array = []
		var vm = n.get("_model")
		if vm != null and is_instance_valid(vm) and vm is Node3D:
			vl.append([vm, (vm as Node3D).visible])
			(vm as Node3D).visible = true
		for wnode in n.find_children("*", "VehicleWheel3D", true, false):
			vl.append([wnode, (wnode as Node3D).visible])
			(wnode as Node3D).visible = true
		st["vl"] = vl
		var vr: Array = []
		for gi in n.find_children("*", "GeometryInstance3D", true, false):
			var g := gi as GeometryInstance3D
			if g.visibility_range_end > 0.0 or g.visibility_range_begin > 0.0:
				vr.append([g, g.visibility_range_begin, g.visibility_range_end])
				g.visibility_range_begin = 0.0
				g.visibility_range_end = 0.0
		st["vr"] = vr
		_live[id] = st

	var n_c := 0
	var n_c_live := 0
	var n_b := 0
	var n_b_live := 0
	for id in ids:
		if ids[id] == "c":
			n_c += 1
			if _live.has(id):
				n_c_live += 1
		else:
			n_b += 1
			if _live.has(id):
				n_b_live += 1
	print(TAG, "recorded characters: ", n_c, " (", n_c_live, " still exist), bodies: ", n_b, " (", n_b_live, " still exist)")

	_real_cam = _player.get("camera") as Camera3D
	if _real_cam != null:
		_real_cam_visible = _real_cam.visible
		_real_cam_xf = _real_cam.transform
		_refresh_fp_nodes(_real_cam)
		_fp_live = _capture_fp()   # restored on exit (the game only re-applies it on change)
		_real_cam_pim = _real_cam.physics_interpolation_mode
		_real_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		_real_cam.visible = false  # first-person arms / weapon models: shown only in first-person mode

	_cam = Camera3D.new()
	_cam.name = "ReplayCam"
	_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_cam.near = 0.03
	if _real_cam != null:
		_cam.fov = _real_cam.fov
		_base_fov = _real_cam.fov
		_cam.far = _real_cam.far
		_cam.cull_mask = _real_cam.cull_mask
		_cam.environment = _real_cam.environment
		_cam.attributes = _real_cam.attributes
		_free_pos = _real_cam.global_position
		var e := _real_cam.global_basis.get_euler(EULER_ORDER_YXZ)
		_yaw = e.y
		_pitch = e.x
	# The 3D world lives in the game's own SubViewport (own_world_3d); the camera
	# must be inside it or it renders an empty grey world.
	var vp: Node = _real_cam.get_viewport() if _real_cam != null else null
	(vp if vp != null else self).add_child(_cam)
	_cam.make_current()
	_make_standins(ids, vp if vp != null else self)
	_bind_wheels()
	_bind_doors()
	if _loaded:
		_resolve_loaded_fp()
	_start_cam_at_recording()

	var own = _player.get("character")
	_target_id = _rec_player_id if _rec_player_id != 0 else (own.get_instance_id() if own != null else 0)
	_t = 0.0
	_playing = true
	_speed = 1.0
	_mode = 1
	_state = S.REPLAY
	get_tree().paused = true
	_hide_hud()
	_build_overlay()
	_vhs_skip = false
	_apply_vhs()
	_build_play_badge()
	_refresh_body_and_item()
	if _live.has(_target_id):
		_live[_target_id]["vis"] = true  # own character is normally hidden in first person
	_world_begin()
	print(TAG, "replay start", (" (saved: " + _loaded_name + ")") if _loaded else "", ": ",
		snappedf(_duration(), 0.1), " s. ", _kn("replay"), " or Esc exits")


func _door_parts(d: Node) -> Array:
	var out: Array = []
	for k in ["_panel", "_latch", "_roll_mesh"]:
		var part: Variant = d.get(k)
		if part is Node3D and is_instance_valid(part):
			out.append(part)
	return out


func _bind_doors() -> void:
	_door_nodes.clear()
	_doors_live.clear()
	for f in _frames:
		for key in (f as Dictionary).get("d", {}):
			if _door_nodes.has(key):
				continue
			var dn := get_tree().root.get_node_or_null(NodePath(String(key)))
			if dn == null or not dn.has_method("_apply_panel_pose"):
				continue
			_door_nodes[key] = dn
			var pims: Array = []
			for part in _door_parts(dn):
				pims.append([part, (part as Node3D).physics_interpolation_mode])
				(part as Node3D).physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
			_doors_live[key] = [dn.get("_amount"), dn.get("_latch_amount"), dn.get("_open_sign"), pims]


func _restore_doors() -> void:
	for key in _doors_live:
		var dn = _door_nodes.get(key)
		if dn == null or not is_instance_valid(dn):
			continue
		var st: Array = _doors_live[key]
		dn.set("_amount", st[0])
		dn.set("_latch_amount", st[1])
		dn.set("_open_sign", st[2])
		dn.call("_apply_panel_pose")
		for pr in st[3]:
			if is_instance_valid(pr[0]):
				(pr[0] as Node3D).physics_interpolation_mode = pr[1]
				(pr[0] as Node3D).reset_physics_interpolation()
	_door_nodes.clear()
	_doors_live.clear()


func _bind_wheels() -> void:
	# Wheels / door panels: live nodes (live replay, their vehicle still exists) or the
	# same relative path inside a proxy vehicle (vehicle freed, or loaded replay).
	_wheels_live.clear()
	_wheel_nodes.clear()
	for f in _frames:
		for wid in f.get("w", {}):
			if _wheel_nodes.has(wid):
				continue
			var wn: Node3D = null
			var wm: Variant = _wmeta.get(wid)
			if wm is Array and (wm as Array).size() >= 2 and _standins.has(wm[0]):
				var host = _standins[wm[0]]
				if is_instance_valid(host):
					wn = (host as Node).get_node_or_null(NodePath(String(wm[1]))) as Node3D
			elif not _loaded and is_instance_id_valid(wid):
				wn = instance_from_id(wid) as Node3D
				if wn != null:
					_wheels_live[wid] = wn.transform
			if wn != null:
				_wheel_nodes[wid] = wn


func _start_cam_at_recording() -> void:
	# A loaded replay (or a live one after the player moved far away) starts the free
	# camera at the recorded first-person view instead of where the player is now.
	var f0: Dictionary = _frames[0]
	var o: Variant = f0.get("o")
	var far: bool = o is Vector3 and _free_pos.distance_to(o) > 40.0
	if not (_loaded or far):
		return
	var cam: Variant = f0.get("cam")
	var xf: Transform3D
	if cam is Array and (cam as Array).size() > 0 and cam[0] is Transform3D:
		xf = cam[0]
	elif o is Vector3:
		xf = Transform3D(Basis.IDENTITY, (o as Vector3) + Vector3(0, 2.0, 4.0))
	else:
		return
	_free_pos = xf.origin
	var e := xf.basis.get_euler(EULER_ORDER_YXZ)
	_yaw = e.y
	_pitch = e.x
	_cam.global_transform = Transform3D(Basis.from_euler(Vector3(_pitch, _yaw, 0), EULER_ORDER_YXZ), _free_pos)


func _resolve_loaded_fp() -> void:
	# Saved first-person data holds node paths relative to the player camera: point them
	# at the current player's own first-person rig.
	if _real_cam == null:
		for f in _frames:
			(f as Dictionary).erase("fp")
		return
	var cache: Dictionary = {}
	for f in _frames:
		var fp: Variant = (f as Dictionary).get("fp")
		if not (fp is Array) or (fp as Array).size() < 5:
			(f as Dictionary).erase("fp")
			continue
		var fa: Array = fp
		if not (fa[0] is PackedStringArray):
			continue
		var paths: PackedStringArray = fa[0]
		var spaths: PackedStringArray = fa[3] if fa[3] is PackedStringArray else PackedStringArray()
		var key := hash([paths, spaths])
		if not cache.has(key):
			var nodes: Array = []
			for p in paths:
				nodes.append(_real_cam.get_node_or_null(NodePath(p)) if p != "" else null)
			var skels: Array = []
			for p in spaths:
				skels.append(_real_cam.get_node_or_null(NodePath(p)) as Skeleton3D if p != "" else null)
			cache[key] = [nodes, skels]
		var res: Array = cache[key]
		f["fp"] = [res[0], fa[1], fa[2], res[1], fa[4]]


func _stop_replay() -> void:
	_state = S.IDLE
	for id in _live:
		if _standins.has(id):
			continue
		if not is_instance_id_valid(id):
			continue
		var n := instance_from_id(id) as Node3D
		if n == null:
			continue
		var st: Dictionary = _live[id]
		if st.has("lxf"):
			# Under its body: in co-op the body may have moved, or changed, meanwhile.
			n.transform = st["lxf"]
		else:
			n.global_transform = st["xf"]
		n.visible = st["vis"]
		if st.has("pim"):
			n.physics_interpolation_mode = st["pim"]
		n.reset_physics_interpolation()
		if st.has("chain"):
			for c in st["chain"]:
				if is_instance_valid(c[0]):
					(c[0] as Node3D).visible = c[1]
		if st.has("vl"):
			for c in st["vl"]:
				if is_instance_valid(c[0]):
					(c[0] as Node3D).visible = c[1]
		if st.has("vr"):
			for c in st["vr"]:
				if is_instance_valid(c[0]):
					(c[0] as GeometryInstance3D).visibility_range_begin = c[1]
					(c[0] as GeometryInstance3D).visibility_range_end = c[2]
		if st.has("tr"):
			for c in st["tr"]:
				if is_instance_valid(c[0]):
					(c[0] as GeometryInstance3D).transparency = c[1]
		var riding := _riding(n)
		if st.has("riding") and st["riding"] != riding:
			# Knocked off the board while the replay was open (co-op keeps running): put the
			# body in its new state, not the one from before the replay.
			var bd := n.get_node_or_null(BOARD_NODE) as Node3D
			if bd != null:
				bd.visible = riding
			var hd: Variant = n.get("hand_anchor")
			if hd is Node3D and is_instance_valid(hd):
				(hd as Node3D).visible = not riding
			for k in ["rig", "lean", "shown"]:
				st.erase(k)
			if not riding and n.has_method("_drop_skate"):
				n.call("_drop_skate")   # rig upright, no lean
		if st.get("rig") is Transform3D:
			var rg := n.get_node_or_null(^"Rig") as Node3D
			if rg != null:
				rg.transform = st["rig"]
		if st.get("lean") != null:
			n.set("_skate_lean", st["lean"])
		if st.has("shown"):
			for c in st["shown"]:
				if is_instance_valid(c[0]):
					(c[0] as Node3D).visible = c[1]
		if st.has("sim"):
			var skr := _skeleton_of(n)
			var simr = skr.get_node_or_null(^"Ragdoll") if skr != null else null
			if simr != null and simr is PhysicalBoneSimulator3D:
				simr.active = st["sim"]
		if st.has("bones"):
			var sk := _skeleton_of(n)
			if sk != null:
				_write_bones(sk, st["bones"], st["bones"], 0.0)
	_clear_boards()
	for k in _rods.keys():
		_free_rod(k)
	_restore_held()
	for wid in _wheels_live:
		if is_instance_id_valid(wid):
			var wr := instance_from_id(wid) as Node3D
			if wr != null:
				wr.transform = _wheels_live[wid]
	_wheels_live.clear()
	_wheel_nodes.clear()
	_restore_doors()
	if _play_layer != null and is_instance_valid(_play_layer):
		_play_layer.queue_free()
	_play_layer = null
	for id in _standins:
		var sn = _standins[id]
		if is_instance_valid(sn):
			# out of the tree now, before the game unpauses
			if (sn as Node).get_parent() != null:
				(sn as Node).get_parent().remove_child(sn)
			(sn as Node).queue_free()
	_standins.clear()
	for i in range(_own_hidden.size() - 1, -1, -1):   # reverse: the same node may be listed twice
		var pair: Array = _own_hidden[i]
		if is_instance_valid(pair[0]):
			(pair[0] as Node3D).visible = pair[1]
	_own_hidden.clear()
	_live.clear()
	_clear_fx()
	_ev_last = -1.0
	if _cam != null and is_instance_valid(_cam):
		_cam.queue_free()
	_cam = null
	if _layer != null and is_instance_valid(_layer):
		_layer.queue_free()
	_layer = null
	_restore_hud()
	if _real_cam != null and is_instance_valid(_real_cam):
		_real_cam.visible = _real_cam_visible
		_real_cam.transform = _real_cam_xf
		if not _fp_live.is_empty():
			_apply_fp(_fp_live)
		_fp_live = []
		_real_cam.physics_interpolation_mode = _real_cam_pim as Node.PhysicsInterpolationMode
		_real_cam.reset_physics_interpolation()
		_real_cam.make_current()
	if _player != null and is_instance_valid(_player) and _player.has_method("_apply_view_mode"):
		_player.call("_apply_view_mode")
	_world_end()
	if _loaded:
		_unstash()
	get_tree().paused = false
	_mount = null
	print(TAG, "replay stopped")


# ------------------------------------------------------------------ shot effect replay

func _fx_world() -> Node:
	var vp: Node = _real_cam.get_viewport() if _real_cam != null and is_instance_valid(_real_cam) else null
	return vp if vp != null else self


func _clear_fx() -> void:
	for f in _fx:
		if is_instance_valid(f["node"]):
			f["node"].queue_free()
	_fx.clear()


func _free_later(n: Node, secs: float) -> void:
	# create_timer defaults to process_always, so it runs while the tree is paused.
	get_tree().create_timer(secs).timeout.connect(func() -> void:
		if is_instance_valid(n):
			n.queue_free())


func _replay_events(t_abs: float) -> void:
	# Jumped (scrub / start / loop): just re-anchor, don't fire a burst of old events.
	if _ev_last < 0.0 or t_abs < _ev_last - 0.0001 or t_abs - _ev_last > 0.5:
		_clear_fx()
		_ev_last = t_abs
		return
	for ev in _events:
		var et: float = ev["t"]
		if et <= _ev_last or et > t_abs:
			continue
		_spawn_event(ev)
	_ev_last = t_abs
	# animate / expire tracers
	for i in range(_fx.size() - 1, -1, -1):
		var f: Dictionary = _fx[i]
		var node: Node3D = f["node"]
		if not is_instance_valid(node):
			_fx.remove_at(i)
			continue
		if f["kind"] == "tracer":
			if t_abs > f["t1"]:
				node.queue_free()
				_fx.remove_at(i)
				continue
			var w := clampf((t_abs - f["t0"]) / maxf(f["t1"] - f["t0"], 0.001), 0.0, 1.0)
			node.global_position = (f["p0"] as Vector3).lerp(f["p1"], w)


func _spawn_event(ev: Dictionary) -> void:
	var world := _fx_world()
	match ev["kind"]:
		"snd":
			var p := AudioStreamPlayer3D.new()
			p.process_mode = Node.PROCESS_MODE_ALWAYS
			p.stream = ev["stream"]
			p.volume_db = ev["vol"]
			p.pitch_scale = ev["pitch"]
			p.max_distance = ev["maxd"]
			p.unit_size = ev["unit"]
			if ev.has("att"):
				p.attenuation_model = int(ev["att"]) as AudioStreamPlayer3D.AttenuationModel
				p.panning_strength = float(ev["pan"])
			p.bus = &"Sfx"
			world.add_child(p)
			p.global_position = ev["pos"]
			p.finished.connect(p.queue_free)
			p.play()
		"flash":
			var l := OmniLight3D.new()
			l.process_mode = Node.PROCESS_MODE_ALWAYS
			l.light_color = Color(1.0, 0.82, 0.45)
			l.omni_range = 3.2
			l.shadow_enabled = false
			l.light_energy = ev["energy"]
			world.add_child(l)
			l.global_position = ev["pos"]
			_free_later(l, 0.06)
		"spark":
			_puff(world, ev["pos"], ev["normal"], false)
		"blood":
			_puff(world, ev["pos"], ev["normal"], true)
		"proj":
			var m := MeshInstance3D.new()
			m.process_mode = Node.PROCESS_MODE_ALWAYS
			var box := BoxMesh.new()
			box.size = Vector3(0.022, 0.022, 0.28)
			m.mesh = box
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.albedo_color = Color(1.0, 0.85, 0.3)
			m.material_override = mat
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			world.add_child(m)
			var p0: Vector3 = ev["p0"]
			var p1: Vector3 = ev["p1"]
			m.global_position = p0
			if p0.distance_to(p1) > 0.01:
				m.look_at(p1, Vector3.UP)
			_fx.append({"node": m, "kind": "tracer", "t0": ev["t"], "t1": ev["end"], "p0": p0, "p1": p1})


func _puff(world: Node, pos: Vector3, normal: Vector3, blood: bool) -> void:
	var c := CPUParticles3D.new()
	c.process_mode = Node.PROCESS_MODE_ALWAYS
	if _fx_mesh == null:
		var sm := SphereMesh.new()
		sm.radius = 0.02
		sm.height = 0.04
		sm.radial_segments = 4
		sm.rings = 2
		_fx_mesh = sm
	c.mesh = _fx_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.55, 0.02, 0.02) if blood else Color(1.0, 0.8, 0.35)
	c.material_override = mat
	c.one_shot = true
	c.explosiveness = 1.0
	c.amount = 14 if blood else 18
	c.lifetime = 0.45 if blood else 0.25
	c.direction = normal
	c.spread = 55.0
	c.initial_velocity_min = 1.0
	c.initial_velocity_max = 3.5
	c.gravity = Vector3(0, -9.0, 0)
	world.add_child(c)
	c.global_position = pos
	c.emitting = true
	_free_later(c, 1.0)


func _node_for(id) -> Node3D:
	if _standins.has(id):
		var s = _standins[id]
		return s as Node3D if is_instance_valid(s) else null
	if not _loaded and is_instance_id_valid(id):
		return instance_from_id(id) as Node3D
	return null


func _make_standins(ids: Dictionary, world: Node) -> void:
	# Characters that were freed since they were recorded (dead NPCs are removed
	# ~60 s after dying) get a stand-in built from the saved model path.
	# Loaded replays get a proxy for every recorded character / vehicle / prop.
	var scene := load(CHAR_SCENE) as PackedScene if ResourceLoader.exists(CHAR_SCENE) else null
	var made := 0
	var made_b := 0
	var missed := 0
	for id in ids:
		if _live.has(id):
			continue
		var meta: Dictionary = _meta.get(id, {})
		if ids[id] != "c":
			var px := _make_body_proxy(meta, world)
			if px == null:
				missed += 1
				continue
			_standins[id] = px
			_live[id] = {"xf": px.global_transform, "vis": true, "kind": "b", "standin": true}
			made_b += 1
			continue
		if scene == null:
			continue
		var ch := scene.instantiate() as Node3D
		if ch == null:
			continue
		var mp: String = meta.get("model", "")
		if mp != "" and ResourceLoader.exists(mp):
			ch.set("model_scene", load(mp))
		world.add_child(ch)
		ch.scale = meta.get("scale", Vector3.ONE)
		var look: Variant = meta.get("look")
		if look is Dictionary and not (look as Dictionary).is_empty() and ch.has_method("set_look"):
			ch.call("set_look", look)
			ch.call_deferred("set_look", look)   # again once the model has finished installing
		elif made < 3:
			print(TAG, "stand-in without a saved look: model=", mp)
		var worn: Variant = meta.get("worn")
		if worn is Array and not (worn as Array).is_empty() and ch.has_method("set_worn_pieces"):
			var pieces := _worn_pieces_from(worn)
			ch.call("set_worn_pieces", pieces)
			ch.call_deferred("set_worn_pieces", pieces)
		var tree := ch.get_node_or_null(^"AnimTree")
		if tree != null:
			tree.set("active", false)
		_standins[id] = ch
		_live[id] = {"xf": ch.global_transform, "vis": true, "kind": "c", "standin": true}
		made += 1
	print(TAG, "stand-ins built: characters ", made, ", vehicles/props ", made_b,
		(", not rebuildable " + str(missed)) if missed > 0 else "")


func _make_body_proxy(meta: Dictionary, world: Node) -> Node3D:
	# A look-alike of a recorded vehicle / prop from its scene. Its game logic is kept
	# inert: no processing, no physics, no collision, no game groups, no net sync.
	var sp := String(meta.get("scene", ""))
	if sp == "" or not ResourceLoader.exists(sp):
		return null
	var ps := load(sp) as PackedScene
	if ps == null:
		return null
	var n := ps.instantiate() as Node3D
	if n == null:
		return null
	n.name = "ReplayProxy"
	n.process_mode = Node.PROCESS_MODE_DISABLED
	# A stand-in stays local: drop the prop's network sync nodes (found by their
	# replication config, so the game's mod loader doesn't take this for netcode).
	for c in n.find_children("*", "", true, false):
		if "replication_config" in c:
			c.get_parent().remove_child(c)
			c.free()
	if n is RigidBody3D:
		(n as RigidBody3D).freeze = true
	var paint := String(meta.get("paint", ""))
	if paint != "" and "paint_path" in n:
		n.set("paint_path", paint)
	world.add_child(n)
	for g in n.get_groups():
		n.remove_from_group(g)
	n.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var colls: Array = n.find_children("*", "CollisionObject3D", true, false)
	if n is CollisionObject3D:
		colls.append(n)
	for c in colls:
		(c as CollisionObject3D).collision_layer = 0
		(c as CollisionObject3D).collision_mask = 0
	if n is RigidBody3D:
		(n as RigidBody3D).freeze = true
	# Vehicles hide their model / wheels by distance: show them for good.
	var vm: Variant = n.get("_model")
	if vm is Node3D and is_instance_valid(vm):
		(vm as Node3D).visible = true
	for w in n.find_children("*", "VehicleWheel3D", true, false):
		(w as Node3D).visible = true
	for gi in n.find_children("*", "GeometryInstance3D", true, false):
		(gi as GeometryInstance3D).visibility_range_begin = 0.0
		(gi as GeometryInstance3D).visibility_range_end = 0.0
	for a in n.find_children("*", "AudioStreamPlayer3D", true, false):
		(a as AudioStreamPlayer3D).stop()
		(a as AudioStreamPlayer3D).autoplay = false
	return n


func _refresh_body_and_item() -> void:
	# The local body is normally hidden in first person; show it and its weapon.
	if _player == null:
		return
	_own_hidden.clear()
	# The wheel trail behind a board that is still rolling would hang on the street.
	for pl in get_tree().get_nodes_in_group(&"player"):
		var trail := (pl as Node).get_node_or_null(^"Skate/Trail") as Node3D
		if trail != null:
			_own_hidden.append([trail, trail.visible])
			trail.visible = false
		# 0.15+: sparks of a grind in progress, and the rod of someone fishing right now
		# (the replay shows its own).
		var live_fx: Array = [(pl as Node).get_node_or_null(^"GrindSparks")]
		var pch: Variant = pl.get("character")
		if pch is Node and is_instance_valid(pch):
			live_fx.append(_angler_of(_skeleton_of(pch)))
		for fsk in _fp_skels:
			if is_instance_valid(fsk) and pl == _player:
				live_fx.append(_angler_of(fsk))
		for fx in live_fx:
			if fx is Node3D:
				_own_hidden.append([fx, (fx as Node3D).visible])
				(fx as Node3D).visible = false
	if _loaded:
		# The live player is not part of a loaded replay: hide it (restored on exit).
		for k in [&"body_visual", &"character"]:
			var nd := _player.get(k) as Node3D
			if nd != null and is_instance_valid(nd):
				_own_hidden.append([nd, nd.visible])
				nd.visible = false
		return
	var body := _player.get("body_visual") as Node3D
	if body != null:
		body.visible = true
	var ch = _player.get("character")
	if ch != null:
		ch.visible = true
		if ch.has_method("set_held_item") and _player.has_method("_hand_item_id") \
				and _player.has_method("_visual_held_id"):
			ch.call("set_held_item", _player.call("_visual_held_id", _player.call("_hand_item_id")))


func _replay_process(delta: float) -> void:
	get_tree().paused = true
	if _playing:
		_t = minf(_t + delta * _speed, _duration())
		if _t >= _duration():
			_playing = false
	_apply_time(_t)
	_update_play_badge()
	_replay_events(float(_frames[0]["t"]) + _t)
	_hud_t += delta
	if _hud_t > 1.0:
		_hud_t = 0.0
		_reassert_hud()
	_update_camera(delta)
	_update_overlay()
	_world_tick(delta)


func _index_for(t_abs: float) -> int:
	var lo := 0
	var hi := _frames.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if float(_frames[mid]["t"]) <= t_abs:
			lo = mid
		else:
			hi = mid - 1
	return lo


func _apply_time(t_rel: float) -> void:
	var t_abs := float(_frames[0]["t"]) + t_rel
	var i := _index_for(t_abs)
	var a: Dictionary = _frames[i]
	var b: Dictionary = _frames[mini(i + 1, _frames.size() - 1)]
	var span := float(b["t"]) - float(a["t"])
	var w := 0.0 if span <= 0.0001 else clampf((t_abs - float(a["t"])) / span, 0.0, 1.0)
	if _mode == 5 and a.has("fp") and b.has("fp"):
		var ff: Dictionary = a if w < 0.5 else b
		_apply_fp(ff["fp"])
		var fr: Variant = ff.get("fprod")
		var fsks: Array = ff["fp"][3]
		for fi in fsks.size():
			if is_instance_valid(fsks[fi]) and fsks[fi] is Skeleton3D:
				_apply_rod("fp%d" % fi, fsks[fi], fr[1] if fr is Array and int(fr[0]) == fi else null)
	_rec_cam_ok = a.has("cam") and b.has("cam")
	if _rec_cam_ok:
		_rec_cam = (a["cam"][0] as Transform3D).interpolate_with(b["cam"][0], w)
		_rec_fov = lerpf(a["cam"][1], b["cam"][1], w)
		_rec_tp = _frame_from_outside(a if w < 0.5 else b)

	# Vehicle wheels: local transforms carry steering, spin and suspension travel.
	for wid in _wheel_nodes:
		var wa = a.get("w", {}).get(wid)
		var wb = b.get("w", {}).get(wid)
		if wa == null and wb == null:
			continue
		var wn = _wheel_nodes[wid]
		if is_instance_valid(wn):
			var xa: Transform3D = wa if wa != null else wb
			var xb: Transform3D = wb if wb != null else wa
			wn.transform = xa.interpolate_with(xb, w)

	var da_all: Dictionary = a.get("d", {})
	var db_all: Dictionary = b.get("d", {})
	for key in _door_nodes:
		var dn = _door_nodes[key]
		if not is_instance_valid(dn):
			continue
		var xa: Variant = da_all.get(key)
		var xb: Variant = db_all.get(key)
		if xa == null and xb == null:
			continue
		if xa == null: xa = xb
		if xb == null: xb = xa
		dn.set("_amount", lerpf(float(xa[0]), float(xb[0]), w))
		dn.set("_latch_amount", lerpf(float(xa[1]), float(xb[1]), w))
		dn.set("_open_sign", float(xa[2]))
		dn.call("_apply_panel_pose")

	for id in _live:
		var n := _node_for(id)
		if n == null:
			continue
		var kind: String = _live[id]["kind"]
		var key := "c" if kind == "c" else "b"
		var ea = a[key].get(id)
		var eb = b[key].get(id)
		if ea == null and eb == null:
			n.visible = false
			continue
		# Present in the recording: show it (a culled NPC may be hidden right now).
		n.visible = true if kind == "c" else _live[id]["vis"]
		var ta: Transform3D
		var tb: Transform3D
		if kind == "c":
			ta = (ea if ea != null else eb)[0]
			tb = (eb if eb != null else ea)[0]
		else:
			ta = ea if ea != null else eb
			tb = eb if eb != null else ea
		if kind == "c" and ta.origin.distance_squared_to(tb.origin) > 36.0:
			tb = ta   # moved, or the rig was given to someone else: no slide across the street
		n.global_transform = ta.interpolate_with(tb, w)
		if kind == "c":
			_apply_rig(n, id, ea if ea != null else eb, eb if eb != null else ea, w)
			var sk := _skeleton_of(n)
			if sk != null:
				var ba: PackedFloat32Array = (ea if ea != null else eb)[1]
				var bb: PackedFloat32Array = (eb if eb != null else ea)[1]
				_write_bones(sk, ba, bb, w)
				# Re-apply the look pitch/yaw (the game's aim modifier doesn't run while paused).
				var ra: Array = ea if ea != null else eb
				var rb: Array = eb if eb != null else ea
				if ra.size() > 3:
					_apply_held(n, id, String(ra[3]))
				if ra.size() > 2 and rb.size() > 2 and ra[2] != null and rb[2] != null \
						and n.has_method("apply_aim_to_skeleton"):
					var aa: Array = ra[2]
					var ab: Array = rb[2]
					n.set("_look_pitch", lerpf(aa[0], ab[0], w))
					n.set("_look_yaw", lerp_angle(aa[1], ab[1], w))
					n.set("_body_yaw", lerp_angle(aa[2], ab[2], w))
					n.set("_armed", aa[3])
					n.set("_hit_bone", -1)
					n.call("apply_aim_to_skeleton", sk)
				var rs: Array = ra if w < 0.5 else rb
				_apply_rod(id, sk, rs[6] if rs.size() > 6 else null)   # last: it hangs on the posed hand


func _read_bones(sk: Skeleton3D) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(sk.get_bone_count() * 10)
	for i in sk.get_bone_count():
		var p := sk.get_bone_pose_position(i)
		var q := sk.get_bone_pose_rotation(i)
		var s := sk.get_bone_pose_scale(i)
		var o := i * 10
		out[o] = p.x
		out[o + 1] = p.y
		out[o + 2] = p.z
		out[o + 3] = q.x
		out[o + 4] = q.y
		out[o + 5] = q.z
		out[o + 6] = q.w
		out[o + 7] = s.x
		out[o + 8] = s.y
		out[o + 9] = s.z
	return out


func _write_bones(sk: Skeleton3D, a: PackedFloat32Array, b: PackedFloat32Array, w: float) -> void:
	var count := mini(int(mini(a.size(), b.size()) / 10.0), sk.get_bone_count())
	for i in count:
		var o := i * 10
		var pa := Vector3(a[o], a[o + 1], a[o + 2])
		var pb := Vector3(b[o], b[o + 1], b[o + 2])
		var qa := Quaternion(a[o + 3], a[o + 4], a[o + 5], a[o + 6])
		var qb := Quaternion(b[o + 3], b[o + 4], b[o + 5], b[o + 6])
		var sa := Vector3(a[o + 7], a[o + 8], a[o + 9])
		var sb := Vector3(b[o + 7], b[o + 8], b[o + 9])
		sk.set_bone_pose_position(i, pa.lerp(pb, w))
		sk.set_bone_pose_rotation(i, qa.slerp(qb, w))
		sk.set_bone_pose_scale(i, sa.lerp(sb, w))


# ------------------------------------------------------------------ cameras

func _chars_now() -> Array:
	# Recorded ids of the characters visible right now.
	var out: Array = []
	for id in _live:
		if _live[id]["kind"] == "c":
			var n := _node_for(id)
			if n != null and n.visible:
				out.append(id)
	return out


func _is_own(id) -> bool:
	if _rec_player_id != 0:
		return id == _rec_player_id
	var own = _player.get("character") if _player != null else null
	return own != null and is_instance_valid(own) and (own as Object).get_instance_id() == id


func _next_target() -> void:
	var list := _chars_now()
	if list.is_empty():
		return
	# stable order: the player first, then by recorded id
	list.sort_custom(func(a, b):
		var ra: int = -1 if _is_own(a) else int(a)
		var rb: int = -1 if _is_own(b) else int(b)
		return ra < rb)
	var idx := 0
	for i in list.size():
		if list[i] == _target_id:
			idx = (i + 1) % list.size()
			break
	_target_id = list[idx]
	_mount = null
	print(TAG, "target: ", _target_name())
	# In free-fly the target is otherwise invisible: fly to a spot behind it, looking at it.
	var tn := _target()
	if _mode == 1 and tn != null:
		var focus := tn.global_position + Vector3(0, 1.2, 0)
		var back := tn.global_basis.z.normalized()
		_free_pos = focus + back * 3.0 + Vector3(0, 0.6, 0)
		var dir := (focus - _free_pos).normalized()
		_yaw = atan2(-dir.x, -dir.z)
		_pitch = asin(clampf(dir.y, -1.0, 1.0))


func _target_name() -> String:
	var t := _target()
	if t == null:
		return "none"
	if _is_own(_target_id):
		return "player"
	if _standins.has(_target_id):
		return "NPC (rebuilt)"
	var p := t.get_parent()
	if p != null and p.name == &"Visual" and p.get_parent() != null:
		p = p.get_parent()
	return String(p.name) if p != null else String(t.name)


func _set_mode(m: int) -> void:
	_mode = m
	_mount = null
	if m == 1 and _cam != null:
		var e := _cam.global_basis.get_euler(EULER_ORDER_YXZ)
		_free_pos = _cam.global_position
		_yaw = e.y
		_pitch = e.x
	print(TAG, "camera mode ", m)


func _target() -> Node3D:
	if _target_id == 0:
		return null
	return _node_for(_target_id)


func _find_mount(target: Node3D) -> Node3D:
	var m := target.find_child("Muzzle", true, false) as Node3D
	if m != null:
		return m
	var h := target.get_node_or_null(^"HandSocket") as Node3D
	return h if h != null else target


func _update_camera(delta: float) -> void:
	if _cam == null:
		return
	var tgt := _target()
	if _mode != 5:
		_cam.fov = _base_fov
		_set_fp_view(false)
	if _mode == 5 and tgt != null:
		_first_person(tgt)
		return
	if _mode == 1 or tgt == null:
		_free_fly(delta)
		return
	if _mode == 4:
		var focus := tgt.global_position + Vector3(0, 1.2, 0)
		var basis := Basis.from_euler(Vector3(_orbit_pitch, _orbit_yaw, 0), EULER_ORDER_YXZ)
		_cam.global_transform = Transform3D(basis, focus + basis * Vector3(0, 0, _orbit_dist))
		return
	# gun cam (modes 2 and 3)
	_mount_t -= delta
	if _mount == null or not is_instance_valid(_mount) or _mount_t <= 0.0:
		_mount = _find_mount(tgt)
		_mount_t = 0.5
	_adjust_mount(delta)
	# gun forward: back along the barrel and slightly left (from the camera's view)
	var pos := Vector3(-0.04, 0.035, -0.02) if _mode == 2 else Vector3(0.0, 0.06, -0.12)
	var rot := Vector3(0, 0, 18) if _mode == 2 else Vector3(0, 180, -15)
	pos += _pos_adj[_mode]
	rot += _rot_adj[_mode]
	var local := Transform3D(Basis.from_euler(Vector3(deg_to_rad(rot.x), deg_to_rad(rot.y), deg_to_rad(rot.z)), EULER_ORDER_YXZ), pos)
	_cam.global_transform = _mount.global_transform * local


func _first_person(tgt: Node3D) -> void:
	if _is_own(_target_id) and _rec_cam_ok and _rec_tp:
		# On a skateboard (or in third person) the game films the player from behind:
		# the recorded camera as it was, with the body in view.
		_set_fp_view(false)
		_cam.global_transform = _rec_cam
		_cam.fov = _rec_fov
		return
	if _is_own(_target_id) and _rec_cam_ok:
		# the player's exact recorded view (position, look direction, aim zoom)
		# Pushed forward out of the head model (the eye point is inside the skull mesh).
		# Shift + PgUp/PgDn / arrows nudge it, F10 prints the result.
		_adjust_mount(get_process_delta_time())
		var padj: Vector3 = _pos_adj[5]
		var off: Vector3 = Vector3(0.0, 0.0, -FP_FORWARD) + padj
		var r: Vector3 = _rot_adj[5]
		_cam.global_transform = _rec_cam * Transform3D(
			Basis.from_euler(Vector3(deg_to_rad(r.x), deg_to_rad(r.y), deg_to_rad(r.z)), EULER_ORDER_YXZ), off)
		_cam.fov = _rec_fov
		# Real first-person view: hide the player's body, and bring the game's own
		# first-person arms / weapon (children of the real camera) to the recorded view.
		_set_fp_view(true)
		# The arms stay exactly where the game drew them; only the replay camera is nudged
		# (Shift/Ctrl + arrows, PgUp/PgDn), so the view can move relative to the gun.
		if _real_cam != null and is_instance_valid(_real_cam):
			_real_cam.global_transform = _rec_cam
		return
	_set_fp_view(false)
	# Other characters: approximate from the head bone, facing their body direction.
	_cam.fov = _base_fov
	var sk := _skeleton_of(tgt)
	var pos := tgt.global_position + Vector3(0, 1.6, 0)
	if sk != null:
		var hi := sk.find_bone("head")
		if hi >= 0:
			pos = (sk.global_transform * sk.get_bone_global_pose(hi)).origin + Vector3(0, 0.08, 0)
	var fwd := -tgt.global_basis.z
	_cam.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), pos + fwd * 0.12)


func _set_fp_view(on: bool) -> void:
	# on: player body hidden, first-person arms/weapon shown. off: the reverse.
	if _player == null or not is_instance_valid(_player):
		return
	var body := _player.get("body_visual") as Node3D
	if body != null:
		body.visible = (not on) and not _loaded
	# A stand-in of the recorded player (saved replay, or a freed body) would draw a second
	# pair of hands next to the first-person arms.
	var sn: Variant = _standins.get(_rec_player_id) if _rec_player_id != 0 else null
	if sn is Node3D and is_instance_valid(sn):
		if on:
			(sn as Node3D).visible = false
			_fp_hid_standin = true
		elif _fp_hid_standin:
			(sn as Node3D).visible = true
			_fp_hid_standin = false
	if _real_cam != null and is_instance_valid(_real_cam):
		_real_cam.visible = on


func _adjust_mount(delta: float) -> void:
	var shift := Input.is_key_pressed(KEY_SHIFT)
	var ctrl := Input.is_key_pressed(KEY_CTRL)
	if not shift and not ctrl:
		return
	var h := float(Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_key_pressed(KEY_LEFT))
	var v := float(Input.is_key_pressed(KEY_UP)) - float(Input.is_key_pressed(KEY_DOWN))
	var z := float(Input.is_key_pressed(KEY_PAGEDOWN)) - float(Input.is_key_pressed(KEY_PAGEUP))
	if shift:
		_pos_adj[_mode] += Vector3(h, v, z) * 0.5 * delta
	else:
		_rot_adj[_mode] += Vector3(v, -h, z) * 60.0 * delta


func _free_fly(delta: float) -> void:
	var basis := Basis.from_euler(Vector3(_pitch, _yaw, 0), EULER_ORDER_YXZ)
	var d := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): d.z -= 1
	if Input.is_key_pressed(KEY_S): d.z += 1
	if Input.is_key_pressed(KEY_A): d.x -= 1
	if Input.is_key_pressed(KEY_D): d.x += 1
	if Input.is_key_pressed(KEY_E): d.y += 1
	if Input.is_key_pressed(KEY_Q): d.y -= 1
	var sp := _free_speed
	if Input.is_key_pressed(KEY_SHIFT): sp *= 3.0
	if Input.is_key_pressed(KEY_CTRL): sp *= 0.25
	_free_pos += basis * d * sp * delta
	_cam.global_transform = Transform3D(basis, _free_pos)


# ------------------------------------------------------------------ HUD

func _hide_hud() -> void:
	_hud_saved.clear()
	for n in get_tree().root.find_children("*", "CanvasLayer", true, false):
		if n == _layer or n == _vhs_layer:
			continue
		_hud_saved[n] = n.visible
		n.visible = false
	# Controls that aren't inside a CanvasLayer or a SubViewport (in-world screens)
	for n in get_tree().root.find_children("*", "Control", true, false):
		# never hide the container that displays the 3D world
		if n is SubViewportContainer or n.get_parent() is Control or _under_layer_or_viewport(n):
			continue
		_hud_saved[n] = n.visible
		n.visible = false


func _under_layer_or_viewport(n: Node) -> bool:
	var p := n.get_parent()
	while p != null:
		if p is CanvasLayer or p is SubViewport:
			return true
		p = p.get_parent()
	return false


func _reassert_hud() -> void:
	for n in _hud_saved:
		if is_instance_valid(n) and n.visible:
			n.visible = false


func _restore_hud() -> void:
	for n in _hud_saved:
		if is_instance_valid(n):
			n.visible = _hud_saved[n]
	_hud_saved.clear()


# ------------------------------------------------------------------ timeline overlay

func _build_overlay() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 200
	_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(root)
	_bar_bg = ColorRect.new()
	_bar_bg.color = Color(0, 0, 0, 0.55)
	_bar_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar_bg.anchor_left = 0.05
	_bar_bg.anchor_right = 0.95
	_bar_bg.anchor_top = 1.0
	_bar_bg.anchor_bottom = 1.0
	_bar_bg.offset_top = -28
	_bar_bg.offset_bottom = -20
	root.add_child(_bar_bg)
	_bar_fill = ColorRect.new()
	_bar_fill.color = Color(1, 0.35, 0.3, 0.95)
	_bar_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar_bg.add_child(_bar_fill)
	_label = Label.new()
	_label.anchor_left = 0.05
	_label.anchor_right = 0.95
	_label.anchor_top = 1.0
	_label.anchor_bottom = 1.0
	_label.offset_top = -56
	_label.offset_bottom = -30
	_label.add_theme_color_override(&"font_outline_color", Color.BLACK)
	_label.add_theme_constant_override(&"outline_size", 4)
	root.add_child(_label)
	_help = Label.new()
	_help.text = _help_text()
	_help.position = Vector2(16, 16)
	_help.add_theme_color_override(&"font_outline_color", Color.BLACK)
	_help.add_theme_constant_override(&"outline_size", 4)
	root.add_child(_help)


func _update_overlay() -> void:
	if _layer == null:
		return
	var dur := maxf(_duration(), 0.001)
	_bar_fill.size = Vector2(_bar_bg.size.x * clampf(_t / dur, 0.0, 1.0), _bar_bg.size.y)
	var names := {1: "free", 2: "gun fwd", 3: "gun back", 4: "orbit", 5: "first person"}
	_label.text = "REPLAY %s  %.1f / %.1f s  x%s  cam: %s  target: %s  (%s next)" % [
		"PLAYING" if _playing else "PAUSED", _t, dur, str(_speed), names.get(_mode, "?"), _target_name(), _kn("target")]
	if _loaded and _loaded_name != "":
		_label.text += "   [saved: %s]" % _loaded_name


# ------------------------------------------------------------------ world culling during replay
#
# HOOD does not stream the city: the map scene stays loaded the whole session. What goes
# missing around a far-away recording location is distance culling that the paused tree
# leaves frozen at the player's current position:
#  - NPC visuals (Npc._apply_cull: distance to PlayerViews.cull_point(local player))
#  - parked / traffic vehicle bodies (Vehicle._apply_cull -> _show_body, mesh_cull_range)
#  - building interiors and their furniture (BuildingInterior._update_activation, run by a
#    pausable ticker, distance to the current camera)
# Mesh visibility ranges, light distance fades and occlusion are worked out by the renderer
# from the replay camera, so those already follow it.
# While replaying, the game's own culling viewpoint (PlayerViews focus, which the opening
# cinematic uses the same way) is moved to the replay camera and those checks are run by
# hand. On exit everything is re-checked from the real player / camera.

func _script_has(s: Script, m: String) -> bool:
	if s == null:
		return false
	for d in s.get_script_method_list():
		if String((d as Dictionary).get("name", "")) == m:
			return true
	return false


func _view_scale() -> float:
	var gc := get_node_or_null(^"/root/GameConfig")
	if gc != null and gc.has_method("view_scale"):
		return float(gc.call("view_scale"))
	return 1.0


func _world_begin() -> void:
	_cull_queue.clear()
	_cull_cars.clear()
	_cull_npcs.clear()
	_cull_ints.clear()
	_cull_t = 0.0
	_driven.clear()
	for id in _live:
		var p: Node = _node_for(id)
		while p != null:
			_driven[p.get_instance_id()] = true
			p = p.get_parent()
	_hide_live_npcs()
	if _loaded:
		_hide_live_duplicates()
	_pv = null
	_pv_focus_id = 0
	if ResourceLoader.exists(PV_PATH):
		var s := load(PV_PATH) as Script
		if _script_has(s, "set_focus") and _script_has(s, "clear_focus"):
			_pv = s
	if _pv != null and _cam != null:
		var extra := PackedVector3Array()
		var o: Variant = (_frames[0] as Dictionary).get("o")
		if o is Vector3:
			extra.append(o)
		_pv.call("set_focus", _cam, extra)
		_pv_focus_id = _cam.get_instance_id()
	else:
		print(TAG, "culling viewpoint helper not found: NPC / car culling keeps following the player")


var _dupe_hidden: Array = []   # [node, visible] live copies of proxied vehicles / props


func _hide_live_duplicates() -> void:
	# A loaded replay shows proxies of the recorded cars / props. If the same car or prop
	# still stands where it first appears in the recording (a parked car, a crate), hide
	# the live one so the two don't overlap. Restored on exit.
	var firsts: Array = []   # [scene path, first recorded position, radius]
	for id in _standins:
		var meta: Dictionary = _meta.get(id, {})
		var kind := String(meta.get("kind", ""))
		if kind != "v" and kind != "b":
			continue
		for f in _frames:
			var xf: Variant = (f["b"] as Dictionary).get(id)
			if xf is Transform3D:
				firsts.append([String(meta.get("scene", "")), (xf as Transform3D).origin, 2.5 if kind == "v" else 1.0])
				break
	if firsts.is_empty():
		return
	for n in get_tree().root.find_children("*", "RigidBody3D", true, false):
		if _driven.has(n.get_instance_id()) or not (n as Node3D).visible:
			continue
		var sp := String(n.scene_file_path)
		if sp == "":
			continue
		for fr in firsts:
			if fr[0] == sp and (n as Node3D).global_position.distance_to(fr[1]) <= fr[2]:
				_dupe_hidden.append([n, (n as Node3D).visible])
				(n as Node3D).visible = false
				_driven[n.get_instance_id()] = true   # and leave it out of the culling ticks
				break
	if not _dupe_hidden.is_empty():
		print(TAG, "hid ", _dupe_hidden.size(), " live cars/props that overlap their replay copies")


func _hide_live_npcs() -> void:
	# The game is paused, so an NPC the replay doesn't drive would stand frozen in the street:
	# people outside the recorded area, or (saved replay) the live copies of rebuilt ones.
	var hidden := 0
	for n in get_tree().get_nodes_in_group(&"npc"):
		if not (n is Node3D) or not (n as Node3D).visible or _driven.has(n.get_instance_id()):
			continue
		_dupe_hidden.append([n, true])
		(n as Node3D).visible = false
		_driven[n.get_instance_id()] = true   # keep the culling ticks from showing it again
		hidden += 1
	# 0.15+: the same for far pedestrians that have no NPC.
	var rail := _rail()
	var bodies: Variant = rail.get("_bodies") if rail != null else null
	if bodies is Node and is_instance_valid(bodies):
		for bd in (bodies as Node).get_children():
			if bd is Node3D and (bd as Node3D).visible and not _driven.has(bd.get_instance_id()):
				_dupe_hidden.append([bd, true])
				(bd as Node3D).visible = false
				hidden += 1
	if hidden > 0:
		print(TAG, "hid ", hidden, " NPCs that are not in the recording")


func _world_tick(delta: float) -> void:
	if _cam == null or not is_instance_valid(_cam):
		return
	if _cull_queue.is_empty():
		_cull_t -= delta
		if _cull_t > 0.0:
			return
		_cull_t = 0.25
		var tree := get_tree()
		_cull_queue.append_array(tree.get_nodes_in_group(&"vehicle"))
		_cull_queue.append_array(tree.get_nodes_in_group(&"npc"))
		_cull_queue.append_array(tree.get_nodes_in_group(&"building_interior"))
	var cam_pos := _cam.global_position
	var reach := _view_scale()
	var budget := 80
	while budget > 0 and not _cull_queue.is_empty():
		budget -= 1
		var n = _cull_queue.pop_back()
		if not is_instance_valid(n) or not (n as Node).is_inside_tree():
			continue
		var nn := n as Node
		if nn.is_in_group(&"building_interior"):
			if nn.has_method("_update_activation"):
				nn.call("_update_activation")   # uses the current camera = the replay camera
				_cull_ints[nn] = true
		elif nn.is_in_group(&"vehicle"):
			if _live.has(nn.get_instance_id()) or _driven.has(nn.get_instance_id()) \
					or not (nn is Node3D) or not nn.has_method("_show_body"):
				continue
			if nn.has_method("is_occupied") and nn.call("is_occupied") == true:
				continue
			var mr: Variant = nn.get("mesh_cull_range")
			var cr: Variant = nn.get("_cull_range")
			var r := maxf(float(mr) if mr != null else 58.0, float(cr) if cr != null else 0.0) * reach
			var show := cam_pos.distance_to((nn as Node3D).global_position) <= r
			if not _cull_cars.has(nn):
				var was: Variant = nn.get("_mesh_shown")
				_cull_cars[nn] = was if was is bool else true
			nn.call("_show_body", show)
		elif nn.is_in_group(&"npc"):
			# NPCs whose character the replay drives keep the forced visibility.
			if _driven.has(nn.get_instance_id()) or not nn.has_method("_apply_cull"):
				continue
			nn.call("_apply_cull")   # distance to PlayerViews focus = the replay camera
			_cull_npcs[nn] = true


func _world_end() -> void:
	# Called after the real camera is current again and before the game unpauses.
	if _pv != null and _pv_focus_id != 0:
		_pv.call("clear_focus", _pv_focus_id)
	_pv_focus_id = 0
	for car in _cull_cars:
		if is_instance_valid(car):
			car.call("_show_body", _cull_cars[car])
	for npc in _cull_npcs:
		if is_instance_valid(npc) and (npc as Node).is_inside_tree():
			npc.call("_apply_cull")
	for b in _cull_ints:
		if is_instance_valid(b) and (b as Node).is_inside_tree():
			b.call("_update_activation")
	for pair in _dupe_hidden:
		if is_instance_valid(pair[0]):
			(pair[0] as Node3D).visible = pair[1]
	# Co-op keeps running: a pedestrian put away during the replay stays put away.
	var rail := _rail()
	var spare: Variant = rail.get("_pool") if rail != null else null
	if spare is Dictionary:
		for kept in (spare as Dictionary).values():
			for bd in kept:
				if is_instance_valid(bd):
					(bd as Node3D).visible = false
	_dupe_hidden.clear()
	_cull_queue.clear()
	_cull_cars.clear()
	_cull_npcs.clear()
	_cull_ints.clear()
	_driven.clear()


# ------------------------------------------------------------------ saved replays

var _save_thread: Thread


func _exit_tree() -> void:
	_let_all_rest()
	if _save_thread != null and _save_thread.is_started():
		_save_thread.wait_to_finish()


func _notify(msg: String, warn: bool = false) -> void:
	print(TAG, msg)
	if _br_status != null and is_instance_valid(_br_status):
		_br_status.text = msg
	var ui := get_node_or_null(^"/root/UIManager")
	if ui != null and ui.has_method("toast"):
		ui.call("toast", msg, 2 if warn else 0, 2.5)


func _replays_dir() -> String:
	if _replay_dir != "":
		return _replay_dir
	var want := OS.get_executable_path().get_base_dir().path_join("replays")
	if _dir_writable(want):
		_replay_dir = want
	else:
		_replay_dir = "user://replays"
		DirAccess.make_dir_recursive_absolute(_replay_dir)
		print(TAG, "game folder not writable (", want, "), using ", ProjectSettings.globalize_path(_replay_dir))
	print(TAG, "replays folder: ", ProjectSettings.globalize_path(_replay_dir))
	return _replay_dir


func _dir_writable(dir: String) -> bool:
	if dir == "" or not dir.is_absolute_path():
		return false
	if not DirAccess.dir_exists_absolute(dir) and DirAccess.make_dir_recursive_absolute(dir) != OK:
		return false
	var probe := dir.path_join(".write_test")
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f == null:
		return false
	f.close()
	DirAccess.remove_absolute(probe)
	return true


func _map_name() -> String:
	# The outermost scene under res://scenes/world/ that holds the player.
	var found := ""
	var p: Node = _local_player()
	while p != null:
		var sp := String(p.scene_file_path)
		if sp.begins_with("res://scenes/world/"):
			found = sp.get_file().get_basename()
		p = p.get_parent()
	return found


func _plain(v: Variant) -> Variant:
	# Copy without any Object (only plain data goes into a replay file).
	if v is Object:
		return null
	if v is Dictionary:
		var o := {}
		for k in v:
			o[_plain(k)] = _plain(v[k])
		return o
	if v is Array:
		var a: Array = []
		for x in v:
			a.append(_plain(x))
		return a
	return v


func _paths_from(cam: Node, nodes: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for nd in nodes:
		if is_instance_valid(nd) and cam.is_ancestor_of(nd):
			out.append(String(cam.get_path_to(nd)))
		else:
			out.append("")
	return out


func _build_save(label: String) -> Dictionary:
	var cam: Node = null
	var pl := _local_player()
	if pl != null:
		cam = pl.get("camera") as Node
	# Frames: shallow copies (a frame's own dictionaries are never changed after capture);
	# first-person node lists become paths relative to the player camera.
	var fp_cache := {}
	var frames: Array = []
	frames.resize(_frames.size())
	for i in _frames.size():
		var f: Dictionary = _frames[i]
		var g: Dictionary = f.duplicate()
		if f.has("fp"):
			var fp: Array = f["fp"]
			g.erase("fp")
			if cam != null and is_instance_valid(cam) and fp.size() >= 5:
				var key := hash([fp[0], fp[3]])
				if not fp_cache.has(key):
					fp_cache[key] = [_paths_from(cam, fp[0]), _paths_from(cam, fp[3])]
				var conv: Array = fp_cache[key]
				g["fp"] = [conv[0], fp[1], fp[2], conv[1], fp[4]]
		frames[i] = g
	var evs: Array = []
	for ev in _events:
		var e: Dictionary = (ev as Dictionary).duplicate()
		if e.has("stream"):
			var st: Variant = e["stream"]
			e.erase("stream")
			var rp := String((st as Resource).resource_path) if st is Resource else ""
			if rp == "":
				continue
			e["stream_path"] = rp   # reloaded from the game files when the replay is loaded
		evs.append(_plain(e))
	var date := Time.get_datetime_string_from_system(false, true)
	var title := label if label != "" else "Replay " + date.substr(0, 16)
	var o0: Variant = (_frames[0] as Dictionary).get("o", Vector3.ZERO)
	return {
		"format": SAVE_FORMAT,
		"mod_version": VERSION,
		"game_version": String(ProjectSettings.get_setting("application/config/version", "")),
		"name": title,
		"created": Time.get_unix_time_from_system(),
		"date": date,
		"duration": _duration(),
		"map": _map_name(),
		"hz": HZ,
		"player": _rec_player_id,
		"origin": o0,
		"frames": frames,
		"events": evs,
		"meta": _plain(_meta),
		"held": _plain(_held_meta),
		"wmeta": _plain(_wmeta),
	}


func _info_path(path: String) -> String:
	return path.get_basename() + ".json"


func _info_of(data: Dictionary, file: String) -> Dictionary:
	return {
		"name": data["name"], "date": data["date"], "created": data["created"],
		"duration": snappedf(float(data["duration"]), 0.01), "map": data["map"],
		"mod_version": VERSION, "game_version": data["game_version"], "file": file,
		"frames": (data["frames"] as Array).size(),
	}


func _write_info(path: String, info: Dictionary) -> bool:
	var f := FileAccess.open(_info_path(path), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(info, "  "))
	f.close()
	return true


func _read_info(path: String) -> Dictionary:
	var ip := _info_path(path)
	if not FileAccess.file_exists(ip):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ip))
	return parsed if parsed is Dictionary else {}


func _autosave() -> void:
	# Every recording is written to the replays folder as soon as it ends.
	if _unsaved and not _loaded and _frames.size() >= 2 and not _saving:
		_save_current("")


func _save_current(label: String) -> void:
	if _saving:
		_notify("Still saving the previous replay...", true)
		return
	if _loaded or _frames.size() < 2:
		_notify("Nothing recorded yet (%s to record)" % _kn("record"), true)
		return
	var dir := _replays_dir()
	var data := _build_save(label)
	var base := "replay_" + Time.get_datetime_string_from_system(false, false).replace(":", "-").replace("T", "_")
	var path := dir.path_join(base + "." + SAVE_EXT)
	var k := 2
	while FileAccess.file_exists(path):
		path = dir.path_join("%s_%d.%s" % [base, k, SAVE_EXT])
		k += 1
	var info := _info_of(data, path.get_file())
	_unsaved = _state == S.RECORDING  # keep auto-saving the rest if still recording
	_saving = true
	print(TAG, "saving ", snappedf(_duration(), 0.1), " s to ", ProjectSettings.globalize_path(path))
	# Compressing and writing a minute of poses takes a moment: do it off the main thread.
	_save_thread = Thread.new()
	_save_thread.start(_write_replay.bind(path, data, info))


func _write_replay(path: String, data: Dictionary, info: Dictionary) -> void:
	var ok := false
	var f := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f != null:
		f.store_var(data, false)
		ok = f.get_error() == OK
		f.close()
		ok = ok and _write_info(path, info)
	_save_done.call_deferred(path, ok, String(info.get("name", "")))


func _save_done(path: String, ok: bool, title: String) -> void:
	if _save_thread != null:
		_save_thread.wait_to_finish()
		_save_thread = null
	_saving = false
	if _browser_open():
		_refresh_browser()
	if ok:
		_notify("Replay saved: " + title)
	else:
		_notify("Could not save the replay to " + ProjectSettings.globalize_path(path), true)


func _list_replays() -> Array:
	var dir := _replays_dir()
	var out: Array = []
	var da := DirAccess.open(dir)
	if da == null:
		return out
	for fn in da.get_files():
		if fn.get_extension().to_lower() != SAVE_EXT:
			continue
		var path := dir.path_join(fn)
		var info := _read_info(path)
		if info.is_empty():
			info = {"name": fn.get_basename(), "date": "", "duration": -1.0, "created": 0}
		info["path"] = path
		out.append(info)
	out.sort_custom(func(a, b) -> bool:
		return float(a.get("created", 0)) > float(b.get("created", 0)))
	return out


func _read_replay(path: String) -> Dictionary:
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		print(TAG, "cannot open ", path, " (error ", FileAccess.get_open_error(), ")")
		return {}
	var d: Variant = f.get_var(false)   # never decode objects from a file
	f.close()
	if not (d is Dictionary):
		print(TAG, "not a replay file: ", path)
		return {}
	var dd: Dictionary = d
	var fr: Variant = dd.get("frames")
	if int(dd.get("format", 0)) != SAVE_FORMAT or not (fr is Array) or (fr as Array).size() < 2:
		print(TAG, "unsupported replay file (format ", dd.get("format", "?"), "): ", path)
		return {}
	return dd


func _rename(path: String, title: String) -> void:
	title = title.strip_edges()
	if title == "" or not FileAccess.file_exists(path):
		return
	var info := _read_info(path)
	if String(info.get("name", "")) == title:
		return
	info["name"] = title
	info.erase("path")
	if not info.has("file"):
		info["file"] = path.get_file()
	if _write_info(path, info):
		print(TAG, "renamed ", path.get_file(), " -> ", title)


func _delete_replay(path: String) -> void:
	DirAccess.remove_absolute(path)
	var ip := _info_path(path)
	if FileAccess.file_exists(ip):
		DirAccess.remove_absolute(ip)
	print(TAG, "deleted ", path.get_file())


func _load_events(src: Variant) -> Array:
	var out: Array = []
	if not (src is Array):
		return out
	for ev in src:
		if not (ev is Dictionary):
			continue
		var e: Dictionary = ev
		if String(e.get("kind", "")) == "snd":
			var sp := String(e.get("stream_path", ""))
			if sp == "" or not ResourceLoader.exists(sp):
				continue
			var st := load(sp) as AudioStream
			if st == null:
				continue
			e["stream"] = st
		out.append(e)
	return out


func _play_loaded(d: Dictionary, title: String) -> void:
	if _state == S.REPLAY:
		return
	if _local_player() == null:
		_notify("Load into the game first", true)
		return
	if _state == S.RECORDING:
		_state = S.IDLE
		print(TAG, "recording stopped to play a saved replay (the recording is kept)")
	# Park the live recording; it comes back when the saved replay ends.
	_stash = {"frames": _frames, "events": _events, "meta": _meta, "held_items": _held_items,
		"held_last": _held_last, "held_meta": _held_meta, "wmeta": _wmeta, "player": _rec_player_id}
	_frames = d["frames"]
	_events = _load_events(d.get("events"))
	var m: Variant = d.get("meta")
	_meta = m if m is Dictionary else {}
	var hm: Variant = d.get("held")
	_held_meta = hm if hm is Dictionary else {}
	var wm: Variant = d.get("wmeta")
	_wmeta = wm if wm is Dictionary else {}
	_held_items = {}
	_held_last = {}
	_rec_player_id = int(d.get("player", 0))
	_loaded = true
	_loaded_name = title
	var rec_map := String(d.get("map", ""))
	var here := _map_name()
	if rec_map != "" and here != "" and rec_map != here:
		print(TAG, "note: replay recorded on ", rec_map, ", current map is ", here)
	var gv := String(d.get("game_version", ""))
	var gnow := String(ProjectSettings.get_setting("application/config/version", ""))
	if gv != "" and gv.get_slice(".", 0) + "." + gv.get_slice(".", 1) \
			!= gnow.get_slice(".", 0) + "." + gnow.get_slice(".", 1):
		_notify("Recorded on HOOD %s. The city may have changed since." % gv, true)
	print(TAG, "playing saved replay '", title, "' (mod ", d.get("mod_version", "?"), ", ",
		(d["frames"] as Array).size(), " frames)")
	_start_replay()
	if _state != S.REPLAY:
		_unstash()


func _unstash() -> void:
	_loaded = false
	_loaded_name = ""
	if _stash.is_empty():
		return
	_frames = _stash["frames"]
	_events = _stash["events"]
	_meta = _stash["meta"]
	_held_items = _stash["held_items"]
	_held_last = _stash["held_last"]
	_held_meta = _stash["held_meta"]
	_wmeta = _stash["wmeta"]
	_rec_player_id = _stash["player"]
	_stash = {}


# ------------------------------------------------------------------ pause menu + replay browser

func _pause_window() -> Control:
	if _pause_win_id != 0 and is_instance_id_valid(_pause_win_id):
		var w := instance_from_id(_pause_win_id) as Control
		if w != null and w.is_inside_tree():
			return w
	_pause_win_id = 0
	var ui := get_node_or_null(^"/root/UIManager")
	if ui == null or not ui.has_method("find_window"):
		return null
	var w2 := ui.call("find_window", &"pause") as Control
	if w2 == null:
		return null
	_pause_win_id = w2.get_instance_id()
	return w2


func _pause_menu_poll(delta: float) -> void:
	if _browser_open():
		var pwb := _pause_window()
		if pwb == null or pwb.get("is_open") != true:
			_close_browser(false)   # the menu went away underneath (left the session...)
		return
	_pause_poll -= delta
	if _pause_poll > 0.0:
		return
	_pause_poll = 0.25
	var pw := _pause_window()
	if pw == null:
		return
	if _tile_ok(_pause_tile, pw) and _tile_ok(_pause_tile2, pw):
		# keep the tiles the same size as the game's own (the menu resizes them on open)
		if _pause_ref != null and is_instance_valid(_pause_ref):
			_pause_tile.custom_minimum_size = _pause_ref.custom_minimum_size
			_pause_tile2.custom_minimum_size = _pause_ref.custom_minimum_size
			_fit_pause_list(pw)
		return
	if not _pause_failed:
		_inject_pause_tiles(pw)


func _fit_pause_list(pw: Control) -> void:
	# 0.15+: the menu is one column. It shares the height between its own rows only, and links
	# only those for the keyboard and pad: do both again with ours in it.
	var list := _pause_ref.get_parent()
	if not (list is VBoxContainer):
		return
	var rows: Array = []
	for c in list.get_children():
		if c is Button and (c as Button).visible and not c.is_queued_for_deletion():
			rows.append(c)
	if pw.has_method("_room_for_rows"):
		var gap := (list as VBoxContainer).get_theme_constant("separation")
		var h := floorf((float(pw.call("_room_for_rows")) - gap * (rows.size() - 1)) / maxi(rows.size(), 1))
		h = clampf(h, 28.0, 46.0)
		for c in rows:
			if not is_equal_approx((c as Control).custom_minimum_size.y, h):
				(c as Control).custom_minimum_size.y = h
	for i in rows.size():
		var c := rows[i] as Control
		c.focus_neighbor_top = c.get_path_to(rows[maxi(i - 1, 0)])
		c.focus_neighbor_bottom = c.get_path_to(rows[mini(i + 1, rows.size() - 1)])
		c.focus_previous = c.get_path_to(rows[posmod(i - 1, rows.size())])
		c.focus_next = c.get_path_to(rows[(i + 1) % rows.size()])


func _tile_ok(t: Control, pw: Control) -> bool:
	return t != null and is_instance_valid(t) and t.is_inside_tree() and pw.is_ancestor_of(t)


func _inject_pause_tiles(pw: Control) -> void:
	for t in [_pause_tile, _pause_tile2]:
		if t != null and is_instance_valid(t):
			t.queue_free()
	var ref := pw.find_child("ResumeButton", true, false) as Control
	var grid: Node = ref.get_parent() if ref != null else null
	var ok := ref != null and (grid is GridContainer or grid is VBoxContainer)
	_pause_ref = ref if ok else null
	_pause_tile = _new_pause_tile(pw, ref, grid, ok, "Replays", &"clip", "ReplaysButton",
		"Saved replays (Replay mod)", _open_browser, 0)
	_pause_tile2 = _new_pause_tile(pw, ref, grid, ok, "Replay Settings", &"gear", "ReplaySettingsButton",
		"Replay mod settings and key bindings", _open_settings, 1)
	if _pause_tile == null or _pause_tile2 == null:
		_pause_failed = true
		print(TAG, "could not add a Replays button to the pause menu (", _kn("save"), " still saves)")
		return
	print(TAG, "Replays and Replay Settings buttons added to the pause menu",
		"" if ok else " (plain buttons: menu layout not recognised)")


func _new_pause_tile(pw: Control, ref: Control, grid: Node, ok: bool, caption: String,
		glyph: StringName, node_name: String, tip: String, cb: Callable, slot: int) -> Button:
	var tile: Button = null
	if ok:
		# Same tile class as the game's buttons (HubTile), set up like its own rows.
		var scr := ref.get_script() as Script
		if scr != null and scr.can_instantiate():
			var t: Variant = scr.new()
			if t is Button:
				tile = t
				if "icon_only" in tile:
					tile.set("icon_only", true)
				if "caption" in tile:
					tile.set("caption", caption)
				if "glyph" in tile:
					tile.set("glyph", glyph)
			elif t is Node:
				(t as Node).free()
		if tile == null:
			tile = Button.new()
			tile.text = caption
		tile.custom_minimum_size = ref.custom_minimum_size
		grid.add_child(tile)
		if grid is VBoxContainer:
			# 0.15+: a list. After Save Game, and the row under the mouse takes the focus.
			var after := pw.find_child("SaveButton", true, false)
			if after != null and after.get_parent() == grid:
				grid.move_child(tile, after.get_index() + 1 + slot)
			tile.mouse_entered.connect(tile.grab_focus)
	else:
		# Menu layout not recognised: plain buttons in the menu's corner (the window root
		# is hidden while the menu is closed, so they only show with the menu).
		tile = Button.new()
		tile.text = caption.to_upper()
		tile.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		tile.offset_left = -250
		tile.offset_right = -30
		tile.offset_top = -70 - slot * 50
		tile.offset_bottom = -30 - slot * 50
		pw.add_child(tile)
	tile.name = node_name
	tile.tooltip_text = tip
	tile.pressed.connect(cb)
	return tile


func _browser_open() -> bool:
	return _br_layer != null and is_instance_valid(_br_layer)


func _game_theme() -> Theme:
	for c in ProjectSettings.get_global_class_list():
		if String((c as Dictionary).get("class", "")) == "UITheme":
			var s := load(String((c as Dictionary).get("path", ""))) as Script
			if _script_has(s, "get_theme"):
				var t: Variant = s.call("get_theme")
				if t is Theme:
					return t
	return null


func _open_browser() -> void:
	_open_page("list")


func _open_settings() -> void:
	_open_page("settings")


func _open_page(page: String) -> void:
	if _state == S.REPLAY:
		return
	if _browser_open():
		_close_browser(false)
	_br_pause = null
	var pw := _pause_window()
	if pw != null:
		var panel: Variant = pw.get("_panel")
		if panel is Control and is_instance_valid(panel):
			_br_pause = panel
			(panel as Control).visible = false   # same as the game's own Settings sub-page
	if page == "settings":
		_build_settings()
	else:
		_build_browser()
		_refresh_browser()


func _close_browser(back_to_menu: bool) -> void:
	if _br_layer != null and is_instance_valid(_br_layer):
		_br_layer.queue_free()
	_br_layer = null
	_br_list = null
	_br_status = null
	_rebind_id = ""
	_key_btns.clear()
	_br_head = null
	if _br_pause != null and is_instance_valid(_br_pause):
		_br_pause.visible = true
	_br_pause = null
	if back_to_menu:
		var pw := _pause_window()
		if pw != null and pw.get("is_open") == true and pw.has_method("_on_settings_closed"):
			pw.call("_on_settings_closed")   # the game's "sub-page closed" path: re-animates the menu


func _br_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 34)
	b.pressed.connect(cb)
	return b


func _br_label(text: String, size: int, alpha: float = 1.0) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override(&"font_size", size)
	l.modulate = Color(1, 1, 1, alpha)
	return l


func _build_frame(title: String, min_size: Vector2) -> VBoxContainer:
	_br_layer = CanvasLayer.new()
	_br_layer.name = "ReplayBrowser"
	_br_layer.layer = 110
	_br_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_br_layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	var th := _game_theme()
	if th != null:
		dim.theme = th
	_br_layer.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = min_size
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.07, 0.07, 0.97)
	sb.border_color = Color(0.95, 0.95, 0.95, 0.3)
	sb.set_border_width_all(1)
	sb.set_content_margin_all(20)
	panel.add_theme_stylebox_override(&"panel", sb)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 10)
	panel.add_child(box)

	var head := HBoxContainer.new()
	head.add_child(_br_label(title, 24))
	head.add_child(_br_label("   beta " + VERSION, 13, 0.5))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	head.add_child(_br_button("  CLOSE  ", func() -> void: _close_browser(true)))
	box.add_child(head)
	_br_head = head
	return box



func _br_head_button(text: String, cb: Callable) -> void:
	# A button in the window's title row, left of CLOSE.
	var b := _br_button(text, cb)
	_br_head.add_child(b)
	_br_head.move_child(b, _br_head.get_child_count() - 2)


func _build_browser() -> void:
	var box := _build_frame("REPLAYS", Vector2(860, 560))
	_br_head_button("  SETTINGS  ", _open_settings)

	var tools := HBoxContainer.new()
	tools.add_theme_constant_override(&"separation", 8)
	var save_name := LineEdit.new()
	save_name.placeholder_text = "Name for the current recording (optional)"
	save_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(save_name)
	tools.add_child(_br_button("  SAVE CURRENT RECORDING  ", func() -> void:
		_save_current(save_name.text.strip_edges())
		save_name.text = ""))
	tools.add_child(_br_button("  OPEN FOLDER  ", func() -> void:
		OS.shell_open(ProjectSettings.globalize_path(_replays_dir()))))
	box.add_child(tools)

	_br_status = _br_label("", 14, 0.8)
	box.add_child(_br_status)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override(&"separation", 8)
	var c1 := _br_label("NAME  (click to rename)", 12, 0.55)
	c1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(c1)
	var c2 := _br_label("DATE", 12, 0.55)
	c2.custom_minimum_size = Vector2(150, 0)
	cols.add_child(c2)
	var c3 := _br_label("LENGTH", 12, 0.55)
	c3.custom_minimum_size = Vector2(70, 0)
	cols.add_child(c3)
	var c4 := Control.new()
	c4.custom_minimum_size = Vector2(200, 0)
	cols.add_child(c4)
	box.add_child(cols)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_br_list = VBoxContainer.new()
	_br_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_br_list.add_theme_constant_override(&"separation", 6)
	scroll.add_child(_br_list)

	var foot := _br_label("Folder: " + ProjectSettings.globalize_path(_replays_dir()) +
		"\nEsc / Close: back to the menu.  %s in game saves the current recording." % _kn("save"), 12, 0.5)
	foot.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(foot)


func _br_section(text: String) -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override(&"separation", 2)
	var sep := HSeparator.new()
	sep.modulate = Color(1, 1, 1, 0.35)
	v.add_child(sep)
	v.add_child(_br_label(text, 17, 0.95))
	return v


func _build_settings() -> void:
	var outer := _build_frame("REPLAY SETTINGS", Vector2(940, 640))
	_br_head_button("  SAVED REPLAYS  ", _open_browser)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 10)
	scroll.add_child(box)

	box.add_child(_br_section("RECORDING"))
	var lim := HBoxContainer.new()
	lim.add_theme_constant_override(&"separation", 8)
	lim.add_child(_br_label("Stop recording automatically after", 14, 0.8))
	lim.add_child(_br_button("  -  ", func() -> void: _set_max_rec(_max_rec - MAX_REC_STEP)))
	_rec_val = _br_label(_fmt_time(_max_rec), 16)
	_rec_val.custom_minimum_size = Vector2(56, 0)
	_rec_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lim.add_child(_rec_val)
	lim.add_child(_br_button("  +  ", func() -> void: _set_max_rec(_max_rec + MAX_REC_STEP)))
	lim.add_child(_br_label("(min:sec, 1 minute steps)", 12, 0.5))
	box.add_child(lim)

	box.add_child(_br_section("VHS FILTER"))
	var fx := HBoxContainer.new()
	fx.add_theme_constant_override(&"separation", 8)
	_vhs_btn = _br_button("", func() -> void: _set_vhs_mode((_vhs_mode + 1) % 3))
	fx.add_child(_vhs_btn)
	fx.add_child(_br_label("Click to change. Strength (100% = default look, 0% = off):", 12, 0.5))
	box.add_child(fx)
	for row in [["shake", "Screen shake / jitter"], ["smear", "RGB colour smear"], ["noise", "Grain / static"], ["scan", "Scanlines"]]:
		var k: String = row[0]
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override(&"separation", 8)
		var nm := _br_label(row[1], 14)
		nm.custom_minimum_size = Vector2(190, 0)
		hb.add_child(nm)
		var sl := HSlider.new()
		sl.min_value = 0.0
		sl.max_value = 2.0
		sl.step = 0.05
		sl.value = _vhs_amt[k]
		sl.custom_minimum_size = Vector2(260, 24)
		sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(sl)
		var vl := _br_label("%d%%" % roundi(_vhs_amt[k] * 100.0), 14)
		vl.custom_minimum_size = Vector2(56, 0)
		_vhs_vals[k] = vl
		_vhs_sliders[k] = sl
		sl.value_changed.connect(func(v: float) -> void: _set_vhs_amt(k, v))
		hb.add_child(vl)
		box.add_child(hb)
	var vr := HBoxContainer.new()
	vr.add_child(_br_button("  RESET VHS LOOK  ", func() -> void:
		for k2 in _vhs_sliders:
			if is_instance_valid(_vhs_sliders[k2]):
				_vhs_sliders[k2].value = 1.0))
	box.add_child(vr)

	box.add_child(_br_section("PLAYBACK ICON"))
	var pb := HBoxContainer.new()
	pb.add_theme_constant_override(&"separation", 8)
	_play_btn = _br_button("", func() -> void: _set_play_badge(not _play_badge))
	pb.add_child(_play_btn)
	pb.add_child(_br_label("Play / pause badge in the top right during a replay", 12, 0.5))
	box.add_child(pb)

	box.add_child(_br_section("KEY BINDINGS"))
	var hint := _br_label("Click a key, then press the new key or a combination such as Ctrl+F6 "
		+ "(useful when another mod uses the same key). Esc cancels, x unbinds. Gun camera keys "
		+ "and in-replay keys can share keys, because the gun camera is off during a replay.", 12, 0.6)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)
	_key_btns.clear()
	for g in KEY_GROUPS:
		box.add_child(_br_label(g[1], 13, 0.75))
		var kg := GridContainer.new()
		kg.columns = 6
		kg.add_theme_constant_override(&"h_separation", 8)
		kg.add_theme_constant_override(&"v_separation", 4)
		for a in KEY_ACTIONS:
			if a[3] != g[0]:
				continue
			var aid: String = a[0]
			var kl := _br_label(a[1], 13, 0.85)
			kl.custom_minimum_size = Vector2(170, 0)
			kg.add_child(kl)
			var kb := _br_button("", func() -> void: _begin_rebind(aid))
			kb.custom_minimum_size = Vector2(150, 30)
			_key_btns[aid] = kb
			kg.add_child(kb)
			var kx := _br_button(" x ", func() -> void: _unbind_key(aid))
			kx.tooltip_text = "Unbind"
			kx.custom_minimum_size = Vector2(34, 30)
			kg.add_child(kx)
		box.add_child(kg)
	if get_node_or_null(^"/root/GunCam") == null:
		box.add_child(_br_label("(The gun camera mod isn't loaded; its keys are kept for when it is.)", 12, 0.5))
	var kr := HBoxContainer.new()
	kr.add_theme_constant_override(&"separation", 8)
	kr.add_child(_br_button("  RESET KEYS TO DEFAULT  ", func() -> void: _reset_keys()))
	var fixed := _br_label("Fixed: Esc, free camera W A S D Q E, and Shift/Ctrl + arrows or PgUp/PgDn (camera adjust).", 12, 0.5)
	fixed.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	fixed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	kr.add_child(fixed)
	box.add_child(kr)

	_br_status = _br_label("Settings are saved as you change them (" + ProjectSettings.globalize_path(CFG_PATH) + ").", 14, 0.8)
	_br_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer.add_child(_br_status)
	_sync_key_buttons()
	_sync_setting_buttons()


func _status_text() -> String:
	if _frames.size() < 2 or _loaded:
		return "Current recording: none (press %s in game to record)" % _kn("record")
	return "Current recording: %.1f s%s" % [_duration(), "  (still recording)" if _state == S.RECORDING else ""]


func _refresh_browser() -> void:
	if _br_list == null or not is_instance_valid(_br_list):
		return
	for c in _br_list.get_children():
		_br_list.remove_child(c)
		c.queue_free()
	var items := _list_replays()
	if items.is_empty():
		_br_list.add_child(_br_label("No saved replays yet. Press %s to record; it is saved here automatically when you stop." % _kn("record"), 14, 0.6))
	for info in items:
		_br_list.add_child(_br_row(info))
	if _br_status != null and is_instance_valid(_br_status):
		_br_status.text = _status_text()


func _br_row(info: Dictionary) -> Control:
	var path := String(info.get("path", ""))
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	row.tooltip_text = "%s\nmap: %s   mod %s   game %s" % [path.get_file(), info.get("map", "?"),
		info.get("mod_version", "?"), info.get("game_version", "?")]
	var name_edit := LineEdit.new()
	name_edit.text = String(info.get("name", path.get_file().get_basename()))
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.text_submitted.connect(func(t: String) -> void:
		_rename(path, t)
		name_edit.release_focus())
	name_edit.focus_exited.connect(func() -> void:
		if is_instance_valid(name_edit):
			_rename(path, name_edit.text))
	row.add_child(name_edit)
	var date := _br_label(String(info.get("date", "")).substr(0, 16), 14)
	date.custom_minimum_size = Vector2(150, 0)
	row.add_child(date)
	var dv := float(info.get("duration", -1.0))
	var dur := _br_label(("%.1f s" % dv) if dv >= 0.0 else "?", 14)
	dur.custom_minimum_size = Vector2(70, 0)
	row.add_child(dur)
	row.add_child(_br_button("  PLAY  ", func() -> void: _browser_play(path, name_edit.text)))
	var del_btn := Button.new()
	del_btn.text = "  DELETE  "
	del_btn.custom_minimum_size = Vector2(110, 34)
	del_btn.pressed.connect(func() -> void:
		if del_btn.get_meta(&"armed", false):
			_delete_replay(path)
			_refresh_browser()
			return
		del_btn.set_meta(&"armed", true)
		del_btn.text = "  CONFIRM?  "
		get_tree().create_timer(3.0).timeout.connect(func() -> void:
			if is_instance_valid(del_btn):
				del_btn.set_meta(&"armed", false)
				del_btn.text = "  DELETE  "))
	row.add_child(del_btn)
	return row


func _browser_play(path: String, title: String) -> void:
	if _saving:
		_notify("Wait for the save to finish", true)
		return
	var d := _read_replay(path)
	if d.is_empty():
		_notify("Could not load " + path.get_file(), true)
		return
	if title.strip_edges() == "":
		title = String(d.get("name", path.get_file().get_basename()))
	_close_browser(false)
	var pw := _pause_window()
	if pw != null and pw.get("is_open") == true and pw.has_method("close"):
		pw.call("close")
	# Let the menu finish closing (it unpauses and re-captures the mouse) before the
	# replay pauses the game.
	var ui := get_node_or_null(^"/root/UIManager")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1500:
		await get_tree().process_frame
		var st: Variant = ui.get("open_stack") if ui != null else null
		if not (st is Array) or (st as Array).is_empty():
			break
	await get_tree().process_frame
	_play_loaded(d, title)

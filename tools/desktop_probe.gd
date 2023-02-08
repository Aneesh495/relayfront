extends SceneTree

const GAME := preload("res://main.tscn")
var game
var forced_move := false
var finished := false
var deadline := 0
var destination := ""
var mode := ""
var endpoint := ""
var contested := 0
var sent := 0
var peak_error := 0.0

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--probe="):
			mode = arg.substr(8)
		elif arg.begins_with("--endpoint="):
			endpoint = arg.substr(11)
		elif arg.begins_with("--receipt="):
			destination = arg.substr(10)
	begin.call_deferred()

func begin() -> void:
	game = GAME.instantiate()
	root.add_child(game)
	game.sound_off = true
	deadline = Time.get_ticks_msec() + 30000
	if mode == "gear":
		var checksums := {}
		var transforms := {}
		for id in 6:
			game.view.set_gear(id)
			game.view.synthesize_sound(1, id)
			var hasher := HashingContext.new()
			hasher.start(HashingContext.HASH_SHA256)
			hasher.update(game.view.audio_samples["1/%d" % id].data)
			checksums[hasher.finish().hex_encode()] = true
			game.view.animate_gear(id)
			game.view._process(0.06)
			game.view._process(0.06)
			transforms[str(game.view.prop.transform)] = true
		print("GEAR_CUES ", JSON.stringify({"audio": checksums.size(), "animation": transforms.size()}))
		quit(0 if checksums.size() == 6 and transforms.size() == 6 else 1)
		return
	if mode == "replay":
		game.open_replay(endpoint)
		if not game.replaying:
			quit(1)
			return
		game.replay_paused = true
		game.seek_replay(game.replay_frames.size() - 1)
		print("VIEWER ", JSON.stringify({"frames": game.replay_frames.size(), "visible": game.hud.visible,
			"replay": game.replaying, "state": game.state, "score": game.score.text, "mode": game.vitals.text}))
		quit(0 if game.state == 2 else 1)
		return
	game.address.text = endpoint
	game.lobby_code.text = "lab"
	game.join_remote("P")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func set_move(value: bool) -> void:
	if value == forced_move:
		return
	var input := InputEventKey.new()
	input.physical_keycode = KEY_W
	input.pressed = value
	Input.parse_input_event(input)
	forced_move = value

func _process(_delta: float) -> bool:
	if mode != "net" or not is_instance_valid(game) or finished:
		return false
	if Time.get_ticks_msec() >= deadline:
		print("PROBE_TIMEOUT")
		quit(1)
		return true
	if game.player_id < 0:
		return false
	if game.state == 1:
		var gap: Vector3 = game.view.objective - game.base_position
		game.yaw = rad_to_deg(atan2(gap.x, -gap.z))
		set_move(gap.length() > 0.55)
		peak_error = maxf(peak_error, game.base_position.distance_to(game.predicted))
		if game.objective_label.text == "CONTESTED":
			contested += 1
	if game.state == 2:
		set_move(false)
		finished = true
		complete.call_deferred()
	return false

func complete() -> void:
	var receipt := {
		"slot": game.player_id,
		"receipt": game.receipt_text.text,
		"visible": game.receipt.visible,
		"tick": game.last_tick,
		"sent": game.sequence,
		"contested_frames": contested,
		"peak_visual_offset_m": snappedf(peak_error, .001),
	}
	if not destination.is_empty():
		var file := FileAccess.open(destination, FileAccess.WRITE)
		file.store_string(JSON.stringify(receipt, "\t"))
	print("GODOT_PROBE ", JSON.stringify(receipt))
	quit(0 if game.receipt.visible else 1)

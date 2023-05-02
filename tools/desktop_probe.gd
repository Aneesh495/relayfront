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
var profile_directory := ""
var campaign_step := 0
var frame_started_us := 0
var frame_ms: Array[float] = []
var correction_m: Array[float] = []
var hard_corrections := 0

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--probe="):
			mode = arg.substr(8)
		elif arg.begins_with("--endpoint="):
			endpoint = arg.substr(11)
		elif arg.begins_with("--receipt="):
			destination = arg.substr(10)
		elif arg.begins_with("--profile-directory="):
			profile_directory = arg.substr(20)
	begin.call_deferred()

func begin() -> void:
	game = GAME.instantiate()
	if mode == "campaign":
		if not DirAccess.dir_exists_absolute(profile_directory):
			print("CAMPAIGN requires an existing scratch profile")
			game.free()
			quit(1)
			return
		game.profile_directory = profile_directory
	root.add_child(game)
	game.sound_off = true
	deadline = Time.get_ticks_msec() + 30000
	if mode == "campaign":
		if game.campaign.size() != 10 or game.unlocked != 0:
			quit(1)
			return
		game.start_mission()
		return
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
	game.position_correction.connect(record_correction)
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

func record_correction(meters: float, snapped: bool) -> void:
	if game.state == 1:
		correction_m.append(meters)
		hard_corrections += int(snapped)

func steer_to_pad() -> void:
	var gap: Vector3 = game.view.objective - game.base_position
	game.yaw = rad_to_deg(atan2(gap.x, -gap.z))
	set_move(gap.length() > 0.55)

func campaign_frame() -> void:
	if game.player_id < 0:
		return
	if campaign_step == 0 and game.state == 1:
		steer_to_pad()
	elif campaign_step == 0 and game.state == 2:
		set_move(false)
		if game.mission_index != 0 or game.saved_mission() != 1 or not game.next_button.visible:
			print("CAMPAIGN did not save the drill win")
			quit(1)
			return
		campaign_step = 1
		game.next_button.pressed.emit()
	elif campaign_step == 1 and game.state == 1:
		finished = true
		if game.mission_index != 1 or not game.hud.visible:
			quit(1)
			return
		game.leave_round()
		game.queue_free()
		check_reloaded_campaign.call_deferred()

func check_reloaded_campaign() -> void:
	await process_frame
	game = GAME.instantiate()
	game.profile_directory = profile_directory
	root.add_child(game)
	var unlocked: bool = game.unlocked == 1 and not game.mission_choice.is_item_disabled(1) and game.mission_choice.is_item_disabled(2)
	print("CAMPAIGN ", JSON.stringify({"mission_one_won": true, "mission_two_started": true,
		"reload_unlocked_two": unlocked, "authored_missions": game.campaign.size()}))
	quit(0 if unlocked else 1)

func _process(_delta: float) -> bool:
	if mode not in ["net", "campaign"] or not is_instance_valid(game) or finished:
		return false
	if Time.get_ticks_msec() >= deadline:
		print("PROBE_TIMEOUT")
		quit(1)
		return true
	if mode == "campaign":
		campaign_frame()
		return false
	if game.player_id < 0:
		return false
	if game.state == 1:
		var now := Time.get_ticks_usec()
		if frame_started_us > 0:
			frame_ms.append((now - frame_started_us) / 1000.0)
		frame_started_us = now
		steer_to_pad()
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
		"window": [root.size.x, root.size.y],
		"display": DisplayServer.get_name(),
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"processor": OS.get_processor_name(),
		"frame_ms": frame_ms,
		"correction_m": correction_m,
		"hard_corrections": hard_corrections,
	}
	if not destination.is_empty():
		var file := FileAccess.open(destination, FileAccess.WRITE)
		file.store_string(JSON.stringify(receipt, "\t"))
	print("GODOT_PROBE ", JSON.stringify({"slot": game.player_id, "tick": game.last_tick,
		"frames": frame_ms.size(), "corrections": correction_m.size()}))
	quit(0 if game.receipt.visible else 1)

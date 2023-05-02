extends Node3D

signal position_correction(meters: float, snapped: bool)

const View = preload("res://arena_view.gd")
const INK := Color("#e8f1f4")
const SUB := Color("#a8bac7")
const AMBER := Color("#ffc179")
const MAPS := ["switchyard", "spillway", "siltworks", "glasshouse", "coldvault", "nightgrid"]
const MAP_NAMES := ["Switchyard", "Spillway", "Siltworks", "Glasshouse", "Cold Vault", "Night Grid"]
const MODES := ["drill", "control", "capture", "free"]
const MODE_NAMES := ["Relay drill", "Team control", "Capture and return", "Free-for-all"]
const ERRORS := {
	"code": "The lobby code was declined.",
	"version": "Update Relayfront or install the server's arena revision.",
	"full": "The lobby is full.",
	"ended": "The round has ended. You can still spectate.",
}

var view: ArenaView
var menu: Control
var menu_box: VBoxContainer
var hud: Control
var score: Label
var objective_label: Label
var vitals: Label
var equipment: Label
var feedback: Label
var help: Label
var crosshair: Label
var receipt: PanelContainer
var receipt_text: Label
var next_button: Button
var replay_slider: HSlider
var dialog: FileDialog
var address: LineEdit
var lobby_code: LineEdit
var map_choice: OptionButton
var mode_choice: OptionButton
var mission_choice: OptionButton
var hint: Label

var udp: PacketPeerUDP
var child_pid := -1
var host := "127.0.0.1"
var port := 28711
var code := "relay"
var nonce := ""
var role := "P"
var joining := false
var local_round := false
var mission_index := -1
var last_packet_ms := 0
var last_hello_ms := 0
var last_tick := -1
var last_event := 0
var player_id := -1
var sequence := 0
var yaw := 0.0
var pitch := 0.0
var aiming := false
var reduced := false
var high_contrast := false
var sound_off := false
var selected_gear := -1
var health := 100
var state := -1
var move_command := Vector2.ZERO
var predicted := Vector3.ZERO
var base_position := Vector3.ZERO
var velocity := Vector3.ZERO
var pending: Array = []
var poses: Dictionary = {}
var barriers: Array[MeshInstance3D] = []
var projectiles: Array[MeshInstance3D] = []
var campaign: Array = []
var profile_directory := "user://"
var unlocked := 0
var replay_frames: PackedStringArray
var replay_index := 0
var replaying := false
var replay_paused := false
var replay_clock := 0.0
var message_until := 0
var smoke := false
var smoke_done := false
var capture_path := ""
var match_capture_path := ""

func _ready() -> void:
	get_window().min_size = Vector2i(820, 560)
	view = View.new()
	add_child(view)
	view.load_map("switchyard")
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://content/campaign.json"))
	if manifest is Array:
		campaign = manifest
	if not campaign.is_empty():
		unlocked = clampi(saved_mission(), 0, campaign.size() - 1)
	build_interface()
	for arg in OS.get_cmdline_user_args():
		if arg == "--smoke":
			smoke = true
		elif arg.begins_with("--capture="):
			capture_path = arg.substr(10)
		elif arg.begins_with("--capture-match="):
			match_capture_path = arg.substr(16)
	if not capture_path.is_empty():
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(capture_path)
		if not smoke:
			get_tree().quit()
	if smoke:
		start_local("switchyard", "drill", 0, 1, 18, 0, -1)

func flat_style(color: Color, border := Color.TRANSPARENT, padding := 14) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(5)
	style.content_margin_left = padding
	style.content_margin_right = padding
	style.content_margin_top = padding * 0.56
	style.content_margin_bottom = padding * 0.56
	return style

func label(value: String, size: int, color := INK) -> Label:
	var node := Label.new()
	node.text = value
	node.add_theme_font_size_override("font_size", size)
	node.add_theme_color_override("font_color", color)
	node.add_theme_color_override("font_outline_color", Color("#112029"))
	return node

func button(value: String, callback: Callable, accent := false) -> Button:
	var node := Button.new()
	node.text = value
	node.custom_minimum_size.y = 43
	node.focus_mode = Control.FOCUS_ALL
	node.add_theme_font_size_override("font_size", 17)
	if accent:
		node.add_theme_stylebox_override("normal", flat_style(Color("#ffc179"), Color("#ffc179")))
		node.add_theme_stylebox_override("hover", flat_style(Color("#ffdaa8"), Color("#fff0d9")))
		node.add_theme_stylebox_override("pressed", flat_style(Color("#dc9d58")))
		for variant in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			node.add_theme_color_override(variant, Color("#10202a"))
	node.pressed.connect(callback)
	return node

func section(value: String) -> Label:
	var node := label(value, 15, AMBER)
	node.modulate.a = 0.94
	return node

func toggle(value: String, callback: Callable) -> CheckButton:
	var node := CheckButton.new()
	node.text = value
	node.toggled.connect(callback)
	return node

func dropdown(values: Array) -> OptionButton:
	var node := OptionButton.new()
	node.custom_minimum_size.y = 37
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for value in values:
		node.add_item(value)
	return node

func padding_group(parent: Control, amount: int) -> VBoxContainer:
	var margins := MarginContainer.new()
	parent.add_child(margins)
	margins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margins.add_theme_constant_override("margin_" + side, amount)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 9)
	margins.add_child(stack)
	return stack

func build_interface() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var theme := Theme.new()
	theme.default_font_size = 17
	for name in ["Button", "OptionButton"]:
		theme.set_stylebox("normal", name, flat_style(Color("#1c2b37"), Color("#3a5363")))
		theme.set_stylebox("hover", name, flat_style(Color("#304351"), Color("#7294a5")))
		theme.set_stylebox("pressed", name, flat_style(Color("#40596a"), Color("#abc5d0")))
		theme.set_stylebox("focus", name, flat_style(Color.TRANSPARENT, AMBER))
	var panel_theme := flat_style(Color("#101c26f7"), Color("#37505e"))
	theme.set_stylebox("panel", "PanelContainer", panel_theme)
	theme.set_stylebox("normal", "LineEdit", flat_style(Color("#1a2934"), Color("#456374")))
	theme.set_color("font_color", "Label", INK)
	menu = Control.new()
	menu.theme = theme
	canvas.add_child(menu)
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color("#0b161e48")
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var edge := PanelContainer.new()
	menu.add_child(edge)
	edge.position = Vector2(42, 31)
	edge.custom_minimum_size = Vector2(495, 0)
	edge.add_theme_stylebox_override("panel", flat_style(Color("#111d26f5"), Color("#3a505b"), 22))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(440, 765)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	edge.add_child(scroll)
	menu_box = VBoxContainer.new()
	menu_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	menu_box.add_theme_constant_override("separation", 8)
	scroll.add_child(menu_box)
	menu_box.add_child(label("RELAYFRONT", 49))
	menu_box.add_child(label("Industrial arena drills and private matches", 18, SUB))
	menu_box.add_child(HSeparator.new())
	menu_box.add_child(section("LOCAL MATCH"))
	var choices := HBoxContainer.new()
	menu_box.add_child(choices)
	map_choice = dropdown(MAP_NAMES)
	map_choice.item_selected.connect(func(index: int): view.load_map(MAPS[index]))
	mode_choice = dropdown(MODE_NAMES)
	choices.add_child(map_choice)
	choices.add_child(mode_choice)
	var launch := button("Deploy locally", start_skirmish, true)
	menu_box.add_child(launch)
	menu_box.add_child(section("CAMPAIGN"))
	var names: Array = []
	for index in campaign.size():
		names.append("%02d  %s" % [index + 1, campaign[index][0]])
	mission_choice = dropdown(names)
	mission_choice.item_selected.connect(mission_note)
	menu_box.add_child(mission_choice)
	menu_box.add_child(button("Start mission", start_mission))
	menu_box.add_child(section("PRIVATE LOBBY"))
	address = LineEdit.new()
	address.text = "127.0.0.1:28711"
	address.placeholder_text = "IPv4 address:port"
	address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lobby_code = LineEdit.new()
	lobby_code.text = "relay"
	lobby_code.placeholder_text = "Lobby code"
	lobby_code.custom_minimum_size.x = 115
	var connection := HBoxContainer.new()
	menu_box.add_child(connection)
	connection.add_child(address)
	connection.add_child(lobby_code)
	var lobby_actions := HBoxContainer.new()
	menu_box.add_child(lobby_actions)
	for item in [button("Join", func(): join_remote("P")), button("Spectate", func(): join_remote("O")),
		button("Open replay", func(): dialog.popup_centered_ratio(0.66))]:
		item.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lobby_actions.add_child(item)
	menu_box.add_child(section("DISPLAY AND AUDIO"))
	var settings := HFlowContainer.new()
	menu_box.add_child(settings)
	settings.add_child(toggle("Reduced motion", func(on: bool): reduced = on))
	settings.add_child(toggle("High contrast", func(on: bool): high_contrast = on))
	settings.add_child(toggle("Mute", func(on: bool): sound_off = on))
	var workshop_toggle := toggle("Workshop markers", workshop_changed)
	settings.add_child(workshop_toggle)
	settings.add_child(toggle("Low shadows", shadows_changed))
	hint = label("", 15, SUB)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.y = 38
	menu_box.add_child(hint)
	refresh_missions()
	launch.grab_focus()

	hud = Control.new()
	hud.theme = theme
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.hide()
	score = label("", 26)
	score.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score.add_theme_constant_override("outline_size", 9)
	hud.add_child(score)
	score.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	score.offset_left = -400
	score.offset_right = 400
	score.offset_top = 29
	objective_label = label("", 17, AMBER)
	objective_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	objective_label.add_theme_constant_override("outline_size", 8)
	hud.add_child(objective_label)
	objective_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	objective_label.offset_left = -400
	objective_label.offset_right = 400
	objective_label.offset_top = 72
	vitals = label("", 26)
	vitals.add_theme_constant_override("outline_size", 9)
	hud.add_child(vitals)
	vitals.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	vitals.offset_left = 34
	vitals.offset_top = -116
	equipment = label("", 19)
	equipment.add_theme_constant_override("outline_size", 9)
	hud.add_child(equipment)
	equipment.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	equipment.offset_left = 34
	equipment.offset_top = -75
	help = label("", 14, SUB)
	help.add_theme_constant_override("outline_size", 7)
	hud.add_child(help)
	help.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	help.offset_left = 34
	help.offset_top = -42
	feedback = label("", 18, AMBER)
	feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	feedback.add_theme_constant_override("outline_size", 9)
	hud.add_child(feedback)
	feedback.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	feedback.offset_left = -270
	feedback.offset_right = 270
	feedback.offset_top = 38
	crosshair = label("+", 24)
	crosshair.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crosshair.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	crosshair.add_theme_constant_override("outline_size", 6)
	hud.add_child(crosshair)
	crosshair.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	crosshair.offset_left = -25
	crosshair.offset_right = 25
	crosshair.offset_top = -25
	crosshair.offset_bottom = 25
	receipt = PanelContainer.new()
	hud.add_child(receipt)
	receipt.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	receipt.offset_left = -232
	receipt.offset_right = 232
	receipt.offset_top = -155
	var result := VBoxContainer.new()
	result.add_theme_constant_override("separation", 10)
	receipt.add_child(result)
	result.add_child(section("ROUND RECEIPT"))
	receipt_text = label("", 25)
	result.add_child(receipt_text)
	result.add_child(button("Return to menu", leave_round))
	next_button = button("Next mission", next_mission, true)
	result.add_child(next_button)
	receipt.hide()
	replay_slider = HSlider.new()
	replay_slider.step = 1
	replay_slider.custom_minimum_size.y = 26
	hud.add_child(replay_slider)
	replay_slider.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	replay_slider.offset_left = -250
	replay_slider.offset_right = 250
	replay_slider.offset_top = -70
	replay_slider.value_changed.connect(seek_replay)
	replay_slider.hide()
	dialog = FileDialog.new()
	dialog.title = "Open a Relayfront recording"
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.rfr ; Relayfront recording"])
	canvas.add_child(dialog)
	dialog.file_selected.connect(open_replay)

func workshop_changed(on: bool) -> void:
	view.workshop = on
	view.load_map(MAPS[map_choice.selected])

func shadows_changed(on: bool) -> void:
	view.shadows = not on
	view.map_id = ""
	view.load_map(MAPS[map_choice.selected])

func refresh_missions() -> void:
	for index in campaign.size():
		mission_choice.set_item_disabled(index, index > unlocked)
	if not campaign.is_empty():
		mission_choice.select(mini(unlocked, campaign.size() - 1))
		mission_note(mission_choice.selected)

func mission_note(index: int) -> void:
	if index >= 0 and index < campaign.size():
		hint.text = str(campaign[index][7])

func start_mission() -> void:
	var index := mission_choice.selected
	if index < 0 or index > unlocked:
		return
	var mission: Array = campaign[index]
	start_local(mission[1], mission[2], int(mission[3]), int(mission[4]), int(mission[5]), int(mission[6]), index)

func next_mission() -> void:
	var next := mission_index + 1
	leave_round()
	if next < campaign.size():
		mission_choice.select(next)
		start_mission()

func start_skirmish() -> void:
	var mode: String = MODES[mode_choice.selected]
	var target := 20 if mode == "control" else (3 if mode == "capture" else 8)
	if mode == "drill":
		target = 7
	start_local(MAPS[map_choice.selected], mode, 7, target, 90, 1, -1)

func start_local(id: String, mode: String, bots: int, target: int, seconds: int, skill: int, mission: int) -> void:
	var server := OS.get_environment("RELAYFRONT_SERVER")
	var maps := OS.get_environment("RELAYFRONT_CONTENT")
	if server.is_empty():
		server = ProjectSettings.globalize_path("res://../.build/relayfront-server")
	if maps.is_empty():
		maps = ProjectSettings.globalize_path("res://content")
	if not FileAccess.file_exists(server):
		hint.text = "The native server is unavailable. Use the desktop launcher or make demo."
		if smoke:
			get_tree().quit(1)
		return
	port = randi_range(31000, 53000)
	code = "r" + str(randi())
	var stamp := str(Time.get_unix_time_from_system()).replace(".", "_")
	var recording := ProjectSettings.globalize_path(profile_directory.path_join("%s_%s.rfr" % [id, stamp]))
	var args := PackedStringArray(["--port", str(port), "--code", code, "--content", maps, "--map", id,
		"--mode", mode, "--bots", str(bots), "--target", str(target), "--seconds", str(seconds),
		"--skill", str(skill), "--exit-ticks", str((seconds + 38) * 30), "--record", recording])
	child_pid = OS.create_process(server, args)
	if child_pid <= 0:
		hint.text = "Could not start the native server."
		if smoke:
			get_tree().quit(1)
		return
	local_round = true
	mission_index = mission
	host = "127.0.0.1"
	view.workshop = false
	view.load_map(id)
	connect_lobby("P")

func join_remote(join_role: String) -> void:
	var endpoint := address.text.strip_edges().split(":")
	if endpoint.size() != 2 or not endpoint[0].is_valid_ip_address() or not endpoint[1].is_valid_int():
		hint.text = "Enter an IPv4 address and UDP port, such as 127.0.0.1:28711."
		return
	host = endpoint[0]
	port = endpoint[1].to_int()
	code = lobby_code.text.strip_edges()
	if port < 1 or port > 65535 or code.is_empty() or code.contains(" "):
		hint.text = "Check the port and lobby code."
		return
	connect_lobby(join_role)

func connect_lobby(join_role: String) -> void:
	if is_instance_valid(udp):
		udp.close()
	udp = PacketPeerUDP.new()
	var error := udp.connect_to_host(host, port)
	if error != OK:
		hint.text = "Could not open the UDP connection."
		udp = null
		close_child()
		return
	role = join_role
	nonce = "n" + str(randi())
	joining = true
	last_packet_ms = Time.get_ticks_msec()
	last_hello_ms = 0
	last_tick = -1
	last_event = 0
	player_id = -1
	sequence = 0
	state = -1
	selected_gear = -1
	pending.clear()
	poses.clear()
	hint.text = "Connecting to %s:%d" % [host, port]

func send(value: String) -> void:
	if udp != null:
		udp.put_packet(value.to_utf8_buffer())

func close_child() -> void:
	if child_pid > 0 and OS.is_process_running(child_pid):
		OS.kill(child_pid)
	child_pid = -1

func leave_round() -> void:
	if udp != null:
		send("B")
		udp.close()
		udp = null
	close_child()
	joining = false
	local_round = false
	replaying = false
	replay_frames = PackedStringArray()
	state = -1
	player_id = -1
	aiming = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	hud.hide()
	menu.show()
	receipt.hide()
	replay_slider.hide()
	view.prop.hide()
	poses.clear()
	barriers.clear()
	projectiles.clear()
	view.map_id = ""
	view.load_map(MAPS[map_choice.selected])
	refresh_missions()

func _exit_tree() -> void:
	if udp != null:
		send("B")
	close_child()

func point(fields: PackedStringArray, offset: int) -> Vector3:
	return Vector3(float(fields[offset]), float(fields[offset + 1]), float(fields[offset + 2])) * 0.01

func accept_snapshot(message: String) -> bool:
	var parts := message.split("|")
	if parts.size() != 6:
		return false
	var header := parts[0].split(" ", false)
	if header.size() != 19 or header[0] != "S" or header[1] != "1":
		return false
	var tick := int(header[2])
	var next_state := int(header[5])
	var owner := int(header[10])
	if next_state not in [0, 1, 2] or owner not in [-1, 0, 1] or header[6] not in MODES:
		return false
	if tick <= last_tick:
		return true
	if not view.load_map(header[13]) or view.fingerprint != header[14]:
		if not replaying:
			leave_round()
			hint.text = "Local arena data differs from the server."
		return false
	var previous_tick := last_tick
	last_tick = tick
	var first := joining or previous_tick < 0
	joining = false
	if first:
		menu.hide()
		hud.show()
		receipt.hide()
		aiming = header[4] != "-1" and not replaying
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if aiming and not smoke else Input.MOUSE_MODE_VISIBLE
	player_id = int(header[4])
	var restarted := state == 2 and next_state < 2 and not replaying
	if restarted:
		receipt.hide()
		aiming = player_id >= 0
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if aiming and not smoke else Input.MOUSE_MODE_VISIBLE
		last_event = 0
		selected_gear = -1
	var all_active: Dictionary = {}
	for row in parts[1].split(";", false):
		var p := row.split(",")
		if p.size() != 13:
			continue
		var id := int(p[0])
		var team := int(p[1])
		var gear_id := int(p[3])
		if id < 0 or id >= 16 or team not in [0, 1] or gear_id < 0 or gear_id >= View.GEAR.size():
			continue
		var at := point(p, 10)
		if id == player_id and not replaying:
			var new_hp := int(p[2])
			if first or restarted or (health <= 0 and new_hp > 0) or next_state == 1 and state == 0:
				yaw = float(p[5]) * 0.01
				pitch = 0.0
				velocity = Vector3.ZERO
				predicted = at
				base_position = at
				pending.clear()
			if next_state < 2:
				reconcile(at, int(header[3]), tick - previous_tick)
			health = new_hp
			if next_state < 2:
				view.set_gear(gear_id)
			vitals.text = "%03d  INTEGRITY    /    %s" % [health, "CYAN" if team == 0 else "AMBER"]
			var kit := PackedStringArray()
			for i in 6:
				if int(p[4]) & (1 << i):
					var tag := str(i + 1)
					if i == gear_id:
						tag = "[%s]" % tag
					kit.append(tag)
			equipment.text = "%s  /  %s" % [View.GEAR[gear_id], "  ".join(kit)]
			continue
		all_active[id] = true
		var visible_body := int(p[2]) > 0
		var actor := view.avatar(id, team, header[6] == "free")
		if first or not poses.has(id) or actor.position.distance_to(at) > 6:
			actor.position = at
		actor.visible = visible_body
		poses[id] = [at, -deg_to_rad(float(p[5]) * 0.01), 0.64 if p[9] == "1" else 1.0]
	for id in view.pawn.keys():
		if not all_active.has(id):
			view.pawn[id].queue_free()
			view.pawn.erase(id)
			poses.erase(id)
	update_props(parts)
	update_events(parts[3])
	var mode: String = header[6]
	var seconds := ceili(float(header[7]) / 30.0)
	var clock := "%02d:%02d" % [seconds / 60, seconds % 60]
	var score_pair := "%s  :  %s" % [header[8], header[9]]
	if mode == "free":
		var ranks: Array[int] = []
		for row in parts[1].split(";", false):
			var columns := row.split(",")
			if columns.size() == 13:
				ranks.append(int(columns[6]))
		ranks.sort()
		score_pair = "LEAD %02d" % (0 if ranks.is_empty() else ranks[-1])
	score.text = "%s      %s      %s" % [view.title_text.to_upper(), score_pair, clock]
	var present := int(header[11])
	var message_text := "RELAY OPEN"
	if next_state == 0:
		message_text = "WARMUP"
	elif mode == "capture":
		message_text = "CELL AT LARGE" if header[15] == "-1" else "CELL IN TRANSIT  /  RETURN TO BASE"
	elif mode == "free":
		message_text = "FIRST TO %s" % header[16]
	elif present == 3:
		message_text = "CONTESTED"
	elif owner >= 0:
		message_text = "%s LINKING  /  %s OF %s" % ["CYAN" if owner == 0 else "AMBER", header[8 + owner], header[16]]
	objective_label.text = message_text
	var hue: Color = view.accent if owner not in [0, 1] else View.SIDES[owner]
	view.pad_surface.albedo_color = hue
	view.pad_surface.emission = hue
	view.cell.visible = mode == "capture"
	if view.cell.visible:
		var cell_fields := header[18].split(",")
		if cell_fields.size() == 3:
			view.cell.position = point(cell_fields, 0) + Vector3.UP * 0.9
	crosshair.visible = player_id >= 0 and next_state < 2 and health > 0
	view.prop.visible = crosshair.visible
	if player_id < 0:
		vitals.text = "REPLAY" if replaying else "SPECTATOR"
		equipment.text = ""
	if next_state == 2 and state != 2 and not replaying:
		round_result(mode, int(header[12]), score_pair)
		if smoke and not smoke_done:
			smoke_done = true
			var won := int(header[12]) == 0 and int(header[8]) == 1
			print("DESKTOP_SMOKE ", "drill_win" if won else "failed", " ", header[8], " ", tick)
			finish_smoke(won)
	state = next_state
	return true

func finish_smoke(won: bool) -> void:
	if not match_capture_path.is_empty():
		await get_tree().create_timer(0.2).timeout
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(match_capture_path)
	view.sound.stop()
	view.sound.stream = null
	await get_tree().create_timer(0.08).timeout
	get_tree().quit(0 if won else 1)

func update_props(parts: PackedStringArray) -> void:
	var walls := parts[2].split(";", false)
	while barriers.size() > walls.size():
		barriers.pop_back().queue_free()
	for index in walls.size():
		var fields := walls[index].split(",")
		if fields.size() != 6:
			continue
		var low := point(fields, 0)
		var high := point(fields, 3)
		if index >= barriers.size():
			barriers.append(view.box(view.action, (low + high) * 0.5, high - low, view.material(Color("#8c9fbc"), 0.2)))
		else:
			barriers[index].position = (low + high) * 0.5
			(barriers[index].mesh as BoxMesh).size = high - low
	var available := parts[4].split(",", false)
	for index in view.pickup_meshes.size():
		view.pickup_meshes[index].visible = available.has(str(index))
	var flying := parts[5].split(";", false)
	while projectiles.size() > flying.size():
		projectiles.pop_back().queue_free()
	for index in flying.size():
		var fields := flying[index].split(",")
		if fields.size() != 3:
			continue
		var position := point(fields, 0)
		if index >= projectiles.size():
			projectiles.append(view.box(view.action, position, Vector3.ONE * 0.18, view.material(Color("#bfe674"), 0.6)))
		else:
			projectiles[index].position = position

func update_events(events: String) -> void:
	for row in events.split(";", false):
		var fields := row.split(",")
		if fields.size() != 8 or int(fields[0]) <= last_event:
			continue
		last_event = int(fields[0])
		var kind := int(fields[2])
		var actor := int(fields[3])
		var value := int(fields[4])
		var at := point(fields, 5)
		var local := actor == player_id
		if kind in [1, 4, 7, 9] and not sound_off:
			view.play_sound(kind, value, at, local)
		if kind == 1 and local and not reduced:
			view.animate_gear(clampi(value, 0, 5))
		elif kind in [7, 10] and not reduced:
			view.impact(at, kind == 7)
		elif kind == 2 and local:
			note("SIGNAL HIT")
		elif kind == 3 and value == player_id:
			note("DOWN  /  RESPAWNING")
		elif kind == 6 and local and value >= 0 and value < View.GEAR.size():
			note("ACQUIRED  /  " + View.GEAR[value])

func reconcile(at: Vector3, acknowledged: int, elapsed: int) -> void:
	while not pending.is_empty() and pending[0][0] <= acknowledged:
		pending.pop_front()
	var drift := at.distance_to(base_position)
	if elapsed > 0 and elapsed < 12 and drift < 2.1:
		var instantaneous := (at - base_position) * (30.0 / elapsed)
		velocity = velocity.lerp(instantaneous.limit_length(12), 0.44)
	else:
		velocity = Vector3.ZERO
	base_position = at
	var rebuilt := at
	for item in pending:
		rebuilt = approximate(rebuilt, item[1])
	var correction := predicted.distance_to(rebuilt)
	var snapped := correction > 1.7
	if snapped:
		predicted = rebuilt
	else:
		predicted = predicted.lerp(rebuilt, 0.43)
	predicted.y = at.y
	position_correction.emit(correction, snapped)

func approximate(from: Vector3, movement: Vector3) -> Vector3:
	var at := from
	for axis in [0, 2]:
		var candidate := at
		candidate[axis] += movement[axis]
		candidate.x = clampf(candidate.x, -view.dimensions.x + 0.32, view.dimensions.x - 0.32)
		candidate.z = clampf(candidate.z, -view.dimensions.y + 0.32, view.dimensions.y - 0.32)
		var body := AABB(candidate - Vector3(0.31, -0.024, 0.31), Vector3(0.62, 1.03, 0.62))
		var blocked := false
		for obstacle in view.static_boxes:
			if obstacle.size.y + obstacle.position.y > from.y + 0.43 and body.intersects(obstacle):
				blocked = true
				break
		for obstacle in barriers:
			var size: Vector3 = obstacle.mesh.size
			if body.intersects(AABB(obstacle.position - size * 0.5, size)):
				blocked = true
				break
		if not blocked:
			at = candidate
	return at

func round_result(mode: String, winner: int, score_pair: String) -> void:
	receipt.show()
	aiming = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var result := "DRAW"
	if winner >= 0:
		if mode == "free":
			result = "YOU WIN" if winner == player_id else "PILOT %02d WINS" % (winner + 1)
		else:
			result = "%s WINS" % ("CYAN" if winner == 0 else "AMBER")
	receipt_text.text = "%s\n%s  /  %s" % [result, view.title_text, score_pair]
	var won := winner >= 0 and player_id >= 0 and winner == (player_id if mode == "free" else player_id % 2)
	next_button.visible = won and mission_index >= 0 and mission_index + 1 < campaign.size()
	if won and mission_index >= 0 and mission_index == unlocked and unlocked + 1 < campaign.size():
		unlocked += 1
		if not save_mission():
			note("CAMPAIGN PROGRESS COULD NOT BE SAVED")

func saved_mission() -> int:
	var path := profile_directory.path_join("campaign.txt")
	return FileAccess.get_file_as_string(path).to_int() if FileAccess.file_exists(path) else 0

func save_mission() -> bool:
	var path := ProjectSettings.globalize_path(profile_directory.path_join("campaign.txt"))
	var temporary := "%s.%d.%d.partial" % [path, OS.get_process_id(), Time.get_ticks_usec()]
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(str(maxi(unlocked, saved_mission())))
	file.flush()
	var written := file.get_error() == OK
	file.close()
	if written and DirAccess.rename_absolute(temporary, path) == OK:
		return true
	DirAccess.remove_absolute(temporary)
	return false

func note(value: String) -> void:
	feedback.text = value
	feedback.show()
	message_until = Time.get_ticks_msec() + 2100

func open_replay(path: String) -> void:
	if FileAccess.get_size(path) > 48 * 1024 * 1024:
		hint.text = "Recording exceeds the 48 MiB viewer limit."
		return
	var lines := FileAccess.get_file_as_string(path).split("\n", false)
	if lines.size() < 2 or not lines[0].begins_with("RFREPLAY 1 "):
		hint.text = "Could not read the recording header."
		return
	if lines.size() > 21601:
		hint.text = "Recording exceeds the replay frame limit."
		return
	var header := lines[0].split(" ")
	if header.size() != 7 or not view.load_map(header[2]) or header[3] != view.fingerprint:
		hint.text = "Recording requires a different arena revision."
		return
	replaying = true
	replay_paused = false
	replay_index = 0
	replay_clock = 0.0
	last_tick = -1
	last_event = 0
	state = -1
	player_id = -1
	replay_frames = lines.slice(1)
	replay_slider.max_value = replay_frames.size() - 1
	replay_slider.set_value_no_signal(0)
	if not accept_snapshot(replay_frames[0]):
		leave_round()
		hint.text = "Could not read the first replay frame."
	else:
		replay_slider.show()

func seek_replay(value: float) -> void:
	if replaying:
		replay_index = clampi(int(value), 0, replay_frames.size() - 1)
		last_tick = -1
		last_event = 2147483647
		accept_snapshot(replay_frames[replay_index])
		last_event = 0

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and aiming and not smoke:
		yaw = wrapf(yaw + event.relative.x * 0.122, -180.0, 180.0)
		pitch = clampf(pitch - event.relative.y * 0.122, -85.0, 85.0)
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and (hud.visible or joining):
			leave_round()
		elif event.keycode == KEY_SPACE and replaying:
			replay_paused = not replay_paused
		elif event.keycode >= KEY_1 and event.keycode <= KEY_6 and aiming:
			selected_gear = event.keycode - KEY_1
	if event is InputEventJoypadButton and event.pressed and hud.visible:
		if event.button_index == JOY_BUTTON_START:
			leave_round()
		elif event.button_index == JOY_BUTTON_Y and aiming:
			selected_gear = (view.equipped + 1) % 6

func pressed(key: Key) -> float:
	return 1.0 if Input.is_physical_key_pressed(key) else 0.0

func _physics_process(_delta: float) -> void:
	if udp == null or joining:
		return
	if player_id < 0 or state == 2:
		if Time.get_ticks_msec() - last_hello_ms > 1000:
			send("K")
			last_hello_ms = Time.get_ticks_msec()
		return
	var move := Vector2(pressed(KEY_D) - pressed(KEY_A), pressed(KEY_W) - pressed(KEY_S))
	var buttons := 0
	var devices := Input.get_connected_joypads()
	if not devices.is_empty():
		var id := devices[0]
		var stick := Vector2(Input.get_joy_axis(id, JOY_AXIS_LEFT_X), -Input.get_joy_axis(id, JOY_AXIS_LEFT_Y))
		var look := Vector2(Input.get_joy_axis(id, JOY_AXIS_RIGHT_X), Input.get_joy_axis(id, JOY_AXIS_RIGHT_Y))
		if stick.length() > 0.22:
			move += stick
		if look.length() > 0.19:
			yaw = wrapf(yaw + look.x * 4.1, -180.0, 180.0)
			pitch = clampf(pitch - look.y * 3.4, -85.0, 85.0)
		if Input.is_joy_button_pressed(id, JOY_BUTTON_A):
			buttons |= 1
		if Input.is_joy_button_pressed(id, JOY_BUTTON_B):
			buttons |= 2
		if Input.get_joy_axis(id, JOY_AXIS_TRIGGER_RIGHT) > 0.58:
			buttons |= 4
	if Input.is_physical_key_pressed(KEY_SPACE):
		buttons |= 1
	if Input.is_physical_key_pressed(KEY_CTRL) or Input.is_physical_key_pressed(KEY_C):
		buttons |= 2
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		buttons |= 4
	if Input.is_physical_key_pressed(KEY_E):
		buttons |= 8
	if smoke:
		move = Vector2.ZERO
		if state == 1:
			var gap := view.objective - base_position
			yaw = rad_to_deg(atan2(gap.x, -gap.z))
			if gap.length() > 0.55:
				move.y = 1.0
	move_command = move.limit_length()
	sequence += 1
	send("I %d %d %d %d %d %d %d %d" % [sequence, maxi(last_tick, 0),
		clampi(roundi(yaw * 100), -18000, 17999), roundi(pitch * 100),
		roundi(move_command.x * 100), roundi(move_command.y * 100), buttons, selected_gear])
	var facing := Vector3(sin(deg_to_rad(yaw)), 0, -cos(deg_to_rad(yaw)))
	var right := Vector3(-facing.z, 0, facing.x)
	var desired := (facing * move_command.y + right * move_command.x) * (3.8 if buttons & 2 else 8.0)
	var motion := velocity.lerp(desired, 0.44) / 30.0
	motion.y = 0.0
	pending.append([sequence, motion])
	if pending.size() > 60:
		pending.pop_front()
	predicted = approximate(predicted, motion)

func _process(delta: float) -> void:
	if not is_instance_valid(feedback):
		return
	var now := Time.get_ticks_msec()
	if now >= message_until:
		feedback.hide()
	if udp != null:
		for i in mini(udp.get_available_packet_count(), 32):
			var message := udp.get_packet().get_string_from_utf8()
			if message.begins_with("E "):
				var reason: String = ERRORS.get(message.substr(2), "Connection declined.")
				leave_round()
				hint.text = reason
				break
			if accept_snapshot(message):
				last_packet_ms = now
			if udp == null:
				break
		if udp != null and joining and now - last_hello_ms > 350:
			var revision := view.fingerprint if local_round else "0"
			send("J 1 %s %s %s %s" % [code, role, revision, nonce])
			last_hello_ms = now
		if udp != null and now - last_packet_ms > 4500:
			leave_round()
			hint.text = "Connection timed out. Check the server and join again."
			if smoke:
				print("DESKTOP_SMOKE connection_timeout")
				get_tree().quit(1)
		elif udp != null and not joining and now - last_packet_ms > 750:
			note("CONNECTION INTERRUPTED")
	if replaying and not replay_paused:
		replay_clock += delta * 30.0
		while replay_clock >= 1.0 and replay_index + 1 < replay_frames.size():
			replay_clock -= 1.0
			replay_index += 1
			accept_snapshot(replay_frames[replay_index])
		if replay_index + 1 == replay_frames.size():
			replay_paused = true
		replay_slider.set_value_no_signal(replay_index)
	for id in poses:
		var actor: Node3D = view.pawn[id]
		var pose: Array = poses[id]
		actor.position = actor.position.lerp(pose[0], minf(1, delta * 14))
		actor.rotation.y = lerp_angle(actor.rotation.y, pose[1], minf(1, delta * 14))
		actor.scale.y = lerpf(actor.scale.y, pose[2], minf(1, delta * 14))
	if hud.visible and player_id >= 0 and health > 0:
		var low := Input.is_physical_key_pressed(KEY_CTRL) or Input.is_physical_key_pressed(KEY_C)
		var level := 0.99 if low else 1.56
		var bob := 0.0 if reduced else sin(float(now) * 0.011) * 0.025 * move_command.length()
		var eye := predicted + Vector3.UP * (level + bob)
		view.camera.position = view.camera.position.lerp(eye, minf(1, delta * 28))
		view.camera.rotation = Vector3(deg_to_rad(pitch), -deg_to_rad(yaw), 0)
	else:
		var width := view.dimensions.x
		var depth := view.dimensions.y
		var angle := 0.13 + (0.0 if reduced else sin(float(now) * 0.00023) * 0.14)
		view.camera.position = Vector3(-width * (0.80 + angle), 9.8 if menu.visible else 12.8, depth * 0.79)
		view.camera.look_at(Vector3(-0.8, 0.9, -1.4))
	crosshair.modulate = AMBER if high_contrast else INK
	if replaying:
		help.text = "SPACE  Play / pause       ESC  Exit replay"
	elif player_id < 0:
		help.text = "ESC  Return to menu"
	else:
		help.text = "WASD  Move      SPACE  Jump      CTRL  Slide      1–6  Gear      ESC  Menu"

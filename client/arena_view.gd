class_name ArenaView
extends Node3D

const THEMES := {
	"amber": [Color("#e7a65d"), Color("#455361"), Color("#a06945")],
	"ocean": [Color("#58d5c8"), Color("#3b5663"), Color("#638282")],
	"rust": [Color("#ef825e"), Color("#644b42"), Color("#9e714e")],
	"moss": [Color("#b6df74"), Color("#49614d"), Color("#8a9670")],
	"ice": [Color("#84d4f7"), Color("#415568"), Color("#789daf")],
	"violet": [Color("#c595f3"), Color("#383d5d"), Color("#775c94")],
}
const SIDES := [Color("#57e1ee"), Color("#ffab62")]
const GEAR := ["PULSE CARBINE", "ION SIDEARM", "SPREAD EMITTER", "BOUNCE CELL", "FOAM WALL", "FIELD PATCH"]
const GEAR_TINT := [
	Color("#8bddee"), Color("#efd47f"), Color("#ed9676"), Color("#b9dc7b"),
	Color("#b4a9f6"), Color("#7af1b3"),
]

var map_id := ""
var title_text := ""
var fingerprint := ""
var accent := Color("#e7a65d")
var geometry: Node3D
var action: Node3D
var camera: Camera3D
var prop: Node3D
var cell: MeshInstance3D
var pawn: Dictionary = {}
var pickup_meshes: Array[MeshInstance3D] = []
var static_boxes: Array[AABB] = []
var dimensions := Vector2(1, 1)
var objective := Vector3.ZERO
var pad_radius := 3.0
var pad_surface: StandardMaterial3D
var homes: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var equipped := -1
var action_time := 0.0
var action_gear := 0
var sound: AudioStreamPlayer
var audio_samples: Dictionary = {}
var shadows := true
var workshop := false

func _ready() -> void:
	camera = Camera3D.new()
	camera.fov = 82
	camera.near = 0.035
	camera.far = 240
	add_child(camera)
	camera.current = true
	prop = Node3D.new()
	camera.add_child(prop)
	prop.position = Vector3(0.35, -0.31, -0.59)
	sound = AudioStreamPlayer.new()
	sound.volume_db = -15
	sound.max_polyphony = 5
	add_child(sound)

func material(color: Color, emission := 0.0) -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	surface.albedo_color = color
	surface.metallic = 0.16
	surface.roughness = 0.77
	if emission > 0.0:
		surface.emission_enabled = true
		surface.emission = color
		surface.emission_energy_multiplier = emission
	return surface

func box(parent: Node3D, center: Vector3, size: Vector3, surface: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	node.mesh = mesh
	node.material_override = surface
	parent.add_child(node)
	node.position = center
	return node

func pillar(parent: Node3D, center: Vector3, radius: float, height: float, surface: Material, sides := 12) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = sides
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = surface
	parent.add_child(node)
	node.position = center
	return node

func signboard(value: String, at: Vector3, rotation_y: float, color: Color) -> void:
	var label := Label3D.new()
	label.text = value
	label.font_size = 98
	label.pixel_size = 0.009
	label.outline_size = 0
	label.modulate = color
	label.no_depth_test = false
	geometry.add_child(label)
	label.position = at
	label.rotation.y = rotation_y

func point(fields: PackedStringArray, index: int) -> Vector3:
	return Vector3(float(fields[index]), float(fields[index + 1]), float(fields[index + 2]))

func load_map(id: String) -> bool:
	if id == map_id and is_instance_valid(geometry) and workshop == geometry.get_meta("workshop"):
		return true
	if id.is_empty() or id.contains("/") or id.contains("."):
		return false
	var path := "res://content/%s.arena" % id
	if not FileAccess.file_exists(path):
		return false
	var bytes := FileAccess.get_file_as_bytes(path)
	var lines := bytes.get_string_from_utf8().split("\n", false)
	if lines.is_empty() or lines[0] != "relayfront 1":
		return false
	var hash_value := 2166136261
	for byte in bytes:
		hash_value = ((hash_value ^ int(byte)) * 16777619) & 0xffffffff
	fingerprint = str(hash_value)
	if is_instance_valid(geometry):
		remove_child(geometry)
		geometry.queue_free()
	if is_instance_valid(action):
		remove_child(action)
		action.queue_free()
	pawn.clear()
	pickup_meshes.clear()
	static_boxes.clear()
	geometry = Node3D.new()
	geometry.set_meta("workshop", workshop)
	add_child(geometry)
	action = Node3D.new()
	add_child(action)
	map_id = id
	var theme: Array = THEMES.amber
	for line in lines:
		var tokens := line.split(" ", false)
		if tokens[0] == "name":
			title_text = line.substr(5)
		elif tokens[0] == "palette":
			theme = THEMES.get(tokens[1], THEMES.amber)
		elif tokens[0] == "bounds":
			dimensions = Vector2(float(tokens[1]), float(tokens[2]))
	accent = theme[0]
	build_perimeter(theme)
	var surfaces := {
		"steel": material(theme[1]),
		"stone": material(theme[2].darkened(0.22)),
		"stripe": material(theme[1].lightened(0.17)),
		"glass": material(accent.darkened(0.44), 0.18),
		"moss": material(theme[2].lerp(Color("#687548"), 0.65)),
	}
	var nav: Array[Vector3] = []
	for line in lines:
		var tokens := line.split(" ", false)
		match tokens[0]:
			"box", "ramp":
				var low := point(tokens, 1)
				var high := point(tokens, 4)
				var surface: Material = surfaces[tokens[7]]
				if tokens[0] == "ramp":
					make_ramp(low, high, tokens[8], surface)
				else:
					var extent := high - low
					static_boxes.append(AABB(low, extent))
					box(geometry, (low + high) * 0.5, extent, surface)
					var rim := material(theme[1].lightened(0.28))
					box(geometry, Vector3((low.x + high.x) * 0.5, high.y + 0.015, (low.z + high.z) * 0.5),
						Vector3(extent.x + 0.05, 0.03, extent.z + 0.05), rim)
					if extent.y > 0.75:
						box(geometry, Vector3((low.x + high.x) * 0.5, high.y - 0.20, low.z - 0.012),
							Vector3(extent.x * 0.76, 0.07, 0.024), material(accent, 0.27))
					if tokens[7] == "moss":
						make_reeds(Vector3(low.x + 0.5, high.y, low.z + 0.5), accent)
			"pad":
				objective = point(tokens, 1)
				pad_radius = float(tokens[4])
			"home":
				var team := int(tokens[1])
				homes[team] = point(tokens, 2)
				pillar(geometry, homes[team] + Vector3.UP * 0.035, 1.55, 0.07, material(SIDES[team].darkened(0.62)))
				pillar(geometry, homes[team] + Vector3.UP * 0.05, 1.26, 0.08, material(SIDES[team], 0.28))
			"pickup":
				var where := point(tokens, 2)
				var shape := box(geometry, where + Vector3.UP * 0.42, Vector3(0.36, 0.36, 0.36),
					material(GEAR_TINT[int(tokens[1])], 0.65))
				pillar(geometry, where + Vector3.UP * 0.025, 0.44, 0.05, material(Color("#1c303d")))
				shape.rotation_degrees = Vector3(30, 30, 0)
				pickup_meshes.append(shape)
			"nav":
				nav.append(point(tokens, 1))
			"link":
				if workshop:
					line_mesh(geometry, nav[int(tokens[1])] + Vector3.UP * 0.6,
						nav[int(tokens[2])] + Vector3.UP * 0.6, material(Color("#e990ff"), 0.45))
			"spawn":
				if workshop:
					pillar(geometry, point(tokens, 2) + Vector3.UP * 0.75, 0.32, 1.5,
						material(SIDES[int(tokens[1])], 0.8), 4)
	var rim := pillar(geometry, objective + Vector3.UP * 0.035, pad_radius, 0.07, material(Color("#202e38")), 24)
	pad_surface = material(accent, 0.28)
	pillar(geometry, objective + Vector3.UP * 0.055, pad_radius * 0.93, 0.036, pad_surface, 24)
	var core := material(Color("#182635"))
	pillar(geometry, objective + Vector3.UP * 0.078, pad_radius * 0.79, 0.025, core, 24)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cell = box(action, objective + Vector3.UP * 0.9, Vector3(0.48, 0.48, 0.48), material(Color("#ffd180"), 1))
	cell.hide()
	return true

func make_ramp(low: Vector3, high: Vector3, axis: String, surface: Material) -> void:
	var positions: Array[Vector3] = [
		low, Vector3(high.x, low.y, low.z), Vector3(high.x, low.y, high.z), Vector3(low.x, low.y, high.z),
	]
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vertices := positions.duplicate()
	for p in positions:
		var top := p
		var up := (axis == "+x" and p.x == high.x) or (axis == "-x" and p.x == low.x) or (
			axis == "+z" and p.z == high.z) or (axis == "-z" and p.z == low.z)
		if up:
			top.y = high.y
		vertices.append(top)
	for index in [4, 5, 6, 4, 6, 7, 0, 4, 5, 0, 5, 1, 1, 5, 6, 1, 6, 2, 2, 6, 7, 2, 7, 3, 3, 7, 4, 3, 4, 0]:
		tool.add_vertex(vertices[index])
	tool.generate_normals()
	var instance := MeshInstance3D.new()
	instance.mesh = tool.commit()
	var ramp_material: StandardMaterial3D = surface.duplicate()
	ramp_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	instance.material_override = ramp_material
	geometry.add_child(instance)

func build_perimeter(theme: Array) -> void:
	var world := WorldEnvironment.new()
	var environment := Environment.new()
	var sky := Sky.new()
	var backdrop := ProceduralSkyMaterial.new()
	backdrop.sky_top_color = Color("#132331").lerp(theme[1], 0.26)
	backdrop.sky_horizon_color = theme[2].lightened(0.13)
	backdrop.ground_horizon_color = theme[2]
	backdrop.ground_bottom_color = Color("#192832")
	sky.sky_material = backdrop
	environment.sky = sky
	environment.background_mode = Environment.BG_SKY
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#cedde7")
	environment.ambient_light_energy = 0.7
	environment.fog_enabled = true
	environment.fog_light_color = theme[2]
	environment.fog_density = 0.005
	world.environment = environment
	geometry.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -34, 0)
	sun.light_energy = 1.3
	sun.light_color = Color("#ffebd2")
	sun.shadow_enabled = shadows
	sun.directional_shadow_max_distance = 76
	geometry.add_child(sun)
	var width := dimensions.x
	var depth := dimensions.y
	var dark := material(Color("#263541").lerp(theme[1], 0.3))
	var seam := material(Color("#31434e").lerp(theme[2], 0.19))
	var rail := material(Color("#172734"))
	var bare := material(theme[1].darkened(0.24))
	var lamp := material(accent, 0.8)
	box(geometry, Vector3(0, -0.18, 0), Vector3(width * 2, 0.36, depth * 2), dark)
	for x in range(int(-width) + 2, int(width), 4):
		box(geometry, Vector3(x, 0.002, 0), Vector3(0.033, 0.004, depth * 2), seam)
	for z in range(int(-depth) + 2, int(depth), 4):
		box(geometry, Vector3(0, 0.004, z), Vector3(width * 2, 0.004, 0.035), seam)
	for direction in [-1, 1]:
		box(geometry, Vector3(0, 0.95, depth * direction), Vector3(width * 2, 1.9, 0.42), bare)
		box(geometry, Vector3(width * direction, 0.95, 0), Vector3(0.42, 1.9, depth * 2), bare)
		box(geometry, Vector3(0, 1.92, depth * direction), Vector3(width * 2, 0.09, 0.61), rail)
		box(geometry, Vector3(width * direction, 1.92, 0), Vector3(0.61, 0.09, depth * 2), rail)
		for x in range(int(-width) + 2, int(width), 5):
			box(geometry, Vector3(x, 1.01, depth * direction), Vector3(0.38, 2.25, 0.67), rail)
			box(geometry, Vector3(x, 1.92, (depth - 0.35) * direction), Vector3(0.32, 0.09, 0.06), lamp)
		for z in range(int(-depth) + 2, int(depth), 5):
			box(geometry, Vector3(width * direction, 1.01, z), Vector3(0.67, 2.25, 0.38), rail)
		var facing: float = PI * 0.5 * -direction
		signboard("R / " + ("A" if direction < 0 else "B"),
			Vector3((width - 0.3) * direction, 1.36, 0), facing, accent)
	box(geometry, Vector3(0, -0.6, 0), Vector3(260, 0.55, 260), material(theme[2].darkened(0.25)))
	for index in 22:
		var angle := TAU * index / 22.0
		var at := Vector3(sin(angle), 0, cos(angle)) * (54 + (index % 4) * 7)
		var height := 5 + (index * 17 % 21)
		box(geometry, at + Vector3.UP * height * 0.47, Vector3(4 + index % 7, height, 3 + index % 6), bare)
		if index % 3 == 0:
			box(geometry, at + Vector3.UP * height, Vector3(0.22, 3.5, 0.22), rail)
			box(geometry, at + Vector3.UP * (height + 1.78), Vector3(0.36, 0.16, 0.36), lamp)
	signboard(title_text.to_upper(), Vector3(0, 1.23, -depth + 0.24), 0, accent)

func make_reeds(at: Vector3, tint: Color) -> void:
	for index in 6:
		var stem := box(geometry, at + Vector3(index * 0.09, 0.20, (index % 3) * 0.13),
			Vector3(0.05, 0.46 + index * 0.04, 0.09), material(tint.darkened(0.27)))
		stem.rotation.z = 0.13 * (index - 2)

func line_mesh(parent: Node3D, a: Vector3, b: Vector3, surface: Material) -> MeshInstance3D:
	var delta := b - a
	var node := box(parent, (a + b) * 0.5, Vector3(0.03, 0.03, maxf(0.01, delta.length())), surface)
	if delta.length_squared() > 0.00001:
		node.look_at(b, Vector3.RIGHT if absf(delta.normalized().dot(Vector3.UP)) > 0.99 else Vector3.UP)
	return node

func avatar(id: int, team: int, free_for_all: bool) -> Node3D:
	if pawn.has(id):
		return pawn[id]
	var node := Node3D.new()
	action.add_child(node)
	pawn[id] = node
	var color: Color = GEAR_TINT[id % GEAR_TINT.size()] if free_for_all else SIDES[team]
	var suit := material(Color("#20333f"))
	var plating := material(color.darkened(0.2))
	var edge := material(color, 0.65)
	box(node, Vector3(0, 1.17, 0), Vector3(0.59, 0.58, 0.37), plating)
	box(node, Vector3(0, 1.58, 0), Vector3(0.36, 0.32, 0.36), suit)
	box(node, Vector3(0, 1.61, -0.19), Vector3(0.27, 0.075, 0.04), edge)
	for side in [-1, 1]:
		box(node, Vector3(side * 0.36, 1.2, 0), Vector3(0.17, 0.32, 0.23), plating)
		box(node, Vector3(side * 0.16, 0.4, 0), Vector3(0.23, 0.79, 0.29), suit)
		box(node, Vector3(side * 0.16, 0.12, -0.055), Vector3(0.25, 0.21, 0.43), plating)
	box(node, Vector3(0.27, 1.1, -0.27), Vector3(0.16, 0.15, 0.43), suit)
	return node

func set_gear(gear: int) -> void:
	if gear == equipped:
		return
	equipped = gear
	for child in prop.get_children():
		prop.remove_child(child)
		child.queue_free()
	if gear < 0:
		return
	var steel := material(Color("#2b3b49"))
	var trim := material(GEAR_TINT[gear], 0.38)
	var length := [0.64, 0.31, 0.51, 0.26, 0.38, 0.37][gear] as float
	box(prop, Vector3(0.0, 0.0, -length * 0.3), Vector3(0.23, 0.19, length), steel)
	box(prop, Vector3(0.0, -0.12, 0.06), Vector3(0.13, 0.25, 0.17), steel)
	box(prop, Vector3(0, 0.065, -length * 0.4), Vector3(0.15, 0.074, length * 0.75), trim)
	if gear == 2:
		for x in [-0.081, 0.081]:
			box(prop, Vector3(x, 0.01, -0.42), Vector3(0.075, 0.09, 0.35), steel)
	elif gear < 2:
		box(prop, Vector3(0, 0.01, -length * 0.74), Vector3(0.1, 0.1, length * 0.44), steel)
	else:
		pillar(prop, Vector3(0, 0.085, -length * 0.3), 0.085, 0.11, trim, 6)

func synthesize_sound(kind: int, gear: int) -> AudioStreamWAV:
	var key := str(kind) + "/" + str(gear)
	if not audio_samples.has(key):
		var base := [119.0, 255.0, 83.0, 147.0, 390.0, 520.0][clampi(gear, 0, 5)] as float
		if kind != 1:
			base = 590.0 if kind == 4 else (70.0 if kind == 7 else 290.0)
		var pcm := PackedByteArray()
		var duration := 0.22 if kind in [4, 7] or gear in [4, 5] else 0.112
		var count := int(22050 * duration)
		pcm.resize(count * 2)
		for index in count:
			var t := float(index) / 22050.0
			var decay := pow(1.0 - float(index) / count, 2.6)
			var noise := float((index * 59737 + index * index * 1531) % 65536) / 32768.0 - 1.0
			var wave := sin(TAU * base * t * (1.1 - t * 1.5)) * 0.72
			wave += sin(TAU * base * 2.12 * t) * 0.14 + noise * (0.24 if gear < 4 else 0.02)
			pcm.encode_s16(index * 2, int(clampf(wave * decay, -1, 1) * 24000))
		var clip := AudioStreamWAV.new()
		clip.format = AudioStreamWAV.FORMAT_16_BITS
		clip.mix_rate = 22050
		clip.data = pcm
		audio_samples[key] = clip
	return audio_samples[key]

func play_sound(kind: int, gear: int, origin: Vector3, local: bool) -> void:
	var volume := 0.0
	if not local:
		var distance := camera.position.distance_to(origin)
		volume = -minf(38.0, distance * 0.8)
		for obstacle in static_boxes:
			if obstacle.intersects_segment(camera.position, origin) != null:
				volume -= 12
				break
	if volume > -46:
		sound.stream = synthesize_sound(kind, gear)
		sound.volume_db = -13.0 + volume
		sound.play()

func impact(origin: Vector3, strong: bool) -> void:
	var blast := pillar(action, origin, 0.32 if strong else 0.09, 0.08, material(accent, 1.1), 6)
	var tween := create_tween()
	tween.tween_property(blast, "scale", Vector3.ONE * (8.0 if strong else 2.4), 0.19)
	tween.tween_callback(blast.queue_free)

func animate_gear(gear: int) -> void:
	action_gear = gear
	action_time = 1.0

func _process(delta: float) -> void:
	for mesh in pickup_meshes:
		mesh.rotate_y(delta * 1.6)
	if is_instance_valid(cell):
		cell.rotation = Vector3(0.58, cell.rotation.y + delta * 1.6, 0.31)
	if is_instance_valid(prop):
		var elapsed := 1.0 - action_time
		var displacement := Vector3.ZERO
		var turn := Vector3.ZERO
		match action_gear:
			0:
				displacement.z = 0.075 * action_time
			1:
				displacement.z = 0.052 * action_time
				turn.x = 0.21 * action_time
			2:
				displacement.z = 0.18 * action_time
				turn.x = 0.16 * action_time
			3:
				displacement.z = -0.16 * sin(PI * elapsed)
				turn.x = -0.24 * sin(PI * elapsed)
			4:
				displacement.y = -0.19 * sin(PI * elapsed)
				turn.z = 0.14 * sin(PI * elapsed)
			5:
				displacement.x = -0.11 * sin(PI * elapsed)
				turn.z = -0.28 * sin(PI * elapsed)
		prop.position = Vector3(0.35, -0.31, -0.59) + displacement
		prop.rotation = turn
		var recovery: float = [9.5, 7.5, 5.5, 3.8, 3.2, 4.0][action_gear]
		action_time = move_toward(action_time, 0.0, delta * recovery)

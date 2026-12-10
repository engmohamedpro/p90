# The ring of LED advertising boards around the pitch: far touchline, near touchline and both
# goal lines. Each side is one long LED strip running the led_board shader, which rotates the
# sponsors by itself (it only needs the clock). Options come from "environment" > "ads" in
# data/match.json: hold (seconds per ad), transition (seconds), stagger (seconds between panels).
extends Node3D

const AdArt := preload("res://scripts/ad_art.gd")
const SHADER := preload("res://shaders/led_board.gdshader")

const BOARD_H := 0.95      # LED face height in metres (real boards are 0.9 to 1.0)
const BOARD_LIFT := 0.08   # clearance under the face
const CELL_W := 8.0        # metres of board per ad panel

var _materials: Array[ShaderMaterial] = []
var _excite := 0.0
var ad_count := 0

# Boards run along x = +-half_x (goal lines) and z = +-half_z (touchlines), centred on the pitch.
func build(half_x: float, half_z: float, glow: float, options: Dictionary = {}) -> void:
	name = "AdBoards"
	var art := AdArt.make(bool(options.get("custom_ads", true)))
	var images: Array[Image] = []
	for image in art.images:
		images.append(image)
	ad_count = images.size()
	var atlas := Texture2DArray.new()
	atlas.create_from_images(images)
	var body := StandardMaterial3D.new()
	body.albedo_color = Color("14171c")
	body.roughness = 0.7
	var length_x := half_x * 2.0
	var length_z := half_z * 2.0
	# Around the ring clockwise from the top-left corner: far, right end, near, left end.
	# The face of each board looks at the pitch; u runs left to right as a person facing it sees it.
	var sides := [
		{"name": "Far", "at": Vector3(0.0, 0.0, -half_z), "turn": 0.0, "length": length_x},
		{"name": "EndRight", "at": Vector3(half_x, 0.0, 0.0), "turn": -PI / 2.0, "length": length_z},
		{"name": "Near", "at": Vector3(0.0, 0.0, half_z), "turn": PI, "length": length_x},
		{"name": "EndLeft", "at": Vector3(-half_x, 0.0, 0.0), "turn": PI / 2.0, "length": length_z},
	]
	var offset := 0.0
	for side in sides:
		var length: float = side.length
		var root := Node3D.new()
		root.name = "Board%s" % side.name
		root.position = side.at
		root.rotation.y = side.turn
		add_child(root)
		var material := ShaderMaterial.new()
		material.shader = SHADER
		material.set_shader_parameter("ads", atlas)
		material.set_shader_parameter("ads_smooth", atlas)
		material.set_shader_parameter("ad_params", art.params)
		material.set_shader_parameter("ad_count", ad_count)
		material.set_shader_parameter("board_length", length)
		material.set_shader_parameter("board_height", BOARD_H)
		material.set_shader_parameter("ring_offset", offset)
		material.set_shader_parameter("cell_width", CELL_W)
		material.set_shader_parameter("led_res", Vector2(float(AdArt.W), float(AdArt.H)))
		material.set_shader_parameter("hold", float(options.get("hold", 9.0)))
		material.set_shader_parameter("transition", float(options.get("transition", 0.9)))
		material.set_shader_parameter("stagger", float(options.get("stagger", 0.3)))
		material.set_shader_parameter("glow", glow)
		_materials.append(material)
		var quad := QuadMesh.new()
		quad.size = Vector2(length, BOARD_H)
		var face := MeshInstance3D.new()
		face.name = "%sLEDAdvertisingBoard" % side.name
		face.mesh = quad
		face.material_override = material
		face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		face.position = Vector3(0.0, BOARD_LIFT + BOARD_H * 0.5, 0.0)
		root.add_child(face)
		# The housing behind the LEDs, so the board reads as an object and not a floating picture.
		var box := BoxMesh.new()
		box.size = Vector3(length + 0.2, BOARD_H + BOARD_LIFT + 0.1, 0.22)
		var housing := MeshInstance3D.new()
		housing.name = "Housing"
		housing.mesh = box
		housing.material_override = body
		housing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		housing.position = Vector3(0.0, (BOARD_H + BOARD_LIFT + 0.1) * 0.5, -0.12)
		root.add_child(housing)
		offset += length

# Seconds each ad is held, seconds the change takes, and the delay between neighbouring panels.
func set_timing(hold: float, transition: float, stagger: float) -> void:
	for material in _materials:
		material.set_shader_parameter("hold", hold)
		material.set_shader_parameter("transition", maxf(transition, 0.05))
		material.set_shader_parameter("stagger", stagger)

# Pins the boards to a clock in seconds (tests and screenshots); a negative value goes back to real time.
func set_clock(seconds: float) -> void:
	for material in _materials:
		material.set_shader_parameter("clock_override", seconds)

# A goal makes the boards strobe; smaller moments do nothing.
func cheer(amount: float) -> void:
	if amount >= 0.9:
		_excite = 1.0
		_apply()

func advance(delta: float) -> void:
	if _excite <= 0.0:
		return
	_excite = maxf(0.0, _excite - delta * 0.18)
	_apply()

func _apply() -> void:
	for material in _materials:
		material.set_shader_parameter("excite", _excite)

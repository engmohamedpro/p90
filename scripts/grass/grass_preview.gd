# Grass look-development and validation scene (scenes/pitch/grass_preview.tscn).
#
# Cameras:   1 close-up (replay, 45 cm off the turf at the penalty spot)
#            2 player height (1.7 m, looking down the pitch)
#            3 broadcast (the gameplay gantry: 22 m up, 66 m back, 15 deg vertical lens)
# Lighting:  L toggles daylight (sun + sky) / stadium floodlights (the match's 8-light rig)
# Quality:   Q cycles low / medium / high (scripts/grass/grass_quality.gd)
# On-screen buttons do the same on a phone. The label shows FPS, CPU / GPU frame time, draw
# calls, primitives and the blade LOD state.
#
# Capture mode (needs a real GPU, not --headless):
#   godot --path . res://scenes/pitch/grass_preview.tscn -- --grass-capture[=<dir>]
# renders every camera x lighting x quality, saves PNGs and grass_report.json to <dir>
# (default user://grass_capture) with measured timings, then quits.
extends Node3D

const Stadium := preload("res://scripts/stadium.gd")
const PitchGrass := preload("res://scripts/grass/pitch_grass.gd")

const CAMERAS := ["close_up", "player_height", "broadcast"]
const LIGHTING := ["day", "floodlights"]
const TIERS := ["low", "medium", "high"]

@onready var pitch: PitchGrass = $Pitch

var cameras: Dictionary = {}
var camera_index := 0
var lighting := "floodlights"
var tier := "high"
var _env: Environment = null
var _world_env: WorldEnvironment = null
var _sun: DirectionalLight3D = null
var _floods: Array[SpotLight3D] = []
var _label: Label = null
var _capturing := false

func _ready() -> void:
	_build_cameras()
	_build_lighting()
	_build_props()
	_build_ui()
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	get_viewport().set("anisotropic_filtering_level", 3)      # 8x, as the high tier in quality.gd
	set_camera(0)
	set_lighting(lighting)
	set_tier(tier)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--grass-capture"):
			var dir := "user://grass_capture"
			if arg.contains("="):
				dir = arg.get_slice("=", 1)
			_capture_all(dir)

# ---------------------------------------------------------------- cameras

func _build_cameras() -> void:
	_add_camera("close_up", Vector3(40.4, 0.45, 1.9), Vector3(41.6, 0.0, 0.3), 42.0)
	_add_camera("player_height", Vector3(28.0, 1.7, 9.0), Vector3(44.0, 0.4, 1.0), 55.0)
	_add_camera("broadcast", Vector3(0.0, 22.0, 66.0), Vector3(8.0, 0.0, 0.0), 15.0)

func _add_camera(key: String, at: Vector3, target: Vector3, fov: float) -> void:
	var cam := Camera3D.new()
	cam.name = "Camera_" + key
	cam.fov = fov
	cam.near = 0.05 if key != "broadcast" else 1.0
	cam.far = 400.0
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	add_child(cam)
	cam.look_at_from_position(at, target, Vector3.UP)
	cameras[key] = cam

func set_camera(index: int) -> void:
	camera_index = posmod(index, CAMERAS.size())
	var cam: Camera3D = cameras[CAMERAS[camera_index]]
	cam.make_current()
	pitch.set_camera(cam)

# ---------------------------------------------------------------- lighting

func _build_lighting() -> void:
	_env = Environment.new()
	_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.tonemap_white = 4.0
	_world_env = WorldEnvironment.new()
	_world_env.environment = _env
	add_child(_world_env)
	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 120.0
	add_child(_sun)
	var look: Dictionary = Stadium.lighting_settings({})
	var rig: Array = Stadium.floodlight_rig()
	var energy := float(look.floodlight_energy)
	for i in rig.size():
		var entry: Dictionary = rig[i]
		var flood := SpotLight3D.new()
		flood.name = "Floodlight_%d" % i
		flood.light_color = Color(str(look.floodlight_color))
		flood.light_energy = energy
		flood.spot_range = float(look.floodlight_range)
		flood.spot_attenuation = float(look.floodlight_attenuation)
		flood.spot_angle = 78.0
		flood.spot_angle_attenuation = 2.5
		flood.shadow_enabled = false
		add_child(flood)
		flood.position = entry.at
		flood.look_at(entry.aim, Vector3.UP)
		_floods.append(flood)

func set_lighting(mode: String) -> void:
	lighting = mode
	var night := mode == "floodlights"
	var look: Dictionary = Stadium.lighting_settings({})
	for flood in _floods:
		flood.visible = night
	if night:
		# Same night as the match (main.gd _lighting): dark sky, weak high key light, 8 floodlights.
		_env.background_mode = Environment.BG_COLOR
		_env.background_color = Color(str(look.sky_color))
		_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		_env.ambient_light_color = Color(str(look.ambient_color))
		_env.ambient_light_energy = float(look.ambient_energy)
		_env.tonemap_exposure = float(look.exposure)
		_sun.light_color = Color(str(look.key_color))
		_sun.light_energy = float(look.key_energy)
		_sun.rotation_degrees = Vector3(-64, 205, 0)
		pitch.set_turf_parameter("flat_light", 0.14)
	else:
		# Clear afternoon: low-ish sun across the pitch so the stripes and nap read.
		var sky_material := ProceduralSkyMaterial.new()
		sky_material.sky_top_color = Color(0.36, 0.52, 0.78)
		sky_material.sky_horizon_color = Color(0.70, 0.76, 0.84)
		sky_material.ground_horizon_color = Color(0.45, 0.47, 0.42)
		var sky := Sky.new()
		sky.sky_material = sky_material
		_env.background_mode = Environment.BG_SKY
		_env.sky = sky
		_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		_env.ambient_light_energy = 0.55
		_env.tonemap_exposure = 0.95
		_sun.light_color = Color(1.0, 0.96, 0.9)
		_sun.light_energy = 1.25
		_sun.rotation_degrees = Vector3(-38, -35, 0)
		pitch.set_turf_parameter("flat_light", 0.03)

# ---------------------------------------------------------------- quality

func set_tier(tier_name: String) -> void:
	tier = tier_name
	pitch.set_quality(tier_name)

# ---------------------------------------------------------------- scale references

func _build_props() -> void:
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.95, 0.95, 0.95)
	white.roughness = 0.35
	var ball := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.11
	sphere.height = 0.22
	ball.mesh = sphere
	ball.material_override = white
	ball.position = Vector3(41.9, 0.11, 0.6)
	ball.name = "Ball"
	add_child(ball)
	# A goal (7.32 x 2.44 m) and a player-sized capsule for scale.
	for z in [-3.66, 3.66]:
		_post(Vector3(52.5, 1.22, z), Vector3(0.12, 2.44, 0.12), white)
	_post(Vector3(52.5, 2.44, 0.0), Vector3(0.12, 0.12, 7.44), white)
	var body := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.22
	capsule.height = 1.8
	body.mesh = capsule
	var kit := StandardMaterial3D.new()
	kit.albedo_color = Color(0.55, 0.08, 0.12)
	body.material_override = kit
	body.position = Vector3(44.5, 0.9, -1.5)
	body.name = "PlayerScale"
	add_child(body)

func _post(at: Vector3, size: Vector3, material: Material) -> void:
	var node := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	node.mesh = box
	node.material_override = material
	node.position = at
	add_child(node)

# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var bar := HBoxContainer.new()
	bar.position = Vector2(8, 8)
	layer.add_child(bar)
	for spec in [["Camera", func(): set_camera(camera_index + 1)],
			["Light", func(): set_lighting("day" if lighting == "floodlights" else "floodlights")],
			["Quality", func(): set_tier(TIERS[(TIERS.find(tier) + 1) % TIERS.size()])]]:
		var button := Button.new()
		button.text = spec[0]
		button.pressed.connect(spec[1])
		bar.add_child(button)
	_label = Label.new()
	_label.position = Vector2(8, 52)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 4)
	layer.add_child(_label)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1: set_camera(0)
			KEY_2: set_camera(1)
			KEY_3: set_camera(2)
			KEY_L: set_lighting("day" if lighting == "floodlights" else "floodlights")
			KEY_Q: set_tier(TIERS[(TIERS.find(tier) + 1) % TIERS.size()])

func _process(_delta: float) -> void:
	if _label == null:
		return
	var s := pitch.stats()
	var timings := measure_now()
	_label.text = "%s | %s | %s\nFPS %d  CPU %.2f ms  GPU %.2f ms\ndraw calls %d  primitives %d\nblades: %s  LOD0 %d  LOD1 %d  tufts %d  ~%d tris\nLOD0 < %.1f m, blades < %.1f m" % [
		CAMERAS[camera_index], lighting, tier,
		int(timings.fps), timings.cpu_ms, timings.gpu_ms, int(timings.draw_calls), int(timings.primitives),
		"on" if s.get("active", false) else "off", int(s.get("lod0", 0)), int(s.get("lod1", 0)),
		int(s.get("instances", 0)), int(s.get("triangles", 0)),
		float(s.get("near_distance", 0.0)), float(s.get("far_distance", 0.0))]

func measure_now() -> Dictionary:
	var rid := get_viewport().get_viewport_rid()
	return {
		"fps": Performance.get_monitor(Performance.TIME_FPS),
		"cpu_ms": RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu(),
		"gpu_ms": RenderingServer.viewport_get_measured_render_time_gpu(rid),
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
	}

# ---------------------------------------------------------------- capture

func _capture_all(dir: String) -> void:
	if _capturing:
		return
	_capturing = true
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	DirAccess.make_dir_recursive_absolute(dir)
	var report := {"renderer": RenderingServer.get_video_adapter_name(), "api": RenderingServer.get_video_adapter_api_version(),
		"viewport": get_viewport().get_visible_rect().size, "runs": []}
	for light in LIGHTING:
		set_lighting(light)
		for t in TIERS:
			set_tier(t)
			for c in CAMERAS.size():
				set_camera(c)
				for i in 20:                   # settle: shader compile, first frames
					await get_tree().process_frame
				var gpu := 0.0
				var cpu := 0.0
				var frames := 60
				var draw_calls := 0.0
				var primitives := 0.0
				var started := Time.get_ticks_usec()
				for i in frames:
					await get_tree().process_frame
					var m := measure_now()
					gpu += float(m.gpu_ms)
					cpu += float(m.cpu_ms)
					draw_calls = maxf(draw_calls, float(m.draw_calls))
					primitives = maxf(primitives, float(m.primitives))
				var wall_ms := float(Time.get_ticks_usec() - started) / 1000.0 / float(frames)
				var shot := "%s_%s_%s" % [light, t, CAMERAS[c]]
				var image := get_viewport().get_texture().get_image()
				if image != null:
					image.save_png(dir.path_join(shot + ".png"))
				var s := pitch.stats()
				report.runs.append({"name": shot, "lighting": light, "tier": t, "camera": CAMERAS[c],
					"frame_ms": wall_ms, "gpu_ms": gpu / frames, "cpu_ms": cpu / frames,
					"draw_calls": draw_calls, "primitives": primitives,
					"blade_chunks_lod0": s.get("lod0", 0), "blade_chunks_lod1": s.get("lod1", 0),
					"blade_tufts": s.get("instances", 0), "blade_triangles_est": s.get("triangles", 0)})
				print("GRASS-CAPTURE %s frame %.2f ms gpu %.2f ms draws %d prims %d" % [shot, wall_ms, gpu / frames, int(draw_calls), int(primitives)])
	var file := FileAccess.open(dir.path_join("grass_report.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(report, "  "))
	print("GRASS-CAPTURE-DONE %s" % ProjectSettings.globalize_path(dir))
	get_tree().quit(0)

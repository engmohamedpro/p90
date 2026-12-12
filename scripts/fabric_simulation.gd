extends Node
## Runtime bridge between P90's skinned kit meshes and GPU Cloth Sim.
## The solver is deliberately gated on an authored cloth mask in COLOR.a:
## COLOR.r/g remain reserved for the existing kit shader's sleeve/collar flags.

const CLOTH_WEIGHT_CHANNEL := 3 # COLOR.a; R/G are already used by kit.gdshader.
const SOLVER_SCRIPT_PATH := "res://addons/godot_gpu_cloth/src/gpu_cloth_solver.gd"
const NEAR_DISTANCE := 12.0
const MID_DISTANCE := 28.0

var _solvers: Array[Node] = []
var _active := false
var _body: Node3D
var _skeleton: Skeleton3D

func setup(body: Node3D, skeleton: Skeleton3D) -> void:
	_body = body
	_skeleton = skeleton

	if not ResourceLoader.exists(SOLVER_SCRIPT_PATH):
		_warn_once("plugin", "GPU Cloth Sim is not installed. Add the addon at addons/godot_gpu_cloth/. P90 is using its legacy cloth fallback.")
		return

	var shirt := _find_garment("polo")
	var shorts := _find_garment("jean_shorts")
	var body_mesh := _find_body_mesh()

	if shirt == null or shorts == null or body_mesh == null:
		_warn_once("mesh", "Fabric setup skipped: expected polo shirt, jean shorts and skinned body meshes were not found.")
		return

	if not _has_authored_cloth_mask(shirt) or not _has_authored_cloth_mask(shorts):
		_warn_once("mask", "Fabric solver is gated: paint cloth weights into COLOR.a on the shirt and shorts (0 = skin-attached, 1 = free hem). Current GLB has COLOR.a = 1 everywhere.")
		return

	var shirt_solver := _create_solver("ShirtClothSolver", shirt, body_mesh)
	var shorts_solver := _create_solver("ShortsClothSolver", shorts, body_mesh)
	if shirt_solver == null or shorts_solver == null:
		return

	var shirt_peers: Array[NodePath] = [NodePath("../ShortsClothSolver")]
	var shorts_peers: Array[NodePath] = [NodePath("../ShirtClothSolver")]
	shirt_solver.set("peer_cloth_solvers", shirt_peers)
	shorts_solver.set("peer_cloth_solvers", shorts_peers)

	# Configure every export before add_child(): the solver initializes GPU
	# resources in _ready(), which runs immediately when it enters the tree.
	add_child(shirt_solver)
	add_child(shorts_solver)
	_solvers = [shirt_solver, shorts_solver]
	_active = true
	_apply_lod()

func is_simulating() -> bool:
	return _active

func _process(_delta: float) -> void:
	if _active:
		_apply_lod()

func _apply_lod() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return

	var distance := camera.global_position.distance_to(_body.global_position)
	var enabled := distance <= MID_DISTANCE
	for solver in _solvers:
		if not is_instance_valid(solver):
			continue
		solver.process_mode = Node.PROCESS_MODE_INHERIT if enabled else Node.PROCESS_MODE_DISABLED
		if distance <= NEAR_DISTANCE:
			solver.set("substeps", 4)
			solver.set("solver_iterations", 5)
		else:
			solver.set("substeps", 2)
			solver.set("solver_iterations", 3)

func _create_solver(node_name: String, garment: MeshInstance3D, body_mesh: MeshInstance3D) -> Node:
	var solver_script: Script = load(SOLVER_SCRIPT_PATH)
	var solver := solver_script.new() as Node if solver_script != null else null
	if solver == null:
		_warn_once("instantiate", "GPUClothSolver class exists but could not be instantiated.")
		return null

	solver.name = node_name
	solver.set("target_mesh", _path_from_solver_to(garment))
	solver.set("skeleton", _path_from_solver_to(_skeleton))
	solver.set("cloth_weight_channel", CLOTH_WEIGHT_CHANNEL)
	solver.set("gravity", Vector3(0.0, -9.8, 0.0))
	solver.set("solver_iterations", 5)
	solver.set("substeps", 4)
	solver.set("stiffness", 0.82)
	solver.set("bend_stiffness", 0.24)
	solver.set("bending_from_topology", true)
	solver.set("damping", 0.985)
	solver.set("max_speed", 9.0)
	solver.set("max_travel_distance", 0.18)
	solver.set("body_mesh", _path_from_solver_to(body_mesh))
	solver.set("auto_collider_lod", 1)
	solver.set("auto_collider_radius_scale", 1.05)
	solver.set("body_collider_thickness", 0.012)
	solver.set("collider_friction", 0.3)
	solver.set("cloth_render_offset", 0.008)
	solver.set("peer_collider_voxel_resolution", 12)
	solver.set("enable_fishing_line", false)
	solver.set("self_collide", false)
	return solver

func _path_from_solver_to(target: Node) -> NodePath:
	return NodePath("../" + str(_body.get_path_to(target)))

func _find_garment(fragment: String) -> MeshInstance3D:
	for node in _body.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh != null and mesh.mesh.resource_name.to_lower().contains(fragment):
			return mesh
	return null

func _find_body_mesh() -> MeshInstance3D:
	for node in _body.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null:
			continue
		for surface in mesh.mesh.get_surface_count():
			var material := mesh.mesh.surface_get_material(surface)
			if material != null and (material.resource_name.to_lower().begins_with("body") or material.resource_name.to_lower().ends_with(".body")):
				return mesh
	return null

func _has_authored_cloth_mask(mesh: MeshInstance3D) -> bool:
	if mesh.mesh == null:
		return false
	var found_weights := false
	for surface in mesh.mesh.get_surface_count():
		var arrays := mesh.mesh.surface_get_arrays(surface)
		if arrays.size() <= Mesh.ARRAY_COLOR:
			continue
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		if colors.is_empty():
			continue
		var min_weight := 1.0
		var max_weight := 0.0
		for color in colors:
			min_weight = minf(min_weight, color.a)
			max_weight = maxf(max_weight, color.a)
		# A useful mask needs both anchored and free vertices. A flat alpha
		# channel silently turns the entire garment into one physical region.
		if min_weight < 0.98 and max_weight > 0.02:
			found_weights = true
		else:
			return false
	return found_weights

static var _warnings: Dictionary = {}

static func _warn_once(key: String, message: String) -> void:
	if _warnings.has(key):
		return
	_warnings[key] = true
	push_warning("[P90 Fabric] " + message)

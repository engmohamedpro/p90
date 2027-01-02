# Match presentation: runs the fixed-step simulation, interpolates it and shows
# it through an elevated sideline broadcast camera.
extends Node3D

const BroadcastCamera := preload("res://scripts/camera/broadcast_camera.gd")
const BroadcastDirector := preload("res://scripts/camera/broadcast_director.gd")
const BroadcastAudio := preload("res://scripts/broadcast_audio.gd")
const Stadium := preload("res://scripts/stadium.gd")
const PlayerView := preload("res://scripts/player_view.gd")
const MatchSim := preload("res://scripts/sim/match_sim.gd")
const Hud := preload("res://scripts/hud.gd")
const Ball := preload("res://scripts/sim/ball.gd")
const Profiler := preload("res://scripts/sim/profiler.gd")
const CompetitionManager := preload("res://scripts/competition_manager.gd")
const CareerManager := preload("res://scripts/career_manager.gd")
const UserControl := preload("res://scripts/sim/user_control.gd")
const TouchControls := preload("res://scripts/touch_controls.gd")
const Quality := preload("res://scripts/quality.gd")
const BodyDebug := preload("res://scripts/debug/body_debug.gd")

const SLOT_LABELS := {"RCB": "CB", "LCB": "CB", "RCM": "CM", "LCM": "CM", "RDM": "DM", "LDM": "DM"}
const HOME_ORDER := ["GK", "RB", "RCB", "LCB", "LB", "DM", "RCM", "LCM", "RW", "ST", "LW"]
const AWAY_ORDER := ["GK", "RB", "RCB", "LCB", "LB", "RDM", "LDM", "AM", "RW", "ST", "LW"]

var cfg: Dictionary
var meta: Dictionary
var roster: Dictionary
var sim: MatchSim
var rig: BroadcastCamera
var director: BroadcastDirector
var camera: Camera3D
var _cam_attrs: CameraAttributesPractical
var quality_tier := "high"            # see quality.gd
var env: Environment                  # kept so a quality change can switch glow, fog and grading
var _optics_rect: ColorRect           # full broadcast grade (reads the whole screen: high only)
var _vignette: TextureRect            # cheap edge darkening for the middle tier
var _labels_on := false
var body_debug: Node3D = null          # F5 body inspector (scripts/debug/body_debug.gd)
var _body_debug_i := -1                # -1 = follow the ball
var _states: Array = []               # one reusable animation-input dictionary per body
var _lod_planes: Array[Plane] = []    # camera frustum, taken once per frame
var _lod_half := 0.5
var _lod_height := 900.0
var _lod_full := 70.0
var _lod_mid := 34.0
var _stinger_rect: ColorRect
var _stinger_mat: ShaderMaterial
var _last_phase := "restart"
var audio: BroadcastAudio
var sun: DirectionalLight3D
var hud: Hud
var ball_view: Node3D                 # position and squash
var ball_skin: MeshInstance3D         # spins inside it
var ball_shadow: MeshInstance3D
var stadium: Stadium
var views: Array = []                # 22 players then the referee
var shadows: Array = []
var labels: Array = []
var match_seed := 0
var football_world: CompetitionManager
var career_manager: CareerManager
var active_competition_id := ""
var active_fixture_id := -1
var active_fixture_result_recorded := false

var speed := 1.0                    # simulation steps per physics frame; below 1 = slow motion
var _speed_acc := 0.0               # fractional-step accumulator for slow motion
var paused := false
var play_mode := false               # a person plays team 0 (on-screen controls)
var touch: TouchControls
var _user_arrow: Sprite3D
var close_camera := false

var _prev := PackedVector2Array()
var _prev_face := PackedVector2Array()
var _ball_prev := Vector3.ZERO
var _impact_seen := 0
var _net_seen := 0
var _squash := 0.0                    # how flat the ball is pressed, 0..0.14
var _squash_axis := Vector3.UP
var _shown_vel := Vector3.ZERO
var _tracked := PackedVector3Array()
var prof = null                      # Profiler while the F3 overlay is on
var _sub_seen: Array = []             # sub_serial last shown per player
var camera_mode := 0 # 0 TV, 1 close, 2 tactical
var replaying := false
var _replay_frames: Array[Dictionary] = []
var _replay_index := 0.0
var _replay_capture_time := 0.0
var _replay_duration := 5.0
const SUB_SKINS := [[1.0, 1.0, 1.0], [0.95, 0.9, 0.86], [0.9, 0.82, 0.76], [0.78, 0.66, 0.58], [0.62, 0.5, 0.42], [0.5, 0.4, 0.34]]

func _ready() -> void:
        # Only the stadium ambience recording is played during the match.
        play_mode = OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()
        cfg = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
        meta = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
        roster = JSON.parse_string(FileAccess.get_file_as_string("res://data/roster.json"))
        # P90 Quick Match integration: when a session is armed, its generated cfg and
        # roster (real club names, real players from the shipped squad database) replace
        # the demo data. Without a session the engine behaves exactly like the original
        # standalone project.
        var session := get_node_or_null("/root/MatchSession")
        if session != null and session.active:
                cfg = session.consume_cfg(cfg)
                roster = session.consume_roster(roster)
                play_mode = true           # Quick Match is player vs computer: the user plays the home side (team 0)
                DisplayServer.screen_set_orientation(DisplayServer.SCREEN_LANDSCAPE)
        football_world = CompetitionManager.new()
        var world_data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/football_world.json"))
        football_world.setup(world_data)
        quality_tier = Quality.choose(cfg.graphics)
        stadium = Stadium.new()
        add_child(stadium)
        stadium.build(int(cfg.tuning.seed), cfg.get("environment", {}), Quality.crowd_budget(quality_tier, int(cfg.graphics.get("crowd_instances", 0))))
        sun = _lighting()
        match_seed = _next_seed()
        _new_sim()
        career_manager = CareerManager.new()
        career_manager.setup(football_world, "falcons_fc")
        career_manager.seed_squads_from_match(sim.players)
        _spawn()
        _ball()
        rig = BroadcastCamera.new(cfg.camera)
        director = BroadcastDirector.new()
        camera = Camera3D.new()
        camera.keep_aspect = Camera3D.KEEP_HEIGHT
        camera.near = 1.0
        camera.far = 400.0
        _cam_attrs = CameraAttributesPractical.new()
        _cam_attrs.dof_blur_far_enabled = false
        _cam_attrs.dof_blur_far_distance = 22.0
        _cam_attrs.dof_blur_far_transition = 14.0
        _cam_attrs.dof_blur_amount = 0.06
        camera.attributes = _cam_attrs
        add_child(camera)
        _setup_broadcast_optics()
        _setup_stinger()
        audio = BroadcastAudio.new()
        add_child(audio)
        hud = Hud.new()
        add_child(hud)
        hud.setup(self)
        touch = TouchControls.new()
        add_child(touch)
        touch.setup(self)
        set_play_mode(play_mode)
        apply_quality(quality_tier, false)
        render(0.0, 1.0)

# Apply a quality tier (quality.gd): resolution, anti-aliasing, shadows, post-processing, lights,
# turf shader, player materials and the crowd. Safe to call at any time.
func apply_quality(tier: String, rebuild_crowd: bool = true) -> void:
        if not Quality.PRESETS.has(tier):
                tier = "high"
        quality_tier = tier
        var q: Dictionary = Quality.PRESETS[tier]
        var look: Dictionary = Stadium.lighting_settings(cfg.get("environment", {}))
        var viewport := get_viewport()
        viewport.set("msaa_3d", int(q.msaa))
        viewport.set("anisotropic_filtering_level", int(q.aniso))
        viewport.scaling_3d_scale = float(q.scale)
        # Below full resolution, FSR 1.0 upscales and sharpens instead of a soft bilinear stretch.
        var fsr := str(q.get("upscale", "bilinear")) == "fsr" and float(q.scale) < 1.0
        viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if fsr else Viewport.SCALING_3D_MODE_BILINEAR
        viewport.fsr_sharpness = 0.2
        Engine.max_fps = int(q.fps)
        sun.shadow_enabled = bool(q.shadows)
        sun.directional_shadow_max_distance = minf(float(q.shadow_distance), float(cfg.graphics.shadow_distance))
        RenderingServer.directional_shadow_atlas_set_size(int(q.shadow_atlas), true)
        if env != null:
                env.glow_enabled = bool(q.glow) and float(look.glow) > 0.0
                env.adjustment_enabled = bool(q.adjust)
                env.fog_enabled = bool(q.fog) and float(look.haze) > 0.0
        if _optics_rect != null:
                _optics_rect.visible = int(q.grade) == 2
        if _vignette != null:
                _vignette.visible = int(q.grade) == 1
        stadium.set_floodlight_count(int(q.floodlights))
        stadium.set_pitch_lite(bool(q.lite_pitch))
        stadium.set_grass_quality(tier)
        if rebuild_crowd:
                stadium.set_crowd_budget(Quality.crowd_budget(tier, int(cfg.graphics.get("crowd_instances", 0))))
        for view in views:
                view.set_lite(bool(q.lite_players))
                view.set_shadows_allowed(bool(q.get("player_shadows", true)))
        if hud != null:
                hud.refresh_quality()
        if touch != null:
                touch.refresh()

# The HUD button and the touch GFX button: low -> medium -> high -> low. The choice is remembered.
func cycle_quality() -> void:
        apply_quality(Quality.next(quality_tier))
        Quality.save(quality_tier)

# Phase 12: load a scheduled competition fixture into the existing match simulation.
# Phase 13: public career entry points. Career data is persisted separately from match presentation.
func start_manager_career(club_id: String, manager_name: String = "New Manager") -> bool:
        return career_manager != null and career_manager.select_manager_club(club_id, manager_name)

func start_player_career(player_id: String, club_id: String, objective: String = "Become a first-team regular") -> bool:
        return career_manager != null and career_manager.start_player_career(player_id, club_id, objective)

func save_career(path: String = "user://career_save.json") -> bool:
        return career_manager != null and career_manager.save_state(path)

func load_career(path: String = "user://career_save.json") -> bool:
        return career_manager != null and career_manager.load_state(path)

func start_competition_fixture(competition_id: String, fixture_id: int) -> bool:
        var competition: Dictionary = football_world.get_competition(competition_id)
        if competition.is_empty(): return false
        for fixture in competition.get("fixtures", []):
                if int(fixture.get("id", -1)) != fixture_id or bool(fixture.get("played", false)): continue
                var home_team: Dictionary = football_world.get_team(String(fixture.home_id))
                var away_team: Dictionary = football_world.get_team(String(fixture.away_id))
                if home_team.is_empty() or away_team.is_empty(): return false
                cfg = cfg.duplicate(true)
                for team_index in 2:
                        var source: Dictionary = home_team if team_index == 0 else away_team
                        cfg.teams[team_index].name = String(source.get("name", cfg.teams[team_index].name))
                        var formation_name := String(source.get("formation", cfg.teams[team_index].formation))
                        if cfg.formations.has(formation_name): cfg.teams[team_index].formation = formation_name
                cfg["knockout"] = String(competition.get("format", "league")) == "knockout"
                active_competition_id = competition_id
                active_fixture_id = fixture_id
                active_fixture_result_recorded = false
                restart_match()
                return true
        return false

# Call once the simulation reaches fulltime; safe to call repeatedly.
func record_active_competition_result() -> bool:
        if active_competition_id.is_empty() or active_fixture_id < 0 or active_fixture_result_recorded or sim == null:
                return false
        if sim.phase != "fulltime": return false
        var match_stats: Dictionary = {"home": sim.stats[0].duplicate(true), "away": sim.stats[1].duplicate(true)}
        var winner_id := ""
        if sim.shootout_winner >= 0:
                for fixture in football_world.get_competition(active_competition_id).get("fixtures", []):
                        if int(fixture.get("id", -1)) == active_fixture_id:
                                winner_id = String(fixture.home_id) if sim.shootout_winner == 0 else String(fixture.away_id)
        var recorded := football_world.record_result(active_competition_id, active_fixture_id, int(sim.score[0]), int(sim.score[1]), match_stats, winner_id)
        active_fixture_result_recorded = recorded
        return recorded

# A new match every time. tuning.fixed_seed replays one match over and over, for debugging.
func _next_seed() -> int:
        if bool(cfg.tuning.get("fixed_seed", false)):
                return int(cfg.tuning.seed)
        var source := RandomNumberGenerator.new()
        source.randomize()
        return source.randi()

func _new_sim() -> void:
        sim = MatchSim.new()
        if play_mode:
                cfg["opening_team"] = 0        # the person's side kicks the match off
        else:
                cfg.erase("opening_team")
        sim.setup(cfg, meta, match_seed)
        sim.prof = prof
        sim.user = UserControl.new()
        sim.user.team = 0
        sim.user.enabled = play_mode
        _last_phase = sim.phase
        _impact_seen = 0
        _net_seen = 0
        for i in _sub_seen.size():
                _sub_seen[i] = 0
        _remember()

# Hand team 0 to a person (on-screen controls) or back to the AI.
func set_play_mode(on: bool) -> void:
        play_mode = on
        if sim != null and sim.user != null:
                sim.user.enabled = on
                if not on:
                        sim.user.active_id = -1
        if touch != null:
                touch.set_enabled(on)
        if on and hud != null and speed != 1:
                hud.set_speed(0)           # nobody plays at 8x

# A slim yellow pin, point down, with a dark rim so it reads against grass and kits. The same
# size on screen at any distance. Drawn large and shrunk through mipmaps to stay smooth.
func _pin_marker() -> Sprite3D:
        const W := 32
        const H := 56
        const RIM := 2.6                 # outline, texture pixels
        const SCREEN_HEIGHT := 0.0062    # fraction of the camera's unit plane
        var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
        var tip := Vector2(W * 0.5, H - 1.0)
        var left := Vector2(1.0, 1.0)
        var right := Vector2(W - 1.0, 1.0)
        var shape := PackedVector2Array([left, right, tip])
        for y in H:
                for x in W:
                        var at := Vector2(x + 0.5, y + 0.5)
                        if not Geometry2D.is_point_in_polygon(at, shape):
                                img.set_pixel(x, y, Color(0.05, 0.05, 0.05, 0.0))
                                continue
                        var edge := INF
                        for k in 3:
                                edge = minf(edge, at.distance_to(Geometry2D.get_closest_point_to_segment(at, shape[k], shape[(k + 1) % 3])))
                        img.set_pixel(x, y, Color(0.05, 0.05, 0.05) if edge < RIM else Color(1.0, 0.92, 0.1))
        img.generate_mipmaps()
        var pin := Sprite3D.new()
        pin.texture = ImageTexture.create_from_image(img)
        pin.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
        pin.billboard = BaseMaterial3D.BILLBOARD_ENABLED
        pin.fixed_size = true
        pin.no_depth_test = true
        pin.shaded = false
        pin.pixel_size = SCREEN_HEIGHT / H
        return pin

# A tiny arrow over the player being controlled.
func _update_user_marker() -> void:
        if _user_arrow == null:
                _user_arrow = _pin_marker()
                add_child(_user_arrow)
        var id: int = sim.user.active_id if (sim.user != null and sim.user.enabled) else -1
        _user_arrow.visible = id >= 0
        if id >= 0:
                var at: Vector3 = views[id].position
                _user_arrow.position = Vector3(at.x, 2.2, at.z)

func restart_match() -> void:
        match_seed = _next_seed()
        replaying = false
        _replay_frames.clear()
        if director != null:
                director.reset()
        _new_sim()
        hud.reset()

# Rig space to Godot space (Godot's camera looks down -Z).
func world(p: Vector3) -> Vector3:
        return Vector3(p.x, p.y, -p.z)

func _ground(p: Vector2, y: float = 0.0) -> Vector3:
        return Vector3(p.x, y, -p.y)

# One atmosphere: a Champions League night match. The floodlights themselves are built
# in stadium.gd; this sets the night air, the colour grade and the single shadow caster.
# Tuning lives in data/match.json > environment > lighting.
func _lighting() -> DirectionalLight3D:
        var look: Dictionary = Stadium.lighting_settings(cfg.get("environment", {}))
        var environment := Environment.new()
        environment.background_mode = Environment.BG_COLOR
        environment.background_color = Color(str(look.sky_color))
        environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
        environment.ambient_light_color = Color(str(look.ambient_color))
        environment.ambient_light_energy = float(look.ambient_energy)
        # TV look: ACES tone mapping for rich floodlight roll-off, plus slight broadcast contrast & saturation.
        environment.tonemap_mode = Environment.TONE_MAPPER_ACES
        environment.tonemap_white = 4.0
        environment.tonemap_exposure = float(look.exposure)
        environment.adjustment_enabled = true
        environment.adjustment_contrast = float(look.contrast)
        environment.adjustment_saturation = float(look.saturation)
        # Only the lamps, boards and flashes (HDR values above the threshold) bloom, not the lit pitch or white shirts.
        environment.glow_enabled = float(look.glow) > 0.0
        environment.glow_intensity = float(look.glow)
        environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
        environment.glow_hdr_threshold = 1.45
        # Thin night haze: the far stands sit back a little behind the pitch.
        environment.fog_enabled = float(look.haze) > 0.0
        environment.fog_light_color = Color("0c1426")
        environment.fog_density = float(look.haze)
        env = environment
        var holder := WorldEnvironment.new()
        holder.environment = environment
        add_child(holder)
        # The floodlights are not shadow casters (too costly), so this one light stands in for them:
        # high and weak, so shadows stay soft and short like the many overlapping shadows on TV.
        var light := DirectionalLight3D.new()
        light.light_color = Color(str(look.key_color))
        light.light_energy = float(look.key_energy)
        light.rotation_degrees = Vector3(-64, 205, 0)
        light.shadow_enabled = true
        light.light_angular_distance = 0.7
        light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
        light.directional_shadow_max_distance = cfg.graphics.shadow_distance
        # Tight bias keeps boot shadows grounded at broadcast gantry distance.
        light.shadow_bias = 0.02
        light.shadow_normal_bias = 0.35
        add_child(light)
        return light

func _setup_broadcast_optics() -> void:
        var layer := CanvasLayer.new()
        layer.name = "BroadcastOptics"
        layer.layer = 0
        add_child(layer)
        var rect := ColorRect.new()
        rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
        rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        var shader := Shader.new()
        shader.code = """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
void fragment() {
        vec3 c = texture(screen_tex, SCREEN_UV).rgb;
        // Gentle LaLiga/beIN broadcast grading: lift deep shadow toe slightly, warm-neutral midtones,
        // cool-clean highlight roll-off, and slightly restrained natural saturation.
        c = pow(max(c, vec3(0.0)), vec3(0.985));
        c = c * vec3(1.015, 1.005, 0.985) + vec3(0.008, 0.009, 0.012);
        float lum = dot(c, vec3(0.2126, 0.7152, 0.0722));
        // Soft broadcast highlight compression & restrained saturation.
        c = mix(vec3(lum), c, 0.93);
        c = mix(c, smoothstep(0.0, 1.0, c), 0.14);
        // Subtle broadcast lens vignette.
        vec2 p = (UV - 0.5) * vec2(1.0, 0.76);
        float vig = smoothstep(0.48, 1.02, length(p));
        c *= 1.0 - vig * 0.14;
        COLOR = vec4(clamp(c, vec3(0.0), vec3(1.0)), 1.0);
}
"""
        var mat := ShaderMaterial.new()
        mat.shader = shader
        rect.material = mat
        layer.add_child(rect)
        _optics_rect = rect
        # The grade above has to read the whole finished frame (a full-screen copy each frame), which a
        # weak GPU cannot afford. The middle tier gets just the edge darkening, as a plain blended image.
        var edge := Gradient.new()
        edge.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
        edge.colors = PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0.34)])
        var edge_texture := GradientTexture2D.new()
        edge_texture.gradient = edge
        edge_texture.fill = GradientTexture2D.FILL_RADIAL
        edge_texture.fill_from = Vector2(0.5, 0.5)
        edge_texture.fill_to = Vector2(1.0, 0.5)
        edge_texture.width = 128
        edge_texture.height = 128
        _vignette = TextureRect.new()
        _vignette.texture = edge_texture
        _vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
        _vignette.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        _vignette.stretch_mode = TextureRect.STRETCH_SCALE
        _vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        _vignette.visible = false
        layer.add_child(_vignette)

func _setup_stinger() -> void:
        var layer := CanvasLayer.new()
        layer.name = "BroadcastStinger"
        layer.layer = 2
        add_child(layer)
        _stinger_rect = ColorRect.new()
        _stinger_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
        _stinger_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        _stinger_rect.visible = false
        var shader := Shader.new()
        shader.code = """
shader_type canvas_item;
uniform float progress : hint_range(0.0, 1.0) = 0.0;
void fragment() {
        float diag = UV.x * 0.78 + UV.y * 0.22;
        float head = progress * 1.45;
        float tail = head - 0.42;
        float in_band = smoothstep(tail - 0.03, tail, diag) * (1.0 - smoothstep(head, head + 0.03, diag));
        float gold_edge = smoothstep(head - 0.045, head - 0.015, diag) * (1.0 - smoothstep(head - 0.005, head + 0.01, diag));
        float white_trim = smoothstep(tail, tail + 0.015, diag) * (1.0 - smoothstep(tail + 0.025, tail + 0.04, diag));
        vec3 purple = vec3(0.22, 0.05, 0.36);
        vec3 gold = vec3(0.96, 0.78, 0.24);
        vec3 col = mix(purple, gold, clamp(gold_edge * 1.4, 0.0, 1.0));
        col = mix(col, vec3(1.0), clamp(white_trim, 0.0, 1.0));
        float alpha = clamp(in_band * 0.94 + gold_edge * 0.95, 0.0, 1.0);
        COLOR = vec4(col, alpha);
}
"""
        _stinger_mat = ShaderMaterial.new()
        _stinger_mat.shader = shader
        _stinger_rect.material = _stinger_mat
        layer.add_child(_stinger_rect)

# sim player id -> roster key (the asset list is ordered by slot).
func roster_key(p) -> String:
        var order: Array = HOME_ORDER if p.team == 0 else AWAY_ORDER
        return "%s_%d" % ["home" if p.team == 0 else "away", order.find(p.slot)]

# Every body is created once here; nothing is instantiated during play.
func _spawn() -> void:
        var blob := _player_contact_shadow()
        var kits := Kits.build(cfg.teams[0], cfg.teams[1])
        for i in 25:
                var p = sim.person(i)
                var key := roster_key(p) if i < 22 else "referee"
                var entry: Dictionary = roster[key]
                var view := PlayerView.new()
                add_child(view)
                # Real CMU locomotion: data/match.json > cm_mocap must be assigned
                # before setup() picks the model variant.
                view.cm_mocap = cfg.get("cm_mocap", {})
                view.is_referee = i >= 22
                view.setup(entry.avatar, load("res://textures/%s.png" % key), cfg.locomotion, meta, p.is_gk, i * 0.381966)
                var kit_key := "referee"
                if i < 22:
                        kit_key = ("gk_" if p.is_gk else "") + ("home" if p.team == 0 else "away")
                var kit: Dictionary = kits[kit_key].duplicate(true)
                if kit_key != "referee":
                        kit.boots = Kits.boots_for(i, p.is_gk)
                view.set_kit(kit)
                _apply_identity(view, p, key, entry, 0)
                view.set_procedural(cfg.get("procedural_locomotion", {}))
                if i >= 23:
                        view.attach_flag()
                views.append(view)
                _sub_seen.append(0)
                var contact := MeshInstance3D.new()
                contact.mesh = blob
                contact.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
                add_child(contact)
                shadows.append(contact)
                var label := Label3D.new()
                label.text = _label_text(p) if i < 22 else ""
                label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
                label.fixed_size = true
                label.pixel_size = 0.0004
                label.font_size = 36
                label.outline_size = 10
                label.no_depth_test = true
                label.modulate = Color(1, 1, 1) if p.team == 0 else Color(1.0, 0.82, 0.3)
                label.visible = false
                add_child(label)
                labels.append(label)

func _label_text(p) -> String:
        return "%d %s" % [p.number, SLOT_LABELS.get(p.slot, p.slot)]

# Build and body of a slot's current occupant. A substitute (serial > 0) is a
# different person: own height, build, stride, skin tone and shirt number, from a
# seed that depends only on the slot and the serial so replays stay identical.
# The kit texture is shared, so the printed number on the shirt does not change.
#
# Scale: the model is scaled uniformly (a person is not stretched taller and left as
# thin), so that its real height in metres is exactly `stature`. That is the role's
# `height` ratio (and the player's own variation, both set in the simulation) times
# the reference stature, divided by the avatar's native height. The ratio is the one
# the simulation uses for reach, so what is drawn and what is played agree.
func _apply_identity(view, p, key: String, entry: Dictionary, serial: int) -> void:
        var anthropometry: Dictionary = cfg.get("anthropometry", {})
        var reference: float = float(anthropometry.get("reference_height_m", 1.82))
        var native: float = float(anthropometry.get("avatar_height_m", {}).get(str(entry.avatar), reference))
        var stature: float = reference * float(p.r.get("height", 1.0))
        if key == "referee":
                stature = float(anthropometry.get("referee_height_m", 1.8))
        var rnd := RandomNumberGenerator.new()
        rnd.seed = hash(key) + 11 + serial * 7919
        var tall: float = stature / native
        var mass: float = float(p.r.get("mass", 74.0))
        var bmi: float = mass / maxf(1.0, stature * stature)           # footballers run about 21 to 26
        # Overall frame width follows build; the muscle, waist and face blend shapes do the rest.
        var build: float = clampf(1.0 + (bmi - 23.3) * 0.012 + rnd.randf_range(-0.015, 0.015), 0.95, 1.06)
        view.scale = Vector3(tall * build, tall, tall * build)
        if key == "referee":
                view.set_kit_identity(-1, "", "", "")
        else:
                var club: String = str(cfg.teams[p.team].get("name", ""))
                view.set_kit_identity(int(p.number), Kits.shirt_name(str(entry.get("name", ""))), Kits.crest_initials(club), Kits.sponsor_for(club))
        view.gait_rate = rnd.randf_range(0.94, 1.06)
        # Humans differ in flexibility; the roster can pin a value, otherwise it is seeded
        # per slot+serial so replays stay identical. Presentation only.
        view.flexibility = clampf(float(entry.get("flexibility", rnd.randf_range(0.94, 1.06))), 0.85, 1.15)
        view.head_scale = rnd.randf_range(0.93, 0.98)
        view.run_lean = rnd.randf_range(0.02, 0.10)
        view.arm_carry = rnd.randf_range(-0.08, 0.12)
        var skin: Array = entry.get("skin", [1, 1, 1])
        if serial > 0:
                skin = SUB_SKINS[rnd.randi() % SUB_SKINS.size()]
        view.set_skin(Color(skin[0], skin[1], skin[2]))
        view.set_body(_body_spec(p, rnd, skin, bmi, str(entry.avatar)))

# Hair colour odds by skin tone (the head texture is tinted by the skin, so a pale tone
# with dark hair and a dark tone with blond hair would both come out wrong).
const HAIR_ODDS := {
        "dark": [["black", 0.62], ["dark", 0.30], ["brown", 0.08]],
        "mid": [["black", 0.30], ["dark", 0.32], ["brown", 0.25], ["chestnut", 0.10], ["blond", 0.03]],
        "light": [["black", 0.12], ["dark", 0.22], ["brown", 0.27], ["chestnut", 0.17], ["blond", 0.16], ["ginger", 0.06]],
}

# One player's body and haircut from what the simulation knows of him. Strength and
# build give the muscle, build and stamina the waist (a fit athlete is tight there),
# and the rest is a stable personal roll, so the same slot and serial always look alike.
func _body_spec(p, rnd: RandomNumberGenerator, skin: Array, bmi: float, avatar: String) -> Dictionary:
        var physical: Dictionary = p.physical
        var strength: float = float(physical.get("strength", p.r.get("strength", 0.65)))
        var stamina: float = float(physical.get("stamina", 0.72))
        var spec := {
                "muscle": clampf(0.1 + (strength - 0.65) * 1.6 + (bmi - 23.2) * 0.12 + rnd.randf_range(-0.1, 0.1), -0.45, 0.7),
                "waist": clampf(-0.45 + (bmi - 23.0) * 0.22 - (stamina - 0.72) * 1.2 + rnd.randf_range(-0.12, 0.12), -0.7, 0.55),
                "face_slim": clampf(0.55 + (23.2 - bmi) * 0.12 + rnd.randf_range(-0.25, 0.25), 0.0, 1.0),
                "head_small": rnd.randf_range(0.4, 0.9),
                "stamina": stamina,
        }
        var tone: float = float(skin[0])
        var odds: Array = HAIR_ODDS["dark" if tone < 0.7 else ("mid" if tone < 0.93 else "light")]
        var roll := rnd.randf()
        var colour: String = odds[0][0]
        for entry in odds:
                if roll < float(entry[1]):
                        colour = entry[0]
                        break
                roll -= float(entry[1])
        spec["hair"] = colour
        # Cut: the avatar's own style, a medium cut or a close crop. The long-haired
        # avatar only has the two ends (its hair cards cannot be half cut).
        var cut := rnd.randf()
        var crop := 0.0
        if avatar == "03":
                crop = 0.0 if cut < 0.35 else rnd.randf_range(0.85, 1.0)
        else:
                crop = 0.0 if cut < 0.30 else (rnd.randf_range(0.35, 0.6) if cut < 0.6 else rnd.randf_range(0.85, 1.0))
        spec["hair_crop"] = crop
        if crop > 0.8 and rnd.randf() < (0.22 if tone < 0.7 else 0.12):
                spec["shaved"] = true
        return spec

# How worn out a player looks, 0 fresh .. 1 at the simulation's fatigue limit.
func _tiredness(p) -> float:
        return clampf(float(p.fatigue) / maxf(0.001, float(cfg.tuning.get("fatigue_max", 0.16))), 0.0, 1.0)

# Level of detail from the size a player has on screen (pixels tall), with some
# hysteresis. Anyone near the ball, anyone on the ball, and every keeper in action
# always get full detail, so the part of the picture that matters never degrades.
func _detail_for(i: int, p, at: Vector2) -> int:
        var view = views[i]
        var near_ball: bool = at.distance_to(sim.ball.ground()) < 12.0
        if near_ball or sim.ball.owner == p.id or p.action != "" or p.celebrate or p.down():
                return 0
        if not _in_view(_ground(at, 1.8)) and not _in_view(_ground(at, 0.0)):
                return 2
        var distance := camera.position.distance_to(_ground(at, 0.9))
        var pixels := 1.8 / maxf(0.01, 2.0 * distance * _lod_half) * _lod_height
        var full := _lod_full
        var mid := _lod_mid
        # Hysteresis: a level is left only when the size is clearly past its limit.
        var current: int = view.detail
        var up_full: float = full * (1.1 if current > 0 else 0.9)
        var up_mid: float = mid * (1.1 if current > 1 else 0.9)
        if pixels >= up_full:
                return 0
        if pixels >= up_mid:
                return 1
        return 2

# What _detail_for needs from the camera and the config, read once per frame. Camera3D's
# is_position_in_frustum rebuilds the six frustum planes on every call, which was two
# rebuilds per player per frame.
func _prepare_lod() -> void:
        _lod_planes = camera.get_frustum()
        _lod_half = tan(deg_to_rad(camera.fov) * 0.5)
        _lod_height = get_viewport().get_visible_rect().size.y
        _lod_full = float(cfg.graphics.get("lod_full_px", 70))
        _lod_mid = float(cfg.graphics.get("lod_mid_px", 34))

func _in_view(point: Vector3) -> bool:
        for plane in _lod_planes:
                if plane.is_point_over(point):
                        return false
        return true

# Re-roll the look of any slot whose occupant changed since it was last drawn.
func _refresh_substitutes() -> void:
        for i in 22:
                var p = sim.players[i]
                if p.sub_serial == _sub_seen[i]:
                        continue
                _sub_seen[i] = p.sub_serial
                var key := roster_key(p)
                _apply_identity(views[i], p, key, roster[key], p.sub_serial)
                views[i].set_procedural(cfg.get("procedural_locomotion", {}))
                sim.feet.refresh_body(sim, p, cfg)
                labels[i].text = _label_text(p)

# The close view narrows the lens limits, so the rig still keeps the ball in shot.
func set_close_camera(on: bool) -> void:
        close_camera = on
        camera_mode = 1 if on else 0
        rig.set_lens(0.58 if on else 1.0)

func cycle_camera_mode() -> void:
        camera_mode = (camera_mode + 1) % 3
        close_camera = camera_mode == 1
        rig.set_lens(0.58 if close_camera else 1.0)

func set_labels(on: bool) -> void:
        _labels_on = on
        for i in 22:
                labels[i].visible = on

# Four-lobe stadium floodlight shadow cluster + core foot grounding under each player.
func _player_contact_shadow() -> PlaneMesh:
        const SZ := 64
        var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
        var dirs := [
                Vector2(0.84, 0.54).normalized(),
                Vector2(-0.84, 0.54).normalized(),
                Vector2(0.84, -0.54).normalized(),
                Vector2(-0.84, -0.54).normalized(),
        ]
        for y in SZ:
                for x in SZ:
                        var p := Vector2((float(x) + 0.5) / float(SZ) * 2.0 - 1.0, (float(y) + 0.5) / float(SZ) * 2.0 - 1.0)
                        var core := exp(-p.dot(p) * 14.0) * 0.42
                        var cross := 0.0
                        for d in dirs:
                                var along: float = p.dot(d)
                                var perp: float = absf(p.x * (-d.y) + p.y * d.x)
                                if along > -0.1:
                                        var lobe := exp(-pow((along - 0.34) / 0.32, 2.0) - pow(perp / 0.16, 2.0))
                                        cross += lobe * 0.17
                        var alpha := clampf(core + cross, 0.0, 0.52)
                        img.set_pixel(x, y, Color(0.0, 0.02, 0.01, alpha))
        img.generate_mipmaps()
        var tex := ImageTexture.create_from_image(img)
        var material := StandardMaterial3D.new()
        material.albedo_texture = tex
        material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
        material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
        material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
        var quad := PlaneMesh.new()
        quad.size = Vector2(1.75, 1.45)
        quad.material = material
        return quad

# Soft blob under the ball: tight contact shadow that scales with height.
func _contact_shadow() -> PlaneMesh:
        var gradient := Gradient.new()
        gradient.set_color(0, Color(0, 0, 0, 0.45))
        gradient.set_color(1, Color(0, 0, 0, 0.0))
        var texture := GradientTexture2D.new()
        texture.gradient = gradient
        texture.fill = GradientTexture2D.FILL_RADIAL
        texture.fill_from = Vector2(0.5, 0.5)
        texture.fill_to = Vector2(1.0, 0.5)
        var material := StandardMaterial3D.new()
        material.albedo_texture = texture
        material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
        material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
        var quad := PlaneMesh.new()
        quad.size = Vector2(0.9, 0.9)
        quad.material = material
        return quad

# A regulation size 5 ball; the panels are drawn by its shader so spin shows.
func _ball() -> void:
        var material := ShaderMaterial.new()
        material.shader = preload("res://shaders/ball.gdshader")
        var sphere := SphereMesh.new()
        sphere.radius = Ball.R
        sphere.height = Ball.R * 2.0
        sphere.radial_segments = 48
        sphere.rings = 24
        sphere.material = material
        ball_view = Node3D.new()
        add_child(ball_view)
        ball_skin = MeshInstance3D.new()
        ball_skin.mesh = sphere
        ball_view.add_child(ball_skin)
        ball_shadow = MeshInstance3D.new()
        ball_shadow.mesh = _contact_shadow()
        ball_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        add_child(ball_shadow)

func _remember() -> void:
        _prev.resize(25)
        _prev_face.resize(25)
        for i in 25:
                var p = sim.person(i)
                _prev[i] = p.pos
                _prev_face[i] = p.face
        _ball_prev = sim.ball.pos

# Simulation: fixed 1/30 s steps; never reads rendered transforms.
# speed >= 1 runs that many whole steps per physics frame; speed < 1 is debug
# slow motion: the accumulator runs a step every 1/speed physics frames, so the
# fixed step itself never changes and the simulation stays deterministic.
func _physics_process(dt: float) -> void:
        if not paused and not replaying:
                if speed >= 1.0:
                        _speed_acc = 0.0
                        tick(dt, int(speed))
                else:
                        _speed_acc += speed
                        if _speed_acc >= 1.0:
                                tick(dt, 1)
                                _speed_acc -= 1.0

func tick(dt: float, steps: int) -> void:
        for i in steps:
                if i == steps - 1:
                        _remember()
                if prof:
                        prof.begin("sim step")
                sim.step(dt)
                if sim.phase != _last_phase:
                        if director != null:
                                director.on_phase_changed(_last_phase, sim, views, ball_view.global_position)
                        _last_phase = sim.phase
                if sim.phase == "fulltime":
                        record_active_competition_result()
                if prof:
                        prof.end("sim step")
                for e in sim.events:
                        hud.event(e[0], e[1])
                        if director != null:
                                director.on_event(e[0], sim, views, ball_view.global_position)
                        if e[0] == "goal":
                                stadium.cheer(1.0)
                        elif e[0] in ["post", "save"]:
                                stadium.cheer(0.45)
                                if e[0] == "post":
                                    stadium.ripple(ball_view.global_position, 9.0)     # the frame shakes the cords
                        elif e[0] == "half":
                                stadium.cheer(0.25)
                sim.events.clear()
                if replaying:
                        break

func _process(delta: float) -> void:
        if director != null and _stinger_rect != null:
                if replaying and director.stinger_t >= 0.0:
                        director.stinger_t += delta * 2.4
                        if director.stinger_t >= 1.0:
                                director.stinger_t = -1.0
                var active := director.stinger_t >= 0.0
                _stinger_rect.visible = active
                if _stinger_rect.visible:
                        _stinger_mat.set_shader_parameter("progress", clampf(director.stinger_t, 0.0, 1.0))
        if replaying:
                _advance_goal_replay(delta)
                return
        var a := 1.0 if paused else _sim_fraction()
        if prof:
                prof.begin("render()")
        render(0.0 if paused else delta * speed, a)
        if prof:
                prof.end("render()")
                prof.add("frame", delta * 1000.0)
        if director != null and director.step(delta, sim, views, ball_view.global_position, camera_mode):
                start_goal_replay()
        if body_debug != null and hud != null:
                hud.set_body_debug_text(body_debug.update_and_readout(sim, views, _body_debug_target()))

# Interpolation towards the next executed simulation step. At whole speeds
# that is the engine's own physics fraction (the last of N steps just ran, so
# one step spans the tick). In slow motion the next step is several physics
# frames away, so progress is the accumulator plus this tick's share.
func _sim_fraction() -> float:
        var f := Engine.get_physics_interpolation_fraction()
        if speed >= 1.0:
                return f
        return clampf(_speed_acc + f * speed, 0.0, 0.999)

# An outfield defender within a few metres of the opposing ball carrier jockeys him (the captured defending stance).
func _pressing(i: int, p, at: Vector2) -> bool:
        if i >= 22 or p.is_gk or sim.phase != "play" or sim.ball.owner < 0 or sim.ball.held or p.action != "":
                return false
        var owner = sim.players[sim.ball.owner]
        return owner.team != p.team and at.distance_to(owner.pos) < 4.5

# Keep a short rolling visual buffer at 30 Hz. It records presentation transforms only;
# the authoritative simulation state is never rewound or modified.
func _capture_replay_frame(delta: float) -> void:
        _replay_capture_time += delta
        if _replay_capture_time < (1.0 / 30.0) or camera == null:
                return
        _replay_capture_time = 0.0
        var transforms: Array[Transform3D] = []
        var states: Array[Dictionary] = []
        var shown_ball := ball_view.global_position
        for i in 25:
                var p = sim.person(i)
                transforms.append(views[i].global_transform)
                var holding: bool = i < 22 and sim.ball.held and sim.ball.owner == p.id
                states.append({
                        "velocity": p.vel,
                        "face": p.face,
                        "alert": 0.0,
                        "holding": holding,
                        "action": p.action,
                        "serial": p.act_serial,
                        "action_time": p.act_t * p.act_rate,
                        "action_rate": p.act_rate,
                        "act_variant": String(p.act.get("variant", "")),
                        "act_foot": float(p.act.get("foot", 1.0)),
                        "act_lat": float(p.act.get("lat", 0.0)),
                        "act_jump": float(p.act.get("jump", 0.0)),
                        "act_exit": float(p.act.get("exit_yaw", 0.0)),
                        "throw_hold": holding and sim.restart.get("type", "") == "throwin" and sim.phase == "restart" and sim.restart.get("stage", "") == "ready",
                        "celebrate": p.celebrate,
                        "celebrate_style": p.celebrate_style,
                        "celebrate_phase": p.celebrate_phase,
                        "dribbling": i < 22 and sim.ball.owner == p.id and not sim.ball.held,
                        "penalty": sim.restart.get("type", "") == "penalty",
                        "press": _pressing(i, p, p.pos),
                        "despair": p.despair,
                        "flinch": p.flinch,
                        "flinch_serial": p.flinch_serial,
                        "fatigue": _tiredness(p),
                        "look": sim.phase == "play",
                        "recv": p.act.has("recv"),
                        "expect": sim.ball.owner < 0 and sim.ball.target_id == p.id and p.action == "" and not p.is_gk,
                        "ball": shown_ball
                })
        _replay_frames.append({
                "players": transforms,
                "states": states,
                "ball": ball_view.global_transform,
                "camera": camera.global_transform,
                "fov": camera.fov
        })
        while _replay_frames.size() > 150:
                _replay_frames.pop_front()

func start_goal_replay() -> void:
        if _replay_frames.size() < 24 or replaying:
                return
        replaying = true
        var scorer_id: int = int(sim.restart.get("scorer", -1))
        director.setup_goal_replay(_replay_frames, scorer_id)
        _replay_index = float(director.replay_angles[0].start_idx) if not director.replay_angles.is_empty() else 0.0
        hud.show_replay(true)

func _advance_goal_replay(delta: float) -> void:
        var has_angles := not director.replay_angles.is_empty()
        var angle: Dictionary = director.replay_angles[director.replay_angle_idx] if has_angles else {"start_idx": 0.0, "end_idx": float(_replay_frames.size() - 1), "speed": 0.45, "name": "SLOW MOTION"}
        var playback_speed: float = float(angle.get("speed", 0.45))
        _replay_index += delta * playback_speed * 30.0
        var max_idx := _replay_frames.size() - 1
        var idx0 := clampi(int(_replay_index), 0, max_idx)
        var idx1 := clampi(idx0 + 1, 0, max_idx)
        var frac := clampf(_replay_index - float(idx0), 0.0, 1.0)
        var frame0: Dictionary = _replay_frames[idx0]
        var frame1: Dictionary = _replay_frames[idx1]
        var t0: Array = frame0.players
        var t1: Array = frame1.players
        var states: Array = frame0.states
        for i in mini(25, t0.size()):
                var xf: Transform3D = (t0[i] as Transform3D).interpolate_with(t1[i] as Transform3D, frac)
                views[i].global_transform = xf
                views[i].advance(delta * playback_speed, states[i])
                var under: Vector3 = views[i].pelvis_position()
                shadows[i].position = Vector3(under.x, 0.015, under.z)
        var ball_xf: Transform3D = (frame0.ball as Transform3D).interpolate_with(frame1.ball as Transform3D, frac)
        ball_view.global_transform = ball_xf
        var shown := ball_xf.origin
        var fade := clampf(1.0 - shown.y / 6.0, 0.25, 1.0)
        ball_shadow.position = Vector3(shown.x, 0.018, shown.z)
        ball_shadow.scale = Vector3.ONE * 0.36 * fade
        stadium.advance(delta * playback_speed)
        stadium.net_contact(ball_view.global_position, delta * playback_speed)
        var cam_xf: Transform3D = (frame0.camera as Transform3D).interpolate_with(frame1.camera as Transform3D, frac)
        camera.global_transform = cam_xf
        camera.fov = lerpf(float(frame0.fov), float(frame1.fov), frac)
        if _cam_attrs != null:
                _cam_attrs.dof_blur_far_enabled = false
        if _replay_index >= float(angle.get("end_idx", max_idx)):
                if has_angles and director.replay_angle_idx + 1 < director.replay_angles.size():
                        director.replay_angle_idx += 1
                        var next_angle: Dictionary = director.replay_angles[director.replay_angle_idx]
                        _replay_index = float(next_angle.start_idx)
                        director.trigger_stinger(str(next_angle.name))
                else:
                        replaying = false
                        if _cam_attrs != null:
                                _cam_attrs.dof_blur_far_enabled = false
                        director.cut = BroadcastDirector.Cut.LIVE
                        director.trigger_stinger("")
                        hud.show_replay(false)
                        _remember()
                        render(0.0, 1.0)

# F5: whole-body inspector - skeleton lines, foot plants, landing targets and a
# per-body readout (speed, action, foot phase, planted drift, leg reach).
func toggle_body_debug() -> void:
        if body_debug == null:
                body_debug = BodyDebug.new()
                add_child(body_debug)
        else:
                body_debug.queue_free()
                body_debug = null
                if hud != null:
                        hud.set_body_debug_text("")

# F6: walk through the 22 players and the referee; -1 follows the ball.
func cycle_body_debug() -> void:
        if body_debug == null:
                toggle_body_debug()
                _body_debug_i = -1
                return
        _body_debug_i = (_body_debug_target() + 1) % 25

func _body_debug_target() -> int:
        if _body_debug_i >= 0:
                return _body_debug_i
        if sim.ball.owner >= 0 and sim.ball.owner < 22:
                return sim.ball.owner
        var b := sim.ball.ground()
        var best := 0
        var best_d := INF
        for i in 22:
                var d: float = sim.players[i].pos.distance_squared_to(b)
                if d < best_d:
                        best_d = d
                        best = i
        return best

# F3: time the simulation and the presentation, and show renderer load.
func set_profiling(on: bool) -> void:
        if on:
                prof = Profiler.new()
                sim.prof = prof
        else:
                prof = null
                sim.prof = null

func profile_text() -> String:
        if prof == null:
                return ""
        var lines: Array[String] = []
        for name in prof.sections():
                var s: Dictionary = prof.stats(name)
                lines.append("%-10s %6.2f ms  p95 %6.2f  max %6.2f" % [name, s.mean, s.p95, s.max])
        lines.append("draw calls %d   primitives %d   objects %d" % [
                RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
                RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
                RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)])
        lines.append("memory %.0f MB   nodes %d" % [OS.get_static_memory_usage() / 1048576.0, Performance.get_monitor(Performance.OBJECT_NODE_COUNT)])
        return "\n".join(lines)

# The leg reaches for the ball around each dribbling touch, first touch and drag.
func _boot_on_ball(p, view, ball_world: Vector3, behind: float) -> void:
        if p.action.begins_with("stepover"):
                _circle_ball(p, view, ball_world)
                return
        var weight := 0.0
        var foot := 0 if p.touch_foot > 0.0 else 1
        var height := 0.13
        if p.action == "":
                if p.touch_prep > 0.0:
                        weight = clampf(1.0 - (p.touch_prep + behind) / 0.09, 0.0, 1.0)
                elif p.touch_since < 0.18:
                        weight = 1.0 - maxf(0.0, p.touch_since - behind) / 0.18
        elif p.action in ["pass", "shot", "cross"]:
                # The kicking boot matches the chosen striking leg and goes to where the ball is.
                if p.act.has("foot"):
                        foot = 0 if float(p.act.get("foot", 1.0)) < 0.0 else 1
                else:
                        var side: Vector2 = Vector2(-p.face.y, p.face.x)
                        foot = 0 if (sim.ball.ground() - p.pos).dot(side) > 0.0 else 1
                weight = clampf(1.0 - absf(p.act_t - p.act_contact) / 0.12, 0.0, 1.0)
        elif p.action == "chest":
                foot = 1
                weight = 0.0
        elif p.action == "control":
                # Same boot the receiving pose chose: matches left/right mirror.
                if p.act.has("foot"):
                        foot = 0 if float(p.act.get("foot", 1.0)) < 0.0 else 1
                else:
                        var side_c: Vector2 = Vector2(-p.face.y, p.face.x)
                        foot = 0 if (sim.ball.ground() - p.pos).dot(side_c) > 0.0 else 1
                weight = clampf(1.0 - absf(p.act_t - p.act_contact) / 0.22, 0.0, 1.0)
        elif p.action == "dragback":
                foot = 1
                height = 0.27
                var t: float = p.act_t * p.act_rate
                weight = clampf(minf((t - 0.08) / 0.12, (0.48 - t) / 0.08), 0.0, 1.0)
        if weight <= 0.0:
                return
        # The ankle stays just behind the ball.
        var face: Vector2 = p.face
        var target := ball_world - Vector3(face.x, 0.0, -face.y) * (0.0 if p.action == "dragback" else 0.14)
        target.y = maxf(height, ball_world.y)
        view.step_on(foot, target, weight * 0.9)

# Stepover: the boot goes round the front of the ball, from inside to outside.
func _circle_ball(p, view, ball_world: Vector3) -> void:
        var u: float = clampf((p.act_t * p.act_rate - 0.04) / 0.38, 0.0, 1.0)
        var weight := clampf(minf(u, 1.0 - u) / 0.2, 0.0, 1.0)
        if weight <= 0.0:
                return
        var side := -1.0 if p.action.ends_with("_r") else 1.0     # + is the player's left
        var from: Vector2 = p.act.from
        var ahead := Vector3(from.x, 0.0, -from.y)
        var left := Vector3(-from.y, 0.0, -from.x)
        var arc := sin(u * PI)
        var target := ball_world + ahead * (-0.14 + 0.36 * arc) + left * side * lerpf(-0.22, 0.4, smoothstep(0.0, 1.0, u))
        target.y = 0.17 + 0.2 * arc
        view.step_on(1 if side < 0.0 else 0, target, weight)

# Arms go to the opponent when players are tight: in a duel, screening the ball
# or jostling for a set piece.
func _arms_on_opponents(delta: float) -> void:
        for i in 22:
                var p = sim.players[i]
                if views[i].detail > 0:
                        continue
                var wanted := 0.0
                var target := Vector3.ZERO
                if p.contact_id >= 0 and not p.is_gk and (p.action == "" or p.action.begins_with("stumble")) and not (sim.ball.held and sim.ball.owner == i):
                        var other = sim.players[p.contact_id]
                        if not other.down() and sim.phase in ["play", "restart"]:
                                target = views[p.contact_id].chest_position()
                                var close: float = clampf((1.05 - p.contact_d) / 0.3, 0.0, 1.0)
                                if p.duel_id >= 0:
                                        wanted = 1.0
                                elif p.shield:
                                        wanted = 0.85
                                elif p.vel.length() < 2.0:
                                        # Not everyone grabs: one in two reaches out while waiting.
                                        wanted = close * (0.8 if (p.id + other.id) % 2 == 0 else 0.35)
                                else:
                                        wanted = close * 0.45
                views[i].brace(delta, target, wanted)

# The ball turns with the spin the physics gives it and flattens for an instant
# when it is struck or lands hard.
func _move_ball(shown: Vector3, delta: float) -> void:
        var ball = sim.ball
        var going := world(ball.vel)
        if ball.impact_serial != _impact_seen:
                _impact_seen = ball.impact_serial
                if ball.impact > 3.0:
                        _squash = minf(0.14, (ball.impact - 3.0) * 0.007)
                        # Along the change of velocity: up for a bounce, along the shot for a kick.
                        var change := going - _shown_vel
                        _squash_axis = change.normalized() if change.length() > 0.5 else Vector3.UP
        _shown_vel = going
        if delta > 0.0:
                # Mirroring z turns a rotation (x, y, z) into (-x, -y, z).
                var turn := Vector3(-ball.spin.x, -ball.spin.y, ball.spin.z)
                var rate := turn.length()
                if rate > 0.05 and not ball.held:
                        # Capped per frame so a fast spin does not look like it runs backwards.
                        # Turned in the parent's frame, so the squash never creeps into the shape.
                        ball_skin.basis = (Basis(turn / rate, minf(rate * delta, 0.9)) * ball_skin.basis).orthonormalized()
        var a := 1.0 + _squash * 0.5
        var k := -_squash * 1.5
        var d := _squash_axis
        var shape := Basis(Vector3(a, 0, 0) + d * k * d.x, Vector3(0, a, 0) + d * k * d.y, Vector3(0, 0, a) + d * k * d.z)
        var low := Ball.R * _squash * absf(d.y) if shown.y < Ball.R * 1.6 else 0.0
        ball_view.transform = Transform3D(shape, shown - Vector3(0, low, 0))
        _squash = maxf(0.0, _squash - delta * 2.4)
        var fade := clampf(1.0 - shown.y / 6.0, 0.25, 1.0)
        ball_shadow.position = Vector3(shown.x, 0.018, shown.z)
        ball_shadow.scale = Vector3.ONE * 0.36 * fade

# The broadcast camera reads the real match state: who has the ball, which way
# they attack, where the ball is going and who it is going to.
func _feed_camera() -> void:
        var b = sim.ball
        rig.possession_team = sim.attack_team
        rig.attack_dir = sim.dir(sim.attack_team)
        rig.ball_vel = b.vel
        rig.ball_owner = b.owner
        rig.owner_is_keeper = b.owner >= 0 and sim.players[b.owner].is_gk
        rig.phase = sim.phase
        rig.time_scale = maxf(1.0, speed)
        var flight := 0
        match b.kind:
                "pass", "through":
                        flight = 1
                "cross":
                        flight = 2
                "shot":
                        flight = 3
                "clear", "long":
                        flight = 4
        rig.flight = flight
        rig.receiver_valid = b.owner < 0 and b.target_id >= 0 and b.target_id < 22
        if rig.receiver_valid:
                rig.receiver_pos = sim.players[b.target_id].pos

# Presentation: interpolate between the last two simulation states.
func render(delta: float, a: float) -> void:
        # At whole speeds consecutive executed steps are one physics tick apart. In
        # slow motion the gap between executed steps is 1/(30*speed) seconds, so the
        # back-dating of action time and foot sampling must span that whole gap.
        var step := 1.0 / Engine.physics_ticks_per_second
        if speed < 1.0:
                step /= speed
        var ball = sim.ball
        _tracked.resize(22)
        _prepare_lod()
        while _states.size() < 25:
                _states.append({})
        var ball_at: Vector3 = _ball_prev.lerp(ball.pos, a)
        if _ball_prev.distance_squared_to(ball.pos) > 16.0:
                ball_at = ball.pos
        var ball_at_world := world(ball_at)
        for i in 25:
                var p = sim.person(i)
                var at := _prev[i].lerp(p.pos, a)
                # Teleports at half time are not interpolated.
                if _prev[i].distance_squared_to(p.pos) > 9.0:
                        at = p.pos
                var face: Vector2 = _prev_face[i].slerp(p.face, a).normalized()
                var view = views[i]
                view.position = _ground(at)
                view.rotation.y = atan2(face.x, -face.y)
                var holding: bool = ball.held and ball.owner == p.id and i < 22
                var throwing: bool = holding and sim.restart.get("type", "") == "throwin" and sim.phase == "restart" and sim.restart.get("stage", "") == "ready"
                var action_time: float = maxf(0.0, p.act_t - (1.0 - a) * step) * p.act_rate
                var near: bool = at.distance_to(ball.ground()) < (30.0 if p.is_gk else 14.0)
                # A man locked shoulder to shoulder, or screening the ball, leans on his rival.
                var lean := Vector2.ZERO
                if i < 22 and p.contact_id >= 0 and (p.duel_id >= 0 or p.shield or (p.contact_d < 0.75 and p.vel.length() < 2.0)):
                        lean = (sim.players[p.contact_id].pos - p.pos).normalized()
                if i < 22:
                        view.set_detail(_detail_for(i, p, at))
                # One dictionary per body, refilled in place: building a 28-key dictionary for each of the 23
                # bodies every frame was a steady stream of allocations. The view never keeps a reference.
                var st: Dictionary = _states[i]
                st["velocity"] = p.vel if not sim.phase in ["halftime", "shootout"] else Vector2.ZERO
                st["face"] = face
                st["alert"] = 1.0 if near and sim.phase == "play" else 0.0
                st["holding"] = holding and not throwing
                st["throw_hold"] = throwing
                st["action"] = p.action
                st["action_time"] = action_time
                st["action_rate"] = p.act_rate
                st["serial"] = p.act_serial
                st["act_variant"] = String(p.act.get("variant", ""))
                st["act_foot"] = float(p.act.get("foot", 1.0))
                st["act_lat"] = float(p.act.get("lat", 0.0))
                st["act_jump"] = float(p.act.get("jump", 0.0))
                st["act_exit"] = float(p.act.get("exit_yaw", 0.0))
                st["celebrate"] = p.celebrate
                st["celebrate_style"] = p.celebrate_style
                st["celebrate_phase"] = p.celebrate_phase
                st["despair"] = p.despair
                st["flinch"] = p.flinch
                st["flinch_serial"] = p.flinch_serial
                st["fatigue"] = _tiredness(p)
                st["dribbling"] = i < 22 and ball.owner == p.id and not ball.held
                st["penalty"] = sim.restart.get("type", "") == "penalty"
                st["press"] = _pressing(i, p, at)
                st["look"] = sim.phase == "play" and at.distance_to(ball.ground()) < 35.0
                st["ball"] = ball_at_world
                # Procedural feet: the simulation's feet for this body, and how far back in the step to sample them.
                st["loco"] = sim.feet.cores[i] if sim.feet.enabled else null
                st["loco_back"] = (1.0 - a) * step
                st["jolt"] = p.jolt
                st["jolt_serial"] = p.jolt_serial
                st["shield"] = p.shield
                st["lean"] = lean
                st["recv"] = p.act.has("recv")
                st["expect"] = ball.owner < 0 and ball.target_id == p.id and p.action == "" and not p.is_gk
                st["ik_point"] = world(p.ik_point) if p.ik_weight > 0.0 else ball_at_world
                st["ik_weight"] = p.ik_weight
                view.advance(delta, st)
                if i < 22 and view.detail == 0 and ball.owner == p.id and not ball.held and not view.procedural_legs():
                        _boot_on_ball(p, view, ball_at_world, (1.0 - a) * step)
                var under: Vector3 = view.pelvis_position()
                shadows[i].position = Vector3(under.x, 0.015, under.z)
                if _labels_on:
                        labels[i].position = Vector3(under.x, under.y + 1.15, under.z)
                if i < 22:
                        _tracked[i] = Vector3(at.x, 0.0, at.y) if not p.dismissed else Vector3(1.0e4, 0.0, 1.0e4)
                        rig.teams[i] = p.team
                        rig.keepers[i] = 1 if p.is_gk else 0

        _arms_on_opponents(delta)
        _refresh_substitutes()

        var shown := ball_at_world
        if ball.held and ball.owner >= 0:
                var owner = sim.players[ball.owner]
                var view = views[ball.owner]
                var hands: Vector3 = view.hands_position(owner.action == "gk_throw")
                if owner.action == "punt":
                        # Dropped from the hands onto the boot.
                        var drop := clampf((owner.act_t / maxf(0.01, owner.act_contact) - 0.55) / 0.45, 0.0, 1.0)
                        shown = hands.lerp(shown, drop)
                else:
                        shown = hands
        shown.y = maxf(shown.y, Ball.R)
        _move_ball(shown, delta)
        if int(sim.net_hit.get("serial", 0)) != _net_seen:
                _net_seen = int(sim.net_hit.get("serial", 0))
                if _net_seen > 0:
                        stadium.ripple(world(sim.net_hit.at), sim.net_hit.speed)
        stadium.advance(delta)
        stadium.net_contact(ball_view.global_position, delta)

        var size := get_viewport().get_visible_rect().size
        var focus := Vector3(shown.x, shown.y, -shown.z)
        if sim.phase == "goal" and sim.phase_t > 2.0 and sim.restart.scorer >= 0:
                # The director follows the scorer to the celebration.
                var scorer: Vector2 = sim.players[sim.restart.scorer].pos
                focus = Vector3(scorer.x, 0.11, scorer.y)
        _feed_camera()
        rig.step(focus, _tracked, size.x / size.y, delta / maxf(1.0, speed))
        if camera_mode == 2:
                # Elevated diagonal view avoids looking through the stadium roof.
                camera.position = Vector3(0.0, 42.0, 48.0)
                camera.rotation = Vector3(deg_to_rad(-39.0), 0.0, 0.0)
                camera.fov = 62.0
                if _cam_attrs != null:
                        _cam_attrs.dof_blur_far_enabled = false
        elif camera_mode == 0 and director != null and director.apply_live_camera(camera, sim, views, delta):
                if _cam_attrs != null:
                        var tight := director.cut == BroadcastDirector.Cut.CELEBRATION or director.cut == BroadcastDirector.Cut.REACTION
                        _cam_attrs.dof_blur_far_enabled = tight
                        if tight:
                                _cam_attrs.dof_blur_far_distance = 16.0
        else:
                camera.position = world(rig.camera_position())
                camera.rotation = Vector3(deg_to_rad(-rig.pitch), deg_to_rad(-rig.yaw), 0)
                camera.fov = rig.vfov
                if _cam_attrs != null:
                        _cam_attrs.dof_blur_far_enabled = false
        # Role tags keep the same size on screen at every zoom level. Changing a Label3D's pixel_size
        # rebuilds its text mesh, so only do it while the tags are showing (they were rebuilt every
        # frame even when hidden).
        if _labels_on:
                var tag := 0.0021 * tan(deg_to_rad(rig.vfov) * 0.5)
                for i in 22:
                        labels[i].pixel_size = tag
        _update_user_marker()


# P90: leave the match back to the phone's portrait flow. Wired to the HUD Exit
# button that only exists when a MatchSession is armed.
func exit_to_menu() -> void:
        var session := get_node_or_null("/root/MatchSession")
        if session != null:
                session.clear()
        DisplayServer.screen_set_orientation(DisplayServer.SCREEN_PORTRAIT)
        get_tree().change_scene_to_file("res://scenes/home_screen.tscn")

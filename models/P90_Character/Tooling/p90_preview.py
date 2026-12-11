# ============================================================================
# P90 - Preview renders: front / back / side / pose tests
# Run: blender --background P90_Player_01.blend --python p90_preview.py -- <view> <out.png>
# views: front | back | left | right | pose_arm | pose_leg
# ============================================================================
import bpy, sys, math, os
import mathutils

args = sys.argv[sys.argv.index("--") + 1:]
VIEW = args[0] if len(args) > 0 else "front"
OUT = args[1] if len(args) > 1 else "/tmp/p90_preview.png"

scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 48
scene.cycles.use_denoising = True
scene.cycles.thread_count = 2
scene.render.resolution_x = 512
scene.render.resolution_y = 1024
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.film_transparent = False

# world
world = bpy.data.worlds.get("P90World") or bpy.data.worlds.new("P90World")
scene.world = world
world.use_nodes = True
bg = world.node_tree.nodes.get("Background")
if bg:
    bg.inputs[0].default_value = (0.06, 0.065, 0.08, 1.0)
    bg.inputs[1].default_value = 1.0

# --- key light (sun) + fill (area)
def make_lights():
    # clear old p90 lights
    for o in list(bpy.data.objects):
        if o.type == "LIGHT" and o.name.startswith("P90"):
            bpy.data.objects.remove(o, do_unlink=True)
    sun = bpy.data.lights.new("P90Sun", "SUN")
    sun.angle = math.radians(12)
    sun.energy = 3.0
    so = bpy.data.objects.new("P90Sun", sun)
    so.rotation_euler = (math.radians(35), 0, math.radians(20))
    scene.collection.objects.link(so)
    fill = bpy.data.lights.new("P90Fill", "AREA")
    fill.size = 5.0
    fill.energy = 350.0
    fo = bpy.data.objects.new("P90Fill", fill)
    fo.location = (-2.0, 2.0, 1.6)
    fo.rotation_euler = (math.radians(70), 0, math.radians(-40))
    scene.collection.objects.link(fo)

make_lights()

# --- find armature and pose helper
def get_armature():
    for o in bpy.data.objects:
        if o.type == "ARMATURE":
            return o
    return None

def pose_bone(arm, bone_name, axis, angle_deg):
    pb = arm.pose.bones.get(bone_name)
    if pb is None:
        print("POSE_BONE_MISSING", bone_name)
        return
    pb.rotation_mode = "XYZ"
    setattr(pb.rotation_euler, axis, math.radians(angle_deg))

arm = get_armature()
if VIEW == "pose_arm" and arm:
    pose_bone(arm, "upperarm_l", "Y", -55)
    pose_bone(arm, "lowerarm_l", "Y", -70)
    pose_bone(arm, "upperarm_r", "Y", 55)
    pose_bone(arm, "lowerarm_r", "Y", 70)
elif VIEW == "pose_leg" and arm:
    pose_bone(arm, "thigh_l", "X", 45)
    pose_bone(arm, "calf_l", "X", -60)
    pose_bone(arm, "upperarm_l", "Z", 40)
    pose_bone(arm, "upperarm_r", "Z", -40)

# --- camera
cam_data = bpy.data.cameras.new("P90Cam")
cam = bpy.data.objects.new("P90Cam", cam_data)
scene.collection.objects.link(cam)
cam_data.lens = 60
scene.camera = cam

# character bbox for framing
zs, xs = [], []
mesh_objs = [o for o in bpy.data.objects if o.type == "MESH"]
dg = bpy.context.evaluated_depsgraph_get()
for o in mesh_objs:
    eo = o.evaluated_get(dg)
    me = eo.to_mesh()
    for v in me.vertices:
        w = o.matrix_world @ v.co
        zs.append(w.z); xs.append(w.x)
    eo.to_mesh_clear()
zmin, zmax = min(zs), max(zs)
center_z = (zmin + zmax) / 2
height = zmax - zmin

angles = {"front": 0, "right": 90, "back": 180, "left": 270,
          "pose_arm": 0, "pose_leg": 0}
az = angles.get(VIEW, 0)
dist = height * 1.7
cam.location = (math.sin(math.radians(az)) * dist,
                -math.cos(math.radians(az)) * dist,
                center_z + height * 0.03)
cam.rotation_euler = (math.radians(90), 0, math.radians(az))
# aim at character center
direction = mathutils.Vector((0, 0, center_z)) - cam.location
cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()

scene.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("PREVIEW_DONE", VIEW, OUT)

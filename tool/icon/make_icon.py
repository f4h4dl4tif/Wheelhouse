"""Renders the Wheelhouse app icon with Blender (Cycles).

    /Applications/Blender.app/Contents/MacOS/Blender -b -P tool/icon/make_icon.py -- OUT.png [--ios]

Produces a 1024x1024 PNG on a transparent background, laid out on the macOS
icon grid: an 824 px rounded tile centred with a soft drop shadow. On the tile
sits a satin click wheel with record grooves, a coral progress arc on its rim
and a raised centre button carrying a play mark.
"""
import math
import sys

import bpy
import bmesh

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = next((a for a in ARGS if not a.startswith("--")), "/tmp/wheelhouse_icon.png")
# --ios: full-bleed opaque square (iOS masks the corners itself).
IOS = "--ios" in ARGS

TILE = 8.24          # tile width (canvas is 10.24 = 1024 px)
TILE_H = 0.5
CORNER = 0.01 if IOS else 1.85   # ~22.5% corner radius, like macOS tiles
WHEEL_R = 3.05
WHEEL_H = 0.22
HOLE_R = 1.28
BUTTON_R = 1.08

CORAL = (1.0, 0.36, 0.25, 1)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def hex_rgb(h):
    h = h.lstrip("#")
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    # sRGB -> linear
    return tuple(((v + 0.055) / 1.055) ** 2.4 if v > 0.04045 else v / 12.92 for v in c) + (1,)


def principled(mat):
    mat.use_nodes = True
    return next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")


def link(mat, a, b):
    mat.node_tree.links.new(a, b)


def node(mat, kind):
    return mat.node_tree.nodes.new(kind)


# ---------------------------------------------------------------- tile
bm = bmesh.new()
bmesh.ops.create_cube(bm, size=1.0)
bm.verts.ensure_lookup_table()
for v in bm.verts:
    v.co.x *= TILE
    v.co.y *= TILE
    v.co.z *= TILE_H
bw = bm.edges.layers.float.new("bevel_weight_edge")
for e in bm.edges:
    a, b = e.verts
    if abs(a.co.x - b.co.x) < 1e-6 and abs(a.co.y - b.co.y) < 1e-6:
        e[bw] = 1.0
mesh = bpy.data.meshes.new("Tile")
bm.to_mesh(mesh)
bm.free()
tile = bpy.data.objects.new("Tile", mesh)
scene.collection.objects.link(tile)
tile.location.z = -TILE_H / 2

m = tile.modifiers.new("Corners", "BEVEL")
m.limit_method = "WEIGHT"
m.width = CORNER
m.segments = 48
m2 = tile.modifiers.new("Edge", "BEVEL")
m2.limit_method = "ANGLE"
m2.width = 0.16
m2.segments = 8
m2.harden_normals = True
for p in mesh.polygons:
    p.use_smooth = True

tile_mat = bpy.data.materials.new("TileMat")
bsdf = principled(tile_mat)
tc = node(tile_mat, "ShaderNodeTexCoord")
sep = node(tile_mat, "ShaderNodeSeparateXYZ")
mr = node(tile_mat, "ShaderNodeMapRange")
mr.inputs["From Min"].default_value = -TILE / 2
mr.inputs["From Max"].default_value = TILE / 2
ramp = node(tile_mat, "ShaderNodeValToRGB")
ramp.color_ramp.elements[0].color = hex_rgb("#1a1240")
ramp.color_ramp.elements[1].color = hex_rgb("#5a43b8")
link(tile_mat, tc.outputs["Object"], sep.inputs[0])
link(tile_mat, sep.outputs["Y"], mr.inputs["Value"])
link(tile_mat, mr.outputs["Result"], ramp.inputs["Fac"])
link(tile_mat, ramp.outputs["Color"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.38
bsdf.inputs["Coat Weight"].default_value = 0.3
bsdf.inputs["Coat Roughness"].default_value = 0.12
tile.data.materials.append(tile_mat)


# ---------------------------------------------------------------- cylinders
def disc(name, r, h, z, bevel, mat, verts=256):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=h, location=(0, 0, z + h / 2))
    o = bpy.context.active_object
    o.name = name
    b = o.modifiers.new("Bevel", "BEVEL")
    b.width = bevel
    b.segments = 10
    b.limit_method = "ANGLE"
    b.harden_normals = True
    bpy.ops.object.shade_smooth()
    o.data.materials.append(mat)
    return o


# Wheel: pearl satin with fine concentric grooves.
wheel_mat = bpy.data.materials.new("WheelMat")
bsdf = principled(wheel_mat)
bsdf.inputs["Base Color"].default_value = hex_rgb("#ddd5c8")
bsdf.inputs["Roughness"].default_value = 0.32
bsdf.inputs["Metallic"].default_value = 0.35
bsdf.inputs["Coat Weight"].default_value = 0.4
bsdf.inputs["Coat Roughness"].default_value = 0.2
tc = node(wheel_mat, "ShaderNodeTexCoord")
wave = node(wheel_mat, "ShaderNodeTexWave")
wave.wave_type = "RINGS"
wave.rings_direction = "SPHERICAL"
wave.inputs["Scale"].default_value = 9.0
wave.inputs["Distortion"].default_value = 0.0
wave.inputs["Detail"].default_value = 0.0
bump = node(wheel_mat, "ShaderNodeBump")
bump.inputs["Strength"].default_value = 0.08
bump.inputs["Distance"].default_value = 0.02
link(wheel_mat, tc.outputs["Object"], wave.inputs["Vector"])
link(wheel_mat, wave.outputs["Fac"], bump.inputs["Height"])
link(wheel_mat, bump.outputs["Normal"], bsdf.inputs["Normal"])

wheel = disc("Wheel", WHEEL_R, WHEEL_H, 0.0, 0.07, wheel_mat)

# Recessed well around the button.
well_mat = bpy.data.materials.new("WellMat")
bsdf = principled(well_mat)
bsdf.inputs["Base Color"].default_value = hex_rgb("#1b1a33")
bsdf.inputs["Roughness"].default_value = 0.5
disc("Well", HOLE_R, 0.02, WHEEL_H, 0.008, well_mat)

# Centre button: same pearl, raised and domed slightly.
button_mat = bpy.data.materials.new("ButtonMat")
bsdf = principled(button_mat)
bsdf.inputs["Base Color"].default_value = hex_rgb("#eee8de")
bsdf.inputs["Roughness"].default_value = 0.25
bsdf.inputs["Metallic"].default_value = 0.2
bsdf.inputs["Coat Weight"].default_value = 0.7
bsdf.inputs["Coat Roughness"].default_value = 0.08
button = disc("Button", BUTTON_R, 0.32, WHEEL_H - 0.05, 0.14, button_mat)

# Play mark on the button (optically centred: nudged right).
coral_mat = bpy.data.materials.new("Coral")
bsdf = principled(coral_mat)
bsdf.inputs["Base Color"].default_value = hex_rgb("#ff5a3c")
bsdf.inputs["Roughness"].default_value = 0.3
bsdf.inputs["Coat Weight"].default_value = 0.5
bsdf.inputs["Emission Color"].default_value = hex_rgb("#ff5a3c")
bsdf.inputs["Emission Strength"].default_value = 0.25

s = 0.52
pts = [(-0.42 * s * 2 + 0.12, 0.5 * s * 2), (-0.42 * s * 2 + 0.12, -0.5 * s * 2), (0.5 * s * 2 + 0.12, 0)]
bm = bmesh.new()
vs = [bm.verts.new((x, y, 0)) for x, y in pts]
f = bm.faces.new(vs)
bmesh.ops.extrude_face_region(bm, geom=[f])
for v in bm.verts:
    if v.co.z == 0 and v not in vs:
        pass
top = [v for v in bm.verts if v not in vs]
for v in top:
    v.co.z = 0.08
mesh = bpy.data.meshes.new("Play")
bm.to_mesh(mesh)
bm.free()
play = bpy.data.objects.new("Play", mesh)
scene.collection.objects.link(play)
play.location.z = WHEEL_H - 0.05 + 0.32 - 0.02
bv = play.modifiers.new("Bevel", "BEVEL")
bv.width = 0.12
bv.segments = 6
bv.affect = "VERTICES"
bv2 = play.modifiers.new("Edge", "BEVEL")
bv2.width = 0.025
bv2.segments = 3
play.data.materials.append(coral_mat)

# Progress arc around the rim: starts at 12 o'clock, runs clockwise.
PROGRESS = 0.36
ARC_R = WHEEL_R - 0.42
cd = bpy.data.curves.new("Progress", "CURVE")
cd.dimensions = "3D"
sp = cd.splines.new("POLY")
n = 160
sp.points.add(n - 1)
for i in range(n):
    a = math.radians(90 - 360 * PROGRESS * i / (n - 1))
    sp.points[i].co = (ARC_R * math.cos(a), ARC_R * math.sin(a), 0, 1)
cd.bevel_depth = 0.085
cd.bevel_resolution = 6
cd.use_fill_caps = True
arc = bpy.data.objects.new("Progress", cd)
arc.location.z = WHEEL_H + 0.01
scene.collection.objects.link(arc)
arc.data.materials.append(coral_mat)

# Faint track for the rest of the arc.
bpy.ops.curve.primitive_bezier_circle_add(radius=WHEEL_R - 0.42, location=(0, 0, WHEEL_H + 0.004))
track = bpy.context.active_object
track.name = "Track"
track.data.resolution_u = 64
track.data.bevel_depth = 0.05
track.data.bevel_resolution = 4
track_mat = bpy.data.materials.new("Track")
bsdf = principled(track_mat)
bsdf.inputs["Base Color"].default_value = hex_rgb("#c9c0b2")
bsdf.inputs["Roughness"].default_value = 0.45
track.data.materials.append(track_mat)

# Playhead knob at the end of the progress arc.
ang = math.radians(90 - 360 * PROGRESS)
bpy.ops.mesh.primitive_uv_sphere_add(radius=0.17, segments=48, ring_count=24,
                                     location=(ARC_R * math.cos(ang),
                                               ARC_R * math.sin(ang), WHEEL_H + 0.03))
knob = bpy.context.active_object
knob.scale.z = 0.6
bpy.ops.object.shade_smooth()
knob.data.materials.append(coral_mat)

# ---------------------------------------------------------------- shadow catcher
bpy.ops.mesh.primitive_plane_add(size=40, location=(0, 0, -TILE_H - 0.001))
floor = bpy.context.active_object
floor.is_shadow_catcher = True

# ---------------------------------------------------------------- lights
def area(name, loc, size, energy, color=(1, 1, 1)):
    d = bpy.data.lights.new(name, "AREA")
    d.size = size
    d.energy = energy
    d.color = color
    o = bpy.data.objects.new(name, d)
    o.location = loc
    scene.collection.objects.link(o)
    c = o.constraints.new("TRACK_TO")
    c.target = wheel
    return o


area("Key", (-4, 7, 14), 9, 1700)
area("Fill", (6, -3, 10), 12, 450, (0.95, 0.9, 1.0))
area("Rim", (0, -9, 3), 6, 500, (1.0, 0.85, 0.8))

world = bpy.data.worlds.new("World")
scene.world = world
world.use_nodes = True
bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
bg.inputs["Color"].default_value = (0.06, 0.06, 0.08, 1)
bg.inputs["Strength"].default_value = 1.0

# ---------------------------------------------------------------- camera
cam_data = bpy.data.cameras.new("Cam")
cam_data.type = "ORTHO"
cam_data.ortho_scale = TILE - 0.4 if IOS else 10.24
cam = bpy.data.objects.new("Cam", cam_data)
cam.location = (0, 0 if IOS else 0.12, 30)   # shift up a touch so the drop shadow fits below
scene.collection.objects.link(cam)
scene.camera = cam

# ---------------------------------------------------------------- render
scene.render.engine = "CYCLES"
scene.cycles.samples = 256
scene.cycles.use_denoising = True
scene.render.resolution_x = 1024
scene.render.resolution_y = 1024
scene.render.film_transparent = not IOS
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGB" if IOS else "RGBA"
try:
    scene.view_settings.view_transform = "Standard"
except TypeError as e:
    print("view transform:", e)
try:
    bpy.context.preferences.addons["cycles"].preferences.compute_device_type = "METAL"
    bpy.context.preferences.addons["cycles"].preferences.get_devices()
    for d in bpy.context.preferences.addons["cycles"].preferences.devices:
        d.use = True
    scene.cycles.device = "GPU"
except Exception as e:  # CPU is fine too
    print("GPU:", e)

scene.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("WROTE", OUT)

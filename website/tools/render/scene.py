"""用 Blender 渲染網路圖用的設備，每個物件一張透明背景的 WebP。
用法：python scene.py <輸出資料夾> all，或列出要畫的物件名稱"""
import math
import sys

import bpy
from mathutils import Vector
from PIL import Image

# process 都是齒輪，顏色代表角色；forwarder 是 pasta 和 rootlessport
PROCESS = {"client": (0.02, 0.2, 0.8), "server": (0.01, 0.42, 0.14), "forwarder": (0.95, 0.3, 0.01)}
ALL = [*PROCESS, "nic", "veth", "bridge", "lo", "host"]
OUT, NAMES = sys.argv[1], sys.argv[2:]
if NAMES == ["all"]:
    NAMES = ALL


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.engine = "CYCLES"
    s.cycles.device = "CPU"
    s.cycles.samples = 96
    s.cycles.use_denoising = True
    s.render.film_transparent = True
    s.render.resolution_x = s.render.resolution_y = 400
    s.render.image_settings.file_format = "PNG"
    s.render.image_settings.color_mode = "RGBA"
    s.view_settings.view_transform = "Standard"
    s.view_settings.exposure = -0.35
    s.render.threads_mode = "FIXED"
    s.render.threads = 3
    w = bpy.data.worlds.new("w")
    s.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.75, 0.82, 0.92, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.5


def mat(name, color, metallic=0.0, rough=0.45, emit=0.0, coat=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Roughness"].default_value = rough
    b.inputs["Coat Weight"].default_value = coat
    if emit:
        b.inputs["Emission Color"].default_value = (*color, 1)
        b.inputs["Emission Strength"].default_value = emit
    return m


def box(size, loc, material, bevel=0.02, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc, rotation=rot)
    o = bpy.context.object
    o.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel:
        mod = o.modifiers.new("b", "BEVEL")
        mod.width = bevel
        mod.segments = 4
        bpy.ops.object.shade_smooth()
        o.modifiers.new("n", "WEIGHTED_NORMAL")
    o.data.materials.append(material)
    return o


def cyl(r, depth, loc, material, rot=(0, 0, 0), verts=48):
    bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=depth, location=loc, rotation=rot, vertices=verts)
    o = bpy.context.object
    o.data.materials.append(material)
    mod = o.modifiers.new("b", "BEVEL")
    mod.width = min(r, depth) * 0.15
    mod.segments = 3
    bpy.ops.object.shade_smooth()
    return o


def cable(points, r, material):
    c = bpy.data.curves.new("cable", "CURVE")
    c.dimensions = "3D"
    c.bevel_depth = r
    c.bevel_resolution = 8
    c.resolution_u = 24
    s = c.splines.new("BEZIER")
    s.bezier_points.add(len(points) - 1)
    for bp, p in zip(s.bezier_points, points):
        bp.co = p
        bp.handle_left_type = bp.handle_right_type = "AUTO"
    o = bpy.data.objects.new("cable", c)
    bpy.context.collection.objects.link(o)
    c.materials.append(material)
    return o


def light(kind, loc, energy, size, target=(0, 0, 0.6), shadow=True):
    l = bpy.data.lights.new("l", kind)
    l.energy = energy
    l.size = size
    l.use_shadow = shadow
    o = bpy.data.objects.new("l", l)
    o.location = loc
    o.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    bpy.context.collection.objects.link(o)


def shoot(name, cam=(3.2, -6.2, 3.4), target=(0, 0, 0.55), scale=2.9):
    light("AREA", (-1.2, -1.6, 7), 330, 2.5)
    light("AREA", (-4, -5, 3), 130, 4, shadow=False)
    light("AREA", (1, 5, 5), 160, 3, shadow=False)
    bpy.ops.mesh.primitive_plane_add(size=30)
    bpy.context.object.is_shadow_catcher = True
    c = bpy.data.cameras.new("c")
    c.type = "ORTHO"
    c.ortho_scale = scale
    o = bpy.data.objects.new("c", c)
    o.location = cam
    o.rotation_euler = (Vector(target) - Vector(cam)).to_track_quat("-Z", "Y").to_euler()
    bpy.context.collection.objects.link(o)
    s = bpy.context.scene
    s.camera = o
    s.render.filepath = "/tmp/render.png"
    bpy.ops.render.render(write_still=True)
    im = Image.open("/tmp/render.png").convert("RGBA")
    # 陰影往外漸淡到完全透明，裁到物件大小，再補成正方形
    a = im.getchannel("A").point(lambda v: max(0, round((v - 45) * 255 / 210)))
    im.putalpha(a)
    im = im.crop(a.getbbox())
    side = max(im.size)
    square = Image.new("RGBA", (side, side))
    square.paste(im, ((side - im.width) // 2, (side - im.height) // 2))
    square.resize((320, 320), Image.LANCZOS).save(f"{OUT}/{name}.webp", quality=88)


def port(x, y, z, w=0.26):
    """RJ45 插座，朝 -Y。"""
    metal = mat("shield", (0.75, 0.76, 0.78), 1, 0.25)
    dark = mat("hole", (0.01, 0.01, 0.012), 0, 0.6)
    gold = mat("gold", (0.9, 0.62, 0.2), 1, 0.25)
    box((w, 0.05, w * 0.92), (x, y, z), metal, 0.012)
    box((w * 0.78, 0.05, w * 0.58), (x, y - 0.008, z + w * 0.08), dark, 0.004)
    box((w * 0.34, 0.05, w * 0.16), (x, y - 0.008, z - w * 0.26), dark, 0.004)
    for i in range(8):
        box((w * 0.035, 0.012, w * 0.2), (x - w * 0.28 + i * w * 0.08, y - 0.032, z + w * 0.25), gold, 0)


def gear(r, teeth, loc, material, hub, phase=0.0, depth=0.24):
    """朝 -Y 的齒輪，中間有軸和螺栓。"""
    step = 2 * math.pi / teeth
    outline = []
    for i in range(teeth):
        for da, rr in ((-0.30, r * 0.84), (-0.17, r * 1.08), (0.17, r * 1.08), (0.30, r * 0.84)):
            t = phase + (i + da) * step
            outline.append((rr * math.cos(t), rr * math.sin(t)))
    n = len(outline)
    verts = [(x, y, z) for z in (-depth / 2, depth / 2) for x, y in outline]
    faces = [tuple(range(n - 1, -1, -1)), tuple(range(n, 2 * n))]
    faces += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    me = bpy.data.meshes.new("gear")
    me.from_pydata(verts, [], faces)
    me.materials.append(material)
    face = (math.pi / 2, 0, 0)
    o = bpy.data.objects.new("gear", me)
    o.location, o.rotation_euler = loc, face
    bpy.context.collection.objects.link(o)
    mod = o.modifiers.new("b", "BEVEL")
    mod.width = 0.015
    mod.segments = 3
    cyl(r * 0.3, depth + 0.14, loc, hub, face)
    cyl(r * 0.12, depth + 0.22, loc, mat("bolt", (0.05, 0.05, 0.06), 1, 0.3), face, 6)


def gears(color):
    """運轉中的齒輪組：執行中的程式。"""
    steel = mat("steel", (0.66, 0.68, 0.72), 1, 0.24)
    hub = mat("hub", (0.85, 0.86, 0.88), 1, 0.18)
    gear(0.72, 14, (-0.32, 0, 0.98), mat("paint", color, 0.35, 0.28, coat=1), hub)
    gear(0.42, 8, (0.80, 0, 1.36), steel, hub, math.pi / 8)
    gear(0.36, 7, (0.60, 0, 0.42), steel, hub, 0.2)


def rackserver(z, units=0.42):
    """一台 1U 風格的伺服器。"""
    case = mat("case", (0.045, 0.05, 0.058), 0.9, 0.35)
    face = mat("face", (0.09, 0.1, 0.115), 0.8, 0.4)
    tray = mat("tray", (0.02, 0.022, 0.026), 0.6, 0.45)
    chrome = mat("chrome", (0.7, 0.72, 0.75), 1, 0.2)
    green = mat("led", (0.1, 1.0, 0.35), 0, 0.4, 9)
    blue = mat("ledb", (0.15, 0.45, 1.0), 0, 0.4, 9)
    box((2.3, 1.5, units), (0, 0, z), case, 0.02)
    box((2.34, 0.06, units), (0, -0.77, z), face, 0.015)
    for i in range(6):
        x = -0.74 + i * 0.29
        box((0.265, 0.04, units * 0.72), (x, -0.8, z), tray, 0.012)
        box((0.03, 0.03, units * 0.5), (x - 0.1, -0.825, z), chrome, 0.008)
        box((0.02, 0.02, 0.02), (x + 0.1, -0.822, z + units * 0.26), green, 0)
    cyl(0.045, 0.03, (1.03, -0.805, z + 0.05), chrome, (math.pi / 2, 0, 0))
    box((0.03, 0.02, 0.03), (1.03, -0.805, z - 0.08), blue, 0)


def build(name):
    reset()
    if name in PROCESS:
        gears(PROCESS[name])
        shoot(name, cam=(2.2, -6.2, 2.6), target=(0.3, 0, 0.95), scale=3.1)
    elif name == "nic":
        pcb = mat("pcb", (0.01, 0.13, 0.07), 0, 0.35, coat=0.7)
        chip = mat("chip", (0.015, 0.016, 0.018), 0, 0.5)
        gold = mat("gold", (0.9, 0.62, 0.2), 1, 0.25)
        steel = mat("steel", (0.72, 0.73, 0.75), 1, 0.28)
        heat = mat("heat", (0.35, 0.37, 0.4), 1, 0.35)
        box((1.9, 0.05, 1.15), (0.1, 0, 0.85), pcb, 0.01)
        box((1.1, 0.03, 0.16), (0.2, 0, 0.21), pcb, 0.005)
        for i in range(18):
            box((0.036, 0.045, 0.13), (-0.3 + i * 0.058, 0, 0.21), gold, 0)
        for i in range(9):
            box((0.62, 0.17, 0.025), (0.35, -0.1, 0.63 + i * 0.07), heat, 0.004)
        box((0.66, 0.06, 0.66), (0.35, -0.04, 0.91), heat, 0.01)
        box((0.2, 0.04, 0.2), (0.85, -0.04, 1.2), chip, 0.008)
        box((0.16, 0.04, 0.1), (0.85, -0.04, 0.8), chip, 0.008)
        for i in range(5):
            cyl(0.035, 0.07, (-0.12 + i * 0.1, -0.05, 1.34), steel, (math.pi / 2, 0, 0), 24)
        box((0.04, 0.5, 1.5), (-0.88, -0.14, 0.82), steel, 0.008)
        for z in (0.68, 1.08):
            box((0.46, 0.32, 0.32), (-0.66, -0.17, z), steel, 0.015)
        shoot(name, cam=(-2.6, -6.4, 3.0), target=(0.05, 0, 0.78), scale=2.55)
    elif name == "veth":
        # 兩端都有接頭的網路線：成對的虛擬網卡
        blue = mat("jacket", (0.02, 0.16, 0.62), 0, 0.42)
        clear = mat("plug", (0.72, 0.8, 0.86), 0, 0.12, coat=1)
        gold = mat("gold", (0.9, 0.62, 0.2), 1, 0.25)
        cable([(-0.95, -0.3, 0.12), (-0.95, 0.5, 0.12), (-0.25, 0.95, 0.12), (0.45, 0.5, 0.12), (0.1, -0.05, 0.16),
               (0.35, -0.45, 0.2), (0.95, 0.35, 0.12), (0.95, -0.3, 0.12)], 0.085, blue)
        for x in (-0.95, 0.95):
            box((0.24, 0.34, 0.2), (x, -0.36, 0.13), blue, 0.05)
            box((0.32, 0.46, 0.24), (x, -0.72, 0.14), clear, 0.02)
            box((0.12, 0.42, 0.03), (x, -0.62, 0.29), clear, 0.01, (0.12, 0, 0))
            for i in range(8):
                box((0.018, 0.15, 0.02), (x - 0.112 + i * 0.032, -0.87, 0.262), gold, 0)
        shoot(name, cam=(1.6, -5.2, 5.2), target=(0, 0, 0.1), scale=2.75)
    elif name == "bridge":
        case = mat("case", (0.06, 0.075, 0.1), 0.85, 0.35)
        green = mat("led", (0.1, 1.0, 0.35), 0, 0.4, 9)
        amber = mat("amber", (1.0, 0.45, 0.05), 0, 0.4, 7)
        box((2.4, 1.3, 0.52), (0, 0, 0.32), case, 0.03)
        for i in range(8):
            x = -0.98 + i * 0.28
            port(x, -0.665, 0.29, 0.24)
            box((0.05, 0.02, 0.025), (x - 0.05, -0.655, 0.48), green, 0)
            box((0.05, 0.02, 0.025), (x + 0.05, -0.655, 0.48), amber if i % 3 == 1 else green, 0)
        colors = [(0.02, 0.16, 0.62), (0.75, 0.32, 0.02)]
        for c, i in zip(colors, (1, 5)):
            j = mat("j", c, 0, 0.42)
            x = -0.98 + i * 0.28
            box((0.17, 0.3, 0.15), (x, -0.8, 0.3), j, 0.03)
            cable([(x, -0.9, 0.3), (x, -1.2, 0.22), (x + 0.12, -1.5, 0.07), (x + 0.5, -1.75, 0.06)], 0.055, j)
        shoot(name, cam=(2.4, -6.0, 3.7), target=(0.02, -0.3, 0.2), scale=2.95)
    elif name == "lo":
        # 自己接回自己的線
        case = mat("case", (0.05, 0.055, 0.065), 0.85, 0.35)
        yellow = mat("j", (0.85, 0.5, 0.02), 0, 0.42)
        box((1.9, 0.9, 0.62), (0, 0.45, 0.4), case, 0.03)
        for x in (-0.45, 0.45):
            port(x, -0.015, 0.4, 0.36)
            box((0.26, 0.42, 0.22), (x, -0.2, 0.42), yellow, 0.04)
        cable([(-0.45, -0.35, 0.42), (-0.62, -0.95, 0.24), (0, -1.35, 0.12), (0.62, -0.95, 0.24), (0.45, -0.35, 0.42)], 0.085, yellow)
        shoot(name, cam=(1.8, -5.4, 4.2), target=(0, -0.25, 0.3), scale=2.75)
    elif name == "host":
        steel = mat("steel", (0.16, 0.17, 0.19), 0.9, 0.35)
        for i in range(4):
            rackserver(0.32 + i * 0.47)
        for x in (-1.24, 1.24):
            box((0.1, 0.12, 2.1), (x, -0.76, 1.05), steel, 0.01)
            box((0.1, 0.12, 2.1), (x, 0.7, 1.05), steel, 0.01)
        box((2.6, 1.62, 0.07), (0, 0, 0.04), steel, 0.01)
        box((2.6, 1.62, 0.07), (0, 0, 2.12), steel, 0.01)
        shoot(name, target=(0, 0, 1.0), scale=3.7)
    print("完成", name, flush=True)


for n in NAMES:
    build(n)

"""Generate the G07 "RAG Support Lab" room as a corporate office in Blender.

Run headless (no GUI, CPU only, offline):

    blender -b -P build_room.py -- --out out/g07_corporate.png

It builds an open-plan corporate office procedurally and renders it with a
top-down orthographic camera, so the result lines up with the WorkAdventure
room grid (40 x 28 tiles, 32 px each -> 1280 x 896 px). The layout mirrors
room/map.tmj: three desk rows A/B/C of seven workstations (21 total), an
arrivals desk at the bottom, server racks and plants down the sides, a ceiling
light grid and a "RAG SUPPORT LAB / G07" sign along the top.

Nothing here contacts the network; it only writes the PNG given by --out
(default: out/g07_corporate.png next to this script) and, with --blend, a
.blend alongside it. The pixel-art room/g07.png is left untouched; see
README.md for how to adopt this render.

Tested against Blender 4.x. One Blender unit == one map tile.
"""
import sys
from pathlib import Path

import bpy
import bmesh  # noqa: F401  (kept for interactive tweaking)
from mathutils import Vector

# --- room geometry, in tiles (matches build_map.py: W=40, H=28) ---------------
W, H = 40, 28
PX_PER_TILE = 32
HERE = Path(__file__).resolve().parent

# Desk rows A/B/C: 7 desks each, 4 tiles apart, matching build_map.py
ROWS = [("A", 6), ("B", 12), ("C", 18)]   # (label, top tile-row j)
DESK_COLS = [6 + 4 * c for c in range(7)]  # tile x of each of the 7 desks

# Corporate palette (linear-ish RGB); echoes the pixel-art accents.
C_FLOOR   = (0.07, 0.10, 0.17)
C_CARPET  = (0.10, 0.14, 0.22)
C_WALL    = (0.14, 0.18, 0.26)
C_DESK    = (0.52, 0.33, 0.22)   # oak
C_DESKTOP = (0.74, 0.55, 0.37)
C_METAL   = (0.22, 0.26, 0.32)
C_CHAIR   = (0.10, 0.13, 0.20)
C_SCREEN  = (0.14, 0.60, 0.80)
C_MINT    = (0.33, 0.95, 0.81)
C_GOLD    = (1.00, 0.75, 0.38)
C_PLANT   = (0.14, 0.67, 0.46)
C_POT     = (0.66, 0.34, 0.29)


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def mat(name, color, *, emission=0.0, rough=0.6, metal=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Roughness"].default_value = rough
    if "Metallic" in bsdf.inputs:
        bsdf.inputs["Metallic"].default_value = metal
    if emission:
        # Blender 4.x renames the emission sockets.
        if "Emission Color" in bsdf.inputs:
            bsdf.inputs["Emission Color"].default_value = (*color, 1.0)
            bsdf.inputs["Emission Strength"].default_value = emission
        elif "Emission" in bsdf.inputs:
            bsdf.inputs["Emission"].default_value = (*color, 1.0)
    return m


def box(name, x, y, z, sx, sy, sz, material):
    """Axis-aligned box; (x,y) is the centre in tile coords, z the base height."""
    bpy.ops.mesh.primitive_cube_add(size=1, location=(x, y, z + sz / 2))
    ob = bpy.context.active_object
    ob.name = name
    ob.scale = (sx / 2, sy / 2, sz / 2)
    bpy.ops.object.transform_apply(scale=True)
    ob.data.materials.append(material)
    return ob


def tile_xy(tx, ty):
    """Map tile coords (origin top-left, y down) to Blender world (y up, centred)."""
    return (tx - W / 2 + 0.5, (H / 2 - 0.5) - ty)


def build(materials):
    M = materials
    # Floor + inset carpet
    box("floor", 0, 0, -0.1, W, H, 0.2, M["floor"])
    box("carpet", 0, 0, 0.0, W - 2.0, H - 2.5, 0.06, M["carpet"])

    # Perimeter walls (low, so the top-down camera still reads the interior)
    t = 0.6
    box("wall_n", 0,  H / 2 - t / 2, 0, W, t, 1.4, M["wall"])
    box("wall_s", 0, -H / 2 + t / 2, 0, W, t, 1.0, M["wall"])
    box("wall_w", -W / 2 + t / 2, 0, 0, t, H, 1.2, M["wall"])
    box("wall_e",  W / 2 - t / 2, 0, 0, t, H, 1.2, M["wall"])

    # --- top signage band -----------------------------------------------------
    box("sign_band", 0, H / 2 - 2.0, 0.9, W - 3, 2.6, 0.25, M["metal"])
    box("sign_face", 0, H / 2 - 2.0, 1.15, 10, 1.6, 0.08, M["mint"])
    _text("RAG SUPPORT LAB", (0, H / 2 - 1.7, 1.25), 1.0, M["wall"])
    _text("G07", (-W / 2 + 4.5, H / 2 - 2.0, 1.25), 1.1, M["floor"])
    _text("SUASECLAB / SCHMALKALDEN", (0, H / 2 - 2.6, 1.22), 0.42, M["mint"])

    # --- desks, monitors, chairs ---------------------------------------------
    n = 0
    for _label, j in ROWS:
        for tx in DESK_COLS:
            n += 1
            cx, cy = tile_xy(tx + 1.5, j + 0.5)   # desk centre (desk spans ~3 tiles)
            # Desk top + legs
            box(f"desk_{n}", cx, cy, 0.0, 3.4, 1.5, 0.75, M["desk"])
            box(f"desktop_{n}", cx, cy, 0.75, 3.4, 1.5, 0.08, M["desktop"])
            # Monitor (slightly back), glowing screen
            box(f"mon_{n}", cx, cy + 0.55, 0.83, 1.8, 0.1, 0.95, M["metal"])
            box(f"screen_{n}", cx, cy + 0.6, 0.95, 1.6, 0.04, 0.75, M["screen"])
            # Keyboard
            box(f"kbd_{n}", cx, cy - 0.3, 0.83, 1.3, 0.5, 0.05, M["metal"])
            # Chair pad (walkable spot in the room) -> dark seat + back
            box(f"chair_{n}", cx, cy - 1.5, 0.0, 1.1, 1.1, 0.5, M["chair"])
            box(f"chairback_{n}", cx, cy - 2.0, 0.0, 1.1, 0.25, 1.0, M["chair"])

    # Row labels A / B / C on both flanks
    for label, j in ROWS:
        ly = tile_xy(0, j + 1)[1]
        for lx in (-W / 2 + 1.2, W / 2 - 1.2):
            _text(label, (lx, ly, 0.3), 1.2, M["mint"])

    # --- server racks down the two side columns ------------------------------
    for tx in (1, W - 2):
        for j in (5, 12, 19):
            cx, cy = tile_xy(tx + 0.5, j + 0.5)
            box(f"rack_{tx}_{j}", cx, cy, 0.0, 1.6, 1.6, 1.3, M["metal"])
            for k in range(4):
                box(f"rackled_{tx}_{j}_{k}", cx - 0.4, cy, 0.3 + k * 0.25, 0.2, 1.3, 0.12,
                    M["mint"] if k % 2 else M["gold"])

    # --- plants -------------------------------------------------------------
    for tx, ty in [(2, 9), (2, 16), (2, 23), (W - 3, 9), (W - 3, 16), (W - 3, 23),
                   (6, 4), (12, 4), (27, 4), (33, 4), (5, 25), (34, 25)]:
        cx, cy = tile_xy(tx, ty)
        box(f"pot_{tx}_{ty}", cx, cy, 0.0, 0.9, 0.9, 0.5, M["pot"])
        box(f"leaf_{tx}_{ty}", cx, cy, 0.5, 1.1, 1.1, 0.6, M["plant"])

    # --- arrivals desk + floor markings (bottom) -----------------------------
    ax, ay = tile_xy(W / 2, H - 3)
    box("arrivals", ax, ay, 0.0, 5.5, 2.0, 0.8, M["metal"])
    box("arrivals_top", ax, ay, 0.8, 5.5, 2.0, 0.08, M["mint"])
    _text("G07 / ARRIVALS", (ax, ay - 1.6, 0.9), 0.5, M["mint"])
    _text("TAKE A SEAT", tile_xy(8, H - 2) + (0.3,), 0.55, M["mint"])
    _text("PRESS SPACE", tile_xy(30, H - 2) + (0.3,), 0.55, M["mint"])

    # Exit marker (gold), bottom-left, matching the pixel-art lab exit
    ex, ey = tile_xy(2, H - 3)
    box("exit", ex, ey, 0.0, 2.4, 1.6, 0.6, M["metal"])
    _text("< EXIT", (ex, ey + 0.2, 0.7), 0.5, M["gold"])


def _text(body, location, size, material):
    bpy.ops.object.text_add(location=location)
    ob = bpy.context.active_object
    ob.data.body = body
    ob.data.size = size
    ob.data.align_x = "CENTER"
    ob.data.align_y = "CENTER"
    ob.data.extrude = 0.02
    ob.rotation_euler = (0, 0, 0)   # lies flat, read from straight above
    ob.data.materials.append(material)
    return ob


def lighting():
    # Even, shadow-soft top light so the top-down read is clean.
    bpy.ops.object.light_add(type="AREA", location=(0, 0, 22))
    key = bpy.context.active_object
    key.data.energy = 9000
    key.data.size = max(W, H) * 1.3
    bpy.ops.object.light_add(type="SUN", location=(6, -6, 25))
    sun = bpy.context.active_object
    sun.data.energy = 2.2
    sun.rotation_euler = (0.25, 0.2, 0.3)
    world = bpy.data.worlds["World"] if bpy.data.worlds else bpy.data.worlds.new("World")
    bpy.context.scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.04, 0.06, 0.10, 1.0)
        bg.inputs[1].default_value = 0.5


def camera():
    cam_data = bpy.data.cameras.new("TopCam")
    cam_data.type = "ORTHO"
    # Render is 1280x896 (10:7); ortho_scale maps to the LONGER render edge (width),
    # so 40 covers the 40-tile width and the 28-tile height follows the aspect.
    cam_data.ortho_scale = W
    cam = bpy.data.objects.new("TopCam", cam_data)
    cam.location = Vector((0, 0, 30))
    cam.rotation_euler = (0, 0, 0)   # straight down -Z
    bpy.context.scene.collection.objects.link(cam)
    bpy.context.scene.camera = cam


def render(out_path):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"          # CPU-reliable headless; EEVEE Next needs a GPU
    sc.cycles.device = "CPU"
    sc.cycles.samples = 64
    sc.cycles.use_denoising = True
    sc.render.resolution_x = W * PX_PER_TILE   # 1280
    sc.render.resolution_y = H * PX_PER_TILE   # 896
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = "PNG"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    sc.render.filepath = str(out_path)
    bpy.ops.render.render(write_still=True)
    print(f"[g07] wrote {out_path}  ({sc.render.resolution_x}x{sc.render.resolution_y})")


def parse_args():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    out = HERE / "out" / "g07_corporate.png"
    save_blend = False
    i = 0
    while i < len(argv):
        if argv[i] == "--out" and i + 1 < len(argv):
            out = Path(argv[i + 1]).resolve()
            i += 2
        elif argv[i] == "--blend":
            save_blend = True
            i += 1
        else:
            i += 1
    return out, save_blend


def main():
    out, save_blend = parse_args()
    reset_scene()
    materials = {
        "floor": mat("floor", C_FLOOR, rough=0.85),
        "carpet": mat("carpet", C_CARPET, rough=0.95),
        "wall": mat("wall", C_WALL, rough=0.7),
        "desk": mat("desk", C_DESK, rough=0.5),
        "desktop": mat("desktop", C_DESKTOP, rough=0.45),
        "metal": mat("metal", C_METAL, rough=0.35, metal=0.7),
        "chair": mat("chair", C_CHAIR, rough=0.6),
        "screen": mat("screen", C_SCREEN, emission=2.5, rough=0.2),
        "mint": mat("mint", C_MINT, emission=1.4, rough=0.3),
        "gold": mat("gold", C_GOLD, emission=1.4, rough=0.3),
        "plant": mat("plant", C_PLANT, rough=0.7),
        "pot": mat("pot", C_POT, rough=0.6),
    }
    build(materials)
    lighting()
    camera()
    if save_blend:
        blend_path = out.with_suffix(".blend")
        bpy.ops.wm.save_as_mainfile(filepath=str(blend_path))
        print(f"[g07] wrote {blend_path}")
    render(out)


if __name__ == "__main__":
    main()

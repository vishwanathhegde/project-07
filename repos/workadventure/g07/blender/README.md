# G07 room — Blender corporate render

One folder, one job: generate the "RAG SUPPORT LAB" room as a **corporate
office** with Blender, instead of the hand-drawn Pillow pixel art in
`../build_map.py`. The layout matches the WorkAdventure room exactly — 40 × 28
tiles (1280 × 896 px), three desk rows A/B/C of seven workstations (21 total),
arrivals desk, server racks, plants, ceiling sign.

## Render it

Needs **Blender 4.x** (CPU is fine) and nothing from the network.

```bash
bash render.sh            # -> out/g07_corporate.png  (1280x896)
bash render.sh --blend    # also writes out/g07_corporate.blend you can open in the GUI
```

On Windows, run it from Debian WSL with Blender installed, or point `BLENDER`
at `blender.exe`:

```bash
BLENDER="/mnt/c/Program Files/Blender Foundation/Blender 4.2/blender.exe" bash render.sh
```

`build_room.py` builds the scene procedurally (edit the palette and layout
constants at the top), uses a top-down **orthographic** camera so the output
lines up tile-for-tile with the room grid, and renders with Cycles/CPU.

## Files

| File | What |
| --- | --- |
| `build_room.py` | Blender Python (`bpy`) scene builder + top-down renderer |
| `render.sh` | headless, offline wrapper around Blender |
| `out/` | render output (git-ignored; created on first run) |

## Using the render in the actual room

The playable room still ships the pixel-art `../room/g07.png` tileset plus the
`../room/map.tmj` collision grid — that keeps WorkAdventure's walkable tiles and
desk zones intact, and it already looks good. This Blender render is a drop-in
**visual** replacement for that artwork; the collision/metadata do not change.

To adopt it as the room floor image, re-export the tileset from the render
(same 32 px grid `../build_map.py` expects) and keep the layer/collision
generation in `build_map.py`. That wiring is intentionally **not** automated
yet — the render is the first deliverable; swapping it into the tileset is a
follow-up so we don't disturb the working map. Until then, it's ideal for the
preview image and the paper figures.

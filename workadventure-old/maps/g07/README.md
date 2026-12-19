# G07 RAG Support Lab — room generator (step 1)

This folder holds the **code** that generates the G07 room. The images and map
are **not committed here** — you run the generators to produce them, then commit
the results and build the lab with them.

## What's here (source only)

| File | Role |
| --- | --- |
| `build_map.py` | draws the top-down room (desks, racks, plants, signage) and writes `room/g07.png` (tileset), `room/map.tmj` (layout + collision) and `preview.png` / `preview.html` |
| `build_script.py` | compiles the desk behaviour from `g07.m4` + `repos/maps` macros into `room/script.js`, then packages `g07.zip` |
| `g07.m4` | desk-role template (uses the course `repos/maps` macros) |
| `room/g07.wam` | WorkAdventure room entry (hand-authored source) |
| `preview.template.html` | source for the standalone offline preview |
| `test.cjs` | map + walkthrough checks |

## Generate the images and map

Run **from this folder**, in Debian WSL (or any shell with the tools below).
Order matters — `build_script.py` makes `script.js`, which `build_map.py` packages.

```bash
# 1. desk script  (needs GNU m4, Node 18+, and repos/maps present)
python3 build_script.py
# 2. room art + map + preview  (needs Python 3 + Pillow + the Consolas Bold font)
python3 build_map.py
# 3. optional checks
node test.cjs
```

This produces `room/g07.png`, `room/map.tmj`, `room/script.js`, `preview.png`,
`preview.html` and `g07.zip`. **Commit those** — they are the lab's room, built
from the code above. (Open `preview.html` to see the room without a server.)

The corporate **Blender** image and the **launchers** that run WorkAdventure
come in the next steps.

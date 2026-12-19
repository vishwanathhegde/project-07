"""Compile the course API macros without modifying the SUASecLab submodules."""
from pathlib import Path
import shutil
import subprocess
import zipfile

root = Path(__file__).resolve().parent
room = root / "room"
maps = root.parents[2] / "repos/maps"   # project-07/repos/maps (this file is workadventure/maps/g07)


def package():
    with zipfile.ZipFile(root / "g07.zip", "w", zipfile.ZIP_DEFLATED) as archive:
        for name in ("g07.wam", "map.tmj", "g07.png", "script.js"):
            archive.write(room / name, name)


if __name__ == "__main__":
    if not (maps / "script_snippets/api/room.m4").is_file():
        raise SystemExit("Initialize repos/maps with git submodule update --init repos/maps")
    m4 = shutil.which("m4") or Path.home() / ".local/share/g07/m4/usr/bin/m4"
    if not Path(m4).is_file():
        raise SystemExit("Install GNU m4 to rebuild the desk script.")
    source = subprocess.check_output([m4, "--fatal-warnings", root / "g07.m4"], cwd=maps, text=True)
    source = "\n".join(line.rstrip() for line in source.strip().splitlines()) + "\n"
    subprocess.run(["node", "--check"], input=source, text=True, check=True)
    (room / "script.js").write_bytes(source.encode())
    subprocess.run(["node", root / "test.cjs"], check=True)
    package()

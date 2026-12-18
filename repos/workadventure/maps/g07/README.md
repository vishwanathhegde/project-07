# G07 RAG Support Lab

Open [preview.html](preview.html) in a browser. Click a seat or walk with WASD or the arrow keys. Press Space for the desk prompt. The offline preview models one visitor and makes no service calls.

## Run WorkAdventure on Windows with Debian WSL

Use Debian WSL with Docker Engine and Docker Compose 2.24.4 or newer.
From the project-07 root in PowerShell, run (the engine is already vendored at
`repos/workadventure`, so there is no submodule step)

    wsl -d Debian -- bash repos/workadventure/maps/g07/local.sh check
    wsl -d Debian -- bash repos/workadventure/maps/g07/local.sh up

Keep that terminal open so WSL stays running during dependency installation and play.
Wait for the game page message, then [open G07](http://play.workadventure.localhost/_/global/maps.workadventure.localhost/g07/map.tmj).
Docker's Started message alone does not mean the web server is ready.

Use a second PowerShell window at the same path for these commands.

    wsl -d Debian -- bash repos/workadventure/maps/g07/local.sh ps
    wsl -d Debian -- bash repos/workadventure/maps/g07/local.sh logs
    wsl -d Debian -- bash repos/workadventure/maps/g07/local.sh down

The launcher copies the vendored `repos/workadventure` engine to
`~/.local/share/g07/workadventure-1.33.11` on first run. It reuses any existing
development copy there and mounts this project's `room/` read-only.
The local profile disables OIDC and Matrix chat. The laboratory exit
and campus desktop require the institutional environment.

## Local single-user Kali desktop

After installation, `local.sh up` also starts the saved desktop. If the room is
already running and the VM is off, use a second terminal at the project root.

    wsl -d Debian -- bash repos/workadventure/maps/g07/desktop.sh run

Reload the room, stand on a chair until the Kali prompt appears, and press
**Space**. Click inside the viewer to send keyboard input to the guest. Close
the panel or walk away to disconnect. Use XFCE's **Shut Down** menu before
stopping WorkAdventure. Closing the panel leaves the VM running.

All desks and tabs share one guest. This is only for a trusted single-user PC.
The viewer listens at `http://127.0.0.1:6087/vnc.html?autoconnect=1&resize=scale`
without a separate login. Other accounts on the same host may be able to
control the desktop. Do not forward the port. The guest has no network card.
It cannot reach the company VM. There is no campus assignment or scoring here.

### First install on another machine

Use Debian WSL2 with writable KVM, QEMU, qemu-img, cpio, gzip, openssl,
genisoimage (isoinfo), Python 3 and Debian's python3-websockify package.
The viewer needs the noVNC client at `repos/noVNC`, which is **not vendored on
this branch yet** — add it (as a subtree, like the engine) before first use.
In a Debian shell from the project root, set `KALI_ISO` to an existing
Kali 2025.2 amd64 installer ISO. The script checks the course SHA-256 before use.

    KALI_ISO=/path/to/kali-linux-2025.2-installer-amd64.iso bash repos/workadventure/maps/g07/desktop.sh install

The unattended installer builds a separate local XFCE and Firefox desktop.
It does not run the campus provisioning scripts. Progress is written to
`~/.local/share/g07/desktop/install.log`. The user is `student`. A random
login password for unlocking XFCE is stored in the private WSL file
`~/.local/share/g07/desktop/password`. Keep it out of Git.
The sparse 32 GiB disk is stored in `../.g07-desktop/` relative to the project root.
Set `G07_STORAGE` to an absolute directory for both install and run to change this.
On this project's Windows host, point it at the lab's VM folder, e.g.
`G07_STORAGE=/mnt/e/VirtualBoxDebian/g07-desktop`.

## WorkAdventure room

The [G07 template](g07.m4) uses the professor's [SUASecLab maps](../../../maps)
macros for initialization, exam mode, desk entry and exit, prompts and embedded panels.
The desk roles follow [the course classroom](../../../maps/script_snippets/templates/hacking.m4).
G07 supplies its own room layout, artwork, local viewer, retry handling and cleanup.

| Mode | Pressing Space at a desk |
| --- | --- |
| Local G07 | Opens the shared local Kali desktop |
| Campus with `hacking` | Opens the scoreboard and the player's assigned workstation |
| Campus with `hacking-guest` | Opens the desk's guest workstation, from `kali-test-10` to `kali-test-30`, without a scoreboard |
| Other campus visitors | Shows an access message |

1. For a staging deployment, extract g07.zip into a dedicated G07 directory in the WorkAdventure map store, preserving the four sibling files. Select g07.wam as the room entry. The checked-in package runs with campus access disabled. The local desktop shortcut only applies to the exact local G07 map URL.
2. Check that the existing lobby is reachable at /~/laboratory.wam before linking back from the campus. To use another route, change the laboratory exitUrl in build_map.py and regenerate. Add an entrance in the campus map editor pointing at the published G07 room URL. The campus map itself is not included.
3. For live use, set the campus constant in a deployment copy of room/script.js to the trusted HTTPS origin hosting the course extensions, scoreboard and viewer. Keep credentials out of the files. Deploy that copy with the other three room files. The packaged ZIP retains the settings present when it was built.
4. Verify the campus service routes and user-room token contract with the administrator. The supplied integration uses query parameters for the session token and viewer password. Check URL log redaction, iframe permissions, and whether the sandbox can fetch the authorization endpoint. Require server-side authorization. The client tag only controls the prompt flow.
5. On staging, check arrival, collision boundaries, classroom exit and re-entry. With a test course account, press Space on a seat, verify the assigned desktop and scoreboard, and walk away to close both. Verify that an account without the course tag cannot start a session. No live campus test is included.

## Maintenance

Run from this directory. Edit `g07.m4` for desk behavior. The generated
`room/script.js` and ZIP are included so players do not need build tools.
To rebuild the script and package with Python 3, Node 18+ and GNU M4 in Debian
WSL, run the following. This leaves the artwork, preview and tile map alone.

    python3 build_script.py

To run only the map, walkthrough and mocked integration checks, use

    node test.cjs

The ready-made room does not require Python. To regenerate art, map, preview and ZIP on Windows, use Python with Pillow and the Consolas Bold font installed.

    python -m pip install Pillow
    python build_map.py
    node test.cjs

The generator replaces room/map.tmj and room/g07.png, so keep layout changes in build_map.py. It packages the existing room/g07.wam and room/script.js unchanged. The HTML source is preview.template.html.

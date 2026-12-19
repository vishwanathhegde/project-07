"""Loopback-only noVNC that embeds the lab's Kali VM screen inside WorkAdventure.

Serves the noVNC client at http://127.0.0.1:6087 and proxies it to the running
Kali libvirt domain's VNC server on 127.0.0.1 (port from `virsh vncdisplay`).
The G07 desk script opens http://127.0.0.1:6087/vnc.html as a co-website, so
pressing SPACE at a desk shows Kali *inside* the room. Loopback only; the panel
may only be embedded by the local WorkAdventure page.

Needs Debian's python3-websockify and the noVNC client at repos/noVNC.
The Kali VM is the one network/test-connectivity.sh boots (domain suas-test-kali),
which has <graphics type="vnc" listen="127.0.0.1"/>.
"""
import subprocess
from pathlib import Path
from urllib.parse import urlsplit

from websockify.websocketproxy import ProxyRequestHandler, WebSocketProxy

HOST = "127.0.0.1:6087"
CLIENT = Path(__file__).resolve().parents[3] / "repos" / "noVNC"
DOMAIN = "suas-test-kali"


def kali_vnc_port():
    """Resolve the Kali domain's VNC TCP port via libvirt (e.g. ':0' -> 5900)."""
    out = subprocess.check_output(
        ["virsh", "-c", "qemu:///system", "vncdisplay", DOMAIN], text=True).strip()
    disp = out.rsplit(":", 1)[-1].split(",")[0]   # "127.0.0.1:0" or ":0" -> "0"
    return 5900 + int(disp)


class LocalViewer(ProxyRequestHandler):
    def parse_request(self):
        if not super().parse_request():
            return False
        path = urlsplit(self.path).path
        if self.headers.get("Host") != HOST or not (
            path.startswith(("/app/", "/core/", "/vendor/"))
            or path in ("/vnc.html", "/defaults.json", "/mandatory.json", "/package.json", "/websockify")
        ) or ".." in path or "%" in path:
            self.send_error(403)
            return False
        return True

    def handle_upgrade(self):
        if self.path != "/websockify" or self.headers.get("Origin") != "http://" + HOST:
            self.send_error(403)
            return
        super().handle_upgrade()

    def end_headers(self):
        # Local demo: allow the G07 preview (any local origin) to embed the viewer.
        self.send_header("Content-Security-Policy", "connect-src 'self' ws://" + HOST)
        self.send_header("Referrer-Policy", "no-referrer")
        super().end_headers()


if __name__ == "__main__":
    if not (CLIENT / "vnc.html").is_file():
        raise SystemExit("repos/noVNC is not vendored - add it (subtree) before using the desk viewer.")
    port = kali_vnc_port()
    print(f"[viewer] noVNC http://{HOST}  ->  Kali VNC 127.0.0.1:{port}")
    WebSocketProxy(RequestHandlerClass=LocalViewer, listen_host="127.0.0.1",
                   listen_port=6087, web=str(CLIENT), file_only=True,
                   target_host="127.0.0.1", target_port=port).start_server()

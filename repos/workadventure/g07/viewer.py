"""Loopback-only noVNC for the G07 single-user desktop."""
from pathlib import Path
from urllib.parse import urlsplit

from websockify.websocketproxy import ProxyRequestHandler, WebSocketProxy

HOST = "127.0.0.1:6087"
CLIENT = Path(__file__).resolve().parents[2] / "noVNC"   # repos/noVNC (sibling of workadventure)
STATE = Path.home() / ".local/share/g07/desktop"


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
        self.send_header("Content-Security-Policy",
                         "frame-ancestors http://play.workadventure.localhost; connect-src 'self' ws://" + HOST)
        self.send_header("Referrer-Policy", "no-referrer")
        super().end_headers()


if __name__ == "__main__":
    if not (CLIENT / "vnc.html").is_file():
        raise SystemExit("Initialize repos/noVNC from the project root first.")
    WebSocketProxy(RequestHandlerClass=LocalViewer, listen_host="127.0.0.1",
                   listen_port=6087, web=str(CLIENT), file_only=True,
                   unix_target=str(STATE / "vnc.sock")).start_server()

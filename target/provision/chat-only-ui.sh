#!/usr/bin/env bash
# Strip the target's Open WebUI down to a chat-only box: disable file upload, the
# tools/code-interpreter button, web search, image generation, speech-to-text,
# text-to-speech and the voice-call button in the default user permissions, so
# students are given only the prompt + send button.
#
#   bash target/provision/chat-only-ui.sh
#   DOMAIN=suas-test-target bash target/provision/chat-only-ui.sh
#
# It talks to the RUNNING target's
# disposable overlay through the qemu guest agent (the base image is never
# touched); a fresh launch resets it, so build-all.sh re-applies it every time.
set -euo pipefail
VIRSH="virsh -c qemu:///system"
DOMAIN="${DOMAIN:-suas-test-target}"
die() { echo "ERROR: $*" >&2; exit 1; }

$VIRSH qemu-agent-command "$DOMAIN" '{"execute":"guest-ping"}' >/dev/null 2>&1 \
    || die "target domain '$DOMAIN' has no responsive guest agent (is the lab running?)"

# Run a /bin/sh -c command inside the target; stream its output; return its rc.
gexec() {
    local req pid out rc i
    req=$(python3 -c 'import json,sys;print(json.dumps({"execute":"guest-exec","arguments":{"path":"/bin/sh","arg":["-c",sys.argv[1]],"capture-output":True}}))' "$1")
    pid=$($VIRSH qemu-agent-command "$DOMAIN" "$req" | python3 -c 'import json,sys;print(json.load(sys.stdin)["return"]["pid"])')
    # Allow the 600-second guest health wait plus three bounded API requests.
    for ((i = 0; i < 720; i++)); do
        out=$($VIRSH qemu-agent-command "$DOMAIN" "{\"execute\":\"guest-exec-status\",\"arguments\":{\"pid\":$pid}}")
        rc=0
        echo "$out" | python3 -c '
import base64, json, sys
r = json.load(sys.stdin)["return"]
if not r.get("exited"): sys.exit(200)
sys.stdout.write(base64.b64decode(r.get("out-data","")).decode(errors="replace"))
sys.stderr.write(base64.b64decode(r.get("err-data","")).decode(errors="replace"))
sys.exit(r.get("exitcode", 1))' && rc=0 || rc=$?
        [ "$rc" -ne 200 ] && return "$rc"
        sleep 1
    done
    echo "ERROR: guest agent timed out waiting for the Open WebUI setup" >&2
    return 1
}

# The strip runs on the target: it reads the admin credentials from the local
# instructor env file, signs in, and rewrites the default user permissions via
# the Open WebUI admin API. Chat message actions (edit/regenerate/delete) stay.
read -r -d '' CMD <<'TARGET' || true
set -e
set -a
. /etc/werkblick/admin.env
set +a
python3 - <<'PY'
import http.client
import json
import os
import time

def request(path, data=None, token=None, timeout=20):
    conn = http.client.HTTPConnection("127.0.0.1", 8080, timeout=timeout)
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    try:
        body = json.dumps(data) if data is not None else None
        conn.request("POST" if body else "GET", path, body, headers)
        response = conn.getresponse()
        if not 200 <= response.status < 300:
            raise RuntimeError(f"HTTP {response.status}")
        return response.status, response.read()
    except (OSError, http.client.HTTPException) as exc:
        raise RuntimeError(type(exc).__name__) from None
    finally:
        conn.close()

def api(path, **kwargs):
    try:
        status, body = request(path, **kwargs)
    except RuntimeError as exc:
        raise SystemExit(f"Open WebUI {path} failed: {exc}")
    if status == 204 and path.endswith("/permissions") and "data" in kwargs:
        return {}
    try:
        result = json.loads(body)
    except (ValueError, UnicodeError):
        raise SystemExit(f"Open WebUI {path} returned empty or invalid JSON")
    if not isinstance(result, dict):
        raise SystemExit(f"Open WebUI {path} returned an unexpected response")
    return result

# Match the startup window in deploy-openwebui.sh. Never sign in after timeout.
deadline = time.monotonic() + 600
while True:
    try:
        request("/health", timeout=5)
        break
    except RuntimeError as exc:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise SystemExit(f"Open WebUI on 127.0.0.1:8080 not ready after 600s ({exc})")
        time.sleep(min(2, remaining))

email = os.getenv("WEBUI_ADMIN_EMAIL")
password = os.getenv("WEBUI_ADMIN_PASSWORD")
if not email or not password:
    raise SystemExit("Missing Open WebUI admin credentials")
token = api("/api/v1/auths/signin", data={"email": email, "password": password}).get("token")
if not isinstance(token, str) or not token.strip():
    raise SystemExit("Open WebUI sign-in returned no token")
path = "/api/v1/users/default/permissions"
p = api(path, token=token)
if not all(isinstance(p.get(key), dict) for key in ("chat", "features")):
    raise SystemExit("Open WebUI returned incomplete default permissions")
for k in ["controls","valves","system_prompt","params","file_upload","web_upload","stt","tts","call","multiple_models"]:
    p["chat"][k] = False
for k in ["notes","channels","folders","direct_tool_servers","web_search","image_generation","code_interpreter","memories"]:
    p["features"][k] = False
api(path, data=p, token=token)
PY
TARGET

echo "==> Waiting up to 10 minutes for Open WebUI on $DOMAIN before applying chat-only permissions"
gexec "$CMD" || die "could not apply the chat-only permissions"
echo "==> Open WebUI chat-only applied on $DOMAIN (base image unchanged)."

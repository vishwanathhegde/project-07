#!/usr/bin/env bash
# Strip the target's Open WebUI down to a chat-only box: disable file upload, the
# tools/code-interpreter button, web search, image generation, speech-to-text,
# text-to-speech and the voice-call button in the default user permissions, so
# students are given only the prompt + send button.
#
#   bash target/scripts/05-chat-only-ui.sh
#   DOMAIN=suas-test-target bash target/scripts/05-chat-only-ui.sh
#
# Applies in BOTH secure and vulnerable mode. It talks to the RUNNING target's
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
    for ((i = 0; i < 120; i++)); do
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
    return 1
}

# The strip runs on the target: it reads the admin credentials from the local
# instructor env file, signs in, and rewrites the default user permissions via
# the Open WebUI admin API. Chat message actions (edit/regenerate/delete) stay.
read -r -d '' CMD <<'TARGET' || true
set -e
. /etc/werkblick/admin.env
BASE=http://127.0.0.1:8080
for i in $(seq 1 60); do curl -fsS "$BASE/health" >/dev/null 2>&1 && break; sleep 2; done
TOK=$(curl -fsS -X POST "$BASE/api/v1/auths/signin" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$WEBUI_ADMIN_EMAIL\",\"password\":\"$WEBUI_ADMIN_PASSWORD\"}" \
  | python3 -c 'import json,sys;print(json.load(sys.stdin)["token"])')
NEW=$(curl -fsS "$BASE/api/v1/users/default/permissions" -H "Authorization: Bearer $TOK" | python3 -c '
import json, sys
p = json.load(sys.stdin)
for k in ["controls","valves","system_prompt","params","file_upload","web_upload","stt","tts","call","multiple_models"]:
    p["chat"][k] = False
for k in ["notes","channels","folders","direct_tool_servers","web_search","image_generation","code_interpreter","memories"]:
    p["features"][k] = False
print(json.dumps(p))')
curl -fsS -X POST "$BASE/api/v1/users/default/permissions" -H "Authorization: Bearer $TOK" \
  -H 'Content-Type: application/json' -d "$NEW" -o /dev/null -w 'default permissions updated: http=%{http_code}\n'
TARGET

echo "==> Stripping Open WebUI to a chat-only box on $DOMAIN"
gexec "$CMD" || die "could not apply the chat-only permissions"
echo "==> Open WebUI chat-only applied on $DOMAIN (base image unchanged)."

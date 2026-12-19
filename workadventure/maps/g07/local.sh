#!/usr/bin/env bash
# Start WorkAdventure locally with the G07 room (OIDC/Matrix off), served from
# the root workadventure/ engine. The desk-to-Kali viewer is viewer.py, started
# by build-all.sh. Reuses the SUASecLab maps macros from repos/maps.
#
#   bash local.sh up      # copy engine (first run), publish room, compose up -d
#   bash local.sh down    # stop
#   bash local.sh ps|logs|refresh|check
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)        # project-07 root (this is workadventure/maps/g07)
export G07_ROOM="$here/room"
src="${WA_SOURCE:-$root/workadventure}"   # the engine lives at the repo root
run="$HOME/.local/share/g07/workadventure-1.33.11"
mode=${1:-up}

publish_classroom() {
    local classroom="$run/maps/professor-g07" design="$root/repos/maps/hacking"
    [[ -f "$design/g07.png" ]] || design="$G07_ROOM"
    mkdir -p "$classroom"
    if [[ "$design" == "$G07_ROOM" ]]; then
        cp "$design/map.tmj" "$classroom/map.json"
    else
        cp "$design/map.json" "$classroom/map.json"
    fi
    cp "$design/g07.png" "$classroom/g07.png"
    sed 's@maps.workadventure.localhost/g07/map.tmj@maps.workadventure.localhost/professor-g07/map.json@g' \
        "$G07_ROOM/script.js" > "$classroom/script.js"
}

if [[ "$mode" == check || ( "$mode" == up && ! -d "$run" ) ]]; then
    [[ -f "$src/docker-compose.yaml" ]] \
        || { echo "WorkAdventure engine not found at $src (expected the root workadventure/ folder)." >&2; exit 1; }
fi

case "$mode" in
    up)
        if [[ ! -d "$run" ]]; then
            mkdir -p "$(dirname "$run")"
            tmp=$(mktemp -d "$run.XXXXXX")
            tar -C "$src" --exclude=.git --exclude=node_modules -cf - . | tar -C "$tmp" -xf -
            sed -i 's/\r$//' "$tmp"/*.sh "$tmp"/synapse/start.sh 2>/dev/null || true
            chmod +x "$tmp"/*.sh 2>/dev/null || true
            mv -T "$tmp" "$run"
        fi
        [[ -f "$G07_ROOM/script.js" ]] || python3 "$here/build_script.py"
        publish_classroom
        set -- up -d ;;
    refresh) publish_classroom; exit 0 ;;
    check) run="$src"; set -- config --quiet ;;
    logs) set -- logs --tail=60 -f messages play maps back reverse-proxy ;;
    ps) set -- ps --all ;;
    down) ;;
    *) echo "Use up, down, refresh, check, ps or logs" >&2; exit 2 ;;
esac

cd "$run"
compose=(docker compose -p g07local --env-file .env.template -f docker-compose.yaml)
extra=()
if [[ "${FULL:-0}" == 1 ]]; then
    # Full stack: OIDC login + Synapse chat stay on.
    compose+=(-f "$here/full.yaml")
else
    # Anonymous local play: OIDC off, Synapse chat off.
    [[ -f docker-compose-no-oidc.yaml ]] && compose+=(-f docker-compose-no-oidc.yaml)
    compose+=(-f "$here/local.yaml")
    # deploy.replicas:0 is ignored by `docker compose up` (non-swarm), so actually
    # drop the heavy, non-essential services with --scale to fit low-RAM hosts.
    [[ "${1:-}" == up ]] && extra=(--scale synapse=0 --scale oidc-server-mock=0 --scale redisinsight=0)
fi
"${compose[@]}" "$@" ${extra[@]+"${extra[@]}"}

if [[ "$mode" == up ]]; then
    echo "WorkAdventure starting (detached). First run builds images (needs internet)."
    echo "Open G07: http://play.workadventure.localhost/_/global/maps.workadventure.localhost/g07/map.tmj"
    echo "Stop with: bash $here/local.sh down"
fi

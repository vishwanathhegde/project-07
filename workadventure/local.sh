#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
export G07_ROOM="$here/room"
src="${WA_SOURCE:-$here/../repos/workadventure}"
run="$HOME/.local/share/g07/workadventure-1.33.11"
mode=${1:-up}
if [[ "$mode" == check || ( "$mode" == up && ! -d "$run" ) ]]; then
    if [[ ! -f "$src/docker-compose.yaml" ]]; then
        echo "From the project root run: git submodule update --init --depth 1 repos/workadventure" >&2
        exit 1
    fi
fi
case "$mode" in
    up)
        if [[ ! -d "$run" ]]; then
            mkdir -p "$(dirname "$run")"
            tmp=$(mktemp -d "$run.XXXXXX")
            tar -C "$src" --exclude=.git --exclude=node_modules -cf - . | tar -C "$tmp" -xf -
            sed -i 's/\r$//' "$tmp"/*.sh "$tmp"/synapse/start.sh
            chmod +x "$tmp"/*.sh
            mv -T "$tmp" "$run"
        fi
        set -- up -d ;;
    check) run="$src"; set -- config --quiet ;;
    logs) set -- logs --tail=60 -f messages play maps back reverse-proxy ;;
    ps) set -- ps --all ;;
    down) ;;
    *) echo "Use up, check, ps, logs or down" >&2; exit 2 ;;
esac
cd "$run"
compose=(docker compose -p g07local --env-file .env.template
    -f docker-compose.yaml -f docker-compose-no-oidc.yaml -f "$here/local.yaml")
"${compose[@]}" "$@"
if [[ "$mode" == up ]]; then
    desktop="$HOME/.local/share/g07/desktop"
    if [[ -f "$desktop/installed" ]] && flock -n "$desktop/vm.lock" true; then
        bash "$here/desktop.sh" run &
    fi
    # Keep a foreground WSL process alive even while Docker runs detached.
    echo "Keep this terminal open. Run local.sh down in another terminal to stop."
    url=http://play.workadventure.localhost/_/global/maps.workadventure.localhost/g07/map.tmj
    echo "Waiting for WorkAdventure. First startup installs dependencies."
    proxy=$("${compose[@]}" ps -q reverse-proxy)
    while true; do
        if [[ -n "$("${compose[@]}" ps --all --status exited -q play maps back messages reverse-proxy)" ]]; then
            echo "A service stopped. Check local.sh ps and local.sh logs in another terminal."
            break
        fi
        if curl -fsS --max-time 10 -o /dev/null "$url" 2>/dev/null &&
           curl -fsS --max-time 5 -o /dev/null http://maps.workadventure.localhost/g07/map.tmj 2>/dev/null; then
            echo "Game page responding: $url"
            break
        fi
        sleep 5
    done
    docker wait "$proxy" >/dev/null
    wait
fi

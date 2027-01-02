#!/bin/bash
# Packer runs this inside Kali before the desktop and network helpers.
set -euo pipefail
packages=(
    zenity firefox-esr xfce4-terminal mousepad
    curl jq nmap iproute2 iputils-ping network-manager ca-certificates
    python3-venv python-is-python3 python3-mechanize python3-requests
)
options=(-o Acquire::Retries=3 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30)

download() {
    apt-get "${options[@]}" -y --no-install-recommends --download-only install "${packages[@]}"
}

# Try the installer's package lists first. Reuse verified archives in APT's
# cache across attempts. Never retry a failed dpkg configuration as a download.
if ! download; then
    echo "Kali package download failed. Checking the direct Kali mirror." >&2
    for attempt in 1 2 3 4; do
        if getent ahosts kali.download >/dev/null; then
            break
        fi
        if (( attempt == 4 )); then
            echo "Kali guest DNS cannot resolve kali.download. Check guest and host networking." >&2
            exit 1
        fi
        sleep 10
    done

    # Isolate the fallback source and indexes. Keep normal signature checks,
    # the existing sources and the installed machine's resolver untouched.
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    chmod 755 "$work"
    mkdir "$work/lists"
    echo 'deb https://kali.download/kali kali-rolling main contrib non-free non-free-firmware' > "$work/kali.list"
    chmod 644 "$work/kali.list"
    options+=(-o "Dir::Etc::sourcelist=$work/kali.list" -o Dir::Etc::sourceparts=-
              -o "Dir::State::lists=$work/lists" -o Acquire::Languages=none)
    apt-get "${options[@]}" --error-on=any update
    download
fi

apt-get "${options[@]}" -y --no-install-recommends --no-download install "${packages[@]}"

#!/usr/bin/env bash
# Create (or update) and start the isolated libvirt network. Safe to re-run.
set -euo pipefail

NET_NAME="suaseclab-isolated"
NET_XML="$(cd "$(dirname "$0")" && pwd)/net-isolated.xml"
VIRSH="virsh -c qemu:///system"

# net-define on an existing network just updates its stored definition.
$VIRSH net-define "$NET_XML" >/dev/null
echo "[network] defined $NET_NAME"

if [ "$($VIRSH net-info "$NET_NAME" | awk '/^Active:/ {print $2}')" != "yes" ]; then
    $VIRSH net-start "$NET_NAME"
else
    echo "[network] $NET_NAME already running (restart it to apply XML changes:"
    echo "          virsh -c qemu:///system net-destroy $NET_NAME && $0)"
fi

$VIRSH net-autostart "$NET_NAME" >/dev/null
$VIRSH net-info "$NET_NAME"

#!/usr/bin/env bash
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)   # project-07 root (this folder is repos/workadventure/maps/g07)
state="$HOME/.local/share/g07/desktop"
# The 32 GiB desktop disk lives OUTSIDE the repo. On this project's Windows host,
# set G07_STORAGE=/mnt/e/VirtualBoxDebian/g07-desktop (the lab's VM folder).
storage="${G07_STORAGE:-$root/../.g07-desktop}"
mkdir -p "$state" "$storage"
cd "$state"
disk="$storage/kali-desktop.qcow2"
exec 9>vm.lock
flock -n 9 || { echo "G07 desktop already running"; exit 1; }
vm=(qemu-system-x86_64 -name G07-desktop -accel kvm -cpu host -smp 2 -m 2560
    -drive "file=$disk,format=qcow2,if=virtio" -nic none -vga std -usb -device usb-tablet
    -display none -monitor unix:monitor.sock,server=on,wait=off -vnc unix:vnc.sock)
case "${1:-run}" in
install)
    [[ ! -e "$disk" && ! -e password ]] || { echo "Refusing to overwrite an existing desktop"; exit 1; }
    iso=${KALI_ISO:-$HOME/.cache/packer/8368eccf04dc0d8baefaf01921c3580e28d622c7.iso}
    echo "5723d46414b45575aa8e199740bbfde49e5b2501715ea999f0573e94d61e39d3  $iso" | sha256sum -c -
    reader=$(command -v isoinfo || echo "$storage/iso-tools/usr/bin/isoinfo")
    "$reader" -R -i "$iso" -x /install.amd/vmlinuz > vmlinuz
    "$reader" -R -i "$iso" -x /install.amd/initrd.gz > initrd.gz
    test -s vmlinuz && test -s initrd.gz || exit 1
    openssl rand -hex 12 > password
    hash=$(openssl passwd -6 -stdin < password)
    sed "s|@HASH@|$hash|" "$here/desktop.cfg" > preseed.cfg
    echo preseed.cfg | cpio -o -H newc | gzip >> initrd.gz
    qemu-img create -f qcow2 "$disk" 32G
    "${vm[@]}" -cdrom "$iso" -kernel vmlinuz -initrd initrd.gz -serial file:install.log \
       -append 'auto=true priority=critical locale=en_US.UTF-8 keymap=us hostname=g07-desktop domain=local console=ttyS0,115200n8 DEBIAN_FRONTEND=text' -no-reboot
    grep -q G07_INSTALLED install.log || { echo "Installation incomplete. See $state/install.log"; exit 1; }
    touch installed ;;
run) [[ -f installed && -f "$disk" ]] || { echo "Run desktop.sh install first"; exit 1; } ;;
*) echo "Use install or run"; exit 2 ;;
esac
python3 "$here/viewer.py" 9>&- &
viewer=$!
trap 'kill "$viewer" 2>/dev/null || true' EXIT
sleep 1
kill -0 "$viewer" || { echo "Could not start the local noVNC viewer"; exit 1; }
echo "Running G07 desktop. Use the XFCE Shut Down menu to exit."
"${vm[@]}" -boot c

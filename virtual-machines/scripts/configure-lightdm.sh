#!/bin/bash
set -eu

dir=/etc/lightdm
source_file=/tmp/lightdm.conf
test -s "$source_file" || { echo "Missing LightDM configuration" >&2; exit 1; }
test -d "$dir" || { echo "LightDM is not installed" >&2; exit 1; }

# Never force a filesystem writable after a kernel error. Test the actual
# destination and keep the old configuration until the new file is complete.
for attempt in {1..25}; do
    if tmp=$(mktemp "$dir/.g07.XXXXXXXX"); then
        trap 'rm -f -- "$tmp"' EXIT
        install -m 0644 "$source_file" "$tmp"
        sync -f "$tmp"
        mv -fT "$tmp" "$dir/lightdm.conf"
        trap - EXIT
        cmp "$source_file" "$dir/lightdm.conf"
        rm -f "$source_file"
        exit 0
    fi
    if (( attempt == 1 )); then
        echo "Kali cannot write to $dir. Checking guest storage." >&2
        findmnt -T "$dir" -o TARGET,SOURCE,FSTYPE,OPTIONS || true
        df -h "$dir" || true
    fi
    (( attempt == 25 )) || sleep 5
done
echo "Kali storage still unwritable after 120 seconds. Stopping provisioning." >&2
findmnt -T "$dir" -o TARGET,SOURCE,FSTYPE,OPTIONS || true
dmesg | grep -Ei 'I/O error|EXT4-fs|read-only|virtio_blk|journal abort' | tail -30 || true
exit 1

# Kali build SSH timeout investigation

## Finding

Packer exhausted the 90-minute SSH wait and removed the staged output.
The ISO had already been downloaded. The original staging directory was empty
and no installer transcript was found. The specific reason SSH was unavailable
remains undetermined.

## Evidence and contributing factors

Packer sends boot options to the installer over VNC. The installer loads the
preseed, partitions the disk, installs packages and enables SSH. The installed
guest must reboot before Packer can authenticate. The same deadline covers
all these steps. The original configuration also requested a full rolling
upgrade, making the duration sensitive to mirror speed and package changes.
An unanswered installer question, boot failure or SSH authentication problem
could produce the same final error.

On the same WSL host, the retry used the cached Kali 2026.4 installer,
explicit unattended boot options and no full upgrade. The console showed
base installation, then GRUB at around 48 minutes. Packer logged a successful
SSH connection by 57 minutes and started provisioning. This was within the
original deadline. Two settings changed together, so this result cannot
isolate either change or establish that the upgrade caused the timeout.

## Prevention and verification

The new three-hour default adds headroom for slower machines. Skipping the
full upgrade leaves installed packages at their installation versions unless
subsequent package operations update them. Refresh the pinned ISO as needed.
Build-time package downloads still require connectivity.

On a provisioned disposable host with no cached Kali image, run
`bash build-all.sh`. To exercise the build on an existing lab, use
`REBUILD_KALI=1 bash build-all.sh build` only when no session is running.
This replaces the cached Kali image on success. Verify SSH connection,
provisioning completion, image validation and the release marker separately.

The script prints elapsed time and allocated disk space every minute.
Allocation can stay flat while the VM is busy. If progress appears stalled,
inspect the local VNC console before timeout and record the exact installer
stage or error without credentials. Check the printed staging directory's
`progress.log` for the last milestone. It survives Packer cleanup and moves
to `build-kali/last-success.log` after image validation. A second-host build
and a full run with the new monitoring code remain unverified.

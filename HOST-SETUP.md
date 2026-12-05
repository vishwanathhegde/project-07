# Host setup: replicate the lab on another PC

This takes a fresh **Debian 13 (trixie)** machine to the point where
`bash build-all.sh` works. All the steps are automated in
[`setup-host.sh`](setup-host.sh). This page explains what that script does, so
you can also run the steps by hand.

## Requirements

- A 64-bit Intel or AMD CPU with hardware virtualization (VT-x / AMD-V) turned
  on in the BIOS/UEFI. If the Debian 13 host is itself a VM, nested
  virtualization must be on for it.
- At least 8 GB RAM for Debian. The target (4 GB) and Kali (4 GB) run at the
  same time during the test, but only touch the memory they actually use.
- About 30 GB free disk, plus internet access for the build.
- A normal user with `sudo`.
- `systemd` as init. That's the Debian default; check with `cat /proc/1/comm`,
  which should print `systemd`.

## Quick way: one script

```bash
git clone <repo-url> project-07 && cd project-07
sudo bash setup-host.sh
# log out and back in (or reboot) so the new groups apply
bash build-all.sh
```

`setup-host.sh` is safe to re-run. It prints `Host ready.` at the end, or
stops with an `ERROR:` line that says what's missing.

## What the script does (manual equivalent)

### 1. Packages: QEMU/KVM, libvirt, helpers

```bash
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
    qemu-system-x86 qemu-utils \
    libvirt-daemon-system libvirt-clients dnsmasq-base \
    python3 kmod procps iproute2 \
    git rsync curl wget gpg ca-certificates
```

| Package | Why |
|---|---|
| `qemu-system-x86`, `qemu-utils` | the hypervisor (QEMU + KVM) and `qemu-img` |
| `libvirt-daemon-system`, `libvirt-clients` | libvirtd and `virsh` for the network and test VMs |
| `dnsmasq-base` | DHCP server libvirt runs on the isolated network |
| `python3` | used by the test to parse guest-agent JSON |
| `kmod`, `procps`, `iproute2` | `modprobe`, `ps`, `ip` (missing on very minimal Debian images) |
| `git rsync curl wget gpg ca-certificates` | fetching the repo and Packer |

### 2. KVM kernel module and `/dev/kvm`

```bash
grep -qw vmx /proc/cpuinfo && M=kvm_intel || M=kvm_amd
sudo modprobe $M
echo $M | sudo tee /etc/modules-load.d/suaseclab-kvm.conf      # load at every boot
# Packer runs QEMU as your user, so /dev/kvm must be group kvm, mode 0660:
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0660"' | sudo tee /etc/udev/rules.d/65-suaseclab-kvm.rules
sudo chgrp kvm /dev/kvm && sudo chmod 0660 /dev/kvm
ls -l /dev/kvm        # expect: crw-rw---- 1 root kvm ...
```

The script writes the udev rule only if udev didn't already set `root:kvm 0660`.
On a normal Debian install udev does it on its own.

### 3. Packer (from HashiCorp's apt repo)

```bash
curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp.gpg] https://apt.releases.hashicorp.com $(. /etc/os-release; echo $VERSION_CODENAME) main" \
  | sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt-get update && sudo apt-get install -y packer
```

If HashiCorp has no repo for `trixie` yet, the script uses `bookworm` instead.
Packer is a single static binary, so that works.

The QEMU plugin for Packer is downloaded on first use by `packer init`, which
`build-all.sh` runs. It goes to `~/.config/packer/plugins/`.

### 4. libvirt daemon

```bash
sudo systemctl enable --now libvirtd
```

### 5. Groups

```bash
sudo usermod -aG libvirt,kvm "$USER"
# log out and back in
```

- `kvm` lets Packer use `/dev/kvm`.
- `libvirt` lets you use `virsh -c qemu:///system` without sudo.

## Check the host is ready

```bash
ls -l /dev/kvm                          # crw-rw---- root kvm
id | grep -o -E 'libvirt|kvm'           # both listed
systemctl is-active libvirtd            # active
virsh -c qemu:///system uri             # qemu:///system
packer version                          # Packer v1.x
```

Then go on with [RUN-TESTS.md](RUN-TESTS.md): `bash build-all.sh`, then
`bash network/test-connectivity.sh`.

## Where things are stored

Everything goes inside the repo folder or your home directory on the Debian
host:

| What | Where |
|---|---|
| apt packages | `/var/cache/apt` |
| Packer QEMU plugin | `~/.config/packer/plugins/` |
| downloaded ISOs | `~/.cache/packer/` (override with `PACKER_CACHE_DIR=...`) |
| built images | `<repo>/output/target/target.qcow2`, `<repo>/output/kali/kali.qcow2` |
| test copies of the images | libvirt pool `suaseclab` at `/var/lib/libvirt/images/suaseclab/` |

# Host setup: replicate the lab on another PC

Every step is a script. Internet is needed in two places:

- [`fetch-offline.sh`](fetch-offline.sh), once, on any online Debian 13
  machine. It downloads the host tools and ISOs.
- The **target build** inside [`build-all.sh`](build-all.sh). The target VM
  downloads its RAG stack (Docker, Ollama, images, models, wheels, about
  3.5 GB) through Packer's NAT, so the lab machine must be online for this
  step. `build-all.sh` checks this before it starts.

[`setup-host.sh`](setup-host.sh) and the Kali build use only the downloaded
`offline/` folders. The finished VMs never need internet.

## Requirements of the lab machine

- Debian 13 (trixie), amd64, with `systemd` as init (the Debian default).
- A CPU with hardware virtualization (VT-x / AMD-V) turned on in the
  BIOS/UEFI. If the Debian host is itself a VM, nested virtualization must be
  on for it.
- At least 8 GB RAM, about 40 GB free disk.
- A normal user with `sudo`.

## The three commands

```bash
# 1. ONCE, on any ONLINE Debian 13 machine (can be the lab machine itself):
sudo bash fetch-offline.sh

# 2. Copy the whole repo folder, INCLUDING offline/, target/offline/ and
#    attacker/offline/, to the lab machine (USB disk, network share, ...).

# 3. On the lab machine:
sudo bash setup-host.sh          # offline; then log out and back in (new groups)
bash build-all.sh                # needs internet for the target build; verifies and leaves the assessment pair active
```

## What fetch-offline.sh downloads

| Downloaded to | What | Why |
|---|---|---|
| `target/offline/iso/` | `debian-13.8.0-amd64-netinst.iso` (sha256 pinned) | The target installs from it; it contains openssh-server, iputils-ping and sudo |
| `attacker/offline/iso/` | `kali-linux-2026.3-installer-amd64.iso`, the full installer (sha256 pinned) | Kali installs from it, tools included; the netinst ISO would need internet |
| `offline/debs/` | QEMU, libvirt, dnsmasq, python3, … **with every dependency**, plus a `Packages` index | `setup-host.sh` installs from this local apt repo |
| `offline/bin/packer` | Packer 1.16.3 (checksum from HashiCorp verified) | The build tool |
| `offline/packer-plugins/` | Packer QEMU plugin | Packer needs it to drive QEMU |
| `*/offline/SHA256SUMS` | checksums of every downloaded file | To check a copied bundle |

It also checks that each ISO really contains every package its VM installs,
so a missing package fails here, online, not later during an offline build.
Re-running it keeps files that are already present and correct.

## What setup-host.sh does (offline)

1. **Packages:** installs `qemu-system-x86`, `qemu-utils`,
   `libvirt-daemon-system`, `libvirt-clients`, `dnsmasq-base`, `python3`,
   `kmod`, `procps`, `iproute2`, `rsync`, `sudo` from `offline/debs/`. apt is
   given its own sources list and package lists, so it sees only the bundle and
   never contacts a mirror.
2. **KVM:** loads `kvm_intel` or `kvm_amd`, makes it load at every boot
   (`/etc/modules-load.d/suaseclab-kvm.conf`), and makes sure `/dev/kvm` is
   `root:kvm 0660` (adds `/etc/udev/rules.d/65-suaseclab-kvm.rules` if udev
   didn't).
3. **Packer:** copies `offline/bin/packer` to `/usr/local/bin/packer`.
4. **libvirt:** `systemctl enable --now libvirtd`.
5. **Groups:** adds your user to `libvirt` (use `virsh -c qemu:///system`
   without sudo) and `kvm` (Packer uses `/dev/kvm`).

Safe to re-run: everything already done is left as it is.

## Check the host is ready

```bash
ls -l /dev/kvm                          # crw-rw---- root kvm
id | grep -o -E 'libvirt|kvm'           # both listed
systemctl is-active libvirtd            # active
virsh -c qemu:///system uri             # qemu:///system
packer version                          # Packer v1.16.3
```

Then continue with [RUN-TESTS.md](RUN-TESTS.md).

## Where things are stored

Everything stays inside the repo folder, next to what uses it, plus the
system packages:

| What | Where |
|---|---|
| downloaded host packages, Packer, plugin | `offline/` |
| Debian ISO, built target image | `target/offline/iso/`, `target/output/target.qcow2` |
| Kali ISO, built Kali image | `attacker/offline/iso/`, `attacker/output/kali.qcow2` |
| test copies of the images | libvirt pool `suaseclab` at `/var/lib/libvirt/images/suaseclab/` |

## Werkblick support and AI

The host bundle includes target/offline/portal for Debian 13 amd64. Refresh it with
`sudo bash fetch-offline.sh` online. Script 01 still downloads the RAG client wheels,
Docker images and models during the target build. The indexer and retrieval service
reuse /opt/rag-lab/venv. No extra host ports, model downloads at runtime or cloud keys
are needed. See [RAG deployment](target/rag/README.md#deployment) before upgrading an
existing WebUI installation. Preserve the existing VM disks and admin credentials.

## Instructor workstation

Refresh the offline bundle for Git and python3-venv. Use a private local Linux
directory outside the repository and Kali share for G07_OUTPUT. Allow extra free
space for a full readback of the larger base disk and accumulated overlays.
The host CLI reuses the portal wheels. Target installation includes the QEMU
guest agent for private post-boot checks. Review the [build procedure](evaluation/docs/REPRODUCIBILITY.md)
and [reset safeguards](evaluation/docs/RESET.md) before assigning a pair.

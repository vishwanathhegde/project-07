# How to run and test the NETWORK milestone

Run every command below **on the Debian 13 host**, from the repo root, as a
normal user (not root).

> On this Windows PC, the Debian 13 host VM (and anything WSL- or VM-related)
> lives in `E:\VirtualBoxDebian`. Don't create VMs anywhere else. If the Debian
> host is itself a VM, nested virtualization must be enabled for it, or
> `/dev/kvm` won't exist inside it.

---

## 0. One-time host setup

```bash
sudo apt update
sudo apt install qemu-system-x86 qemu-utils libvirt-daemon-system libvirt-clients python3 git
# Packer (HashiCorp apt repo):
wget -O- https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp.gpg] https://apt.releases.hashicorp.com $(. /etc/os-release; echo $VERSION_CODENAME) main" \
  | sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt update && sudo apt install packer

sudo usermod -aG libvirt,kvm "$USER"
# log out and back in (or reboot) so the new groups apply
```

Check the host is ready. Every line should print something and no errors:

```bash
ls -l /dev/kvm                     # must exist
groups | grep -E 'libvirt|kvm'     # both groups listed
virsh -c qemu:///system uri        # qemu:///system
packer version
```

## 1. Get the code onto the host

```bash
git clone <repo-url> project-07 && cd project-07
git checkout dev-vid
```

If you copy the files over by hand instead of using git, make sure the `.sh`
and `.cfg` files have Unix (LF) line endings:
`find . -name '*.sh' -o -name '*.cfg' -o -name '*.hcl' | xargs sed -i 's/\r$//'`.

## 2. Build everything

```bash
bash build-all.sh
```

What happens, in order:

1. `network/setup-network.sh` creates and starts the `suaseclab-isolated`
   network (10.10.10.0/24).
2. Packer downloads Debian 13.8 netinst and installs the bare target, which
   produces `output/target/target.qcow2`. This takes about 10–20 min.
3. Packer downloads Kali 2026.3 netinst, installs Kali, and runs
   `attacker/scripts/01-install-tools.sh`, which produces
   `output/kali/kali.qcow2`. This takes about 30–90 min, depending on mirror
   speed.

ISOs are cached in `packer_cache/`, so rebuilds don't download them again.

**Watching an install:** the builds run headless. Packer prints a line like
`vnc://127.0.0.1:59xx`. Connect any VNC viewer to it to watch the installer.

## 3. Run the connectivity test

```bash
bash network/test-connectivity.sh
```

Expected output (the end of it):

```
[test] target = 10.10.10.10   kali = 10.10.10.20
[test] Kali -> target: ping -c 3 10.10.10.10
3 packets transmitted, 3 received, 0% packet loss ...
[test] Kali -> internet: ping -c 1 1.1.1.1 (expected to fail)
ping: connect: Network is unreachable
------------------------------------------------------------
  Kali -> target (10.10.10.10) : reachable   OK
  Kali -> internet             : blocked     OK
------------------------------------------------------------
RESULT: PASS
```

The first run copies both images into the libvirt pool
`/var/lib/libvirt/images/suaseclab`. Later runs skip the copy unless you rebuilt
an image. Each run boots throw-away overlay disks, so the built images never
change. The VMs are destroyed when the test ends.

To keep the VMs running so you can poke around:

```bash
KEEP=1 bash network/test-connectivity.sh
virsh -c qemu:///system console suas-test-kali      # login kali/kali, Ctrl+] to leave
virsh -c qemu:///system destroy suas-test-kali       # stop them when done
virsh -c qemu:///system destroy suas-test-target
```

## 4. Re-running

| You want to…                     | Run                                                                 |
|----------------------------------|---------------------------------------------------------------------|
| repeat the test only             | `bash network/test-connectivity.sh`                                 |
| rebuild only the target          | `packer build -force target/rag.pkr.hcl`, then the test             |
| rebuild only Kali                | `packer build -force attacker/kali.pkr.hcl`, then the test          |
| rebuild everything               | `bash build-all.sh`, then the test                                  |
| apply an edited `net-isolated.xml` | `virsh -c qemu:///system net-destroy suaseclab-isolated && bash network/setup-network.sh` |

## 5. Full cleanup (back to a clean host)

```bash
V="virsh -c qemu:///system"
$V destroy suas-test-kali; $V destroy suas-test-target           # if still running
for v in target-base kali-base target-run kali-run; do $V vol-delete --pool suaseclab $v.qcow2; done
$V pool-destroy suaseclab; $V pool-delete suaseclab; $V pool-undefine suaseclab
$V net-destroy suaseclab-isolated; $V net-undefine suaseclab-isolated
rm -rf output/ packer_cache/
```

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `/dev/kvm missing` | Enable VT-x/AMD-V in BIOS. If the Debian host is a VM, enable nested virtualization for it. |
| `cannot reach qemu:///system` | User isn't in the `libvirt` group yet; log out and back in. |
| Packer stuck at `Waiting for SSH` for a long time | Watch the installer over VNC (see step 2). Usually a mirror or network problem on the host. |
| Packer `boot_command` typed into nothing | The host is slow. Raise `boot_wait` in the `.pkr.hcl` (e.g. `"15s"`). |
| ISO download 404 | A mirror moved the file. Override it: `packer build -var 'iso_urls=["<new url>"]' -var 'iso_checksum=sha256:<hash>' ...` |
| Test: `got no DHCP lease` | `virsh -c qemu:///system net-dhcp-leases suaseclab-isolated`; open the VM console to check it booted. |
| Test: `Kali guest agent not responding` | Kali image built without `qemu-guest-agent`. Rebuild Kali. |

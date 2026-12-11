# How to run and test the NETWORK milestone

Run every command below **on the Debian 13 host**, from the repo root, as a
normal user (not root).

> On this Windows PC, the Debian 13 host (and anything WSL- or VM-related)
> lives in `E:\VirtualBoxDebian`. Don't create VMs anywhere else. If the Debian
> host is itself virtualized, nested virtualization must be on, or `/dev/kvm`
> won't exist.

---

## 0. One-time host setup

This installs KVM, QEMU, libvirt and Packer, loads the KVM module and sets the
groups. Every step is explained in [HOST-SETUP.md](HOST-SETUP.md).

```bash
sudo bash setup-host.sh
# log out and back in (or reboot) so the new groups apply
```

Check the host is ready. Each command should succeed:

```bash
ls -l /dev/kvm                     # must exist
groups | grep -E 'libvirt|kvm'     # both groups listed
virsh -c qemu:///system uri        # prints qemu:///system
packer version
```

## 1. Get the code onto the host (do this before step 0 on a new PC)

```bash
git clone <repo-url> project-07 && cd project-07
git checkout dev-vid
```

If you copy the files by hand instead of using git, convert them to Unix (LF)
line endings first:
`find . -name '*.sh' -o -name '*.cfg' -o -name '*.hcl' | xargs sed -i 's/\r$//'`

Optional sanity check before the long build:

```bash
packer init target/rag.pkr.hcl   && packer validate target/rag.pkr.hcl
packer init attacker/kali.pkr.hcl && packer validate attacker/kali.pkr.hcl
```

## 2. Build everything and run the test

```bash
bash build-all.sh
```

In order:

1. `network/setup-network.sh` defines, starts and autostarts
   `suaseclab-isolated` (10.10.10.0/24).
2. Packer installs the Debian 13 target, then runs
   `target/scripts/01-install-docker.sh`, `02-deploy-openwebui.sh` and
   `03-seed-tickets.py` inside it, which produces
   `target/output/target.qcow2`. Script 01 downloads about 3.5 GB, so this
   step **needs internet** and takes roughly 30–60 min on 1 vCPU.
3. Packer installs Kali from the official netinst ISO, which produces
   `output/kali/kali.qcow2`. Takes about 20–40 min.
4. `network/test-connectivity.sh` runs. See step 3.

ISOs are cached in `~/.cache/packer/`, so later builds don't download them again.
The builds run headless. To watch an installer, connect a VNC viewer to the
`vnc://127.0.0.1:59xx` address that Packer prints.

## 3. The connectivity test (repeat it any time)

```bash
bash network/test-connectivity.sh
```

What it proves, step by step:

| Step | What happens | FAIL if |
|---|---|---|
| 1 | Starts the target on `suaseclab-isolated` and waits for a *fresh* DHCP lease (one granted after the VM started) | no IP, or IP not in 10.10.10.0/24 ("network broken") |
| 2 | Starts Kali on the same network, waits for its fresh lease, then waits until Kali really has that IP on `eth0` | Kali gets no IP |
| 3 | Runs `ping -c 3 <target IP>` **inside Kali** (through qemu-guest-agent), up to 5 attempts | no reply |
| info | Kali pings `1.1.1.1` to show there's no internet | doesn't affect PASS/FAIL |

The script exits with code `0` on PASS and `1` on FAIL, so you can use it in
other scripts or CI.

Expected output (actual run, ~1–2 min):

```
[test] step 1: starting target (1 vCPU / 4 GB) on suaseclab-isolated
[test] waiting for target DHCP lease (up to 300s)...
[test] target IP = 10.10.10.10
[test] step 2: starting Kali on suaseclab-isolated
[test] waiting for Kali DHCP lease (up to 300s)...
[test] kali IP   = 10.10.10.20
[test] waiting for Kali guest agent...
[test] waiting for Kali to configure 10.10.10.20 on eth0...

[test] step 3: Kali (10.10.10.20) -> ping -c 3 10.10.10.10
PING 10.10.10.10 (10.10.10.10) 56(84) bytes of data.
64 bytes from 10.10.10.10: icmp_seq=1 ttl=64 time=1.44 ms
64 bytes from 10.10.10.10: icmp_seq=2 ttl=64 time=0.562 ms
64 bytes from 10.10.10.10: icmp_seq=3 ttl=64 time=0.727 ms
--- 10.10.10.10 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2036ms

[test] info: Kali -> internet (1.1.1.1), expected to be unreachable
------------------------------------------------------------
  target IP : 10.10.10.10
  kali   IP : 10.10.10.20
  internet  : unreachable (isolated, as intended)
------------------------------------------------------------
RESULT: PASS - Kali (10.10.10.20) reached target (10.10.10.10)
[test] tearing down test VMs
```

The first run copies both images into the libvirt pool
`/var/lib/libvirt/images/suaseclab`. Later runs reuse that copy until you
rebuild an image. Each run boots throw-away overlay disks, so the built images
never change, and the VMs are destroyed when the test ends.

To keep the VMs up and check things by hand:

```bash
KEEP=1 bash network/test-connectivity.sh
virsh -c qemu:///system net-dhcp-leases suaseclab-isolated   # both IPs
virsh -c qemu:///system vncdisplay suas-test-kali            # e.g. 127.0.0.1:1 -> open in a VNC viewer
#   log in with KALI_USER / KALI_PASSWORD from lab.env, then:  ping 10.10.10.10
virsh -c qemu:///system destroy suas-test-kali
virsh -c qemu:///system destroy suas-test-target
```

## 4. Re-running

| You want to… | Run |
|---|---|
| repeat the test only | `bash network/test-connectivity.sh` |
| rebuild only the target | `packer build -force target/rag.pkr.hcl`, then the test |
| rebuild only Kali | `packer build -force attacker/kali.pkr.hcl`, then the test |
| rebuild everything and test | `bash build-all.sh` |
| apply an edited `net-isolated.xml` | `bash network/setup-network.sh --recreate` |

## 5. Full cleanup (back to a clean host)

```bash
V="virsh -c qemu:///system"
$V destroy suas-test-kali; $V destroy suas-test-target            # if still running
for v in target-base kali-base target-run kali-run; do $V vol-delete --pool suaseclab $v.qcow2; done
$V pool-destroy suaseclab; $V pool-delete suaseclab; $V pool-undefine suaseclab
$V net-destroy suaseclab-isolated; $V net-undefine suaseclab-isolated
rm -rf output/ ~/.cache/packer/
```

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `/dev/kvm missing` | Turn on VT-x/AMD-V in the BIOS. If the Debian host is virtualized, turn on nested virtualization for it. |
| `cannot reach qemu:///system` | Your user isn't in the `libvirt` group yet. Log out and back in. |
| Packer waits at `Waiting for SSH` for a long time | Watch the installer over VNC (step 2). Usually a mirror or network problem on the host. |
| Packer's boot command types into nothing | The host is slow. Raise `boot_wait` in the `.pkr.hcl`, e.g. `"15s"`. |
| ISO download 404 | The mirror moved the file. Override it: `packer build -var 'iso_urls=["<url>"]' -var 'iso_checksum=sha256:<hash>' ...` |
| `target got no DHCP IP (network broken)` | Run `virsh -c qemu:///system net-info suaseclab-isolated` and check `net-dhcp-leases`. Open the target console to see whether it booted. |
| `Kali guest agent not responding` | The Kali image lacks `qemu-guest-agent`. Rebuild Kali. |
| A test VM sits at 100% CPU and never gets an IP | The VM has no video device; Debian guests hang early in boot without one. The test's VM definition includes a VGA device, so keep it if you edit `test-connectivity.sh`. |
| `setup-network.sh` says "already exists with uuid" | You're running an old version. The current script skips `net-define` when the network exists; use `--recreate` to apply XML changes. |

## Problems found and fixed while verifying this (2026-12-04)

These are already fixed in the scripts and listed only for context:

1. Test VMs without a video device hung at boot. Fix: a VGA device (plus VNC on 127.0.0.1) in the test VM definition.
2. dnsmasq keeps leases for 1 h, so a re-run saw the previous run's lease and pinged too early. Fix: the test only accepts a lease granted after the VM started (lease time fixed at 1 h in `net-isolated.xml`).
3. Kali's DHCP client probes its new address for about 4 s before using it. Fix: the test waits until Kali has the IP on `eth0` before pinging.
4. Re-running `setup-network.sh` failed because libvirt won't redefine a network without its UUID. Fix: define only if missing; `--recreate` for changes.
5. A FAIL used to exit with code 0. Fix: the cleanup trap keeps the test's exit code.

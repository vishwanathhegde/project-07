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
# build-all.sh picks up the new groups itself; log out and back in to use
# virsh, docker or the commands below directly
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
git checkout dev-christmas
```

If you copy the files by hand instead of using git, convert them to Unix (LF)
line endings first:
`find . -name '*.sh' -o -name '*.cfg' -o -name '*.hcl' | xargs sed -i 's/\r$//'`

Optional sanity check before the long build:

```bash
packer init target/rag.pkr.hcl   && packer validate target/rag.pkr.hcl
packer init virtual-machines/kali.pkr.hcl && packer validate virtual-machines/kali.pkr.hcl
```

## 2. Build and run the lab

```bash
bash build-all.sh build    # online setup
bash build-all.sh run      # offline session
```

The single command `bash build-all.sh` also builds missing components before
starting the session. Both VMs and the viewer start first, then
WorkAdventure. The link and the browser appear only after **Desks ready**. Choose an avatar. Press **Space** at a desk and
confirm that the Kali screen opens inside the room. Press **Ctrl+C** in the
launcher terminal to end the session before running standalone tests.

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
| Preflight | Checks libvirt network XML before starting either VM | forwarding is enabled |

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

------------------------------------------------------------
  target IP : 10.10.10.10
  kali   IP : 10.10.10.20
  network   : suaseclab-isolated (no forwarding)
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
| rebuild only the target | `REBUILD_TARGET=1 bash build-all.sh build`, then the test |
| rebuild only Kali | `packer build -force virtual-machines/kali.pkr.hcl`, then the test |
| rebuild both VMs and WorkAdventure | `REBUILD=1 bash build-all.sh build` |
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
| `cannot reach qemu:///system` | This terminal doesn't have the `libvirt` group yet. `build-all.sh` handles this itself; for other commands, log out and back in. |
| Packer waits at `Waiting for SSH` for a long time | Watch the installer over VNC (step 2). Usually a mirror or network problem on the host. |
| Packer's boot command types into nothing | The host is slow. Raise `boot_wait` in the `.pkr.hcl`, e.g. `"15s"`. For Kali stay well below 30 s: its menu then starts the speech installer, the preseed is ignored and the disk stays blank. |
| `kali_base.qcow2 is blank or incomplete` | An earlier Kali build was interrupted. Run `bash build-all.sh build` online; it rebuilds Kali. |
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

## Werkblick and Open WebUI

Refresh the offline bundle before the first Werkblick build. If Kali and an
older target are already cached, use `REBUILD_TARGET=1 bash build-all.sh build`.
Keep the original `LAB_OUT` if set. Start `bash build-all.sh run` and leave it running.

1. Enter a G07 desk and press Space. Inside Kali, visit http://10.10.10.10:8077/
   and open Customer support. Use Alice's [lab login](target/app/portal/README.md).
2. Submit a billing ticket with a unique reference. Confirm that the ticket is open
   and visible in My tickets. Note the assigned number.
3. Choose Ask AI Assistant. In the new tab at http://10.10.10.10:8080/ sign in as
   alice@werkblick.example and select Werkblick Support Assistant. After indexing, ask about the
   ticket by topic. Verify the reference and source ID. Repeat the question and check
   that both requests appear as semantic searches in ai_interactions.
4. Sign out of both tabs. Repeat as Bob using bob@werkblick.example. Verify he
   can see his own tickets and his answers contain no sources belonging to Alice.
5. Stop the foreground launcher with Ctrl+C. Session tickets and chats are disposable.

Run the [automated tests](archive/evaluation/docs/ACCEPTANCE-TESTS.md) separately (archived).
The full [instructor workflow](archive/evaluation/README.md) requires the desktop pair to be stopped.

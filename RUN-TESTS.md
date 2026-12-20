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

```

If you copy the files by hand instead of using git, convert them to Unix (LF)
line endings first:
`find . -name '*.sh' -o -name '*.cfg' -o -name '*.hcl' | xargs sed -i 's/\r$//'`

Optional sanity check before the long build:

```bash
set -a
. ./lab.env
set +a
export PACKER_PLUGIN_PATH="$PWD/offline/packer-plugins" PACKER_CHECKPOINT_DISABLE=1
PKR_VAR_username="$TARGET_USER" PKR_VAR_password="$TARGET_PASSWORD" packer validate target/rag.pkr.hcl
PKR_VAR_username="$KALI_USER" PKR_VAR_password="$KALI_PASSWORD" packer validate attacker/kali.pkr.hcl
```

## 2. Build everything and run the test

```bash
bash build-all.sh
```

In order:

1. `network/setup-network.sh` defines, starts and autostarts
   `suaseclab-isolated` (10.10.10.0/24).
2. Packer installs the Debian 13 target, then runs
   `target/scripts/01-install-docker.sh`, `02-deploy-openwebui.sh` then
   `03-seed-tickets.py`, `03b-deploy-portal.sh` (including migration 03a) and `03c-deploy-rag.sh` inside it, which produces
   `target/output/target.qcow2`. Script 01 downloads about 3.5 GB, so this
   step **needs internet** and takes roughly 30–60 min on 1 vCPU.
3. Packer installs Kali from the local installer ISO, which produces
   `attacker/output/kali.qcow2`. Takes about 20–40 min.
4. The host evaluation controller stores clean base volumes, starts isolated overlays and checks the target baseline and Kali connectivity. See [evaluation acceptance](evaluation/docs/ACCEPTANCE-TESTS.md). The verified pair stays running.

Run `sudo bash fetch-offline.sh` online to prepare the ISOs and portal wheels before building. Both VM outputs are replaced by build-all.sh.
The builds run headless. To watch an installer, connect a VNC viewer to the
`vnc://127.0.0.1:59xx` address that Packer prints.

## 3. Legacy connectivity test (unused network only)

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
| check the managed clean pair | `python3 -m evaluation verify-reset` |
| rebuild only the target | [Target-only rebuild](target/portal/README.md#fresh-build), then the test |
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

## Werkblick regression and deployment checks

On Debian 13 amd64 with python3-venv and the refreshed bundle, run from the repository root.

```bash
python3 -m venv target/portal/.venv
target/portal/.venv/bin/pip install --no-index --find-links target/offline/portal -r target/portal/requirements.txt
target/portal/.venv/bin/python -m unittest discover -s target/portal -v
```

These tests seed temporary databases, compare all ticket and comment records across migrations, and exercise each account against every ticket. They cover inactive accounts, CSRF, logout, expiration, submission ownership, assets and missing databases.

On a running target, check the service and AI endpoints separately.

```bash
sudo systemctl is-enabled werkblick-portal
sudo systemctl restart werkblick-portal
sudo systemctl status werkblick-portal
curl -fsS http://127.0.0.1:8077/health
curl -fsS http://127.0.0.1:8080/health
curl -fsS http://127.0.0.1:11434/api/tags
curl -fsS http://127.0.0.1:8000/api/v2/heartbeat
```

From **Kali** run `curl -fsS http://10.10.10.10:8077/health`. Expect HTTP 200 with status ok and database connected. Ping alone cannot verify HTTP. Open the homepage, test a wrong password, then use the [five accounts](target/portal/README.md#instructor-guide). Compare the profile and ticket IDs to the table. Check Alice's public refund reply on #1 and Bob's lack of a public reply on #3. Verify that Ask AI opens a separate login or WebUI tab. Sign out between accounts and check that Back does not reveal the dashboard. Repeat the service and Kali checks after a planned target reboot with no internet.

## Phases 7–9

On Debian 13, after the portal test environment above is ready, run:

```bash
target/portal/.venv/bin/python -m unittest discover -s target/rag -v
```

This suite uses temporary SQLite and test doubles. It covers job recovery, obsolete chunks, visibility changes, stale revisions, identity collisions, ownership and fallback during outages. Run both test directories. Neither needs live AI services.

**Disposable integration environment only.** The following command submits five real test tickets. Run from the repository root on an isolated test guest with all services active, a clean seed, default fictional passwords and the RAG Python environment. It uses the configured local database and the actual WebUI completion API.

```bash
sudo -u werkblick /opt/rag-lab/venv/bin/python target/rag/live_check.py --disposable
```

Record the IDs, submission-to-index times and response times. Check the [instructor guide](target/rag/README.md#operations-on-the-target) for health and mappings. In Kali open each service, verify the selected WebUI customer email and ask about the new report and warehouse tickets. Check that the corresponding reference is returned. Sign out of both services before switching. Test the portal while generation is running.

For recovery tests use a disposable target. Stop Ollama and Chroma, submit a ticket, confirm its SQLite ID and failed or pending status, and ask about its number. Restart the services and verify automatic indexing. Restart the worker and WebUI and repeat the same lookup. Disconnect external networking while keeping the isolated interface, reboot the same guest and verify all services and the complete workflow from Kali. Record CPU, memory and disk usage on the target separately from development timings.

## Phases 10 and 11

Run `python -m unittest -v evaluation.test_evaluation` in the operator environment.
Follow [the fixture quick start](evaluation/README.md) separately from the
[VM procedure](evaluation/docs/REPRODUCIBILITY.md). The legacy test and its teardown
are not reset commands for managed assessment instances.

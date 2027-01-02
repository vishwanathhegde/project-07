# Security-Assistent-RAG-Project — SUASecLab extension

## Milestone 1: NETWORK

An isolated virtual network, two VMs built onto it, and a test that proves they
can reach each other. The target also carries an offline RAG stack (see below).
No attacks yet.

| VM       | Built from (local ISO)                   | Resources     | Lab IP (DHCP) |
|----------|------------------------------------------|---------------|---------------|
| target   | Debian 13.8 netinst + offline RAG stack  | 1 vCPU / 4 GB | 10.10.10.10   |
| attacker | Kali 2025.2 via virtual-machines/        | 1 vCPU / 4 GB | 10.10.10.20   |

Stack: QEMU + KVM, Packer, libvirt, bash/python. Host: Debian 13 (amd64).

### Offline by design

Only setup and builds use the internet.

1. `fetch-offline.sh` downloads the host tools and ISOs into `offline/`
   folders next to what uses them.
2. The Kali build downloads its installer if `offline/iso/` lacks it, and fetches
   packages. The installer skips a full rolling upgrade while Packer waits for SSH.
   The ISO is pinned in `build-all.sh`. Additional packages still use the Kali mirror.
   During a Kali build, `bash build-all.sh` reports elapsed time and host disk
   usage every minute. Packer waits up to three hours for installation, reboot
   and SSH. For slower hosts, set `PKR_VAR_kali_ssh_timeout=4h` before the command.
   If disk usage stops changing, check the installer using the local VNC address
   printed by Packer. A stalled installer can also indicate a mirror or network issue.
   The script prints the path to a per-attempt milestone log. See the
   [Kali SSH timeout investigation](KALI-BUILD-RCA.md) for interpretation.
   Fresh Kali builds install XFCE and the VM services without requesting
   `kali-linux-default`. After SSH connects, the provisioner installs Firefox,
   terminal tools including curl and jq, Nmap for the network helper, and
   desktop and networking dependencies. The installer ISO stays the same size.
   During provisioning, APT retries failed downloads and reuses downloaded
   archives within the attempt. If the configured mirror fails, the guest
   checks DNS and tries [Kali's direct mirror](https://kali.download/kali/)
   with temporary signed repository indexes. Python libraries come from APT.
   Persistent DNS or repository errors stop the build. The guest's APT cache
   does not survive deletion of an unsuccessful VM.
   If the build failed without a usable image, retry with `bash build-all.sh build`.
   To replace a working Kali image, wait for the session to finish and run
   `REBUILD_KALI=1 bash build-all.sh build`. After startup, open a WorkAdventure
   desk, verify Firefox opens Werkblick and run `command -v curl jq nmap`
   in the Kali terminal. Check the guest-agent and connectivity results too.
   The WorkAdventure build caches Docker
   images, npm packages, generated messages, translations and the iframe API
   under Docker and `~/.local/share/g07/`.
3. The **target build** (inside `build-all.sh`) runs
   `target/provision/install-docker.sh` in the VM. It downloads the RAG stack
   straight into the target image: Docker, CPU-only Ollama, the Open WebUI
   0.8.12-slim and ChromaDB 1.5.2 images, the `qwen2.5:0.5b` (~398 MB) and
   `all-minilm:22m` (~46 MB) models, and Python wheels. The list of what it
   downloads is at the top of that script, and `/opt/rag-lab/offline/MANIFEST.txt`
   in the VM records the digests.

Everything else runs with **no internet**. The finished VMs never need it:
Open WebUI, ChromaDB, Ollama and the seeded tickets work on the isolated network.

### Werkblick and Open WebUI

From a WorkAdventure desk, double-click the **Werkblick** icon on the Kali desktop
to open [Werkblick](http://10.10.10.10:8077/). The lab recreates the shortcut at startup.
Choose **Customer support** and use a [lab account](target/app/portal/README.md#instructor-guide).
Submit a ticket and select **Ask AI Assistant**. In the new [Open WebUI](http://10.10.10.10:8080/)
tab, sign in with the [matching email](target/app/rag/README.md#customer-workflow) and select
**Werkblick Support Assistant**. The tab receives no credentials or ticket information.
Open WebUI keeps its own session and chat history. Sign out of both tabs before changing customers.

The assistant resolves the authenticated Open WebUI user ID to an active customer.
It filters semantic matches by customer and verifies ownership and public content in SQLite.
Every assistant question searches ChromaDB, including repeats and questions with ticket numbers.
Wait for indexing before asking about new tickets. Use **My tickets** for exact lists and counts.

### RAG stack in the target

| Script (in `target/provision/`) | Phase | Does |
|---|---|---|
| `install-docker.sh` | build, online | Docker, Ollama (CPU only), images, models, wheels, `MANIFEST.txt` |
| `deploy-openwebui.sh` | offline | Open WebUI on `:8080` + ChromaDB, no pulls, telemetry/updates off |
| `seed-tickets.py` | offline | 15 sample tickets in SQLite |
| `setup-customers.py` + `deploy-portal.sh` | offline | Five customer accounts and the Werkblick portal on port 8077 |
| `deploy-rag.sh` | offline | Indexer, retrieval service and Open WebUI account links |

The target provisions a separate instructor administrator and disables public signup.

### Run

```bash
sudo bash fetch-offline.sh   # ONCE, on an online Debian 13 machine
sudo bash setup-host.sh      # offline: QEMU/KVM, libvirt, Packer from the bundle (build-all.sh runs it if needed)
test -e lab.env || cp lab.env.example lab.env   # set the VM users/passwords (git-ignored, never committed)
bash build-all.sh            # build missing components, then start the foreground session
```

On Debian or in the Debian13 WSL terminal, run from the project directory
(`cd ~/project-07` for the WSL copy). Keep the terminal open. The launcher
prints the [G07 room link](http://play.workadventure.localhost/_/global/maps.workadventure.localhost/g07/map.tmj)
and tries to open it once everything is ready. The launcher checks both VM images,
starts the VMs and the desk viewer, and only then starts WorkAdventure. If Kali is
missing, blank or does not boot, it stops with an error and the room never opens. Choose an avatar. Sign-in, chat
and camera setup are off by default. Walk to a desk
and press **Space** to open Kali inside WorkAdventure.

At each start the launcher copies every `exercises/Exercise-*-Student.pdf` and the
Exercise 1 candidate password list to `~/Desktop/attacks` on Kali. Solution sheets
and the reference attack scripts stay on the host. Kali needs no rebuild when a
sheet changes; the next session picks it up.

Press **Ctrl+C** in that terminal to stop WorkAdventure, the viewer and both
VMs. Session changes on the temporary VM disks are discarded. The base images
and WorkAdventure cache remain for the next run.

| Command | Behavior |
|---|---|
| `bash build-all.sh build` | Prepare the VM images and WorkAdventure dependencies online, then exit |
| `bash build-all.sh run` | Run offline and fail if the required cache is missing |
| `bash build-all.sh room` | Open cached WorkAdventure alone without starting VMs or the viewer |
| `OPEN_BROWSER=0 bash build-all.sh run` | Print the link without opening a browser |
| `G07_CHAT=true bash build-all.sh run` | Enable local proximity chat |
| `TEARDOWN=1 bash build-all.sh run` | Test VM connectivity and exit |

### VM startup storage

On Debian, the launcher creates hard links under `/var/tmp/g07-images-<uid>`
for local, world-readable qcow2 images on the same filesystem. Only the
owner and KVM group can traverse that directory. The links share the original
disk data. Libvirt creates a fresh writable overlay for each VM in the
`suaseclab` pool. Keep the original images unchanged while a session runs.
Stopping the session removes the overlays and links, leaving the originals.

If a link cannot be created, the launcher uses a pool copy for that disk.
For hosts whose QEMU security policy blocks the link directory, run
`G07_COPY_IMAGES=1 bash build-all.sh run`. This can take longer. The copy
path records file metadata only after a successful upload so an interrupted
copy cannot pass the old timestamp check. Existing pool copies are left
alone during linked startup. Neither startup mode rebuilds the images.

For an older target, refresh the bundle with `sudo bash fetch-offline.sh` and run
`REBUILD_TARGET=1 bash build-all.sh build` once. The launcher retains the previous
target image and reuses an existing Kali image. Keep the same `LAB_OUT` if configured.
Then use `bash build-all.sh run`. `REBUILD_KALI=1 bash build-all.sh build` does the
same for Kali and keeps the cached target. The old prototype database stays local.

A new target image starts with 15 predefined tickets. Re-running the seeder
on a nonempty ticket database preserves its current rows. Stopping a normal
desktop session discards its temporary disks, including new tickets and chat
history. The next launch uses the original data in the cached images.

The [eight assessment scenarios](archive/evaluation/README.md) run separately (archived).
Stop WorkAdventure before using [evaluation mode](archive/evaluation/docs/REPRODUCIBILITY.md).
Both modes use the same isolated network.

Step-by-step instructions and troubleshooting: [RUN-TESTS.md](RUN-TESTS.md).
What `setup-host.sh` does: [HOST-SETUP.md](HOST-SETUP.md).

### Files

```
fetch-offline.sh                one-time download of host tools and ISOs
setup-host.sh                   offline host prep: KVM, QEMU, libvirt, Packer, groups
build-all.sh                    build, run and stop the G07 lab
lab.env.example                 template for lab.env (VM users/passwords)
lab.env                         YOUR credentials                    (git-ignored, never committed)
network/kali-run.sh             run a command inside Kali from the host (guest agent)
offline/                        host packages, Packer, plugin, ISOs, portal wheels (downloaded, git-ignored)
network/net-isolated.xml        isolated libvirt network, 10.10.10.0/24, DHCP
network/setup-network.sh        net-define / net-start / net-autostart (idempotent; --recreate)
network/test-connectivity.sh    target up + DHCP IP -> Kali up -> Kali pings target
target/rag.pkr.hcl              Packer: Debian 13 target + RAG stack (1 vCPU / 4 GB)
target/http/preseed.cfg         hands-free Debian install from the ISO (no mirror)
target/provision/               RAG + portal deploy scripts (install/download, deploy, seed)
target/app/portal/              Werkblick customer website
target/app/rag/                 indexer and Open WebUI retrieval
target/flags/                   lab CTF flags + scoreboard registration
target/output/                  built target.qcow2                  (git-ignored)
virtual-machines/kali.pkr.hcl   Kali Packer template
virtual-machines/build-kali/    cached kali_base.qcow2
exercises/                      student exercise sheets + attack reference scripts
archive/                        retired S01-S08 evaluation subsystem
RUN-TESTS.md, HOST-SETUP.md     how to run, test and replicate
```

### Two networks: NAT at build time, isolated at run time

The lab network has no internet on purpose. A VM sees a different network
depending on when it runs:

```
 BUILD (packer build)                          RUN (test / lab)
 VM ── QEMU user-mode NAT ── host                  kali ───┐
      private to each build, no libvirt            target ──┴── suaseclab-isolated
      (preseed over HTTP + Packer's SSH login)               10.10.10.0/24, no forward/NAT
```

- **Build time:** Packer starts QEMU with QEMU's built-in user-mode NAT. Packer
  serves the preseed and logs in over SSH through it. The installer installs
  the OS from the local ISO (no mirror). The NAT also gives the target VM
  outbound internet through the host, which the RAG provisioning
  (`target/provision/install-docker.sh`) uses to download its artifacts. The
  Kali installer uses the build network to fetch packages.
- **Run time:** libvirt boots the finished `target/output/target.qcow2` and
  `virtual-machines/build-kali/kali_base.qcow2` with their NICs on `suaseclab-isolated`. That
  network has no `<forward>` element, so nothing is routed or NATed. The VMs
  reach each other and the host bridge `10.10.10.1`, and nothing else.
  libvirt's dnsmasq provides DHCP.

The image is the same in both cases; only the network it's started on changes.
Both preseeds pin the NIC name to `eth0` (`net.ifnames=0`), so the DHCP config
written at build time still matches at run time.

### Lab credentials

The VM users and passwords live only in `lab.env` (git-ignored, never
committed). Create it once from the template and set your own values:

```bash
test -e lab.env || cp lab.env.example lab.env      # then edit KALI_USER/KALI_PASSWORD, TARGET_USER/TARGET_PASSWORD
```

`build-all.sh` reads it and passes the values to Packer as hidden (sensitive)
variables; the preseed files are templates filled in at build time. Root login
is disabled in both VMs; the lab user has sudo. Changing a password needs a
rebuild.

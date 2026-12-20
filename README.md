# Security-Assistent-RAG-Project — SUASecLab extension

## G07 WorkAdventure room

Open [the offline preview](workadventure/preview.html) locally or follow the
[WSL launch instructions](workadventure/README.md) to use the 21-desk room
in WorkAdventure. The room and launcher live in `workadventure/`. The upstream
engine lives in `repos/workadventure/`. The optional [single-user Kali desktop](workadventure/README.md#local-single-user-kali-desktop)
opens with Space on a chair. Campus VM access is disabled by default.

## Get the upstream repositories

The public dependencies under `repos/` are Git submodules pinned to specific
commits. From an existing checkout of this branch, run

```bash
git submodule update --init --depth 1 --jobs 4
```

For a new checkout, use

```bash
git clone --branch dev-potato --recurse-submodules --shallow-submodules https://github.com/vishwanathhegde/project-07.git
```

Run `git submodule status` to verify the revisions. A leading minus indicates
an uninitialized checkout and a plus indicates a different commit.

| Purpose | Submodules under `repos/` |
| --- | --- |
| Course source layout and VM builder | `manifest`, `virtual-machines` |
| Campus frontend and reference rooms | `workadventure`, `maps` |
| Administration and authorization | `workadventure-admin`, `workadventure_admin_extensions`, `sidecar` |
| VM management and browser access | `vm-control`, `websockify-go` |
| Scoring | `ethical-hacking-ctf` |
| Optional standalone viewer for local testing | `noVNC` (v1.7.0) |

The WorkAdventure pin follows the local `from-v1.33.11` development branch.
The [course manifest](repos/manifest/default.xml) specifies `from-v1.26.16`,
so compatibility with the campus deployment still needs testing.
`websockify-go` builds its own viewer from its `novnc/` directory.
The standalone viewer is independent. These checkouts supply source code only.
Keep institutional configuration and credentials outside Git.

## Milestone 1: NETWORK

An isolated virtual network, two VMs built onto it, and a test that proves they
can reach each other. The target also carries an offline RAG stack (see below).
No attacks yet.

| VM       | Built from (local ISO)                   | Resources     | Lab IP (DHCP) |
|----------|------------------------------------------|---------------|---------------|
| target   | Debian 13.8 netinst + offline RAG stack  | 1 vCPU / 4 GB | 10.10.10.10   |
| attacker | official Kali 2026.3 full installer ISO  | 2 vCPU / 4 GB | 10.10.10.20   |

Stack: QEMU + KVM, Packer, libvirt, bash/python. Host: Debian 13 (amd64).

### Offline by design

Internet is used in **two** places:

1. `fetch-offline.sh` downloads the host tools and ISOs into `offline/`
   folders next to what uses them.
2. The **target build** (inside `build-all.sh`) runs
   `target/scripts/01-install-docker.sh` in the VM. It downloads the RAG stack
   straight into the target image: Docker, CPU-only Ollama, the Open WebUI
   0.8.12-slim and ChromaDB 1.5.2 images, the `qwen2.5:0.5b` (~398 MB) and
   `all-minilm:22m` (~46 MB) models, and Python wheels. The list of what it
   downloads is at the top of that script, and `/opt/rag-lab/offline/MANIFEST.txt`
   in the VM records the digests.

Everything else runs with **no internet**. The finished VMs never need it:
Open WebUI, ChromaDB, Ollama and the seeded tickets work on the isolated network.

### Werkblick customer support

From Kali open [Werkblick Software](http://10.10.10.10:8077/) and select **Customer support**.
The Flask and Waitress service commits tickets and indexing jobs to SQLite.
The [Werkblick Support Assistant](target/rag/README.md) searches customer-scoped
ChromaDB records, verifies them against SQLite and returns current public ticket information in Open WebUI.
The [instructor guide](target/portal/README.md) lists the five accounts, password overrides,
service commands and in-place upgrade steps. The [lab plan](LAB-PLAN.md) tracks later integration.

Refresh older bundles with `sudo bash fetch-offline.sh` for the portal wheels.
`bash build-all.sh` forces both image builds on this branch. Save existing data before rebuilding.

### RAG stack in the target

| Script (in `target/scripts/`) | Phase | Does |
|---|---|---|
| `01-install-docker.sh` | build, online | Docker, Ollama (CPU only), images, models, wheels, `MANIFEST.txt` |
| `02-deploy-openwebui.sh` | offline | Open WebUI on `:8080` + ChromaDB, no pulls, telemetry/updates off |
| `03-seed-tickets.py` | offline | SQLite ticket DB and sample tickets |
| `03b-deploy-portal.sh` | offline | Installs Werkblick, runs `03a-setup-customers.py`, starts systemd and checks health |

The next offline step, `03c-deploy-rag.sh`, indexes seeded and existing tickets, enables
the worker and retrieval services, and configures the WebUI Pipe and five customer grants.
A separate instructor administrator is provisioned from /etc/werkblick/admin.env.

### Run

```bash
sudo bash fetch-offline.sh   # ONCE, on an online Debian 13 machine
sudo bash setup-host.sh      # offline: QEMU/KVM, libvirt, Packer from the bundle; then log out/in
cp lab.env.example lab.env   # set the VM users/passwords (git-ignored, never committed)
bash build-all.sh            # network -> target (needs internet) -> Kali -> test
```

A successful build leaves the verified pair running and prints the baseline check results.
See [assessment and reset](evaluation/README.md) for the eight controlled scenarios,
student notebooks, instructor CLI and offline reset. The operator ledger belongs outside
the checkout. To recheck a clean pair run `python3 -m evaluation verify-reset`.
The legacy network test requires an unused network.

Step-by-step instructions and troubleshooting: [RUN-TESTS.md](RUN-TESTS.md).
What `setup-host.sh` does: [HOST-SETUP.md](HOST-SETUP.md).

### Files

```
fetch-offline.sh                one-time download of host tools and ISOs
setup-host.sh                   offline host prep: KVM, QEMU, libvirt, Packer, groups
build-all.sh                    network -> target (needs internet) -> Kali -> test
lab.env.example                 template for lab.env (VM users/passwords)
lab.env                         YOUR credentials                    (git-ignored, never committed)
network/kali-run.sh             run a command inside Kali from the host (guest agent)
offline/                        host packages, Packer, Packer plugin   (downloaded, git-ignored)
network/net-isolated.xml        isolated libvirt network, 10.10.10.0/24, DHCP
network/setup-network.sh        net-define / net-start / net-autostart (idempotent; --recreate)
network/test-connectivity.sh    target up + DHCP IP -> Kali up -> Kali pings target
target/rag.pkr.hcl              Packer: Debian 13 target + RAG stack (1 vCPU / 4 GB)
target/http/preseed.cfg         hands-free Debian install from the ISO (no mirror)
target/scripts/01-03            RAG stack: install/download, deploy, seed tickets
target/offline/iso/             Debian 13 netinst ISO               (downloaded, git-ignored)
target/output/                  built target.qcow2                  (git-ignored)
attacker/kali.pkr.hcl           Packer: Kali from the official ISO
attacker/http/preseed.cfg       hands-free Kali install from the ISO (no mirror)
attacker/scripts/01-install-tools.sh   installs the Kali tools from the ISO (offline)
attacker/offline/iso/           Kali full installer ISO             (downloaded, git-ignored)
attacker/output/                built kali.qcow2                    (git-ignored)
RUN-TESTS.md, HOST-SETUP.md     how to run, test and replicate
```

Attacker and target are separate Packer builds and can each be rebuilt on
their own: see the [target rebuild commands](target/portal/README.md#fresh-build) or
`packer build -force attacker/kali.pkr.hcl` (with
`PACKER_PLUGIN_PATH=$PWD/offline/packer-plugins`, as `build-all.sh` sets it).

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
  (`target/scripts/01-install-docker.sh`) uses to download its artifacts. The
  Kali build doesn't use it.
- **Run time:** libvirt boots the finished `target/output/target.qcow2` and
  `attacker/output/kali.qcow2` with their NICs on `suaseclab-isolated`. That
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
cp lab.env.example lab.env      # then edit KALI_USER/KALI_PASSWORD, TARGET_USER/TARGET_PASSWORD
```

`build-all.sh` reads it and passes the values to Packer as hidden (sensitive)
variables; the preseed files are templates filled in at build time. Root login
is disabled in both VMs; the lab user has sudo. Changing a password needs a
rebuild.

# SUASecLab — RAG security VM

A deliberately vulnerable virtual machine for SUASecLab, an ethical-hacking teaching
lab: a CPU-only RAG document assistant demonstrating indirect prompt injection and
broken document authorization, built reproducibly with Packer + QEMU/KVM on Debian
13.

## Main constraint: builds and runs with NO INTERNET

The whole point of this project is a **reproducible script that builds the lab VM
without internet access**, and a VM that **runs without internet** (the model,
Docker images and packages are all baked in). All network access is pushed into
one-time preparation steps that produce portable, checksummed artifacts; the actual
RAG-VM build and the deployed VM touch the network zero times.

This is done in two phases:

```
fetch-offline-bundle.sh   (ONCE, WITH internet)  ->  offline-bundle/   (Docker images + model + .deb packages)
build-rag-vm.sh           (NO internet)           ->  rag-vm.qcow2      (consumes the bundle, nothing downloaded)
```

Full detail: [`rag-vm/docs/OFFLINE.md`](rag-vm/docs/OFFLINE.md).

## Two VMs, layered

```
rag-base.qcow2  →  rag-vm.qcow2
(plain Debian 13)   (+ Docker, Open WebUI v0.8.12, Ollama, seeded accounts/docs)
```

- **`rag-base.qcow2`** — a clean Debian 13 install: unattended Debian installer from
  the DVD ISO, `labadmin` account with SSH-key-only login and passwordless sudo, no
  app installed. Built by `build-base-vm.sh`. Takes 15–40 minutes (it's a real OS
  install) but rarely needs rebuilding once correct.
- **`rag-vm.qcow2`** — `rag-base.qcow2`, booted directly (no reinstall — Packer's
  QEMU `disk_image` mode) with the actual RAG application layered on top over SSH.
  Built by `build-rag-vm.sh`. Rebuilds fast since it skips the OS install entirely.

Splitting them this way means the slow part (the OS) only has to be gotten right
once, while the part that changes constantly during development (the app, the
model, the document corpus, the exploit reproduction steps) rebuilds quickly on top
of it. See `plan/rag-vm-plan-v2.md` section 1 for the full reasoning.

## Building

```bash
# One-time per build host (WITH internet): installs packer/qemu + the qemu plugin:
./setup-build-host.sh

# Layer 1 - the base OS (WITH internet, 15-40 min):
./build-base-vm.sh ~/isos/debian-13.x.x-amd64-DVD-1.iso ~/.ssh/id_ed25519.pub

# Gather the RAG artifacts (WITH internet, ONCE) into a portable offline bundle:
./fetch-offline-bundle.sh output/rag-base/rag-base.qcow2 ~/.ssh/id_ed25519

# Layer 2 - the RAG app (NO internet - consumes the bundle):
./build-rag-vm.sh output/rag-base/rag-base.qcow2 ~/.ssh/id_ed25519
```

For a fully air-gapped build host: run `setup-build-host.sh`, `build-base-vm.sh` and
`fetch-offline-bundle.sh` once on a connected machine, carry `output/rag-base/`, the
`offline-bundle/`, and the installed packer plugin over to the air-gapped host, and
run only `build-rag-vm.sh` there. See [`rag-vm/docs/OFFLINE.md`](rag-vm/docs/OFFLINE.md).

Then see [`rag-vm/README.md`](rag-vm/README.md) for deploying, seeding accounts and
knowledge bases, and running the attack catalog.

## Resetting between exercises

```bash
./reset-rag-vm.sh <libvirt-domain-name>
```

Reverts to a snapshot taken right after seeding — fast, and gives identical results
every time, unlike re-running the seeding scripts (which would generate new random
account passwords/UUIDs). See `reset-rag-vm.sh`'s header comment.

## What's vulnerable, and why

[`rag-vm/docs/ATTACKS.md`](rag-vm/docs/ATTACKS.md) is the full catalog: 6 real,
independently-verified Open WebUI CVEs (all present in the pinned v0.8.12, all fixed
by later versions) plus 3 indirect-prompt-injection scenarios (not code bugs —
inherent RAG behavior, deliberately left unmitigated). Every attack is labelled as
one or the other, never left ambiguous.

## Research questions this project answers

See `plan/rag-vm-plan.md` for the full mapping, short version:

- **RQ1** (how often does malicious content change the model's response) —
  measured via `rag-vm/tools/submit_ticket.py`/`.html`, see
  `rag-vm/docs/live-submission-rq1.md`.
- **RQ2** (can a logged-in user reach another user's private documents through a
  chat request) — directly answered by CVE-2026-70487, see
  `rag-vm/docs/cve-2026-70487.md`.
- **RQ3** (can the environment be rebuilt from a script and reset to a clean state
  with consistent results) — `build-base-vm.sh` + `build-rag-vm.sh` for rebuild,
  `reset-rag-vm.sh` for reset. See `rag-vm/docs/VERIFICATION.md`.
- **RQ4** (can it run on 1 CPU core and 4GB RAM, with **no internet access**) —
  `build-rag-vm.sh` builds and smoke-tests the stack under that exact budget and
  **without any internet** (all artifacts come from the offline bundle). See
  [`rag-vm/docs/OFFLINE.md`](rag-vm/docs/OFFLINE.md) and `rag-vm/README.md`'s
  "Why 1 vCPU / 4GB RAM" section.

## Repository layout

```
v1/
├── README.md                this file
├── build-base-vm.sh         builds rag-base.qcow2 (Debian 13, from DVD ISO)
├── fetch-offline-bundle.sh  ONCE, WITH internet: gathers the offline bundle
├── build-rag-vm.sh          builds rag-vm.qcow2 (RAG app) - NO internet, from the bundle
├── reset-rag-vm.sh          libvirt snapshot revert (fast per-exercise reset)
├── setup-build-host.sh      one-time build-host prerequisite installer
├── tldr_CVEs.pdf            the team's own CVE research behind the attack catalog
├── plan/                    design history (rag-vm-plan.md, -v2.md, -v3.md, firstplan.txt)
└── rag-vm/                  everything specific to the RAG app layer - see its own README
```

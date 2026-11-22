# rag-vm plan v3 — offline (no-internet) build

This file records what changed since `rag-vm-plan-v2.md`. Read v1 and v2 first for
full context (research questions, resource budget, submission form, reset, attack
catalog). v3 changes one thing, but it's the project's **main constraint**.

## The change: the build script must run with no internet

v1/v2 had `build-rag-vm.sh` download the Docker images, the Llama model, and the
Docker apt packages *during* the build. That makes the build require internet —
which violates the project's own stated constraint (methodology: the VM *"will
operate with limited hardware and no internet access"*; RQ4: build **and run** on
constrained hardware). The model, images, and packages all have to **already
exist** locally.

### Solution: split into fetch (online, once) + build (offline)

Two scripts now, where there was one:

1. **`fetch-offline-bundle.sh`** (NEW — the only internet-using script in the
   project). Run once on any connected Debian 13 machine. Boots a throw-away
   rag-base overlay *with internet* and gathers, into a portable `offline-bundle/`:
   - `docker-images.tar` — `ollama/ollama:0.6.1` + `open-webui:v0.8.12` (`docker save`)
   - `ollama-model.tar.gz` — the `llama3.2:1b` model blobs
   - `debs.tar.gz` — `docker.io` + `docker-compose` + the full dependency closure,
     gathered *inside the rag-base overlay* (`apt-get install --download-only`) so
     the dependency set exactly matches the OS the build installs them on
   - `SHA256SUMS`, `manifest.txt`

2. **`build-rag-vm.sh`** (REWRITTEN — now fully offline). Consumes the bundle:
   - installs Docker via `dpkg -i debs/*.deb` (no apt mirror)
   - `docker load -i docker-images.tar` (no registry)
   - restores the model with `tar xzf ollama-model.tar.gz` (no `ollama pull`)
   - `docker-compose up -d --pull never`, with `pull_policy: never` on both services
   - smoke test confirms the model is *already present* before running it — if the
     restore had failed, the build fails loudly instead of silently pulling

### Supporting changes

- **`setup-build-host.sh`**: now also runs `packer plugins install
  github.com/hashicorp/qemu`, so the offline build's `packer init` finds the plugin
  locally (otherwise `packer init` would try to download it). `CHECKPOINT_DISABLE=1`
  already stops Packer's telemetry ping. Net: the offline build makes no outbound
  connection at all.
- **compose**: switched from named volumes to **bind mounts** under `/opt/rag`
  (`./ollama-data`, `./open-webui-data`), so restoring the model offline is just
  extracting a tarball into a folder — no docker-volume-mountpoint hunting. Added
  `pull_policy: never` and `HF_HUB_OFFLINE=1`, kept the telemetry-off env vars.
- **runtime offline**: the deployed VM has the model + images baked in, telemetry
  disabled — it needs no internet to run, which was always the RQ4 intent.
- **`.gitignore`**: `offline-bundle/` is multi-GB, gitignored, transferred to the
  air-gapped build host out of band (USB/scp), not committed.

## Air-gapped build-host workflow

On a connected machine, once: `setup-build-host.sh`, `build-base-vm.sh`,
`fetch-offline-bundle.sh`. Then carry to the air-gapped host: `output/rag-base/`,
`offline-bundle/`, and `~/.config/packer/plugins/` (the installed qemu plugin). On
the air-gapped host, run only `build-rag-vm.sh` — no network.

## What was verified this session

- `fetch-offline-bundle.sh` run end to end: booted the rag-base overlay, gathered
  the `.deb` closure via `--download-only`, pulled + saved both Docker images,
  pulled `llama3.2:1b` and tarred it, copied the bundle out, checksum-verified it.
- `build-rag-vm.sh` run end to end against that bundle with the build log checked
  for any `Pulling`/`Downloading`/`Get:http` lines in the RAG phase (there must be
  none), and the resulting VM booted + smoke-tested.

See `rag-vm/docs/OFFLINE.md` for the full offline design and `rag-vm/docs/VERIFICATION.md`
for the no-internet verification steps.

Everything else from v1/v2 (6 CVEs + CVE-2026-44554 as a main attack, the 1B model
for the 4GB budget, the snapshot-based reset, the document corpus with its `kb`
field) is unchanged.

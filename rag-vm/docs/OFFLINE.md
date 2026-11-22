# Offline operation — the project's main constraint

**The whole lab must build and run with no internet access.** This is the
central design constraint (research question RQ4: *"Is it possible to build and
run the whole environment on one CPU core and 4GB of memory?"* — and the
methodology's statement that the VM *"will operate with limited hardware and no
internet access"*). Everything below exists to satisfy it.

## Where the internet is, and isn't

| Step | Script | Internet? | Why |
|---|---|---|---|
| Install build-host tools | `setup-build-host.sh` | **Yes, once** | apt + Packer + the Packer qemu plugin have to come from somewhere, one time, when preparing a build host |
| Build the base OS image | `build-base-vm.sh` | **Yes, once** | the Debian installer pulls the base system from the DVD ISO (local), but Packer's plugin and apt metadata are fetched once |
| **Gather the RAG artifacts** | **`fetch-offline-bundle.sh`** | **Yes, once** | the *only* step that downloads the Docker images, the model, and the Docker `.deb` packages — into a portable bundle |
| **Build the RAG VM** | **`build-rag-vm.sh`** | **No** | consumes the bundle entirely; no apt mirror, no `docker pull`, no model download |
| **Run the deployed VM** | (the VM itself) | **No** | the model and all images are baked into the image; telemetry is disabled |

The design principle: **all internet access is pushed into one-time preparation
steps that produce portable, checksummed artifacts.** The actual RAG-VM build,
and the deployed VM's runtime, touch the network zero times. So the air-gapped
lab host only ever needs the bundle + the base image, carried in by USB/scp.

## The offline bundle

`fetch-offline-bundle.sh` produces `offline-bundle/`:

| File | What | How it's gathered |
|---|---|---|
| `docker-images.tar` | `ollama/ollama:0.6.1` + `open-webui:v0.8.12` | `docker save` |
| `ollama-model.tar.gz` | the `llama3.2:1b` model blobs | pulled into a temp Ollama, its data dir tarred |
| `debs.tar.gz` | `docker.io` + `docker-compose` + **every dependency** `.deb` | `apt-get install --download-only` run **inside a booted rag-base VM**, so the dependency set exactly matches the OS the build will install them on |
| `SHA256SUMS`, `manifest.txt` | checksums + pinned versions | — |

Gathering the `.deb`s inside a booted rag-base overlay (rather than on whatever
host happens to run the fetch) is deliberate: it guarantees the dependency
closure matches the real target OS, so there's no "works on my machine, missing
a dep on the lab host" drift.

The bundle is a few GB — it is **gitignored** and transferred to the build host
out of band, not committed.

## How the offline build proves it stays offline

`build-rag-vm.sh`'s provisioning script, inside the VM, only ever:
- `dpkg -i /tmp/bundle/debs/*.deb` — install Docker from local files (no `apt-get update`, no `apt-get install` from a mirror)
- `docker load -i docker-images.tar` — load images from the local tar (no registry)
- `tar xzf ollama-model.tar.gz` — restore the model from the local tarball (no `ollama pull`)
- `docker-compose up -d --pull never`, with `pull_policy: never` on both services — compose cannot reach a registry even if it wanted to

The smoke test confirms the model is *already present* (`ollama list | grep
llama3.2:1b`) before running it — if the bundle restore had silently failed and
the model were missing, the build fails loudly rather than quietly pulling it
from the internet.

Packer's own telemetry ping is disabled with `CHECKPOINT_DISABLE=1`, and the
qemu plugin is pre-installed by `setup-build-host.sh`, so `packer init` finds it
locally. Result: the RAG-VM build makes no outbound network connection at all.

## Verifying "no internet" for real

See `VERIFICATION.md` step 1b: the strongest check is to run `build-rag-vm.sh`
on a host with networking disabled (e.g. `sudo ip link set <iface> down`, or an
air-gapped machine) and confirm it still completes. Short of that, grep the
build log — it must contain no `Pulling`, no `Downloading`, no `Get:http`
lines from the RAG build phase.

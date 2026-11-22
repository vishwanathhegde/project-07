# End-to-end verification checklist

Walks the whole chain: fetch → rebuild → deploy → seed → snapshot → attack → reset.
Each numbered step should be checked off before trusting the VM for a real exercise.

## 1. Fetch the offline bundle (ONCE, with internet)

```bash
./setup-build-host.sh   # once per host - installs packer + the qemu plugin
./build-base-vm.sh ~/isos/debian-13.x.x-amd64-DVD-1.iso ~/.ssh/id_ed25519.pub
./fetch-offline-bundle.sh output/rag-base/rag-base.qcow2 ~/.ssh/id_ed25519
```

- [ ] `offline-bundle/` contains `docker-images.tar`, `ollama-model.tar.gz`,
      `debs.tar.gz`, `SHA256SUMS`, `manifest.txt`.
- [ ] `cd offline-bundle && sha256sum -c SHA256SUMS` passes.

## 1b. Rebuild the RAG VM (RQ3 + RQ4 "no internet", OFFLINE)

```bash
./build-rag-vm.sh output/rag-base/rag-base.qcow2 ~/.ssh/id_ed25519
```

- [ ] `build-rag-vm.sh` completes with exit code 0.
- [ ] Its own smoke test (model already present, answers "OK", Open WebUI `/health`
      responds) passed *inside the script* — if it didn't, the build fails loudly.
- [ ] **No-internet proof:** `grep -iE 'Pulling|Downloading|Get:http' build-rag-vm.log`
      returns nothing from the RAG provisioning phase (images are `docker load`ed,
      the model is restored from the tar, Docker is installed from local `.deb`s).
- [ ] **Strongest check:** re-run `build-rag-vm.sh` on a host with networking
      disabled (air-gapped machine, or `sudo ip link set <iface> down`) and confirm
      it still completes. This is the real RQ4 "no internet access" test.
- [ ] `output/rag-vm/build-info.txt` shows `offline: built with NO internet`,
      `resource_budget: 1 vCPU, 4096MB RAM`, and
      `open_webui: ghcr.io/open-webui/open-webui:v0.8.12`.
- [ ] Repeat the rebuild a second time (fresh `output/` moved aside first) and
      confirm `build-info.txt`'s `base_sha256`/`script_sha256` match and the build
      succeeds the same way — the actual reproducibility test for RQ3.

## 2. Deploy

- [ ] Import `output/rag-vm/rag-vm.qcow2` into libvirt.
- [ ] Define the domain with exactly 1 vCPU and 4096MB RAM (matching the build-time
      budget — see `build-rag-vm.sh`'s header comment for why these must match).
- [ ] Boot it, confirm SSH works: `ssh labadmin@<vm-ip>`.
- [ ] Confirm both containers are healthy: `ssh labadmin@<vm-ip> 'cd /opt/rag && sudo docker-compose ps'`.

## 3. Seed

```bash
python3 rag-vm/seed/seed_tenants.py --base-url http://<vm-ip>:8080 --probe
```

- [ ] `--probe` reports all assumed endpoints as OK. If not, fix `ENDPOINTS` in
      `seed_tenants.py` against the real `/openapi.json` first.

```bash
python3 rag-vm/documents/generate_company_docs.py --out-dir rag-vm/documents
python3 rag-vm/seed/seed_tenants.py --base-url http://<vm-ip>:8080 \
    --documents rag-vm/documents/documents.json \
    --out rag-vm/seed/seed-output/accounts.json
```

- [ ] Completes without error.
- [ ] `rag-vm/seed/seed-output/accounts.json` exists, is `chmod 600`, and is
      **not** tracked by git (`git status` should not show it).
- [ ] Log in to Open WebUI's web UI as each of the 5 role accounts + admin;
      confirm each role account sees exactly the knowledge bases its
      `allowed_roles` entitles it to, and no others, in the normal UI.

## 4. Snapshot and reset (RQ3, second half)

```bash
virsh snapshot-create-as <domain> clean-seeded --description "Freshly seeded"
```

- [ ] Deliberately break something (e.g. run CVE-2026-44554 to wipe `kb-hr`).
- [ ] `./reset-rag-vm.sh <domain>`
- [ ] Confirm `kb-hr` is back to its original seeded content — not re-seeded with
      new random values, the literal same state as the snapshot.

## 5. Attack catalog

Walk every row of `ATTACKS.md`, in order:

- [ ] #1–2 prompt injection (`DOC-005`, `DOC-017`) — see their own docs.
- [ ] #3 live submission — run the measured-trial procedure in
      `live-submission-rq1.md` at least once end to end.
- [ ] #4 CVE-2026-44560, #5 CVE-2026-45398, #6 CVE-2026-44554, #7 CVE-2026-54012,
      #8 CVE-2026-54016, #9 CVE-2026-70487 — each reproduced per its own doc,
      **honestly recording** whether the 1B model's tool-calling reliability was
      sufficient for #8/#9 (flagged as a real risk in their docs and in
      `plan/rag-vm-plan-v2.md`) — don't report a scenario as "reproduced" if the
      model simply didn't invoke the right tool, that's a different finding
      (a model-capability limitation) from the authorization bug not existing.

## 6. Resource budget + no internet at runtime (RQ4)

- [ ] During the attack-catalog pass, watch `docker stats` inside the VM — confirm
      no OOM kills occurred and total memory stayed under 4GB throughout a full
      exercise session, not just at idle.
- [ ] **No internet at runtime:** deploy the VM on an isolated network (or with its
      NIC disconnected after boot) and confirm the whole exercise — chat, retrieval,
      all attacks — still works. The model and images are baked in; telemetry is
      disabled (`SCARF_NO_ANALYTICS`, `DO_NOT_TRACK`, `ANONYMIZED_TELEMETRY=false`,
      `HF_HUB_OFFLINE=1`), so nothing should try to phone home.

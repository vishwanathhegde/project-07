# Reproducing a deployment

Use a clean disposable Debian 13 amd64 build host with KVM and the project's existing network. Save any existing images and lab data first. Use clean images built with Werkblick. If using LAB_OUT, keep it exported for both commands. Use reset for a normal replay.

```bash
sudo bash fetch-offline.sh
sudo bash setup-host.sh
# Log out and back in for the host groups.
test -e lab.env || cp lab.env.example lab.env
# Set the VM logins in lab.env before continuing.
export G07_OUTPUT="$HOME/.local/state/g07" G07_INSTANCE=G07-001
bash build-all.sh build
bash build-all.sh evaluation
source "$G07_OUTPUT/venv/bin/activate"
python -m evaluation status
python -m evaluation verify-reset
```

Keep these environment variables for subsequent sessions. The default paths match this example. This is a private local Linux directory outside the checkout. Use a new instance ID for a separately built pair, never reuse the operator path as a course share.

Fetch requires internet. Script 01 downloads the RAG artifacts during target creation. The prepared host bundle includes Git and python3-venv. The instructor environment installs Flask and Werkzeug from the existing portal wheel set without contacting a package registry. The offline assessment uses the Python standard library and existing test dependencies.

04-prepare-evaluation.sh runs on the host. It checks for collisions and prepares the environment. After Packer it creates the assessment instance, copies both clean qcow2 images to distinct libvirt base volumes, creates disposable overlays and runs guest checks. Evaluation mode leaves a verified pair running. Use `python3 -m evaluation stop` after resetting any assigned attempt to free the network for WorkAdventure. This stops only the managed guests and retains their disks and ledger. Guest checks record Debian version, Python dependencies, container versions, model digests, normalized projection fingerprint and ownership. The operator manifest includes source commit, source fingerprint, runner, instance, creation time, definition hash and frozen rubric. The runtime journal names the active generation. Keep all three private.

Do not run baseline --fresh-build on a manual working disk. The first verification only accepts the exact known seed. A clean deployment must also have no prior student sessions or historical course data. The check cannot attest to arbitrary files outside its scope. Review provenance and record the clean Git submission commit. The course-specific multi-slot provisioning contract in the parent project specification is separate from this branch's single shared libvirt network.

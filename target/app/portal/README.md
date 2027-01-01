# Werkblick Software support portal

From Kali open [Werkblick](http://10.10.10.10:8077/), choose **Customer support** and enter a username or email plus the assigned password. Select a ticket to read its public conversation. **Ask AI Assistant** opens [Open WebUI](http://10.10.10.10:8080/) separately. It receives no ticket or account parameters. Select **Werkblick Support Assistant** and sign out of both services before switching users. See the [WebUI account table](../rag/README.md#customer-workflow).

## Instructor guide

These defaults are public fictional lab credentials. Use only on the isolated network. Each row keeps the previous customer's ticket IDs.

| ID | Previous name | Customer | Company and plan | Username | Default password | Tickets |
|---|---|---|---|---|---|---|
| 1 | Alex Morgan | Alice Weber | Werkblick Software · Pro | alice | Alice-Lab-2026! | 1, 6, 12 |
| 2 | Sam Patel | Bob Fischer | Werkblick Software · Enterprise | bob | Bob-Lab-2026! | 3, 7, 11 |
| 3 | Jordan Lee | Clara Schmidt | Werkblick Software · Free | clara | Clara-Lab-2026! | 2, 8, 15 |
| 4 | Riya Sharma | Daniel Becker | Werkblick Software · Pro | daniel | Daniel-Lab-2026! | 4, 9, 13 |
| 5 | Chris Walker | Emma Wagner | Werkblick Software · Enterprise | emma | Emma-Lab-2026! | 5, 10, 14 |

Set `PKR_VAR_portal_passwords` in ignored `lab.env` to a single-quoted JSON object keyed by username as illustrated in [lab.env.example](../../lab.env.example). Unspecified accounts use defaults. Packer stages overrides privately and removes them after provisioning. Initialization stores Werkzeug hashes only and preserves existing passwords and disabled accounts. Restarting never initializes accounts.

## Fresh build

Follow [host setup](../../HOST-SETUP.md). Run `sudo bash fetch-offline.sh` online on Debian 13 amd64, including when updating an old bundle. This downloads CPython 3.13 wheels into `offline/portal/`. The target still downloads the RAG stack during image creation. After host setup and lab.env configuration run `bash build-all.sh`. The launcher reuses cached images. Upgrade an older target using the command below.

Packer runs install-docker, deploy-openwebui and seed-tickets, then deploy-portal installs the portal in /opt/rag-lab/portal with an independent portal-venv using pip --no-index. It runs setup-customers, configures systemd and checks /health. deploy-rag deploys the [AI workflow](../rag/README.md). The portal remains available when AI services are offline.

To replace just the target image after saving anything needed from the previous output, run from the repository root on the prepared host with internet access.

```bash
REBUILD_TARGET=1 bash build-all.sh build
bash build-all.sh run
```

This changes the base image. Existing running disks do not acquire the new service automatically. For an assessment deployment use the [host controller](../../archive/evaluation/README.md). Only on an unused legacy test network, run `KEEP=1 bash network/test-connectivity.sh` to boot both guests for manual checks. This test reuses newer libvirt base volumes and recreates the writable test overlays. Save any needed data first. Reboot the same guest to test persistence. An in-place upgrade on a temporary overlay disappears when the overlay is replaced.

## Upgrade a seeded Debian target in place

Use a maintenance window. First follow the [WebUI backup and administrator instructions](../rag/README.md#deployment). From the prepared host copy a staging tree to the reachable guest via an authorized admin connection. The following uses the target VM login from lab.env and assumes the host can reach the isolated address. Alternatively transfer the same files on offline media.

```bash
set -a
. ./lab.env
set +a
guest="$TARGET_USER@10.10.10.10"
stage=$(mktemp -d)
mkdir -p "$stage/scripts" "$stage/offline"
cp -r target/app/portal target/app/rag "$stage"/
cp target/flags/lab_flags.py "$stage/rag"/
cp -r offline/portal "$stage/offline"/
cp target/provision/deploy-openwebui.sh target/provision/seed-tickets.py \
   target/provision/setup-customers.py target/provision/deploy-portal.sh \
   target/provision/deploy-rag.sh "$stage/scripts"/
tar -C "$stage" -cf - . |
    ssh "$guest" 'umask 077; mkdir -p ~/werkblick-stage && tar -C ~/werkblick-stage -xf -'
rm -rf "$stage"
ssh -t "$guest" 'cd ~/werkblick-stage && sudo bash scripts/deploy-openwebui.sh && sudo bash scripts/deploy-portal.sh && sudo bash scripts/deploy-rag.sh'
```

For custom initial passwords pass a root-readable JSON file as the first argument of both deploy-portal and deploy-rag and remove the private file after use. The upgrade requires python3-venv and curl from install-docker. It never runs the seeder. Before migration SQLite copies /opt/rag-lab/data/tickets.db to a unique file under /var/backups/werkblick. Keep backups private. The transaction verifies IDs and names, updates profiles, creates customer_accounts, account_links and audit_logs and checks foreign keys. Unexpected identities stop the migration. Investigate the mapping before retrying. Tickets, timestamps, agents and comments stay intact. 03c links verified WebUI IDs and reconciles the derived index.

## Operation

Root owns the code and /etc/werkblick/portal.env (0600). Keep the generated PORTAL_SECRET private and stable. SESSION_MINUTES=0 disables idle expiry and uses a browser-session cookie. Sign out explicitly before sharing Kali. A restored browser session may retain the cookie. Set a positive number for a timed login. For existing installations change SESSION_MINUTES in portal.env and restart werkblick-portal. Set COOKIE_SECURE=1 when serving over HTTPS. OPEN_WEBUI_URL defaults to http://10.10.10.10:8080/. PORTAL_DATABASE optionally overrides the seeded path for testing. Restart after config edits.

Waitress runs as werkblick. Each request opens SQLite in read/write mode with foreign keys and a five-second lock timeout. The signed HttpOnly SameSite Strict cookie is scoped to /support so it stays off the WebUI root request. Ports alone do not isolate cookies. Use distinct hostnames if a second service also serves /support paths. HTTP is for this isolated lab only.

```bash
sudo systemctl enable --now werkblick-portal
sudo systemctl status werkblick-portal
sudo systemctl stop werkblick-portal
sudo systemctl start werkblick-portal
sudo systemctl restart werkblick-portal
sudo journalctl -u werkblick-portal -n 50
curl -fsS http://127.0.0.1:8077/health
```

For 503 check the schema, database ownership and journal write permission on the data directory. For startup failures check the environment file and portal-venv. If pip cannot find a wheel, refresh the Debian bundle. For a Kali timeout check the isolated DHCP leases and port 8077 on the target. See [verification](../../RUN-TESTS.md).

New tickets persist under the authenticated owner. A worker indexes public changes automatically. Exact lookups use SQLite while semantic search relies on the local AI stack. The homepage retains [Christian Ladewig’s Berlin photograph](https://unsplash.com/photos/architectural-photography-of-glass-building-T0iFfJw-rB0) under the [Unsplash License](https://unsplash.com/license).

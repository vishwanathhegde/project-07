#!/usr/bin/env bash
# Upgrade only the original 30-minute portal on disposable cached targets.
set -euo pipefail
cd "$(dirname "$0")/.."
export KALI_DOMAIN=suas-test-target
payload=$(base64 -w0 target/app/portal/app.py)
bash network/kali-run.sh "set -e
cd /opt/rag-lab/portal
grep -qx SESSION_MINUTES=30 /etc/werkblick/portal.env || exit 0
echo '81069c1455e9b53db5eca203bb08e95e027f6679961902b4e6d02daf33170535  app.py' | sha256sum -c -
echo $payload | base64 -d > app.py.new
chmod 644 app.py.new
mv app.py.new app.py
sed -i 's/^SESSION_MINUTES=30$/SESSION_MINUTES=0/' /etc/werkblick/portal.env
systemctl restart werkblick-portal" >/dev/null

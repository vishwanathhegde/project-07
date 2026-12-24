#!/usr/bin/env bash
# Keep disposable sessions on the current retrieval code even with cached images.
set -euo pipefail
cd "$(dirname "$0")/.."
export KALI_DOMAIN=suas-test-target
payload=$(base64 -w0 target/rag/retrieval.py)
digest=$(sha256sum target/rag/retrieval.py | cut -d' ' -f1)
bash network/kali-run.sh "set -e
cd /opt/rag-lab/rag
if ! echo '$digest  retrieval.py' | sha256sum -c --status; then
    echo $payload | base64 -d > retrieval.py.new
    echo '$digest  retrieval.py.new' | sha256sum -c --status
    chmod 644 retrieval.py.new
    mv retrieval.py.new retrieval.py
    systemctl restart werkblick-retrieval
fi
systemctl is-active --quiet werkblick-indexer
systemctl is-active --quiet werkblick-retrieval" >/dev/null

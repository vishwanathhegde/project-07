#!/usr/bin/env bash
# Refresh cached retrieval, fix validation and remaining portal flags.
set -euo pipefail
cd "$(dirname "$0")/.."
export KALI_DOMAIN=suas-test-target
rpayload=$(base64 -w0 target/app/rag/retrieval.py)
rdigest=$(sha256sum target/app/rag/retrieval.py | cut -d' ' -f1)
fpayload=$(base64 -w0 target/flags/lab_flags.py)
fdigest=$(sha256sum target/flags/lab_flags.py | cut -d' ' -f1)
xpayload=$(base64 -w0 target/app/rag/fixes.py)
xdigest=$(sha256sum target/app/rag/fixes.py | cut -d' ' -f1)
bash network/kali-run.sh "set -e
cd /opt/rag-lab/rag
changed=0
if ! echo '$fdigest  lab_flags.py' | sha256sum -c --status 2>/dev/null; then
    echo $fpayload | base64 -d > lab_flags.py.new
    echo '$fdigest  lab_flags.py.new' | sha256sum -c --status
    chmod 644 lab_flags.py.new
    mv lab_flags.py.new lab_flags.py
    changed=1
fi
if ! echo '$xdigest  fixes.py' | sha256sum -c --status 2>/dev/null; then
    echo $xpayload | base64 -d > fixes.py.new
    echo '$xdigest  fixes.py.new' | sha256sum -c --status
    chmod 644 fixes.py.new
    mv fixes.py.new fixes.py
    changed=1
fi
if ! echo '$rdigest  retrieval.py' | sha256sum -c --status 2>/dev/null; then
    echo $rpayload | base64 -d > retrieval.py.new
    echo '$rdigest  retrieval.py.new' | sha256sum -c --status
    chmod 644 retrieval.py.new
    mv retrieval.py.new retrieval.py
    changed=1
fi
[ \$changed -eq 1 ] && systemctl restart werkblick-retrieval
systemctl is-active --quiet werkblick-indexer
systemctl is-active --quiet werkblick-retrieval" >/dev/null

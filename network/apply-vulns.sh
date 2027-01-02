#!/usr/bin/env bash
# Apply the disposable VULNERABILITY OVERLAY to the RUNNING target.
#
# build-all.sh calls this at lab start, right after network/simple-rag.sh has
# brought the secure RAG stack up. It pushes the weakened modules and
# target/provision/introduce-vulns.sh to the running target over the QEMU guest
# agent (the same offline mechanism as simple-rag.sh) and runs introduce-vulns.sh
# there, so ONE build-all.sh brings the lab up fully vulnerable with no separate
# manual step. Nothing is baked into the base image; resetting the target to the
# clean base (or the 06:00 reset timer) removes and then re-applies the overlay.
#
# The five modules delivered here are exactly what introduce-vulns.sh installs:
#   rag/retrieval_vuln.py  rag/bridge_vuln.py  rag/lab_seed.py  rag/lab_flags.py
#   portal/app_vuln.py
# laid out as the sibling rag/ and portal/ trees that script expects next to its
# own provision/ directory.
set -euo pipefail
cd "$(dirname "$0")/.."
export KALI_DOMAIN=suas-test-target

stage=/tmp/werkblick-vuln
rvuln=$(base64 -w0 target/app/rag/retrieval_vuln.py)
bvuln=$(base64 -w0 target/app/rag/bridge_vuln.py)
svuln=$(base64 -w0 target/app/rag/lab_seed.py)
fvuln=$(base64 -w0 target/flags/lab_flags.py)
avuln=$(base64 -w0 target/app/portal/app_vuln.py)
ivuln=$(base64 -w0 target/provision/introduce-vulns.sh)
zvuln=$(base64 -w0 target/provision/reset-lab.sh)

bash network/kali-run.sh "set -e
rm -rf $stage
mkdir -p $stage/rag $stage/portal $stage/provision
echo $rvuln | base64 -d > $stage/rag/retrieval_vuln.py
echo $bvuln | base64 -d > $stage/rag/bridge_vuln.py
echo $svuln | base64 -d > $stage/rag/lab_seed.py
echo $fvuln | base64 -d > $stage/rag/lab_flags.py
echo $avuln | base64 -d > $stage/portal/app_vuln.py
echo $ivuln | base64 -d > $stage/provision/introduce-vulns.sh
echo $zvuln | base64 -d > $stage/provision/reset-lab.sh
chmod 0755 $stage/provision/introduce-vulns.sh $stage/provision/reset-lab.sh
bash $stage/provision/introduce-vulns.sh"

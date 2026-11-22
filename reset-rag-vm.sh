#!/usr/bin/env bash
# =============================================================================
# reset-rag-vm.sh - fast, scripted reset of a deployed rag-vm domain to its
# clean, freshly-seeded state, without a full rebuild.
#
# This answers RQ3's "reset to a clean state" half of reproducibility; a full
# rebuild from rag-base.qcow2 (minutes long, via build-rag-vm.sh) is the other
# half. The two are deliberately different mechanisms: reset must be fast
# enough to run between every student/exercise, which an app-level wipe-and-
# reseed script could not guarantee (it would re-run seed_tenants.py, which
# can regenerate different account passwords/UUIDs each time unless made
# carefully deterministic - a libvirt snapshot sidesteps that whole problem by
# construction: reverting a snapshot restores literally the same bytes).
#
# Prerequisite: after deploying rag-vm.qcow2 into libvirt and running
# rag-vm/seed/seed_tenants.py against it once, take the snapshot this script
# reverts to:
#   virsh snapshot-create-as <domain> clean-seeded \
#       --description "Freshly seeded: accounts, 6 KBs, 24 documents, flags"
#
# Usage: ./reset-rag-vm.sh <libvirt-domain-name> [snapshot-name]
#        snapshot-name defaults to "clean-seeded"
# =============================================================================
set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

[[ $# == 1 || $# == 2 ]] || die "Usage: $0 <libvirt-domain-name> [snapshot-name]"
DOMAIN="$1"
SNAPSHOT="${2:-clean-seeded}"

command -v virsh >/dev/null || die "virsh not found - this runs on the libvirt host, not the build host"
virsh dominfo "$DOMAIN" >/dev/null 2>&1 || die "No libvirt domain named '$DOMAIN'"
virsh snapshot-info "$DOMAIN" "$SNAPSHOT" >/dev/null 2>&1 || die "No snapshot '$SNAPSHOT' on domain '$DOMAIN'. Create it once after seeding: virsh snapshot-create-as $DOMAIN $SNAPSHOT"

echo "Reverting '$DOMAIN' to snapshot '$SNAPSHOT'..."
virsh snapshot-revert "$DOMAIN" "$SNAPSHOT" --running

echo "Done. '$DOMAIN' is back to its freshly-seeded state."

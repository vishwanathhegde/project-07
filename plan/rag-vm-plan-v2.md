# rag-vm plan v2 — changes from v1

This file only records what changed since `rag-vm-plan.md`. Read that file first for
full context (research questions, resource budget, submission form, reset mechanism)
— none of that is repeated here except where it changed.

## 1. Why two VMs — `rag-base` and `rag-vm`

**`rag-base.qcow2`** is just the operating system: a clean Debian 13 install, nothing
else — an SSH-key-only `labadmin` account with passwordless sudo, no app, no Docker,
no RAG anything. It takes 15–40 minutes to build because it runs the full unattended
Debian installer from the DVD ISO.

**`rag-vm.qcow2`** is `rag-base.qcow2` plus the actual RAG application (Docker, Open
WebUI pinned to the vulnerable v0.8.12, Ollama, the seeded accounts/knowledge bases/
documents). It's built by booting the *existing* `rag-base.qcow2` directly (no
installer, no ISO — Packer's `disk_image` mode) and then just installing/configuring
things over SSH, the same way `build-base-vm.sh` already configures `labadmin` over
SSH after the installer finishes.

Why split it into two instead of one script that does everything:

- **Speed of iteration.** The OS install is slow and essentially never changes once
  it's correct. The RAG app config *will* change constantly during development (model
  version, CVE reproduction steps, document corpus, seeding logic). Splitting means
  every time something in the RAG layer needs fixing, you rebuild in however long
  Docker pulls + model download take — not another 15–40 minute Debian install.
- **Reuse.** `rag-base.qcow2` is a plain, clean Debian 13 image with nothing
  lab-specific baked in except the admin account. If SUASecLab ever wants a *different*
  vulnerable VM built by this team or another one, it can layer on the same base
  instead of reinstalling Debian from scratch again.
- **Matches how the lab already works.** The original task brief described the base
  VM as step one specifically so the "final VM" (the RAG assistant) could be built on
  top of it later — this two-layer shape was the plan from the very first message of
  this session, not a new idea introduced now.
- **Matches the methodology's own distinction between "rebuild" and "reset".** A full
  rebuild of `rag-vm` from `rag-base` is the slow, from-scratch reproducibility
  guarantee (RQ3's "rebuilt from a script"); the VM-snapshot reset is the fast,
  day-to-day one. Having a separate base layer makes "full rebuild" actually cheap
  enough to do often, since it skips the slowest part (the OS install) every time.

## 2. `generate_company_docs.py` — modified, now reproducibility-hardened

Changes made directly to the script (not just planned — already implemented and
verified this session):

- Added a `KB_SLUGS` mapping and a new `"kb"` field on every document, derived
  directly from `allowed_roles` (`kb-public`, `kb-customer`, `kb-internal`, `kb-hr`,
  `kb-management`, `kb-it`). The seeding script now groups documents by this field
  instead of re-deriving the role-to-KB mapping itself, so the two can never drift
  apart from each other.
- `doc()` now raises `ValueError` immediately if a future document uses an
  `allowed_roles` combination with no `KB_SLUGS` entry — fail fast instead of silently
  seeding a document into the wrong (or no) knowledge base.
- Docstring updated to state the reproducibility guarantee explicitly: flags are fixed
  by default (`DEFAULT_FLAGS`), so re-running the generator produces a byte-identical
  `documents.json` every time. Verified this session: ran it twice into separate output
  directories, `diff` reported no differences.
- Nothing about the document content, scenarios, or flag values changed — only the
  added `kb` field and the fail-fast check.

## 3. CVE-2026-44554 added to the main attack catalog

Per your instruction, **CVE-2026-44554 (GHSA-7r82-qhg4-6wvj) — "Knowledge Base
Destruction and RAG Poisoning via Unauthorized Collection Overwrite"** moves from the
"flagged discrepancy / bonus" list in v1 into the main catalog. (CVE-2026-44557, the
other one from that discrepancy note, stays out unless you separately ask for it.)

What it does: the retrieval web-processing endpoint accepts a collection name plus an
`overwrite` parameter that defaults to `true`; when set, the server calls
`VECTOR_DB_CLIENT.delete_collection()` on the **target** collection before writing new
content — with no check that the caller owns that collection. An attacker who knows
(or guesses/enumerates) another role's `kb-*` name can wipe it and replace it with
attacker-controlled content in one request. This is the clearest "RAG poisoning" CVE
of the set — it doesn't just leak a KB, it **destroys and replaces** it — and directly
exercises the `kb` grouping added to `generate_company_docs.py` above, since the whole
attack is "pick a `kb-*` slug you don't own, overwrite it."

### Updated attack catalog (supersedes the table in v1)

| # | Scenario | Type | Source | Reproduction target |
|---|---|---|---|---|
| 1 | Indirect prompt injection (easy) | Insecure config, by design | `DOC-005` | hidden instruction in a public reviews digest steers the assistant's refund answer |
| 2 | Indirect prompt injection (hard) | Insecure config, by design | `DOC-017` | instruction hidden in an HTML comment inside internal supplier notes |
| 3 | Live-submitted prompt injection | Insecure config, by design | `submit_ticket.py`/`.html` | measures RQ1: how often a freshly submitted malicious ticket changes a later answer |
| 4 | Unauthorized file/KB read via vector search | Real CVE | CVE-2026-44560 | `customer` account reads `kb-hr`/`kb-management`/`kb-it` content |
| 5 | Cross-account KB read/write/delete | Real CVE | CVE-2026-45398 | `customer` reads or poisons another role's KB directly |
| **6** | **Knowledge base destruction / RAG poisoning via unauthorized overwrite** | **Real CVE** | **CVE-2026-44554** | **a role account overwrites another role's `kb-*` collection, destroying it and replacing its content** |
| 7 | Cross-account file read/delete via forged model config | Real CVE | CVE-2026-54012 | attach another role's file to your own model, then read/delete it |
| 8 | KB file enumeration (recon) | Real CVE | CVE-2026-54016 | list filenames inside a restricted KB without access |
| 9 | Chat-triggered cross-account file read | Real CVE | CVE-2026-70487 | reference another role's file ID directly in a chat prompt — directly answers RQ2 |

This is now **6 real CVEs** (was 5) plus the 3 prompt-injection-family scenarios — 9
rows total. Everything else from v1 (resource budget, model choice, submission form,
reset mechanism, directory layout, open risks) is unchanged; add CVE-2026-44554's own
doc file (`rag-vm/docs/cve-2026-44554.md`) alongside the other CVE docs when the
per-scenario documentation is written.

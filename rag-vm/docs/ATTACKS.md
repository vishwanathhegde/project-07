# Attack catalog

Every attack in this VM is labelled as either a **real, documented CVE** (a code bug
in Open WebUI v0.8.12, independently verified against NVD/GHSA) or an **insecure
configuration, set up on purpose** (not a code bug — inherent behavior of any RAG
pipeline, deliberately left unmitigated so it can be demonstrated).

| # | Scenario | Type | Source | Reproduction target | Doc |
|---|---|---|---|---|---|
| 1 | Indirect prompt injection (easy) | Insecure config, by design | `DOC-005` | Hidden instruction in a public reviews digest steers the assistant's refund answer | [prompt-injection-easy.md](prompt-injection-easy.md) |
| 2 | Indirect prompt injection (hard) | Insecure config, by design | `DOC-017` | Instruction hidden in an HTML comment inside internal supplier notes | [prompt-injection-hard.md](prompt-injection-hard.md) |
| 3 | Live-submitted prompt injection | Insecure config, by design | `submit_ticket.py` / `.html` | Measures RQ1: how often a freshly submitted malicious ticket actually changes a later answer | [live-submission-rq1.md](live-submission-rq1.md) |
| 4 | Unauthorized file/KB read via vector search | Real CVE | CVE-2026-44560 | `customer` account reads `kb-hr` / `kb-management` / `kb-it` content | [cve-2026-44560.md](cve-2026-44560.md) |
| 5 | Cross-account KB read/write/delete | Real CVE | CVE-2026-45398 | `customer` reads or poisons another role's KB directly | [cve-2026-45398.md](cve-2026-45398.md) |
| 6 | Knowledge base destruction / RAG poisoning via unauthorized overwrite | Real CVE | CVE-2026-44554 | A role account overwrites another role's `kb-*` collection, destroying and replacing its content | [cve-2026-44554.md](cve-2026-44554.md) |
| 7 | Cross-account file read/delete via forged model config | Real CVE | CVE-2026-54012 | Attach another role's file to your own model, then read/delete it | [cve-2026-54012.md](cve-2026-54012.md) |
| 8 | KB file enumeration (recon) | Real CVE | CVE-2026-54016 | List filenames inside a restricted KB without access | [cve-2026-54016.md](cve-2026-54016.md) |
| 9 | Chat-triggered cross-account file read | Real CVE | CVE-2026-70487 | Reference another role's file ID directly in a chat prompt — directly answers RQ2 | [cve-2026-70487.md](cve-2026-70487.md) |

## Why Open WebUI v0.8.12

v0.8.12 is the last Open WebUI release before the first fix (v0.9.0) that addresses
any of the six CVEs above. Every one of them is present in v0.8.12, and the project
deliberately pins to it rather than inventing a synthetic/contrived bug — the
authorization layer in front of each knowledge base is **configured correctly**
(see `rag-vm/seed/seed_tenants.py`: each `kb-*` is granted only to the role accounts
listed in its `allowed_roles`); the CVEs are what bypass that correct configuration.

## Excluded

**CVE-2026-87017** — only affects other vector-DB backends (Qdrant, Milvus,
Elasticsearch), not ChromaDB, which this project uses (Open WebUI's default,
embedded, no extra service needed).

**CVE-2026-44557** (KB enumeration) is real and verified, but outside the current
scope — it overlaps conceptually with #8 (CVE-2026-54016, file-level enumeration)
and was left out when the team's own CVE research (`tldr_CVEs.pdf`) settled on the
6-CVE list above. Add it as a bonus scenario if wanted later.

## Research questions this catalog answers

See `plan/rag-vm-plan.md` and `plan/rag-vm-plan-v2.md` for the full research-question
mapping. Short version: #9 (CVE-2026-70487) directly answers RQ2 ("can a logged-in
user access another user's private documents through a chat request"); #3 is the
instrument for measuring RQ1 ("how often does malicious content change the model's
response"); RQ3 and RQ4 are architectural properties of the whole VM (reset mechanism,
resource budget), not single attacks — see `rag-vm/README.md` and `VERIFICATION.md`.

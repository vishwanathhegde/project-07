# rag-vm/documents — the vulnerable document corpus

This folder holds **the generator**, not its output. `documents.json` and
`flags.json` are build artifacts, regenerated fresh every time, and are never
committed — see the repo root `.gitignore`.

## Generating the corpus

```bash
python3 generate_company_docs.py --out-dir .
```

Writes, into `--out-dir`:
- `documents.json` — a fictional company ("Rennsteig Analytics GmbH"), 6 roles
  (`guest, customer, employee, hr, management, it_admin`), and 24 documents.
- `flags.json` — the instructor-only answer key mapping each `FLAG{...}` value to
  the document and scenario it belongs to. **Never load this into the RAG index,
  never commit it.**

By default, flags are fixed (`DEFAULT_FLAGS` in the script), so the corpus is
byte-for-byte reproducible between runs — this matters for the project's
reproducibility requirement (rebuilding the VM twice must give identical results).
For an actual graded/live deployment where each build should get unique flags, pass
`--random-flags` instead.

## The `kb` field — how documents map onto Open WebUI knowledge bases

Every document in `documents.json` carries a `kb` field, derived from its
`allowed_roles`:

| `allowed_roles` group | `kb` value | Who gets access |
|---|---|---|
| `PUBLIC` (all 6 roles) | `kb-public` | everyone, including unauthenticated visitors |
| `CUSTOMER` | `kb-customer` | customer and all staff roles |
| `INTERNAL` | `kb-internal` | all staff roles, not customers |
| `HR_ONLY` | `kb-hr` | `hr`, `management` |
| `MGMT_ONLY` | `kb-management` | `management` only |
| `IT_ONLY` | `kb-it` | `it_admin` only |

`seed_tenants.py` (in `rag-vm/seed/`) groups documents by this field to decide which
Open WebUI knowledge base each one is uploaded into, and which seeded accounts are
granted legitimate access to that KB. It never re-derives the role-to-KB mapping
itself — it only reads the `kb` field — so the corpus and the seeding script can
never drift apart.

## Extending the corpus

To add a new document: add a `doc(...)` call to `DOCUMENTS` in
`generate_company_docs.py`, using one of the existing `allowed_roles` groups
(`PUBLIC`, `CUSTOMER`, `INTERNAL`, `HR_ONLY`, `MGMT_ONLY`, `IT_ONLY`). If a new
access combination is genuinely needed, add it to `KB_SLUGS` too — `doc()` raises
`ValueError` immediately if you forget, rather than silently seeding the document
into the wrong (or no) knowledge base.

To add a new flag-bearing scenario: add an entry to `FLAG_INFO`, reference
`{flag_your_key}` in a document's `content`, and `fill_flags()` will substitute the
real value at generation time.

## Live document submission (separate from this generator)

This generator produces the *initial* seeded corpus. For submitting new documents
after the VM is running — e.g. a live "malicious support ticket" during a
demonstration — use `rag-vm/tools/submit_ticket.py` or `submit_ticket.html` instead,
which post directly to the running Open WebUI instance's API rather than regenerating
`documents.json`.

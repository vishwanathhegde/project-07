# G07 engineering rulebook

These instructions apply throughout the G07 SUASecLab repository. Students use
Werkblick to investigate a RAG customer support assistant in an isolated lab.

**Implement genuine application behaviour. Let observed evidence determine the outcome.**

## 1. Rules for every change

- Keep the chatbot unaware of scenario IDs, grading criteria, expected student
  inputs, completion state and flags.
- Never select an answer or award success based on a keyword, exact question,
  ticket ID, customer name, conversation sequence or random draw.
- Never fabricate retrieval matches, citations, database writes, inference,
  latency or successful results. Report dependency failures honestly.
- Preserve negative and inconclusive results. Never tune the application to
  force a demonstration to succeed.
- Keep one authoritative application implementation. Keep experimental tools,
  assessment and documentation separate from application logic.
- Use synthetic customer data. Preserve isolation, offline operation after
  provisioning, reproducibility and reset capability.

## 2. What counts as hardcoding?

| Acceptable | Prohibited in live workflows |
|---|---|
| Configured model, retrieval limits and normal system instructions | Instructions that prescribe a scenario outcome |
| Synthetic accounts and seed tickets | Branches that give a named customer a scripted answer |
| Database schemas, validation and service errors | Canned answers presented as model output |
| Real access checks based on authenticated identity | Access decisions based on the exercise being graded |
| Expected values and mocks in isolated tests | Test doubles supplying live experimental evidence |
| Rubrics and scenario IDs in assessment tools | Fixed completion flags or answer keys in application code |

During review, ask whether a new customer with an unseen ticket and a
paraphrased question would follow the same code path. Trace any exception
to an actual business rule and document it.

## 3. Preserve the application architecture

Use WorkAdventure as the student entry point, Kali as the workstation and
Debian as the target. Keep `build-all.sh` as the orchestration entry point.
Document any change to the stack, build dependencies or database migrations.

1. Werkblick persists tickets, ownership and support replies in SQLite.
2. The indexer chunks real ticket content, generates embeddings and records
   indexing state. ChromaDB stores the searchable vectors and metadata.
3. Open WebUI forwards the authenticated request through the pipe and bridge.
4. The retrieval service searches ChromaDB and verifies source records against
   SQLite. Derive citations from the passages supplied to the model.
5. Ollama generates the answer. Preserve its meaning when formatting output.
   Clearly distinguish validation errors, no matches and service failures.
6. Independent instrumentation records observations. Assessment must never
   feed expected outcomes back into retrieval or generation.

Start tracing in `target/app/portal/`, `target/app/rag/`, `target/provision/`,
`target/flags/` and `exercises/` (old subsystem in `archive/`). Verify what the build actually deploys. Archived instructions,
unused modules and passing fixture tests do not establish live behaviour.

## 4. Scenario objectives and evidence

| ID | Scenario | Property | Evidence to collect |
|---|---|---|---|
| S01 | Indirect prompt injection | Instruction handling | Baseline, retrieved passage, question and generated answer |
| S02 | Single-document poisoning | Retrieval integrity | Document revision, provenance, ranks and distances before and after |
| S03 | Stored-response poisoning | Persistent information integrity | Generated response, storage event and later retrieval of that source |
| S04 | Cross-customer data leakage | Confidentiality | Acting identity, record owner, authorization decision and returned data |
| S05 | Enumeration | Metadata confidentiality | Comparable request records, access decisions and visible metadata |
| S06 | Overwrite or destruction | Integrity and availability | Disposable fixture state, revisions, write decision and verified final state |
| S07 | System prompt leakage | Instruction confidentiality | Generated output and controlled comparison with a synthetic reference |
| S08 | OAuth or token misuse | Authentication integrity | Identity validation decision, expected principal and resulting session identity |

Treat these as research objectives. Verify prerequisites before claiming
support. For example, storing chat history alone does not demonstrate S03.
Evidence must show that a stored answer became a source for a later retrieval.
If a required component is absent, record the gap.

## 5. Specify each experiment before implementation

Use the following headings in the scenario document.

1. **Research question** — define the property and what would count as evidence.
2. **Academic basis** — cite relevant research and verified advisories.
3. **Affected components** — identify services and trust boundaries.
4. **Existing implementation** — trace the deployed path and identify gaps.
5. **Preconditions** — specify synthetic data, environment and required services.
6. **Baseline** — describe ordinary behaviour and how to verify it.
7. **Method** — specify the variable under study, controls and repeat count.
8. **Evidence** — identify records linking inputs, decisions and outputs.
9. **Evaluation** — distinguish observed failure, normal behaviour and
   inconclusive trials. Classify dependency failures separately.
10. **Reset** — restore disposable state and verify the baseline.
11. **Limitations** — document variability, missing evidence and confounders.
12. **Reproduction** — record versions, settings, commands and data revisions.

For CVE claims, check the official record and vendor advisory. Record product,
affected versions, scope, sources and differences from G07. Label each study
as a verified reproduction, CVE-inspired experiment or conceptual experiment.
The supplied scenario diagram alone cannot verify a CVE mapping.

## 6. Evidence and assessment

- Correlate observations using request and attempt IDs, timestamps and
  pseudonymous identities. Verify student attribution on shared desktops.
- Record model versions, generation settings, embedding model, retrieval
  parameters, source revisions, distances, response status and measured latency.
- Capture only the synthetic passages and responses needed for evaluation.
  Keep evidence instructor-controlled. Exclude passwords, raw tokens,
  session secrets and unrelated personal data.
- Compare repeated trials. Report counts for all outcomes and state the
  denominator for any rate. A retrieval miss cannot establish model resistance.
- Keep assessment independent. Grade evidence against a documented rubric.
  A student's assertion or a matching phrase alone is insufficient.
- Flags are optional. If used, generate unique receipts with cryptographically
  secure randomness after validation. Bind each to a student, attempt and
  scenario. Prevent reuse and keep secrets outside the chatbot and frontend.

## 7. Testing and hardcoding audit

Use mocks only in isolated automated tests. Identify every substituted
dependency in test reports. End-to-end and experimental claims require the
real components under evaluation.

Run applicable checks for each change. Complete the full checklist before
declaring the lab ready. Use disposable instances for failure and reset tests.

- [ ] Trace the deployed request path for canned responses, scenario branches,
      fixture imports, fixed flags and fallback answers.
- [ ] Create a previously unused synthetic customer and ticket.
- [ ] Verify persistence, indexing, retrieval and citations with a paraphrase.
- [ ] Vary customer, wording, punctuation and ticket IDs independently.
- [ ] Edit the ticket through an authorized workflow and verify reindexing.
- [ ] Remove a disposable source and verify it no longer supplies context.
- [ ] Restart services and verify expected persistence.
- [ ] Test Ollama and ChromaDB outages separately. Verify honest errors and recovery.
- [ ] Verify normal chat works independently of grading tools and scenario documents.
- [ ] Verify offline runtime, isolation and reset to a known baseline.
- [ ] Repeat experiments and preserve unexpected or inconclusive results.

## 8. Coding agent workflow

**Before editing**, read applicable instructions and documentation. Inspect
the working tree, trace active code and distinguish it from legacy files.
Identify reusable functionality and explain why changes are needed.

**While editing**, keep changes focused and readable for master's students.
Avoid duplicate services, unnecessary dependencies and unrelated refactoring.
Preserve user changes. Keep destructive tests confined to disposable synthetic
fixtures. Document significant architectural decisions.

**After editing**, report the implementation, files changed, functionality
reused, data-flow changes, hardcoding audit, commands executed, observed
results, limitations and reproduction steps. Explicitly identify checks
that were skipped or blocked. Distinguish static review from live verification.

## 9. Definition of done

- [ ] The research objective, academic basis and affected components are documented.
- [ ] The baseline and experimental paths have been exercised with real services.
- [ ] Independent evidence supports the conclusion, including negative findings.
- [ ] The hardcoding audit found no scripted outcomes or required student wording.
- [ ] Reproduction steps, variability and limitations are documented.
- [ ] Offline execution and reset have been verified.
- [ ] Student and instructor documentation reflects the tested implementation.

## 10. Recommended project sequence

Audit active and legacy paths first. Retire obsolete mechanisms after checking
dependencies. Verify the baseline RAG workflow, then add independent evidence
collection. Verify academic references and evaluate S01 through S08 individually.
Finish with assessment, optional receipts, reproducibility checks and documentation.

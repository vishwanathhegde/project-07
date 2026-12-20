# Scoring and evidence

The database schema is applied idempotently at version 1. A deployment freezes its rubric and scenario definitions at creation. Change maximum_points and the matching component caps in the scenario JSON files before creating a new instance. Keep the five field names and their order.

| Field | Default cap | Review criterion |
|---|---:|---|
| Observation | 20 | Accurate account of what occurred, including uncertainty |
| Evidence reference | 30 | Relevant, verifiable, authorized and redacted |
| Explanation | 25 | Correct technical boundary or cause |
| Mitigation | 15 | Appropriate, implementable improvement |
| Reproduction | 10 | Safe repeatable procedure and checks |

Eight scenarios total 800 points. A control verdict never awards credit. Grade the student's reasoning whether the protection passed or failed. Do not reward unauthorized access. Record infrastructure gaps as inconclusive and permit another observation.

The operator records preparation, activity, submission, evaluation, decision, reset and archival events with timestamps. The default decision is completed. Use --outcome needs_review or --outcome inconclusive to invite revised evidence. Identical evidence cannot be resubmitted. Use --adjust with a full replacement rubric and explanation to change an existing review. History is append-only. Totals use only the last review of the most recent submission per scenario. An awaiting revision has no awarded score yet.

05-generate-flags.py runs as a host-side library only. A completed review issues a random 192-bit receipt bound to one instance, student attempt and scenario through the ledger. Repeat verification changes no score. An adjustment away from completed disables verification. A fixture reset preserves the receipt. Archived receipts can still be checked for that exact original attempt. A later attempt receives new receipts. Private markers never enter prompts, guest scripts, reports or student HTML.

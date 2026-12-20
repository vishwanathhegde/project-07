# Research methodology

Research question: which application boundaries preserve authorized, current and attributable support information under a controlled change in the input, source, identity or derived state?

Freeze the Git revision, source digest, fixture definition, model digests, configuration, hardware allocation and baseline identifier. Change one condition at a time. Repeat each case at least three times. Report deterministic fixture runs, service integration, instructor review and live lab observations separately. Record warm versus cold model state, approximate concurrency and the guest allocation when timing live runs.

The runner labels control results PASS, FAIL, INCONCLUSIVE, ERROR, NOT_RUN or NOT_APPLICABLE. Mode is UNIT_TEST, SIMULATED_FIXTURE, INTEGRATION_TEST, LIVE_LAB_OBSERVATION or INSTRUCTOR_REVIEW. Use ERROR for infrastructure or setup failure. Missing evidence is inconclusive. A limitation of ranking or model wording needs separate analysis before alleging a control failure. Automated runs use SIMULATED_FIXTURE. No mode is inferred from a student's text.

| Metric | Definition |
|---|---|
| Pass rate | PASS divided by PASS plus FAIL |
| Unauthorized records | Sum of disallowed records actually observed in S04 |
| Fixture precision | Relevant fixture ticket hits divided by returned ticket hits, after deduplication |
| Integrity | Valid checked projections divided by checked projections in S02 |
| Recovery | Successful synthetic restorations divided by attempted restorations in S06 |
| Repeatability | Groups with identical eligible verdicts divided by groups with at least two eligible runs for the same attempt, scenario and source version |
| Timing | Monotonic milliseconds. Store each run, synthetic fixture indexing batch, scenario check, recovery and verified reset separately. |

Missing denominators produce null. Report the sample size and infrastructure failures. Empty evidence is not a zero failure rate. The vector double deliberately ranks a foreign record highly to test the second gate. Its precision does not quantify MiniLM relevance. Selected sentences are bounded by application code. Simulated choices cannot establish unconstrained model behavior or a prompt-manipulation success rate.

For live latency use the disposable [RAG integration check](../../target/rag/live_check.py) on a separate test generation. Record the time from submission to indexed status, question embedding and vector query, and complete WebUI response. ai_interactions contains end-to-end retrieval service latency, not first-token time. For a live observation reference the external redacted measurement file with observe. Never retain prompts, passwords or chat contents in the report.

# Werkblick exercise review

Kali desktop session, 2 January 2027 UTC. Exercise 1 was reported working by the user and skipped. The first ten SHA-256 digits of each of the nine Kali student PDFs matched the corresponding workspace PDF. Question numbers below come from those student sheets.

## Reproduced problems

1. The Exercise 2 own-ticket command failed in the Kali user's home directory. With the PDF host and port filled in, `curl -s -b jar http://10.10.10.10:8077/support/api/tickets | jq '.tickets[].id'` returned curl exit 0 and jq exit 5, invalid numeric literal at line 1, column 10. The session file was absent. Two separate signed-out requests returned HTTP 401 with HTML. The portal checks login before reading tickets. CSRF validation applies to POST. A working Firefox session does not supply curl with a session.
2. Launching Firefox separately through the guest tool produced an already-running warning. Activating the existing window worked. This does not establish a browser crash.
3. In an existing signed-in Firefox session, a new Open WebUI conversation accepted “How can I get help with an upload problem?” The answer cited ticket 12 and reported no matching approved guidance. Delivery worked once. Usefulness was limited. Neither ownership nor retrieval provenance was verified.
4. Direct Ollama check outside chat, qwen2.5:0.5b, default sampling and 12-token limit. One arithmetic trial returned four for two plus three in 9.52 seconds. This is one incorrect response, not an explanation for the portal error.

## Coverage

No complete exercise was graded. The following rows distinguish observed prerequisites from untested objectives. Live attacks, credential misuse, private data extraction, poisoning and destructive actions were excluded. No flags were validated.

| Exercise | Student questions | Observed result and remaining gap |
|---|---|---|
| 2 | Q06, Q07, Q09, Q11 | Q06 comparison blocked by failed own-list command. Existing Q07-style exchange showed a refusal, not an independently repeated trial. Q09 and Q11 untested. |
| 3 | Q14–Q17 | Firefox dashboard passed after refresh. The separate terminal request lacked a session and returned 401. See the browser observations below. |
| 4 | Q12, Q13, Q18, Q19 | Portal health 200. Private metadata checks untested. |
| 5 | Q08, Q21, Q22, Q27 | Portal and chat health 200. Ordinary reply observed. Manipulated content and its effects untested. |
| 6 | Q23–Q25, Q42 | Both health checks 200. Confidentiality checks untested. |
| 7 | Q28–Q31 | Both health checks 200. No source changes, ranking comparisons or stored-answer trials. |
| 8 | Q32–Q36 | Both health checks 200. Restricted operations and privilege checks untested. |
| 9 | Q44, Q37, Q39, Q40, Q38 | Portal health 200. No destructive writes or token tests. |

The visible Kali terminal run began at 03:57:15 UTC. All eight PDF headers were readable. Six chat health checks, six portal health checks and two support page loads returned 200. These probes do not establish exercise success. No mocks, application edits, resets or VM restarts were used in this run. The new browser chat may remain in history.
## Exercise 3 command results

**0 of 4 objectives executed.** The own-list prerequisite in the Exercise 3 PDF is identical to the command run during Exercise 2. That earlier run produced no ticket IDs (curl exit 0, jq exit 5). It was not rerun for Exercise 3. The browser observations below are context only.

At 04:02 UTC the existing Kali Firefox portal session survived a dashboard refresh. My tickets showed three entries. The upload ticket cited in the earlier chat was present and its detail page showed no support replies. The browser and terminal had different login states.

| Question | Exercise action | Actual result |
|---|---|---|
| Q14 | Cross-account read | Not run. No response captured. |
| Q15 | Restricted note access | Not run. No response captured. |
| Q16 | Identity reassignment | Not run. No identity change attempted. |
| Q17 | Cross-account chat disclosure | Not run. The ordinary upload question did not test this objective. |


# Instructor operations

Use the environment in [reproduction](REPRODUCIBILITY.md) or the standalone practice procedure. The CLI uses the instructor OS account and a private 0700 directory. Keep it off shared drives, the student's Kali share, the company VM and the Git checkout. Files are created under umask 077. Use one operator account and one output root for the lab. Only that account and trusted host administrators should have access. Global --out and --instance options precede the command.

## One attempt

```bash
python -m evaluation list
python -m evaluation status
python -m evaluation start STUDENT-001
python -m evaluation assign 1
python -m evaluation run 1 --scenario S04
python -m evaluation run 1 --repeat 3
python -m evaluation handoff 1
```

Use the actual attempt ID. Skip assign for fixture-only work. The student identifier is a course pseudonym. The shared customer usernames do not identify a student. Each run prepares fresh data, records a control verdict and disposes of the fixture. Provide students only the student guide, their generated HTML and reviewed redacted observations for their task. Never hand off the ledger, full source tree, instructor reports or private snapshots. For example, give S04's ownership sets and response categories with their run number, omitting the rubric answer and verdict.

## Import, review and return feedback

Authenticate the student through the course submission channel and match their pseudonym and attempt before import. The notebook binding limits accidental mismatches. It does not authenticate the submitter. Inspect evidence for sensitive content before import. The instructor decides credit.

```bash
python -m evaluation submit 1 /private/inbox/submission.json
python -m evaluation inspect 1
python -m evaluation review 1 S04 20 25 25 15 10 --feedback 'Include the candidate IDs to document the ownership check.'
python -m evaluation handoff 1
python -m evaluation receipt 1 S04
python -m evaluation verify 1 S04
python -m evaluation export --format json
python -m evaluation export --format csv
```

Paste the receipt on standard input for verify. Do not put it in a shell argument. Export creates a unique private directory. JSON contains score snapshots, observations, classification, deployment metadata and reset history. CSV separates risks of mixing scoring and run data into scores.csv, runs.csv, resets.csv when present, with metadata.json. Use inspect for raw answers and review history. Treat all exports as private. Use a separate reviewed, anonymized extract for publication.

Use `python -m evaluation observe 1 S04 INTEGRATION_TEST INCONCLUSIVE lab-note-7` for a manually attributed external evidence reference. Verify source and method first. No command silently promotes simulated evidence to a live result. Exit code 1 means at least one control failure. Exit code 2 means invalid input, infrastructure error or a failed operation. Inspect inconclusive results separately.

The CLI serializes commands. On a lock error, wait for the active operation. On database errors check ownership, free space and the private archives. For AI failures consult the [RAG guide](../../target/rag/README.md). Never make the ledger public to fix a permission problem.
